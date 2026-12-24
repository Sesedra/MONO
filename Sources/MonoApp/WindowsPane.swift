// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import MonoPermissions
import MonoShortcuts
import MonoWindows
import SwiftUI

/// MONO Control ▸ Windows. Every control writes to `WindowsSettings`
/// (persisted at once, read by the running module at its next placement) or
/// calls the `WindowsHandle`.
///
/// `header` is for what the app shell owns: the module's on/off row, its
/// failure state and the link to the shortcut editor. It is placed before
/// the pane's sections.
public struct WindowsPane<Header: View>: View {
    @Bindable var settings: WindowsSettings
    let windows: WindowsHandle
    /// Kept across re-renders: it holds the notice shown under a profile.
    @ViewState private var editor: WindowsProfileEditorModel
    /// The combination currently bound to a shortcut, `nil` when unbound.
    let combo: @MainActor (ShortcutID) -> KeyCombo?
    /// Whether the module is switched on. The pane is shown either way.
    let isOn: @MainActor () -> Bool
    /// Shows the Shortcuts section. `nil`: the pane offers no way there.
    let openShortcuts: (@MainActor () -> Void)?
    let applicationName: @MainActor (String) -> String?
    let header: Header

    @ViewState private var newProfileName = ""
    @Environment(\.windowsApplicationIcons) private var icons

    /// - Parameters:
    ///   - combo: what each shortcut is bound to now. The app shell passes
    ///     the shortcut centre's; without it the pane shows the defaults.
    ///   - isOn: whether Windows is switched on; the handle's `isRunning`
    ///     by default.
    ///   - openShortcuts: where a shortcut is changed.
    public init(
        settings: WindowsSettings,
        windows: WindowsHandle,
        applicationName: @escaping @MainActor (String) -> String? = { WindowsApplicationNames.displayName(forBundleID: $0) },
        combo: (@MainActor (ShortcutID) -> KeyCombo?)? = nil,
        isOn: (@MainActor () -> Bool)? = nil,
        openShortcuts: (@MainActor () -> Void)? = nil,
        @ViewBuilder header: () -> Header
    ) {
        self.settings = settings
        self.windows = windows
        _editor = ViewState(initialValue: WindowsProfileEditorModel(
            settings: settings, windows: windows, applicationName: applicationName
        ))
        self.combo = combo ?? { id in WindowsModule.shortcuts.first { $0.id == id }?.defaultCombo }
        self.isOn = isOn ?? { [windows] in windows.isRunning }
        self.openShortcuts = openShortcuts
        self.applicationName = applicationName
        self.header = header()
    }

    public var body: some View {
        SettingsForm {
            header
            permissionSection
            layoutsSection
            optionsSection
            profilesSection
        }
        // The user may come back from System Settings with the permission.
        .onAppear { windows.refreshPermission() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            windows.refreshPermission()
        }
    }

    // MARK: Permission

    private var permissionSection: some View {
        let note = WindowsPaneCopy.permissionNote(isOn: isOn(), status: windows.permission)
        return Section {
            PermissionStateRow(
                title: "Accessibility",
                rationale: "macOS requires it to move and resize the windows of other applications. With it, the Island also sees where the menus are, so as not to hide them. MONO does not read what is in your windows or their titles, and does not type or click for you.",
                symbol: "accessibility",
                state: windows.permission.displayState,
                action: { windows.openAccessibilitySettings() }
            )
            // What that state means here and now, in primary text: it is
            // what the user acts on.
            HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.md) {
                MonoIcon(note.symbol, scale: .regular)
                    .foregroundStyle(MonoColor.textSecondary)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                    Text(LocalizedStringKey(note.title)).font(MonoFont.bodyEmphasised).foregroundStyle(MonoColor.textPrimary)
                    Text(LocalizedStringKey(note.detail))
                        .font(MonoFont.caption)
                        .foregroundStyle(MonoColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            if !windows.permission.isGranted {
                SettingsRow(
                    "MONO is not in the list?",
                    subtitle: "macOS adds it the first time MONO asks. Nothing is granted until you switch it on there."
                ) {
                    Button("Ask macOS…") { Task { await windows.askSystemForPermission() } }
                        .buttonStyle(.mono(.secondary))
                }
            }
        } header: {
            Text("Permission")
        } footer: {
            SettingsFootnote("If you refuse, Windows moves nothing, the resting Island shows its mark as a thin line, and everything else works as before. Clipboard gains nothing from the permission and never pastes into other applications. You can withdraw it at any time in System Settings.")
        }
    }

    // MARK: Layouts

    private var layoutsSection: some View {
        Section {
            ForEach(WindowsPaneCopy.families) { family in
                // One row of the form per family: the separators fall
                // between families, not between two halves.
                VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                    Text(LocalizedStringKey(family.title))
                        .monoText(.overline, .secondary)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.bottom, MonoSpacing.xxs)
                    ForEach(family.entries) { entry in
                        shortcutRow(entry)
                    }
                }
                .padding(.vertical, MonoSpacing.xxs)
            }
            if let openShortcuts {
                SettingsRow(
                    "Change a shortcut",
                    subtitle: isOn()
                        ? "Every layout can have one. They are held while Windows is on."
                        : "Every layout can have one. While Windows is off, MONO holds none of them."
                ) {
                    Button("Shortcuts…") { openShortcuts() }
                        .buttonStyle(.mono(.secondary))
                        // Listed there only while the module is on.
                        .disabled(!isOn())
                }
            }
        } header: {
            Text("Layouts and shortcuts")
        } footer: {
            SettingsFootnote("Maximise fills the space between the menu bar and the Dock; it does not enter full screen. Centre keeps the window's size. A shortcut places the window in front at once; the picker shows where it would go first.")
        }
    }

    private func shortcutRow(_ entry: WindowsPaneCopy.Entry) -> some View {
        HStack(spacing: MonoSpacing.snug) {
            Group {
                if let glyph = entry.glyph {
                    WindowsLayoutGlyph(glyph, size: 20)
                } else {
                    MonoIcon(entry.symbol, scale: .regular).foregroundStyle(MonoColor.textSecondary)
                }
            }
            .frame(width: 28)
            Text(LocalizedStringKey(entry.title)).font(MonoFont.body).foregroundStyle(MonoColor.textPrimary)
            Spacer(minLength: MonoSpacing.lg)
            if let combo = combo(entry.shortcut) {
                ShortcutBadge(KeyComboFormatter.symbols(for: combo))
            } else {
                // Quiet, and still words: an empty place would not say
                // whether the layout can have a shortcut.
                Text("Not assigned").font(MonoFont.caption).foregroundStyle(MonoColor.textSecondary)
            }
        }
        .frame(height: 26)
        .accessibilityElement(children: .combine)
    }

    // MARK: Options

    private var optionsSection: some View {
        Section {
            SettingsRow("Gap between windows", subtitle: "Space left around each window and between two neighbours.") {
                Picker("Gap between windows", selection: $settings.gap) {
                    ForEach(Self.gapOptions(including: settings.gap), id: \.self) { value in
                        if value == 0 {
                            Text("None").tag(value)
                        } else {
                            Text("\(value) points").tag(value)
                        }
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            SettingsRow(
                "Show a confirmation on the Island",
                subtitle: "The layout's name after a placement, and a note when the application limited it. Never the window's title."
            ) {
                MonoToggle("Show a confirmation on the Island", isOn: $settings.showsIslandFeedback)
            }
        } header: {
            Text("Options")
        }
    }

    /// The offered gaps, plus a stored value that is not among them.
    static func gapOptions(including current: Int) -> [Int] {
        let offered = [0, 4, 8, 12, 16, 24, 32]
        return offered.contains(current) ? offered : (offered + [current]).sorted()
    }

    // MARK: Profiles

    @ViewBuilder
    private var profilesSection: some View {
        Section {
            if settings.profiles.isEmpty {
                SettingsRow(
                    "No profile yet",
                    subtitle: "A profile remembers where the windows of the applications you choose should go, so that one command arranges them all.",
                    symbol: "rectangle.3.group"
                )
            }
            HStack(spacing: MonoSpacing.sm) {
                TextField("Name of the new profile", text: $newProfileName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { createProfile() }
                    .accessibilityLabel("Name of the new profile")
                Button("New Profile") { createProfile() }
                    .buttonStyle(.mono(.secondary))
                    .disabled(!editor.canAddProfile)
            }
        } header: {
            Text("Work profiles")
        } footer: {
            SettingsFootnote("A profile stores the applications you add, by identifier, with a layout and a display. It is previewed first and applied only when you confirm. An application that is not running is reported, never opened.")
        }
        ForEach(settings.profiles) { profile in
            Section {
                WindowsProfileEditor(model: editor, profile: profile)
                    .id(profile.id)
            } header: {
                // Each profile is a group with a name of its own (QA3-76).
                Text(verbatim: profile.name)
            }
        }
        if let report = windows.lastProfileReport, let profile = settings.profile(report.profileID) {
            Section {
                // Line by line, as the panel showed it: a window limited by
                // its application, an application that is not running and a
                // failure are three different words.
                MonoPlacementReport(
                    profileName: profile.name,
                    entries: report.results.map { result in
                        MonoPlacementReportEntry(
                            id: result.id.uuidString,
                            appName: applicationName(result.assignment.bundleID) ?? result.assignment.bundleID,
                            icon: icons.icon(result.assignment.bundleID),
                            outcome: WindowsPresentation.outcome(for: result.outcome),
                            detail: WindowsPresentation.detail(for: result.outcome).map { Text(LocalizedStringKey($0)) }
                        )
                    },
                    isGrouped: false
                )
            } header: {
                Text("Last profile applied")
            }
        }
    }

    private func createProfile() {
        let fallback = String(localized: "New Profile")
        guard editor.createProfile(named: newProfileName.isEmpty ? fallback : newProfileName) != nil else { return }
        newProfileName = ""
    }
}

public extension WindowsPane where Header == EmptyView {
    init(
        settings: WindowsSettings,
        windows: WindowsHandle,
        applicationName: @escaping @MainActor (String) -> String? = { WindowsApplicationNames.displayName(forBundleID: $0) },
        combo: (@MainActor (ShortcutID) -> KeyCombo?)? = nil,
        isOn: (@MainActor () -> Bool)? = nil,
        openShortcuts: (@MainActor () -> Void)? = nil
    ) {
        self.init(
            settings: settings, windows: windows, applicationName: applicationName,
            combo: combo, isOn: isOn, openShortcuts: openShortcuts
        ) { EmptyView() }
    }
}

/// What the Windows pane says and lists, as plain values: the families of
/// layouts and the sentence under the permission. English keys. Pure, so
/// that the tests read the same thing as the pane.
enum WindowsPaneCopy {
    /// One line of the list of layouts: a layout, or a command of Windows.
    struct Entry: Identifiable, Equatable {
        let shortcut: ShortcutID
        let title: String
        /// The region a layout fills; `nil` for a command, which has a symbol.
        let glyph: UnitRect?
        let symbol: String

        var id: String { shortcut.rawValue }

        init(_ layout: WindowLayout) {
            shortcut = layout.shortcutID
            title = layout.title
            glyph = layout.glyphRect
            symbol = layout.symbolName
        }

        init(shortcut: ShortcutID, title: String, symbol: String) {
            self.shortcut = shortcut
            self.title = title
            glyph = nil
            self.symbol = symbol
        }
    }

    struct Family: Identifiable, Equatable {
        /// English key of the heading.
        let title: String
        let entries: [Entry]

        var id: String { title }
    }

    /// Every shortcut Windows declares, once, grouped by what the hand
    /// looks for: the picker, then the layouts by the share of the screen
    /// they take, then the displays, then going back.
    @MainActor static let families: [Family] = [
        Family(title: "Picker", entries: [
            Entry(shortcut: .showWindowsPicker, title: "Choose a Layout…", symbol: "rectangle.3.group"),
        ]),
        Family(title: "Halves", entries: [.leftHalf, .rightHalf, .topHalf, .bottomHalf].map(Entry.init)),
        Family(title: "Thirds", entries: [
            .leftThird, .centreThird, .rightThird, .leftTwoThirds, .rightTwoThirds,
        ].map(Entry.init)),
        Family(title: "Quarters", entries: [.topLeft, .topRight, .bottomLeft, .bottomRight].map(Entry.init)),
        Family(title: "Whole window", entries: [.maximise, .centre].map(Entry.init)),
        Family(title: "Displays", entries: [.previousDisplay, .nextDisplay].map(Entry.init)),
        Family(title: "Going back", entries: [
            Entry(shortcut: .restoreWindow, title: WindowsEngine.restoreTitle, symbol: "arrow.uturn.backward.square"),
            Entry(shortcut: .undoWindowPlacement, title: WindowsEngine.undoTitle, symbol: "arrow.uturn.backward"),
        ]),
    ]

    /// The line of the list that a shortcut belongs to, if it is Windows'.
    @MainActor
    static func entry(for shortcut: ShortcutID) -> Entry? {
        for family in families {
            if let entry = family.entries.first(where: { $0.shortcut == shortcut }) { return entry }
        }
        return nil
    }

    struct PermissionNote: Equatable {
        let title: String
        let detail: String
        let symbol: String
    }

    /// What the permission's state means for Windows now. The permission is
    /// asked when a window is placed, never to start the module (D19).
    static func permissionNote(isOn: Bool, status: PermissionStatus) -> PermissionNote {
        if !isOn {
            return PermissionNote(
                title: "Windows is off",
                // Granted earlier, the permission still serves the resting Island (D55).
                detail: status.isGranted
                    ? "No window is moved while Windows is off. The Island uses the permission to see where the menus are, so as not to hide them."
                    : "Nothing in MONO uses this permission at the moment. Turning Windows on asks for nothing: the request comes when you place a window.",
                symbol: "moon"
            )
        }
        switch status {
        case .granted:
            return PermissionNote(
                title: "Windows can place windows",
                detail: "If you withdraw the permission, Windows stops moving windows and explains before it asks again.",
                symbol: "checkmark.circle"
            )
        case .denied:
            return PermissionNote(
                title: "macOS reports the permission as refused",
                detail: "Windows stays on and moves nothing. To change that, switch MONO on in System Settings ▸ Privacy & Security ▸ Accessibility.",
                symbol: "hand.raised"
            )
        case .notGranted, .notDetermined:
            return PermissionNote(
                title: "Windows will ask when you place a window",
                detail: "MONO explains first, then macOS asks. Until you allow it, no window is moved.",
                symbol: "questionmark.circle"
            )
        }
    }
}

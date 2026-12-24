// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoClipboard
import MonoCommand
import MonoCore
import MonoCreative
import MonoDesignSystem
import MonoShelf
import MonoShortcuts
import MonoMonitor
import MonoWindows
import Observation
import SwiftUI

/// The destinations of MONO Control.
public enum SettingsSection: String, CaseIterable, Identifiable, Sendable {
    case general, appearance
    case island, clipboard, command, windows, monitor, shelf, creative
    case shortcuts, permissions, privacy, connections
    case updates, about

    public var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .island: "Island"
        case .clipboard: "Clipboard"
        case .command: "Command"
        case .windows: "Windows"
        case .monitor: "Monitor"
        case .shelf: "Shelf"
        case .creative: "Creative"
        case .shortcuts: "Shortcuts"
        case .permissions: "Permissions"
        case .privacy: "Privacy"
        case .connections: "Connections"
        case .updates: "Updates"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "circle.lefthalf.filled"
        case .shortcuts: "keyboard"
        case .permissions: "lock.shield"
        case .privacy: "hand.raised"
        case .connections: "network"
        case .updates: "arrow.triangle.2.circlepath"
        case .about: "info.circle"
        default: moduleDescriptor?.symbolName ?? "square"
        }
    }

    /// The module this section configures, if any.
    var moduleDescriptor: ModuleDescriptor? {
        ModuleCatalog.all.first { $0.id.rawValue == rawValue }
    }

    /// True for sections whose module is not implemented yet.
    var isPlanned: Bool {
        if case .planned = moduleDescriptor?.availability { return true }
        return false
    }

    static let groups: [(title: String?, sections: [SettingsSection])] = [
        (nil, [.general, .appearance]),
        ("Modules", [.island, .clipboard, .command, .windows, .monitor, .shelf, .creative]),
        ("System", [.shortcuts, .permissions, .privacy, .connections]),
        (nil, [.updates, .about]),
    ]
}

@MainActor
@Observable
final class SettingsNavigation {
    var selection: SettingsSection = .general
    var searchText = ""

    func matches(_ section: SettingsSection) -> Bool {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return true }
        let localized = NSLocalizedString(section.title, comment: "")
        return section.title.localizedCaseInsensitiveContains(query)
            || localized.localizedCaseInsensitiveContains(query)
    }
}

/// MONO Control's window. Created on first use, kept while open, released on
/// close: with the window closed MONO holds none of its views.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let services: AppServices
    private weak var actions: (any AppActions)?
    private let navigation = SettingsNavigation()
    private(set) var window: NSWindow?

    init(services: AppServices, actions: any AppActions) {
        self.services = services
        self.actions = actions
    }

    func show(section: SettingsSection?) {
        if let section { navigation.selection = section }
        let window = self.window ?? makeWindow()
        self.window = window
        services.permissions.refresh()
        services.loginItem.refresh()
        services.updates.checkIfDue()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        // A frame remembered from another display may not fit this one.
        WindowFit.keepOnScreen(window)
    }

    private func makeWindow() -> NSWindow {
        let root = SettingsRootView(services: services, navigation: navigation, actions: actions)
        let hosting = NSHostingController(rootView: root)
        // Let SwiftUI drive the window's title and toolbar, as in a SwiftUI scene.
        hosting.sceneBridgingOptions = [.title, .toolbars]

        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.title = String(localized: "MONO Control")
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .automatic
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(NSSize(width: 820, height: 560))
        window.contentMinSize = NSSize(width: 720, height: 460)
        window.center()
        // Remember size and position; avoids a visible jump on reopen.
        window.setFrameAutosaveName("MONOControlWindow")
        window.animationBehavior = .documentWindow
        NotificationCenter.default.addObserver(
            self, selector: #selector(displaysChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        return window
    }

    /// A display was unplugged, or its resolution changed. AppKit brings the
    /// title bar back, not the rest of a window larger than what is left.
    @objc private func displaysChanged() {
        if let window { WindowFit.keepOnScreen(window) }
    }

    func windowWillClose(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // Drop the view hierarchy so a closed window costs nothing.
        window?.contentViewController = nil
        window?.delegate = nil
        window = nil
    }
}

struct SettingsRootView: View {
    let services: AppServices
    @Bindable var navigation: SettingsNavigation
    weak var actions: (any AppActions)?

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            SettingsDetailView(section: navigation.selection, services: services, navigation: navigation, actions: actions)
        }
        .monoEnvironment(motion: services.settings.motion, transparency: services.settings.transparency)
    }

    private var sidebar: some View {
        List(selection: Binding<SettingsSection?>(
            get: { navigation.selection },
            set: { if let section = $0 { navigation.selection = section } }
        )) {
            ForEach(Array(SettingsSection.groups.enumerated()), id: \.offset) { _, group in
                let visible = group.sections.filter(navigation.matches)
                if !visible.isEmpty {
                    Section {
                        ForEach(visible) { section in
                            SidebarItem(
                                LocalizedStringKey(section.title),
                                symbol: section.symbol,
                                isDimmed: section.isPlanned
                            )
                            .tag(section)
                        }
                    } header: {
                        if let title = group.title { Text(LocalizedStringKey(title)) }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top, spacing: 0) {
            MonoSearchField("Search", text: $navigation.searchText)
                .padding(.horizontal, MonoSpacing.md)
                .padding(.bottom, MonoSpacing.sm)
        }
        // The sidebar's material is the system's. With "Materials: Reduced"
        // (or Reduce Transparency) it is covered by the window background.
        .monoSolidWhenReduced()
    }
}

struct SettingsDetailView: View {
    let section: SettingsSection
    let services: AppServices
    let navigation: SettingsNavigation
    weak var actions: (any AppActions)?

    var body: some View {
        Group {
            switch section {
            case .general: GeneralPane(services: services, actions: actions)
            case .appearance: AppearancePane(settings: services.settings)
            case .island: IslandPane(services: services, navigation: navigation)
            case .clipboard:
                ClipboardPane(settings: services.clipboardSettings, clipboard: services.clipboard) {
                    ClipboardPaneHeader(services: services, navigation: navigation)
                }
            case .command:
                CommandPane(settings: services.commandSettings, command: services.command) {
                    ModulePaneHeader(
                        module: .command,
                        summary: "One field for applications, MONO's commands, file names and calculations. On from the first launch.",
                        failureTitle: "Command could not start",
                        shortcut: .showCommandPalette, shortcutTitle: "Show Command Palette",
                        services: services, navigation: navigation
                    )
                }
            case .windows:
                WindowsPane(
                    settings: services.windowsSettings, windows: services.windows,
                    // Also while Windows is off, when none of its shortcuts is
                    // registered: what each one will be, not "not assigned".
                    combo: { id in
                        WindowsModule.shortcuts.first { $0.id == id }.flatMap { services.shortcuts.combo(for: $0) }
                    },
                    isOn: { services.modules.isEnabled(.windows) },
                    openShortcuts: { navigation.selection = .shortcuts }
                ) {
                    ModulePaneHeader(
                        module: .windows,
                        summary: "Places the window in front from the keyboard. Off until you turn it on.",
                        failureTitle: "Windows could not start",
                        shortcut: .showWindowsPicker, shortcutTitle: "Choose a Layout…",
                        services: services, navigation: navigation
                    )
                }
            case .monitor:
                MonitorPane(settings: services.monitorSettings) {
                    ModulePaneHeader(
                        module: .monitor,
                        summary: "Processor, memory, network, storage and battery. Nothing is read while nothing shows it.",
                        failureTitle: "Monitor could not start",
                        shortcut: .toggleMonitor, shortcutTitle: "Show or Hide Monitor",
                        services: services, navigation: navigation
                    )
                }
            case .shelf:
                ShelfPane(settings: services.shelfSettings, shelf: services.shelf) {
                    ModulePaneHeader(
                        module: .shelf, summary: "Set files down between two windows, pick them up elsewhere.",
                        failureTitle: "Shelf could not start",
                        shortcut: .toggleShelf, shortcutTitle: "Show or Hide the Shelf",
                        services: services, navigation: navigation
                    )
                }
            case .creative:
                CreativePane(
                    creative: services.creative,
                    combo: { id in
                        CreativeModule.shortcuts.first { $0.id == id }.flatMap { services.shortcuts.combo(for: $0) }
                    },
                    isOn: { services.modules.isEnabled(.creative) },
                    openShortcuts: { navigation.selection = .shortcuts }
                ) {
                    ModulePaneHeader(
                        module: .creative, summary: "Colours, captures and text in images",
                        failureTitle: "Creative could not start",
                        shortcut: .openCreative, shortcutTitle: "Open Creative",
                        services: services, navigation: navigation
                    )
                }
            case .shortcuts: ShortcutsPane(center: services.shortcuts)
            case .permissions:
                PermissionsPane(
                    permissions: services.permissions, modules: services.modules,
                    openSystemSettings: services.openPermissionSettings
                )
            case .privacy: PrivacyPane(services: services, actions: actions) { navigation.selection = .connections }
            case .connections: ConnectionsPane(services: services)
            case .updates:
                UpdateCenterPane(
                    info: services.info, updates: services.updates,
                    setAllowed: { services.setConnected(ConnectedCatalog.updates, $0) }
                )
            case .about: AboutPane(info: services.info, details: { TechnicalDetails.text(info: services.info, island: services.island, mode: services.islandSettings.displayMode) })
            }
        }
        .navigationTitle(Text(LocalizedStringKey(section.title)))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The standard body of a settings pane: a grouped form, like System Settings.
struct SettingsForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Form { content }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
    }
}

/// Explanatory text under a settings section. Leading-aligned, quiet.
struct SettingsFootnote: View {
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Text(text)
            .font(MonoFont.caption)
            .foregroundStyle(MonoColor.textSecondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The first row of a module's pane: what the module is, its real state as
/// a pill, its switch, and what went wrong if it could not start.
struct ModuleSwitchRow: View {
    let module: ModuleID
    let modules: ModuleManager
    var summary: LocalizedStringKey?
    let failureTitle: LocalizedStringKey

    var body: some View {
        let state = modules.state(of: module)
        let descriptor = modules.descriptors.first { $0.id == module }
        HStack(spacing: MonoSpacing.md) {
            MonoRowIcon(descriptor?.symbolName ?? "square")
            VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                Text(LocalizedStringKey(descriptor?.title ?? module.rawValue)).monoText(.headline)
                Text(summary ?? LocalizedStringKey(descriptor?.summary ?? ""))
                    .monoText(.caption, .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: MonoSpacing.md)
            ModuleStatePill(state: state)
            MonoToggle(LocalizedStringKey(descriptor?.title ?? module.rawValue), isOn: Binding(
                get: { modules.isEnabled(module) },
                set: { enabled in Task { await modules.setEnabled(module, enabled) } }
            ))
        }
        .padding(.vertical, MonoSpacing.xxs)
        if case .failed(let message) = state {
            ErrorStateView(title: failureTitle, message: message, retryTitle: "Try Again") {
                Task {
                    await modules.setEnabled(module, false)
                    await modules.setEnabled(module, true)
                }
            }
        }
    }
}

/// A module's state in one word, with the tone and the glyph that say the same.
struct ModuleStatePill: View {
    let state: ModuleState

    var body: some View {
        switch state {
        case .unavailable(let iteration): MonoTag("Iteration \(iteration)")
        case .disabled: MonoStatusPill("Off")
        case .starting: MonoStatusPill("Starting…", tone: .caution)
        case .running: MonoStatusPill("Running", tone: .positive, symbol: "checkmark")
        case .stopping: MonoStatusPill("Stopping…", tone: .caution)
        case .blocked(.missingPermissions): MonoStatusPill("Waiting for permission", tone: .caution)
        case .blocked(.dependencyNotRunning): MonoStatusPill("Waiting for another module", tone: .caution)
        case .failed: MonoStatusPill("Could not start", tone: .critical, symbol: "xmark")
        case .suspended: MonoStatusPill("Paused", tone: .caution, symbol: "pause.fill")
        }
    }
}

/// What the app shell owns at the top of the Clipboard pane: the module's
/// switch with its real state, a failed start, and its shortcut.
struct ClipboardPaneHeader: View {
    let services: AppServices
    let navigation: SettingsNavigation

    var body: some View {
        let modules = services.modules

        Section {
            ModuleSwitchRow(
                module: .clipboard, modules: modules,
                summary: "Keeps what you copy in a history on this Mac. Off until you turn it on.",
                failureTitle: "Clipboard could not start"
            )
            // Running, and not keeping what is copied: say so where the
            // module says "Running" (QA3-06).
            if services.clipboard.isRunning, let problem = ClipboardStorageCopy.message(for: services.clipboard.storageHealth) {
                ErrorStateView(
                    title: "Copies are not being saved", message: NSLocalizedString(problem, comment: ""),
                    retryTitle: "Check Again"
                ) {
                    Task { await services.clipboard.recheckStorage() }
                }
            }
            if modules.isEnabled(.clipboard) {
                SettingsRow("Show Clipboard History", subtitle: "Change it in Shortcuts.") {
                    HStack(spacing: MonoSpacing.sm) {
                        if let combo = services.shortcuts.bindings.first(where: { $0.id == .showClipboardHistory })?.combo {
                            ShortcutBadge(KeyComboFormatter.symbols(for: combo))
                        }
                        Button("Shortcuts…") { navigation.selection = .shortcuts }
                            .buttonStyle(.mono(.secondary))
                    }
                }
            }
        }
    }
}

/// What the app shell owns at the top of a module's pane: the module's
/// switch with its real state, a failed start, and its main shortcut with
/// what the shortcut centre says of it. Used for Command and Windows.
struct ModulePaneHeader: View {
    let module: ModuleID
    let summary: LocalizedStringKey
    let failureTitle: LocalizedStringKey
    let shortcut: ShortcutID
    let shortcutTitle: LocalizedStringKey
    let services: AppServices
    let navigation: SettingsNavigation

    var body: some View {
        let modules = services.modules

        Section {
            ModuleSwitchRow(module: module, modules: modules, summary: summary, failureTitle: failureTitle)
            if modules.isEnabled(module) {
                let binding = services.shortcuts.bindings.first { $0.id == shortcut }
                SettingsRow(shortcutTitle, subtitle: ModulePaneHeader.shortcutNote(binding?.status)) {
                    HStack(spacing: MonoSpacing.sm) {
                        if let combo = binding?.combo {
                            ShortcutBadge(KeyComboFormatter.symbols(for: combo))
                        }
                        Button("Shortcuts…") { navigation.selection = .shortcuts }
                            .buttonStyle(.mono(.secondary))
                    }
                }
            }
        }
    }

    /// What to say under the shortcut: where to change it, or that it is
    /// not live and why. `nil` status: the module is not running yet.
    static func shortcutNote(_ status: ShortcutBindingStatus?) -> LocalizedStringKey {
        switch status {
        case .conflict: "Another shortcut uses this combination, so this one is inactive. Change it in Shortcuts."
        case .rejectedBySystem: "macOS refused this combination, so the shortcut is inactive. Change it in Shortcuts."
        case .unassigned: "No combination is assigned. Choose one in Shortcuts."
        case .active, nil: "Change it in Shortcuts."
        }
    }
}

/// What MONO says when the Clipboard history cannot be written to while the
/// module runs. English keys; never a path. The sentences are the history
/// panel's (`ClipboardStorageNotice`), so the pane and the panel cannot
/// say two different things.
enum ClipboardStorageCopy {
    /// `nil` when the storage is healthy.
    static func message(for health: ClipboardStoreHealth) -> String? {
        ClipboardStorageNotice.message(for: health)
    }
}

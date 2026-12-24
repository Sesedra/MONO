// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoCreative
import MonoDesignSystem
import MonoShortcuts
import SwiftUI

/// MONO Control ▸ Creative. Sober, like every pane: the style of the module
/// belongs to its own surfaces.
///
/// `header` is what the app shell owns: the module's switch, its failure
/// state and its main shortcut.
public struct CreativePane<Header: View>: View {
    @Bindable var settings: CreativeSettings
    let creative: CreativeHandle
    let combo: @MainActor (ShortcutID) -> KeyCombo?
    let isOn: @MainActor () -> Bool
    let openShortcuts: (@MainActor () -> Void)?
    /// What this Mac can read. Asked once: Vision answers from a fixed list.
    @ViewState private var languages: [String]
    let header: Header

    public init(
        creative: CreativeHandle,
        combo: (@MainActor (ShortcutID) -> KeyCombo?)? = nil,
        isOn: (@MainActor () -> Bool)? = nil,
        openShortcuts: (@MainActor () -> Void)? = nil,
        languages: [String]? = nil,
        @ViewBuilder header: () -> Header
    ) {
        settings = creative.settings
        self.creative = creative
        self.combo = combo ?? { id in CreativeModule.shortcuts.first { $0.id == id }?.defaultCombo }
        self.isOn = isOn ?? { [creative] in creative.isRunning }
        self.openShortcuts = openShortcuts
        _languages = ViewState(initialValue: languages ?? VisionTextRecognizer().supportedLanguages())
        self.header = header()
    }

    public var body: some View {
        SettingsForm {
            header
            shortcutsSection
            colourSection
            captureSection
            textSection
            permissionSection
        }
        .onAppear { creative.refreshPermission() }
        // The user may come back from System Settings with the permission.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            creative.refreshPermission()
        }
    }

    private var shortcutsSection: some View {
        Section {
            ForEach(CreativeModule.shortcuts) { definition in
                HStack(spacing: MonoSpacing.snug) {
                    MonoIcon(symbol(for: definition.id), scale: .regular)
                        .foregroundStyle(MonoColor.textSecondary).frame(width: 28)
                    Text(LocalizedStringKey(definition.title)).font(MonoFont.body)
                    Spacer(minLength: MonoSpacing.lg)
                    if let combo = combo(definition.id) {
                        ShortcutBadge(KeyComboFormatter.symbols(for: combo))
                    } else {
                        Text("Not assigned").font(MonoFont.caption).foregroundStyle(MonoColor.textSecondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if let openShortcuts {
                SettingsRow("Change a shortcut", subtitle: "They are held while Creative is on.") {
                    Button("Shortcuts…") { openShortcuts() }.buttonStyle(.mono(.secondary)).disabled(!isOn())
                }
            }
        } header: {
            Text("Shortcuts")
        }
    }

    private func symbol(for id: ShortcutID) -> String {
        CreativeCommand.allCases.first { CreativeModule.shortcut(for: $0)?.id == id }?.symbolName ?? "paintpalette"
    }

    private var colourSection: some View {
        Section {
            SettingsRow("Copy colours as") {
                Picker("Copy colours as", selection: $settings.colorFormat) {
                    ForEach(CreativeColorFormat.allCases, id: \.self) { Text(verbatim: $0.name).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
            SettingsRow("Write HEX with #") { MonoToggle("Write HEX with #", isOn: $settings.hexIncludesHash) }
            SettingsRow("Copy a colour as soon as it is picked", subtitle: "Otherwise it is only kept in the history.") {
                MonoToggle("Copy a colour as soon as it is picked", isOn: $settings.copiesPickedColor)
            }
            SettingsRow("History", subtitle: "Colours picked before, on this Mac only.") {
                Picker("History", selection: Binding { settings.historyLimit } set: { limit in
                    settings.historyLimit = limit
                    creative.library.trimHistory(to: limit)
                }) {
                    ForEach(choices, id: \.self) { count in
                        if count == 0 { Text("Off").tag(count) } else { Text("\(count) colours").tag(count) }
                    }
                }
                .labelsHidden().fixedSize()
            }
            SettingsRow(
                "Offer a colour found in the clipboard", subtitle: "Needs Clipboard. MONO looks only when you press Import."
            ) {
                MonoToggle("Offer a colour found in the clipboard", isOn: $settings.offersClipboardColor)
            }
        } header: {
            Text("Colour")
        } footer: {
            SettingsFootnote("Colours are written in sRGB. One picked outside sRGB, on a wide-gamut display, is brought to the nearest sRGB colour and the studio says so.")
        }
    }

    private var choices: [Int] {
        let offered = CreativeSettings.historyChoices
        return offered.contains(settings.historyLimit) ? offered : (offered + [settings.historyLimit]).sorted()
    }

    private var captureSection: some View {
        Section {
            SettingsRow("Include the pointer") { MonoToggle("Include the pointer", isOn: $settings.capturesPointer) }
            SettingsRow(
                "Confirm on the Island",
                subtitle: "A line after a colour, a capture or a text is copied. It shows the colour's value, never an image or a text."
            ) {
                MonoToggle("Confirm on the Island", isOn: $settings.showsIslandFeedback)
            }
        } header: {
            Text("Capture")
        } footer: {
            SettingsFootnote("A capture stays in memory until you copy it, save it as PNG or add it to the Shelf, and is released when its preview closes. Copied captures and texts are marked so that clipboard histories, MONO's included, leave them out.")
        }
    }

    private var textSection: some View {
        Section {
            SettingsRow("Language", subtitle: "Recognition runs on this Mac.") {
                Picker("Language", selection: $settings.textLanguage) {
                    Text("Automatic").tag("")
                    ForEach(languages, id: \.self) { Text(verbatim: CreativeLanguage.name($0)).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
            SettingsRow("Correct with a dictionary", subtitle: "Better for sentences. Turn it off for codes and names.") {
                MonoToggle("Correct with a dictionary", isOn: $settings.correctsText)
            }
        } header: {
            Text("Text")
        }
    }

    private var permissionSection: some View {
        Section {
            PermissionStateRow(
                title: "Screen Recording",
                rationale: "macOS uses this name for any reading of the screen, even one still image. Creative asks when you capture, not before.",
                symbol: "rectangle.dashed.badge.record",
                state: creative.permission.displayState,
                action: { creative.openScreenRecordingSettings() }
            )
            if isOn(), !creative.permission.isGranted {
                SettingsRow("MONO is not in the list?", subtitle: "macOS adds it the first time MONO asks.") {
                    Button("Ask macOS…") { creative.explainPermission() }.buttonStyle(.mono(.secondary))
                }
            }
        } header: {
            Text("Permission")
        } footer: {
            SettingsFootnote("Without it, picking a colour and reading the text of an image file still work.")
        }
    }
}

public extension CreativePane where Header == EmptyView {
    init(creative: CreativeHandle, isOn: (@MainActor () -> Bool)? = nil, languages: [String]? = nil) {
        self.init(creative: creative, isOn: isOn, openShortcuts: {}, languages: languages) { EmptyView() }
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoClipboard
import MonoCommand
import MonoCore
import MonoIsland
import MonoShortcuts
import Testing
@testable import MonoApp

// Command's global shortcut through the real `ShortcutCenter` (with a hot key
// backend that registers nothing with the system).

@MainActor
private final class EmptyCatalog: ApplicationCatalogProviding {
    var applications: [CommandApplication] = []
    func refreshIfNeeded(force: Bool) async -> Bool { false }
    func reset() {}
}

@MainActor
private final class EmptyFileSearch: FileSearching {
    var activeSearchCount: Int { 0 }
    func search(_ request: FileSearchRequest) async -> FileSearchOutcome { .hits([], isComplete: true) }
    func cancelAll() {}
}

@MainActor
private final class InertWorkspace: CommandWorkspace {
    var ownProcessIdentifier: Int32 { 1 }
    func frontmostApplication() -> CommandAppReference? { nil }
    func activate(_ application: CommandAppReference) {}
    func openApplication(atPath path: String) async -> Bool { true }
    func openFile(atPath path: String) async -> Bool { true }
    func revealInFinder(path: String) {}
    func applicationIcon(atPath path: String) async -> NSImage? { nil }
    func fileTypeIcon(forName name: String, isFolder: Bool) -> NSImage? { nil }
}

@MainActor
private final class InertPasteboard: CommandPasteboardWriting {
    func write(_ text: String) {}
}

@MainActor
private final class RecordingPanel: CommandPanelPresenting {
    private(set) var isVisible = false
    func show() { isVisible = true }
    func hide() { isVisible = false }
}

@MainActor
private struct CommandShortcutHarness {
    let preferences = InMemoryPreferences()
    let backend = StubBackend()
    let center: ShortcutCenter
    let actions = ModuleActionRegistry()
    let focus = KeyboardFocusArbiter()
    let handle: CommandHandle
    let module: CommandModule

    init() {
        center = ShortcutCenter(backend: backend, preferences: preferences)
        handle = CommandHandle(settings: CommandSettings(store: preferences), preferences: preferences)
        module = CommandModule(handle: handle) {
            CommandEnvironment(
                applications: EmptyCatalog(), files: EmptyFileSearch(), workspace: InertWorkspace(),
                pasteboard: InertPasteboard(), makePanel: { _ in RecordingPanel() }
            )
        }
    }

    func start() async throws {
        try await module.start(context: ModuleContext(
            moduleID: .command, preferences: preferences, permissions: StubPermissions(), shortcuts: center,
            events: ModuleEventBus(), activities: ActivityArbiter(), actions: actions, focus: focus,
            scope: ModuleScope()
        ))
    }

    func binding(_ id: ShortcutID) -> ShortcutBinding? { center.bindings.first { $0.id == id } }
}

@MainActor
private final class StubPermissions: PermissionProviding {
    func status(of kind: PermissionKind) -> PermissionStatus { .notDetermined }
}

@MainActor
@Suite("Command: global shortcut")
struct CommandShortcutTests {
    static let space = KeyCombo(keyCode: 49, modifiers: [.control, .shift])

    @Test("registered with the centre, ⌃⇧Space is live and listed for the Shortcuts pane")
    func registered() async throws {
        let harness = CommandShortcutHarness()
        try await harness.start()
        let binding = try #require(harness.binding(.showCommandPalette))
        #expect(binding.status == .active)
        #expect(binding.combo == Self.space)
        #expect(!binding.isCustomised)
        #expect(binding.definition.title == "Show Command Palette")
        #expect(harness.backend.live.values.contains(Self.space))
    }

    @Test("the default does not collide with the defaults of the app, the Island or Clipboard")
    func noDefaultCollision() {
        let others = [
            IslandModule.toggleShortcut.defaultCombo,
            ClipboardModule.showHistoryShortcut.defaultCombo,
            AppServices.openControlShortcut.defaultCombo,
        ].compactMap { $0 }
        #expect(others.count == 3)
        #expect(!others.contains(Self.space))
        // And it is none of the combinations macOS uses with Space.
        #expect(!CommandModule.systemSpaceCombos.contains(Self.space))
        #expect(CommandModule.showShortcut.defaultCombo == Self.space)
    }

    @Test("when another module already holds the combination, Command's shortcut is reported as a conflict")
    func conflict() async throws {
        let harness = CommandShortcutHarness()
        let other = ShortcutID("windows.showPicker")
        harness.center.register(
            ShortcutDefinition(id: other, title: "Show Layouts", owner: .windows, defaultCombo: Self.space)
        ) {}
        try await harness.start()
        #expect(harness.binding(.showCommandPalette)?.status == .conflict(with: other))
        #expect(harness.binding(other)?.status == .active)
        #expect(harness.center.owner(of: Self.space, excluding: .showCommandPalette) == other)
        // One live hot key for the combination, and it is not Command's.
        #expect(harness.backend.live.values.filter { $0 == Self.space }.count == 1)

        // The user picks another combination for Command: both are live.
        let chosen = KeyCombo(keyCode: 40, modifiers: [.control, .option])
        #expect(harness.center.setCombo(chosen, for: .showCommandPalette))
        #expect(harness.binding(.showCommandPalette)?.status == .active)
        #expect(harness.binding(.showCommandPalette)?.isCustomised == true)
        #expect(harness.binding(other)?.status == .active)
    }

    @Test("stopping removes Command's shortcut and frees the combination for the other module")
    func removed() async throws {
        let harness = CommandShortcutHarness()
        try await harness.start()
        let other = ShortcutID("windows.showPicker")
        harness.center.register(
            ShortcutDefinition(id: other, title: "Show Layouts", owner: .windows, defaultCombo: Self.space)
        ) {}
        #expect(harness.binding(other)?.status == .conflict(with: .showCommandPalette))

        await harness.module.stop()
        #expect(harness.binding(.showCommandPalette) == nil)
        #expect(harness.binding(other)?.status == .active)
        #expect(harness.backend.live.values.filter { $0 == Self.space }.count == 1)
        #expect(harness.actions.actions.isEmpty)
    }

    @Test("a combination the user chose survives a restart of the module")
    func customised() async throws {
        let harness = CommandShortcutHarness()
        try await harness.start()
        let chosen = KeyCombo(keyCode: 40, modifiers: [.control, .command])
        harness.center.setCombo(chosen, for: .showCommandPalette)
        await harness.module.stop()
        try await harness.start()
        #expect(harness.binding(.showCommandPalette)?.combo == chosen)
        #expect(harness.binding(.showCommandPalette)?.status == .active)
    }
}

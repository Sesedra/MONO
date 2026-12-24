// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCore
import Testing
@testable import MonoClipboard

// Iteration 03. The history panel as a keyboard holder (decision D21), the
// module's actions and what they answer (D20), and the guard for D19:
// Clipboard never pastes into another application.

@MainActor
@Suite("Clipboard: keyboard focus and action results")
struct ClipboardFocusAndActionsTests {
    let harness = ClipboardHarness()
    let focus = KeyboardFocusArbiter()

    /// Starts the module on a context that shares `focus`, as the module manager does.
    private func start() async throws {
        let module = harness.makeModule()
        let scope = ModuleScope()
        let context = ModuleContext(
            moduleID: .clipboard, preferences: harness.preferences, permissions: FakePermissions(),
            shortcuts: harness.shortcuts, events: harness.events, activities: harness.activities,
            actions: harness.actions, focus: focus, scope: scope
        )
        try await module.start(context: context)
        harness.module = module
        harness.scope = scope
    }

    // MARK: Keyboard focus

    @Test("the history panel holds the keyboard exactly while it is on screen")
    func panelHoldsTheKeyboard() async throws {
        try await start()
        #expect(focus.holder == nil)

        harness.handle.showPanel()
        #expect(focus.holder == .clipboard)
        #expect(harness.panels.last?.isVisible == true)

        // Shown again while open: still the one holder.
        harness.handle.showPanel()
        #expect(focus.holder == .clipboard)

        harness.handle.hidePanel()
        #expect(focus.holder == nil)
        #expect(harness.panels.last?.isVisible == false)

        // Closed by itself (the user clicked elsewhere): released all the same.
        harness.handle.showPanel()
        #expect(focus.holder == .clipboard)
        harness.panels.last?.hide()
        #expect(focus.holder == nil)

        // Closed from the keyboard (Escape in the panel).
        harness.handle.togglePanel()
        #expect(focus.holder == .clipboard)
        harness.panels.last?.model.handle(.close)
        #expect(focus.holder == nil)
        #expect(harness.panels.last?.isVisible == false)
        await harness.stop()
    }

    @Test("when another surface takes the keyboard the panel closes; when the panel opens, the other yields")
    func yielding() async throws {
        try await start()
        var otherIsOpen = false
        func openOther(_ id: FocusSurfaceID) {
            otherIsOpen = true
            focus.acquire(id) { otherIsOpen = false }
        }

        harness.handle.showPanel()
        openOther(.command)
        #expect(focus.holder == .command)
        #expect(harness.panels.last?.isVisible == false, "the panel closed when it lost the keyboard")
        #expect(!harness.handle.isPanelVisible)

        harness.handle.showPanel()
        #expect(focus.holder == .clipboard)
        #expect(!otherIsOpen, "the palette was told to close first")

        // The Island engaging Escape is one more surface.
        openOther(.island)
        #expect(!harness.handle.isPanelVisible)
        #expect(focus.holder == .island)

        // The panel closing later must not take the keyboard from whoever has it now.
        harness.handle.hidePanel()
        #expect(focus.holder == .island)
        await harness.stop()
    }

    @Test("stopping the module with the panel open gives the keyboard back")
    func stopReleases() async throws {
        try await start()
        harness.handle.showPanel()
        #expect(focus.holder == .clipboard)
        await harness.stop()
        #expect(focus.holder == nil)
        #expect(harness.panels.last?.isVisible == false)

        // Sleep does not need to close it: the monitor stops, the panel is the user's.
        try await start()
        harness.handle.showPanel()
        await harness.module?.suspend()
        #expect(focus.holder == .clipboard)
        await harness.stop()
        #expect(focus.holder == nil)
    }

    // MARK: Actions

    @Test("actions carry what a caller must know: category, keywords, destructive, privacy")
    func metadata() async throws {
        try await start()
        let actions = harness.actions.actions
        #expect(Set(actions.map(\.id)) == [
            "clipboard.showHistory", "clipboard.togglePause", "clipboard.pause", "clipboard.resume", "clipboard.clear",
        ])
        for action in actions {
            #expect(action.owner == .clipboard && action.category == .clipboard, "\(action.id)")
            #expect(action.subtitle?.isEmpty == false && !action.keywords.isEmpty, "\(action.id)")
        }
        // Only the erase is destructive.
        #expect(actions.filter(\.isDestructive).map(\.id) == ["clipboard.clear"])
        // Whatever can start recording again affects privacy; pausing does not.
        #expect(Set(actions.filter(\.affectsPrivacy).map(\.id)) == ["clipboard.togglePause", "clipboard.resume"])
        await harness.stop()
        #expect(harness.actions.actions.isEmpty)
    }

    @Test("pause and resume are each available only when they would do something")
    func pauseAndResume() async throws {
        try await start()
        let registry = harness.actions
        #expect(registry.availability(of: "clipboard.pause") == .available)
        #expect(registry.availability(of: "clipboard.resume") == .unavailable(reason: "Clipboard capture is not paused"))
        #expect(await registry.run("clipboard.resume") == .unavailable(reason: "Clipboard capture is not paused"))

        #expect(await registry.run("clipboard.pause") == .success(message: "Clipboard capture paused"))
        #expect(harness.handle.isPaused && harness.scheduler.activeRepeating.isEmpty)
        #expect(registry.availability(of: "clipboard.pause") == .unavailable(reason: "Clipboard capture is already paused"))
        #expect(registry.availability(of: "clipboard.resume") == .available)

        #expect(await registry.run("clipboard.resume") == .success(message: "Clipboard capture resumed"))
        #expect(!harness.handle.isPaused && harness.scheduler.activeRepeating.count == 1)
        await harness.stop()
    }

    @Test("clear: unavailable when empty, cancelled when declined, done when confirmed")
    func clear() async throws {
        try await start()
        let registry = harness.actions
        #expect(registry.availability(of: "clipboard.clear") == .unavailable(reason: "The clipboard history is empty"))
        #expect(await registry.run("clipboard.clear") == .unavailable(reason: "The clipboard history is empty"))
        #expect(harness.confirmClearCount == 0, "nothing to erase: the user is not even asked")

        await harness.userCopies("first")
        await harness.userCopies("second")
        #expect(harness.handle.itemCount == 2)
        #expect(registry.availability(of: "clipboard.clear") == .available)

        harness.confirmClearAnswer = false
        #expect(await registry.run("clipboard.clear") == .cancelled)
        #expect(harness.confirmClearCount == 1)
        #expect(harness.handle.itemCount == 2, "declined: nothing was erased")

        harness.confirmClearAnswer = true
        #expect(await registry.run("clipboard.clear") == .success(message: "Clipboard history cleared"))
        #expect(harness.confirmClearCount == 2)
        #expect(harness.handle.itemCount == 0)
        #expect(await harness.items().isEmpty)
        await harness.stop()
    }

    @Test("showing the history answers success and takes the keyboard")
    func showHistory() async throws {
        try await start()
        #expect(await harness.actions.run("clipboard.showHistory") == .success())
        #expect(harness.handle.isPanelVisible && focus.holder == .clipboard)
        await harness.stop()
        #expect(await harness.actions.run("clipboard.showHistory") == .unavailable(reason: "This action is not available"))
    }
}

/// The history window takes the keyboard without making MONO the active
/// application, so closing it leaves the user where they were. What can be
/// checked without putting a window on screen is checked here; that the
/// previous application really gets its key window back is for a person.
@MainActor
@Suite("Clipboard: the history window and the application in front")
struct ClipboardWindowFocusTests {
    @Test("the panel can be key, never main, and is a non-activating panel")
    func panelKind() {
        let panel = ClipboardPanel()
        #expect(panel.canBecomeKey)
        #expect(!panel.canBecomeMain)
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(!panel.hidesOnDeactivate)
        #expect(panel.level == .floating)
        #expect(panel.collectionBehavior.contains(.transient))
        panel.close()
    }

    @Test("showing and hiding the panel never activates MONO: the controller has no such call")
    func controllerDoesNotActivate() throws {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/MonoClipboard/ClipboardPanelController.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        #expect(source.contains("makeKeyAndOrderFront"))
        for call in ["NSApp.activate", "activate(ignoringOtherApps", ".activate(", "setActivationPolicy", "orderFrontRegardless"] {
            #expect(!source.contains(call), "ClipboardPanelController calls \(call)")
        }
    }

    @Test("after the erase confirmation, the application that was in front gets the keyboard back; MONO Control keeps it")
    func confirmationRestoresThePreviousApplication() throws {
        let mono = NSRunningApplication.current
        #expect(ClipboardClearConfirmation.previousApplicationToRestore(frontmost: nil, current: mono) == nil)
        // MONO was already in front (the user is in MONO Control): nothing to give back.
        #expect(ClipboardClearConfirmation.previousApplicationToRestore(frontmost: mono, current: mono) == nil)
        // Any other running application stands in for "the one in front". Only its identity is read.
        let other = try #require(NSWorkspace.shared.runningApplications.first { $0 != mono && !$0.isTerminated })
        #expect(ClipboardClearConfirmation.previousApplicationToRestore(frontmost: other, current: mono) == other)
    }
}

/// Decision D19: the Accessibility permission, which MONO Windows asks for,
/// never benefits Clipboard. Clipboard puts an item back on the pasteboard
/// and the user pastes with ⌘V; it never types or pastes into another
/// application, whether or not MONO happens to be trusted for Accessibility.
///
/// These checks are deliberately blunt. They fail the day someone adds a
/// paste path, and the only way to make them pass again is to add the
/// explicit, off-by-default setting they look for (and to update this test
/// and `docs/clipboard.md` on purpose).
@Suite("Clipboard: no paste into other applications (D19)")
struct ClipboardNoPasteGuardTests {
    /// Ways a process can make another application paste or type.
    static let pasteMechanisms = [
        "CGEvent(", "CGEventPost", "CGEventCreateKeyboardEvent", ".post(tap", "postToPid",
        "AXUIElement", "AXIsProcessTrusted", "kAXFocused", "NSAppleScript", "OSAScript", "osascript",
        "tell application", "keystroke", "IOHIDPostEvent", "NSEvent.keyEvent(",
    ]

    /// The setting a paste feature would have to be behind: a Clipboard
    /// preference with "paste" in its name, off by default.
    static let explicitSetting = #"PreferenceKey\("clipboard\.[A-Za-z.]*[Pp]aste[A-Za-z.]*", default: false\)"#

    /// `PermissionKind.accessibility`, however it is written.
    static let accessibilityPermission = #"\.accessibility\b"#

    private static var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Every source file that belongs to Clipboard: the module, and the
    /// adapters the app shell keeps for it.
    private static func clipboardSources() throws -> [(name: String, text: String)] {
        let manager = FileManager.default
        var files: [URL] = []
        let module = root.appendingPathComponent("Sources/MonoClipboard")
        files += try manager.contentsOfDirectory(at: module, includingPropertiesForKeys: nil)
        let app = root.appendingPathComponent("Sources/MonoApp")
        files += try manager.contentsOfDirectory(at: app, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("Clipboard") }
        return try files.filter { $0.pathExtension == "swift" }
            .map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }

    @Test("no Clipboard source posts events, drives another application or asks about Accessibility, unless behind its own setting")
    func noPastePath() throws {
        let sources = try Self.clipboardSources()
        #expect(sources.count >= 12, "the Clipboard sources were not found: the guard would pass on nothing")
        #expect(sources.contains { $0.name == "ClipboardSettings.swift" })

        var found: [String] = []
        for source in sources {
            for mechanism in Self.pasteMechanisms where source.text.contains(mechanism) {
                found.append("\(source.name): \(mechanism)")
            }
            // The permission that would make pasting possible is never
            // consulted. (`.accessibilityLabel` and the other SwiftUI
            // modifiers are longer words and do not match.)
            for line in source.text.split(separator: "\n")
            where line.range(of: Self.accessibilityPermission, options: .regularExpression) != nil {
                found.append("\(source.name): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }

        let settings = try #require(sources.first { $0.name == "ClipboardSettings.swift" }).text
        let hasExplicitSetting = settings.range(of: Self.explicitSetting, options: .regularExpression) != nil
        #expect(
            found.isEmpty || hasExplicitSetting,
            """
            A way to paste into other applications appeared in Clipboard without a setting of its own \
            (decision D19): \(found.joined(separator: "; ")). Pasting must be the user's explicit choice, \
            off by default, never a side effect of MONO Windows having been granted Accessibility.
            """
        )
        #expect(!hasExplicitSetting, "a paste setting now exists: review this guard and docs/clipboard.md on purpose")
    }

    @Test("the guard itself recognises a paste path and the setting that would allow it")
    func guardWorks() {
        let offending = "let event = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: true)"
        #expect(Self.pasteMechanisms.contains { offending.contains($0) })
        #expect("if AXIsProcessTrusted() { paste() }".contains("AXIsProcessTrusted"))
        let allowed = #"static let pastes = PreferenceKey("clipboard.pastesIntoFrontApp", default: false)"#
        #expect(allowed.range(of: Self.explicitSetting, options: .regularExpression) != nil)
        let onByDefault = #"static let pastes = PreferenceKey("clipboard.pastesIntoFrontApp", default: true)"#
        #expect(onByDefault.range(of: Self.explicitSetting, options: .regularExpression) == nil)
        #expect("permissions.status(of: .accessibility) == .granted".range(of: Self.accessibilityPermission, options: .regularExpression) != nil)
        #expect(".accessibilityLabel(\"Search history\")".range(of: Self.accessibilityPermission, options: .regularExpression) == nil)
        // What Clipboard legitimately uses today is not mistaken for one.
        #expect(!Self.pasteMechanisms.contains { "CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)".contains($0) })
    }

    @Test("the Clipboard module asks for no permission at all, and its environment has no way to look one up")
    @MainActor
    func noPermission() {
        let descriptor = ModuleCatalog.all.first { $0.id == .clipboard }
        #expect(descriptor?.requiredPermissions.isEmpty == true)
        #expect(descriptor?.optionalPermissions.isEmpty == true)

        // `ClipboardEnvironment` is everything the module takes from outside:
        // nothing in it can answer "is Accessibility granted?".
        let environment = ClipboardEnvironment(
            pasteboard: FakePasteboard(), scheduler: ManualScheduler(),
            frontmostApp: { nil }, secondsSinceUserInput: { 0 },
            makePanel: { FakePanel(model: $0) }, confirmClear: { false }
        )
        let members = Mirror(reflecting: environment).children
        #expect(members.count >= 8)
        #expect(!members.contains { $0.value is any PermissionProviding })
        #expect(!members.contains { ($0.label ?? "").lowercased().contains("permission") })
    }
}

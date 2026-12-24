// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import MonoClipboard
import MonoCommand
import MonoCore
import MonoWindows
import Testing
@testable import MonoApp

// Iteration 03, wave 2. Command reaching into Windows and Clipboard through
// the action registry, the keyboard arbiter and the adapters of `MonoApp`.
// The palette is driven as a person drives it: opened, typed into, Return.
// Fakes on both sides: no window is moved, no application is asked anything.

@MainActor
@Suite("Integration · Command → Windows")
struct CommandWindowsIntegrationTests {
    /// The left half of the fake display, in Accessibility coordinates.
    static let leftHalf = CGRect(x: 0, y: 25, width: 720, height: 875)

    @Test("a layout run from the palette places the window that was in front before the palette opened")
    func targetIsThePreviousApplication() async throws {
        let rig = WiringRig()
        await rig.start(windows: true, accessibility: true)
        let editorBefore = rig.editorWindow.frame
        let browserBefore = rig.browserWindow.frame

        try await rig.openPalette(typing: "left half")
        #expect(rig.services.command.originApplication == WiringRig.editor)
        #expect(rig.row("windows.leftHalf")?.block == nil)

        // Something else comes forward while the palette is open. Without
        // the hand-over, "the window in front" would now be this one.
        rig.bringToFront(WiringRig.browser)
        try await rig.pressReturn(on: "windows.leftHalf")

        #expect(rig.editorWindow.frame == Self.leftHalf, "was \(editorBefore), is \(rig.editorWindow.frame)")
        #expect(rig.browserWindow.frame == browserBefore)
        #expect(rig.browserWindow.writes == 0)
        // Reported: the palette closed on success, and Windows recorded what it did.
        #expect(!rig.commandPanel.isVisible && rig.focus.holder == nil)
        #expect(rig.services.windows.lastOutcome?.title == "Left Half")
        #expect(rig.services.windows.lastOutcome?.outcome == .placed)
        #expect(rig.services.command.usage.recentCount == 1)
        // With the palette closed nothing is designated: Windows is back to "in front".
        #expect(rig.services.command.originApplication == nil)
        #expect(rig.services.windows.designatedApplication?() == nil)
        await rig.finish()
    }

    @Test("MONO coming forward while the palette is open does not change the target, and MONO is never placed")
    func monoInFrontMeanwhile() async throws {
        let rig = WiringRig()
        await rig.start(windows: true, accessibility: true)
        try await rig.openPalette(typing: "right half")
        // MONO itself is now the active application (say, MONO Control was clicked).
        rig.bringToFront(CommandAppReference(processIdentifier: 1, bundleIdentifier: "studio.sedra.mono.tests"))
        #expect(rig.row("windows.rightHalf")?.block == nil, "the row follows the designated application, not MONO")
        try await rig.pressReturn(on: "windows.rightHalf")
        #expect(rig.editorWindow.frame == CGRect(x: 720, y: 25, width: 720, height: 875))
        #expect(rig.browserWindow.writes == 0)
        await rig.finish()
    }

    @Test("without the adapter the same sequence places the wrong window: the test above can fail")
    func controlWithoutAdapter() async throws {
        let rig = WiringRig()
        await rig.start(windows: true, accessibility: true)
        rig.services.windows.designatedApplication = nil
        try await rig.openPalette(typing: "left half")
        rig.bringToFront(WiringRig.browser)
        try await rig.pressReturn(on: "windows.leftHalf")
        #expect(rig.browserWindow.frame == Self.leftHalf)
        #expect(rig.editorWindow.writes == 0)
        await rig.finish()
    }

    @Test("opened over MONO itself, the palette shows the layouts blocked and Return explains instead of moving anything")
    func openedOverMONO() async throws {
        let rig = WiringRig()
        await rig.start(windows: true, accessibility: true)
        rig.bringToFront(CommandAppReference(processIdentifier: 1, bundleIdentifier: "studio.sedra.mono.tests"))
        let model = try await rig.openPalette(typing: "left half")
        #expect(rig.row("windows.leftHalf")?.block == .unavailable(reason: "MONO does not move its own windows"))
        // Another application comes forward: still not the one the user came from.
        rig.bringToFront(WiringRig.browser)
        try await rig.pressReturn(on: "windows.leftHalf")
        #expect(model.level == .notice)
        #expect(model.notice?.kind == .unavailable)
        #expect(model.notice?.message == "MONO does not move its own windows")
        #expect(rig.system.writeCount == 0)
        #expect(rig.commandPanel.isVisible, "the palette stays to say why")
        await rig.finish()
    }

    @Test("the application the user came from quit meanwhile: nothing else is placed in its stead")
    func originQuit() async throws {
        let rig = WiringRig()
        await rig.start(windows: true, accessibility: true)
        let model = try await rig.openPalette(typing: "left half")
        rig.system.quit(pid: WiringRig.editorPID)
        rig.bringToFront(WiringRig.browser)
        try await rig.pressReturn(on: "windows.leftHalf")
        #expect(model.level == .notice)
        #expect(model.notice?.message == "No window to place")
        #expect(rig.browserWindow.writes == 0)
        await rig.finish()
    }

    @Test("the layout picker asked from the palette is summoned over the previous application's window, and the palette closes first")
    func pickerFromPalette() async throws {
        let rig = WiringRig()
        await rig.start(windows: true, accessibility: true)
        try await rig.openPalette(typing: "choose a layout")
        rig.bringToFront(WiringRig.browser)
        try await rig.pressReturn(on: "windows.showPicker")

        #expect(rig.windowsPanel.showsPicker && !rig.commandPanel.isVisible)
        #expect(rig.focus.holder == .windowsPicker)
        #expect(rig.overlaps.isEmpty, "\(rig.overlaps)")
        #expect(rig.shown == ["command", "windows"])
        #expect(rig.system.writeCount == 0, "choosing has not happened yet")

        // Return in the picker applies its selection to the window captured.
        guard case .picker(let picker) = rig.windowsPanel.content else {
            Issue.record("no picker")
            return
        }
        // Each tile shows the shortcut in effect, as the shortcut centre has it.
        #expect(picker.keys(.leftHalf) == ["⌃", "⌥", "←"])
        rig.services.shortcuts.setCombo(nil, for: WindowLayout.leftHalf.shortcut.id)
        #expect(picker.keys(.leftHalf).isEmpty, "a shortcut taken away is not shown")
        _ = picker.handle(.confirm)
        #expect(rig.editorWindow.writes > 0)
        #expect(rig.browserWindow.writes == 0)
        #expect(!rig.windowsPanel.isVisible && rig.focus.holder == nil)
        await rig.finish()
    }

    @Test("without the permission, the layouts are listed as needing it, and Return leads to Windows' own explanation, not to silence")
    func permissionMissing() async throws {
        let rig = WiringRig()
        await rig.start(windows: true)
        let model = try await rig.openPalette(typing: "left half")
        #expect(rig.row("windows.leftHalf")?.block == .permissionRequired(.accessibility))

        try await rig.pressReturn(on: "windows.leftHalf")
        #expect(model.level == .notice)
        #expect(model.notice?.kind == .permission(.accessibility))
        #expect(model.noticeActionTitle == "Allow Access…", "the button says what it does: MONO's explanation comes first")
        #expect(rig.system.messageCount == 0, "nothing was asked of any application")
        #expect(rig.requester.requests.isEmpty && rig.openedSettings.isEmpty)

        // Return on the notice: Windows explains, with the keyboard.
        _ = model.handle(.activate)
        #expect(rig.windowsPanel.showsPermission)
        #expect(!rig.commandPanel.isVisible)
        #expect(rig.focus.holder == .windowsPicker)
        #expect(rig.overlaps.isEmpty, "\(rig.overlaps)")
        #expect(rig.requester.requests.isEmpty, "MONO's explanation is not the system's prompt")
        #expect(rig.openedSettings.isEmpty, "and the user is not dropped in System Settings")

        // From there, the two steps Windows offers, through the app's services.
        guard case .permission(let explanation) = rig.windowsPanel.content else {
            Issue.record("no explanation")
            return
        }
        await explanation.askSystem()
        #expect(rig.requester.requests == [.accessibility])
        explanation.openSystemSettings()
        #expect(rig.openedSettings == [.accessibility])

        // Granted in System Settings: the same command now runs, nothing restarted.
        rig.probe.set(.accessibility, .granted)
        explanation.close()
        try await rig.openPalette(typing: "left half")
        #expect(rig.row("windows.leftHalf")?.block == nil)
        try await rig.pressReturn(on: "windows.leftHalf")
        #expect(rig.editorWindow.frame == Self.leftHalf)
        await rig.finish()
    }

    @Test("the permission withdrawn between listing and Return is found out at Return")
    func permissionWithdrawnMeanwhile() async throws {
        let rig = WiringRig()
        await rig.start(windows: true, accessibility: true)
        let model = try await rig.openPalette(typing: "left half")
        #expect(rig.row("windows.leftHalf")?.block == nil)
        rig.probe.set(.accessibility, .notGranted)
        // The engine remembers the answer for a quarter of a second, for lists.
        try await Task.sleep(for: .milliseconds(300))
        try await rig.pressReturn(on: "windows.leftHalf")
        #expect(model.notice?.kind == .permission(.accessibility))
        #expect(rig.system.writeCount == 0)
        await rig.finish()
    }

    @Test("where a missing permission leads: Windows' explanation while Windows runs, System Settings otherwise")
    func permissionGuide() async {
        let rig = WiringRig()
        await rig.start()
        let guide = rig.services.permissionGuide
        // Windows is off: there is nobody to explain.
        #expect(guide.actionTitle(for: .accessibility) == "Open System Settings")
        guide.proceed(for: .accessibility)
        #expect(rig.openedSettings == [.accessibility] && !rig.windowsPanel.isVisible)

        await rig.modules.setEnabled(.windows, true)
        #expect(guide.actionTitle(for: .accessibility) == "Allow Access…")
        guide.proceed(for: .accessibility)
        #expect(rig.windowsPanel.showsPermission && rig.openedSettings == [.accessibility])
        // Every other permission is the system's to explain.
        for kind in [PermissionKind.calendar, .screenRecording, .inputMonitoring] {
            #expect(guide.actionTitle(for: kind) == "Open System Settings")
        }
        guide.proceed(for: .calendar)
        #expect(rig.openedSettings == [.accessibility, .calendar])
        await rig.finish()
    }

    @Test("every Windows action is listed by the palette under Windows, and Command's own are not")
    func listing() async throws {
        let rig = WiringRig()
        await rig.start(windows: true, accessibility: true)
        let profile = try #require(rig.services.windowsSettings.addProfile(named: "Morning"))
        rig.services.windowsSettings.addAssignment(to: profile.id, bundleID: "com.example.editor")

        let windowsActions = rig.actions.actions.filter { $0.owner == .windows }
        #expect(windowsActions.count == WindowLayout.allCases.count + 4 + 1, "layouts, picker, restore, undo, allow access, one profile")
        #expect(windowsActions.allSatisfy { $0.category == .windows && !$0.isDestructive && !$0.affectsPrivacy })

        let model = try await rig.openPalette(typing: "half")
        #expect(Set(model.results.compactMap { result -> String? in
            if case .action(let action) = result.payload { return action.id }
            return nil
        }).isSuperset(of: ["windows.leftHalf", "windows.rightHalf", "windows.topHalf", "windows.bottomHalf"]))

        model.query = "morning"
        await model.waitUntilIdle()
        #expect(rig.row(WorkProfile.actionID(for: profile.id)) != nil, "a profile is a command like another")
        model.query = "palette"
        await model.waitUntilIdle()
        #expect(rig.row("command.show") == nil && rig.row("command.toggle") == nil)
        await rig.finish()
    }
}

@MainActor
@Suite("Integration · Command → Clipboard")
struct CommandClipboardIntegrationTests {
    static let canary = "WIRINGCANARY7731"

    private func copy(_ text: String, in rig: WiringRig) async {
        let before = rig.services.clipboard.itemCount
        rig.pasteboard.copy(text)
        rig.scheduler.fire()
        _ = await rig.wait { rig.services.clipboard.itemCount == before + 1 }
    }

    @Test("Show Clipboard History from the palette: the palette closes, the history opens, one holder at every instant")
    func handOver() async throws {
        let rig = WiringRig()
        await rig.start(clipboard: true)
        try await rig.openPalette(typing: "clipboard history")
        #expect(rig.focus.holder == .command)
        try await rig.pressReturn(on: "clipboard.showHistory")

        #expect(rig.clipboardPanel.isVisible && !rig.commandPanel.isVisible)
        #expect(rig.focus.holder == .clipboard)
        #expect(rig.shown == ["command", "clipboard"])
        #expect(rig.overlaps.isEmpty, "\(rig.overlaps)")
        #expect(rig.keyboardSurfacesOnScreen == ["clipboard"])
        // The palette handed over: it does not pull the previous application forward.
        #expect(rig.workspace.activated.isEmpty)

        // And back: the palette's shortcut closes the history.
        rig.services.command.show()
        #expect(rig.commandPanel.isVisible && !rig.clipboardPanel.isVisible)
        #expect(rig.focus.holder == .command && rig.overlaps.isEmpty)
        rig.services.command.hide()
        #expect(rig.focus.holder == nil && rig.keyboardSurfacesOnScreen.isEmpty)
        await rig.finish()
    }

    @Test("Pause and Resume capture answer with what they did, and the palette shows the one that cannot run with its reason")
    func pauseAndResume() async throws {
        let rig = WiringRig()
        await rig.start(clipboard: true)
        var model = try await rig.openPalette(typing: "clipboard capture")
        #expect(rig.row("clipboard.pause")?.block == nil)
        if case .unavailable = rig.row("clipboard.resume")?.block {} else {
            Issue.record("Resume must be listed as unavailable while capture runs")
        }
        try await rig.pressReturn(on: "clipboard.pause")
        #expect(rig.services.clipboard.isPaused)
        #expect(!rig.commandPanel.isVisible, "a success closes the palette")

        model = try await rig.openPalette(typing: "clipboard capture")
        if case .unavailable = rig.row("clipboard.pause")?.block {} else {
            Issue.record("Pause must be listed as unavailable while paused")
        }
        // Return on the blocked one: its reason, and nothing changes.
        try await rig.pressReturn(on: "clipboard.pause")
        #expect(model.level == .notice && model.notice?.kind == .unavailable)
        #expect(model.notice?.message.isEmpty == false)
        #expect(rig.services.clipboard.isPaused)
        _ = model.handle(.escape)

        try await rig.pressReturn(on: "clipboard.resume")
        #expect(!rig.services.clipboard.isPaused && !rig.commandPanel.isVisible)

        // What the actions answer, read directly.
        if case .success(let message) = await rig.actions.run("clipboard.pause") {
            #expect(message?.isEmpty == false)
        } else {
            Issue.record("pause did not succeed")
        }
        if case .unavailable = await rig.actions.run("clipboard.pause") {} else {
            Issue.record("pausing twice must say it cannot")
        }
        await rig.finish()
    }

    @Test("what was copied never appears in the palette: not as a result, a subtitle, a suggestion or a recent")
    func noClipboardContent() async throws {
        let rig = WiringRig()
        await rig.start(clipboard: true)
        // Previews on the Island allowed: the most permissive the user can be.
        rig.services.clipboardSettings.showsPreviewOnIsland = true
        await copy("\(Self.canary) rendez-vous jeudi", in: rig)
        await copy("https://example.com/\(Self.canary)", in: rig)
        #expect(rig.services.clipboard.itemCount == 2)
        #expect(rig.services.clipboard.latest?.preview?.contains(Self.canary) == true, "the history itself holds it")

        let model = try await rig.openPalette()
        var seen: [String] = []
        func collect() {
            for result in model.results {
                seen.append(result.id)
                seen.append(result.title)
                seen.append(result.subtitle ?? "")
            }
        }
        collect()
        for query in ["WIRING", Self.canary, "rendez-vous", "jeudi", "example.com", "clipboard", "history", "copied", "paste"] {
            model.query = query
            await model.waitUntilIdle()
            collect()
        }
        #expect(!seen.isEmpty, "the palette did list commands")
        #expect(!seen.contains { $0.localizedCaseInsensitiveContains(Self.canary) || $0.localizedCaseInsensitiveContains("rendez-vous") })

        // Only what was typed reached the file index: Command asked the
        // index for the user's own words, never for clipboard content it
        // could not have.
        #expect(rig.files.requests.allSatisfy { ["WIRING", Self.canary, "rendez-vous", "jeudi", "example.com", "clipboard", "history", "copied", "paste"].contains($0.text) })

        // Running the history from the palette remembers a command identifier, nothing else.
        model.query = "clipboard history"
        await model.waitUntilIdle()
        try await rig.pressReturn(on: "clipboard.showHistory")
        let stored = rig.preferences.allKeys().filter { $0.hasPrefix("command.") }
        for key in stored {
            let text = rig.preferences.string(forKey: key) ?? rig.preferences.data(forKey: key).flatMap { String(data: $0, encoding: .utf8) } ?? ""
            #expect(!text.contains(Self.canary), "\(key)")
        }
        #expect(rig.commandPasteboard.written.isEmpty)
        await rig.finish()
    }

    @Test("clearing the history from the palette asks once, by the action's own confirmation")
    func clearConfirmsOnce() async throws {
        let rig = WiringRig()
        await rig.start(clipboard: true)
        await copy("to be cleared", in: rig)
        #expect(rig.actions.action("clipboard.clear")?.confirmsItself == true)

        let model = try await rig.openPalette(typing: "clear clipboard")
        // Declined in the action's own dialog: no second question from the palette, nothing erased.
        rig.confirmsClear = false
        try await rig.pressReturn(on: "clipboard.clear")
        #expect(model.level == .results && model.confirmation == nil)
        #expect(rig.services.clipboard.itemCount == 1)

        rig.confirmsClear = true
        try await rig.pressReturn(on: "clipboard.clear")
        #expect(await rig.wait { rig.services.clipboard.itemCount == 0 })
        await rig.finish()
    }
}

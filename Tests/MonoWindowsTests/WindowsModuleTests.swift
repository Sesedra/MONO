// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import CoreGraphics
import Foundation
import MonoCore
import Testing
@testable import MonoWindows

@MainActor
@Suite("Windows module: registration and lifetime")
struct WindowsModuleLifetimeTests {
    @Test("the module starts without the permission, asks for nothing and touches nothing")
    func startsWithoutPermission() async throws {
        let rig = WindowsRig(trusted: false)
        rig.system.frontWindow()
        try await rig.start()
        #expect(rig.handle.isRunning)
        #expect(rig.handle.permission == .notGranted)
        #expect(rig.permissions.requests.isEmpty)
        #expect(rig.system.accessibilityCalls.isEmpty)
        #expect(rig.panelsMade == 0 && rig.overlaysMade == 0)
        #expect(rig.actions.actions.count == WindowLayout.allCases.count + 4)
        #expect(rig.shortcuts.registered.count == WindowLayout.allCases.count + 3)
    }

    @Test("one action per layout, in the Windows category, with words a palette can match")
    func actions() async throws {
        let rig = WindowsRig()
        try await rig.start()
        for layout in WindowLayout.allCases {
            let action = try #require(rig.actions.action("windows.\(layout.rawValue)"))
            #expect(action.title == layout.title)
            #expect(action.category == .windows && action.owner == .windows)
            #expect(action.keywords.contains("window"))
            #expect(!action.isDestructive && !action.affectsPrivacy)
        }
        #expect(rig.actions.action("windows.leftHalf")?.keywords.contains("left") == true)
        #expect(rig.actions.action("windows.maximise")?.keywords.contains("maximize") == true)
        for id in ["windows.showPicker", "windows.restore", "windows.undo", "windows.allowAccess"] {
            #expect(rig.actions.action(id)?.category == .windows)
        }
        #expect(Set(rig.actions.actions.map(\.id)).count == rig.actions.actions.count)
    }

    @Test("every symbol name exists in SF Symbols")
    func symbols() async throws {
        let rig = WindowsRig()
        try await rig.start()
        for action in rig.actions.actions {
            #expect(NSImage(systemSymbolName: action.symbolName, accessibilityDescription: nil) != nil, "\(action.symbolName)")
        }
    }

    @Test("default shortcuts: a small conventional set, none taken by another part of MONO")
    func shortcuts() async throws {
        let rig = WindowsRig()
        try await rig.start()
        func combo(_ id: String) -> KeyCombo? { rig.shortcuts.registered[ShortcutID(id)]?.defaultCombo }
        let controlOption: KeyCombo.Modifiers = [.control, .option]
        #expect(combo("windows.leftHalf") == KeyCombo(keyCode: 123, modifiers: controlOption))
        #expect(combo("windows.rightHalf") == KeyCombo(keyCode: 124, modifiers: controlOption))
        #expect(combo("windows.bottomHalf") == KeyCombo(keyCode: 125, modifiers: controlOption))
        #expect(combo("windows.topHalf") == KeyCombo(keyCode: 126, modifiers: controlOption))
        #expect(combo("windows.maximise") == KeyCombo(keyCode: 36, modifiers: controlOption))
        #expect(combo("windows.centre") == KeyCombo(keyCode: 8, modifiers: controlOption))
        #expect(combo("windows.restore") == KeyCombo(keyCode: 51, modifiers: controlOption))
        #expect(combo("windows.showPicker") == KeyCombo(keyCode: 13, modifiers: controlOption))
        #expect(combo("windows.nextDisplay") == KeyCombo(keyCode: 124, modifiers: [.control, .option, .command]))
        #expect(combo("windows.previousDisplay") == KeyCombo(keyCode: 123, modifiers: [.control, .option, .command]))
        // Thirds, quarters and undo are registered, so they can be assigned, and unbound.
        for id in ["leftThird", "centreThird", "rightThird", "leftTwoThirds", "rightTwoThirds",
                   "topLeft", "topRight", "bottomLeft", "bottomRight", "undo"] {
            let definition = try #require(rig.shortcuts.registered[ShortcutID("windows.\(id)")])
            #expect(definition.defaultCombo == nil)
        }
        let defaults = rig.shortcuts.registered.values.compactMap(\.defaultCombo)
        #expect(Set(defaults).count == defaults.count, "no two Windows shortcuts share a combination")
        #expect(defaults.allSatisfy { $0.isValidGlobalShortcut })
        // ⌃⌥I, ⌃⌥O, ⌃⌥V and ⌃⌥Space belong to the Island, Clipboard and Command.
        let taken: [UInt32] = [34, 31, 9, 49]
        #expect(!defaults.contains { $0.modifiers == controlOption && taken.contains($0.keyCode) })
        #expect(rig.shortcuts.registered.values.allSatisfy { $0.owner == .windows })
    }

    @Test("stopping removes every action and shortcut and leaves nothing on screen or in memory")
    func stop() async throws {
        let rig = WindowsRig()
        rig.system.frontWindow()
        let profile = try #require(rig.settings.addProfile(named: "Montage"))
        rig.settings.addAssignment(to: profile.id, bundleID: Fixture.editor)
        try await rig.start()
        rig.shortcuts.press(ShortcutID("windows.leftHalf"))
        #expect(rig.handle.canUndo)
        #expect(rig.handle.showPicker() == .success())
        #expect(rig.panel.isVisible && rig.overlay.isVisible && rig.focus.holds(.windowsPicker))
        let service = try #require(rig.module.service)

        await rig.module.stop()
        #expect(rig.actions.actions.isEmpty)
        #expect(rig.shortcuts.registered.isEmpty)
        #expect(!rig.panel.isVisible && !rig.overlay.isVisible)
        #expect(rig.focus.holder == nil)
        #expect(service.isQuiescent)
        #expect(service.engine.historyCounts.windows == 0 && !service.engine.canUndo)
        #expect(!rig.handle.isRunning && !rig.handle.isSurfaceVisible && !rig.handle.canUndo)
        #expect(rig.settings.onProfilesChange == nil)
        #expect(rig.module.service == nil)
        #expect(rig.handle.place(.leftHalf) == .unavailable(reason: "Windows is off"))
        #expect(rig.handle.showPicker() == .unavailable(reason: "Windows is off"))
        #expect(await rig.handle.runProfile(profile.id) == .unavailable(reason: "Windows is off"))
        // Editing profiles while the module is off registers nothing.
        rig.settings.addProfile(named: "Autre")
        #expect(rig.actions.actions.isEmpty)
        // Stopping twice is harmless.
        await rig.module.stop()
    }

    @Test("the picker says whose window it would place")
    func pickerSubject() async throws {
        let rig = WindowsRig()
        rig.system.frontWindow()
        try await rig.start()
        rig.handle.showPicker()
        guard case .picker(let picker) = rig.panel.content else {
            Issue.record("the picker is not shown")
            return
        }
        let bundleID = try #require(rig.system.frontmostApplication()?.bundleID)
        #expect(picker.subject == WindowsPickerModel.Subject(name: try #require(Fixture.names[bundleID]), bundleID: bundleID))
    }

    @Test("the scope alone is enough to close the surfaces if stop were skipped")
    func scopeTeardown() async throws {
        let rig = WindowsRig()
        rig.system.frontWindow()
        try await rig.start()
        rig.handle.showPicker()
        let service = try #require(rig.module.service)
        rig.scope.cancelAll()
        #expect(service.isQuiescent)
        #expect(!rig.panel.isVisible && !rig.overlay.isVisible && !rig.handle.isRunning)
        #expect(rig.settings.onProfilesChange == nil)
    }

    @Test("suspending closes the surfaces and refuses actions until resumed")
    func suspend() async throws {
        let rig = WindowsRig()
        let window = rig.system.frontWindow()
        try await rig.start()
        rig.handle.showPicker()
        await rig.module.suspend()
        let service = try #require(rig.module.service)
        #expect(service.isQuiescent)
        #expect(!rig.panel.isVisible && !rig.overlay.isVisible && rig.focus.holder == nil)
        rig.system.resetCalls()
        #expect(rig.handle.place(.leftHalf) == .unavailable(reason: "Windows is paused"))
        #expect(rig.handle.showPicker() == .unavailable(reason: "Windows is paused"))
        #expect(rig.system.calls.isEmpty)
        await rig.module.resume()
        #expect(rig.handle.place(.leftHalf) == .success())
        #expect(rig.system.appKitFrame(of: window).width == 720)
    }

    @Test("a profile action is offered per profile and follows renames and deletions")
    func profileActions() async throws {
        let rig = WindowsRig()
        let first = try #require(rig.settings.addProfile(named: "Design"))
        try await rig.start()
        let id = "windows.profile.\(first.id.uuidString.lowercased())"
        #expect(rig.actions.action(id)?.title == "Design")
        #expect(rig.actions.action(id)?.category == .windows)

        let second = try #require(rig.settings.addProfile(named: "Lecture"))
        #expect(rig.actions.action(second.actionID)?.title == "Lecture")
        rig.settings.renameProfile(first.id, to: "Maquettes")
        #expect(rig.actions.action(id)?.title == "Maquettes")
        rig.settings.deleteProfile(first.id)
        #expect(rig.actions.action(id) == nil)
        #expect(rig.actions.actions.filter { $0.id.hasPrefix("windows.profile.") }.count == 1)
    }
}

@MainActor
@Suite("Windows module: actions, results and events")
struct WindowsModuleActionTests {
    @Test("a layout action places the window in front, answers success and publishes the event")
    func layoutAction() async throws {
        let rig = WindowsRig()
        let window = rig.system.frontWindow()
        try await rig.start()
        #expect(rig.actions.availability(of: "windows.rightHalf") == .available)
        #expect(await rig.actions.run("windows.rightHalf") == .success())
        #expect(rig.system.appKitFrame(of: window) == CGRect(x: 720, y: 70, width: 720, height: 805))
        #expect(rig.placed == [WindowDidPlaceEvent(layoutTitle: "Right Half", outcome: .placed)])
        #expect(rig.handle.lastOutcome == WindowsHandle.LastOutcome(title: "Right Half", outcome: .placed))
        #expect(rig.handle.diagnostics.placements == 1)
        #expect((rig.handle.diagnostics.lastDuration ?? 0) > 0)
        #expect(rig.handle.canUndo)
    }

    @Test("a constrained placement is a success with an explanation, and the event says constrained")
    func constrained() async throws {
        let rig = WindowsRig()
        rig.system.frontWindow().minSize = CGSize(width: 900, height: 200)
        try await rig.start()
        #expect(await rig.actions.run("windows.leftThird")
            == .success(message: "The application keeps this window wider than the layout"))
        #expect(rig.placed.map(\.outcome) == [.constrained])
    }

    @Test("failures are truthful: unavailable, failed, each with its reason and the right event")
    func failures() async throws {
        let rig = WindowsRig()
        let window = rig.system.frontWindow()
        try await rig.start()
        window.isFullScreen = true
        #expect(await rig.actions.run("windows.leftHalf") == .unavailable(reason: "The window is in full screen"))
        #expect(rig.placed.isEmpty, "nothing was attempted on the window")
        window.isFullScreen = false
        window.ignoresRequests = true
        #expect(await rig.actions.run("windows.leftHalf") == .failed(message: "The application left the window where it was"))
        #expect(rig.placed == [WindowDidPlaceEvent(layoutTitle: "Left Half", outcome: .failed)])
        #expect(await rig.actions.run("windows.nextDisplay") == .unavailable(reason: "There is no other display"))
        #expect(await rig.actions.run("windows.undo") == .unavailable(reason: "Nothing to undo"))
        #expect(await rig.actions.run("windows.restore") == .unavailable(reason: "MONO has not moved this window"))
        #expect(await rig.actions.run("windows.unknown") == .unavailable(reason: "This action is not available"))
    }

    @Test("availability: the permission, then whether anything that is not MONO is in front")
    func availability() async throws {
        let rig = WindowsRig(trusted: false)
        try await rig.start()
        #expect(rig.actions.availability(of: "windows.leftHalf") == .permissionRequired(.accessibility))
        #expect(rig.actions.availability(of: "windows.showPicker") == .permissionRequired(.accessibility))
        #expect(rig.actions.availability(of: "windows.undo") == .permissionRequired(.accessibility))
        #expect(rig.actions.availability(of: "windows.allowAccess") == .available)
        #expect(await rig.actions.run("windows.leftHalf") == .permissionRequired(.accessibility))
        #expect(rig.system.accessibilityCalls.isEmpty)

        rig.system.trusted = true
        try await Task.sleep(for: .milliseconds(1))
        #expect(rig.actions.availability(of: "windows.allowAccess") == .unavailable(reason: "MONO already has the Accessibility permission"))
        #expect(rig.actions.availability(of: "windows.undo") == .unavailable(reason: "Nothing to undo"))
    }

    @Test("availability without a target, and with MONO itself in front")
    func availabilityTargets() async throws {
        let rig = WindowsRig()
        try await rig.start()
        #expect(rig.actions.availability(of: "windows.maximise") == .unavailable(reason: "No window to place"))
        rig.system.frontmostPID = rig.system.ownPID
        #expect(rig.actions.availability(of: "windows.maximise") == .unavailable(reason: "MONO does not move its own windows"))
        rig.system.frontWindow()
        #expect(rig.actions.availability(of: "windows.maximise") == .available)
        #expect(rig.actions.availability(of: "windows.nextDisplay") == .unavailable(reason: "There is no other display"))
        #expect(rig.system.accessibilityCalls.isEmpty)
    }

    @Test("restore and undo through their actions and shortcuts")
    func restoreAndUndo() async throws {
        let rig = WindowsRig()
        let start = CGRect(x: 200, y: 200, width: 800, height: 500)
        let window = rig.system.frontWindow(appKitFrame: start)
        try await rig.start()
        rig.shortcuts.press(ShortcutID("windows.leftHalf"))
        rig.shortcuts.press(ShortcutID("windows.maximise"))
        #expect(await rig.actions.run("windows.undo") == .success())
        #expect(rig.system.appKitFrame(of: window).width == 720)
        rig.shortcuts.press(.restoreWindow)
        #expect(rig.system.appKitFrame(of: window) == start)
        #expect(rig.placed.map(\.layoutTitle) == ["Left Half", "Maximise", "Undo Last Placement", "Restore Previous Position"])
        #expect(rig.placed.allSatisfy { $0.outcome == .placed })
    }

    @Test("nothing published, logged or persisted carries a title, an application or a profile name")
    func privacy() async throws {
        let rig = WindowsRig()
        let window = rig.system.frontWindow(bundleID: Fixture.editor)
        rig.system.launch(Fixture.browser, pid: 300)
        let browser = rig.system.addWindow(pid: 300, appKitFrame: CGRect(x: 100, y: 100, width: 600, height: 400), focus: true)
        browser.ignoresRequests = true
        let profile = try #require(rig.settings.addProfile(named: "Comptabilité privée"))
        rig.settings.addAssignment(to: profile.id, bundleID: Fixture.editor, placement: .layout(.leftHalf))
        rig.settings.addAssignment(to: profile.id, bundleID: Fixture.browser, placement: .layout(.rightHalf))
        rig.settings.addAssignment(to: profile.id, bundleID: Fixture.mail, placement: .layout(.maximise))
        try await rig.start()

        _ = await rig.actions.run("windows.leftHalf")
        window.ignoresRequests = true
        _ = await rig.actions.run("windows.rightHalf")
        rig.system.silent = [200]
        _ = await rig.actions.run("windows.topHalf")
        rig.system.silent = []
        let running = Task { await rig.handle.runProfile(profile.id) }
        for _ in 0..<200 where rig.panel.profile == nil { try await Task.sleep(for: .milliseconds(2)) }
        rig.panel.press(.confirm)
        _ = await running.value

        let forbidden = [Fixture.editor, Fixture.browser, Fixture.mail, "Comptabilité", Fixture.secretTitle]
            + Array(Fixture.names.values)
        #expect(!rig.logLines.isEmpty, "failures are logged")
        for line in rig.logLines {
            for word in forbidden { #expect(!line.contains(word), "log line: \(line)") }
        }
        for event in rig.placed {
            for word in forbidden { #expect(!event.layoutTitle.contains(word)) }
        }
        #expect(rig.placed.last?.layoutTitle == "Work Profile")
        // Preferences: the profile (name and bundle identifiers, by design) and nothing about what was in front.
        #expect(Set(rig.preferences.allKeys()) == ["windows.profiles"])
        let stored = String(data: try #require(rig.preferences.data(forKey: "windows.profiles")), encoding: .utf8) ?? ""
        for name in Fixture.names.values { #expect(!stored.contains(name)) }
        #expect(!stored.contains(Fixture.secretTitle))
    }

    @Test("the window system offers no way to read a title, and the sources never name one")
    func noTitleAccess() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/MonoWindows")
        let files = try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        #expect(files.count >= 8)
        let forbidden = [
            "kAXTitleAttribute", "AXTitle", "kAXValueAttribute", "kAXDocumentAttribute", "kAXChildrenAttribute",
            "kCGWindowName", "kAXDescriptionAttribute", "AXUIElementPerformAction", "AXObserver",
            "CGEvent", "_AXUIElementGetWindow", "CGSMainConnection", "SLS", "CGSSpace", "AXIsProcessTrustedWithOptions",
            "kAXFullScreenAttribute", "AXEnhancedUserInterface", "NSAppleScript", "SCShareableContent", "CGWindowListCreateImage",
        ]
        for file in files {
            let code = try String(contentsOf: file, encoding: .utf8)
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { line in line.range(of: "//").map { String(line[..<$0.lowerBound]) } ?? String(line) }
                .joined(separator: "\n")
            // The menu reader goes from a menu bar to its titles: their places, not their names.
            for word in forbidden where !(word == "kAXChildrenAttribute" && file.lastPathComponent == "MenuBarMenus.swift") {
                #expect(!code.contains(word), "\(file.lastPathComponent) uses \(word)")
            }
        }
        // The only attribute ever written: position and size.
        let ax = try String(contentsOf: sources.appendingPathComponent("AXWindowSystem.swift"), encoding: .utf8)
        #expect(ax.components(separatedBy: "AXUIElementSetAttributeValue(").count == 2)
        #expect(ax.components(separatedBy: "try set(").count == 3)
    }
}

@MainActor
@Suite("Windows module: the Accessibility permission")
struct WindowsPermissionFlowTests {
    @Test("the first action that needs it explains, in MONO's words, before any system prompt")
    func explainsFirst() async throws {
        let rig = WindowsRig(trusted: false)
        let window = rig.system.frontWindow()
        try await rig.start()
        rig.shortcuts.press(ShortcutID("windows.leftHalf"))
        let model = try #require(rig.panel.permission)
        #expect(rig.panel.isVisible)
        #expect(!model.isGranted && !model.hasAskedSystem)
        #expect(rig.permissions.requests.isEmpty, "explaining is not asking")
        #expect(rig.settingsOpened == 0)
        #expect(rig.system.accessibilityCalls.isEmpty)
        #expect(rig.system.writes(to: window).isEmpty)
        #expect(rig.placed.isEmpty)
        #expect(rig.handle.lastOutcome?.outcome == .failed(.permissionMissing))
        #expect(rig.focus.holds(.windowsPicker))

        // "Continue" is what lets the system prompt appear, once.
        await model.askSystem()
        #expect(rig.permissions.requests == [.accessibility])
        #expect(model.hasAskedSystem && !model.isGranted)
        await model.askSystem()
        #expect(rig.permissions.requests == [.accessibility, .accessibility])
        model.openSystemSettings()
        #expect(rig.settingsOpened == 1)
    }

    @Test("the explanation stays while the user is in System Settings, shows the real state, and Windows works when it arrives")
    func arrives() async throws {
        let rig = WindowsRig(trusted: false)
        let window = rig.system.frontWindow()
        try await rig.start()
        #expect(rig.handle.place(.leftHalf) == .permissionRequired(.accessibility))
        let model = try #require(rig.panel.permission)

        // The user goes to System Settings: the panel loses the keyboard and stays.
        rig.panel.onResignKey?()
        #expect(rig.panel.isVisible)
        #expect(rig.focus.holds(.windowsPicker), "still registered: another MONO surface opening would close it")

        // Granted there; coming back to any application refreshes the state.
        rig.system.trusted = true
        rig.panel.onApplicationChange?()
        #expect(model.isGranted)
        #expect(rig.handle.permission == .granted)
        model.close()
        #expect(!rig.panel.isVisible)

        #expect(rig.handle.place(.leftHalf) == .success())
        #expect(rig.system.appKitFrame(of: window).width == 720)
    }

    @Test("another MONO surface opening closes the explanation, even while the user is elsewhere")
    func explanationYields() async throws {
        let rig = WindowsRig(trusted: false)
        rig.system.frontWindow()
        try await rig.start()
        rig.shortcuts.press(ShortcutID("windows.leftHalf"))
        rig.panel.onResignKey?()
        #expect(rig.panel.isVisible)
        rig.focus.acquire(.command) {}
        #expect(!rig.panel.isVisible)
        #expect(rig.focus.holds(.command), "the newcomer holds the keyboard")
        #expect(!rig.handle.isSurfaceVisible)
    }

    @Test("a refusal leaves Windows running and everything else untouched")
    func refused() async throws {
        let rig = WindowsRig(trusted: false)
        rig.system.frontWindow()
        try await rig.start()
        rig.shortcuts.press(ShortcutID("windows.maximise"))
        let model = try #require(rig.panel.permission)
        await model.askSystem()
        rig.panel.press(.cancel)
        #expect(!rig.panel.isVisible && rig.focus.holder == nil)
        #expect(rig.handle.isRunning)
        #expect(rig.actions.actions.count == WindowLayout.allCases.count + 4)
        // Asked again by the next action: explained again, never prompted by itself.
        rig.shortcuts.press(ShortcutID("windows.maximise"))
        #expect(rig.panel.permission != nil)
        #expect(rig.permissions.requests == [.accessibility])
    }

    @Test("the picker, restore, undo and profiles all explain instead of acting")
    func everyEntryPoint() async throws {
        let rig = WindowsRig(trusted: false)
        rig.system.frontWindow()
        let profile = try #require(rig.settings.addProfile(named: "Bureau"))
        rig.settings.addAssignment(to: profile.id, bundleID: Fixture.editor)
        try await rig.start()
        #expect(rig.handle.showPicker() == .permissionRequired(.accessibility))
        #expect(rig.panel.permission != nil && rig.panel.picker == nil)
        rig.handle.dismissSurface()
        #expect(rig.handle.restore() == .permissionRequired(.accessibility))
        #expect(rig.handle.undo() == .permissionRequired(.accessibility))
        #expect(await rig.handle.runProfile(profile.id) == .permissionRequired(.accessibility))
        #expect(rig.panel.permission != nil)
        #expect(rig.system.accessibilityCalls.isEmpty)
        #expect(rig.permissions.requests.isEmpty)
        #expect(rig.panel.showCount == 2, "an explanation already on screen is not shown twice")
    }

    @Test("the action that opens the explanation is offered only while the permission is missing")
    func allowAccessAction() async throws {
        let rig = WindowsRig(trusted: false)
        try await rig.start()
        #expect(await rig.actions.run("windows.allowAccess") == .success())
        #expect(rig.panel.permission != nil)
        #expect(rig.permissions.requests.isEmpty)
    }

    @Test("the handle reads the real state and asks only when told to")
    func handle() async throws {
        let rig = WindowsRig(trusted: false)
        #expect(rig.handle.permission == .notGranted)
        rig.system.trusted = true
        #expect(rig.handle.permission == .notGranted, "a cached value until refreshed")
        #expect(rig.handle.refreshPermission() == .granted)
        #expect(rig.handle.permission == .granted)
        rig.system.trusted = false
        rig.permissions.grantsOnRequest = true
        #expect(await rig.handle.askSystemForPermission() == .granted)
        #expect(rig.permissions.requests == [.accessibility])
        rig.handle.openAccessibilitySettings()
        #expect(rig.settingsOpened == 1)
        // Not running: explaining needs the module's panel and does nothing without it.
        rig.handle.explainPermission()
        #expect(rig.panelsMade == 0)
    }
}

@MainActor
@Suite("Windows module: the layout picker")
struct WindowsPickerFlowTests {
    private func startedRig(displays: [WindowDisplay] = [Displays.laptop()]) async throws -> (WindowsRig, FakeWindow) {
        let rig = WindowsRig(system: FakeWindowSystem(displays: displays))
        let window = rig.system.frontWindow()
        try await rig.start()
        return (rig, window)
    }

    @Test("the target is captured before the picker takes the keyboard, and the preview never moves the window")
    func preview() async throws {
        let (rig, window) = try await startedRig()
        let before = window.frame
        rig.shortcuts.press(.showWindowsPicker)
        let model = try #require(rig.panel.picker)
        // Capture happened first: focused window, snapshot. Nothing since.
        #expect(rig.system.calls == [.focusedWindow(200), .snapshot(window.id)])
        #expect(rig.focus.holds(.windowsPicker))
        #expect(rig.handle.isSurfaceVisible)
        #expect(model.selection == .leftHalf)
        #expect(rig.overlay.frames == [CGRect(x: 0, y: 70, width: 720, height: 805)])

        rig.panel.press(.right)
        #expect(model.selection == .rightHalf)
        #expect(rig.overlay.frames == [CGRect(x: 720, y: 70, width: 720, height: 805)])
        rig.panel.press(.down)
        rig.panel.press(.down)
        #expect(model.selection == .topRight)
        #expect(rig.overlay.frames == [CGRect(x: 720, y: 473, width: 720, height: 402)])

        #expect(window.frame == before)
        #expect(rig.system.writes.isEmpty)
        #expect(rig.placed.isEmpty)
        #expect(rig.system.calls.count == 2, "moving the selection sends nothing to the application")
    }

    @Test("Return applies the selected layout, closes the picker and gives the keyboard back")
    func apply() async throws {
        let (rig, window) = try await startedRig()
        rig.handle.showPicker()
        rig.panel.press(.right)
        rig.panel.press(.confirm)
        #expect(rig.system.appKitFrame(of: window) == CGRect(x: 720, y: 70, width: 720, height: 805))
        #expect(!rig.panel.isVisible && !rig.overlay.isVisible)
        #expect(rig.focus.holder == nil)
        #expect(!rig.handle.isSurfaceVisible)
        #expect(rig.placed == [WindowDidPlaceEvent(layoutTitle: "Right Half", outcome: .placed)])
        // The target application never stopped being in front: nothing to activate.
        #expect(!rig.system.calls.contains { if case .activate = $0 { true } else { false } })
        #expect(rig.system.frontmostPID == 200)
    }

    @Test("Escape cancels and leaves the window untouched")
    func cancel() async throws {
        let (rig, window) = try await startedRig()
        let before = window.frame
        rig.handle.showPicker()
        rig.panel.press(.down)
        rig.panel.press(.cancel)
        #expect(window.frame == before)
        #expect(rig.system.writes.isEmpty)
        #expect(!rig.panel.isVisible && !rig.overlay.isVisible && rig.focus.holder == nil)
        #expect(rig.placed.isEmpty)
        #expect(!rig.handle.canUndo)
    }

    @Test("if MONO ended up in front, closing the picker gives the keyboard back to the target application")
    func restoresFocus() async throws {
        let (rig, _) = try await startedRig()
        rig.handle.showPicker()
        rig.system.frontmostPID = rig.system.ownPID
        rig.panel.press(.cancel)
        #expect(rig.system.calls.last == .activate(200))
        #expect(rig.system.frontmostPID == 200)
    }

    @Test("clicking elsewhere closes the picker without moving anything")
    func resignKey() async throws {
        let (rig, window) = try await startedRig()
        rig.handle.showPicker()
        rig.panel.onResignKey?()
        #expect(!rig.panel.isVisible && !rig.overlay.isVisible && rig.focus.holder == nil)
        #expect(rig.system.writes(to: window).isEmpty)
    }

    @Test("another MONO surface taking the keyboard closes the picker")
    func yields() async throws {
        let (rig, window) = try await startedRig()
        rig.handle.showPicker()
        var commandYielded = false
        rig.focus.acquire(.command) { commandYielded = true }
        #expect(!rig.panel.isVisible && !rig.overlay.isVisible)
        #expect(rig.focus.holds(.command), "the newcomer keeps the keyboard")
        #expect(rig.system.writes(to: window).isEmpty)
        // And the picker makes whoever holds the keyboard yield when it opens.
        rig.handle.showPicker()
        #expect(commandYielded)
        #expect(rig.focus.holds(.windowsPicker))
    }

    @Test("the window closed while the picker was open: the picker stays and says why; nothing else moves")
    func vanishedTarget() async throws {
        let (rig, window) = try await startedRig()
        let other = rig.system.addWindow(pid: 200, appKitFrame: CGRect(x: 60, y: 90, width: 500, height: 400), focus: false)
        rig.handle.showPicker()
        window.isClosed = true
        rig.system.focused[200] = other.id
        rig.panel.press(.confirm)
        let model = try #require(rig.panel.picker)
        #expect(model.failure == .windowClosed)
        #expect(rig.panel.isVisible)
        #expect(!rig.overlay.isVisible, "no preview of a placement that cannot happen")
        #expect(rig.system.writes.isEmpty)
        #expect(rig.placed == [WindowDidPlaceEvent(layoutTitle: "Left Half", outcome: .failed)])
        rig.panel.press(.cancel)
        #expect(!rig.panel.isVisible)
    }

    @Test("a second display adds the display row; unplugging it while open updates the preview")
    func displays() async throws {
        let (rig, _) = try await startedRig(displays: [Displays.laptop(), Displays.external(at: CGPoint(x: 1440, y: 0))])
        rig.handle.showPicker()
        let model = try #require(rig.panel.picker)
        #expect(model.rows.last == [.previousDisplay, .nextDisplay])
        model.select(.nextDisplay)
        #expect(rig.overlay.frames.first?.minX ?? 0 >= 1440)
        rig.system.displayList = [Displays.laptop()]
        rig.panel.onDisplayChange?()
        #expect(model.previewIssue == .noOtherDisplay)
        #expect(!rig.overlay.isVisible)
        rig.panel.press(.confirm)
        #expect(model.failure == .noOtherDisplay)
        #expect(rig.system.writes.isEmpty)
    }

    @Test("without a window in front the picker does not open, and says why")
    func noTarget() async throws {
        let rig = WindowsRig()
        try await rig.start()
        #expect(rig.handle.showPicker() == .unavailable(reason: "No window to place"))
        #expect(!rig.panel.isVisible && rig.focus.holder == nil)
        rig.system.frontmostPID = rig.system.ownPID
        #expect(rig.handle.showPicker() == .unavailable(reason: "MONO does not move its own windows"))
        #expect(rig.panelsMade == 0)
    }

    @Test("a layout shortcut pressed while the picker is open acts at once and closes the picker")
    func shortcutWhileOpen() async throws {
        let (rig, window) = try await startedRig()
        rig.handle.showPicker()
        rig.shortcuts.press(ShortcutID("windows.rightHalf"))
        #expect(rig.system.appKitFrame(of: window).minX == 720)
        #expect(!rig.panel.isVisible && !rig.overlay.isVisible && rig.focus.holder == nil)
        #expect(rig.placed.map(\.layoutTitle) == ["Right Half"])
    }

    @Test("asking for the picker while it is open keeps the same target")
    func alreadyOpen() async throws {
        let (rig, _) = try await startedRig()
        rig.handle.showPicker()
        rig.system.resetCalls()
        #expect(rig.handle.showPicker() == .success())
        #expect(rig.panel.showCount == 1)
        #expect(rig.system.calls.isEmpty)
    }
}

@MainActor
@Suite("Windows module: applying a profile")
struct WindowsProfileFlowTests {
    private func rigWithProfile() async throws -> (WindowsRig, WorkProfile, FakeWindow, FakeWindow) {
        let rig = WindowsRig()
        rig.system.launch(Fixture.editor, pid: 200)
        rig.system.launch(Fixture.browser, pid: 300)
        let editor = rig.system.addWindow(pid: 200, appKitFrame: CGRect(x: 100, y: 100, width: 700, height: 500))
        let browser = rig.system.addWindow(pid: 300, appKitFrame: CGRect(x: 200, y: 150, width: 700, height: 500))
        rig.system.frontmostPID = 300
        let profile = try #require(rig.settings.addProfile(named: "Développement"))
        rig.settings.addAssignment(to: profile.id, bundleID: Fixture.editor, placement: .layout(.leftHalf))
        rig.settings.addAssignment(to: profile.id, bundleID: Fixture.browser, placement: .layout(.rightHalf))
        rig.settings.addAssignment(to: profile.id, bundleID: Fixture.mail, placement: .layout(.maximise))
        try await rig.start()
        return (rig, try #require(rig.settings.profile(profile.id)), editor, browser)
    }

    /// Starts the profile action and waits until its preview is on screen.
    private func open(_ rig: WindowsRig, _ profile: WorkProfile) async throws -> Task<ActionResult, Never> {
        let actions = rig.actions
        let task = Task { await actions.run(profile.actionID) }
        for _ in 0..<200 where rig.panel.profile == nil {
            try await Task.sleep(for: .milliseconds(2))
        }
        _ = try #require(rig.panel.profile)
        return task
    }

    @Test("running a profile shows a preview and moves nothing until the explicit confirmation")
    func previewThenConfirm() async throws {
        let (rig, profile, editor, browser) = try await rigWithProfile()
        let task = try await open(rig, profile)
        let model = try #require(rig.panel.profile)
        #expect(model.phase == .preview)
        #expect(model.profileName == "Développement")
        #expect(model.rows.map(\.application) == ["Éditeur Exemple", "Navigateur Exemple", "Courrier Exemple"])
        #expect(model.rows.map(\.status) == ["Will move", "Will move", "The application is not running"])
        #expect(model.readyCount == 2 && model.canApply)
        #expect(rig.overlay.frames == [
            CGRect(x: 0, y: 70, width: 720, height: 805), CGRect(x: 720, y: 70, width: 720, height: 805),
        ])
        #expect(rig.system.writes.isEmpty)
        #expect(rig.placed.isEmpty)
        #expect(rig.focus.holds(.windowsPicker))

        rig.panel.press(.confirm)
        #expect(await task.value == .failed(message: "Some windows could not be placed"))
        #expect(rig.system.appKitFrame(of: editor).minX == 0 && rig.system.appKitFrame(of: browser).minX == 720)
        #expect(model.phase == .report)
        #expect(model.rows.map(\.status) == ["Placed", "Placed", "Not placed"])
        #expect(model.rows[2].detail == "The application is not running")
        #expect(model.summary == "Some windows could not be placed")
        #expect(rig.panel.isVisible, "the report stays until dismissed")
        #expect(!rig.overlay.isVisible)
        #expect(rig.placed == [WindowDidPlaceEvent(layoutTitle: "Work Profile", outcome: .failed)])
        #expect(rig.handle.lastProfileReport?.failedCount == 1)
        #expect(rig.system.applications.count == 3, "the missing application was not launched")

        rig.panel.press(.confirm)
        #expect(!rig.panel.isVisible && rig.focus.holder == nil)
    }

    @Test("Escape in the preview cancels: nothing moved, the action says cancelled")
    func cancel() async throws {
        let (rig, profile, editor, _) = try await rigWithProfile()
        let before = editor.frame
        let task = try await open(rig, profile)
        rig.panel.press(.cancel)
        #expect(await task.value == .cancelled)
        #expect(editor.frame == before)
        #expect(rig.system.writes.isEmpty && rig.placed.isEmpty)
        #expect(!rig.panel.isVisible && !rig.overlay.isVisible && rig.focus.holder == nil)
    }

    @Test("stopping the module while a preview waits answers cancelled and leaves nothing pending")
    func stopWhilePending() async throws {
        let (rig, profile, _, _) = try await rigWithProfile()
        let task = try await open(rig, profile)
        let service = try #require(rig.module.service)
        await rig.module.stop()
        #expect(await task.value == .cancelled)
        #expect(service.isQuiescent)
        #expect(rig.system.writes.isEmpty)
    }

    @Test("a full success, and an undo of the whole profile")
    func success() async throws {
        let (rig, profile, editor, browser) = try await rigWithProfile()
        let editorStart = rig.system.appKitFrame(of: editor), browserStart = rig.system.appKitFrame(of: browser)
        let mail = try #require(profile.assignments.last)
        rig.settings.removeAssignment(mail.id, from: profile.id)
        let task = try await open(rig, profile)
        rig.panel.profile?.confirm()
        #expect(await task.value == .success())
        #expect(rig.panel.profile?.summary == "Every window was placed")
        #expect(rig.placed.map(\.outcome) == [.placed])
        rig.panel.profile?.close()
        #expect(await rig.actions.run("windows.undo") == .success())
        #expect(rig.system.appKitFrame(of: editor) == editorStart)
        #expect(rig.system.appKitFrame(of: browser) == browserStart)
    }

    @Test("the permission withdrawn between preview and confirmation is reported, not hidden")
    func revokedBeforeConfirm() async throws {
        let (rig, profile, _, _) = try await rigWithProfile()
        let task = try await open(rig, profile)
        rig.system.trusted = false
        rig.panel.press(.confirm)
        #expect(await task.value == .permissionRequired(.accessibility))
        #expect(rig.panel.profile?.rows.map(\.status) == ["Permission withdrawn", "Permission withdrawn", "Permission withdrawn"])
        #expect(rig.system.writes.isEmpty)
        #expect(rig.handle.permission == .notGranted)
    }

    @Test("an empty or deleted profile is unavailable, with the reason")
    func emptyOrDeleted() async throws {
        let rig = WindowsRig()
        let profile = try #require(rig.settings.addProfile(named: "Vide"))
        try await rig.start()
        #expect(await rig.handle.runProfile(profile.id) == .unavailable(reason: "This profile has no application yet"))
        #expect(await rig.handle.runProfile(UUID()) == .unavailable(reason: "This profile no longer exists"))
        #expect(!rig.panel.isVisible)
    }

    @Test("nothing can move right now: the preview says so and cannot be applied")
    func nothingReady() async throws {
        let rig = WindowsRig()
        let profile = try #require(rig.settings.addProfile(named: "Absent"))
        rig.settings.addAssignment(to: profile.id, bundleID: Fixture.mail)
        try await rig.start()
        let handle = rig.handle
        let task = Task { await handle.runProfile(profile.id) }
        for _ in 0..<200 where rig.panel.profile == nil { try await Task.sleep(for: .milliseconds(2)) }
        let model = try #require(rig.panel.profile)
        #expect(!model.canApply)
        #expect(model.summary == "Nothing to move right now")
        rig.panel.press(.confirm)
        #expect(model.phase == .preview)
        rig.panel.press(.cancel)
        #expect(await task.value == .cancelled)
    }
}

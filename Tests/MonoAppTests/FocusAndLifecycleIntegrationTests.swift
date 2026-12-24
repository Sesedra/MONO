// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoClipboard
import MonoCommand
import MonoCore
import MonoIsland
import MonoShortcuts
import MonoWindows
import Testing
@testable import MonoApp

// Iteration 03, wave 2. The four surfaces of MONO that can hold the keyboard
// against one another, the modules' lifetimes side by side, permissions that
// do not leak into one another, and sleep. Everything with doubles.

/// A surface of MONO that can hold the keyboard, as a test opens and closes it.
enum KeyboardSurface: String, CaseIterable, Sendable, CustomTestStringConvertible {
    case island, clipboard, command, windows

    var testDescription: String { rawValue }

    var focusID: FocusSurfaceID {
        switch self {
        case .island: .island
        case .clipboard: .clipboard
        case .command: .command
        case .windows: .windowsPicker
        }
    }

    /// Every ordered pair of two different surfaces.
    static let orderedPairs: [(KeyboardSurface, KeyboardSurface)] =
        allCases.flatMap { first in allCases.filter { $0 != first }.map { (first, $0) } }
}

extension WiringRig {
    /// Opens a surface the way the user does from the keyboard.
    func open(_ surface: KeyboardSurface) async {
        switch surface {
        case .island:
            // By its command: the Island engages the keyboard and takes Escape.
            _ = await actions.run(IslandModule.ActionID.open)
        case .clipboard:
            services.clipboard.showPanel()
        case .command:
            services.command.show()
        case .windows:
            _ = services.windows.showPicker()
        }
    }

    func close(_ surface: KeyboardSurface) async {
        switch surface {
        case .island: services.island.close()
        case .clipboard: services.clipboard.hidePanel()
        case .command: services.command.hide()
        case .windows: services.windows.dismissSurface()
        }
    }

    /// The surface is up and holds the keyboard.
    func isUp(_ surface: KeyboardSurface) -> Bool {
        switch surface {
        case .island: services.island.holdsEscape && services.island.state.isOpen
        case .clipboard: clipboardPanel.isVisible
        case .command: commandPanel.isVisible
        case .windows: windowsPanel.isVisible
        }
    }
}

@MainActor
@Suite("Integration · focus conflicts between Island, Clipboard, Command and Windows")
struct FocusConflictIntegrationTests {
    @Test("each surface alone: it holds the keyboard while it is up, and gives everything back", arguments: KeyboardSurface.allCases)
    func alone(_ surface: KeyboardSurface) async {
        let rig = WiringRig()
        await rig.start(clipboard: true, windows: true, accessibility: true)
        #expect(rig.focus.holder == nil && !rig.escapeIsTaken)

        await rig.open(surface)
        #expect(rig.isUp(surface))
        #expect(rig.focus.holder == surface.focusID)
        #expect(rig.keyboardSurfacesOnScreen == [surface.rawValue])
        #expect(rig.escapeIsTaken == (surface == .island), "only the Island needs a hot key for Escape")

        await rig.close(surface)
        #expect(rig.focus.holder == nil)
        #expect(!rig.escapeIsTaken)
        #expect(rig.keyboardSurfacesOnScreen.isEmpty)
        await rig.finish()
    }

    @Test("every ordered pair: the second takes the keyboard, the first yields, exactly one holder, Escape never left registered",
          arguments: KeyboardSurface.orderedPairs)
    func pairwise(_ first: KeyboardSurface, _ second: KeyboardSurface) async {
        let rig = WiringRig()
        await rig.start(clipboard: true, windows: true, accessibility: true)

        await rig.open(first)
        #expect(rig.focus.holder == first.focusID)
        await rig.open(second)

        #expect(rig.focus.holder == second.focusID, "\(first) then \(second)")
        #expect(rig.isUp(second))
        #expect(!rig.isUp(first), "\(first) yielded")
        #expect(rig.keyboardSurfacesOnScreen == [second.rawValue])
        #expect(rig.overlaps.isEmpty, "\(rig.overlaps)")
        #expect(rig.escapeIsTaken == (second == .island))
        // A panel taking the keyboard closes an Island that was open.
        if first == .island {
            #expect(await rig.wait { !rig.services.island.state.isOpen })
            #expect(rig.focus.holder == second.focusID && rig.isUp(second), "the Island closing changes nothing for \(second)")
        }

        await rig.close(second)
        #expect(rig.focus.holder == nil, "closing \(second) does not hand the keyboard back to \(first)")
        #expect(!rig.escapeIsTaken)
        #expect(rig.keyboardSurfacesOnScreen.isEmpty)
        #expect(!rig.isUp(first))

        // Nothing in these hand-overs brought MONO, or anything, to the front.
        #expect(rig.workspace.activated.isEmpty && rig.system.activations.isEmpty)
        await rig.finish()
    }

    @Test("three in a row, then all at once from the shortcuts: still one holder")
    func chain() async {
        let rig = WiringRig()
        await rig.start(clipboard: true, windows: true, accessibility: true)
        for surface in [KeyboardSurface.command, .windows, .clipboard, .island, .command, .clipboard, .windows, .command] {
            await rig.open(surface)
            #expect(rig.focus.holder == surface.focusID)
            #expect(rig.keyboardSurfacesOnScreen == [surface.rawValue])
        }
        #expect(rig.overlaps.isEmpty, "\(rig.overlaps)")
        // The palette's shortcut pressed again closes it.
        rig.services.command.toggle()
        #expect(rig.focus.holder == nil && rig.keyboardSurfacesOnScreen.isEmpty && !rig.escapeIsTaken)
        await rig.finish()
    }

    @Test("the palette and the picker open without activating MONO, and nothing in the wiring activates it for them")
    func nonActivating() async throws {
        let rig = WiringRig()
        await rig.start(windows: true, accessibility: true)
        rig.services.command.show()
        rig.services.command.hide()
        _ = rig.services.windows.showPicker()
        rig.services.windows.dismissSurface()
        _ = QuickPanelSurfaces(services: rig.services, closePanel: {}).chooseLayout()
        QuickPanelSurfaces(services: rig.services, closePanel: {}).openPalette()
        #expect(rig.workspace.activated.isEmpty && rig.system.activations.isEmpty)
        #expect(rig.shell.shownSections.isEmpty, "neither opens MONO Control")

        // Read in the code: the files that join the modules never activate
        // the application. (MONO Control and the welcome tour do, and are
        // ordinary windows.)
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/MonoApp")
        for file in ["ModuleAdapters.swift", "StatusItem.swift", "MeasurementCommands.swift", "AppServices.swift"] {
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            #expect(!text.contains("NSApp.activate") && !text.contains(".activate(ignoringOtherApps"), "\(file)")
        }
        await rig.finish()
    }

    @Test("the quick panel closes before the palette or the picker opens, and stays to say why when nothing would open")
    func quickPanel() async {
        let rig = WiringRig()
        await rig.start(windows: true, accessibility: true)
        var log: [String] = []
        let surfaces = QuickPanelSurfaces(services: rig.services) {
            // At the instant the quick panel closes, no panel is up yet.
            log.append("closed with \(rig.keyboardSurfacesOnScreen)")
        }

        surfaces.openPalette()
        #expect(log == ["closed with []"] && rig.commandPanel.isVisible)

        #expect(surfaces.chooseLayout() == nil)
        #expect(log.count == 2 && rig.windowsPanel.showsPicker)
        #expect(log.last == "closed with [\"command\"]", "the palette was still up, and the arbiter then closed it")
        #expect(!rig.commandPanel.isVisible && rig.focus.holder == .windowsPicker)
        rig.services.windows.dismissSurface()

        // Nothing in front: nothing would open, so the quick panel stays and says why.
        rig.bringToFront(nil)
        #expect(surfaces.chooseLayout() == "No window to place")
        #expect(log.count == 2 && !rig.windowsPanel.isVisible)

        // No permission: Windows' explanation is what opens.
        rig.bringToFront(WiringRig.editor)
        rig.probe.set(.accessibility, .notGranted)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(surfaces.chooseLayout() == nil)
        #expect(log.count == 3 && rig.windowsPanel.showsPermission)
        await rig.finish()
    }
}

@MainActor
@Suite("Integration · the modules' lifetimes, side by side")
struct ModuleLifecycleIntegrationTests {
    nonisolated static let all: [ModuleID] = [.island, .clipboard, .command, .windows]

    private func liveCombos(_ rig: WiringRig) -> Int { rig.backend.live.count }

    @Test("a fresh installation: Island and Command run, the five others wait to be asked")
    func defaults() async {
        let rig = WiringRig()
        await rig.start()
        #expect(rig.modules.state(of: .island) == .running && rig.modules.state(of: .command) == .running)
        #expect(rig.modules.state(of: .clipboard) == .disabled && rig.modules.state(of: .windows) == .disabled)
        for id in [ModuleID.monitor, .shelf, .creative] {
            #expect(rig.modules.state(of: id) == .disabled && !rig.modules.hasLiveInstance(id))
        }
        #expect(rig.services.command.isRunning && !rig.services.windows.isRunning)
        // Nothing of Windows exists while it is off.
        #expect(rig.actions.actions.allSatisfy { $0.owner != .windows })
        #expect(rig.services.shortcuts.bindings.allSatisfy { $0.definition.owner != .windows })
        #expect(rig.system.messageCount == 0 && rig.requester.requests.isEmpty)
        await rig.finish()
    }

    @Test("turning one module off removes everything of it and nothing of the others", arguments: all)
    func disablingOne(_ victim: ModuleID) async throws {
        let rig = WiringRig()
        await rig.start(clipboard: true, windows: true, accessibility: true)
        for id in Self.all { #expect(rig.modules.state(of: id) == .running, "\(id)") }

        func owned(_ id: ModuleID) -> (actions: Int, shortcuts: Int) {
            (rig.actions.actions.filter { $0.owner == id }.count,
             rig.services.shortcuts.bindings.filter { $0.definition.owner == id }.count)
        }
        let before = Dictionary(uniqueKeysWithValues: Self.all.map { ($0, owned($0)) })
        for id in Self.all {
            #expect(before[id]!.actions > 0, "\(id) offers actions")
            #expect(before[id]!.shortcuts > 0, "\(id) has a shortcut")
        }
        #expect(before[.windows]!.shortcuts == WindowsModule.shortcuts.count)

        // Its surface is up and holds the keyboard when it is turned off.
        let surface = KeyboardSurface(rawValue: victim.rawValue)!
        await rig.open(surface)
        #expect(rig.focus.holder == surface.focusID)

        await rig.modules.setEnabled(victim, false)

        #expect(rig.modules.state(of: victim) == .disabled && !rig.modules.hasLiveInstance(victim))
        #expect(owned(victim).actions == 0 && owned(victim).shortcuts == 0)
        #expect(rig.focus.holder == nil && !rig.escapeIsTaken)
        #expect(rig.keyboardSurfacesOnScreen.isEmpty && !rig.overlay.isVisible)
        #expect(rig.modules.events.subscriptionCount(ownedBy: victim) == 0)
        // Its hot keys are gone from the system, the others' are not.
        let expectedLive = rig.services.shortcuts.bindings.filter { $0.status == .active }.count
        #expect(liveCombos(rig) == expectedLive, "exactly the others' live shortcuts")
        #expect(rig.services.shortcuts.bindings.allSatisfy { $0.definition.owner != victim })

        for id in Self.all where id != victim {
            #expect(rig.modules.state(of: id) == .running, "\(id) keeps running")
            #expect(owned(id).actions == before[id]!.actions && owned(id).shortcuts == before[id]!.shortcuts, "\(id)")
        }
        // The others still answer.
        for other in KeyboardSurface.allCases where other != surface {
            await rig.open(other)
            #expect(rig.focus.holder == other.focusID, "\(other) after \(victim) stopped")
            await rig.close(other)
        }
        // The shell's switch for it now offers the opposite.
        #expect(rig.actions.availability(of: "app.module.\(victim.rawValue).enable") == .available)

        // And back on: everything of it returns.
        await rig.modules.setEnabled(victim, true)
        #expect(rig.modules.state(of: victim) == .running)
        #expect(owned(victim).actions == before[victim]!.actions && owned(victim).shortcuts == before[victim]!.shortcuts)
        await rig.finish()
    }

    @Test("Command off: its handle answers nothing, its palette cannot open, and Windows no longer has a designated application")
    func commandOff() async {
        let rig = WiringRig()
        await rig.start(windows: true, accessibility: true)
        rig.services.command.show()
        #expect(rig.services.windows.designatedApplication?() == WiringRig.editorPID)
        await rig.modules.setEnabled(.command, false)
        #expect(!rig.services.command.isRunning && !rig.services.command.isPaletteVisible)
        #expect(rig.services.command.originApplication == nil)
        #expect(rig.services.windows.designatedApplication?() == nil)
        rig.services.command.show()
        #expect(!rig.commandPanel.isVisible && rig.focus.holder == nil)
        // Windows goes on with whatever is in front.
        rig.bringToFront(WiringRig.browser)
        #expect(rig.services.windows.place(.leftHalf).isSuccess)
        #expect(rig.browserWindow.writes > 0 && rig.editorWindow.writes == 0)
        await rig.finish()
    }

    @Test("a profile waiting for its confirmation when Windows is turned off answers 'cancelled', and nothing was moved")
    func profileInProgress() async throws {
        let rig = WiringRig()
        await rig.start(windows: true, accessibility: true)
        let profile = try #require(rig.services.windowsSettings.addProfile(named: "Work"))
        rig.services.windowsSettings.addAssignment(to: profile.id, bundleID: "com.example.editor", placement: .layout(.leftHalf))
        rig.services.windowsSettings.addAssignment(to: profile.id, bundleID: "com.example.browser", placement: .layout(.rightHalf))
        let id = WorkProfile.actionID(for: profile.id)
        #expect(rig.actions.action(id) != nil)

        let run = Task { await rig.actions.run(id) }
        #expect(await rig.wait { rig.windowsPanel.showsProfile })
        #expect(rig.overlay.isVisible && rig.focus.holder == .windowsPicker)

        await rig.modules.setEnabled(.windows, false)
        #expect(await run.value == .cancelled, "not a success, and not a failure of the windows: the user's profile was not applied")
        #expect(rig.system.writeCount == 0)
        #expect(!rig.windowsPanel.isVisible && !rig.overlay.isVisible && rig.focus.holder == nil)
        #expect(rig.actions.action(id) == nil, "the profile's action left with the module")
        #expect(rig.services.windowsSettings.profile(profile.id) != nil, "the profile itself is the user's and stays")
        #expect(rig.services.windows.lastProfileReport == nil)
        await rig.finish()
    }

    @Test("quitting stops all four and leaves nothing registered")
    func stopAll() async {
        let rig = WiringRig()
        await rig.start(clipboard: true, windows: true, accessibility: true)
        rig.services.command.show()
        await rig.modules.stopAll()
        for id in Self.all {
            #expect(rig.modules.state(of: id) == .disabled && !rig.modules.hasLiveInstance(id), "\(id)")
        }
        #expect(rig.actions.actions.allSatisfy { $0.owner == nil }, "only the shell's actions remain")
        #expect(rig.backend.live.isEmpty || rig.services.shortcuts.bindings.allSatisfy { $0.definition.owner == nil })
        #expect(rig.focus.holder == nil && !rig.escapeIsTaken && rig.keyboardSurfacesOnScreen.isEmpty)
        #expect(rig.modules.activities.current == nil)
        // The user's choices are kept for the next launch.
        #expect(rig.modules.isEnabled(.windows) && rig.modules.isEnabled(.clipboard))
        await rig.finish()
    }
}

@MainActor
@Suite("Integration · permissions are independent of one another")
struct PermissionIndependenceIntegrationTests {
    @Test("Accessibility, Calendar and Automation: granting or refusing one changes nothing for what uses the others")
    func independent() async throws {
        let rig = WiringRig()
        // Calendar has never been asked for.
        rig.probe.set(.calendar, .notDetermined)
        rig.services.permissions.refresh()
        await rig.start(clipboard: true, windows: true)
        let calendar = try #require(rig.services.island.widgets.widget(.calendar))
        let nowPlaying = try #require(rig.services.island.widgets.widget(.nowPlaying))

        func snapshot() -> [String] {
            [
                "calendar \(calendar.availability)",
                "now playing \(nowPlaying.availability)",
                "clipboard \(rig.services.clipboard.availability) \(rig.actions.actions.filter { $0.owner == .clipboard }.map(\.id).sorted())",
                "windows \(rig.actions.availability(of: "windows.leftHalf"))",
                "states \(ModuleLifecycleIntegrationTests.all.map { "\($0)=\(rig.modules.state(of: $0))" })",
            ]
        }
        let base = snapshot()
        #expect(base[3].contains("permissionRequired"))

        // Accessibility granted: only Windows' actions change.
        rig.probe.set(.accessibility, .granted)
        rig.services.permissions.refresh()
        try await Task.sleep(for: .milliseconds(300))
        var now = snapshot()
        #expect(now[0] == base[0] && now[1] == base[1] && now[2] == base[2] && now[4] == base[4])
        #expect(now[3] == "windows available")
        #expect(rig.services.permissions.status(of: .calendar) == .notDetermined)

        // Calendar refused in System Settings: Windows and Clipboard see
        // nothing of it. (Never "granted" in a test: the widget would then
        // open the real event store.)
        let withAccessibility = now
        rig.probe.set(.calendar, .denied)
        rig.services.permissions.refresh()
        calendar.setVisible(true)
        // Read right after the first frame of the open Island.
        try await Task.sleep(for: .milliseconds(300))
        now = snapshot()
        #expect(now[0] != withAccessibility[0], "the Calendar widget did follow its own permission")
        #expect(now[1] == withAccessibility[1] && now[2] == withAccessibility[2] && now[3] == withAccessibility[3] && now[4] == withAccessibility[4])

        // Accessibility withdrawn: Calendar keeps the state it had.
        let withBoth = now
        rig.probe.set(.accessibility, .notGranted)
        rig.services.permissions.refresh()
        try await Task.sleep(for: .milliseconds(300))
        now = snapshot()
        #expect(now[0] == withBoth[0] && now[1] == withBoth[1] && now[2] == withBoth[2] && now[4] == withBoth[4])
        #expect(now[3].contains("permissionRequired"))
        #expect(rig.services.permissions.status(of: .calendar) == .denied)
        calendar.setVisible(false)

        // Asking for one never asks for another.
        _ = await rig.services.windows.askSystemForPermission()
        #expect(rig.requester.requests == [.accessibility])
        #expect(rig.system.messageCount == 0, "and nothing was read from any application meanwhile")
        await rig.finish()
    }

    @Test("what MONO says about each permission matches who uses it in this version")
    func copy() {
        #expect(PermissionCopy.users(of: .accessibility) == [.windows, .island])
        #expect(PermissionCopy.users(of: .calendar) == [.island])
        #expect(PermissionCopy.users(of: .screenRecording) == [.creative] && PermissionCopy.users(of: .inputMonitoring).isEmpty)
        #expect(PermissionCopy.rationale(for: .screenRecording).contains("Used by Creative only"))
        // The catalogue agrees: the only implemented module that declares Accessibility is Windows.
        let declaring = ModuleCatalog.all
            .filter { $0.availability == .available && ($0.requiredPermissions + $0.optionalPermissions).contains(.accessibility) }
            .map(\.id)
        #expect(declaring == [.windows])
        #expect(PermissionCopy.rationale(for: .accessibility).contains("Windows only"))
        #expect(PermissionCopy.rationale(for: .accessibility).contains("when you place a window"))
        #expect(OnboardingCopy.needs(of: .windows)?.contains("Accessibility") == true)
        for unused in [PermissionKind.inputMonitoring] {
            #expect(PermissionCopy.rationale(for: unused).contains("No feature of this version uses it"))
            #expect(PermissionCopy.users(of: unused).isEmpty, "not listed in MONO Control")
        }
        // No text claims Clipboard uses Accessibility.
        for kind in PermissionKind.allCases {
            #expect(!PermissionCopy.rationale(for: kind).localizedCaseInsensitiveContains("clipboard"))
        }
    }
}

@MainActor
@Suite("Integration · sleep and wake with Command and Windows")
struct SleepIntegrationTests {
    @Test("the palette open when the Mac sleeps: it closes, nothing is left, and it does not come back by itself")
    func paletteOpen() async throws {
        let rig = WiringRig()
        await rig.start(clipboard: true, windows: true, accessibility: true)
        try await rig.openPalette(typing: "left")
        #expect(rig.focus.holder == .command)

        await rig.modules.suspendAll()
        for id in ModuleLifecycleIntegrationTests.all { #expect(rig.modules.state(of: id) == .suspended, "\(id)") }
        #expect(!rig.commandPanel.isVisible && rig.focus.holder == nil && !rig.escapeIsTaken)
        #expect(!rig.services.command.isPaletteVisible && rig.services.command.originApplication == nil)
        // Asleep, a stray shortcut opens nothing.
        rig.services.command.show()
        #expect(!rig.commandPanel.isVisible)
        #expect(rig.workspace.activated.isEmpty)

        await rig.modules.resumeAll()
        for id in ModuleLifecycleIntegrationTests.all { #expect(rig.modules.state(of: id) == .running, "\(id)") }
        #expect(!rig.commandPanel.isVisible && rig.focus.holder == nil, "wake does not reopen it")
        let model = try await rig.openPalette(typing: "left half")
        #expect(rig.row("windows.leftHalf") != nil && model.isPresented, "and it works again")
        await rig.finish()
    }

    @Test("the layout picker open when the Mac sleeps: it closes with its preview, and Windows answers 'paused' until wake")
    func pickerOpen() async {
        let rig = WiringRig()
        await rig.start(windows: true, accessibility: true)
        _ = rig.services.windows.showPicker()
        #expect(rig.windowsPanel.showsPicker && rig.overlay.isVisible)

        await rig.modules.suspendAll()
        #expect(!rig.windowsPanel.isVisible && !rig.overlay.isVisible && rig.focus.holder == nil)
        if case .unavailable = rig.services.windows.place(.leftHalf) {} else { Issue.record("a suspended Windows must not place") }
        #expect(rig.system.writeCount == 0)

        await rig.modules.resumeAll()
        #expect(!rig.windowsPanel.isVisible, "wake does not reopen it")
        #expect(rig.services.windows.place(.leftHalf).isSuccess)
        await rig.finish()
    }

    @Test("a profile waiting for its confirmation when the Mac sleeps answers 'cancelled'; after wake it can be run again")
    func profileInProgress() async throws {
        let rig = WiringRig()
        await rig.start(windows: true, accessibility: true)
        let profile = try #require(rig.services.windowsSettings.addProfile(named: "Work"))
        rig.services.windowsSettings.addAssignment(to: profile.id, bundleID: "com.example.editor", placement: .layout(.leftHalf))
        let id = WorkProfile.actionID(for: profile.id)

        let run = Task { await rig.actions.run(id) }
        #expect(await rig.wait { rig.windowsPanel.showsProfile })
        await rig.modules.suspendAll()
        #expect(await run.value == .cancelled)
        #expect(rig.system.writeCount == 0 && !rig.overlay.isVisible)

        await rig.modules.resumeAll()
        #expect(rig.actions.action(id) != nil, "the action stayed registered across sleep")
        let again = Task { await rig.actions.run(id) }
        #expect(await rig.wait { rig.windowsPanel.showsProfile })
        if case .profile(let preview) = rig.windowsPanel.content { _ = preview.handle(.confirm) }
        #expect(await again.value.isSuccess)
        #expect(rig.editorWindow.frame == CommandWindowsIntegrationTests.leftHalf)
        await rig.finish()
    }
}

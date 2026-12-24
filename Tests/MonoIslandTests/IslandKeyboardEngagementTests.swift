// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import CoreGraphics
import Foundation
import MonoCore
import MonoDesignSystem
import Testing
@testable import MonoIsland

// Iteration 03, decision D21. When does the Island take Escape from the
// application in front? Only while the user is driving it. The rule lives in
// the state machine (`isKeyboardEngaged`), the controller turns it into a
// hot key, a keyboard holder and a watch for the user turning away.
//
// Nothing here presses a key or moves a pointer: the hot key, the click
// monitor and the arbiter are doubles. What a real key press does is in the
// manual checklist.

@Suite("Island keyboard engagement: the rule (state machine)")
struct IslandKeyboardEngagementRuleTests {
    private func machine(_ events: IslandEvent...) -> IslandStateMachine {
        var machine = IslandStateMachine()
        _ = machine.handle(.enabled(.resting))
        for event in events { _ = machine.handle(event) }
        return machine
    }

    @Test("an Island that merely opened is not engaged: by hover, by toggle, by summon, or pinned")
    func passiveOpenings() {
        let hovered = machine(.pointerEntered, .timerFired(.hoverIntent))
        #expect(hovered.state == .expanded)
        #expect(!hovered.isKeyboardEngaged)

        #expect(machine(.toggleExpanded).state == .pinned)
        #expect(!machine(.toggleExpanded).isKeyboardEngaged)
        #expect(!machine(.summon).isKeyboardEngaged)

        // Pinned with the pin control while hovering, with no click recorded
        // by the machine: still passive.
        let pinned = machine(.pointerEntered, .timerFired(.hoverIntent), .setPinned(true))
        #expect(pinned.state == .pinned)
        #expect(!pinned.isKeyboardEngaged)
    }

    @Test("it engages when opened from the keyboard or clicked, and only while open")
    func engaging() {
        #expect(machine(.toggleExpanded, .userEngaged).isKeyboardEngaged)
        #expect(machine(.summon, .userEngaged).isKeyboardEngaged)
        // A click that opens it.
        #expect(machine(.pointerEntered, .clicked).isKeyboardEngaged)
        // A click on an Island that hover had opened.
        #expect(machine(.pointerEntered, .timerFired(.hoverIntent), .clicked).isKeyboardEngaged)
        // A click that brings back a closing Island.
        let reversed = machine(.toggleExpanded, .toggleExpanded, .pointerEntered, .clicked)
        #expect(reversed.state == .expanded)
        #expect(reversed.isKeyboardEngaged)

        // Not open: nothing to engage with.
        #expect(!machine(.userEngaged).isKeyboardEngaged)
        #expect(!machine(.pointerEntered, .userEngaged).isKeyboardEngaged)
        #expect(!machine(.dismiss, .userEngaged).isKeyboardEngaged)
        #expect(!machine(.toggleExpanded, .toggleExpanded, .userEngaged).isKeyboardEngaged, "closing")
        var off = IslandStateMachine()
        _ = off.handle(.userEngaged)
        #expect(!off.isKeyboardEngaged)
    }

    @Test("it disengages when the user turns away, and the Island stays as it is")
    func turningAway() {
        // Told by the controller: a click elsewhere, another app, another MONO surface.
        let away = machine(.toggleExpanded, .userEngaged, .userTurnedAway)
        #expect(away.state == .pinned)
        #expect(!away.isKeyboardEngaged)

        // The pointer leaves a pinned Island the user had clicked in.
        let left = machine(.pointerEntered, .clicked, .setPinned(true), .pointerExited)
        #expect(left.state == .pinned)
        #expect(!left.isKeyboardEngaged)

        // Coming back with the pointer is not enough: it takes a new click.
        let back = machine(.pointerEntered, .clicked, .setPinned(true), .pointerExited, .pointerEntered)
        #expect(!back.isKeyboardEngaged)
        var again = back
        _ = again.handle(.clicked)
        #expect(again.isKeyboardEngaged)

        // Opened from the keyboard with the pointer elsewhere: no pointer
        // event will come, and it stays engaged until something says otherwise.
        let keyboard = machine(.toggleExpanded, .userEngaged, .activityChanged(activity("behind")))
        #expect(keyboard.isKeyboardEngaged)
    }

    @Test("every way out of the open state disengages", arguments: [
        IslandEvent.collapse, .toggleExpanded, .dismiss, .systemWillSleep, .disabled, .presenceChanged(.none),
    ])
    func everyWayOut(event: IslandEvent) {
        var machine = machine(.toggleExpanded, .userEngaged)
        #expect(machine.isKeyboardEngaged)
        _ = machine.handle(event)
        #expect(!machine.state.isOpen)
        #expect(!machine.isKeyboardEngaged, "\(event)")
        // And it does not come back by itself when the Island reopens passively.
        _ = machine.handle(.enabled(.resting))
        _ = machine.handle(.restore)
        _ = machine.handle(.toggleExpanded)
        if machine.state.isOpen { #expect(!machine.isKeyboardEngaged, "reopened after \(event)") }
    }

    @Test("an unpinned Island left by the pointer closes on its own timers, disengaged all the way")
    func leftUnpinned() {
        var machine = machine(.pointerEntered, .clicked)
        #expect(machine.isKeyboardEngaged)
        _ = machine.handle(.pointerExited)
        #expect(machine.state == .expanded)
        #expect(!machine.isKeyboardEngaged, "Escape is given back before the Island has closed")
        _ = machine.handle(.timerFired(.collapse))
        #expect(machine.state == .dismissing)
        _ = machine.handle(.timerFired(.dismiss))
        #expect(machine.state == .compact)
        #expect(!machine.isKeyboardEngaged)
    }

    @Test("closing reversed at state level: a pointer that returns reopens, a pin re-pins, and neither engages")
    func reversal() {
        // Closed by the pointer leaving, reversed by the pointer.
        var byPointer = machine(.pointerEntered, .timerFired(.hoverIntent), .pointerExited, .timerFired(.collapse))
        #expect(byPointer.state == .dismissing)
        let effects = byPointer.handle(.pointerEntered)
        #expect(byPointer.state == .expanded)
        #expect(effects.contains(.cancelTimer(.dismiss)), "the close is cancelled, not queued behind")
        #expect(!byPointer.isKeyboardEngaged)

        // Closed on purpose (Escape): the pointer does not reverse it, the pin or the shortcut do.
        var explicit = machine(.toggleExpanded, .userEngaged, .collapse)
        _ = explicit.handle(.pointerEntered)
        #expect(explicit.state == .dismissing)
        _ = explicit.handle(.setPinned(true))
        #expect(explicit.state == .pinned)
        #expect(!explicit.isKeyboardEngaged)
    }
}

@MainActor
@Suite("Island keyboard engagement: Escape, the arbiter and the user turning away (controller)")
struct IslandKeyboardEngagementControllerTests {
    /// Escape, the watch for clicks elsewhere and the keyboard holder always
    /// move together.
    private func expectHolding(_ rig: IslandRig, _ expected: Bool, _ context: String) {
        #expect(rig.escape.isActive == expected, "\(context): Escape")
        #expect(rig.attention.isActive == expected, "\(context): the watch for the user turning away")
        #expect(rig.focus.holds(.island) == expected, "\(context): the keyboard holder")
        #expect(rig.controller.isEscapeMonitored == expected, "\(context)")
        #expect(rig.controller.isKeyboardEngaged == expected, "\(context)")
    }

    @Test("open passively, the Island holds nothing: Escape reaches the application in front")
    func passive() async {
        let rig = IslandRig()
        rig.controller.start()

        rig.controller.send(.pointerEntered)
        rig.controller.send(.timerFired(.hoverIntent))
        #expect(rig.controller.state == .expanded)
        expectHolding(rig, false, "opened by hover")

        rig.controller.model.onSetPinned?(true)
        expectHolding(rig, false, "pinned")
        rig.controller.send(.pointerExited)
        await settle(.milliseconds(300))
        #expect(rig.controller.state == .pinned)
        expectHolding(rig, false, "pinned and left")

        // Menu bar and URL openings.
        rig.controller.toggleExpanded()
        #expect(await eventually { rig.controller.state == .compact })
        rig.controller.toggleExpanded()
        rig.controller.open()
        expectHolding(rig, false, "opened from the menu bar or a URL")

        #expect(rig.escape.activationCount == 0, "Escape was never taken at all")
        #expect(rig.attention.activationCount == 0, "and no click elsewhere was ever watched")
        rig.controller.stop()
    }

    @Test("opened from the keyboard it holds Escape until the user turns away; then it stays open and holds nothing")
    func keyboardThenAway() {
        let rig = IslandRig()
        rig.controller.start()
        rig.controller.toggleExpanded(engagingKeyboard: true)
        #expect(rig.controller.state == .pinned)
        expectHolding(rig, true, "opened by the shortcut")

        // A click in another application, or another application coming forward.
        rig.attention.fire()
        #expect(rig.controller.state == .pinned)
        expectHolding(rig, false, "the user clicked elsewhere")
        rig.escape.press()
        #expect(rig.controller.state == .pinned, "Escape now belongs to the other application")

        // Summoned again from the keyboard: engaged again, without closing.
        rig.controller.open(engagingKeyboard: true)
        #expect(rig.controller.state == .pinned)
        expectHolding(rig, true, "summoned again")
        rig.escape.press()
        #expect(rig.controller.state == .dismissing)
        expectHolding(rig, false, "closed with Escape")
        #expect(rig.escape.activationCount == 2 && rig.escape.deactivationCount == 2)
        rig.controller.stop()
    }

    @Test("releaseKeyboard gives Escape back without closing (an action run for a URL)")
    func release() {
        let rig = IslandRig()
        rig.controller.start()
        rig.controller.toggleExpanded(engagingKeyboard: true)
        rig.controller.releaseKeyboard()
        #expect(rig.controller.state == .pinned)
        expectHolding(rig, false, "released")
        rig.controller.stop()
    }

    @Test("a button down on the surface engages; in the transparent margin of the window, or at rest, it does not")
    func mouseDown() throws {
        let rig = IslandRig()
        rig.controller.start()
        let placement = try #require(rig.controller.model.placement)

        // At rest: the click itself will open the Island; the press alone means nothing.
        let resting = IslandLayout.frame(for: rig.controller.model.surfaceSize, placement: placement)
        rig.controller.mouseDidGoDown(at: CGPoint(x: resting.midX, y: resting.midY))
        expectHolding(rig, false, "pressed at rest")

        rig.controller.toggleExpanded()
        let surface = IslandLayout.frame(for: rig.controller.model.surfaceSize, placement: placement)
        let window = IslandLayout.panelFrame(
            for: rig.controller.model.surfaceSize, margin: IslandLayout.panelMargin(for: .pinned), placement: placement
        )
        #expect(window.contains(surface) && window != surface)

        // In the window but off the surface: the shadow's margin.
        rig.controller.mouseDidGoDown(at: CGPoint(x: window.minX + 2, y: surface.midY))
        rig.controller.mouseDidGoDown(at: CGPoint(x: surface.midX, y: window.minY + 2))
        rig.controller.mouseDidGoDown(at: CGPoint(x: window.maxX - 2, y: window.minY + 2))
        expectHolding(rig, false, "pressed in the margin")

        rig.controller.mouseDidGoDown(at: CGPoint(x: surface.midX, y: surface.midY))
        expectHolding(rig, true, "pressed on the surface")

        // While closing, a press does not take Escape back.
        rig.controller.close()
        #expect(rig.controller.state == .dismissing)
        rig.controller.mouseDidGoDown(at: CGPoint(x: surface.midX, y: surface.midY))
        expectHolding(rig, false, "pressed while closing")
        rig.controller.stop()
        rig.controller.mouseDidGoDown(at: CGPoint(x: surface.midX, y: surface.midY))
        expectHolding(rig, false, "pressed after stop")
    }

    @Test("another MONO surface takes the keyboard: the Island gives Escape back at once, then closes")
    func yields() async {
        let rig = IslandRig()
        rig.controller.start()
        rig.controller.toggleExpanded(engagingKeyboard: true)
        expectHolding(rig, true, "engaged")

        var clipboardYielded = 0
        rig.focus.acquire(.clipboard, owner: .clipboard) { clipboardYielded += 1 }
        // In the same turn: Escape belongs to the panel before it is on screen.
        #expect(rig.focus.holder == .clipboard)
        #expect(!rig.escape.isActive && !rig.attention.isActive && !rig.controller.isKeyboardEngaged)
        // Then the Island gets out of the panel's way.
        #expect(await eventually { rig.controller.state == .compact })
        #expect(clipboardYielded == 0)

        // Opened again from the keyboard, it is the panel that yields.
        rig.controller.toggleExpanded(engagingKeyboard: true)
        #expect(rig.focus.holder == .island)
        #expect(clipboardYielded == 1)
        #expect(rig.escape.isActive)
        await settle()
        #expect(rig.controller.state == .pinned, "being the holder itself closes nothing")
        rig.controller.stop()
        #expect(rig.focus.holder == nil)
    }

    @Test("an Island that is open without holding the keyboard also closes when a MONO surface takes it")
    func passiveIslandMakesRoom() async {
        for opening in ["hover", "pinned"] {
            let rig = IslandRig()
            rig.controller.start()
            if opening == "hover" {
                rig.controller.send(.pointerEntered)
                rig.controller.send(.timerFired(.hoverIntent))
            } else {
                rig.controller.toggleExpanded()
            }
            #expect(rig.controller.state.isOpen && !rig.escape.isActive)

            rig.focus.acquire(.command, owner: .command) {}
            #expect(await eventually { !rig.controller.state.showsOpenSurface }, "\(opening)")
            #expect(rig.escape.activationCount == 0, "\(opening): closing never took Escape")

            // While the palette is up the Island still works at rest: an activity shows.
            rig.controller.send(.pointerExited)
            rig.controller.send(.timerFired(.hoverExit))
            rig.controller.submit(activity("copied"))
            #expect(rig.controller.state.logDescription == "activity(system)")
            rig.focus.release(.command)
            rig.controller.stop()
        }
    }

    @Test("the user turning to another application closes nothing: a yield alone only gives Escape back")
    func yieldAloneKeepsItOpen() async {
        let rig = IslandRig()
        rig.controller.start()
        rig.controller.toggleExpanded(engagingKeyboard: true)
        // What a shell does when another application comes forward.
        rig.focus.yieldCurrent()
        expectHolding(rig, false, "yielded")
        await settle(.milliseconds(300))
        #expect(rig.controller.state == .pinned)
        #expect(rig.focus.holder == nil)
        rig.controller.stop()
    }

    @Test("with three surfaces, at most one holds the keyboard, whatever the order")
    func oneHolder() {
        let rig = IslandRig()
        rig.controller.start()

        // Two stand-ins for the Clipboard panel and a palette: open means "holds".
        final class Surface {
            let id: FocusSurfaceID
            var isOpen = false
            init(_ id: FocusSurfaceID) { self.id = id }
        }
        let clipboard = Surface(.clipboard)
        let command = Surface(.command)
        func open(_ surface: Surface) {
            surface.isOpen = true
            rig.focus.acquire(surface.id) { surface.isOpen = false }
        }
        func close(_ surface: Surface) {
            surface.isOpen = false
            rig.focus.release(surface.id)
        }
        func holders() -> [FocusSurfaceID] {
            var holders: [FocusSurfaceID] = []
            if rig.escape.isActive { holders.append(.island) }
            if clipboard.isOpen { holders.append(.clipboard) }
            if command.isOpen { holders.append(.command) }
            return holders
        }

        // A deterministic walk over every kind of step, in a shuffled order.
        var state: UInt64 = 3
        func next() -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33)
        }
        for step in 0..<600 {
            switch next() % 9 {
            case 0: rig.controller.toggleExpanded(engagingKeyboard: true)
            case 1: rig.controller.open(engagingKeyboard: true)
            case 2: open(clipboard)
            case 3: open(command)
            case 4: close(clipboard)
            case 5: close(command)
            case 6: rig.attention.fire()
            case 7: rig.escape.press()
            default: rig.controller.send(.clicked)
            }
            let now = holders()
            #expect(now.count <= 1, "step \(step): \(now) all hold the keyboard")
            #expect(now.first == rig.focus.holder, "step \(step): the arbiter says \(String(describing: rig.focus.holder))")
            if rig.escape.isActive {
                #expect(rig.controller.state.isOpen && rig.controller.isKeyboardEngaged,
                        "step \(step): Escape held by an Island that is not open and engaged")
            }
        }
        rig.controller.stop()
        #expect(!rig.escape.isActive)
        #expect(rig.escape.activationCount == rig.escape.deactivationCount)
        #expect(rig.attention.activationCount == rig.attention.deactivationCount)
    }

    @Test("the module manager releases the keyboard when the Island module stops, even engaged")
    func moduleStop() async {
        let escape = FakeEscapeMonitor()
        let attention = FakeAttentionMonitor()
        let handle = IslandHandle()
        let preferences = InMemoryPreferences()
        let settings = IslandSettings(store: preferences)
        let manager = ModuleManager(preferences: preferences, permissions: NoPermissions(), shortcuts: NoShortcuts())
        manager.register(ModuleCatalog.island) {
            IslandModule(settings: settings, handle: handle) {
                IslandEnvironment(
                    screens: { [Screens.notchless] }, power: FakePower(.battery(50, pluggedIn: false)),
                    sampler: FakeSampler(), presentsPanel: false, observesSystemEvents: false,
                    escapeMonitor: escape, attentionMonitor: attention
                )
            }
        }
        await manager.setEnabled(.island, true)

        // The handle's default is passive (menu bar, URL).
        handle.toggleExpanded()
        #expect(handle.state == .pinned)
        #expect(!escape.isActive && !handle.holdsEscape && manager.focus.holder == nil)
        handle.toggleExpanded()

        handle.open(engagingKeyboard: true)
        #expect(escape.isActive && attention.isActive && handle.holdsEscape)
        #expect(manager.focus.holder == .island)

        // The app shell after a URL-run action.
        handle.releaseKeyboard()
        #expect(!escape.isActive && manager.focus.holder == nil && handle.state == .pinned)

        handle.open(engagingKeyboard: true)
        await manager.suspendAll()
        #expect(!escape.isActive && !attention.isActive && manager.focus.holder == nil, "sleep")
        await manager.resumeAll()
        #expect(!escape.isActive, "waking does not take Escape back")

        handle.open(engagingKeyboard: true)
        #expect(manager.focus.holder == .island)
        await manager.setEnabled(.island, false)
        #expect(!escape.isActive && !attention.isActive)
        #expect(manager.focus.holder == nil)
        #expect(escape.activationCount == escape.deactivationCount)
    }

    @Test("the Island's actions say what they can do and what they did")
    func actions() async {
        let rig = IslandRig()
        let preferences = InMemoryPreferences()
        let handle = IslandHandle()
        let settings = IslandSettings(store: preferences)
        let manager = ModuleManager(preferences: preferences, permissions: NoPermissions(), shortcuts: NoShortcuts())
        manager.register(ModuleCatalog.island) {
            IslandModule(settings: settings, handle: handle) {
                IslandEnvironment(
                    screens: { rig.display.screens }, power: FakePower(.battery(50, pluggedIn: false)),
                    sampler: FakeSampler(), presentsPanel: false, observesSystemEvents: false,
                    escapeMonitor: rig.escape, attentionMonitor: rig.attention
                )
            }
        }
        await manager.setEnabled(.island, true)
        let registry = manager.actions

        for action in registry.actions {
            #expect(action.owner == .island && action.category == .island, "\(action.id)")
            #expect(action.subtitle?.isEmpty == false && !action.keywords.isEmpty, "\(action.id)")
            #expect(!action.isDestructive && !action.affectsPrivacy, "\(action.id)")
        }

        #expect(registry.availability(of: "island.toggle") == .available)
        #expect(registry.availability(of: "island.close") == .unavailable(reason: "The Island is not open"))
        #expect(registry.availability(of: "island.show") == .unavailable(reason: "The Island is not hidden"))
        #expect(await registry.run("island.close") == .unavailable(reason: "The Island is not open"))
        #expect(handle.state == .compact, "a blocked action ran nothing")

        #expect(await registry.run("island.open") == .success(message: "Island opened"))
        #expect(handle.state == .pinned && handle.holdsEscape)
        #expect(registry.availability(of: "island.open") == .unavailable(reason: "The Island is already open"))
        #expect(await registry.run("island.toggle") == .success(message: "Island closed"))
        #expect(!handle.holdsEscape)

        #expect(await registry.run("island.hide") == .success(message: "Island hidden"))
        #expect(registry.availability(of: "island.hide") == .unavailable(reason: "The Island is already hidden"))
        #expect(registry.availability(of: "island.show") == .available)
        #expect(await registry.run("island.show") == .success(message: "Island shown"))

        // No display can host it (menu bar only): opening is explained, not ignored.
        settings.displayMode = .menuBarOnly
        #expect(await eventually { handle.state == .hidden })
        let noDisplay = ActionAvailability.unavailable(reason: "The Island has no display to appear on in this mode")
        #expect(registry.availability(of: "island.toggle") == noDisplay)
        #expect(registry.availability(of: "island.open") == noDisplay)
        #expect(registry.availability(of: "island.hide") == noDisplay)
        #expect(await registry.run("island.toggle") == .unavailable(reason: "The Island has no display to appear on in this mode"))

        await manager.setEnabled(.island, false)
        #expect(registry.actions.isEmpty)
        #expect(await registry.run("island.toggle") == .unavailable(reason: "This action is not available"))
    }
}

@MainActor
@Suite("Island window: never key, never main, and no larger than the surface and its margin")
struct IslandWindowGuaranteeTests {
    @Test("the panel cannot become key or main and does not activate MONO")
    func neverKey() {
        let panel = IslandPanel()
        #expect(!panel.canBecomeKey)
        #expect(!panel.canBecomeMain)
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(!panel.hidesOnDeactivate)
        #expect(!panel.ignoresMouseEvents, "the surface itself takes clicks")
        #expect(!panel.isKeyWindow && !panel.isMainWindow)
        // Asking does not make it so.
        panel.makeKey()
        #expect(!panel.isKeyWindow)
        panel.close()
    }

    @Test("in every state, mode and density the window is the surface plus its margin, and nothing while hidden")
    func windowIsSurfacePlusMargin() {
        let request = activity("shown")
        let states: [IslandState] = [.idle, .compact, .hover, .expanded, .pinned, .dismissing, .activity(request)]
        for screen in [Screens.notched, Screens.notchless, Screens.external(primary: true)] {
            for mode in [IslandDisplayMode.auto, .notch, .floating, .onDemand] {
                guard let placement = IslandLayout.placement(screens: [screen], mode: mode, preference: .automatic) else { continue }
                for density in IslandDensity.allCases {
                    for showsDetail in [false, true] {
                        let items = [IslandComposer.Item(id: IslandWidgetID(rawValue: "a"), span: .half, height: 54),
                                     IslandComposer.Item(id: IslandWidgetID(rawValue: "b"), span: .full, height: 80)]
                        let body = IslandLayout.expandedBodyHeight(
                            boardHeight: IslandLayout.boardHeight(items: items, density: density, showsDetail: showsDetail)
                        )
                        for state in states {
                            let context = "\(state.logDescription) \(mode) \(density) detail:\(showsDetail) on \(screen.name)"
                            let size = IslandLayout.size(for: state, resting: .compact, placement: placement, expandedBodyHeight: body)
                            let surface = IslandLayout.frame(for: size, placement: placement)
                            let margin = IslandLayout.panelMargin(for: state)
                            let window = IslandLayout.panelFrame(for: size, margin: margin, placement: placement)
                            guard surface != .zero else {
                                #expect(window == .zero, "\(context): a window with nothing to show")
                                continue
                            }
                            // Never beyond the surface by more than the margin, on any side.
                            #expect(window.minX == surface.minX - margin.width, "\(context)")
                            #expect(window.maxX == surface.maxX + margin.width, "\(context)")
                            #expect(window.minY == surface.minY - margin.height, "\(context)")
                            #expect(window.maxY == surface.maxY, "\(context): nothing above the screen edge")
                            #expect(margin.width <= 32 && margin.height <= 40, "\(context): the margin is the shadow, not a sheet")
                            // The surface stays on its display.
                            #expect(placement.screenFrame.contains(surface), "\(context)")
                        }
                    }
                }
                #expect(IslandLayout.panelFrame(for: .zero, margin: IslandLayout.panelMargin(for: .hidden), placement: placement) == .zero)
            }
        }
        // Closing keeps the open margin (the surface is still the open one)
        // and rest has the small one.
        #expect(IslandLayout.panelMargin(for: .dismissing) == IslandLayout.panelMargin(for: .pinned))
        #expect(IslandLayout.panelMargin(for: .compact).width < IslandLayout.panelMargin(for: .pinned).width)
    }

    @Test("between two frames the window is their union, then the target: never larger than both")
    func transitions() {
        let rest = CGRect(x: 600, y: 860, width: 240, height: 40)
        let open = CGRect(x: 500, y: 600, width: 440, height: 300)
        for (from, to) in [(rest, open), (open, rest), (open, open)] {
            let plan = IslandLayout.panelTransition(from: from, to: to)
            #expect(plan.immediate == from.union(to))
            #expect(plan.settled == (from.union(to) == to ? nil : to))
        }
        #expect(IslandLayout.panelTransition(from: nil, to: open).immediate == open)
    }
}

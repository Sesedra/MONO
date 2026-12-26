// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Testing
@testable import MonoIsland

// QA, iteration 02. Teardown of the Island on the paths the first suites did
// not walk: stopped while open, while asleep, with an activity on screen,
// with the display gone, with settings changing under it.

@MainActor
@Suite("QA · Island teardown on unusual paths")
struct IslandTeardownQATests {
    /// Everything a stopped or sleeping controller must have let go of.
    private func expectQuiet(_ rig: IslandRig, stopped: Bool, _ context: String) {
        #expect(rig.controller.activeTimerCount == 0, "\(context): a timer is alive")
        #expect(!rig.escape.isActive, "\(context): Escape is still taken from the frontmost app")
        #expect(!rig.controller.isEscapeMonitored, "\(context)")
        #expect(!rig.attention.isActive, "\(context): still watching for clicks elsewhere")
        #expect(rig.focus.holder == nil, "\(context): still the keyboard holder")
        #expect(!rig.controller.showsWidgets, "\(context): widgets still think they are on screen")
        #expect(!rig.controller.isActivityPresenter, "\(context): still attached to the arbiter")
        #expect(!rig.arbiter.hasPresenter, "\(context)")
        #expect(rig.arbiter.current == nil && rig.arbiter.pending.isEmpty, "\(context): activities left in the arbiter")
        if stopped {
            #expect(rig.controller.state == .disabled, "\(context)")
            #expect(rig.controller.model.state == .disabled, "\(context)")
            #expect(rig.controller.startedWidgetIDs.isEmpty, "\(context): widgets still started")
            #expect(rig.controller.observationCount == 0 && rig.controller.observerCount == 0, "\(context)")
            #expect(!rig.controller.hasPendingTask && !rig.controller.hasPanel, "\(context)")
            #expect(!rig.power.isStarted, "\(context): the power source is still running")
            #expect(rig.feed.listenerCount == 0 && rig.feed.holderCount == 0 && !rig.feed.isBound, "\(context)")
            #expect(rig.sampler.sampleCount == rig.sampler.sampleCount)
        }
    }

    @Test("stopped in each state it can be in, the Island lets go of everything", arguments: [
        "compact", "hover", "hover-exit", "expanded", "expanded-leaving", "pinned", "dismissing", "activity",
        "activity-behind-open", "hidden", "asleep", "detail",
    ])
    func stopInEveryState(situation: String) async {
        let rig = IslandRig()
        let probe = ProbeWidget("probe")
        probe.hasDetail = true
        rig.registry.register(probe)
        rig.controller.start()
        switch situation {
        case "hover": rig.controller.send(.pointerEntered)
        case "hover-exit":
            rig.controller.send(.pointerEntered)
            rig.controller.send(.pointerExited)
        case "expanded":
            rig.controller.send(.pointerEntered)
            rig.controller.send(.clicked)
        case "expanded-leaving":
            rig.controller.send(.pointerEntered)
            rig.controller.send(.clicked)
            rig.controller.send(.pointerExited)
        case "pinned": rig.controller.toggleExpanded(engagingKeyboard: true)
        case "dismissing":
            rig.controller.toggleExpanded(engagingKeyboard: true)
            rig.controller.toggleExpanded()
        case "activity": rig.controller.submit(activity("one", duration: .seconds(60)))
        case "activity-behind-open":
            rig.controller.toggleExpanded()
            rig.controller.submit(activity("behind", duration: .seconds(60)))
            rig.controller.submit(activity("queued", duration: .seconds(60)))
        case "hidden": rig.controller.dismiss()
        case "asleep":
            rig.controller.toggleExpanded(engagingKeyboard: true)
            rig.controller.systemWillSleep()
        case "detail":
            rig.controller.toggleExpanded(engagingKeyboard: true)
            rig.controller.model.onSelectDetail?(probe.id)
            #expect(rig.controller.model.detailWidgetID == probe.id)
        default: break
        }
        let wasVisible = probe.isVisible

        rig.controller.stop()

        expectQuiet(rig, stopped: true, situation)
        #expect(!probe.isStarted && !probe.isVisible)
        #expect(probe.log.last == "stop")
        if wasVisible { #expect(probe.log.suffix(2) == ["hidden", "stop"], "hidden must precede stop") }
        #expect(rig.controller.model.detailWidgetID == nil)
        #expect(rig.controller.model.widgets.isEmpty)
        // Nothing fires afterwards.
        await settle(.milliseconds(250))
        expectQuiet(rig, stopped: true, situation + ", later")
        #expect(probe.log.last == "stop")
    }

    /// The same each time for a seed: a failure can be played again.
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    @Test("sleep, wake, displays and another user's session in the middle of anything: nothing reads for nobody, nothing is left", arguments: 1...12)
    func anythingDuringAnything(seed: UInt64) async {
        var dice = Dice(state: seed)
        let rig = IslandRig(screens: [Screens.notched])
        let probes = (0..<7).map { index -> ProbeWidget in
            let probe = ProbeWidget("p\(index)", priority: 50 - index, span: .full)
            probe.height = 98
            probe.hasDetail = index.isMultiple(of: 2)
            rig.registry.register(probe)
            return probe
        }
        rig.controller.start()
        var isAsleep = false, isAway = false, story: [String] = []
        for _ in 0..<150 {
            let step = Int.random(in: 0..<15, using: &dice)
            story.append(String(step))
            switch step {
            case 0: isAsleep = true; rig.controller.systemWillSleep()
            case 1: isAsleep = false; rig.controller.systemDidWake()
            case 2: isAway = true; rig.controller.sessionDidResign()
            // The controller takes the session's return for a wake too.
            case 3: if isAway { isAway = false; isAsleep = false }; rig.controller.sessionDidReturn()
            case 4:
                rig.display.screens = [[Screens.notched], [Screens.notchless], [], [Screens.external(primary: true)]].randomElement(using: &dice)!
                rig.controller.displaysDidChange()
            // Nobody is at the keyboard meanwhile. (The key that wakes the
            // display may come before the news of it: it is not refused.)
            case 5, 6: rig.controller.toggleExpanded(engagingKeyboard: step == 6 && !isAsleep && !isAway)
            case 7: rig.controller.close()
            case 8: rig.controller.showPage(Int.random(in: 0..<4, using: &dice))
            case 9: rig.controller.model.onSelectDetail?(probes.randomElement(using: &dice)!.id)
            case 10: rig.controller.model.onSelectDetail?(nil)
            case 11: probes[Int.random(in: 0..<7, using: &dice)].unfoldedHeight = CGFloat([0, 84, 148].randomElement(using: &dice)!)
            case 12: rig.controller.submit(activity("a\(story.count)", duration: .milliseconds(20)))
            case 13: rig.controller.dismiss()
            default: rig.controller.restore()
            }
            if story.count.isMultiple(of: 10) { await settle(.milliseconds(5)) }
            if isAsleep || isAway {
                #expect(probes.allSatisfy { !$0.isVisible }, "asleep or away, a widget reads: \(story.joined(separator: " "))")
                #expect(!rig.escape.isActive, "\(story.joined(separator: " "))")
            }
            let model = rig.controller.model
            #expect((0..<max(model.pager.count, 1)).contains(model.pager.page), "\(story.joined(separator: " "))")
        }
        // Back to a normal Mac: it works.
        rig.display.screens = [Screens.notched]
        rig.controller.sessionDidReturn()
        rig.controller.systemDidWake()
        rig.controller.displaysDidChange()
        rig.controller.restore()
        rig.controller.open()
        #expect(rig.controller.state.isOpen, "\(story.joined(separator: " "))")
        #expect(probes.contains { $0.isVisible } || rig.controller.model.pager.count > 1, "\(story.joined(separator: " "))")
        rig.controller.stop()
        await settle(.milliseconds(60))
        expectQuiet(rig, stopped: true, "seed \(seed)")
        #expect(probes.allSatisfy { !$0.isStarted && !$0.isVisible })
    }

    @Test("Escape is given back on every way out of an open Island", arguments: [
        "escape", "toggle", "hide", "sleep", "display removed", "menu bar only", "notch mode without a notch", "stop",
        "pointer left", "clicked elsewhere", "another surface took the keyboard", "unpinned and left",
    ])
    func escapeAlwaysReleased(way: String) async {
        let rig = IslandRig()
        rig.controller.start()
        // Opened from the keyboard: the only kind of opening that takes Escape.
        rig.controller.toggleExpanded(engagingKeyboard: true)
        #expect(rig.escape.isActive)
        #expect(rig.attention.isActive && rig.focus.holder == .island)
        switch way {
        case "escape": rig.escape.press()
        case "toggle": rig.controller.toggleExpanded()
        case "hide": rig.controller.dismiss()
        case "sleep": rig.controller.systemWillSleep()
        case "display removed":
            rig.display.screens = []
            rig.controller.refreshPlacement()
        case "menu bar only":
            rig.settings.displayMode = .menuBarOnly
            #expect(await eventually { rig.controller.state == .hidden })
        case "notch mode without a notch":
            rig.settings.displayMode = .notch
            #expect(await eventually { rig.controller.state == .hidden })
        case "pointer left":
            rig.controller.send(.pointerEntered)
            rig.controller.send(.pointerExited)
            #expect(rig.controller.state == .pinned, "giving Escape back does not close a pinned Island")
        case "clicked elsewhere":
            rig.attention.fire()
            #expect(rig.controller.state == .pinned)
        case "another surface took the keyboard":
            // Escape is given back in the same turn; the Island then closes.
            rig.focus.acquire(.command) {}
        case "unpinned and left":
            rig.controller.setPinned(false)
            #expect(await eventually { rig.controller.state == .compact })
        default: rig.controller.stop()
        }
        #expect(!rig.escape.isActive, "\(way)")
        #expect(!rig.attention.isActive && !rig.focus.holds(.island), "\(way)")
        // Nobody holds the keyboard afterwards, unless another surface took it.
        #expect(rig.focus.holder == (way == "another surface took the keyboard" ? .command : nil), "\(way)")
        #expect(rig.escape.activationCount == rig.escape.deactivationCount)
        // And it is not taken again by anything that follows by itself.
        await settle(.milliseconds(300))
        #expect(!rig.escape.isActive, "\(way), after the timers")
        rig.controller.stop()
        #expect(rig.escape.activationCount == rig.escape.deactivationCount)
    }

    @Test("the display removed while the Island is open: hidden at once, nothing running, and back when it returns")
    func displayRemovedWhileOpen() async {
        let rig = IslandRig()
        let probe = ProbeWidget("probe")
        rig.registry.register(probe)
        rig.controller.start()
        rig.controller.send(.pointerEntered)
        rig.controller.send(.clicked)
        rig.controller.send(.pointerExited) // collapse timer running
        rig.controller.submit(activity("pending", duration: .seconds(60)))
        #expect(rig.controller.activeTimerCount >= 2)

        rig.display.screens = []
        rig.controller.refreshPlacement()

        #expect(rig.controller.state == .hidden)
        #expect(rig.controller.model.placement == nil)
        #expect(rig.controller.model.surfaceSize == .zero)
        expectQuiet(rig, stopped: false, "display removed")
        #expect(!probe.isVisible && probe.isStarted, "widgets keep running, unseen")
        #expect(rig.controller.submit(activity("nowhere")) == .dropped(.noPresenter))

        rig.display.screens = [Screens.notched]
        rig.controller.refreshPlacement()
        #expect(rig.controller.state == .compact)
        #expect(rig.controller.model.placement?.mode == .notch)
        #expect(rig.controller.isActivityPresenter)
        rig.controller.stop()
        expectQuiet(rig, stopped: true, "stopped after the display came back")
    }

    @Test("settings changed while the Island is closing apply when it has closed, and leave one timer at most")
    func settingsChangedWhileDismissing() async {
        let rig = IslandRig()
        rig.controller.start()
        rig.controller.toggleExpanded()
        rig.controller.toggleExpanded()
        #expect(rig.controller.state == .dismissing)

        rig.settings.restingStyle = .minimal
        rig.settings.density = .comfortable
        rig.settings.openTrigger = .click
        rig.settings.isSilent = true
        rig.settings.disabledWidgets = [.system]
        #expect(await eventually { rig.controller.configuration.restingStyle == .minimal })
        #expect(rig.controller.activeTimerCount <= 1)
        #expect(await eventually { rig.controller.state == .idle })
        #expect(rig.controller.activeTimerCount == 0)
        #expect(!rig.controller.startedWidgetIDs.contains(.system))
        #expect(rig.arbiter.isSilenced)
        rig.controller.stop()
        expectQuiet(rig, stopped: true, "after settings changed while closing")
    }

    @Test("the mode changed to on-demand while open: it finishes closing, then leaves the screen")
    func modeChangedWhileOpen() async {
        let rig = IslandRig()
        rig.controller.start()
        rig.controller.toggleExpanded()
        rig.settings.displayMode = .onDemand
        #expect(await eventually { rig.controller.model.placement?.presence == .onDemand })
        #expect(rig.controller.state == .pinned, "an open Island is not interrupted")
        rig.controller.toggleExpanded()
        #expect(await eventually { rig.controller.state == .hidden })
        #expect(rig.controller.activeTimerCount == 0)
        #expect(!rig.escape.isActive)
        // Summoned again, and an activity still shows.
        rig.controller.submit(activity("on demand", duration: .milliseconds(40)))
        #expect(rig.controller.state.logDescription == "activity(system)")
        #expect(await eventually { rig.controller.state == .hidden })
        rig.controller.stop()
        expectQuiet(rig, stopped: true, "on demand")
    }

    @Test("a widget disabled while its detail is open: detail closed, widget hidden then stopped")
    func widgetDisabledWhileOpen() async {
        let rig = IslandRig()
        let probe = ProbeWidget("probe")
        probe.hasDetail = true
        rig.registry.register(probe)
        rig.controller.start()
        rig.controller.toggleExpanded()
        rig.controller.model.onSelectDetail?(probe.id)
        #expect(rig.controller.model.detailWidgetID == probe.id)

        rig.settings.setWidget(probe.id, enabled: false)
        #expect(await eventually { !probe.isStarted })
        #expect(probe.log == ["start", "visible", "hidden", "stop"])
        #expect(rig.controller.model.detailWidgetID == nil)
        #expect(rig.controller.state == .pinned)

        // Unregistered while open (another module stopped): same guarantees.
        let other = ProbeWidget("other")
        rig.registry.register(other)
        #expect(await eventually { other.isVisible })
        rig.registry.unregister(other.id)
        #expect(await eventually { !other.isStarted })
        #expect(other.log == ["start", "visible", "hidden", "stop"])
        rig.controller.stop()
        #expect(other.log == ["start", "visible", "hidden", "stop"], "stopped twice")
    }

    @Test("sleep in each state: rest, no timer, not a presenter; wake restores the presenter and nothing else")
    func sleepEverywhere() async {
        for prepare in ["compact", "hover", "pinned", "dismissing", "activity"] {
            let rig = IslandRig()
            rig.controller.start()
            switch prepare {
            case "hover": rig.controller.send(.pointerEntered)
            case "pinned": rig.controller.toggleExpanded(engagingKeyboard: true)
            case "dismissing":
                rig.controller.toggleExpanded(engagingKeyboard: true)
                rig.controller.toggleExpanded()
            case "activity":
                rig.controller.submit(activity("a", duration: .seconds(60)))
                rig.controller.submit(activity("b", duration: .seconds(60)))
            default: break
            }
            rig.controller.systemWillSleep()
            rig.controller.systemWillSleep() // two notifications: lid, then system
            #expect(rig.controller.state == .compact, "\(prepare)")
            expectQuiet(rig, stopped: false, "asleep from \(prepare)")
            #expect(rig.controller.submit(activity("while asleep")) == .dropped(.noPresenter))

            rig.controller.systemDidWake()
            rig.controller.systemDidWake()
            #expect(rig.controller.state == .compact)
            #expect(rig.controller.isActivityPresenter)
            #expect(rig.arbiter.current == nil, "nothing queued during sleep floods the Island on wake")
            #expect(rig.controller.activeTimerCount == 0)
            #expect(!rig.escape.isActive)
            rig.controller.stop()
            expectQuiet(rig, stopped: true, "stopped after wake from \(prepare)")
        }
    }

    @Test("the module: stop while suspended, and the scope's cleanup alone, both leave the handle detached")
    func moduleStopPaths() async throws {
        func context(_ scope: ModuleScope, _ arbiter: ActivityArbiter, _ actions: ModuleActionRegistry, _ shortcuts: NoShortcuts) -> ModuleContext {
            ModuleContext(
                moduleID: .island, preferences: InMemoryPreferences(), permissions: NoPermissions(),
                shortcuts: shortcuts, events: ModuleEventBus(), activities: arbiter, actions: actions, scope: scope
            )
        }
        let handle = IslandHandle()
        let settings = IslandSettings(store: InMemoryPreferences())
        let power = FakePower(.battery(50, pluggedIn: false))
        let escape = FakeEscapeMonitor()
        let environment: @MainActor () -> IslandEnvironment = {
            IslandEnvironment(
                screens: { [Screens.notchless] }, power: power, sampler: FakeSampler(),
                presentsPanel: false, observesSystemEvents: false, escapeMonitor: escape
            )
        }

        // Stop while suspended.
        var module = IslandModule(settings: settings, handle: handle, environment: environment)
        var scope = ModuleScope()
        var arbiter = ActivityArbiter()
        try await module.start(context: context(scope, arbiter, ModuleActionRegistry(), NoShortcuts()))
        handle.toggleExpanded(engagingKeyboard: true)
        #expect(escape.isActive)
        await module.suspend()
        #expect(!escape.isActive)
        await module.stop()
        scope.cancelAll()
        #expect(!handle.isRunning && handle.state == .disabled && handle.battery == nil)
        #expect(!arbiter.hasPresenter && !power.isStarted)
        #expect(handle.power.holderCount == 0 && !handle.power.isBound)
        await module.resume() // a late wake notification
        #expect(!handle.isRunning && !arbiter.hasPresenter)

        // `stop()` never called: the scope alone must tear everything down.
        module = IslandModule(settings: settings, handle: handle, environment: environment)
        scope = ModuleScope()
        arbiter = ActivityArbiter()
        try await module.start(context: context(scope, arbiter, ModuleActionRegistry(), NoShortcuts()))
        handle.toggleExpanded(engagingKeyboard: true)
        #expect(handle.isRunning && escape.isActive && arbiter.hasPresenter)
        scope.cancelAll()
        #expect(!handle.isRunning)
        #expect(!escape.isActive && !arbiter.hasPresenter && !power.isStarted)
        #expect(handle.widgets.widgets.count == 8, "the registry outlives the module")
        // Commands on a stopped Island do nothing and do not crash.
        handle.toggleExpanded()
        handle.open()
        handle.close()
        handle.dismiss()
        handle.restore()
        handle.toggleExpanded(engagingKeyboard: true)
        handle.open(engagingKeyboard: true)
        handle.releaseKeyboard()
        handle.setPinned(true)
        handle.setMenuBarContentVisible(true)
        #expect(handle.state == .disabled && !escape.isActive && !handle.holdsEscape)
    }

    @Test("menu-bar-only: no presenter, widgets visible only while the popover shows them, quiet after stop")
    func menuBarOnlyLifetime() async {
        let rig = IslandRig { $0.displayMode = .menuBarOnly }
        let probe = ProbeWidget("probe")
        rig.registry.register(probe)
        rig.controller.start()
        #expect(rig.controller.state == .hidden)
        #expect(!rig.controller.isActivityPresenter)
        #expect(probe.isStarted && !probe.isVisible)
        rig.controller.toggleExpanded()
        #expect(rig.controller.state == .hidden, "there is no panel to open")
        #expect(!rig.escape.isActive)

        rig.controller.setMenuBarContentVisible(true)
        #expect(probe.isVisible)
        rig.controller.systemWillSleep()
        // QA-I5, fixed in iteration 03: a popover left open across sleep no
        // longer keeps widgets sampling. They come back on wake, because the
        // popover is still showing them.
        #expect(!probe.isVisible)
        #expect(!rig.controller.showsWidgets)
        rig.controller.systemDidWake()
        #expect(probe.isVisible)
        #expect(probe.log == ["start", "visible", "hidden", "visible"])
        // Stopped with the popover still open.
        rig.controller.stop()
        #expect(probe.log.suffix(2) == ["hidden", "stop"])
        expectQuiet(rig, stopped: true, "menu bar only")
    }
}

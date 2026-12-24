// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoCore
import Testing
@testable import MonoIsland

/// Activities reach the Island through the `ActivityArbiter`. These tests
/// drive the real arbiter and the real controller together.
@MainActor
@Suite("Island activities")
struct IslandActivityTests {
    // MARK: Power

    @Test("connecting the charger submits a power activity with the real level")
    func chargerConnected() throws {
        let rig = IslandRig()
        rig.controller.start()
        rig.power.emit(.battery(61, pluggedIn: true, charging: true))

        let current = try #require(rig.arbiter.current)
        #expect(current.kind == .power)
        #expect(current.source == .island)
        #expect(current.coalescingKey == "power")
        #expect(current.value == "61%")
        #expect(current.title == "Charging")
        #expect(current.tone == .positive)
        #expect(rig.controller.state == .activity(current))
        #expect(rig.feed.state.isCharging)
        rig.controller.stop()
    }

    @Test("disconnecting raises the opposite activity, which replaces the first in place")
    func chargerDisconnected() throws {
        let rig = IslandRig(screens: [Screens.notched], battery: .battery(80, pluggedIn: true, charging: true))
        rig.controller.start()
        rig.power.emit(.battery(80, pluggedIn: false))
        let unplugged = try #require(rig.arbiter.current)
        #expect(unplugged.title == "On battery")
        #expect(unplugged.tone == .neutral)
        #expect(rig.controller.state == .activity(unplugged))

        // Plugging back in at once: same coalescing key, nothing queues.
        rig.power.emit(.battery(80, pluggedIn: true, charging: true))
        let plugged = try #require(rig.arbiter.current)
        #expect(plugged.id != unplugged.id)
        #expect(rig.arbiter.pending.isEmpty)
        #expect(rig.controller.state == .activity(plugged))
        #expect(rig.controller.activeTimerCount == 1)
        rig.controller.stop()
    }

    @Test("a level change alone updates the widget without an activity")
    func levelChange() {
        let rig = IslandRig()
        rig.controller.start()
        rig.power.emit(.battery(59, pluggedIn: false))
        #expect(rig.controller.state == .compact)
        #expect(rig.arbiter.current == nil)
        #expect(rig.feed.state.level == 59)
        rig.controller.stop()
    }

    @Test("the charger activity can be turned off, live, and the battery widget keeps its data")
    func powerActivitySetting() async {
        let rig = IslandRig { $0.showsPowerActivity = false }
        rig.controller.start()
        rig.power.emit(.battery(61, pluggedIn: true, charging: true))
        #expect(rig.controller.state == .compact)
        #expect(rig.arbiter.current == nil)
        #expect(rig.feed.state.isPluggedIn)

        rig.settings.showsPowerActivity = true
        await settle()
        rig.power.emit(.battery(61, pluggedIn: false))
        #expect(rig.arbiter.current?.kind == .power)
        rig.controller.stop()
    }

    @Test("with the battery widget and the charger activity both off, the power source is not even started")
    func powerSourceOnlyWhenNeeded() async {
        let rig = IslandRig {
            $0.showsPowerActivity = false
            $0.setWidget(.battery, enabled: false)
        }
        rig.controller.start()
        #expect(!rig.power.isStarted)
        #expect(rig.feed.holderCount == 0)

        rig.settings.setWidget(.battery, enabled: true)
        #expect(await eventually { rig.power.isStarted })
        rig.settings.setWidget(.battery, enabled: false)
        #expect(await eventually { !rig.power.isStarted })
        rig.controller.stop()
    }

    @Test("what changed during sleep is not announced on wake")
    func wakeIsQuiet() {
        let rig = IslandRig()
        rig.controller.start()
        rig.controller.systemWillSleep()
        // The charger was connected while the Mac slept.
        rig.power.current = .battery(70, pluggedIn: true, charging: true)
        rig.controller.systemDidWake()
        #expect(rig.feed.state.isPluggedIn)
        #expect(rig.arbiter.current == nil)
        #expect(rig.controller.state == .compact)
        rig.controller.stop()
    }

    // MARK: Arbitration

    @Test("simultaneous activities: one at a time, highest priority first, then oldest")
    func simultaneous() throws {
        let rig = IslandRig()
        rig.controller.start()
        let first = activity("first")
        let low = activity("low", priority: .low)
        let second = activity("second")
        let high = activity("high", priority: .high)

        #expect(rig.controller.submit(first) == .presented(preempted: nil))
        #expect(rig.controller.state == .activity(first))
        #expect(rig.controller.submit(low) == .queued(position: 1))
        #expect(rig.controller.submit(second) == .queued(position: 1))
        #expect(rig.controller.state == .activity(first))

        // A higher priority interrupts what is on screen.
        #expect(rig.controller.submit(high) == .presented(preempted: first.id))
        #expect(rig.controller.state == .activity(high))
        #expect(rig.controller.activeTimerCount == 1)

        // Each one ends and the next takes over directly, in order.
        rig.controller.send(.timerFired(.activity(high.id)))
        #expect(rig.controller.state == .activity(second))
        rig.controller.send(.timerFired(.activity(second.id)))
        #expect(rig.controller.state == .activity(low))
        rig.controller.send(.timerFired(.activity(low.id)))
        #expect(rig.controller.state == .compact)
        #expect(rig.arbiter.current == nil)
        #expect(rig.controller.activeTimerCount == 0)
        rig.controller.stop()
    }

    @Test("a timer that fires late, for an activity already replaced, ends nothing")
    func lateTimer() {
        let rig = IslandRig()
        rig.controller.start()
        let old = activity("old")
        let urgent = activity("urgent", priority: .critical)
        rig.controller.submit(old)
        rig.controller.submit(urgent)
        #expect(rig.controller.state == .activity(urgent))

        rig.controller.send(.timerFired(.activity(old.id)))
        #expect(rig.controller.state == .activity(urgent))
        #expect(rig.arbiter.current == urgent)

        // The arbiter is just as indifferent to a stale identifier.
        rig.arbiter.finishCurrent(old.id)
        #expect(rig.arbiter.current == urgent)
        rig.controller.stop()
    }

    @Test("an activity ends by itself after its own duration")
    func endsByItself() async {
        let rig = IslandRig()
        rig.controller.start()
        let brief = activity("brief", duration: .milliseconds(40))
        rig.controller.submit(brief)
        #expect(rig.controller.activeTimerCount == 1)
        #expect(await eventually { rig.controller.state == .compact })
        #expect(rig.arbiter.current == nil)
        #expect(rig.controller.activeTimerCount == 0)
        rig.controller.stop()
    }

    @Test("an activity without a duration uses the user's setting")
    func durationSetting() async {
        let rig = IslandRig { $0.activityDuration = 1.5 }
        rig.controller.start()
        let started = ContinuousClock.now
        rig.controller.submit(activity("default"))
        #expect(rig.controller.configuration.activityDuration == .milliseconds(1500))
        #expect(await eventually { rig.controller.state == .compact })
        // Not before its time. (How much later depends on how busy the Mac is.)
        #expect(ContinuousClock.now - started >= .milliseconds(1400))
        rig.controller.stop()
    }

    @Test("a module submitting straight to the arbiter is shown too")
    func externalSubmission() async {
        let rig = IslandRig()
        rig.controller.start()
        let request = activity("from a module")
        #expect(rig.arbiter.submit(request) == .presented(preempted: nil))
        #expect(await eventually { rig.controller.state == .activity(request) })

        // Withdrawn by its module: it leaves the screen.
        rig.arbiter.cancelAll(from: .clipboard)
        #expect(await eventually { rig.controller.state == .compact })
        #expect(rig.controller.activeTimerCount == 0)
        rig.controller.stop()
    }

    @Test("silent mode: only critical activities are shown, and the setting applies live")
    func silentMode() async {
        let rig = IslandRig { $0.isSilent = true }
        rig.controller.start()
        #expect(rig.arbiter.isSilenced)

        #expect(rig.controller.submit(activity("quiet")) == .dropped(.silenced))
        #expect(rig.controller.state == .compact)
        rig.power.emit(.battery(60, pluggedIn: true, charging: true))
        #expect(rig.controller.state == .compact)

        let critical = activity("battery very low", priority: .critical)
        #expect(rig.controller.submit(critical) == .presented(preempted: nil))
        #expect(rig.controller.state == .activity(critical))
        rig.controller.send(.timerFired(.activity(critical.id)))

        rig.settings.isSilent = false
        #expect(await eventually { !rig.arbiter.isSilenced })
        let normal = activity("normal")
        rig.controller.submit(normal)
        #expect(rig.controller.state == .activity(normal))

        // Turning it on removes what is on screen.
        rig.settings.isSilent = true
        #expect(await eventually { rig.controller.state == .compact })
        #expect(rig.controller.activeTimerCount == 0)
        rig.controller.stop()
    }

    @Test("an activity never interrupts an open Island", arguments: [true, false])
    func neverInterruptsOpen(pinned: Bool) async {
        let rig = IslandRig()
        rig.controller.start()
        if pinned {
            rig.controller.toggleExpanded()
        } else {
            rig.controller.send(.pointerEntered)
            rig.controller.send(.clicked)
        }
        let open = rig.controller.state
        #expect(open == (pinned ? .pinned : .expanded))

        let request = activity("while open", priority: .critical)
        #expect(rig.controller.submit(request) == .presented(preempted: nil))
        rig.power.emit(.battery(60, pluggedIn: true, charging: true))
        #expect(rig.controller.state == open)
        #expect(rig.controller.model.state == open)

        // Its time runs out behind the open Island: the queue still drains.
        rig.controller.send(.timerFired(.activity(request.id)))
        #expect(rig.controller.state == open)
        #expect(rig.arbiter.current?.kind == .power)
        rig.controller.stop()
    }

    @Test("an activity that arrived while the Island was open is shown when it closes, for the time it has left")
    func shownAfterClose() async {
        let rig = IslandRig()
        rig.controller.start()
        rig.controller.toggleExpanded()
        let request = activity("while open", duration: .seconds(30))
        rig.controller.submit(request)
        #expect(rig.controller.state == .pinned)

        rig.controller.toggleExpanded()
        #expect(rig.controller.state == .dismissing)
        #expect(await eventually { rig.controller.state == .activity(request) })
        rig.controller.send(.timerFired(.activity(request.id)))
        #expect(rig.controller.state == .compact)
        rig.controller.stop()
    }

    @Test("opening the Island over an activity finishes it, and the next one waits behind the open Island")
    func openingFinishesActivity() {
        let rig = IslandRig()
        rig.controller.start()
        let first = activity("first")
        let second = activity("second")
        rig.controller.submit(first)
        rig.controller.submit(second)

        rig.controller.send(.clicked)
        #expect(rig.controller.state == .expanded)
        #expect(rig.arbiter.current == second)
        #expect(rig.controller.activeTimerCount == 1)
        rig.controller.stop()
    }

    @Test("hidden by the user, the Island shows no activity but lets the queue drain")
    func hiddenByUser() async {
        let rig = IslandRig()
        rig.controller.start()
        rig.controller.dismiss()
        let request = activity("unseen", duration: .milliseconds(30))
        rig.controller.submit(request)
        #expect(rig.controller.state == .hidden)
        #expect(await eventually { rig.arbiter.current == nil })
        #expect(rig.controller.state == .hidden)
        rig.controller.stop()
    }

    @Test("sleep empties the queue and wake starts from nothing")
    func sleepDropsActivities() {
        let rig = IslandRig()
        rig.controller.start()
        rig.controller.submit(activity("one"))
        rig.controller.submit(activity("two"))
        rig.controller.toggleExpanded()

        rig.controller.systemWillSleep()
        #expect(rig.controller.state == .compact)
        #expect(rig.controller.activeTimerCount == 0)
        #expect(rig.arbiter.current == nil && rig.arbiter.pending.isEmpty)
        #expect(!rig.arbiter.hasPresenter)
        #expect(!rig.escape.isActive)
        // Nothing can be queued while asleep.
        #expect(rig.arbiter.submit(activity("asleep")) == .dropped(.noPresenter))

        rig.controller.systemDidWake()
        #expect(rig.arbiter.hasPresenter)
        #expect(rig.controller.state == .compact)
        let after = activity("after")
        rig.controller.submit(after)
        #expect(rig.controller.state == .activity(after))
        rig.controller.stop()
    }

    @Test("the Island presents activities only while it has somewhere to show them")
    func presenterFollowsPlacement() async {
        let rig = IslandRig { $0.displayMode = .notch }
        rig.controller.start()
        // Notch mode on a Mac without a notch: hidden, and not a presenter.
        #expect(rig.controller.state == .hidden)
        #expect(!rig.arbiter.hasPresenter)
        #expect(rig.controller.submit(activity()) == .dropped(.noPresenter))

        rig.settings.displayMode = .auto
        #expect(await eventually { rig.arbiter.hasPresenter })
        #expect(rig.controller.state == .compact)

        let request = activity("shown")
        rig.controller.submit(request)
        #expect(rig.controller.state == .activity(request))

        // The display goes away with an activity on screen.
        rig.display.screens = []
        rig.controller.refreshPlacement()
        #expect(rig.controller.state == .hidden)
        #expect(!rig.arbiter.hasPresenter)
        #expect(rig.arbiter.current == nil)
        #expect(rig.controller.activeTimerCount == 0)
        rig.controller.stop()
    }
}

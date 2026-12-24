// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import MonoCore
import Testing
@testable import MonoIsland

@Suite("Island states")
struct IslandStateMachineTests {
    func machine(
        trigger: IslandOpenTrigger = .hover, resting: IslandRestingStyle = .compact
    ) -> IslandStateMachine {
        var configuration = IslandConfiguration()
        configuration.openTrigger = trigger
        configuration.restingStyle = resting
        return IslandStateMachine(configuration: configuration)
    }

    func running(
        trigger: IslandOpenTrigger = .hover, resting: IslandRestingStyle = .compact,
        presence: IslandPresence = .resting
    ) -> IslandStateMachine {
        var m = machine(trigger: trigger, resting: resting)
        _ = m.handle(.enabled(presence))
        return m
    }

    /// Opened by hovering: `expanded`, pointer inside.
    func hoverOpened() -> IslandStateMachine {
        var m = running()
        _ = m.handle(.pointerEntered)
        _ = m.handle(.timerFired(.hoverIntent))
        return m
    }

    func starts(_ timer: IslandTimer, in effects: [IslandEffect]) -> Bool {
        effects.contains { if case .startTimer(timer, _) = $0 { true } else { false } }
    }

    let plug = activity("Charging")

    // MARK: Enabling

    @Test("starts disabled and ignores everything until enabled")
    func disabledByDefault() {
        var m = machine()
        #expect(m.state == .disabled)
        let events: [IslandEvent] = [
            .pointerEntered, .pointerExited, .pointerTravelling, .clicked, .toggleExpanded, .summon,
            .setPinned(true), .collapse, .activityChanged(plug), .restore, .dismiss, .systemWillSleep,
            .timerFired(.hoverIntent), .timerFired(.dismiss), .presenceChanged(.resting),
        ]
        for event in events {
            do { let produced = m.handle(event); #expect(produced.isEmpty) }
            #expect(m.state == .disabled)
        }
    }

    @Test("enabling rests in the configured style")
    func enable() {
        #expect(running(resting: .compact).state == .compact)
        #expect(running(resting: .minimal).state == .idle)
    }

    @Test("enabling with no display to host it stays hidden until one appears")
    func enableWithoutPlacement() {
        var m = machine()
        _ = m.handle(.enabled(.none))
        #expect(m.state == .hidden)
        _ = m.handle(.presenceChanged(.resting))
        #expect(m.state == .compact)
    }

    @Test("an on-demand Island has no resting surface")
    func enableOnDemand() {
        #expect(running(presence: .onDemand).state == .hidden)
    }

    // MARK: Hover intent

    @Test("hover trigger: the pointer enters, the intent timer starts with the configured delay, then it opens")
    func hoverOpens() {
        var configuration = IslandConfiguration()
        configuration.hoverIntentDelay = .milliseconds(300)
        var m = IslandStateMachine(configuration: configuration)
        _ = m.handle(.enabled(.resting))

        let effects = m.handle(.pointerEntered)
        #expect(m.state == .hover)
        #expect(effects.contains(.startTimer(.hoverIntent, .milliseconds(300))))

        _ = m.handle(.timerFired(.hoverIntent))
        #expect(m.state == .expanded)
    }

    @Test("crossing the Island does not open it")
    func passingPointer() {
        var m = running()
        _ = m.handle(.pointerEntered)
        let exit = m.handle(.pointerExited)
        // Not at rest yet: the exit may be a slip.
        #expect(m.state == .hover)
        #expect(exit.contains(.startTimer(.hoverExit, m.configuration.hoverExitGrace)))

        // The intent timer fires while the pointer is away: nothing opens.
        _ = m.handle(.timerFired(.hoverIntent))
        #expect(m.state == .hover)

        let rest = m.handle(.timerFired(.hoverExit))
        #expect(m.state == .compact)
        #expect(rest.contains(.cancelTimer(.hoverIntent)))

        // Late timers change nothing.
        _ = m.handle(.timerFired(.hoverIntent))
        _ = m.handle(.timerFired(.hoverExit))
        #expect(m.state == .compact)
    }

    @Test("slipping off and coming straight back does not restart the wait")
    func exitAndReturnKeepsIntent() {
        var m = running()
        _ = m.handle(.pointerEntered)
        _ = m.handle(.pointerExited)
        let back = m.handle(.pointerEntered)
        #expect(m.state == .hover)
        #expect(back.contains(.cancelTimer(.hoverExit)))
        #expect(!starts(.hoverIntent, in: back))

        _ = m.handle(.timerFired(.hoverIntent))
        #expect(m.state == .expanded)
    }

    @Test("the wait ending during a slip opens the Island as soon as the pointer is back")
    func intentElapsedDuringSlip() {
        var m = running()
        _ = m.handle(.pointerEntered)
        _ = m.handle(.pointerExited)
        _ = m.handle(.timerFired(.hoverIntent))
        #expect(m.state == .hover)
        _ = m.handle(.pointerEntered)
        #expect(m.state == .expanded)
    }

    @Test("a pointer still travelling over the Island restarts the wait")
    func travellingRestartsIntent() {
        var m = running()
        _ = m.handle(.pointerEntered)
        let effects = m.handle(.pointerTravelling)
        #expect(m.state == .hover)
        #expect(effects == [.startTimer(.hoverIntent, m.configuration.hoverIntentDelay)])

        // Once it settles, the (restarted) timer opens it.
        _ = m.handle(.timerFired(.hoverIntent))
        #expect(m.state == .expanded)
    }

    @Test("travelling means nothing outside a hover, or with the click trigger")
    func travellingIgnored() {
        var atRest = running()
        do { let produced = atRest.handle(.pointerTravelling); #expect(produced.isEmpty) }

        var open = hoverOpened()
        do { let produced = open.handle(.pointerTravelling); #expect(produced.isEmpty) }
        #expect(open.state == .expanded)

        var click = running(trigger: .click)
        _ = click.handle(.pointerEntered)
        do { let produced = click.handle(.pointerTravelling); #expect(produced.isEmpty) }
    }

    @Test("click trigger: hovering highlights but never opens by itself")
    func clickTriggerHover() {
        var m = running(trigger: .click)
        let effects = m.handle(.pointerEntered)
        #expect(m.state == .hover)
        #expect(!starts(.hoverIntent, in: effects))
        _ = m.handle(.timerFired(.hoverIntent))
        #expect(m.state == .hover)
        _ = m.handle(.pointerExited)
        _ = m.handle(.timerFired(.hoverExit))
        #expect(m.state == .compact)
    }

    @Test("a click opens immediately with either trigger", arguments: [IslandOpenTrigger.hover, .click])
    func clickOpens(trigger: IslandOpenTrigger) {
        var m = running(trigger: trigger)
        _ = m.handle(.pointerEntered)
        let effects = m.handle(.clicked)
        #expect(m.state == .expanded)
        #expect(effects.contains(.cancelTimer(.hoverIntent)))
    }

    // MARK: Expanded and its grace

    @Test("leaving an open Island closes it after the grace period, through dismissing")
    func leaveCloses() {
        var m = hoverOpened()
        let exit = m.handle(.pointerExited)
        #expect(m.state == .expanded)
        #expect(exit.contains(.startTimer(.collapse, m.configuration.collapseDelay)))

        let closing = m.handle(.timerFired(.collapse))
        #expect(m.state == .dismissing)
        #expect(closing.contains(.startTimer(.dismiss, m.configuration.dismissDuration)))

        _ = m.handle(.timerFired(.dismiss))
        #expect(m.state == .compact)
    }

    @Test("coming back during the grace period keeps it open")
    func returnKeepsOpen() {
        var m = hoverOpened()
        _ = m.handle(.pointerExited)
        let back = m.handle(.pointerEntered)
        #expect(m.state == .expanded)
        #expect(back.contains(.cancelTimer(.collapse)))
        // A collapse timer that fires late must not close it under the pointer.
        _ = m.handle(.timerFired(.collapse))
        #expect(m.state == .expanded)
    }

    // MARK: Dismissing

    @Test("dismissing is reversible: the pointer coming back reopens it")
    func dismissingReversedByPointer() {
        var m = hoverOpened()
        _ = m.handle(.pointerExited)
        _ = m.handle(.timerFired(.collapse))
        #expect(m.state == .dismissing)

        let back = m.handle(.pointerEntered)
        #expect(m.state == .expanded)
        #expect(back.contains(.cancelTimer(.dismiss)))

        // The dismiss timer, had it fired late, changes nothing.
        _ = m.handle(.timerFired(.dismiss))
        #expect(m.state == .expanded)
    }

    @Test("an explicit close is not undone by the pointer, but a click or the toggle reopens")
    func dismissingAfterExplicitClose() {
        var viaPointer = hoverOpened()
        _ = viaPointer.handle(.pointerExited)
        _ = viaPointer.handle(.collapse)
        #expect(viaPointer.state == .dismissing)
        _ = viaPointer.handle(.pointerEntered)
        #expect(viaPointer.state == .dismissing)

        var viaClick = viaPointer
        _ = viaClick.handle(.clicked)
        #expect(viaClick.state == .expanded)

        var viaToggle = viaPointer
        let effects = viaToggle.handle(.toggleExpanded)
        #expect(viaToggle.state == .pinned)
        #expect(effects.contains(.cancelTimer(.dismiss)))
    }

    @Test("closing under the pointer lands on hover, and does not reopen by itself")
    func closeUnderPointer() {
        var m = hoverOpened()
        _ = m.handle(.collapse)
        let landed = m.handle(.timerFired(.dismiss))
        #expect(m.state == .hover)
        #expect(!starts(.hoverIntent, in: landed))
        _ = m.handle(.timerFired(.hoverIntent))
        #expect(m.state == .hover)

        // Leaving and coming back is a new hover.
        _ = m.handle(.pointerExited)
        _ = m.handle(.timerFired(.hoverExit))
        #expect(m.state == .compact)
        do { let produced = m.handle(.pointerEntered); #expect(starts(.hoverIntent, in: produced)) }
    }

    // MARK: Pinned

    @Test("the toggle opens pinned: the pointer is elsewhere and must not close it")
    func togglePins() {
        var m = running()
        _ = m.handle(.toggleExpanded)
        #expect(m.state == .pinned)

        _ = m.handle(.pointerEntered)
        let exit = m.handle(.pointerExited)
        #expect(!starts(.collapse, in: exit))
        _ = m.handle(.timerFired(.collapse))
        #expect(m.state == .pinned)

        let closing = m.handle(.toggleExpanded)
        #expect(m.state == .dismissing)
        #expect(starts(.dismiss, in: closing))
        _ = m.handle(.timerFired(.dismiss))
        #expect(m.state == .compact)
    }

    @Test("the pin control pins an expanded Island and cancels its pending close")
    func pinControl() {
        var m = hoverOpened()
        _ = m.handle(.pointerExited)
        let pinned = m.handle(.setPinned(true))
        #expect(m.state == .pinned)
        #expect(pinned.contains(.cancelTimer(.collapse)))
        _ = m.handle(.timerFired(.collapse))
        #expect(m.state == .pinned)
    }

    @Test("unpinning returns to expanded: it stays under the pointer, and closes after the grace without it")
    func unpin() {
        var under = hoverOpened()
        _ = under.handle(.setPinned(true))
        let kept = under.handle(.setPinned(false))
        #expect(under.state == .expanded)
        #expect(!starts(.collapse, in: kept))

        var away = running()
        _ = away.handle(.toggleExpanded)
        let released = away.handle(.setPinned(false))
        #expect(away.state == .expanded)
        #expect(starts(.collapse, in: released))
        _ = away.handle(.timerFired(.collapse))
        #expect(away.state == .dismissing)
    }

    @Test("pinning during dismissing reopens; pinning at rest does nothing")
    func pinEdges() {
        var closing = hoverOpened()
        _ = closing.handle(.collapse)
        _ = closing.handle(.setPinned(true))
        #expect(closing.state == .pinned)

        var resting = running()
        do { let produced = resting.handle(.setPinned(true)); #expect(produced.isEmpty) }
        #expect(resting.state == .compact)
        do { let produced = resting.handle(.setPinned(false)); #expect(produced.isEmpty) }
    }

    @Test("clicking inside an open Island neither pins nor closes it")
    func clickInsideOpen() {
        var expanded = hoverOpened()
        do { let produced = expanded.handle(.clicked); #expect(produced.isEmpty) }
        #expect(expanded.state == .expanded)

        var pinned = running()
        _ = pinned.handle(.toggleExpanded)
        do { let produced = pinned.handle(.clicked); #expect(produced.isEmpty) }
        #expect(pinned.state == .pinned)
    }

    @Test("Escape closes an expanded or pinned Island and means nothing otherwise")
    func escape() {
        var expanded = hoverOpened()
        _ = expanded.handle(.collapse)
        #expect(expanded.state == .dismissing)

        var pinned = running()
        _ = pinned.handle(.summon)
        _ = pinned.handle(.collapse)
        #expect(pinned.state == .dismissing)

        var resting = running()
        do { let produced = resting.handle(.collapse); #expect(produced.isEmpty) }
        #expect(resting.state == .compact)
    }

    @Test("summon opens pinned from anywhere and never closes")
    func summon() {
        var resting = running()
        _ = resting.handle(.summon)
        #expect(resting.state == .pinned)
        do { let produced = resting.handle(.summon); #expect(produced.isEmpty) }
        #expect(resting.state == .pinned)

        var expanded = hoverOpened()
        _ = expanded.handle(.summon)
        #expect(expanded.state == .pinned)

        var hidden = running()
        _ = hidden.handle(.dismiss)
        _ = hidden.handle(.summon)
        #expect(hidden.state == .pinned)

        var nowhere = running(presence: .none)
        _ = nowhere.handle(.summon)
        #expect(nowhere.state == .hidden)
    }

    // MARK: Hiding and presence

    @Test("dismiss hides it until restored, and display changes do not bring it back")
    func dismissAndRestore() {
        var m = running()
        _ = m.handle(.dismiss)
        #expect(m.state == .hidden)
        _ = m.handle(.presenceChanged(.resting))
        #expect(m.state == .hidden)
        _ = m.handle(.pointerEntered)
        #expect(m.state == .hidden)
        _ = m.handle(.restore)
        #expect(m.state == .compact)
    }

    @Test("the toggle on a hidden Island restores and opens it")
    func toggleRestores() {
        var m = running()
        _ = m.handle(.dismiss)
        _ = m.handle(.toggleExpanded)
        #expect(m.state == .pinned)
        _ = m.handle(.toggleExpanded)
        _ = m.handle(.timerFired(.dismiss))
        #expect(m.state == .compact)
    }

    @Test("losing the display hides; getting one back restores")
    func presenceLost() {
        var m = hoverOpened()
        let effects = m.handle(.presenceChanged(.none))
        #expect(m.state == .hidden)
        #expect(!m.isPointerInside)
        #expect(effects.contains(.cancelTimer(.collapse)))
        _ = m.handle(.toggleExpanded)
        #expect(m.state == .hidden)
        _ = m.handle(.presenceChanged(.resting))
        #expect(m.state == .compact)
    }

    @Test("becoming on-demand removes the resting surface, at once at rest and after closing otherwise")
    func presenceOnDemand() {
        var resting = running()
        _ = resting.handle(.presenceChanged(.onDemand))
        #expect(resting.state == .hidden)
        _ = resting.handle(.presenceChanged(.resting))
        #expect(resting.state == .compact)

        var hovering = running()
        _ = hovering.handle(.pointerEntered)
        _ = hovering.handle(.presenceChanged(.onDemand))
        #expect(hovering.state == .hidden)
        #expect(!hovering.isPointerInside)

        var open = hoverOpened()
        _ = open.handle(.presenceChanged(.onDemand))
        #expect(open.state == .expanded)
        _ = open.handle(.collapse)
        _ = open.handle(.timerFired(.dismiss))
        #expect(open.state == .hidden)
        #expect(!open.isPointerInside)
    }

    @Test("on demand: summoned it opens pinned, closed it goes back to hidden")
    func onDemandSummon() {
        var m = running(presence: .onDemand)
        _ = m.handle(.toggleExpanded)
        #expect(m.state == .pinned)
        _ = m.handle(.toggleExpanded)
        #expect(m.state == .dismissing)
        _ = m.handle(.timerFired(.dismiss))
        #expect(m.state == .hidden)
    }

    // MARK: Activities

    @Test("an activity shows for its own duration, or the configured one, then returns to rest")
    func activityCycle() {
        var m = running()
        let effects = m.handle(.activityChanged(plug))
        #expect(m.state == .activity(plug))
        #expect(effects.contains(.startTimer(.activity(plug.id), m.configuration.activityDuration)))

        let ended = m.handle(.timerFired(.activity(plug.id)))
        #expect(m.state == .compact)
        #expect(ended.contains(.finishActivity(plug.id)))
        #expect(m.activity == nil)

        let long = activity("Long", duration: .seconds(5))
        do { let produced = m.handle(.activityChanged(long)); #expect(produced.contains(.startTimer(.activity(long.id), .seconds(5)))) }
    }

    @Test("a new activity replaces the one on screen; the old one's timer, if it fires late, is ignored")
    func activityReplaced() {
        var m = running()
        _ = m.handle(.activityChanged(plug))
        let next = activity("Next")
        let effects = m.handle(.activityChanged(next))
        #expect(m.state == .activity(next))
        #expect(effects.contains(.cancelTimer(.activity(plug.id))))
        #expect(effects.contains(.startTimer(.activity(next.id), m.configuration.activityDuration)))

        do { let produced = m.handle(.timerFired(.activity(plug.id))); #expect(produced.isEmpty) }
        #expect(m.state == .activity(next))

        // The same request announced again is not a new activity.
        do { let produced = m.handle(.activityChanged(next)); #expect(produced.isEmpty) }
    }

    @Test("an activity withdrawn by the arbiter leaves the screen")
    func activityWithdrawn() {
        var m = running()
        _ = m.handle(.activityChanged(plug))
        let effects = m.handle(.activityChanged(nil))
        #expect(m.state == .compact)
        #expect(effects.contains(.cancelTimer(.activity(plug.id))))
        do { let produced = m.handle(.activityChanged(nil)); #expect(produced.isEmpty) }
    }

    @Test("an activity ending under the pointer becomes hover and re-arms the intent timer")
    func activityUnderPointer() {
        var m = running()
        _ = m.handle(.pointerEntered)
        let began = m.handle(.activityChanged(plug))
        #expect(m.state == .activity(plug))
        #expect(began.contains(.cancelTimer(.hoverIntent)))
        let effects = m.handle(.timerFired(.activity(plug.id)))
        #expect(m.state == .hover)
        #expect(starts(.hoverIntent, in: effects))
    }

    @Test("clicking an activity opens the Island and finishes the activity")
    func activityClick() {
        var m = running()
        _ = m.handle(.activityChanged(plug))
        let effects = m.handle(.clicked)
        #expect(m.state == .expanded)
        #expect(effects.contains(.finishActivity(plug.id)))
        #expect(effects.contains(.cancelTimer(.activity(plug.id))))
        #expect(m.activity == nil)
    }

    @Test("an activity never interrupts an open Island; it shows afterwards if its time is not up")
    func activityDeferredWhileOpen() {
        for opener in [IslandEvent.toggleExpanded, .clicked] {
            var m = running()
            _ = m.handle(opener)
            let open = m.state
            #expect(open.isOpen)

            let effects = m.handle(.activityChanged(plug))
            #expect(m.state == open)
            // Its clock runs all the same.
            #expect(starts(.activity(plug.id), in: effects))

            _ = m.handle(.collapse)
            #expect(m.state == .dismissing)
            _ = m.handle(.timerFired(.dismiss))
            #expect(m.state == .activity(plug))
            _ = m.handle(.timerFired(.activity(plug.id)))
            // Since iteration 03 a click counts as the pointer being on the
            // Island (QA-I3): it is still there, so the Island ends hovered.
            #expect(m.state == (opener == .clicked ? .hover : .compact))
        }
    }

    @Test("an activity whose time ran out while the Island was open is never shown")
    func activityExpiredWhileOpen() {
        var m = running()
        _ = m.handle(.toggleExpanded)
        _ = m.handle(.activityChanged(plug))
        let expired = m.handle(.timerFired(.activity(plug.id)))
        #expect(m.state == .pinned)
        #expect(expired == [.cancelTimer(.activity(plug.id)), .finishActivity(plug.id)])

        _ = m.handle(.collapse)
        _ = m.handle(.activityChanged(activity("During close")))
        #expect(m.state == .dismissing)
    }

    @Test("on demand: an activity appears from nothing and returns to nothing")
    func activityOnDemand() {
        var m = running(presence: .onDemand)
        _ = m.handle(.activityChanged(plug))
        #expect(m.state == .activity(plug))
        _ = m.handle(.pointerEntered)
        _ = m.handle(.timerFired(.activity(plug.id)))
        #expect(m.state == .hidden)
        #expect(!m.isPointerInside)
    }

    @Test("hidden by the user or without a display, an activity is not shown but its clock still runs")
    func activityWhileHidden() {
        var dismissed = running()
        _ = dismissed.handle(.dismiss)
        let effects = dismissed.handle(.activityChanged(plug))
        #expect(dismissed.state == .hidden)
        #expect(starts(.activity(plug.id), in: effects))
        do { let produced = dismissed.handle(.timerFired(.activity(plug.id))); #expect(produced.contains(.finishActivity(plug.id))) }
        #expect(dismissed.state == .hidden)

        var nowhere = running(presence: .none)
        _ = nowhere.handle(.activityChanged(plug))
        #expect(nowhere.state == .hidden)
    }

    // MARK: Configuration, sleep, disabling

    @Test("changing the resting style applies at once when at rest, and later otherwise")
    func configurationChange() {
        var m = running(resting: .compact)
        var minimal = m.configuration
        minimal.restingStyle = .minimal

        _ = m.handle(.configurationChanged(minimal))
        #expect(m.state == .idle)

        _ = m.handle(.toggleExpanded)
        var compact = m.configuration
        compact.restingStyle = .compact
        _ = m.handle(.configurationChanged(compact))
        #expect(m.state == .pinned)
        _ = m.handle(.toggleExpanded)
        _ = m.handle(.timerFired(.dismiss))
        #expect(m.state == .compact)
    }

    @Test("a new hover delay is used by the next hover")
    func hoverDelayChange() {
        var m = running()
        var slow = m.configuration
        slow.hoverIntentDelay = .milliseconds(600)
        _ = m.handle(.configurationChanged(slow))
        do { let produced = m.handle(.pointerEntered); #expect(produced.contains(.startTimer(.hoverIntent, .milliseconds(600)))) }
    }

    @Test("sleep returns to rest, forgets the pointer, cancels every timer and finishes the activity")
    func sleep() {
        var m = hoverOpened()
        _ = m.handle(.activityChanged(plug))
        let effects = m.handle(.systemWillSleep)
        #expect(m.state == .compact)
        #expect(!m.isPointerInside)
        #expect(m.activity == nil)
        for timer in [IslandTimer.hoverIntent, .hoverExit, .collapse, .dismiss, .activity(plug.id)] {
            #expect(effects.contains(.cancelTimer(timer)))
        }
        #expect(effects.contains(.finishActivity(plug.id)))

        var onDemand = running(presence: .onDemand)
        _ = onDemand.handle(.summon)
        _ = onDemand.handle(.systemWillSleep)
        #expect(onDemand.state == .hidden)
    }

    @Test("disabling from any state ends disabled with every timer cancelled")
    func disableFromAnywhere() {
        let setups: [[IslandEvent]] = [
            [], [.pointerEntered], [.toggleExpanded], [.clicked], [.activityChanged(plug)], [.dismiss],
            [.toggleExpanded, .collapse],
        ]
        for setup in setups {
            var m = running()
            for event in setup { _ = m.handle(event) }
            let hadActivity = m.activity != nil
            let effects = m.handle(.disabled)
            #expect(m.state == .disabled)
            #expect(!m.isPointerInside)
            #expect(m.activity == nil)
            for timer in [IslandTimer.hoverIntent, .hoverExit, .collapse, .dismiss] {
                #expect(effects.contains(.cancelTimer(timer)))
            }
            if hadActivity { #expect(effects.contains(.cancelTimer(.activity(plug.id)))) }
        }
    }

    @Test("re-enabling after a dismissal starts visible again")
    func reenable() {
        var m = running()
        _ = m.handle(.dismiss)
        _ = m.handle(.disabled)
        _ = m.handle(.enabled(.resting))
        #expect(m.state == .compact)
    }

    @Test("visible, open and open-surface are exactly the right states")
    func classification() {
        let all: [IslandState] = [
            .disabled, .hidden, .idle, .compact, .hover, .expanded, .pinned, .activity(plug), .dismissing,
        ]
        #expect(all.filter(\.isVisible) == [.idle, .compact, .hover, .expanded, .pinned, .activity(plug), .dismissing])
        #expect(all.filter(\.isOpen) == [.expanded, .pinned])
        #expect(all.filter(\.showsOpenSurface) == [.expanded, .pinned, .dismissing])
    }
}

@Suite("Pointer intent")
struct IslandPointerMotionTests {
    @Test("the first sample says nothing about speed")
    func firstSample() {
        var motion = IslandPointerMotion()
        do { let travelling = motion.record(CGPoint(x: 0, y: 0), at: 1); #expect(!travelling) }
    }

    @Test("a pointer settling on the Island is not travelling")
    func slow() {
        var motion = IslandPointerMotion()
        _ = motion.record(CGPoint(x: 0, y: 0), at: 1)
        // 5 points in 16 ms: about 300 pt/s.
        do { let travelling = motion.record(CGPoint(x: 5, y: 0), at: 1.016); #expect(!travelling) }
    }

    @Test("a pointer crossing the Island is travelling")
    func fast() {
        var motion = IslandPointerMotion()
        _ = motion.record(CGPoint(x: 0, y: 0), at: 1)
        // 40 points in 16 ms: 2 500 pt/s.
        do { let travelling = motion.record(CGPoint(x: 40, y: 0), at: 1.016); #expect(travelling) }
        // Diagonal movement counts by distance.
        do { let travelling = motion.record(CGPoint(x: 60, y: 20), at: 1.032); #expect(travelling) }
        // Slowing down ends it.
        do { let travelling = motion.record(CGPoint(x: 62, y: 20), at: 1.048); #expect(!travelling) }
    }

    @Test("samples separated by a pause, out of order or simultaneous are not compared")
    func unrelatedSamples() {
        var motion = IslandPointerMotion()
        _ = motion.record(CGPoint(x: 0, y: 0), at: 1)
        do { let travelling = motion.record(CGPoint(x: 400, y: 0), at: 1 + IslandPointerMotion.maximumSampleGap + 0.01); #expect(!travelling) }
        do { let travelling = motion.record(CGPoint(x: 0, y: 0), at: 1); #expect(!travelling) }
        do { let travelling = motion.record(CGPoint(x: 400, y: 0), at: 1); #expect(!travelling) }
    }

    @Test("reset forgets the last position")
    func reset() {
        var motion = IslandPointerMotion()
        _ = motion.record(CGPoint(x: 0, y: 0), at: 1)
        motion.reset()
        do { let travelling = motion.record(CGPoint(x: 400, y: 0), at: 1.016); #expect(!travelling) }
    }
}

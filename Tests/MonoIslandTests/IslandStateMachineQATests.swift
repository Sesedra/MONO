// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Testing
@testable import MonoIsland

// QA, iteration 02. The Island's state machine, explored exhaustively: every
// event in every reachable state, with the timers the controller would be
// running modelled beside it. Pure: no clock, no window, no arbiter.

/// The machine plus the timers a controller would hold for it.
private struct Explored {
    var machine: IslandStateMachine
    var timers: Set<IslandTimer> = []
    var finished: [UUID] = []

    var key: String {
        // `String(describing:)` reflects every stored property, private ones included.
        String(describing: machine) + "|" + timers.map { String(describing: $0) }.sorted().joined(separator: ",")
    }

    mutating func send(_ event: IslandEvent) {
        if case .timerFired(let timer) = event { timers.remove(timer) }
        for effect in machine.handle(event) {
            switch effect {
            case .startTimer(let timer, _): timers.insert(timer)
            case .cancelTimer(let timer): timers.remove(timer)
            case .finishActivity(let id): finished.append(id)
            }
        }
    }
}

@Suite("QA · Island state machine, exhaustively")
struct IslandStateMachineQATests {
    static let first = ActivityRequest(source: .clipboard, kind: .clipboard, priority: .low, symbolName: "doc", title: "Copied")
    static let second = ActivityRequest(source: .island, kind: .power, symbolName: "bolt", title: "Charging", value: "61%")
    static let staleID = UUID()

    static let configurations: [IslandConfiguration] = {
        var hover = IslandConfiguration()
        var click = IslandConfiguration()
        click.openTrigger = .click
        var minimal = IslandConfiguration()
        minimal.restingStyle = .minimal
        hover.restingStyle = .compact
        return [hover, click, minimal]
    }()

    /// Every event that can physically reach the machine in `node`.
    private static func events(for node: Explored) -> [IslandEvent] {
        var events: [IslandEvent] = []
        if node.machine.state == .disabled {
            // The module is off: it can only be started.
            return [.enabled(.none), .enabled(.onDemand), .enabled(.resting), .toggleExpanded, .clicked, .pointerEntered]
        }
        events += [.disabled, .presenceChanged(.none), .presenceChanged(.onDemand), .presenceChanged(.resting)]
        events += configurations.map(IslandEvent.configurationChanged)
        events += [.dismiss, .restore, .pointerEntered, .pointerExited, .pointerTravelling, .toggleExpanded, .summon,
                   .setPinned(true), .setPinned(false), .collapse, .systemWillSleep, .userEngaged, .userTurnedAway,
                   .activityChanged(nil), .activityChanged(first), .activityChanged(second)]
        // A click can be the first thing the Island hears (QA-I3): it is
        // explored whether or not an entered event came first.
        if node.machine.state.isVisible { events.append(.clicked) }
        // Only timers that are running can fire...
        events += node.timers.map(IslandEvent.timerFired)
        // ...except an activity's, which the docs say may fire late.
        events.append(.timerFired(.activity(staleID)))
        for request in [first, second] where !node.timers.contains(.activity(request.id)) {
            events.append(.timerFired(.activity(request.id)))
        }
        return events
    }

    /// What must hold in every reachable state. Returns the broken rules.
    private static func violations(in node: Explored) -> [String] {
        let machine = node.machine
        let state = machine.state
        let timers = node.timers
        var broken: [String] = []

        if state == .disabled, !timers.isEmpty { broken.append("a timer runs while the Island is off") }
        if machine.isUserDismissed, state != .hidden { broken.append("hidden by the user but \(state.logDescription) is on screen") }
        if machine.presence == .none, state.isVisible { broken.append("no display, but \(state.logDescription) is on screen") }
        if machine.presence == .onDemand, [.idle, .compact, .hover].contains(state) {
            broken.append("an on-demand Island rests on screen as \(state.logDescription)")
        }
        if !state.isVisible, machine.isPointerInside { broken.append("the pointer is 'inside' something that is not shown") }
        // Decision D21: Escape is never held by an Island that is not open.
        if machine.isKeyboardEngaged, !state.isOpen { broken.append("keyboard-engaged while \(state.logDescription)") }

        // Never stuck: every state that must end has the timer that ends it.
        if state == .dismissing, !timers.contains(.dismiss) { broken.append("dismissing with no dismiss timer") }
        if case .activity(let request) = state {
            if machine.activity != request { broken.append("showing an activity the machine does not hold") }
            if !timers.contains(.activity(request.id)) { broken.append("an activity on screen has no timer") }
        }
        if let held = machine.activity, !timers.contains(.activity(held.id)) {
            broken.append("an activity is held with no timer: the arbiter's queue would stall")
        }
        if state == .expanded, !machine.isPointerInside, !timers.contains(.collapse) {
            broken.append("expanded, pointer away, and no collapse timer")
        }
        if state == .hover, !machine.isPointerInside, !timers.contains(.hoverExit) {
            broken.append("hover, pointer away, and no exit timer")
        }

        // No timer can fire into a state it was not started for.
        for timer in timers {
            switch timer {
            case .hoverIntent where state != .hover: broken.append("hover-intent timer running in \(state.logDescription)")
            case .hoverExit where state != .hover: broken.append("hover-exit timer running in \(state.logDescription)")
            case .collapse where state != .expanded: broken.append("collapse timer running in \(state.logDescription)")
            case .dismiss where state != .dismissing: broken.append("dismiss timer running in \(state.logDescription)")
            case .activity(let id) where machine.activity?.id != id: broken.append("timer of an activity that is gone")
            default: break
            }
        }
        if timers.contains(.hoverIntent), machine.configuration.openTrigger == .hover, !machine.isPointerInside,
           !timers.contains(.hoverExit) {
            broken.append("hover-intent timer with the pointer away and no exit timer")
        }
        return broken
    }

    @Test("every event in every reachable state: nothing stuck, timers consistent, hidden means hidden")
    func exhaustive() {
        var start = Explored(machine: IslandStateMachine(configuration: Self.configurations[0]))
        var seen: Set<String> = [start.key]
        var frontier = [start]
        var transitions = 0
        var failures: [String: String] = [:]
        var statesSeen = Set<String>()
        let limit = 250_000

        while let node = frontier.popLast(), seen.count < limit {
            for event in Self.events(for: node) {
                var next = node
                next.finished = []
                next.send(event)
                transitions += 1

                for rule in Self.violations(in: next) where failures[rule] == nil {
                    failures[rule] = "\(event) in \(node.machine.state.logDescription) (pointer inside: \(node.machine.isPointerInside), presence: \(node.machine.presence))"
                }
                // A late activity timer changes nothing.
                if case .timerFired(.activity(let id)) = event, node.machine.activity?.id != id {
                    if next.machine != node.machine || !next.finished.isEmpty {
                        failures["a late activity timer had an effect"] = "\(event) in \(node.machine.state.logDescription)"
                    }
                }
                // Finishing is announced only for the activity that was held.
                for id in next.finished where id != node.machine.activity?.id {
                    failures["finished an activity that was not held"] = "\(event)"
                }
                statesSeen.insert(next.machine.state.logDescription)
                if seen.insert(next.key).inserted { frontier.append(next) }
            }
        }
        start.send(.enabled(.resting))

        #expect(frontier.isEmpty, "exploration stopped at \(seen.count) states")
        #expect(failures.isEmpty, "\(failures.map { "\($0.key) — after \($0.value)" }.sorted().joined(separator: "\n"))")
        // Every state of the enumeration is reachable.
        #expect(statesSeen == ["disabled", "hidden", "idle", "compact", "hover", "expanded", "pinned",
                               "activity(clipboard)", "activity(power)", "dismissing"])
        #expect(transitions > 10_000)
    }

    @Test("left alone with the pointer away, every reachable state comes to rest by its own timers")
    func alwaysSettles() {
        let start = Explored(machine: IslandStateMachine(configuration: Self.configurations[0]))
        var seen: Set<String> = [start.key]
        var frontier = [start]
        var stuck: [String] = []
        while let node = frontier.popLast(), seen.count < 250_000 {
            for event in Self.events(for: node) {
                var next = node
                next.send(event)
                guard seen.insert(next.key).inserted else { continue }
                frontier.append(next)

                // The pointer leaves, then only timers happen.
                var settling = next
                if settling.machine.isPointerInside { settling.send(.pointerExited) }
                var steps = 0
                while let timer = settling.timers.sorted(by: { String(describing: $0) < String(describing: $1) }).first, steps < 12 {
                    settling.send(.timerFired(timer))
                    steps += 1
                }
                let end = settling.machine.state
                let atRest = [.disabled, .hidden, .idle, .compact, .pinned].contains(end)
                if !atRest || !settling.timers.isEmpty || settling.machine.activity != nil {
                    if stuck.count < 5 {
                        stuck.append("from \(next.machine.state.logDescription) ended in \(end.logDescription) with timers \(settling.timers)")
                    }
                }
            }
        }
        #expect(frontier.isEmpty)
        #expect(stuck.isEmpty, "\(stuck.joined(separator: "\n"))")
    }

    @Test("dismissing, interrupted by every event, either reverses, re-pins, hides or ends on its timer")
    func dismissingInterrupted() {
        for byPointer in [true, false] {
            var base = Explored(machine: IslandStateMachine(configuration: Self.configurations[0]))
            base.send(.enabled(.resting))
            base.send(.pointerEntered)
            base.send(.clicked)
            #expect(base.machine.state == .expanded)
            if byPointer {
                base.send(.pointerExited)
                base.send(.timerFired(.collapse))
            } else {
                base.send(.collapse)
            }
            #expect(base.machine.state == .dismissing)

            let expectations: [(IslandEvent, IslandState)] = [
                (.pointerEntered, byPointer ? .expanded : .dismissing),
                (.pointerExited, .dismissing),
                (.pointerTravelling, .dismissing),
                (.toggleExpanded, .pinned),
                (.summon, .pinned),
                (.setPinned(true), .pinned),
                (.setPinned(false), .dismissing),
                (.collapse, .dismissing),
                (.dismiss, .hidden),
                (.restore, .dismissing),
                (.systemWillSleep, .compact),
                (.presenceChanged(.none), .hidden),
                (.presenceChanged(.onDemand), .dismissing),
                (.configurationChanged(Self.configurations[2]), .dismissing),
                (.activityChanged(Self.first), .dismissing),
                (.activityChanged(nil), .dismissing),
                (.timerFired(.activity(Self.staleID)), .dismissing),
                (.disabled, .disabled),
            ]
            for (event, expected) in expectations {
                var node = base
                node.send(event)
                #expect(node.machine.state == expected, "\(event), closed by pointer: \(byPointer)")
                #expect(Self.violations(in: node).isEmpty, "\(event): \(Self.violations(in: node))")
            }
            // Its own timer: rest; with an on-demand presence, hidden; with a waiting activity, the activity.
            var plain = base
            plain.send(.timerFired(.dismiss))
            #expect(plain.machine.state == (byPointer ? .compact : .hover) || plain.machine.state == .compact)
            var onDemand = base
            onDemand.send(.presenceChanged(.onDemand))
            onDemand.send(.timerFired(.dismiss))
            #expect(onDemand.machine.state == .hidden)
            #expect(onDemand.timers.isEmpty)
            var waiting = base
            waiting.send(.activityChanged(Self.first))
            waiting.send(.timerFired(.dismiss))
            #expect(waiting.machine.state == .activity(Self.first))
            #expect(waiting.timers == [.activity(Self.first.id)])
            var settings = base
            settings.send(.configurationChanged(Self.configurations[2]))
            settings.send(.pointerExited)
            settings.send(.timerFired(.dismiss))
            #expect(settings.machine.state == .idle, "a resting style changed while closing applies when it has closed")
        }
    }

    @Test("an activity arriving in each state is shown, deferred or timed out silently, and always finished")
    func activityInEveryState() {
        func machine(_ prepare: (inout Explored) -> Void) -> Explored {
            var node = Explored(machine: IslandStateMachine(configuration: Self.configurations[0]))
            node.send(.enabled(.resting))
            prepare(&node)
            return node
        }
        let cases: [(String, Explored, shown: Bool)] = [
            ("compact", machine { _ in }, true),
            ("idle", machine { $0.send(.configurationChanged(Self.configurations[2])) }, true),
            ("hover", machine { $0.send(.pointerEntered) }, true),
            ("expanded", machine { $0.send(.pointerEntered); $0.send(.clicked) }, false),
            ("pinned", machine { $0.send(.toggleExpanded) }, false),
            ("dismissing", machine { $0.send(.toggleExpanded); $0.send(.toggleExpanded) }, false),
            ("hidden by the user", machine { $0.send(.dismiss) }, false),
            ("on demand, hidden", machine { $0.send(.presenceChanged(.onDemand)) }, true),
            ("no display", machine { $0.send(.presenceChanged(.none)) }, false),
            ("another activity", machine { $0.send(.activityChanged(Self.second)) }, true),
        ]
        for (name, prepared, shown) in cases {
            var node = prepared
            node.send(.activityChanged(Self.first))
            #expect((node.machine.state == .activity(Self.first)) == shown, "\(name)")
            #expect(node.timers.contains(.activity(Self.first.id)), "\(name): the activity's clock must run")
            #expect(!node.timers.contains(.activity(Self.second.id)), "\(name): the replaced activity's timer is cancelled")
            node.finished = []
            node.send(.timerFired(.activity(Self.first.id)))
            #expect(node.finished == [Self.first.id], "\(name): the arbiter must be told")
            #expect(node.machine.activity == nil)
            if case .activity = node.machine.state { Issue.record("\(name): still showing a finished activity") }
            #expect(Self.violations(in: node).isEmpty)
        }
    }

    @Test("a click that arrives without a pointer-entered event opens, and counts as the pointer being there (QA-I3)")
    func clickWithoutEnter() {
        // AppKit sends no mouse-entered when a window appears under a
        // stationary pointer, so a click can be the first thing the Island
        // hears. Iteration 02 opened with the pointer recorded as away and
        // no collapse timer: a state the machine's own rules call stuck.
        // Since iteration 03 a click is taken as proof of where the pointer is.
        var node = Explored(machine: IslandStateMachine(configuration: Self.configurations[0]))
        node.send(.enabled(.resting))
        node.send(.clicked)
        #expect(node.machine.state == .expanded)
        #expect(node.machine.isPointerInside)
        #expect(Self.violations(in: node).isEmpty)
        // The exit that follows starts the collapse grace like any other,
        // and the Island closes by itself.
        node.send(.pointerExited)
        #expect(node.timers == [.collapse])
        node.send(.timerFired(.collapse))
        #expect(node.machine.state == .dismissing)
        // Whether AppKit sends that exit for a window that appeared under a
        // stationary pointer is not observable off screen: the controller's
        // `reconcilePointer` asks for the real position after each resize.
    }

    @Test("the log description of a state never carries an activity's title or value")
    func logDescriptionHasNoContent() {
        let request = ActivityRequest(
            source: .island, kind: .calendar, priority: .high, symbolName: "calendar",
            title: "QASECRET quarterly review with Dr. Martin", isTitleVerbatim: true, value: "in 5 min QAVALUE"
        )
        let description = IslandState.activity(request).logDescription
        #expect(description == "activity(calendar)")
        #expect(!description.contains("QASECRET"))
        #expect(!description.contains("QAVALUE"))
        // The default description, which the log used before, carries both.
        #expect(String(describing: IslandState.activity(request)).contains("QASECRET"))
        for state in [IslandState.disabled, .hidden, .idle, .compact, .hover, .expanded, .pinned, .dismissing] {
            #expect(state.logDescription == String(describing: state))
        }
    }
}

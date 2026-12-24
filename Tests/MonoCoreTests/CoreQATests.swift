// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Observation
import Testing
@testable import MonoCore

// QA, iteration 02. Re-entrancy of the event bus, invariants of the activity
// arbiter over generated sequences, and the lifecycle paths the first suites
// did not walk: stop during start, stop while suspended, actions and
// activities left behind.

private struct QAPing: ModuleEvent, Equatable { let value: Int }
private struct QAPong: ModuleEvent, Equatable { let value: Int }

private struct CoreRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@MainActor
@Suite("QA · Event bus re-entrancy")
struct EventBusQATests {
    @Test("an event published from a handler is delivered after the current one, to every subscriber, in order")
    func publishInsideHandler() {
        let bus = ModuleEventBus()
        var log: [String] = []
        bus.subscribe(QAPing.self) { event in
            log.append("a\(event.value)")
            if event.value < 3 { bus.publish(QAPing(value: event.value + 1)) }
        }
        bus.subscribe(QAPing.self) { log.append("b\($0.value)") }
        bus.publish(QAPing(value: 1))
        #expect(log == ["a1", "b1", "a2", "b2", "a3", "b3"])
    }

    @Test("events of two types published from handlers keep their publication order")
    func crossTypeOrdering() {
        let bus = ModuleEventBus()
        var log: [String] = []
        bus.subscribe(QAPing.self) { event in
            log.append("ping\(event.value)")
            bus.publish(QAPong(value: event.value))
            bus.publish(QAPong(value: event.value + 10))
        }
        bus.subscribe(QAPong.self) { event in
            log.append("pong\(event.value)")
            if event.value == 1 { bus.publish(QAPing(value: 2)) }
        }
        bus.publish(QAPing(value: 1))
        #expect(log == ["ping1", "pong1", "pong11", "ping2", "pong2", "pong12"])
    }

    @Test("a handler that cancels itself, or a later handler, during delivery is obeyed at once")
    func cancelDuringDelivery() {
        let bus = ModuleEventBus()
        var log: [String] = []
        var first: EventSubscription?
        var third: EventSubscription?
        first = bus.subscribe(QAPing.self) { _ in
            log.append("first")
            first?.cancel()
            third?.cancel()
        }
        bus.subscribe(QAPing.self) { _ in log.append("second") }
        third = bus.subscribe(QAPing.self) { _ in log.append("third") }
        bus.publish(QAPing(value: 1))
        bus.publish(QAPing(value: 2))
        #expect(log == ["first", "second", "second"])
        #expect(bus.subscriptionCount == 1)
        #expect(first?.isActive == false)
    }

    @Test("a subscription made during delivery starts with the next event")
    func subscribeDuringDelivery() {
        let bus = ModuleEventBus()
        var late: [Int] = []
        var subscribed = false
        bus.subscribe(QAPing.self) { _ in
            guard !subscribed else { return }
            subscribed = true
            bus.subscribe(QAPing.self) { late.append($0.value) }
        }
        bus.publish(QAPing(value: 1))
        bus.publish(QAPing(value: 2))
        #expect(late == [2])
    }

    @Test("cancelling a module's subscriptions from inside one of its handlers stops the rest of the delivery")
    func cancelAllDuringDelivery() {
        let bus = ModuleEventBus()
        var log: [String] = []
        bus.subscribe(QAPing.self, owner: .clipboard) { _ in
            log.append("one")
            bus.cancelAll(ownedBy: .clipboard)
        }
        bus.subscribe(QAPing.self, owner: .clipboard) { _ in log.append("two") }
        bus.subscribe(QAPing.self, owner: .island) { _ in log.append("island") }
        bus.publish(QAPing(value: 1))
        bus.publish(QAPing(value: 2))
        #expect(log == ["one", "island", "island"])
        #expect(bus.subscriptionCount(ownedBy: .clipboard) == 0)
    }

    @Test("a subscription tied to a scope ends with the scope, and one made on a dead scope never lives")
    func scopeEndsSubscription() {
        let bus = ModuleEventBus()
        let scope = ModuleScope()
        var count = 0
        let subscription = bus.subscribe(QAPing.self, scope: scope) { _ in count += 1 }
        bus.publish(QAPing(value: 1))
        scope.cancelAll()
        bus.publish(QAPing(value: 2))
        #expect(count == 1)
        #expect(!subscription.isActive)
        let dead = bus.subscribe(QAPing.self, scope: scope) { _ in count += 1 }
        bus.publish(QAPing(value: 3))
        #expect(count == 1)
        #expect(!dead.isActive)
        #expect(bus.subscriptionCount == 0)
    }

    @Test("a thousand events published from inside a handler do not grow the stack or get lost")
    func deepReentrancy() {
        let bus = ModuleEventBus()
        var received = 0
        bus.subscribe(QAPing.self) { event in
            received += 1
            if event.value < 1_000 { bus.publish(QAPing(value: event.value + 1)) }
        }
        bus.publish(QAPing(value: 1))
        #expect(received == 1_000)
    }
}

@MainActor
@Suite("QA · Activity arbiter")
struct ArbiterQATests {
    private func request(_ priority: ActivityPriority, key: String? = nil, source: ModuleID? = .clipboard) -> ActivityRequest {
        ActivityRequest(source: source, kind: .system, priority: priority, symbolName: "circle", title: "x", coalescingKey: key)
    }

    /// What must hold after every operation, whatever came before.
    private func check(_ arbiter: ActivityArbiter, _ step: String) {
        if !arbiter.hasPresenter {
            #expect(arbiter.current == nil && arbiter.pending.isEmpty, "kept a backlog without a presenter, after \(step)")
        }
        if arbiter.current == nil {
            #expect(arbiter.pending.isEmpty, "requests wait while nothing is shown, after \(step)")
        }
        #expect(arbiter.pending.count <= arbiter.maximumPending, "queue over its bound after \(step)")
        let priorities = arbiter.pending.map(\.priority)
        #expect(priorities == priorities.sorted(by: >), "queue not ordered by priority after \(step)")
        if arbiter.isSilenced {
            let all = [arbiter.current].compactMap { $0 } + arbiter.pending
            #expect(all.allSatisfy { $0.priority >= .critical }, "silent mode shows a non-critical activity after \(step)")
        }
        let ids = ([arbiter.current].compactMap { $0 } + arbiter.pending).map(\.id)
        #expect(Set(ids).count == ids.count, "a request is held twice after \(step)")
        let keys = ([arbiter.current].compactMap { $0 } + arbiter.pending).compactMap(\.coalescingKey)
        #expect(Set(keys).count == keys.count, "two requests share a coalescing key after \(step)")
    }

    @Test("the rules hold after every step of 400 generated sequences of 60 operations")
    func invariantsOverGeneratedSequences() {
        let priorities: [ActivityPriority] = [.low, .normal, .high, .critical]
        let keys: [String?] = [nil, nil, "a", "b", "c"]
        let sources: [ModuleID] = [.clipboard, .island, .shelf]
        for seed in 0..<400 {
            var random = CoreRandom(state: UInt64(seed))
            let arbiter = ActivityArbiter()
            var known: [UUID] = []
            for step in 0..<60 {
                let choice = random.next() % 20
                var label = ""
                switch choice {
                case 0...9:
                    let made = request(
                        priorities[Int(random.next() % 4)], key: keys[Int(random.next() % 5)],
                        source: sources[Int(random.next() % 3)]
                    )
                    known.append(made.id)
                    let disposition = arbiter.submit(made)
                    label = "submit → \(disposition)"
                    switch disposition {
                    case .presented, .replacedCurrent: #expect(arbiter.current?.id == made.id)
                    case .queued, .replacedQueued:
                        #expect(arbiter.pending.contains { $0.id == made.id })
                        // Whatever is made to wait does not outrank what is shown.
                        // (The converse does not hold in general: a request that
                        // replaces the one on screen through its coalescing key may
                        // rank lower than those waiting. Recorded as QA-O2.)
                        if let current = arbiter.current {
                            #expect(made.priority <= current.priority, "seed \(seed), step \(step): made to wait behind a lesser activity")
                        }
                    case .dropped: #expect(arbiter.current?.id != made.id && !arbiter.pending.contains { $0.id == made.id })
                    }
                case 10, 11, 12:
                    if let current = arbiter.current { arbiter.finishCurrent(current.id) }
                    label = "finish current"
                case 13:
                    // A late timer: an identifier that may no longer be current.
                    if let id = known.randomElement(using: &random) {
                        let before = arbiter.current
                        arbiter.finishCurrent(id)
                        if before?.id != id { #expect(arbiter.current == before, "a stale identifier ended another activity") }
                    }
                    label = "finish stale"
                case 14:
                    if let id = known.randomElement(using: &random) { arbiter.cancel(id) }
                    label = "cancel"
                case 15:
                    arbiter.cancelAll(from: sources[Int(random.next() % 3)])
                    label = "cancel all from a module"
                case 16:
                    arbiter.isSilenced.toggle()
                    label = "silence \(arbiter.isSilenced)"
                case 17:
                    arbiter.attachPresenter()
                    label = "attach"
                case 18:
                    arbiter.detachPresenter()
                    label = "detach"
                default:
                    arbiter.maximumPending = 1 + Int(random.next() % 4)
                    // Lowering the bound does not evict; drain to it first.
                    while arbiter.pending.count > arbiter.maximumPending, let current = arbiter.current {
                        arbiter.finishCurrent(current.id)
                    }
                    label = "bound \(arbiter.maximumPending)"
                }
                check(arbiter, "seed \(seed), step \(step): \(label)")
            }
        }
    }

    @Test("a request that replaces a queued one and outranks what is on screen is shown, not left waiting")
    func coalescedReplacementPreempts() {
        let arbiter = ActivityArbiter()
        arbiter.attachPresenter()
        let shown = request(.normal)
        arbiter.submit(shown)
        arbiter.submit(request(.low, key: "copy"))
        let urgent = request(.critical, key: "copy")
        let disposition = arbiter.submit(urgent)
        #expect(disposition == .presented(preempted: shown.id))
        #expect(arbiter.current?.id == urgent.id)
        #expect(arbiter.pending.isEmpty)
    }

    @Test("silent mode: a critical request is shown, survives the switch, and everything else is refused")
    func silentModeWithCritical() {
        let arbiter = ActivityArbiter()
        arbiter.attachPresenter()
        arbiter.submit(request(.normal))
        arbiter.submit(request(.high))
        let critical = request(.critical)
        arbiter.submit(critical)
        #expect(arbiter.current?.id == critical.id)
        arbiter.isSilenced = true
        #expect(arbiter.current?.id == critical.id)
        #expect(arbiter.pending.isEmpty)
        #expect(arbiter.submit(request(.high)) == .dropped(.silenced))
        let second = request(.critical)
        #expect(arbiter.submit(second) == .queued(position: 1))
        arbiter.finishCurrent(critical.id)
        #expect(arbiter.current?.id == second.id)
        arbiter.isSilenced = false
        #expect(arbiter.current?.id == second.id)
    }

    @Test("submitting from inside an observation of the arbiter cannot lose or duplicate a request")
    func reentrantSubmission() async {
        let arbiter = ActivityArbiter()
        arbiter.attachPresenter()
        var seen: [UUID] = []
        var followUps = 0
        let token = observeContinuously({ _ = arbiter.current }, onChange: {
            // Changes made inside `onChange` are not reported again (see
            // `observationMissesItsOwnChanges`), so a presenter re-reads
            // until it has caught up, as the Island's controller does.
            while let current = arbiter.current, !seen.contains(current.id) {
                seen.append(current.id)
                // A presenter that reacts by finishing and a module that
                // reacts by submitting, in the same turn.
                arbiter.finishCurrent(current.id)
                if followUps < 5 {
                    followUps += 1
                    arbiter.submit(self.request(.normal))
                }
            }
        })
        arbiter.submit(request(.normal))
        for _ in 0..<200 where arbiter.current != nil { try? await Task.sleep(for: .milliseconds(2)) }
        token.cancel()
        #expect(arbiter.current == nil)
        #expect(arbiter.pending.isEmpty)
        #expect(seen.count == 6)
        #expect(Set(seen).count == 6)
    }
}

@MainActor
@Observable
private final class QABox {
    var value = 0
}

@MainActor
@Suite("QA · Continuous observation")
struct ObservationQATests {
    @Test("a change made inside onChange is not reported again: callers must re-read (documented limit)")
    func observationMissesItsOwnChanges() async {
        let box = QABox()
        var calls = 0
        let token = observeContinuously({ _ = box.value }, onChange: {
            calls += 1
            if box.value == 1 { box.value = 2 }
        })
        box.value = 1
        for _ in 0..<200 where calls < 1 { try? await Task.sleep(for: .milliseconds(2)) }
        try? await Task.sleep(for: .milliseconds(40))
        #expect(calls == 1)
        #expect(box.value == 2)
        // The observation is still alive for the next outside change.
        box.value = 3
        for _ in 0..<200 where calls < 2 { try? await Task.sleep(for: .milliseconds(2)) }
        #expect(calls == 2)
        token.cancel()
        box.value = 4
        try? await Task.sleep(for: .milliseconds(40))
        #expect(calls == 2)
    }

    @Test("several changes in one turn are one callback, and a cancelled token never calls back")
    func coalescesAndCancels() async {
        let box = QABox()
        var calls = 0
        let token = observeContinuously({ _ = box.value }, onChange: { calls += 1 })
        for value in 1...50 { box.value = value }
        for _ in 0..<200 where calls < 1 { try? await Task.sleep(for: .milliseconds(2)) }
        try? await Task.sleep(for: .milliseconds(40))
        #expect(calls == 1)
        box.value = 99
        token.cancel() // cancelled before the callback's task runs
        try? await Task.sleep(for: .milliseconds(40))
        #expect(calls == 1)
    }
}

@MainActor
@Suite("QA · Module lifecycle on unusual paths")
struct ModuleLifecycleQATests {
    private func manager() -> (ModuleManager, FakeShortcuts, InMemoryPreferences) {
        let preferences = InMemoryPreferences()
        let shortcuts = FakeShortcuts()
        return (ModuleManager(preferences: preferences, permissions: FakePermissions(), shortcuts: shortcuts), shortcuts, preferences)
    }

    @Test("a stop requested while the module is still starting wins, and leaves nothing behind")
    func stopDuringStart() async {
        let (manager, shortcuts, _) = manager()
        let probe = Probe()
        probe.startDelay = .milliseconds(300)
        let id = ModuleID("slow")
        let shortcut = ShortcutDefinition(id: ShortcutID("slow.x"), title: "x", owner: id, defaultCombo: nil)
        manager.register(.test("slow")) { FakeModule(probe: probe, shortcut: shortcut) }

        let started = Task { @MainActor in await manager.setEnabled(id, true) }
        for _ in 0..<400 where manager.state(of: id) != .starting { try? await Task.sleep(for: .milliseconds(2)) }
        #expect(manager.state(of: id) == .starting)
        let stopped = Task { @MainActor in await manager.setEnabled(id, false) }
        await started.value
        await stopped.value

        #expect(manager.state(of: id) == .disabled)
        #expect(!manager.hasLiveInstance(id))
        #expect(probe.started == 1)
        #expect(probe.stopped == 1)
        #expect(probe.cleanedUp == 1)
        #expect(shortcuts.registered.isEmpty)
        #expect(!manager.isEnabled(id))
    }

    @Test("a module disabled while suspended is released, and waking the Mac does not bring it back")
    func stopWhileSuspended() async {
        let (manager, _, _) = manager()
        let probe = Probe()
        let id = ModuleID("sleepy")
        manager.register(.test("sleepy")) { FakeModule(probe: probe) }
        await manager.setEnabled(id, true)
        await manager.suspendAll()
        #expect(manager.state(of: id) == .suspended)
        #expect(!manager.state(of: id).isQuiescent)

        await manager.setEnabled(id, false)
        #expect(manager.state(of: id) == .disabled)
        #expect(!manager.hasLiveInstance(id))
        #expect(probe.stopped == 1)
        #expect(probe.cleanedUp == 1)

        await manager.resumeAll()
        #expect(manager.state(of: id) == .disabled)
        #expect(!manager.hasLiveInstance(id))
        #expect(probe.started == 1)
    }

    @Test("suspending twice and resuming twice leaves a module running once")
    func doubleSuspend() async {
        let (manager, _, _) = manager()
        let probe = Probe()
        let id = ModuleID("twice")
        manager.register(.test("twice")) { FakeModule(probe: probe) }
        await manager.setEnabled(id, true)
        await manager.suspendAll()
        await manager.suspendAll()
        await manager.resumeAll()
        await manager.resumeAll()
        #expect(manager.state(of: id) == .running)
        #expect(probe.started == 1)
        #expect(probe.stopped == 0)
        await manager.stopAll()
        #expect(manager.state(of: id) == .disabled)
    }

    @Test("stopping a module withdraws its activity on screen, its queued ones, its actions and its subscriptions")
    func stopReleasesSharedResources() async {
        let (manager, _, _) = manager()
        let probe = Probe()
        let id = ModuleID("busy")
        manager.register(.test("busy")) { FakeModule(probe: probe) }
        await manager.setEnabled(id, true)
        manager.activities.attachPresenter()

        func request(_ source: ModuleID) -> ActivityRequest {
            ActivityRequest(source: source, kind: .system, symbolName: "circle", title: "x")
        }
        manager.activities.submit(request(id))
        manager.activities.submit(request(id))
        let other = request(.island)
        manager.activities.submit(other)
        manager.actions.register(ModuleAction(id: "busy.do", title: "Do", symbolName: "circle", owner: id)) {}
        manager.actions.register(ModuleAction(id: "island.keep", title: "Keep", symbolName: "circle", owner: .island)) {}
        var received = 0
        manager.events.subscribe(QAPing.self, owner: id) { _ in received += 1 }

        await manager.setEnabled(id, false)

        #expect(manager.activities.current?.id == other.id)
        #expect(manager.activities.pending.isEmpty)
        #expect(manager.actions.actions.map(\.id) == ["island.keep"])
        #expect(!manager.actions.perform("busy.do"))
        manager.events.publish(QAPing(value: 1))
        #expect(received == 0)
    }

    @Test("an action that turns its own module off while it runs does not crash or resurrect it")
    func actionDisablesItsOwnModule() async {
        let (manager, _, _) = manager()
        let probe = Probe()
        let id = ModuleID("self")
        manager.register(.test("self")) { FakeModule(probe: probe) }
        await manager.setEnabled(id, true)
        var task: Task<Void, Never>?
        manager.actions.register(ModuleAction(id: "self.off", title: "Off", symbolName: "power", owner: id)) {
            task = Task { await manager.setEnabled(id, false) }
        }
        #expect(manager.actions.perform("self.off"))
        await task?.value
        #expect(manager.state(of: id) == .disabled)
        #expect(!manager.actions.perform("self.off"))
        #expect(manager.actions.actions.isEmpty)
    }

    @Test("thirty interleaved toggles and sleeps end in the state last asked for, with one instance at most")
    func toggleStorm() async {
        let (manager, _, _) = manager()
        let probe = Probe()
        probe.startDelay = .milliseconds(2)
        let id = ModuleID("storm")
        manager.register(.test("storm")) { FakeModule(probe: probe) }
        var tasks: [Task<Void, Never>] = []
        for index in 0..<30 {
            tasks.append(Task { @MainActor in
                switch index % 5 {
                case 0, 2: await manager.setEnabled(id, true)
                case 1: await manager.setEnabled(id, false)
                case 3: await manager.suspendAll()
                default: await manager.resumeAll()
                }
            })
        }
        for task in tasks { await task.value }
        await manager.setEnabled(id, false)
        #expect(manager.state(of: id) == .disabled)
        #expect(!manager.hasLiveInstance(id))
        #expect(probe.started == probe.stopped)
        #expect(probe.created == probe.started)
    }
}

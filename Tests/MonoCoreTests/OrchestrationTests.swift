// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import MonoCore

struct Ping: ModuleEvent, Equatable { let n: Int }
struct Pong: ModuleEvent, Equatable { let n: Int }

@MainActor
@Suite("Event bus")
struct EventBusTests {
    @Test("events reach subscribers of their type only, in subscription order")
    func delivery() {
        let bus = ModuleEventBus()
        var log: [String] = []
        bus.subscribe(Ping.self) { log.append("a\($0.n)") }
        bus.subscribe(Ping.self) { log.append("b\($0.n)") }
        bus.subscribe(Pong.self) { log.append("pong\($0.n)") }

        bus.publish(Ping(n: 1))
        #expect(log == ["a1", "b1"])
        bus.publish(Pong(n: 2))
        #expect(log == ["a1", "b1", "pong2"])
    }

    @Test("publishing with no subscriber is harmless")
    func noSubscriber() {
        let bus = ModuleEventBus()
        bus.publish(Ping(n: 1))
        #expect(bus.subscriptionCount == 0)
    }

    @Test("a cancelled subscription receives nothing more")
    func cancel() {
        let bus = ModuleEventBus()
        var count = 0
        let subscription = bus.subscribe(Ping.self) { _ in count += 1 }
        bus.publish(Ping(n: 1))
        subscription.cancel()
        subscription.cancel()
        bus.publish(Ping(n: 2))
        #expect(count == 1)
        #expect(!subscription.isActive)
        #expect(bus.subscriptionCount == 0)
    }

    @Test("an event published from a handler is delivered after the current one")
    func reentrancy() {
        let bus = ModuleEventBus()
        var log: [String] = []
        bus.subscribe(Ping.self) { ping in
            log.append("first-\(ping.n)")
            if ping.n == 1 { bus.publish(Pong(n: 9)) }
        }
        bus.subscribe(Ping.self) { log.append("second-\($0.n)") }
        bus.subscribe(Pong.self) { log.append("pong-\($0.n)") }

        bus.publish(Ping(n: 1))
        #expect(log == ["first-1", "second-1", "pong-9"])
    }

    @Test("a handler cancelled during delivery is not called")
    func cancelDuringDelivery() {
        let bus = ModuleEventBus()
        var secondCalled = false
        var second: EventSubscription?
        bus.subscribe(Ping.self) { _ in second?.cancel() }
        second = bus.subscribe(Ping.self) { _ in secondCalled = true }
        bus.publish(Ping(n: 1))
        #expect(!secondCalled)
    }

    @Test("a module's subscriptions end with its scope")
    func scoped() {
        let bus = ModuleEventBus()
        let scope = ModuleScope()
        var count = 0
        bus.subscribe(Ping.self, owner: .island, scope: scope) { _ in count += 1 }
        bus.publish(Ping(n: 1))
        scope.cancelAll()
        bus.publish(Ping(n: 2))
        #expect(count == 1)
        #expect(bus.subscriptionCount == 0)
    }

    @Test("cancelAll(ownedBy:) removes one module's subscriptions and leaves the others")
    func cancelByOwner() {
        let bus = ModuleEventBus()
        var island = 0, clipboard = 0
        bus.subscribe(Ping.self, owner: .island) { _ in island += 1 }
        bus.subscribe(Pong.self, owner: .island) { _ in island += 1 }
        bus.subscribe(Ping.self, owner: .clipboard) { _ in clipboard += 1 }
        #expect(bus.subscriptionCount(ownedBy: .island) == 2)

        bus.cancelAll(ownedBy: .island)
        bus.publish(Ping(n: 1))
        bus.publish(Pong(n: 1))
        #expect(island == 0)
        #expect(clipboard == 1)
    }
}

@MainActor
@Suite("Activity arbitration")
struct ActivityArbiterTests {
    func request(
        _ title: String, _ priority: ActivityPriority = .normal, source: ModuleID? = .island, key: String? = nil
    ) -> ActivityRequest {
        ActivityRequest(source: source, kind: .system, priority: priority, symbolName: "circle", title: title, coalescingKey: key)
    }

    func arbiter() -> ActivityArbiter {
        let arbiter = ActivityArbiter()
        arbiter.attachPresenter()
        return arbiter
    }

    @Test("with no presenter nothing is kept")
    func noPresenter() {
        let arbiter = ActivityArbiter()
        #expect(arbiter.submit(request("a")) == .dropped(.noPresenter))
        #expect(arbiter.current == nil)
        #expect(arbiter.pending.isEmpty)
    }

    @Test("the first request is presented at once")
    func first() {
        let arbiter = arbiter()
        let a = request("a")
        #expect(arbiter.submit(a) == .presented(preempted: nil))
        #expect(arbiter.current == a)
    }

    @Test("simultaneous requests of equal priority queue in arrival order")
    func fifo() {
        let arbiter = arbiter()
        let a = request("a"), b = request("b"), c = request("c")
        arbiter.submit(a)
        #expect(arbiter.submit(b) == .queued(position: 1))
        #expect(arbiter.submit(c) == .queued(position: 2))

        arbiter.finishCurrent(a.id)
        #expect(arbiter.current == b)
        arbiter.finishCurrent(b.id)
        #expect(arbiter.current == c)
        arbiter.finishCurrent(c.id)
        #expect(arbiter.current == nil)
    }

    @Test("a higher priority interrupts the one on screen, which is discarded")
    func preemption() {
        let arbiter = arbiter()
        let low = request("copied", .low), high = request("meeting", .high)
        arbiter.submit(low)
        #expect(arbiter.submit(high) == .presented(preempted: low.id))
        #expect(arbiter.current == high)
        #expect(arbiter.pending.isEmpty)
    }

    @Test("waiting requests are ordered by priority, then age")
    func queueOrder() {
        let arbiter = arbiter()
        let current = request("now", .critical)
        let low = request("low", .low), high = request("high", .high), normal = request("normal", .normal)
        arbiter.submit(current)
        arbiter.submit(low)
        arbiter.submit(high)
        arbiter.submit(normal)
        #expect(arbiter.pending.map(\.title) == ["high", "normal", "low"])
    }

    @Test("a late timer for a replaced activity changes nothing")
    func staleFinish() {
        let arbiter = arbiter()
        let low = request("low", .low), high = request("high", .high)
        arbiter.submit(low)
        arbiter.submit(high)
        arbiter.finishCurrent(low.id)
        #expect(arbiter.current == high)
    }

    @Test("requests with the same coalescing key replace each other in place")
    func coalescing() {
        let arbiter = arbiter()
        let first = request("copied 1", key: "clipboard.copy")
        let second = request("copied 2", key: "clipboard.copy")
        arbiter.submit(first)
        #expect(arbiter.submit(second) == .replacedCurrent)
        #expect(arbiter.current == second)

        let blocker = request("charging", .high)
        arbiter.submit(blocker)
        let third = request("copied 3", key: "clipboard.copy")
        let fourth = request("copied 4", key: "clipboard.copy")
        #expect(arbiter.submit(third) == .queued(position: 1))
        #expect(arbiter.submit(fourth) == .replacedQueued)
        #expect(arbiter.pending == [fourth])
    }

    @Test("the queue is bounded and sheds the least important newest request")
    func bounded() {
        let arbiter = arbiter()
        arbiter.maximumPending = 2
        arbiter.submit(request("now", .critical))
        arbiter.submit(request("n1"))
        arbiter.submit(request("n2"))
        #expect(arbiter.submit(request("low", .low)) == .dropped(.queueFull))
        #expect(arbiter.pending.map(\.title) == ["n1", "n2"])

        #expect(arbiter.submit(request("high", .high)) == .queued(position: 1))
        #expect(arbiter.pending.map(\.title) == ["high", "n1"])
    }

    @Test("cancelling removes a request whether shown or waiting")
    func cancel() {
        let arbiter = arbiter()
        let a = request("a"), b = request("b"), c = request("c")
        arbiter.submit(a)
        arbiter.submit(b)
        arbiter.submit(c)
        arbiter.cancel(b.id)
        #expect(arbiter.pending == [c])
        arbiter.cancel(a.id)
        #expect(arbiter.current == c)
    }

    @Test("a stopping module takes its activities with it")
    func cancelBySource() {
        let arbiter = arbiter()
        let mine = request("mine", source: .clipboard)
        let other = request("other", source: .island)
        let mineToo = request("mine too", source: .clipboard)
        arbiter.submit(mine)
        arbiter.submit(other)
        arbiter.submit(mineToo)

        arbiter.cancelAll(from: .clipboard)
        #expect(arbiter.current == other)
        #expect(arbiter.pending.isEmpty)
    }

    @Test("silent mode drops everything but critical, including what is on screen")
    func silent() {
        let arbiter = arbiter()
        arbiter.submit(request("playing"))
        arbiter.submit(request("copied", .low))
        arbiter.isSilenced = true
        #expect(arbiter.current == nil)
        #expect(arbiter.pending.isEmpty)

        #expect(arbiter.submit(request("copied", .high)) == .dropped(.silenced))
        let critical = request("battery 3%", .critical)
        #expect(arbiter.submit(critical) == .presented(preempted: nil))

        arbiter.isSilenced = false
        #expect(arbiter.submit(request("copied")) == .queued(position: 1))
    }

    @Test("when the last presenter leaves, the backlog is cleared")
    func presenterLeaves() {
        let arbiter = arbiter()
        arbiter.submit(request("a"))
        arbiter.submit(request("b"))
        arbiter.detachPresenter()
        #expect(arbiter.current == nil)
        #expect(arbiter.pending.isEmpty)
        #expect(!arbiter.hasPresenter)
    }
}

@MainActor
@Suite("Actions")
struct ActionRegistryTests {
    @Test("actions can be performed by identifier while registered")
    func perform() {
        let registry = ModuleActionRegistry()
        var runs = 0
        registry.register(ModuleAction(id: "island.toggle", title: "Toggle Island", symbolName: "capsule", owner: .island)) { runs += 1 }

        #expect(registry.perform("island.toggle"))
        #expect(runs == 1)
        #expect(!registry.perform("unknown"))
    }

    @Test("registering the same identifier replaces the handler")
    func replace() {
        let registry = ModuleActionRegistry()
        var log: [Int] = []
        let action = ModuleAction(id: "a", title: "A", symbolName: "a", owner: nil)
        registry.register(action) { log.append(1) }
        registry.register(action) { log.append(2) }
        registry.perform("a")
        #expect(log == [2])
        #expect(registry.actions.count == 1)
    }

    @Test("a module's actions disappear with it")
    func unregisterByOwner() {
        let registry = ModuleActionRegistry()
        registry.register(ModuleAction(id: "app.settings", title: "Settings", symbolName: "gear", owner: nil)) {}
        registry.register(ModuleAction(id: "clipboard.show", title: "History", symbolName: "doc", owner: .clipboard)) {}
        registry.unregisterAll(ownedBy: .clipboard)
        #expect(registry.actions.map(\.id) == ["app.settings"])
        #expect(!registry.perform("clipboard.show"))
    }
}

/// A module that uses every shared service, to prove the manager cleans up after it.
@MainActor
final class BusyModule: MonoModule {
    private(set) var suspendCount = 0
    private(set) var resumeCount = 0
    var received = 0

    func start(context: ModuleContext) async throws {
        context.events.subscribe(Ping.self, owner: context.moduleID) { [weak self] _ in self?.received += 1 }
        context.actions.register(ModuleAction(id: "busy.run", title: "Run", symbolName: "play", owner: context.moduleID)) {}
        context.activities.submit(ActivityRequest(source: context.moduleID, kind: .system, symbolName: "circle", title: "busy"))
    }

    func stop() async {}
    func suspend() async { suspendCount += 1 }
    func resume() async { resumeCount += 1 }
}

@MainActor
@Suite("Orchestration")
struct OrchestrationTests {
    let preferences = InMemoryPreferences()

    func manager() -> ModuleManager {
        let manager = ModuleManager(preferences: preferences, permissions: FakePermissions(), shortcuts: FakeShortcuts())
        manager.activities.attachPresenter()
        return manager
    }

    @Test("stopping a module releases its subscriptions, actions and activities, even if it forgot to")
    func releasesSharedResources() async {
        let manager = manager()
        let module = BusyModule()
        manager.register(.test("busy")) { module }
        await manager.setEnabled(ModuleID("busy"), true)

        manager.events.publish(Ping(n: 1))
        #expect(module.received == 1)
        #expect(manager.actions.actions.map(\.id) == ["busy.run"])
        #expect(manager.activities.current?.title == "busy")

        await manager.setEnabled(ModuleID("busy"), false)
        manager.events.publish(Ping(n: 2))
        #expect(module.received == 1)
        #expect(manager.events.subscriptionCount == 0)
        #expect(manager.actions.actions.isEmpty)
        #expect(manager.activities.current == nil)
    }

    @Test("modules exchange events without knowing each other")
    func crossModule() async {
        let manager = manager()
        let listener = BusyModule()
        manager.register(.test("listener")) { listener }
        manager.register(.test("talker")) { FakeModule(probe: Probe()) }
        await manager.setEnabled(ModuleID("listener"), true)
        await manager.setEnabled(ModuleID("talker"), true)

        manager.events.publish(Ping(n: 7))
        #expect(listener.received == 1)
    }

    @Test("suspend pauses running modules and resume restores them")
    func suspendResume() async {
        let manager = manager()
        let module = BusyModule()
        manager.register(.test("busy")) { module }
        manager.register(.test("off")) { FakeModule(probe: Probe()) }
        await manager.setEnabled(ModuleID("busy"), true)

        var suspendEvents = 0, resumeEvents = 0
        manager.events.subscribe(SystemWillSuspendEvent.self) { _ in suspendEvents += 1 }
        manager.events.subscribe(SystemDidResumeEvent.self) { _ in resumeEvents += 1 }

        await manager.suspendAll()
        #expect(manager.state(of: ModuleID("busy")) == .suspended)
        #expect(manager.state(of: ModuleID("off")) == .disabled)
        #expect(module.suspendCount == 1)
        #expect(suspendEvents == 1)

        await manager.resumeAll()
        #expect(manager.state(of: ModuleID("busy")) == .running)
        #expect(module.resumeCount == 1)
        #expect(resumeEvents == 1)
    }

    @Test("a suspended module can still be disabled cleanly")
    func disableWhileSuspended() async {
        let manager = manager()
        let module = BusyModule()
        manager.register(.test("busy")) { module }
        await manager.setEnabled(ModuleID("busy"), true)
        await manager.suspendAll()

        await manager.setEnabled(ModuleID("busy"), false)
        #expect(manager.state(of: ModuleID("busy")) == .disabled)
        #expect(!manager.hasLiveInstance(ModuleID("busy")))

        await manager.resumeAll()
        #expect(manager.state(of: ModuleID("busy")) == .disabled)
        #expect(module.resumeCount == 0)
    }

    @Test("a failed start leaves nothing behind in shared services")
    func failedStartCleansUp() async {
        final class Failing: MonoModule {
            func start(context: ModuleContext) async throws {
                context.events.subscribe(Ping.self, owner: context.moduleID) { _ in }
                context.actions.register(ModuleAction(id: "x", title: "X", symbolName: "x", owner: context.moduleID)) {}
                throw FakeStartError()
            }
            func stop() async {}
        }
        let manager = manager()
        manager.register(.test("failing")) { Failing() }
        await manager.setEnabled(ModuleID("failing"), true)
        #expect(manager.events.subscriptionCount == 0)
        #expect(manager.actions.actions.isEmpty)
    }
}

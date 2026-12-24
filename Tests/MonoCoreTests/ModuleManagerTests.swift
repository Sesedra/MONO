// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import MonoCore

@MainActor
@Suite("Module lifecycle")
struct ModuleManagerTests {
    let preferences = InMemoryPreferences()
    let permissions = FakePermissions()
    let shortcuts = FakeShortcuts()

    func makeManager() -> ModuleManager {
        ModuleManager(preferences: preferences, permissions: permissions, shortcuts: shortcuts)
    }

    @Test("registration creates no instance and reports honest states")
    func registration() {
        let manager = makeManager()
        let probe = Probe()
        manager.register(.test("a")) { FakeModule(probe: probe) }
        manager.register(.test("future", availability: .planned(iteration: 3)))

        #expect(probe.created == 0)
        #expect(manager.state(of: ModuleID("a")) == .disabled)
        #expect(manager.state(of: ModuleID("future")) == .unavailable(plannedIteration: 3))
        #expect(manager.descriptors.map(\.id.rawValue) == ["a", "future"])
    }

    @Test("a planned module can never be enabled or reported as running")
    func plannedModuleStaysUnavailable() async {
        let manager = makeManager()
        manager.register(.test("future", availability: .planned(iteration: 2)))
        await manager.setEnabled(ModuleID("future"), true)

        #expect(!manager.isEnabled(ModuleID("future")))
        #expect(manager.state(of: ModuleID("future")) == .unavailable(plannedIteration: 2))
        #expect(preferences.bool(forKey: "module.future.enabled") == nil)
    }

    @Test("enabling starts the module lazily and persists the choice")
    func enable() async {
        let manager = makeManager()
        let probe = Probe()
        manager.register(.test("a")) { FakeModule(probe: probe) }

        await manager.setEnabled(ModuleID("a"), true)

        #expect(probe.created == 1)
        #expect(probe.started == 1)
        #expect(manager.state(of: ModuleID("a")) == .running)
        #expect(manager.hasLiveInstance(ModuleID("a")))
        #expect(preferences.bool(forKey: "module.a.enabled") == true)
    }

    @Test("disabling stops services, cancels tasks, removes shortcuts and releases the instance")
    func disable() async {
        let manager = makeManager()
        let probe = Probe()
        let shortcut = ShortcutDefinition(id: ShortcutID("a.go"), title: "Go", owner: ModuleID("a"), defaultCombo: nil)
        manager.register(.test("a")) { FakeModule(probe: probe, shortcut: shortcut) }
        await manager.setEnabled(ModuleID("a"), true)
        #expect(shortcuts.registered[ShortcutID("a.go")] != nil)

        await manager.setEnabled(ModuleID("a"), false)
        await Task.yield()

        #expect(probe.stopped == 1)
        #expect(probe.cleanedUp == 1)
        #expect(shortcuts.registered.isEmpty)
        #expect(shortcuts.unregisterAllCalls == [ModuleID("a")])
        #expect(!manager.hasLiveInstance(ModuleID("a")))
        #expect(manager.state(of: ModuleID("a")) == .disabled)
        #expect(manager.state(of: ModuleID("a")).isQuiescent)
        #expect(preferences.bool(forKey: "module.a.enabled") == false)
    }

    @Test("a module's background task is cancelled when it stops")
    func backgroundTaskCancelled() async throws {
        let manager = makeManager()
        let probe = Probe()
        manager.register(.test("a")) { FakeModule(probe: probe) }
        await manager.setEnabled(ModuleID("a"), true)
        await manager.setEnabled(ModuleID("a"), false)
        // Let the cancelled task observe its cancellation.
        for _ in 0..<50 where !probe.taskWasCancelled { try await Task.sleep(for: .milliseconds(5)) }
        #expect(probe.taskWasCancelled)
    }

    @Test("the user's choice survives a relaunch")
    func persistenceAcrossLaunches() async {
        let first = makeManager()
        let probe = Probe()
        first.register(.test("a")) { FakeModule(probe: probe) }
        await first.setEnabled(ModuleID("a"), true)
        await first.stopAll()

        let second = makeManager()
        let secondProbe = Probe()
        second.register(.test("a")) { FakeModule(probe: secondProbe) }
        #expect(second.isEnabled(ModuleID("a")))
        #expect(secondProbe.created == 0)
        await second.startEnabledModules()
        #expect(second.state(of: ModuleID("a")) == .running)
    }

    @Test("enabledByDefault applies only until the user decides")
    func defaults() async {
        let manager = makeManager()
        let probe = Probe()
        manager.register(.test("a", enabledByDefault: true)) { FakeModule(probe: probe) }
        #expect(manager.isEnabled(ModuleID("a")))
        await manager.setEnabled(ModuleID("a"), false)

        let relaunched = makeManager()
        relaunched.register(.test("a", enabledByDefault: true)) { FakeModule(probe: Probe()) }
        #expect(!relaunched.isEnabled(ModuleID("a")))
    }

    @Test("enabling a module enables and starts its dependencies first")
    func dependenciesStartFirst() async {
        let manager = makeManager()
        let base = Probe(), feature = Probe()
        manager.register(.test("base")) { FakeModule(probe: base) }
        manager.register(.test("feature", dependencies: [ModuleID("base")])) { FakeModule(probe: feature) }

        await manager.setEnabled(ModuleID("feature"), true)

        #expect(manager.isEnabled(ModuleID("base")))
        #expect(manager.state(of: ModuleID("base")) == .running)
        #expect(manager.state(of: ModuleID("feature")) == .running)
    }

    @Test("disabling a dependency blocks its dependents, and they resume when it returns")
    func dependentsFollow() async {
        let manager = makeManager()
        let base = Probe(), feature = Probe()
        manager.register(.test("base")) { FakeModule(probe: base) }
        manager.register(.test("feature", dependencies: [ModuleID("base")])) { FakeModule(probe: feature) }
        await manager.setEnabled(ModuleID("feature"), true)

        await manager.setEnabled(ModuleID("base"), false)
        #expect(feature.stopped == 1)
        #expect(manager.state(of: ModuleID("feature")) == .blocked(.dependencyNotRunning(ModuleID("base"))))
        #expect(manager.isEnabled(ModuleID("feature")))

        await manager.setEnabled(ModuleID("base"), true)
        #expect(manager.state(of: ModuleID("feature")) == .running)
        #expect(feature.started == 2)
    }

    @Test("a dependency that is not implemented blocks the module")
    func unavailableDependency() async {
        let manager = makeManager()
        let probe = Probe()
        manager.register(.test("future", availability: .planned(iteration: 4)))
        manager.register(.test("feature", dependencies: [ModuleID("future")])) { FakeModule(probe: probe) }
        await manager.setEnabled(ModuleID("feature"), true)

        #expect(manager.state(of: ModuleID("feature")) == .blocked(.dependencyNotRunning(ModuleID("future"))))
        #expect(probe.created == 0)
    }

    @Test("a missing required permission blocks the module until it is granted")
    func permissions() async {
        let manager = makeManager()
        let probe = Probe()
        manager.register(.test("a", required: [.accessibility])) { FakeModule(probe: probe) }

        await manager.setEnabled(ModuleID("a"), true)
        #expect(manager.state(of: ModuleID("a")) == .blocked(.missingPermissions([.accessibility])))
        #expect(probe.created == 0)

        permissions.statuses[.accessibility] = .granted
        await manager.reevaluateBlockedModules()
        #expect(manager.state(of: ModuleID("a")) == .running)
    }

    @Test("a module blocked by a permission does not stop the others")
    func blockedModuleDoesNotAffectOthers() async {
        let manager = makeManager()
        let other = Probe()
        manager.register(.test("needy", required: [.screenRecording], enabledByDefault: true)) { FakeModule(probe: Probe()) }
        manager.register(.test("other", enabledByDefault: true)) { FakeModule(probe: other) }
        await manager.startEnabledModules()

        #expect(manager.state(of: ModuleID("other")) == .running)
        #expect(!manager.state(of: ModuleID("needy")).isRunning)
    }

    @Test("a failing start is reported and leaves nothing running")
    func failure() async {
        let manager = makeManager()
        let probe = Probe()
        probe.shouldFail = true
        let shortcut = ShortcutDefinition(id: ShortcutID("a.go"), title: "Go", owner: ModuleID("a"), defaultCombo: nil)
        manager.register(.test("a")) { FakeModule(probe: probe, shortcut: shortcut) }

        await manager.setEnabled(ModuleID("a"), true)

        #expect(manager.state(of: ModuleID("a")) == .failed(message: "the service refused to start"))
        #expect(!manager.hasLiveInstance(ModuleID("a")))
        #expect(probe.cleanedUp == 1)
        #expect(probe.stopped == 1)
        #expect(shortcuts.registered.isEmpty)

        // The failure is recoverable: fix the cause, toggle, and it runs.
        probe.shouldFail = false
        await manager.setEnabled(ModuleID("a"), false)
        await manager.setEnabled(ModuleID("a"), true)
        #expect(manager.state(of: ModuleID("a")) == .running)
    }

    @Test("rapid toggles are serialised and end in the last requested state")
    func rapidToggles() async {
        let manager = makeManager()
        let probe = Probe()
        probe.startDelay = .milliseconds(20)
        manager.register(.test("a")) { FakeModule(probe: probe) }

        // Three requests issued back to back, before the first has finished.
        // Main-actor tasks start in creation order, so the requests reach the
        // manager's queue in this order. (`async let` gave no such guarantee
        // and made this test fail about once in six runs.)
        let on = Task { @MainActor in await manager.setEnabled(ModuleID("a"), true) }
        let off = Task { @MainActor in await manager.setEnabled(ModuleID("a"), false) }
        let onAgain = Task { @MainActor in await manager.setEnabled(ModuleID("a"), true) }
        _ = await (on.value, off.value, onAgain.value)

        #expect(manager.state(of: ModuleID("a")) == .running)
        #expect(probe.started == probe.stopped + 1)
        #expect(probe.created == probe.started)
    }

    @Test("stopAll tears everything down but keeps the user's choices")
    func stopAll() async {
        let manager = makeManager()
        let a = Probe(), b = Probe()
        manager.register(.test("a")) { FakeModule(probe: a) }
        manager.register(.test("b", dependencies: [ModuleID("a")])) { FakeModule(probe: b) }
        await manager.setEnabled(ModuleID("b"), true)

        await manager.stopAll()

        #expect(a.stopped == 1 && b.stopped == 1)
        #expect(!manager.hasLiveInstance(ModuleID("a")) && !manager.hasLiveInstance(ModuleID("b")))
        #expect(manager.isEnabled(ModuleID("a")) && manager.isEnabled(ModuleID("b")))
    }

    @Test("state changes are observable as a stream")
    func observation() async {
        let manager = makeManager()
        manager.register(.test("a")) { FakeModule(probe: Probe()) }
        let stream = manager.stateChanges()
        let collector = Task { @MainActor in
            var seen: [ModuleState] = []
            for await change in stream {
                seen.append(change.state)
                if seen.count == 4 { break }
            }
            return seen
        }
        await Task.yield()
        await manager.setEnabled(ModuleID("a"), true)
        await manager.setEnabled(ModuleID("a"), false)
        let seen = await collector.value
        #expect(seen == [.starting, .running, .stopping, .disabled])
    }

    // Adapted in iteration 03, wave 2 (decisions D17 and D19): Command and
    // Windows are implemented; Command is on by default, Windows is not.
    @Test("the catalog declares seven implemented modules; Island and Command are on by default")
    func catalog() {
        let available = ModuleCatalog.all.filter { $0.availability == .available }
        #expect(available.map(\.id) == [.island, .clipboard, .command, .windows, .monitor, .shelf, .creative])
        #expect(available.filter(\.enabledByDefault).map(\.id) == [.island, .command])
        #expect(ModuleCatalog.all.count == 7)
        #expect(Set(ModuleCatalog.all.map(\.id)).count == 7)
    }
}

@MainActor
@Suite("Module scope")
struct ModuleScopeTests {
    @Test("cancelAll runs cleanups once, in reverse order, and cancels tasks")
    func cancel() async {
        let scope = ModuleScope()
        var order: [Int] = []
        scope.onStop { order.append(1) }
        scope.onStop { order.append(2) }
        let task = scope.task { try? await Task.sleep(for: .seconds(3600)) }
        #expect(scope.activeCount == 3)

        scope.cancelAll()
        scope.cancelAll()

        #expect(order == [2, 1])
        #expect(task.isCancelled)
        #expect(scope.activeCount == 0)
    }

    @Test("registrations after cancellation are torn down immediately")
    func lateRegistration() {
        let scope = ModuleScope()
        scope.cancelAll()
        var ran = false
        scope.onStop { ran = true }
        let task = scope.task { try? await Task.sleep(for: .seconds(3600)) }
        #expect(ran)
        #expect(task.isCancelled)
        #expect(scope.activeCount == 0)
    }
}

@MainActor
@Suite("Preferences")
struct PreferencesTests {
    enum Flavour: String, PreferenceValue { case plain, rich }

    @Test("typed keys return their default until written")
    func typedKeys() {
        let store = InMemoryPreferences()
        let flag = PreferenceKey("flag", default: true)
        let count = PreferenceKey("count", default: 3)
        let flavour = PreferenceKey("flavour", default: Flavour.plain)

        #expect(store[flag] == true)
        #expect(store[count] == 3)
        #expect(store[flavour] == .plain)

        store[flag] = false
        store[count] = 9
        store[flavour] = .rich
        #expect(store[flag] == false)
        #expect(store[count] == 9)
        #expect(store[flavour] == .rich)
        #expect(store.string(forKey: "flavour") == "rich")
    }

    @Test("an unknown stored value falls back to the default instead of failing")
    func unknownRawValue() {
        let store = InMemoryPreferences()
        store.set("from-a-newer-build", forKey: "flavour")
        #expect(store[PreferenceKey("flavour", default: Flavour.plain)] == .plain)
    }

    @Test("removeAll clears every key")
    func removeAll() {
        let store = InMemoryPreferences()
        store.set(true, forKey: "a")
        store.set("x", forKey: "b")
        store.removeAll()
        #expect(store.allKeys().isEmpty)
    }
}

@Suite("Key combinations")
struct KeyComboTests {
    @Test("a global shortcut needs Control, Option or Command")
    func validity() {
        #expect(KeyCombo(keyCode: 34, modifiers: [.control, .option]).isValidGlobalShortcut)
        #expect(KeyCombo(keyCode: 34, modifiers: [.command]).isValidGlobalShortcut)
        #expect(!KeyCombo(keyCode: 34, modifiers: [.shift]).isValidGlobalShortcut)
        #expect(!KeyCombo(keyCode: 34, modifiers: []).isValidGlobalShortcut)
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import MonoCore

@MainActor
@Suite("Action results")
struct ActionResultTests {
    func action(_ id: String, owner: ModuleID? = nil, destructive: Bool = false) -> ModuleAction {
        ModuleAction(id: id, title: id, symbolName: "circle", owner: owner, isDestructive: destructive)
    }

    @Test("an action reports what happened, explicitly")
    func results() async {
        let registry = ModuleActionRegistry()
        registry.register(action("ok")) { .success(message: "Done") }
        registry.register(action("fail")) { .failed(message: "The window did not move") }
        registry.register(action("back")) { .cancelled }

        #expect(await registry.run("ok") == .success(message: "Done"))
        #expect(await registry.run("fail") == .failed(message: "The window did not move"))
        #expect(await registry.run("back") == .cancelled)
        #expect(await registry.run("ok").isSuccess)
        #expect(await !registry.run("fail").isSuccess)
    }

    @Test("an unknown action is unavailable and runs nothing")
    func unknown() async {
        let registry = ModuleActionRegistry()
        if case .unavailable = await registry.run("nope") {} else { Issue.record("expected unavailable") }
        if case .unavailable = registry.availability(of: "nope") {} else { Issue.record("expected unavailable") }
        #expect(!registry.perform("nope"))
    }

    @Test("availability is checked before the handler: a blocked action never runs")
    func blocked() async {
        let registry = ModuleActionRegistry()
        var runs = 0
        var granted = false
        registry.register(action("place"), availability: { granted ? .available : .permissionRequired(.accessibility) }) {
            runs += 1
            return .success()
        }

        #expect(registry.availability(of: "place") == .permissionRequired(.accessibility))
        #expect(await registry.run("place") == .permissionRequired(.accessibility))
        #expect(runs == 0)

        granted = true
        #expect(await registry.run("place") == .success())
        #expect(runs == 1)
    }

    @Test("an unavailable action explains itself")
    func unavailable() async {
        let registry = ModuleActionRegistry()
        registry.register(action("undo"), availability: { .unavailable(reason: "Nothing to undo") }) { .success() }
        #expect(await registry.run("undo") == .unavailable(reason: "Nothing to undo"))
    }

    @Test("the plain form of register still works and reports success")
    func legacyRegister() async {
        let registry = ModuleActionRegistry()
        var runs = 0
        registry.register(action("toggle")) { runs += 1 }
        #expect(await registry.run("toggle") == .success())
        #expect(runs == 1)
    }

    @Test("metadata needed by a palette and by the URL policy is carried by the action")
    func metadata() {
        let action = ModuleAction(
            id: "clipboard.clear", title: "Clear Clipboard History…", subtitle: "Deletes every item",
            symbolName: "trash", owner: .clipboard, category: .clipboard,
            keywords: ["erase", "delete"], isDestructive: true
        )
        #expect(action.isDestructive)
        #expect(!action.affectsPrivacy)
        #expect(action.category == .clipboard)
        #expect(action.keywords.contains("erase"))
    }

    @Test("a module's actions, handlers and availability checks disappear with it")
    func ownerRemoval() async {
        let registry = ModuleActionRegistry()
        registry.register(action("windows.left", owner: .windows), availability: { .available }) { .success() }
        registry.register(action("app.settings")) { .success() }
        registry.unregisterAll(ownedBy: .windows)
        #expect(registry.actions.map(\.id) == ["app.settings"])
        if case .unavailable = await registry.run("windows.left") {} else { Issue.record("expected unavailable") }
    }
}

@MainActor
@Suite("Keyboard focus arbitration")
struct KeyboardFocusArbiterTests {
    @Test("one surface holds the keyboard; acquiring makes the previous one yield first")
    func exclusive() {
        let arbiter = KeyboardFocusArbiter()
        var log: [String] = []
        arbiter.acquire(.clipboard) { log.append("clipboard yields") }
        #expect(arbiter.holder == .clipboard)

        arbiter.acquire(.command) { log.append("command yields") }
        #expect(log == ["clipboard yields"])
        #expect(arbiter.holder == .command)
        #expect(!arbiter.holds(.clipboard))
    }

    @Test("re-acquiring what you hold does not make you yield")
    func reacquire() {
        let arbiter = KeyboardFocusArbiter()
        var yields = 0
        arbiter.acquire(.command) { yields += 1 }
        arbiter.acquire(.command) { yields += 10 }
        #expect(yields == 0)
        arbiter.acquire(.island) {}
        #expect(yields == 10)
    }

    @Test("release only concerns the holder; a late release from a surface that yielded is harmless")
    func release() {
        let arbiter = KeyboardFocusArbiter()
        arbiter.acquire(.clipboard) {}
        arbiter.acquire(.command) {}
        arbiter.release(.clipboard)
        #expect(arbiter.holder == .command)
        arbiter.release(.command)
        #expect(arbiter.holder == nil)
    }

    @Test("a surface that releases itself while yielding does not disturb the newcomer")
    func releaseDuringYield() {
        let arbiter = KeyboardFocusArbiter()
        arbiter.acquire(.clipboard) { arbiter.release(.clipboard) }
        arbiter.acquire(.command) {}
        #expect(arbiter.holder == .command)
    }

    @Test("turning to another application makes the holder yield")
    func yieldCurrent() {
        let arbiter = KeyboardFocusArbiter()
        var yielded = false
        arbiter.acquire(.island) { yielded = true }
        arbiter.yieldCurrent()
        #expect(yielded)
        #expect(arbiter.holder == nil)
        arbiter.yieldCurrent()
    }

    @Test("a stopping module gives up the keyboard without being called back")
    func moduleStops() {
        let arbiter = KeyboardFocusArbiter()
        var calledBack = false
        arbiter.acquire(.command, owner: .command) { calledBack = true }
        arbiter.releaseAll(ownedBy: .clipboard)
        #expect(arbiter.holder == .command)
        arbiter.releaseAll(ownedBy: .command)
        #expect(arbiter.holder == nil)
        #expect(!calledBack)
    }
}

// MARK: - Wave 2: the contract changes agreed for the wiring of Command and Windows

@MainActor
@Suite("Catalog and contracts for Command and Windows")
struct Wave2ContractTests {
    @Test("Command exists, is on by default, and needs nothing from the user (D17)")
    func command() {
        let command = ModuleCatalog.command
        #expect(command.availability == .available)
        #expect(command.enabledByDefault)
        #expect(command.requiredPermissions.isEmpty && command.optionalPermissions.isEmpty)
        #expect(command.dependencies.isEmpty)
    }

    @Test("Windows exists, is off by default, and Accessibility is optional: a refusal never blocks it (D17, D19)")
    func windows() {
        let windows = ModuleCatalog.windows
        #expect(windows.availability == .available)
        #expect(!windows.enabledByDefault)
        #expect(windows.requiredPermissions.isEmpty, "a required permission would block the module's start")
        #expect(windows.optionalPermissions == [.accessibility])
        #expect(windows.dependencies.isEmpty)
    }

    @Test("Windows starts with Accessibility refused, and nothing else is blocked by that refusal")
    func refusalBlocksNothing() async {
        let permissions = FakePermissions()
        permissions.statuses[.accessibility] = .denied
        let manager = ModuleManager(preferences: InMemoryPreferences(), permissions: permissions, shortcuts: FakeShortcuts())
        for descriptor in ModuleCatalog.all {
            manager.register(descriptor) { FakeModule(probe: Probe()) }
        }
        await manager.startEnabledModules()
        await manager.setEnabled(.windows, true)
        await manager.setEnabled(.clipboard, true)
        for id in [ModuleID.island, .clipboard, .command, .windows] {
            #expect(manager.state(of: id) == .running, "\(id)")
        }
        await manager.stopAll()
    }

    @Test("no module is planned any more")
    func planned() {
        #expect(ModuleCatalog.all.allSatisfy { $0.availability == .available })
        #expect(ModuleCatalog.all.map(\.id) == [.island, .clipboard, .command, .windows, .monitor, .shelf, .creative])
    }

    @Test("a destructive action says whether it confirms itself; nothing does unless it says so")
    func confirmsItself() {
        let plain = ModuleAction(id: "shelf.clear", title: "Clear Shelf", symbolName: "trash", owner: .shelf, isDestructive: true)
        #expect(plain.isDestructive && !plain.confirmsItself, "by default the caller confirms")
        let own = ModuleAction(
            id: "clipboard.clear", title: "Clear", symbolName: "trash", owner: .clipboard,
            isDestructive: true, confirmsItself: true
        )
        #expect(own.confirmsItself)
        #expect(plain != ModuleAction(
            id: "shelf.clear", title: "Clear Shelf", symbolName: "trash", owner: .shelf,
            isDestructive: true, confirmsItself: true
        ), "the flag is part of the action's identity: registering it again replaces it")
        #expect(!ModuleAction(id: "island.toggle", title: "Toggle", symbolName: "circle", owner: .island).confirmsItself)
    }

    @Test("every category that exists has a heading, and an unknown one is headed by its own word")
    func categoryTitles() {
        #expect(ActionCategory.general.title == "MONO")
        #expect(ActionCategory.settings.title == "MONO Control")
        #expect(ActionCategory.island.title == "Island")
        #expect(ActionCategory.clipboard.title == "Clipboard")
        #expect(ActionCategory.windows.title == "Windows")
        #expect(ActionCategory.command.title == "Command")
        // The category the shell gives a module's on/off actions is the module's own.
        for descriptor in ModuleCatalog.all where descriptor.availability == .available {
            #expect(ActionCategory(rawValue: descriptor.id.rawValue).title == descriptor.title, "\(descriptor.id)")
        }
        #expect(ActionCategory(rawValue: "shelf").title == "Shelf")
        #expect(ActionCategory(rawValue: "").title == "")
    }

    @Test("Command and Windows have their own log categories, in MONO's subsystem")
    func logCategories() {
        // `Logger` exposes nothing to read back: this pins that the two
        // exist beside the others, which is what the modules compile against.
        _ = MonoLog.command
        _ = MonoLog.windows
        #expect(MonoLog.subsystem == "studio.sedra.mono")
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Testing
@testable import MonoShortcuts

@MainActor
final class FakeBackend: HotKeyBackend {
    var rejected: Set<KeyCombo> = []
    private(set) var live: [HotKeyToken: (combo: KeyCombo, handler: @MainActor () -> Void)] = [:]
    private var next: UInt32 = 1

    func register(_ combo: KeyCombo, handler: @escaping @MainActor () -> Void) -> HotKeyToken? {
        guard !rejected.contains(combo) else { return nil }
        let token = HotKeyToken(rawValue: next)
        next += 1
        live[token] = (combo, handler)
        return token
    }

    func unregister(_ token: HotKeyToken) { live[token] = nil }

    var liveCombos: Set<KeyCombo> { Set(live.values.map(\.combo)) }

    func press(_ combo: KeyCombo) {
        live.values.first { $0.combo == combo }?.handler()
    }
}

@MainActor
@Suite("Shortcuts")
struct ShortcutCenterTests {
    let backend = FakeBackend()
    let preferences = InMemoryPreferences()
    let comboI = KeyCombo(keyCode: 34, modifiers: [.control, .option])
    let comboO = KeyCombo(keyCode: 31, modifiers: [.control, .option])
    let comboK = KeyCombo(keyCode: 40, modifiers: [.command, .shift])

    func makeCenter() -> ShortcutCenter { ShortcutCenter(backend: backend, preferences: preferences) }

    func definition(_ id: String, _ combo: KeyCombo?, owner: ModuleID? = nil) -> ShortcutDefinition {
        ShortcutDefinition(id: ShortcutID(id), title: id, owner: owner, defaultCombo: combo)
    }

    @Test("registering binds the default combination and the handler fires")
    func registerAndFire() {
        let center = makeCenter()
        var fired = 0
        center.register(definition("toggle", comboI)) { fired += 1 }

        #expect(center.bindings.count == 1)
        #expect(center.bindings[0].status == .active)
        #expect(center.bindings[0].combo == comboI)
        #expect(!center.bindings[0].isCustomised)
        #expect(backend.liveCombos == [comboI])

        backend.press(comboI)
        #expect(fired == 1)
    }

    @Test("a custom combination replaces the default, persists, and survives relaunch")
    func customise() {
        let center = makeCenter()
        center.register(definition("toggle", comboI)) {}
        #expect(center.setCombo(comboK, for: ShortcutID("toggle")))

        #expect(backend.liveCombos == [comboK])
        #expect(center.bindings[0].isCustomised)

        let relaunchedBackend = FakeBackend()
        let relaunched = ShortcutCenter(backend: relaunchedBackend, preferences: preferences)
        relaunched.register(definition("toggle", comboI)) {}
        #expect(relaunched.bindings[0].combo == comboK)
        #expect(relaunchedBackend.liveCombos == [comboK])
    }

    @Test("clearing a shortcut leaves it unassigned, and that persists too")
    func clear() {
        let center = makeCenter()
        center.register(definition("toggle", comboI)) {}
        center.setCombo(nil, for: ShortcutID("toggle"))

        #expect(center.bindings[0].status == .unassigned)
        #expect(backend.live.isEmpty)

        let relaunched = makeCenter()
        relaunched.register(definition("toggle", comboI)) {}
        #expect(relaunched.bindings[0].combo == nil)
    }

    @Test("reset restores the default")
    func reset() {
        let center = makeCenter()
        center.register(definition("toggle", comboI)) {}
        center.setCombo(comboK, for: ShortcutID("toggle"))
        center.resetToDefault(ShortcutID("toggle"))

        #expect(center.bindings[0].combo == comboI)
        #expect(!center.bindings[0].isCustomised)
        #expect(backend.liveCombos == [comboI])
    }

    @Test("a combination without Control, Option or Command is refused")
    func invalidCombo() {
        let center = makeCenter()
        center.register(definition("toggle", comboI)) {}
        let typingKey = KeyCombo(keyCode: 0, modifiers: [.shift])

        #expect(!center.setCombo(typingKey, for: ShortcutID("toggle")))
        #expect(center.bindings[0].combo == comboI)
        #expect(!center.setCombo(comboK, for: ShortcutID("unknown")))
    }

    @Test("two actions cannot share a combination: the first keeps it, the second is flagged")
    func conflict() {
        let center = makeCenter()
        var first = 0, second = 0
        center.register(definition("one", comboI)) { first += 1 }
        center.register(definition("two", comboI)) { second += 1 }

        #expect(center.bindings[0].status == .active)
        #expect(center.bindings[1].status == .conflict(with: ShortcutID("one")))
        #expect(backend.live.count == 1)
        #expect(center.owner(of: comboI, excluding: ShortcutID("two")) == ShortcutID("one"))

        backend.press(comboI)
        #expect(first == 1 && second == 0)

        // Resolving the conflict activates the second action.
        center.setCombo(comboO, for: ShortcutID("two"))
        #expect(center.bindings[1].status == .active)
        #expect(backend.liveCombos == [comboI, comboO])
    }

    @Test("a combination the system refuses is reported, not silently dropped")
    func rejectedBySystem() {
        backend.rejected = [comboI]
        let center = makeCenter()
        center.register(definition("toggle", comboI)) {}
        #expect(center.bindings[0].status == .rejectedBySystem)
        #expect(backend.live.isEmpty)
    }

    @Test("stopping a module removes every shortcut it owns and nothing else")
    func unregisterByOwner() {
        let center = makeCenter()
        center.register(definition("app", comboO)) {}
        center.register(definition("island.a", comboI, owner: .island)) {}
        center.register(definition("island.b", comboK, owner: .island)) {}

        center.unregisterAll(ownedBy: .island)

        #expect(center.bindings.map(\.id.rawValue) == ["app"])
        #expect(backend.liveCombos == [comboO])
    }

    @Test("unregistering one shortcut releases its hot key")
    func unregister() {
        let center = makeCenter()
        center.register(definition("toggle", comboI)) {}
        center.unregister(ShortcutID("toggle"))
        #expect(center.bindings.isEmpty)
        #expect(backend.live.isEmpty)
    }

    @Test("suspending releases every hot key and resuming restores them")
    func suspend() {
        let center = makeCenter()
        center.register(definition("one", comboI)) {}
        center.register(definition("two", comboO)) {}

        center.setSuspended(true)
        #expect(backend.live.isEmpty)
        #expect(center.bindings.allSatisfy { $0.status == .active })

        center.setSuspended(false)
        #expect(backend.liveCombos == [comboI, comboO])
    }

    @Test("registering the same identifier twice keeps a single binding")
    func reregister() {
        let center = makeCenter()
        var calls = 0
        center.register(definition("toggle", comboI)) { calls += 1 }
        center.register(definition("toggle", comboI)) { calls += 10 }
        #expect(center.bindings.count == 1)
        #expect(backend.live.count == 1)
        backend.press(comboI)
        #expect(calls == 10)
    }
}

@Suite("Shortcut display")
struct KeyComboFormatterTests {
    @Test("modifiers are listed in the order macOS menus use")
    func modifierOrder() {
        #expect(KeyComboFormatter.modifierSymbols([.command, .shift, .option, .control]) == ["⌃", "⌥", "⇧", "⌘"])
        #expect(KeyComboFormatter.modifierSymbols([]).isEmpty)
    }

    @MainActor
    @Test("special keys have stable names and every key produces a label")
    func keyNames() {
        #expect(KeyComboFormatter.keyName(for: 49) == "Space")
        #expect(KeyComboFormatter.keyName(for: 36) == "↩")
        #expect(KeyComboFormatter.keyName(for: 122) == "F1")
        #expect(!KeyComboFormatter.keyName(for: 34).isEmpty)
        #expect(KeyComboFormatter.symbols(for: KeyCombo(keyCode: 49, modifiers: [.control, .option])) == ["⌃", "⌥", "Space"])
    }

    @Test("Carbon modifier flags are translated one to one")
    @MainActor
    func carbonModifiers() {
        #expect(CarbonHotKeyBackend.carbonModifiers([.command]) == 256)
        #expect(CarbonHotKeyBackend.carbonModifiers([.shift]) == 512)
        #expect(CarbonHotKeyBackend.carbonModifiers([.option]) == 2048)
        #expect(CarbonHotKeyBackend.carbonModifiers([.control]) == 4096)
        #expect(CarbonHotKeyBackend.carbonModifiers([.control, .option]) == 6144)
    }
}

@MainActor
@Suite("Shortcut arbitration")
struct ShortcutArbitrationTests {
    @Test("a higher priority action keeps a contested combination, whatever the registration order")
    func priorityWins() {
        let backend = FakeBackend()
        let center = ShortcutCenter(backend: backend, preferences: InMemoryPreferences())
        let combo = KeyCombo(keyCode: 9, modifiers: [.control, .option])
        var winner = ""
        center.register(ShortcutDefinition(id: ShortcutID("module"), title: "Module", owner: .clipboard, defaultCombo: combo)) { winner = "module" }
        center.register(ShortcutDefinition(id: ShortcutID("app"), title: "App", owner: nil, defaultCombo: combo, priority: 10)) { winner = "app" }

        #expect(center.bindings.map(\.id.rawValue) == ["module", "app"])
        #expect(center.bindings[0].status == .conflict(with: ShortcutID("app")))
        #expect(center.bindings[1].status == .active)
        backend.press(combo)
        #expect(winner == "app")
    }
}

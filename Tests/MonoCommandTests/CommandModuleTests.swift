// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Testing
@testable import MonoCommand

/// The module with fakes all around, started the way the manager starts it.
@MainActor
final class ModuleHarness {
    let preferences = InMemoryPreferences()
    let shortcuts = RecordingShortcuts()
    let actions = ModuleActionRegistry()
    let focus = KeyboardFocusArbiter()
    let scope = ModuleScope()
    let catalog = FakeApplicationCatalog(Fixtures.applications)
    let files = FakeFileSearch()
    let workspace = FakeWorkspace()
    let pasteboard = FakeCommandPasteboard()
    let panels = Recorder<FakeCommandPanel>()
    let settings: CommandSettings
    let handle: CommandHandle
    let module: CommandModule

    init() {
        settings = CommandSettings(store: preferences)
        handle = CommandHandle(settings: settings, preferences: preferences)
        let catalog = catalog, files = files, workspace = workspace, pasteboard = pasteboard, panels = panels
        module = CommandModule(handle: handle) {
            CommandEnvironment(
                applications: catalog, files: files, workspace: workspace, pasteboard: pasteboard,
                timings: CommandTimings(fileDebounce: .zero, slowSearchDelay: .seconds(30)),
                now: { Fixtures.now },
                makePanel: { _ in
                    let panel = FakeCommandPanel()
                    panels.record(panel)
                    return panel
                }
            )
        }
    }

    var context: ModuleContext {
        ModuleContext(
            moduleID: .command, preferences: preferences, permissions: FakePermissions(), shortcuts: shortcuts,
            events: ModuleEventBus(), activities: ActivityArbiter(), actions: actions, focus: focus, scope: scope
        )
    }

    func start() async throws {
        try await module.start(context: context)
        await settle()
    }

    var panel: FakeCommandPanel? { panels.values.last }
    var model: CommandPaletteModel? { module.service?.model }
}

@MainActor
@Suite("Module: lifecycle")
struct CommandModuleLifecycleTests {
    @Test("the default shortcut is ⌃⇧Space, and none of the combinations macOS keeps for itself")
    func defaultShortcut() throws {
        let definition = CommandModule.showShortcut
        let combo = try #require(definition.defaultCombo)
        #expect(combo == KeyCombo(keyCode: 49, modifiers: [.control, .shift]))
        #expect(combo.isValidGlobalShortcut)
        // Spotlight, Finder search, the emoji picker, the previous and next
        // input source, and the non-breaking space of a French keyboard.
        #expect(CommandModule.systemSpaceCombos.count == 6)
        #expect(!CommandModule.systemSpaceCombos.contains(combo))
        #expect(CommandModule.systemSpaceCombos.contains(KeyCombo(keyCode: 49, modifiers: [.control, .option])))
        #expect(CommandModule.systemSpaceCombos.contains(KeyCombo(keyCode: 49, modifiers: [.command])))
        #expect(definition.owner == .command)
        #expect(definition.id == .showCommandPalette)
    }

    @Test("starting registers the shortcut and the actions, and lists the applications once")
    func start() async throws {
        let harness = ModuleHarness()
        #expect(!harness.handle.isRunning)
        try await harness.start()
        #expect(harness.handle.isRunning)
        #expect(harness.shortcuts.registered.keys.map(\.rawValue) == ["command.show"])
        #expect(Set(harness.actions.actions.map(\.id)) == ["command.show", "command.toggle"])
        #expect(harness.actions.actions.allSatisfy { $0.owner == .command })
        #expect(harness.catalog.forcedRefreshCount == 1)
        // No window until the palette is asked for.
        #expect(harness.panels.values.isEmpty)
        #expect(harness.focus.holder == nil)
    }

    @Test("the shortcut toggles the palette, which takes and gives back the keyboard")
    func toggle() async throws {
        let harness = ModuleHarness()
        try await harness.start()
        harness.shortcuts.press(.showCommandPalette)
        #expect(harness.panel?.isVisible == true)
        #expect(harness.handle.isPaletteVisible)
        #expect(harness.focus.holder == .command)
        #expect(harness.model?.isPresented == true)

        harness.shortcuts.press(.showCommandPalette)
        #expect(harness.panel?.isVisible == false)
        #expect(!harness.handle.isPaletteVisible)
        #expect(harness.focus.holder == nil)
        #expect(harness.model?.isPresented == false)
        // One window, reused.
        harness.handle.show()
        harness.handle.show()
        #expect(harness.panels.values.count == 1)
        #expect(harness.panel?.showCount == 2)
        harness.handle.hide()
        #expect(harness.panel?.isVisible == false)
    }

    @Test("the registered actions show and toggle the palette")
    func ownActions() async throws {
        let harness = ModuleHarness()
        try await harness.start()
        #expect(await harness.actions.run("command.show") == .success())
        #expect(harness.handle.isPaletteVisible)
        #expect(await harness.actions.run("command.toggle") == .success())
        #expect(!harness.handle.isPaletteVisible)
    }

    @Test("stopping removes the shortcut and the actions and leaves nothing alive")
    func stop() async throws {
        let harness = ModuleHarness()
        try await harness.start()
        harness.files.immediate = nil
        harness.handle.show()
        harness.model?.query = "invoice"
        await settle()
        #expect(harness.files.activeSearchCount == 1)
        let service = try #require(harness.module.service)
        let model = service.model
        let staleHandler = try #require(harness.shortcuts.handlers[.showCommandPalette])

        await harness.module.stop()
        await settle()
        #expect(harness.shortcuts.registered.isEmpty)
        #expect(harness.actions.actions.isEmpty)
        #expect(!harness.handle.isRunning)
        #expect(!harness.handle.isPaletteVisible)
        #expect(harness.panel?.isVisible == false)
        #expect(harness.focus.holder == nil)
        #expect(harness.files.activeSearchCount == 0)
        #expect(service.isQuiet)
        #expect(service.isStopped)
        #expect(!model.isBusy)
        #expect(!model.isPresented)
        #expect(model.sections.isEmpty)
        #expect(model.onClose == nil)
        #expect(harness.catalog.resetCount == 1)
        #expect(harness.module.service == nil)

        // A shortcut press that was already on its way does nothing.
        staleHandler()
        harness.handle.show()
        harness.handle.toggle()
        #expect(harness.panel?.isVisible == false)
        #expect(harness.focus.holder == nil)
        // Idempotent.
        await harness.module.stop()
    }

    @Test("the module's scope closes everything even if stop is skipped")
    func scopeCancellation() async throws {
        let harness = ModuleHarness()
        try await harness.start()
        harness.handle.show()
        let service = try #require(harness.module.service)
        harness.scope.cancelAll()
        #expect(service.isStopped)
        #expect(service.isQuiet)
        #expect(harness.panel?.isVisible == false)
        #expect(harness.focus.holder == nil)
        #expect(!harness.handle.isRunning)
    }

    @Test("suspending closes the palette, cancels searches and ignores the shortcut until resumed")
    func suspendAndResume() async throws {
        let harness = ModuleHarness()
        try await harness.start()
        harness.files.immediate = nil
        harness.handle.show()
        harness.model?.query = "invoice"
        await settle()
        let service = try #require(harness.module.service)
        #expect(!service.isQuiet)

        await harness.module.suspend()
        await settle()
        #expect(service.isQuiet)
        #expect(service.isSuspended)
        #expect(harness.panel?.isVisible == false)
        #expect(harness.focus.holder == nil)
        #expect(harness.files.activeSearchCount == 0)
        #expect(harness.catalog.resetCount == 1)
        #expect(!harness.handle.isPaletteVisible)
        // Still the running module: the shortcut and the actions stay registered.
        #expect(harness.handle.isRunning)
        #expect(harness.shortcuts.registered.count == 1)

        harness.shortcuts.press(.showCommandPalette)
        #expect(harness.panel?.isVisible == false)
        #expect(harness.focus.holder == nil)
        await harness.module.suspend()

        let refreshes = harness.catalog.forcedRefreshCount
        await harness.module.resume()
        await settle()
        #expect(harness.catalog.forcedRefreshCount == refreshes + 1)
        harness.shortcuts.press(.showCommandPalette)
        #expect(harness.panel?.isVisible == true)
        #expect(harness.focus.holder == .command)
    }

    @Test("through the module manager: disabling leaves no instance, shortcut, action or keyboard hold")
    func throughManager() async throws {
        let harness = ModuleHarness()
        let manager = ModuleManager(
            preferences: harness.preferences, permissions: FakePermissions(), shortcuts: harness.shortcuts,
            actions: harness.actions, focus: harness.focus
        )
        let descriptor = ModuleDescriptor(
            id: .command, title: "Command", summary: "", symbolName: "command", availability: .available
        )
        let module = harness.module
        manager.register(descriptor) { module }
        await manager.setEnabled(.command, true)
        await settle()
        #expect(manager.state(of: .command) == .running)
        harness.handle.show()
        #expect(harness.focus.holder == .command)

        await manager.suspendAll()
        #expect(manager.state(of: .command) == .suspended)
        #expect(harness.focus.holder == nil)
        #expect(harness.panel?.isVisible == false)
        await manager.resumeAll()
        harness.handle.show()

        await manager.setEnabled(.command, false)
        await settle()
        #expect(manager.state(of: .command) == .disabled)
        #expect(!manager.hasLiveInstance(.command))
        #expect(harness.shortcuts.registered.isEmpty)
        #expect(harness.actions.actions.isEmpty)
        #expect(harness.focus.holder == nil)
        #expect(harness.panel?.isVisible == false)
        #expect(!harness.handle.isRunning)
        #expect(harness.files.activeSearchCount == 0)
    }

    @Test("the list of applications is checked again at each opening, without forcing")
    func refreshOnShow() async throws {
        let harness = ModuleHarness()
        try await harness.start()
        let before = harness.catalog.refreshCount
        harness.catalog.pending = Fixtures.applications + [Fixtures.application("Newly Installed")]
        harness.handle.show()
        harness.model?.query = "newly"
        await settle()
        #expect(harness.catalog.refreshCount == before + 1)
        #expect(harness.catalog.forcedRefreshCount == 1)
        #expect(harness.model?.results.map(\.title) == ["Newly Installed"])
        #expect(harness.handle.diagnostics.applicationCount == Fixtures.applications.count + 1)
    }

    @Test("an opening that fails brings the palette back with the reason")
    func openFailure() async throws {
        let harness = ModuleHarness()
        try await harness.start()
        harness.workspace.opens = false
        harness.handle.show()
        harness.model?.query = "saf"
        harness.model?.handle(.activate)
        #expect(!harness.handle.isPaletteVisible)
        await settle()
        #expect(harness.handle.isPaletteVisible)
        #expect(harness.model?.level == .notice)
        #expect(harness.model?.notice?.title == "Safari")
    }
}

@MainActor
@Suite("Module: keyboard focus")
struct CommandFocusTests {
    @Test("another MONO surface taking the keyboard closes the palette")
    func yields() async throws {
        let harness = ModuleHarness()
        try await harness.start()
        harness.handle.show()
        let clipboardYields = Counter()
        harness.focus.acquire(.clipboard, owner: .clipboard) { clipboardYields.value += 1 }
        #expect(!harness.handle.isPaletteVisible)
        #expect(harness.panel?.isVisible == false)
        // The newcomer keeps the keyboard: closing did not release it.
        #expect(harness.focus.holder == .clipboard)
        #expect(clipboardYields.value == 0)
        // And the application in front is left alone.
        #expect(harness.workspace.activated.isEmpty)
    }

    @Test("opening the palette makes the surface that had the keyboard yield")
    func takes() async throws {
        let harness = ModuleHarness()
        try await harness.start()
        let clipboardYields = Counter()
        harness.focus.acquire(.clipboard, owner: .clipboard) { clipboardYields.value += 1 }
        harness.handle.show()
        #expect(clipboardYields.value == 1)
        #expect(harness.focus.holder == .command)
        harness.handle.hide()
        #expect(harness.focus.holder == nil)
    }

    @Test("a command that opens another MONO surface ends with that surface holding the keyboard")
    func commandOpensSurface() async throws {
        let harness = ModuleHarness()
        try await harness.start()
        let focus = harness.focus
        harness.actions.register(action("clipboard.showHistory", "Show Clipboard History", owner: .clipboard)) {
            focus.acquire(.clipboard, owner: .clipboard) {}
        }
        harness.handle.show()
        harness.model?.query = "clipboard"
        harness.model?.handle(.activate)
        await settle()
        #expect(!harness.handle.isPaletteVisible)
        #expect(harness.focus.holder == .clipboard)
        #expect(harness.workspace.activated.isEmpty)
        #expect(harness.handle.usage.record(for: "action:clipboard.showHistory")?.count == 1)
    }

    @Test("the user turning to another application closes the palette")
    func yieldCurrent() async throws {
        let harness = ModuleHarness()
        try await harness.start()
        harness.handle.show()
        harness.focus.yieldCurrent()
        #expect(!harness.handle.isPaletteVisible)
        #expect(harness.focus.holder == nil)
    }

    @Test("the window losing the keyboard closes the palette and releases the hold")
    func lostFocus() async throws {
        let harness = ModuleHarness()
        try await harness.start()
        harness.handle.show()
        harness.model?.close(.lostFocus)
        #expect(!harness.handle.isPaletteVisible)
        #expect(harness.focus.holder == nil)
        #expect(harness.workspace.activated.isEmpty)
    }

    @Test("when the application in front has not changed, nothing is activated")
    func nothingToRestore() async throws {
        let harness = ModuleHarness()
        try await harness.start()
        harness.handle.show()
        #expect(harness.module.service?.previousApplication == harness.workspace.frontmost)
        harness.model?.handle(.escape)
        #expect(harness.workspace.activated.isEmpty)
        #expect(harness.module.service?.previousApplication == nil)
    }

    @Test("when MONO ended up in front, Escape hands the keyboard back to where the user was")
    func restores() async throws {
        let harness = ModuleHarness()
        try await harness.start()
        let editor = try #require(harness.workspace.frontmost)
        harness.handle.show()
        harness.workspace.frontmost = CommandAppReference(processIdentifier: harness.workspace.ownProcessIdentifier, bundleIdentifier: "studio.sedra.mono")
        harness.model?.handle(.escape)
        #expect(harness.workspace.activated == [editor])
    }

    @Test("launching something never hands the keyboard back")
    func launchDoesNotRestore() async throws {
        let harness = ModuleHarness()
        try await harness.start()
        harness.handle.show()
        harness.workspace.frontmost = CommandAppReference(processIdentifier: harness.workspace.ownProcessIdentifier, bundleIdentifier: "studio.sedra.mono")
        harness.model?.query = "saf"
        harness.model?.handle(.activate)
        await settle()
        #expect(harness.workspace.openedApplications == ["/Applications/Safari.app"])
        #expect(harness.workspace.activated.isEmpty)
    }

    @Test("the policy, case by case")
    func policy() {
        let own: Int32 = 1
        let editor = CommandAppReference(processIdentifier: 2, bundleIdentifier: "editor")
        let other = CommandAppReference(processIdentifier: 3, bundleIdentifier: "other")
        let mono = CommandAppReference(processIdentifier: own, bundleIdentifier: "mono")
        func decide(_ reason: CommandCloseReason, remembered: CommandAppReference?, frontmost: CommandAppReference?) -> CommandAppReference? {
            CommandFocusPolicy.applicationToReactivate(
                reason: reason, remembered: remembered, frontmost: frontmost, ownProcessIdentifier: own
            )
        }
        // MONO in front after a plain dismissal or a copy: hand back.
        for reason in [CommandCloseReason.escape, .toggled, .completedInPlace] {
            #expect(decide(reason, remembered: editor, frontmost: mono) == editor)
        }
        // The user is still where they were: macOS gives the key window back by itself.
        #expect(decide(.escape, remembered: editor, frontmost: editor) == nil)
        // The user went elsewhere: not Command's business.
        #expect(decide(.escape, remembered: editor, frontmost: other) == nil)
        // Opened from one of MONO's own windows.
        #expect(decide(.escape, remembered: mono, frontmost: mono) == nil)
        #expect(decide(.escape, remembered: nil, frontmost: mono) == nil)
        #expect(decide(.escape, remembered: editor, frontmost: nil) == nil)
        // Whatever the state, these never hand back.
        for reason in [CommandCloseReason.lostFocus, .yielded, .handedOff, .stopped] {
            #expect(decide(reason, remembered: editor, frontmost: mono) == nil)
        }
    }
}

@MainActor
@Suite("Module: diagnostics and measurements")
struct CommandDiagnosticsTests {
    @Test("opening and searching are timed")
    func timings() async throws {
        let harness = ModuleHarness()
        try await harness.start()
        #expect(harness.handle.diagnostics.showCount == 0)
        harness.handle.show()
        let afterShow = harness.handle.diagnostics
        #expect(afterShow.showCount == 1)
        #expect(afterShow.lastShowMilliseconds != nil)
        // Preparing the palette is itself one search (the empty one).
        #expect(afterShow.searchCount == 1)
        harness.model?.query = "s"
        harness.model?.query = "sa"
        harness.model?.query = "invoice"
        await settle()
        let diagnostics = harness.handle.diagnostics
        #expect(diagnostics.searchCount == 4)
        #expect(diagnostics.fileSearchCount == 1)
        #expect(diagnostics.lastFileSearchMilliseconds != nil)
        #expect((diagnostics.slowestSearchMilliseconds ?? 0) >= (diagnostics.lastSearchMilliseconds ?? 1))
        #expect(diagnostics.meanSearchMilliseconds != nil)
        harness.handle.resetDiagnostics()
        #expect(harness.handle.diagnostics == CommandDiagnostics())
    }

    @Test("a measurement runs queries as if typed and activates nothing")
    func measure() async throws {
        let harness = ModuleHarness()
        try await harness.start()
        let runs = Counter()
        harness.actions.register(action("island.toggle", "Toggle Island")) { runs.value += 1 }
        let measurement = try #require(await harness.handle.measure(queries: ["s", "sa", "saf", "toggle", "2+2", "zzzz"]))
        #expect(measurement.searchMilliseconds.count == 6)
        // "s" starts Safari, Studio and Système.
        #expect(measurement.resultCounts == [3, 1, 1, 1, 1, 0])
        #expect(measurement.applicationCount == Fixtures.applications.count)
        #expect(measurement.showMilliseconds >= 0)
        #expect(!harness.handle.isPaletteVisible)
        #expect(harness.workspace.isUntouched)
        #expect(harness.pasteboard.writes.isEmpty)
        #expect(runs.value == 0)
        #expect(harness.handle.usage.recentCount == 0)
    }

    @Test("no measurement while the module is off")
    func measureWhileOff() async {
        let harness = ModuleHarness()
        #expect(await harness.handle.measure(queries: ["a"]) == nil)
        harness.handle.show()
        harness.handle.toggle()
        #expect(harness.panels.values.isEmpty)
    }

    @Test("ranking a realistic catalogue costs a few milliseconds, not a frame")
    nonisolated func rankingCost() {
        let names = (0..<300).map { "Application \($0) \(["Studio", "Notes", "Player", "Editor", "Tools"][$0 % 5]) Pro" }
        let candidates = names.enumerated().map {
            CommandCandidate(id: "app:\($0.offset)", title: $0.element, alternateTitles: ["Alt \($0.offset)"])
        }
        let queries = ["a", "ap", "app", "stu", "nts", "plyr", "editor pro", "zzz", "application 12", "asp"]
        let clock = ContinuousClock()
        // The best of twenty passes over the ten queries: what the code
        // costs, not what the other test groups were doing meanwhile.
        let best = (0..<20).map { _ in
            clock.measure { for query in queries { _ = CommandRanker.rank(query: query, candidates: candidates, limit: 9) } }
        }.min() ?? .zero
        // An unoptimised build on a machine that is busy with other builds
        // (an optimised one takes 0.4 ms): generous, but it catches an
        // accidental blow-up. This was 26 ms when texts were compared as
        // `Character`s.
        #if arch(arm64)
        let limit = Duration.milliseconds(20)
        #else
        let limit = Duration.milliseconds(150) // GitHub's Intel machines: 40 ms.
        #endif
        #expect(best / queries.count < limit)
    }
}

@MainActor
@Suite("Handle: usage from the settings pane")
struct CommandHandleUsageTests {
    @Test("clearing works while the module is off; switching recents off forgets them and keeps the pins")
    func clearing() {
        let preferences = InMemoryPreferences()
        let handle = CommandHandle(settings: CommandSettings(store: preferences), preferences: preferences)
        handle.usage.recordUse(of: "app:com.apple.Safari", at: Fixtures.now)
        handle.usage.setFavourite("app:com.apple.Notes", true)
        handle.setKeepsRecents(false)
        #expect(!handle.settings.keepsRecents)
        #expect(handle.usage.recentCount == 0)
        #expect(handle.usage.favourites == ["app:com.apple.Notes"])
        handle.clearUsage()
        #expect(handle.usage.favourites.isEmpty)
        #expect(preferences.data(forKey: "command.usage") == nil)
        handle.setKeepsRecents(true)
        #expect(handle.settings.keepsRecents)
    }
}

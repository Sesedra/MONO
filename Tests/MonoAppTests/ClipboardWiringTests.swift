// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoClipboard
import MonoCore
import MonoIsland
import Testing
@testable import MonoApp

// Doubles for the Clipboard environment: no real pasteboard, no real timer,
// no window.

@MainActor
final class StubPasteboard: PasteboardAccessing {
    var changeCount = 1
    var access: PasteboardAccess { .allowed }
    var text: String?

    func types() -> [String] { text == nil ? [] : ["public.utf8-plain-text"] }
    func string(forType type: String) -> String? { text }
    func data(forType type: String) -> Data? { nil }
    func fileURLs() -> [URL] { [] }
    func write(_ content: ClipboardContent) -> Int {
        changeCount += 1
        return changeCount
    }

    func copy(_ value: String) {
        text = value
        changeCount += 1
    }
}

@MainActor
final class StubTimer: ClipboardScheduledTimer {
    private(set) var isCancelled = false
    func cancel() { isCancelled = true }
}

@MainActor
final class StubScheduler: ClipboardScheduling {
    private(set) var timers: [(timer: StubTimer, handler: @MainActor () -> Void)] = []

    func schedule(
        every interval: TimeInterval, leeway: TimeInterval, repeats: Bool,
        handler: @escaping @MainActor () -> Void
    ) -> any ClipboardScheduledTimer {
        let timer = StubTimer()
        timers.append((timer, handler))
        return timer
    }

    var liveTimerCount: Int { timers.filter { !$0.timer.isCancelled }.count }

    /// Simulates the poll timer firing.
    func fire() {
        for entry in timers where !entry.timer.isCancelled { entry.handler() }
    }
}

@MainActor
final class StubPanel: ClipboardPanelPresenting {
    var isVisible = false
    func show() { isVisible = true }
    func hide() { isVisible = false }
}

@MainActor
@Suite("Clipboard wiring")
struct ClipboardWiringTests {
    let harness = Harness()
    let pasteboard = StubPasteboard()
    let scheduler = StubScheduler()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("mono-app-tests-\(UUID().uuidString)")

    func makeServices() -> AppServices {
        let pasteboard = pasteboard, scheduler = scheduler
        return AppServices(
            info: AppInfo(),
            preferences: harness.preferences,
            permissionProbe: StubProbe(),
            hotKeyBackend: harness.backend,
            loginItem: harness.loginItem,
            islandEnvironment: {
                IslandEnvironment(
                    screens: { [ScreenDescriptor(
                        id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                        visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 876), isPrimary: true
                    )] },
                    power: StubPower(), sampler: SystemSampler(),
                    presentsPanel: false, observesSystemEvents: false
                )
            },
            clipboardDirectory: directory,
            clipboardEnvironment: {
                ClipboardEnvironment(
                    pasteboard: pasteboard, scheduler: scheduler,
                    frontmostApp: { nil }, secondsSinceUserInput: { 0 },
                    makePanel: { _ in StubPanel() }, confirmClear: { true }
                )
            },
            permissionRequester: WiringRequester(),
            openPermissionSettings: { _ in },
            commandEnvironment: { InertEnvironments.command() },
            windowsEnvironment: { InertEnvironments.windows() }
        )
    }

    func wait(_ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<400 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    @Test("Clipboard is off by default: nothing runs, nothing is on the Island, no folder is created")
    func offByDefault() async {
        defer { try? FileManager.default.removeItem(at: directory) }
        let services = makeServices()
        await services.modules.startEnabledModules()

        #expect(services.modules.state(of: .clipboard) == .disabled)
        #expect(!services.clipboard.isRunning)
        #expect(scheduler.liveTimerCount == 0)
        #expect(services.island.widgets.widget(.clipboard) == nil)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(!services.shortcuts.bindings.contains { $0.id == .showClipboardHistory })
    }

    @Test("turning Clipboard on starts capture, adds its shortcut, actions and Island widget; turning it off removes all of them")
    func onAndOff() async {
        defer { try? FileManager.default.removeItem(at: directory) }
        let services = makeServices()
        await services.modules.startEnabledModules()

        await services.modules.setEnabled(.clipboard, true)
        #expect(services.modules.state(of: .clipboard) == .running)
        #expect(services.clipboard.isRunning)
        #expect(scheduler.liveTimerCount > 0)
        #expect(services.shortcuts.bindings.contains { $0.id == .showClipboardHistory && $0.status == .active })
        #expect(services.modules.actions.actions.contains { $0.id == ClipboardModule.ActionID.showHistory })
        #expect(await wait { services.island.widgets.widget(.clipboard) != nil })

        await services.modules.setEnabled(.clipboard, false)
        #expect(!services.clipboard.isRunning)
        #expect(scheduler.liveTimerCount == 0)
        #expect(!services.shortcuts.bindings.contains { $0.id == .showClipboardHistory })
        #expect(!services.modules.actions.actions.contains { $0.owner == .clipboard })
        #expect(await wait { services.island.widgets.widget(.clipboard) == nil })
    }

    @Test("a copy reaches the history and the Island widget, without its text unless previews are allowed")
    func captureReachesIsland() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let services = makeServices()
        await services.modules.startEnabledModules()
        await services.modules.setEnabled(.clipboard, true)

        var events: [ClipboardDidCaptureEvent] = []
        services.modules.events.subscribe(ClipboardDidCaptureEvent.self) { events.append($0) }

        pasteboard.copy("Rendez-vous jeudi 14 h")
        scheduler.fire()
        #expect(await wait { services.clipboard.itemCount == 1 })

        #expect(events.count == 1)
        #expect(events.first?.kind == .text)
        let latest = try #require(services.clipboard.latest)
        #expect(latest.kind == .text)
        #expect(latest.preview == nil)

        let widget = try #require(services.island.widgets.widget(.clipboard))
        #expect(widget.availability == .available)

        // The copy announces itself on the Island as an activity with no content.
        let activity = services.modules.activities.current
        #expect(activity?.kind == .clipboard)
        #expect(activity?.value == nil)
        #expect(activity?.title.contains("Rendez-vous") == false)
    }

    @Test("module actions are reachable by identifier")
    func actions() async {
        defer { try? FileManager.default.removeItem(at: directory) }
        let services = makeServices()
        await services.modules.startEnabledModules()
        await services.modules.setEnabled(.clipboard, true)

        // Awaited since iteration 03: every action answers with a result.
        #expect(await services.modules.actions.run(IslandModule.ActionID.toggle).isSuccess)
        #expect(services.island.state.isOpen)
        #expect(await services.modules.actions.run(ClipboardModule.ActionID.togglePause).isSuccess)
        #expect(services.clipboard.isPaused)
        #expect(await services.modules.actions.run("command.run") == .unavailable(reason: "This action is not available"))
        #expect(!services.modules.actions.perform("command.run"))
    }

    @Test("system sleep suspends every running module and wake resumes them")
    func sleepAndWake() async {
        defer { try? FileManager.default.removeItem(at: directory) }
        let services = makeServices()
        await services.modules.startEnabledModules()
        await services.modules.setEnabled(.clipboard, true)
        #expect(scheduler.liveTimerCount > 0)

        await services.modules.suspendAll()
        #expect(services.modules.state(of: .clipboard) == .suspended)
        #expect(services.modules.state(of: .island) == .suspended)
        #expect(scheduler.liveTimerCount == 0)

        await services.modules.resumeAll()
        #expect(services.modules.state(of: .clipboard) == .running)
        #expect(scheduler.liveTimerCount > 0)
    }

    @Test("the Island offers Calendar and Now Playing without asking for anything")
    func builtInWidgets() {
        let services = makeServices()
        let ids = Set(services.island.widgets.widgets.map(\.id))
        #expect(ids.isSuperset(of: [.battery, .system, .calendar, .nowPlaying]))
        // Calendar access was never granted in this test: the widget is locked.
        if case .locked = services.island.widgets.widget(.calendar)?.availability {} else {
            Issue.record("Calendar should be locked until access is granted")
        }
    }
}

@MainActor
@Suite("Escape key")
struct EscapeKeyMonitorTests {
    @Test("Escape is held only between activate and deactivate")
    func lifetime() {
        let backend = StubBackend()
        let monitor = EscapeKeyMonitor(backend: backend)
        #expect(backend.live.isEmpty)

        monitor.activate {}
        #expect(monitor.isActive)
        #expect(backend.live.count == 1)
        #expect(backend.live.values.first?.keyCode == 53)
        #expect(backend.live.values.first?.modifiers.isEmpty == true)

        monitor.activate {}
        #expect(backend.live.count == 1)

        monitor.deactivate()
        monitor.deactivate()
        #expect(backend.live.isEmpty)
        #expect(!monitor.isActive)
    }
}

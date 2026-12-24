// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import MonoMetrics
@testable import MonoMonitor

@MainActor
final class FakeSource: MetricsSource {
    var ticks: [ProcessorTicks] = [.init(busy: 0, idle: 0), .init(busy: 0, idle: 0)]
    var used: UInt64? = 14_066_000_000
    var disks = [VolumeReading(id: "/", name: "Startup", available: 393_000_000_000, total: 494_000_000_000, isStartup: true)]
    var counters = [InterfaceCounters(name: "en0", received: 0, sent: 0)]
    var primary: String? = "en0"
    var battery: PowerReading? = PowerReading(hasBattery: true, level: 0.61, isPluggedIn: false, minutesToEmpty: 215)
    private(set) var reads = 0
    private(set) var pressure: (@MainActor (MemoryPressure) -> Void)?

    func processorTicks() -> [ProcessorTicks] { reads += 1; return ticks }
    func memory() -> (used: UInt64, total: UInt64)? { reads += 1; return used.map { ($0, 17_179_869_184) } }
    func volumes() -> [VolumeReading] { reads += 1; return disks }
    func interfaces() -> [InterfaceCounters] { reads += 1; return counters }
    func startPressure(_ handler: @escaping @MainActor (MemoryPressure) -> Void) { pressure = handler }
    func stopPressure() { pressure = nil }
    func interfaceInfo() -> [String: NetworkInterfaceInfo] { ["en0": .init(displayName: "Wi-Fi", kind: .wifi)] }
    func primaryInterface() -> String? { primary }
    func power() -> PowerReading? { battery }
}

@MainActor
final class FakePanel: MonitorPanelPresenting {
    var isVisible = false
    var onResignKey: (@MainActor () -> Void)?
    var onBecomeKey: (@MainActor () -> Void)?
    var onVisibilityChange: (@MainActor (Bool) -> Void)?
    private(set) var model: MonitorPanelModel?
    private(set) var dismissals: [Bool] = []

    func show(_ model: MonitorPanelModel) {
        self.model = model
        isVisible = true
    }

    func hide(isDismissal: Bool) {
        isVisible = false
        dismissals.append(isDismissal)
    }
}

@MainActor
final class FakeMenuBar: MonitorMenuBarPresenting {
    var onClick: (@MainActor () -> Void)?
    var onDisplaySleep: (@MainActor (Bool) -> Void)?
    private(set) var shown: [MonitorMetric]?
    func show(_ metrics: [MonitorMetric]) { shown = metrics }
    func hide() { shown = nil }
}

@MainActor
private final class NoPermissions: PermissionProviding {
    func status(of kind: PermissionKind) -> PermissionStatus { .notGranted }
    func currentStatus(of kind: PermissionKind) -> PermissionStatus { .notGranted }
    func request(_ kind: PermissionKind) async -> PermissionStatus { .notGranted }
}

@MainActor
final class FakeShortcuts: ShortcutRegistering {
    var handlers: [ShortcutID: @MainActor () -> Void] = [:]
    func register(_ definition: ShortcutDefinition, handler: @escaping @MainActor () -> Void) { handlers[definition.id] = handler }
    func unregister(_ id: ShortcutID) { handlers[id] = nil }
    func unregisterAll(ownedBy owner: ModuleID) { handlers = [:] }
}

/// A Monitor with a scripted source, a clock that is moved by hand and
/// surfaces that only record.
@MainActor
final class Rig {
    let source = FakeSource()
    var time: Duration = .zero
    private(set) var metrics: MetricsService!
    let settings: MonitorSettings
    let handle: MonitorHandle
    let actions = ModuleActionRegistry()
    let shortcuts = FakeShortcuts()
    let focus = KeyboardFocusArbiter()
    let scope = ModuleScope()
    private(set) var panels: [FakePanel] = []
    private(set) var menuBar: FakeMenuBar?
    private(set) var module: MonitorModule!

    init(store: InMemoryPreferences = InMemoryPreferences()) {
        settings = MonitorSettings(store: store)
        handle = MonitorHandle(settings: settings)
        metrics = MetricsService(source: source, now: { [unowned self] in time }, runsTimer: false)
        module = MonitorModule(settings: settings, handle: handle, metrics: metrics) { [unowned self] in
            MonitorEnvironment(
                makePanel: { let panel = FakePanel(); self.panels.append(panel); return panel },
                makeMenuBar: { _ in let bar = FakeMenuBar(); self.menuBar = bar; return bar }
            )
        }
    }

    var panel: FakePanel? { panels.last }
    var model: MonitorPanelModel? { module.service?.model }

    func start() async throws {
        try await module.start(context: ModuleContext(
            moduleID: .monitor, preferences: InMemoryPreferences(), permissions: NoPermissions(), shortcuts: shortcuts,
            events: ModuleEventBus(), activities: ActivityArbiter(), actions: actions, focus: focus, scope: scope
        ))
    }

    func advance(_ seconds: Int = 2) {
        time += .seconds(seconds)
        metrics.sampleDue()
    }
}

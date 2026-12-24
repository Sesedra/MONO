// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import MonoMetrics
import Observation

/// The app shell's window onto Monitor: observable status plus commands. It
/// outlives the module instance, which only exists while Monitor runs.
@MainActor
@Observable
public final class MonitorHandle {
    @ObservationIgnored public let settings: MonitorSettings
    @ObservationIgnored private weak var service: MonitorService?

    public private(set) var isRunning = false
    public private(set) var isPanelVisible = false

    /// Set by the app shell: shows Monitor in MONO Control.
    @ObservationIgnored public var openSettings: (@MainActor () -> Void)?

    public init(settings: MonitorSettings) { self.settings = settings }

    /// Opens the panel, or closes it.
    @discardableResult
    public func toggle() -> ActionResult { run { $0.toggle() } }

    /// Opens the panel on a metric's detail, or on the tiles.
    @discardableResult
    public func show(_ metric: MonitorMetric? = nil) -> ActionResult { run { $0.show(metric) } }

    public func close() { service?.close(isDismissal: false) }

    private func run(_ command: (MonitorService) -> Void) -> ActionResult {
        guard let service else { return .unavailable(reason: "Monitor is off") }
        command(service)
        return .success()
    }

    // MARK: Module side

    func attach(_ service: MonitorService) {
        self.service = service
        isRunning = true
    }

    func detach() {
        service = nil
        isRunning = false
        isPanelVisible = false
    }

    func update(isPanelVisible: Bool) {
        if self.isPanelVisible != isPanelVisible { self.isPanelVisible = isPanelVisible }
    }
}

public extension ShortcutID {
    static let toggleMonitor = ShortcutID("monitor.toggle")
}

/// Monitor as a MONO module. Starting it registers its actions and its
/// shortcut, and shows the menu bar figures if the user chose some. With no
/// panel and no menu bar figure, nothing is read and no timer runs.
@MainActor
public final class MonitorModule: MonoModule {
    /// ⌃⌥M. Key code 46 is `kVK_ANSI_M`.
    public static let toggleShortcut = ShortcutDefinition(
        id: .toggleMonitor, title: "Show or Hide Monitor", owner: .monitor,
        defaultCombo: KeyCombo(keyCode: 46, modifiers: [.control, .option])
    )

    public static let toggleActionID = "monitor.toggle"
    /// The metrics with an action of their own.
    static let directMetrics: [MonitorMetric] = [.cpu, .memory, .network, .storage]
    public static func actionID(_ metric: MonitorMetric) -> String { "monitor.\(metric.rawValue)" }

    private let settings: MonitorSettings
    private let handle: MonitorHandle
    private let metrics: MetricsService
    private let environment: @MainActor () -> MonitorEnvironment
    /// Internal so tests can inspect it.
    private(set) var service: MonitorService?
    private var shortcuts: (any ShortcutRegistering)?
    private var actions: ModuleActionRegistry?
    private var focus: KeyboardFocusArbiter?

    /// - Parameter metrics: the one shared reader of the application (D29).
    public init(
        settings: MonitorSettings, handle: MonitorHandle, metrics: MetricsService,
        environment: @escaping @MainActor () -> MonitorEnvironment = { .live() }
    ) {
        self.settings = settings
        self.handle = handle
        self.metrics = metrics
        self.environment = environment
    }

    public func start(context: ModuleContext) async throws {
        let service = MonitorService(
            settings: settings, metrics: metrics, focus: context.focus, environment: environment(), handle: handle
        )
        self.service = service
        shortcuts = context.shortcuts
        actions = context.actions
        focus = context.focus
        handle.attach(service)
        // Even if `stop()` were skipped, the scope closes the surfaces and
        // gives the leases back.
        context.scope.onStop { [weak service, weak handle] in
            service?.halt()
            handle?.detach()
        }
        context.shortcuts.register(Self.toggleShortcut) { [weak service] in service?.toggle() }
        registerActions(context.actions)
        service.start()
        MonoLog.monitor.info("started")
    }

    public func stop() async {
        shortcuts?.unregister(Self.toggleShortcut.id)
        for id in [Self.toggleActionID] + Self.directMetrics.map(Self.actionID) { actions?.unregister(id) }
        service?.halt()
        focus?.releaseAll(ownedBy: .monitor)
        handle.detach()
        shortcuts = nil
        actions = nil
        focus = nil
        service = nil
    }

    public func suspend() async { service?.suspend() }
    public func resume() async { service?.resume() }

    private func registerActions(_ actions: ModuleActionRegistry) {
        let category = ActionCategory(rawValue: ModuleID.monitor.rawValue)
        actions.register(
            ModuleAction(
                id: Self.toggleActionID, title: "Show or Hide Monitor",
                subtitle: "Processor, memory, network, storage and battery",
                symbolName: "chart.bar.fill", owner: .monitor, category: category,
                keywords: ["monitor", "system", "activity", "performance", "stats", "battery"], takesKeyboard: true
            ),
            availability: nil
        ) { [weak handle] in handle?.toggle() ?? .unavailable(reason: "Monitor is off") }

        for metric in Self.directMetrics {
            let (title, keywords): (String, [String]) = switch metric {
            case .cpu: ("Show Processor", ["cpu", "load", "cores", "usage"])
            case .memory: ("Show Memory", ["ram", "pressure", "usage"])
            case .network: ("Show Network", ["download", "upload", "speed", "wifi", "ethernet", "bandwidth"])
            case .storage, .battery: ("Show Storage", ["disk", "drive", "space", "free", "volume"])
            }
            actions.register(
                ModuleAction(
                    id: Self.actionID(metric), title: title, subtitle: "Open in Monitor", symbolName: metric.symbol,
                    owner: .monitor, category: category, keywords: keywords, takesKeyboard: true
                ),
                availability: nil
            ) { [weak handle] in handle?.show(metric) ?? .unavailable(reason: "Monitor is off") }
        }
    }
}

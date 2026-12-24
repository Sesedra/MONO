// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import MonoMetrics
import Observation

/// The figures Monitor shows, in the order it shows them.
public enum MonitorMetric: String, CaseIterable, Sendable, Identifiable {
    case cpu, memory, network, storage, battery

    public var id: String { rawValue }

    /// Localisation key.
    public var title: String {
        switch self {
        case .cpu: "Processor"
        case .memory: "Memory"
        case .network: "Network"
        case .storage: "Storage"
        case .battery: "Battery"
        }
    }

    /// What the shared metrics service calls it.
    public var kind: MetricKind {
        switch self {
        case .cpu: .cpu
        case .memory: .memory
        case .network: .network
        case .storage: .storage
        case .battery: .power
        }
    }
}

/// Monitor's preferences. Each property persists as soon as it changes.
/// No figure is ever stored.
@MainActor
@Observable
public final class MonitorSettings {
    private enum Keys {
        static let metrics = "monitor.metrics"
        static let refresh = PreferenceKey("monitor.refreshSeconds", default: 2)
        static let showsInMenuBar = PreferenceKey("monitor.showsInMenuBar", default: false)
        static let menuBar = "monitor.menuBarMetrics"
        static let menuBarRefresh = PreferenceKey("monitor.menuBarRefreshSeconds", default: 5)
    }

    /// Seconds between two readings of the open panel.
    public static let refreshOptions = [1, 2, 5]
    /// The menu bar is read at a glance and stays there: slower.
    public static let menuBarRefreshOptions = [5, 10, 30]
    public static let maximumMenuBarMetrics = 3

    @ObservationIgnored private let store: any PreferencesStoring

    /// The metrics of the panel.
    public private(set) var metrics: Set<MonitorMetric>
    /// How often the open panel takes a reading, in seconds.
    public var refresh: Int {
        didSet {
            store[Keys.refresh] = refresh
            if refresh != oldValue { onChange?() }
        }
    }
    /// Figures in the menu bar, permanently. Off by default.
    public var showsInMenuBar: Bool {
        didSet {
            store[Keys.showsInMenuBar] = showsInMenuBar
            if showsInMenuBar != oldValue { onChange?() }
        }
    }
    /// Which ones, once that is on: one to three.
    public private(set) var menuBarMetrics: Set<MonitorMetric>
    public var menuBarRefresh: Int {
        didSet {
            store[Keys.menuBarRefresh] = menuBarRefresh
            if menuBarRefresh != oldValue { onChange?() }
        }
    }

    /// Called after every change. The running module adjusts to it.
    @ObservationIgnored var onChange: (@MainActor () -> Void)?

    public init(store: any PreferencesStoring) {
        self.store = store
        metrics = Self.decode(store.string(forKey: Keys.metrics)) ?? Set(MonitorMetric.allCases)
        refresh = Self.option(store[Keys.refresh], in: Self.refreshOptions, default: Keys.refresh.defaultValue)
        showsInMenuBar = store[Keys.showsInMenuBar]
        let chosen = Self.decode(store.string(forKey: Keys.menuBar)) ?? []
        menuBarMetrics = chosen.isEmpty ? [.cpu] : Set(Self.ordered(chosen).prefix(Self.maximumMenuBarMetrics))
        menuBarRefresh = Self.option(
            store[Keys.menuBarRefresh], in: Self.menuBarRefreshOptions, default: Keys.menuBarRefresh.defaultValue
        )
    }

    public var orderedMetrics: [MonitorMetric] { Self.ordered(metrics) }
    public var orderedMenuBarMetrics: [MonitorMetric] { Self.ordered(menuBarMetrics) }

    public func setShown(_ metric: MonitorMetric, _ isShown: Bool) {
        guard metrics.contains(metric) != isShown else { return }
        if isShown { metrics.insert(metric) } else { metrics.remove(metric) }
        store.set(encode(metrics, over: Keys.metrics), forKey: Keys.metrics)
        onChange?()
    }

    /// Whether the choice can change: never none, never more than three.
    public func canSetInMenuBar(_ metric: MonitorMetric, _ isShown: Bool) -> Bool {
        isShown ? menuBarMetrics.count < Self.maximumMenuBarMetrics : menuBarMetrics != [metric]
    }

    public func setInMenuBar(_ metric: MonitorMetric, _ isShown: Bool) {
        guard menuBarMetrics.contains(metric) != isShown, canSetInMenuBar(metric, isShown) else { return }
        if isShown { menuBarMetrics.insert(metric) } else { menuBarMetrics.remove(metric) }
        store.set(encode(menuBarMetrics, over: Keys.menuBar), forKey: Keys.menuBar)
        onChange?()
    }

    private static func ordered(_ metrics: Set<MonitorMetric>) -> [MonitorMetric] {
        MonitorMetric.allCases.filter(metrics.contains)
    }

    /// The names another version of MONO wrote stay, after ours.
    private func encode(_ metrics: Set<MonitorMetric>, over key: String) -> String {
        let foreign = (store.string(forKey: key) ?? "").split(separator: ",").map(String.init)
            .filter { MonitorMetric(rawValue: $0) == nil }
        return (Self.ordered(metrics).map(\.rawValue) + foreign).joined(separator: ",")
    }

    /// `nil`: never chosen. An empty string is a choice. A name written by
    /// another version of MONO is left out.
    private static func decode(_ text: String?) -> Set<MonitorMetric>? {
        text.map { Set($0.split(separator: ",").compactMap { MonitorMetric(rawValue: String($0)) }) }
    }

    private static func option(_ value: Int, in options: [Int], default fallback: Int) -> Int {
        options.contains(value) ? value : fallback
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import MonoMetrics
import Observation

/// A key press the panel understands.
public enum MonitorPanelKey: Equatable, Sendable {
    case move(MonoMoveDirection)
    /// Tab and Shift-Tab: every tile in reading order.
    case next, previous
    case confirm
    /// Escape: from a detail to the tiles, then out.
    case cancel
    /// ⌘[ or Delete.
    case back

    public init?(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        switch (keyCode, modifiers.intersection([.command, .control, .option, .shift])) {
        case (123, []): self = .move(.left)
        case (124, []): self = .move(.right)
        case (125, []): self = .move(.down)
        case (126, []): self = .move(.up)
        case (48, []): self = .next
        case (48, [.shift]): self = .previous
        case (36, []), (76, []), (49, []): self = .confirm
        case (53, []): self = .cancel
        case (51, []), (33, [.command]): self = .back
        default: return nil
        }
    }
}

/// The state of one presentation of the panel.
@MainActor
@Observable
public final class MonitorPanelModel {
    /// What the panel displayed when it closed. Its image fades after the
    /// figures are given up, and must not turn into dashes meanwhile.
    private struct Frozen {
        var tiles: [MonitorReading]
        var detail: MonitorDetail?
    }

    @ObservationIgnored private let metrics: MetricsService
    @ObservationIgnored private let settings: MonitorSettings
    @ObservationIgnored private let announce: @MainActor (String) -> Void
    private var frozen: Frozen?

    /// `nil`: the tiles.
    public private(set) var detail: MonitorMetric?
    /// The tile the arrow keys are on. `nil` until one is pressed.
    public private(set) var cursor: MonitorMetric?
    /// Kept open when the user turns to another application.
    public var isPinned = false

    @ObservationIgnored var onClose: (@MainActor () -> Void)?
    @ObservationIgnored var onDetailChange: (@MainActor () -> Void)?
    /// Opens Monitor's settings. `nil`: no button.
    @ObservationIgnored public var openSettings: (@MainActor () -> Void)?

    public init(
        metrics: MetricsService, settings: MonitorSettings, detail: MonitorMetric? = nil,
        announce: @escaping @MainActor (String) -> Void = { MonoAnnouncement.post($0) }
    ) {
        self.metrics = metrics
        self.settings = settings
        self.detail = detail
        self.announce = announce
    }

    // MARK: What is shown

    /// The tiles, without a battery tile on a Mac that has none.
    public var visibleMetrics: [MonitorMetric] {
        if let frozen { return frozen.tiles.map(\.metric) }
        return settings.orderedMetrics.filter { $0 != .battery || metrics.power?.hasBattery != false }
    }

    var rows: [[MonitorMetric]] { MonitorGrid.rows(visibleMetrics) }

    /// What the panel needs read.
    var kinds: Set<MetricKind> { Set((settings.orderedMetrics + [detail].compactMap { $0 }).map(\.kind)) }

    func reading(_ metric: MonitorMetric) -> MonitorReading {
        frozen?.tiles.first { $0.metric == metric } ?? MonitorReader.reading(metric, from: metrics)
    }

    func detail(_ metric: MonitorMetric) -> MonitorDetail {
        if let kept = frozen?.detail, kept.reading.metric == metric { return kept }
        return MonitorReader.detail(metric, from: metrics)
    }

    func freeze() {
        guard frozen == nil else { return }
        frozen = Frozen(
            tiles: visibleMetrics.map { MonitorReader.reading($0, from: metrics) },
            detail: detail.map { MonitorReader.detail($0, from: metrics) }
        )
    }

    // MARK: Commands

    public func show(_ metric: MonitorMetric?) {
        guard detail != metric else { return }
        if metric == nil { cursor = cursor == nil ? nil : detail }
        detail = metric
        onDetailChange?()
    }

    /// `true` when the key was the panel's.
    public func handle(_ key: MonitorPanelKey) -> Bool {
        if detail != nil {
            switch key {
            case .cancel, .back: show(nil)
            // Left to the buttons: Tab with full keyboard access, Space.
            case .next, .previous, .confirm, .move: return false
            }
            return true
        }
        switch key {
        case .cancel: onClose?()
        case .back: return false
        case .confirm:
            guard let cursor else { return false }
            show(cursor)
        case .move(let direction): moveCursor(to: MonitorGrid.metric(from: cursor, moving: direction, in: rows))
        case .next, .previous:
            let all = rows.flatMap { $0 }
            guard !all.isEmpty else { return false }
            let step = key == .next ? 1 : -1
            let start = key == .next ? -1 : all.count
            let index = (cursor.flatMap { all.firstIndex(of: $0) } ?? start) + step
            moveCursor(to: all[(index + all.count) % all.count])
        }
        return true
    }

    private func moveCursor(to metric: MonitorMetric?) {
        guard cursor != metric else { return }
        cursor = metric
        // The cursor is MONO's, not the system's focus: VoiceOver is told.
        if let metric { announce("\(metric.localizedTitle), \(reading(metric).spoken)") }
    }
}

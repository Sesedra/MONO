// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoCore
import MonoDesignSystem
import MonoIsland
import MonoMetrics
import MonoMonitor
import Observation
import SwiftUI

/// One metric on the open Island, in the expressive style. An adapter:
/// MonoIsland and MonoMonitor do not know each other.
///
/// It reads the shared `MetricsService` under a lease of its own, held only
/// while the Island is open. The app shell registers it while Monitor runs, in
/// place of the System widget. A click opens the detail in Monitor.
@MainActor
@Observable
public final class MonitorIslandWidget: IslandWidget {
    /// The metrics offered. The battery has its own widget in the Island.
    public static let metrics: [MonitorMetric] = [.cpu, .memory, .network, .storage]
    /// Slower than the panel: a glance does not need more, and each reading
    /// redraws four tiles.
    static let interval: Duration = .seconds(3)

    public static func id(_ metric: MonitorMetric) -> IslandWidgetID {
        IslandWidgetID(rawValue: "monitor.\(metric.rawValue)")
    }

    /// The four widgets, in their default order.
    public static func all(service: MetricsService, monitor: MonitorHandle?) -> [MonitorIslandWidget] {
        metrics.map { MonitorIslandWidget($0, service: service, monitor: monitor) }
    }

    @ObservationIgnored public let metric: MonitorMetric
    @ObservationIgnored private let service: MetricsService
    @ObservationIgnored private let monitor: MonitorHandle?
    @ObservationIgnored private var lease: MetricsLease?
    @ObservationIgnored private var isStarted = false
    private var isReading = false

    public init(_ metric: MonitorMetric, service: MetricsService, monitor: MonitorHandle?) {
        self.metric = metric
        self.service = service
        self.monitor = monitor
    }

    public var id: IslandWidgetID { Self.id(metric) }
    public var title: String { metric.title }
    public var symbolName: String { metric.symbol }
    /// Below Clipboard (20), above the monochrome System widget (10).
    public var priority: Int { 15 - (Self.metrics.firstIndex(of: metric) ?? 0) }

    /// Reads no figure: whoever asks would be told at every sample.
    public var availability: IslandWidgetAvailability {
        if service.unreadable.contains(metric.kind) { return .error(message: "macOS did not give this figure.") }
        return isReading ? .available : .loading
    }

    public func expandedHeight(for density: IslandDensity) -> CGFloat {
        switch density {
        case .compact: 76
        case .regular: 98
        case .comfortable: 116
        }
    }

    public var hue: MonoHue? { metric.hue }
    public var drawsOwnTile: Bool { true }

    public func makeCompactView(context: IslandWidgetContext) -> AnyView { AnyView(EmptyView()) }

    public func makeExpandedView(context: IslandWidgetContext) -> AnyView {
        AnyView(LiveMonitorIslandTile(metric: metric, service: service, open: openDetail))
    }

    private var openDetail: (() -> Void)? {
        guard let monitor, monitor.isRunning else { return nil }
        return { [metric] in monitor.show(metric) }
    }

    public func start() { isStarted = true }

    public func stop() {
        isStarted = false
        setVisible(false)
    }

    public func setVisible(_ visible: Bool) {
        if visible, isStarted {
            guard lease == nil else { return }
            lease = service.lease([metric.kind], every: Self.interval)
            isReading = true
        } else {
            lease?.release()
            lease = nil
            if isReading { isReading = false }
        }
    }
}

/// The only view that reads a figure: a sample redraws this one tile.
private struct LiveMonitorIslandTile: View {
    let metric: MonitorMetric
    let service: MetricsService
    let open: (() -> Void)?

    var body: some View {
        MonitorIslandTile(reading: MonitorReader.reading(metric, from: service), open: open)
    }
}

/// The tile, drawn whole: some drawings run to its edges.
struct MonitorIslandTile: View {
    let reading: MonitorReading
    let open: (() -> Void)?
    private var hue: MonoHue { reading.hue }
    /// Drawn behind the text, from edge to edge.
    private var isFullBleed: Bool { reading.metric == .memory || reading.metric == .network }

    var body: some View {
        MonoExpressiveTile(hue, radius: IslandExpressiveTile.radius, padding: 0, clipsContent: false, action: open) {
            ZStack(alignment: .topLeading) {
                if isFullBleed { drawing.padding(.top, 34) }
                VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                    HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.xs) {
                        Text(verbatim: reading.value).monoHero(.medium)
                        if let unit = reading.unit {
                            Text(verbatim: unit).font(MonoFont.captionEmphasised).foregroundStyle(hue.label)
                        }
                        Spacer(minLength: 0)
                        MonoIcon(reading.symbol, scale: .small).foregroundStyle(hue.accent)
                    }
                    Spacer(minLength: 0)
                    if !isFullBleed { drawing.frame(height: reading.metric == .cpu ? 28 : 11) }
                    if let line {
                        Text(verbatim: line)
                            .font(MonoFont.captionEmphasised.monospacedDigit())
                            .foregroundStyle(isFullBleed ? MonoPalette.snow : hue.label)
                            .lineLimit(1)
                            .contentTransition(.identity)
                    }
                }
                .padding(.horizontal, MonoSpacing.lg - 2)
                .padding(.vertical, MonoSpacing.md)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(LocalizedStringKey(reading.metric.title)))
        .accessibilityValue(Text(verbatim: reading.spoken))
        .accessibilityAddTraits(open == nil ? [] : .isButton)
        .accessibilityAction { open?() }
    }

    private var line: String? {
        if reading.state != .ready { return reading.caption }
        return switch reading.metric {
        case .cpu: nil
        case .memory: reading.status.map { "\(reading.caption) · \($0)" } ?? reading.caption
        case .network: reading.note.map { "↑ \($0)" }
        case .storage, .battery: reading.isCritical ? reading.note ?? reading.caption : reading.caption
        }
    }

    @ViewBuilder
    private var drawing: some View {
        if let drawing = reading.drawing {
            MonitorDrawingView(drawing, hue: hue, cornerRadius: isFullBleed ? IslandExpressiveTile.radius : 0)
        }
    }
}

/// The Island tile with a given reading, for renders.
public struct MonitorIslandPreview: View {
    private let reading: MonitorReading
    private let width: CGFloat

    public init(_ reading: MonitorReading, width: CGFloat = 193) {
        self.reading = reading
        self.width = width
    }

    public var body: some View {
        MonitorIslandTile(reading: reading, open: nil)
            .frame(width: width, height: 98)
            .monoDensity(.regular)
            .monoSurfaceContext(.island)
    }
}

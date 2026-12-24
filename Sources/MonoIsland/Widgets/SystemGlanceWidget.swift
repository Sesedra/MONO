// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import MonoDesignSystem
import Observation
import SwiftUI

/// CPU, memory and storage at a glance, read through public Mach and
/// Foundation APIs.
///
/// Nothing is sampled unless the widget is on screen: readings are taken only
/// between `setVisible(true)` and `setVisible(false)`. Storage is read once
/// per opening (the sampler caches it until `reset`).
///
/// A sample is published in pieces, so that it redraws only what it changes
/// (measured, docs/performance.md, iteration 03: published whole, every
/// sample re-evaluated the open Island's board and all its tiles):
/// - `snapshot`, the exact figures, read by the detail view only;
/// - `cpu`, `memory`, `storage`: what the tile displays, each rounded to
///   what the tile can show and replaced only when that changes;
/// - `hasReading`, which is all the Island's composition depends on.
@MainActor
@Observable
public final class SystemGlanceWidget: IslandWidget {
    public let id = IslandWidgetID.system
    public let title = "System"
    public let symbolName = "cpu"
    public let priority = 10

    /// `nil` while the widget is not visible: nothing is sampled then.
    public private(set) var snapshot: SystemSnapshot?
    /// True from the first sample of an opening to the end of sampling.
    public private(set) var hasReading = false
    /// What the tile shows of each resource. Internal: views and tests.
    private(set) var cpu = SystemTileReading.unknown
    private(set) var memory = SystemTileReading.unknown
    private(set) var storage = SystemTileReading.unknown
    public private(set) var isStarted = false

    @ObservationIgnored private var sampler: any SystemSampling
    @ObservationIgnored private var interval: Duration
    @ObservationIgnored private var samplingTask: Task<Void, Never>?

    public init(sampler: any SystemSampling = SystemSampler(), interval: Duration = .seconds(2)) {
        self.sampler = sampler
        self.interval = interval
    }

    /// True while the periodic reading runs. Exposed for diagnostics and tests.
    public var isSampling: Bool { samplingTask != nil }

    public var availability: IslandWidgetAvailability {
        // Not `snapshot`: that one changes at every sample, and whoever
        // reads the availability would be told every time.
        hasReading ? .available : .loading
    }

    public var span: IslandWidgetSpan { .full }

    public var hue: MonoHue? { .neutral }

    public func expandedHeight(for density: IslandDensity) -> CGFloat {
        switch density {
        case .compact: 54
        case .regular: 84
        case .comfortable: 98
        }
    }

    public func makeCompactView(context: IslandWidgetContext) -> AnyView {
        AnyView(EmptyView())
    }

    public func makeExpandedView(context: IslandWidgetContext) -> AnyView {
        AnyView(SystemGlanceTileView(widget: self, context: context))
    }

    public func makeDetailView(context: IslandWidgetContext) -> AnyView? {
        AnyView(SystemGlanceDetailView(widget: self, context: context))
    }

    public func start() {
        isStarted = true
    }

    public func stop() {
        isStarted = false
        endSampling()
        publish(nil)
    }

    public func setVisible(_ visible: Bool) {
        if visible, isStarted {
            beginSampling()
        } else {
            endSampling()
        }
    }

    private func beginSampling() {
        guard samplingTask == nil else { return }
        let sampler = sampler
        let interval = interval
        sampler.reset()
        let hasFigures = hasReading
        if !hasFigures { publish(sampler.sample()) }
        samplingTask = Task { [weak self] in
            if hasFigures {
                try? await Task.sleep(for: IslandOpening.dataDelay)
                guard !Task.isCancelled else { return }
                self?.publish(sampler.sample())
            }
            // A quick second reading so CPU usage appears promptly, then the steady pace.
            try? await Task.sleep(for: .milliseconds(600))
            while !Task.isCancelled {
                guard let self else { return }
                MonoProbe.hit("tick.SystemGlanceWidget")
                self.publish(sampler.sample())
                try? await Task.sleep(for: interval)
            }
        }
    }

    private func endSampling() {
        samplingTask?.cancel()
        samplingTask = nil
        // The last figures stay for the first frame of the next opening.
    }

    /// Stores a sample. Each observable piece is written only when it
    /// differs: writing an equal value would still wake its observers.
    private func publish(_ sample: SystemSnapshot?) {
        if snapshot != sample { snapshot = sample }
        let readings = SystemTileReading.readings(for: sample)
        if cpu != readings.cpu { cpu = readings.cpu }
        if memory != readings.memory { memory = readings.memory }
        if storage != readings.storage { storage = readings.storage }
        if hasReading != (sample != nil) { hasReading = sample != nil }
    }
}

extension SystemGlanceWidget: IslandEnvironmentBound {
    func bind(to environment: IslandEnvironment) {
        guard samplingTask == nil else { return }
        sampler = environment.sampler
        interval = environment.samplingInterval
    }
}

// MARK: - Formatting

// Figures are written with the decimal separator of the user's region
// ("6,2" in French): `String(format:locale:)`, never the bare format (QA-D12).
extension SystemSnapshot {
    private static let gigabyte = 1_073_741_824.0
    /// Storage is sold and reported by the system in decimal gigabytes.
    private static let storageGigabyte = 1_000_000_000.0

    var cpuPreciseText: String {
        guard let cpuUsage else { return "—" }
        return String(format: "%.1f%%", locale: Locale.current, cpuUsage * 100)
    }

    /// "23", without its unit.
    var cpuPercentText: String {
        guard let cpuUsage else { return "—" }
        return "\(Int((cpuUsage * 100).rounded()))"
    }

    var memoryFraction: Double? {
        memoryTotal > 0 ? Double(memoryUsed) / Double(memoryTotal) : nil
    }

    /// "6.2", without its unit.
    var memoryUsedText: String {
        guard memoryTotal > 0 else { return "—" }
        return String(format: "%.1f", locale: Locale.current, Double(memoryUsed) / Self.gigabyte)
    }

    /// "8", without its unit.
    var memoryTotalText: String {
        guard memoryTotal > 0 else { return "—" }
        return String(format: "%.0f", Double(memoryTotal) / Self.gigabyte)
    }

    var memoryPreciseText: String {
        guard memoryTotal > 0 else { return "—" }
        return String(
            format: "%.2f / %.2f", locale: Locale.current,
            Double(memoryUsed) / Self.gigabyte, Double(memoryTotal) / Self.gigabyte
        )
    }

    var storageAvailableText: String? {
        storageAvailable.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
    }

    var storageTotalText: String? {
        storageTotal.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
    }

    /// Gigabytes available as a round number: "58", without its unit.
    var storageAvailableGigabytesText: String {
        guard let storageAvailable else { return "—" }
        return String(format: "%.0f", Double(storageAvailable) / Self.storageGigabyte)
    }

    /// Size of the volume in whole gigabytes: "245", without its unit.
    var storageTotalGigabytesText: String? {
        storageTotal.map { String(format: "%.0f", Double($0) / Self.storageGigabyte) }
    }

    /// Share of the volume in use, 0…1.
    var storageFraction: Double? {
        guard let storageAvailable, let storageTotal, storageTotal > 0 else { return nil }
        return Double(storageTotal - storageAvailable) / Double(storageTotal)
    }

    /// Share of the volume in use, 0…100.
    var storageUsedPercent: Int? {
        storageFraction.map { Int(($0 * 100).rounded()) }
    }
}

// MARK: - What the tile displays

/// One resource as the tile shows it: the figure already formatted and the
/// meter's fraction in steps the meter can show. Two samples that display
/// the same are equal, so the tile is not redrawn for a change nobody can see.
struct SystemTileReading: Equatable, Sendable {
    /// The figure without its unit: "23", "6.2", "58". "—" when unknown.
    var value: String
    /// What follows the figure when there is room: the total ("8" of "/ 8 GB").
    var total: String?
    /// 0…1 for the meter. `nil`: unknown.
    var fraction: Double?
    /// Decided on the exact figure, not on the rounded one.
    var tone: MonoTone = .neutral

    static let unknown = SystemTileReading(value: "—", total: nil, fraction: nil)

    /// The meter moves in half percents: under a point on the tile's
    /// meters at their widest, so no visible step is lost, and a reading
    /// that drifts by a few bytes does not move anything.
    static let fractionStep = 0.005

    static func stepped(_ fraction: Double?) -> Double? {
        guard let fraction, fraction.isFinite else { return nil }
        return (min(max(fraction, 0), 1) / fractionStep).rounded() * fractionStep
    }

    static func readings(
        for snapshot: SystemSnapshot?
    ) -> (cpu: SystemTileReading, memory: SystemTileReading, storage: SystemTileReading) {
        guard let snapshot else { return (.unknown, .unknown, .unknown) }
        // The processor's meter says what its number says: whole percents.
        let cpuFraction = snapshot.cpuUsage.map { (min(max($0, 0), 1) * 100).rounded() / 100 }
        return (
            SystemTileReading(
                value: snapshot.cpuPercentText, total: nil,
                fraction: cpuFraction, tone: SystemLoadTone.cpu(snapshot.cpuUsage)
            ),
            SystemTileReading(
                value: snapshot.memoryUsedText, total: snapshot.memoryTotalText,
                fraction: stepped(snapshot.memoryFraction), tone: SystemLoadTone.capacity(snapshot.memoryFraction)
            ),
            SystemTileReading(
                value: snapshot.storageAvailableGigabytesText, total: nil,
                fraction: stepped(snapshot.storageFraction), tone: SystemLoadTone.capacity(snapshot.storageFraction)
            )
        )
    }
}

extension SystemGlanceWidget {
    enum Resource: Sendable { case cpu, memory, storage }

    func reading(_ resource: Resource) -> SystemTileReading {
        switch resource {
        case .cpu: cpu
        case .memory: memory
        case .storage: storage
        }
    }
}

/// When a reading takes a colour. The processor is busy from 70 %; memory
/// and storage are meant to be used, so they speak up later.
enum SystemLoadTone {
    static func cpu(_ fraction: Double?) -> MonoTone {
        fraction.map { MonoLoadLevel(fraction: $0).tone } ?? .neutral
    }

    static func capacity(_ fraction: Double?) -> MonoTone {
        fraction.map { MonoLoadLevel(fraction: $0, elevatedAt: 0.85, highAt: 0.95).tone } ?? .neutral
    }
}

// MARK: - Views

/// Three readings side by side, each a number over a thin meter. The meter
/// takes a colour only when the reading deserves attention.
///
/// This view reads nothing that a sample changes: each reading below
/// observes its own piece of the widget, so a new processor figure
/// re-evaluates one leaf and nothing around it.
private struct SystemGlanceTileView: View {
    let widget: SystemGlanceWidget
    let context: IslandWidgetContext

    var body: some View {
        let _ = MonoProbe.hit("body.SystemGlanceTileView")
        let isCompact = context.density == .compact
        HStack(spacing: isCompact ? MonoSpacing.md : MonoSpacing.lg) {
            SystemReading(widget: widget, resource: .cpu, isCompact: isCompact)
            SystemReading(widget: widget, resource: .memory, isCompact: isCompact)
            SystemReading(widget: widget, resource: .storage, isCompact: isCompact)
        }
    }
}

private struct SystemReading: View {
    let widget: SystemGlanceWidget
    let resource: SystemGlanceWidget.Resource
    let isCompact: Bool

    private var title: LocalizedStringKey {
        switch resource {
        case .cpu: "CPU"
        case .memory: "Memory"
        case .storage: "Storage"
        }
    }

    private var hue: MonoHue {
        switch resource {
        case .cpu: .cpu
        case .memory: .memory
        case .storage: .storage
        }
    }

    private func unit(_ reading: SystemTileReading) -> String {
        let gigabytes = String(localized: "GB")
        switch resource {
        case .cpu: return "%"
        // The short tile has room for the unit, not for the total.
        case .memory: return isCompact ? gigabytes : "/ \(reading.total ?? "—") \(gigabytes)"
        case .storage: return isCompact ? gigabytes : String(localized: "GB free")
        }
    }

    var body: some View {
        let _ = MonoProbe.hit("body.SystemReading")
        // The only read of the widget's data in the tile: one resource.
        let reading = widget.reading(resource)
        let value = reading.value
        let unit = unit(reading)
        VStack(alignment: .leading, spacing: isCompact ? MonoSpacing.xs : MonoSpacing.tight) {
            if isCompact {
                // One line when the tile is short: the label, then the value.
                HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.xxs) {
                    Text(title).monoTextStyle(.overline).foregroundStyle(hue.label).fixedSize()
                    Spacer(minLength: MonoSpacing.xs)
                    Text(verbatim: value).monoText(.metricSmall).fixedSize()
                    Text(verbatim: unit).monoText(.footnote, .secondary)
                }
                .lineLimit(1)
            } else {
                Text(title).monoTextStyle(.overline).foregroundStyle(hue.label)
                HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.xxs) {
                    Text(verbatim: value).monoHero(.medium)
                    Text(verbatim: unit).monoText(.caption, .secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            // The resource's own hue while all is well; a tone when the
            // reading deserves attention.
            MonoLinearMeter(
                value: reading.fraction,
                tone: reading.tone == .neutral ? .custom(hue.accent) : reading.tone, height: isCompact ? 3 : 5
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(verbatim: "\(value) \(unit)"))
    }
}

/// The detail: the processor as a ring on one side (the reading that moves),
/// memory and storage as meters with their exact figures on the other. The
/// same arrangement as the battery's detail.
private struct SystemGlanceDetailView: View {
    let widget: SystemGlanceWidget
    let context: IslandWidgetContext
    @Environment(\.monoMetrics) private var metrics

    var body: some View {
        let snapshot = widget.snapshot
        let gigabytes = String(localized: "GB")
        HStack(spacing: MonoSpacing.md) {
            HStack(spacing: MonoSpacing.snug) {
                MonoRingGauge(
                    value: snapshot?.cpuUsage, tone: SystemLoadTone.cpu(snapshot?.cpuUsage),
                    size: context.density == .compact ? 46 : 52
                ) {
                    Text(verbatim: snapshot?.cpuPercentText ?? "—").monoText(.metricMedium)
                }
                VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                    Text("CPU").monoText(.overline, .secondary)
                    Text(verbatim: snapshot?.cpuPreciseText ?? "—").monoText(.metricSmall)
                }
                .lineLimit(1)
            }
            .frame(width: 148, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("CPU"))
            .accessibilityValue(Text(verbatim: snapshot?.cpuPreciseText ?? "—"))

            MonoSeparator(.vertical)

            VStack(spacing: 0) {
                SystemCapacityRow(
                    title: "Memory",
                    value: Text(verbatim: "\(snapshot?.memoryPreciseText ?? "—") \(gigabytes)"),
                    fraction: snapshot?.memoryFraction
                )
                MonoSeparator(hairline: true)
                SystemCapacityRow(
                    title: "Storage",
                    value: storage(snapshot),
                    fraction: snapshot?.storageFraction
                )
            }
        }
        .padding(.vertical, metrics.itemSpacing)
    }

    private func storage(_ snapshot: SystemSnapshot?) -> Text {
        guard let snapshot, snapshot.storageAvailable != nil, let total = snapshot.storageTotalGigabytesText else {
            return Text(verbatim: "—")
        }
        // Whole gigabytes: the meter shows the proportion, the tooltip of a
        // disk utility shows the bytes.
        let gigabytes = String(localized: "GB")
        return Text("\("\(snapshot.storageAvailableGigabytesText) \(gigabytes)") free of \("\(total) \(gigabytes)")")
    }
}

/// A resource that fills up: its name, the exact figures, and a meter.
private struct SystemCapacityRow: View {
    let title: LocalizedStringKey
    let value: Text
    let fraction: Double?

    var body: some View {
        VStack(spacing: MonoSpacing.tight) {
            HStack(spacing: MonoSpacing.sm) {
                Text(title).monoText(.caption, .secondary)
                Spacer(minLength: MonoSpacing.sm)
                value.monoText(.metricMicro).minimumScaleFactor(0.85)
            }
            .lineLimit(1)
            MonoLinearMeter(value: fraction, tone: SystemLoadTone.capacity(fraction), height: 4)
        }
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(value)
    }
}

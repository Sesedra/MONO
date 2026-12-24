// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoCore
import MonoDesignSystem
import Observation
import SwiftUI

/// The battery, from IOKit power sources. Event driven: the system pushes
/// every change, nothing is polled.
@MainActor
@Observable
public final class BatteryWidget: IslandWidget {
    public let id = IslandWidgetID.battery
    public let title = "Battery"
    public let symbolName = "battery.75percent"
    public let priority = 100

    private let feed: IslandPowerFeed
    public private(set) var isStarted = false

    public init(feed: IslandPowerFeed) {
        self.feed = feed
    }

    public var state: BatteryState { feed.state }

    public var availability: IslandWidgetAvailability {
        guard isStarted, feed.isLive else { return .loading }
        return feed.state.hasBattery ? .available : .unavailable(message: "This Mac has no battery")
    }

    public var span: IslandWidgetSpan { .half }

    /// Red is for a battery that needs the charger now, always with its glyph.
    public var hue: MonoHue? { feed.state.condition == .critical ? .alert : .energy }

    public func expandedHeight(for density: IslandDensity) -> CGFloat {
        availability.isAvailable ? IslandExpressiveTile.height(for: density) : Self.stateHeight(for: density)
    }

    private static func stateHeight(for density: IslandDensity) -> CGFloat {
        switch density {
        case .compact: 44
        case .regular: 54
        case .comfortable: 64
        }
    }

    public var compactPresence: IslandCompactPresence {
        availability.isAvailable ? .standard : .none
    }

    public func makeCompactView(context: IslandWidgetContext) -> AnyView {
        AnyView(BatteryCompactView(feed: feed))
    }

    public func makeExpandedView(context: IslandWidgetContext) -> AnyView {
        AnyView(BatteryTileView(feed: feed, context: context))
    }

    public func makeDetailView(context: IslandWidgetContext) -> AnyView? {
        AnyView(BatteryDetailView(feed: feed))
    }

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        feed.acquire()
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false
        feed.release()
    }
}

// MARK: - Views

extension BatteryState {
    /// 0…1 for the drawn indicator. `nil` without a battery.
    var fraction: Double? { level.map { Double($0) / 100 } }

    /// What the colour says: nothing while all is well, caution when low,
    /// critical when nearly empty, positive (with the bolt) while charging.
    var condition: MonoBatteryCondition {
        MonoBatteryCondition(level: fraction ?? 1, isCharging: isCharging)
    }

    var levelText: String {
        level.map { "\($0)%" } ?? "—"
    }

    /// One phrase describing the power situation, from real IOKit values.
    var statusText: LocalizedStringKey {
        guard hasBattery else { return "Power adapter" }
        if isCharged && isPluggedIn { return "Fully charged" }
        if isCharging { return "Charging" }
        // Low and critical are words, not only a tint and a shorter fill
        // (QA-D5). The same phrase is what VoiceOver reads.
        switch (condition, isPluggedIn) {
        case (.critical, true): return "Critical, not charging"
        case (.critical, false): return "Critical, on battery"
        case (.low, true): return "Low, not charging"
        case (.low, false): return "Low, on battery"
        case (_, true): return "Plugged in, not charging"
        case (_, false): return "On battery"
        }
    }

    /// Time estimate when the system has one. `nil` while it is still calculating.
    var estimateText: Text? {
        if let minutesToFull {
            return Text("\(Self.duration(minutesToFull)) until full")
        }
        if let minutesRemaining {
            return Text("\(Self.duration(minutesRemaining)) remaining")
        }
        return nil
    }

    /// True when the system is expected to produce an estimate and has not yet.
    var isEstimating: Bool {
        guard hasBattery, minutesToFull == nil, minutesRemaining == nil else { return false }
        return isCharging || !isPluggedIn
    }

    static func duration(_ minutes: Int) -> String {
        "\(minutes / 60):" + String(format: "%02d", minutes % 60)
    }

    var accessibilityDescription: Text {
        guard hasBattery else { return Text("Power adapter") }
        return Text("Battery \(levelText)") + Text(", ") + Text(statusText)
    }
}

/// At rest: the drawn battery and its percentage.
private struct BatteryCompactView: View {
    let feed: IslandPowerFeed

    var body: some View {
        let battery = feed.state
        HStack(spacing: IslandCompactStyle.glyphSpacing) {
            MonoBatteryIndicator(
                level: battery.fraction, condition: battery.condition, height: IslandCompactStyle.glyphHeight
            )
            Text(verbatim: battery.levelText)
                .font(IslandCompactStyle.valueFont)
                .monoTextColor(.primary)
                .lineLimit(1)
                .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(battery.accessibilityDescription)
    }
}

/// The tile: the level as the one number, and an arc whose lit part is what
/// is left. The arc is a drawing; the words carry the state.
private struct BatteryTileView: View {
    let feed: IslandPowerFeed
    let context: IslandWidgetContext

    var body: some View {
        let battery = feed.state
        let isCritical = battery.condition == .critical
        let hue: MonoHue = isCritical ? .alert : .energy
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: MonoSpacing.tight) {
                Text(verbatim: battery.levelText).monoHero(.medium)
                Spacer(minLength: 0)
                if battery.isLowPowerMode {
                    MonoIcon("leaf.fill", scale: .small).foregroundStyle(hue.label)
                }
                MonoIcon(
                    isCritical ? "exclamationmark.triangle.fill" : (battery.isPluggedIn ? "powerplug" : "bolt.fill"),
                    scale: .regular
                )
                .foregroundStyle(hue.accent)
            }
            MonoArcMeter(value: battery.fraction, hue: hue, lineWidth: context.density == .compact ? 6 : 8)
                .frame(maxHeight: .infinity)
                .padding(.horizontal, -MonoSpacing.xxs)
            HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.tight) {
                if let estimate = battery.estimateText, context.width >= 240 {
                    estimate.monoTextStyle(.captionEmphasised).foregroundStyle(hue.accent)
                    Spacer(minLength: 0)
                }
                Text(battery.statusText).monoTextStyle(.captionEmphasised).foregroundStyle(hue.label)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.85)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(battery.accessibilityDescription)
    }
}

/// The detail: the battery as a hero on one side, the facts on the other.
private struct BatteryDetailView: View {
    let feed: IslandPowerFeed
    @Environment(\.monoMetrics) private var metrics

    var body: some View {
        let battery = feed.state
        let condition = battery.condition
        HStack(spacing: MonoSpacing.md) {
            VStack(alignment: .leading, spacing: MonoSpacing.tight) {
                MonoBatteryIndicator(level: battery.fraction, condition: condition, height: 24, segments: 10)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: battery.levelText)
                        .monoText(.metricLarge)
                        .lineLimit(1)
                    Text(battery.statusText)
                        .monoText(.caption, condition == .critical ? .tone(.critical) : .secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .frame(width: 112, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(battery.accessibilityDescription)

            MonoSeparator(.vertical)

            VStack(spacing: 0) {
                IslandDetailRow("Time estimate") {
                    if let estimate = battery.estimateText {
                        estimate.monoTextStyle(.metricSmall)
                    } else if battery.isEstimating {
                        Text("Calculating…")
                    } else {
                        Text(verbatim: "—")
                    }
                }
                MonoSeparator(hairline: true)
                IslandDetailRow("Power adapter") {
                    if let watts = battery.adapterWatts, battery.isPluggedIn {
                        Text("\(watts) W").monoTextStyle(.metricSmall)
                    } else if battery.isPluggedIn {
                        Text("Connected")
                    } else {
                        Text("Not connected")
                    }
                }
                MonoSeparator(hairline: true)
                IslandDetailRow("Low Power Mode") {
                    if battery.isLowPowerMode {
                        MonoStatusPill("On", tone: .caution, symbol: "leaf.fill")
                    } else {
                        Text("Off")
                    }
                }
            }
        }
        .padding(.vertical, metrics.itemSpacing)
    }
}

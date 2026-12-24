// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Figures as text, in the user's region ("13,1 Go" in French), and in
/// whole words for VoiceOver.
enum MonitorFormat {
    /// A number and its unit, apart: the number is drawn large.
    struct Quantity: Equatable {
        var value: String
        var unit: String

        var text: String { "\(value)\u{00A0}\(unit)" }
    }

    static func percent(_ fraction: Double) -> String {
        clamped(fraction).formatted(.percent.precision(.fractionLength(0)))
    }

    /// Disks are counted in thousands, memory in multiples of 1 024, as
    /// macOS does.
    static func storage(_ bytes: UInt64) -> Quantity { quantity(Double(bytes), base: 1_000) }
    /// "13.0", not "13": a figure that moves keeps its width.
    static func memory(_ bytes: UInt64) -> Quantity { quantity(Double(bytes), base: 1_024, keepsTenths: true) }
    static func memoryTotal(_ bytes: UInt64) -> Quantity { quantity(Double(bytes), base: 1_024) }

    static func rate(_ bytesPerSecond: Double) -> Quantity {
        var quantity = quantity(bytesPerSecond, base: 1_000, keepsTenths: bytesPerSecond > 0)
        quantity.unit += "/s"
        return quantity
    }

    static func spokenStorage(_ bytes: UInt64) -> String { spoken(Double(bytes), base: 1_000) }
    static func spokenMemory(_ bytes: UInt64) -> String { spoken(Double(bytes), base: 1_024) }
    static func spokenRate(_ bytesPerSecond: Double) -> String {
        String(localized: "\(spoken(bytesPerSecond, base: 1_000)) per second")
    }

    static func duration(minutes: Int, spoken: Bool = false) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute]
        formatter.unitsStyle = spoken ? .full : .abbreviated
        return formatter.string(from: TimeInterval(minutes * 60)) ?? ""
    }

    // MARK: Scaling

    private static let units: [(symbol: ByteCountFormatter.Units, spoken: UnitInformationStorage)] = [
        (.useKB, .kilobytes), (.useMB, .megabytes), (.useGB, .gigabytes), (.useTB, .terabytes),
    ]

    /// The unit in which the number has at most three digits before the
    /// separator, from kilobytes up.
    private static func scaled(_ bytes: Double, base: Double, keepsTenths: Bool = false) -> (value: Double, unit: Int, digits: Int) {
        var value = max(bytes, 0) / base
        var unit = 0
        while value >= 999.5, unit < units.count - 1 {
            value /= base
            unit += 1
        }
        let isWhole = !keepsTenths && (value * 10).rounded().truncatingRemainder(dividingBy: 10) == 0
        return (value, unit, value >= 99.95 || isWhole ? 0 : 1)
    }

    private static func quantity(_ bytes: Double, base: Double, keepsTenths: Bool = false) -> Quantity {
        let scaled = scaled(bytes, base: base, keepsTenths: keepsTenths)
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = units[scaled.unit].symbol
        formatter.includesCount = false
        return Quantity(
            value: scaled.value.formatted(.number.precision(.fractionLength(scaled.digits))),
            // The unit alone, as macOS writes it in this language.
            unit: formatter.string(fromByteCount: 2_000_000_000).trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private static func spoken(_ bytes: Double, base: Double) -> String {
        let scaled = scaled(bytes, base: base)
        return Measurement(value: scaled.value, unit: units[scaled.unit].spoken).formatted(
            .measurement(width: .wide, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(scaled.digits)))
        )
    }

    static func clamped(_ fraction: Double) -> Double { fraction.isFinite ? min(max(fraction, 0), 1) : 0 }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Observation

/// Measures how long the Island takes to open: from the event that opens it
/// (click, shortcut, the hover delay running out) to the first layout pass of
/// the open content. Keeps the most recent samples in memory, nothing else.
///
/// Costs one clock read per event the Island handles. Nothing runs between events.
@MainActor
@Observable
public final class IslandLatencyRecorder {
    public static let capacity = 200

    /// Most recent last. At most `capacity` samples.
    public private(set) var samples: [Duration] = []
    @ObservationIgnored private var openingStartedAt: ContinuousClock.Instant?

    public init() {}

    /// True between the opening trigger and the first layout pass.
    public var isMeasuring: Bool { openingStartedAt != nil }

    /// The Island is about to open. `instant` is when the trigger arrived.
    func begin(at instant: ContinuousClock.Instant) {
        openingStartedAt = instant
    }

    /// The open content was laid out. Ignored when no opening is being measured.
    func end(at instant: ContinuousClock.Instant) {
        guard let start = openingStartedAt else { return }
        openingStartedAt = nil
        record(instant - start)
    }

    /// The opening was abandoned (closed before it was laid out).
    func cancel() {
        openingStartedAt = nil
    }

    public func record(_ duration: Duration) {
        samples.append(duration)
        if samples.count > Self.capacity { samples.removeFirst(samples.count - Self.capacity) }
    }

    public func reset() {
        samples.removeAll()
        openingStartedAt = nil
    }

    /// Nearest-rank percentile, `fraction` in 0…1. `nil` without samples.
    public func percentile(_ fraction: Double) -> Duration? {
        guard !samples.isEmpty else { return nil }
        let sorted = samples.sorted()
        let rank = Int((min(max(fraction, 0), 1) * Double(sorted.count)).rounded(.up))
        return sorted[min(max(rank, 1), sorted.count) - 1]
    }

    public var p50: Duration? { percentile(0.5) }
    public var p95: Duration? { percentile(0.95) }

    /// "p50 12.3 ms, p95 18.9 ms (n=42)", or `nil` without samples.
    public var summary: String? {
        guard let p50, let p95 else { return nil }
        func milliseconds(_ duration: Duration) -> String {
            let value = Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
            return String(format: "%.1f ms", value)
        }
        return "p50 \(milliseconds(p50)), p95 \(milliseconds(p95)) (n=\(samples.count))"
    }
}

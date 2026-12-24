// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

// What the metrics service publishes. Every figure comes from a public API;
// one that could not be read is `nil`, never zero and never a guess.

public enum MetricKind: String, CaseIterable, Sendable, Hashable {
    case cpu, memory, storage, network
    /// Battery and power source. Pushed by the system: never sampled.
    case power
}

/// Cumulative ticks of one core, or of all of them, since boot.
public struct ProcessorTicks: Equatable, Sendable {
    public var busy: UInt64
    public var idle: UInt64

    public init(busy: UInt64, idle: UInt64) {
        self.busy = busy
        self.idle = idle
    }

    /// Share of busy time between two readings, 0…1. `nil` when no time
    /// passed or a counter went backwards.
    public static func usage(from previous: ProcessorTicks, to current: ProcessorTicks) -> Double? {
        guard current.busy >= previous.busy, current.idle >= previous.idle else { return nil }
        let busy = current.busy - previous.busy
        let total = busy + (current.idle - previous.idle)
        guard total > 0 else { return nil }
        return Double(busy) / Double(total)
    }
}

public struct ProcessorReading: Equatable, Sendable {
    /// 0…1 across all cores.
    public var usage: Double
    /// 0…1 per logical core, in the kernel's order. Which cores are
    /// performance or efficiency cores is not said: no public API maps them.
    public var cores: [Double]

    public init(usage: Double, cores: [Double]) {
        self.usage = usage
        self.cores = cores
    }
}

public enum MemoryPressure: String, Sendable {
    case normal, warning, critical
}

public struct MemoryReading: Equatable, Sendable {
    /// Application memory, wired and compressed: what Activity Monitor
    /// calls "Memory Used".
    public var used: UInt64
    public var total: UInt64
    /// The last level macOS notified. `nil` until it has notified one: the
    /// public API reports changes, not the current level.
    public var pressure: MemoryPressure?

    public init(used: UInt64, total: UInt64, pressure: MemoryPressure? = nil) {
        self.used = used
        self.total = total
        self.pressure = pressure
    }

    /// What applications could still get, cached files included.
    public var available: UInt64 { total > used ? total - used : 0 }
    public var fraction: Double { total > 0 ? min(Double(used) / Double(total), 1) : 0 }
}

public struct VolumeReading: Equatable, Sendable, Identifiable {
    /// Mount path. For the views: never logged.
    public var id: String
    public var name: String
    public var available: UInt64
    public var total: UInt64
    public var isStartup: Bool

    public init(id: String, name: String, available: UInt64, total: UInt64, isStartup: Bool) {
        self.id = id
        self.name = name
        self.available = available
        self.total = total
        self.isStartup = isStartup
    }

    public var used: UInt64 { total > available ? total - available : 0 }
    public var fraction: Double { total > 0 ? min(Double(used) / Double(total), 1) : 0 }
}

/// Cumulative byte counters of one network interface.
public struct InterfaceCounters: Equatable, Sendable {
    public var name: String
    public var received: UInt64
    public var sent: UInt64
    /// A physical interface (Ethernet, Wi-Fi). A tunnel's bytes also cross
    /// a physical interface, so only physical ones are added up.
    public var isPhysical: Bool

    public init(name: String, received: UInt64, sent: UInt64, isPhysical: Bool = true) {
        self.name = name
        self.received = received
        self.sent = sent
        self.isPhysical = isPhysical
    }
}

public struct InterfaceRate: Equatable, Sendable, Identifiable {
    public var name: String
    /// Bytes per second.
    public var received: Double
    public var sent: Double
    public var isPhysical: Bool
    public var id: String { name }

    public init(name: String, received: Double, sent: Double, isPhysical: Bool = true) {
        self.name = name
        self.received = received
        self.sent = sent
        self.isPhysical = isPhysical
    }
}

public struct NetworkReading: Equatable, Sendable {
    public var interfaces: [InterfaceRate]

    public init(interfaces: [InterfaceRate]) { self.interfaces = interfaces }

    public var received: Double { interfaces.lazy.filter(\.isPhysical).reduce(0) { $0 + $1.received } }
    public var sent: Double { interfaces.lazy.filter(\.isPhysical).reduce(0) { $0 + $1.sent } }

    /// Rates between two sets of counters. An interface that has just
    /// appeared, or whose counters were reset, has no rate yet: it is left
    /// out rather than shown with a burst that never happened.
    public static func rates(
        from previous: [InterfaceCounters], to current: [InterfaceCounters], seconds: Double
    ) -> NetworkReading? {
        guard seconds > 0 else { return nil }
        let before = Dictionary(previous.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        return NetworkReading(interfaces: current.compactMap { now in
            guard let then = before[now.name], now.received >= then.received, now.sent >= then.sent else { return nil }
            return InterfaceRate(
                name: now.name,
                received: Double(now.received - then.received) / seconds,
                sent: Double(now.sent - then.sent) / seconds,
                isPhysical: now.isPhysical
            )
        })
    }
}

/// The last `capacity` values, oldest first. Memory only.
public struct MetricHistory<Value: Sendable>: Sendable {
    public let capacity: Int
    public private(set) var values: [Value] = []

    public init(capacity: Int) { self.capacity = max(capacity, 1) }

    public mutating func append(_ value: Value) {
        if values.count >= capacity { values.removeFirst(values.count - capacity + 1) }
        values.append(value)
    }

    public mutating func removeAll() { values.removeAll() }
}

extension MetricHistory: Equatable where Value: Equatable {}

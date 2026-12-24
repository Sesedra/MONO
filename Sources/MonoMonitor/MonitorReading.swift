// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoDesignSystem
import MonoMetrics

// What Monitor displays, as plain values built from the metrics service.
// The panel, the menu bar and the Island's widgets draw these and nothing
// else, so they cannot disagree, and a render or a test can supply its own.
// Every text here is already localised.

/// The drawing particular to a metric, with the values it needs.
public enum MonitorDrawing: Equatable, Sendable {
    /// Processor: one capsule per reading.
    case activity([Double], capacity: Int)
    /// Memory: how full.
    case level(Double)
    /// Storage: how full, in tenths.
    case blocks(Double)
    /// Network: received and sent, on one scale.
    case flow(received: [Double], sent: [Double], capacity: Int)
    /// Battery: the charge.
    case charge(Double)
}

/// A volume, for the storage tile and its detail.
public struct MonitorVolume: Equatable, Sendable, Identifiable {
    /// Mount path. Never logged.
    public var id: String
    public var name: String
    public var value: String
    public var unit: String
    /// "494 GB".
    public var total: String
    /// 0…1 in use.
    public var fraction: Double
    public var spoken: String

    public init(id: String, name: String, value: String, unit: String, total: String, fraction: Double, spoken: String) {
        self.id = id
        self.name = name
        self.value = value
        self.unit = unit
        self.total = total
        self.fraction = fraction
        self.spoken = spoken
    }
}

/// One line of a detail view.
public struct MonitorFact: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    /// Beside the title, quieter ("en0").
    public var detail: String?
    public var value: String
    /// A second value, for the interfaces: what is sent.
    public var second: String?
    /// The value in words, when it is abbreviated.
    public var spoken: String?
    /// Said, but not part of the total.
    public var isDimmed: Bool

    public init(
        _ title: String, _ value: String, id: String? = nil, detail: String? = nil, second: String? = nil,
        spoken: String? = nil, isDimmed: Bool = false
    ) {
        self.id = id ?? title
        self.title = title
        self.detail = detail
        self.value = value
        self.second = second
        self.spoken = spoken
        self.isDimmed = isDimmed
    }
}

/// One metric, ready to draw.
public struct MonitorReading: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case ready
        /// Asked for; the first figure is on its way.
        case collecting
        /// This Mac has nothing to show here (no battery).
        case unavailable
        /// macOS did not answer.
        case failed
    }

    public var metric: MonitorMetric
    public var state: State
    /// The one large number. A dash when there is none.
    public var value: String
    public var unit: String?
    /// What the number is.
    public var caption: String
    /// The second fact worth a glance.
    public var note: String?
    /// The state in a word (memory pressure), when macOS gave one.
    public var status: String?
    /// SF Symbol that goes with it.
    public var statusSymbol: String
    /// Needs attention: drawn in the alert hue, always with words.
    public var isCritical: Bool
    public var drawing: MonitorDrawing?
    /// 0…1 per logical core, in the kernel's order. Processor only.
    public var cores: [Double]
    /// Storage only, the startup volume first.
    public var volumes: [MonitorVolume]
    /// The time the drawing covers, in words. `nil`: not a history.
    public var span: String?
    /// SF Symbol.
    public var symbol: String
    /// The value in words, for VoiceOver.
    public var spoken: String

    public init(
        metric: MonitorMetric, state: State = .ready, value: String, unit: String? = nil, caption: String,
        note: String? = nil, status: String? = nil, statusSymbol: String = "exclamationmark.triangle.fill", isCritical: Bool = false, drawing: MonitorDrawing? = nil,
        cores: [Double] = [], volumes: [MonitorVolume] = [], span: String? = nil, symbol: String? = nil, spoken: String
    ) {
        self.metric = metric
        self.state = state
        self.value = value
        self.unit = unit
        self.caption = caption
        self.note = note
        self.status = status
        self.statusSymbol = statusSymbol
        self.isCritical = isCritical
        self.drawing = drawing
        self.cores = cores
        self.volumes = volumes
        self.span = span
        self.symbol = symbol ?? metric.symbol
        self.spoken = spoken
    }

    public var hue: MonoHue {
        switch state {
        case .ready: isCritical ? .alert : metric.hue
        case .collecting: metric.hue
        case .unavailable, .failed: .neutral
        }
    }
}

public extension MonitorMetric {
    var symbol: String {
        switch self {
        case .cpu: "cpu"
        case .memory: "memorychip"
        case .network: "network"
        case .storage: "internaldrive"
        case .battery: "bolt.fill"
        }
    }

    var hue: MonoHue {
        switch self {
        case .cpu: .cpu
        case .memory: .memory
        case .network: .network
        case .storage: .storage
        case .battery: .energy
        }
    }

    var localizedTitle: String { Bundle.main.localizedString(forKey: title, value: nil, table: nil) }
}

/// A metric with its longest history and the facts around it.
public struct MonitorDetail: Equatable, Sendable {
    public var reading: MonitorReading
    public var facts: [MonitorFact]
    /// The recent past of a metric whose main drawing is not a history.
    public var history: [Double]
    public var historySpan: String?
    public var footnote: String?

    public init(
        reading: MonitorReading, facts: [MonitorFact] = [], history: [Double] = [], historySpan: String? = nil,
        footnote: String? = nil
    ) {
        self.reading = reading
        self.facts = facts
        self.history = history
        self.historySpan = historySpan
        self.footnote = footnote
    }
}

/// Builds the values from the service. Each call reads the properties of one
/// metric only: a view that calls it is redrawn for that metric alone.
@MainActor
public enum MonitorReader {
    static let lowBattery = 0.10
    static let fullStorage = 0.95

    /// - Parameter isLong: the whole history instead of the last minute.
    public static func reading(
        _ metric: MonitorMetric, from service: MetricsService, isLong: Bool = false
    ) -> MonitorReading {
        if service.unreadable.contains(metric.kind) { return failed(metric) }
        return switch metric {
        case .cpu: processor(service, isLong)
        case .memory: memory(service)
        case .network: network(service, isLong)
        case .storage: storage(service)
        case .battery: battery(service)
        }
    }

    // MARK: History

    /// How many readings to draw, and the time they cover at the present pace.
    static func history(_ kind: MetricKind, _ service: MetricsService, isLong: Bool) -> (count: Int, span: String) {
        let interval = service.interval(for: kind) ?? .seconds(2)
        let lastMinute = Int((Duration.seconds(60) / interval).rounded())
        let count = isLong ? MetricsService.historyCapacity : min(max(lastMinute, 2), MetricsService.historyCapacity)
        let minutes = Int((interval * count / Duration.seconds(60)).rounded())
        return (count, String(localized: "\(max(minutes, 1)) min ago"))
    }

    // MARK: States without a figure

    private static func collecting(_ metric: MonitorMetric) -> MonitorReading {
        let text = String(localized: "Collecting the first readings")
        return MonitorReading(
            metric: metric, state: .collecting, value: "—", caption: text,
            cores: metric == .cpu ? Array(repeating: 0, count: ProcessInfo.processInfo.processorCount) : [],
            symbol: metric == .network ? "wifi" : nil, spoken: text
        )
    }

    private static func failed(_ metric: MonitorMetric) -> MonitorReading {
        let title = String(localized: "\(metric.localizedTitle) unavailable")
        let reason = String(localized: "macOS did not give this figure.")
        return MonitorReading(
            metric: metric, state: .failed, value: "—", caption: title, note: reason,
            symbol: metric == .network ? "network.slash" : "exclamationmark.triangle", spoken: "\(title). \(reason)"
        )
    }

    // MARK: Metrics

    private static func processor(_ service: MetricsService, _ isLong: Bool) -> MonitorReading {
        guard let processor = service.processor else { return collecting(.cpu) }
        let history = history(.cpu, service, isLong: isLong)
        let busiest = MonitorFormat.percent(processor.cores.max() ?? processor.usage)
        let value = MonitorFormat.percent(processor.usage)
        return MonitorReading(
            metric: .cpu, value: value, caption: String(localized: "\(processor.cores.count) cores"),
            note: String(localized: "Busiest core \(busiest)"),
            drawing: .activity(Array(service.processorHistory.values.suffix(history.count)), capacity: history.count),
            cores: processor.cores, span: history.span,
            spoken: String(localized: "\(value) in use, busiest core \(busiest)")
        )
    }

    private static func memory(_ service: MetricsService) -> MonitorReading {
        guard let memory = service.memory else { return collecting(.memory) }
        let used = MonitorFormat.memory(memory.used)
        let words = String(
            localized: "\(MonitorFormat.spokenMemory(memory.used)) used of \(MonitorFormat.spokenMemory(memory.total)), \(MonitorFormat.spokenMemory(memory.available)) available"
        )
        return MonitorReading(
            metric: .memory, value: used.value, unit: used.unit,
            caption: String(localized: "used of \(MonitorFormat.memoryTotal(memory.total).text)"),
            note: MonitorFormat.memory(memory.available).text,
            // macOS says when the pressure changes, not what it is: until
            // it has said something, nothing is claimed.
            status: memory.pressure.map(pressureWord), statusSymbol: pressureSymbol(memory.pressure),
            isCritical: memory.pressure == .critical, drawing: .level(memory.fraction),
            spoken: [words, memory.pressure.map { String(localized: "pressure: \(pressureWord($0))") }]
                .compactMap { $0 }.joined(separator: ", ")
        )
    }

    private static func pressureWord(_ level: MemoryPressure) -> String {
        switch level {
        case .normal: String(localized: "Normal")
        case .warning: String(localized: "Elevated")
        case .critical: String(localized: "Critical")
        }
    }

    private static func pressureSymbol(_ level: MemoryPressure?) -> String {
        switch level {
        case .normal: "checkmark"
        case .warning: "exclamationmark"
        case .critical, nil: "exclamationmark.triangle.fill"
        }
    }

    private static func network(_ service: MetricsService, _ isLong: Bool) -> MonitorReading {
        guard let network = service.network else { return collecting(.network) }
        let history = history(.network, service, isLong: isLong)
        let received = MonitorFormat.rate(network.received)
        let link = interfaceInUse(service.networkLinks ?? NetworkLinks())
        return MonitorReading(
            metric: .network, value: received.value, unit: received.unit, caption: link.name,
            note: MonitorFormat.rate(network.sent).text,
            drawing: .flow(
                received: Array(service.receivedHistory.values.suffix(history.count)),
                sent: Array(service.sentHistory.values.suffix(history.count)), capacity: history.count
            ),
            span: history.span, symbol: link.symbol,
            spoken: "\(spokenRates(network.received, network.sent)), \(link.name)"
        )
    }

    private static func spokenRates(_ received: Double, _ sent: Double) -> String {
        String(localized: "receiving \(MonitorFormat.spokenRate(received)), sending \(MonitorFormat.spokenRate(sent))")
    }

    /// By the name macOS gives it. A tunnel has none: it is said to be one,
    /// not guessed to be a given VPN.
    static func interfaceInUse(_ links: NetworkLinks) -> (name: String, symbol: String) {
        guard let primary = links.primary else { return (String(localized: "No connection"), "network.slash") }
        if SystemMetricsSource.isTunnel(primary) {
            return ("\(String(localized: "Tunnel")) · \(primary)", "network")
        }
        guard let info = links.interfaces[primary] else { return (primary, "network") }
        let symbol = switch info.kind {
        case .wifi: "wifi"
        case .wired: "cable.connector"
        case .other: "network"
        }
        return (info.displayName.map { "\($0) · \(primary)" } ?? primary, symbol)
    }

    private static func storage(_ service: MetricsService) -> MonitorReading {
        guard let startup = service.volumes.first else { return collecting(.storage) }
        let volumes = service.volumes.map { volume in
            let free = MonitorFormat.storage(volume.available)
            return MonitorVolume(
                id: volume.id, name: volume.name, value: free.value, unit: free.unit,
                total: MonitorFormat.storage(volume.total).text, fraction: volume.fraction,
                spoken: String(localized: "\(MonitorFormat.spokenStorage(volume.available)) free of \(MonitorFormat.spokenStorage(volume.total))")
            )
        }
        let isFull = startup.fraction >= fullStorage
        let warning = isFull ? String(localized: "Almost full") : nil
        return MonitorReading(
            metric: .storage, value: volumes[0].value, unit: volumes[0].unit,
            caption: String(localized: "free of \(volumes[0].total)"), note: warning,
            isCritical: isFull, drawing: .blocks(startup.fraction), volumes: volumes,
            spoken: [warning, volumes.map { "\($0.name): \($0.spoken)" }.joined(separator: ". ")]
                .compactMap { $0 }.joined(separator: ". ")
        )
    }

    private static func battery(_ service: MetricsService) -> MonitorReading {
        guard let power = service.power else { return collecting(.battery) }
        guard power.hasBattery, let level = power.level else {
            let text = String(localized: "This Mac has no battery")
            return MonitorReading(
                metric: .battery, state: .unavailable, value: "—", caption: text, symbol: "powerplug", spoken: text
            )
        }
        let isLow = level <= lowBattery && !power.isPluggedIn
        let value = MonitorFormat.percent(level)
        let warning = isLow ? String(localized: "Battery low") : nil
        return MonitorReading(
            metric: .battery, value: value, caption: source(power), note: remaining(power, spoken: false),
            status: warning, isCritical: isLow, drawing: .charge(level),
            symbol: power.isPluggedIn ? "powerplug.fill" : "bolt.fill",
            spoken: [value, warning, source(power), remaining(power, spoken: true)].compactMap { $0 }.joined(separator: ", ")
        )
    }

    private static func source(_ power: PowerReading) -> String {
        if !power.isPluggedIn { return String(localized: "On battery") }
        if power.isCharging { return String(localized: "Charging") }
        return power.isCharged ? String(localized: "Charged") : String(localized: "Plugged in, not charging")
    }

    /// Only what macOS estimated. `nil` while it is still working it out.
    private static func remaining(_ power: PowerReading, spoken: Bool) -> String? {
        if let minutes = power.minutesToEmpty {
            return String(localized: "\(MonitorFormat.duration(minutes: minutes, spoken: spoken)) left")
        }
        if let minutes = power.minutesToFull {
            return String(localized: "\(MonitorFormat.duration(minutes: minutes, spoken: spoken)) to full")
        }
        return nil
    }

    // MARK: Details

    public static func detail(_ metric: MonitorMetric, from service: MetricsService) -> MonitorDetail {
        let reading = reading(metric, from: service, isLong: true)
        guard reading.state == .ready else { return MonitorDetail(reading: reading) }
        switch metric {
        case .cpu:
            return MonitorDetail(reading: reading, footnote: historyFootnote(.cpu, service))
        case .memory:
            return MonitorDetail(
                reading: reading, facts: memoryFacts(service), history: service.memoryHistory.values,
                historySpan: history(.memory, service, isLong: true).span, footnote: historyFootnote(.memory, service)
            )
        case .network:
            return MonitorDetail(
                reading: reading, facts: interfaceFacts(service),
                footnote: String(localized: "Counters of the interfaces. MONO sees no address, no site and no content.")
            )
        case .storage:
            return MonitorDetail(
                reading: reading, footnote: String(localized: "Local volumes the Finder shows. Read at most every 30 seconds.")
            )
        case .battery:
            return MonitorDetail(reading: reading, facts: batteryFacts(service))
        }
    }

    private static func historyFootnote(_ kind: MetricKind, _ service: MetricsService) -> String {
        let seconds = Int((service.interval(for: kind) ?? .seconds(2)).components.seconds)
        return String(
            localized: "\(MetricsService.historyCapacity) readings at most, one every \(seconds) s. In memory only; gone when nothing shows them."
        )
    }

    private static func memoryFacts(_ service: MetricsService) -> [MonitorFact] {
        guard let memory = service.memory else { return [] }
        return [
            MonitorFact(
                String(localized: "Available"), MonitorFormat.memory(memory.available).text,
                spoken: MonitorFormat.spokenMemory(memory.available)
            ),
            MonitorFact(
                String(localized: "Pressure"),
                memory.pressure.map(pressureWord) ?? String(localized: "No change reported by macOS")
            ),
        ]
    }

    /// The interfaces that carry something, and the one in use.
    private static func interfaceFacts(_ service: MetricsService) -> [MonitorFact] {
        let links = service.networkLinks
        return (service.network?.interfaces ?? [])
            .filter { $0.received + $0.sent > 0 || $0.name == links?.primary }
            .prefix(6)
            .map { rate in
                let title = rate.isPhysical ? links?.interfaces[rate.name]?.displayName : String(localized: "Tunnel")
                return MonitorFact(
                    title ?? rate.name, MonitorFormat.rate(rate.received).text, id: rate.name,
                    detail: rate.isPhysical
                        ? (title == nil ? nil : rate.name)
                        : "\(rate.name) · \(String(localized: "already counted above"))",
                    second: MonitorFormat.rate(rate.sent).text,
                    spoken: spokenRates(rate.received, rate.sent), isDimmed: !rate.isPhysical
                )
            }
    }

    private static func batteryFacts(_ service: MetricsService) -> [MonitorFact] {
        guard let power = service.power else { return [] }
        let isEstimated = !power.isPluggedIn || power.isCharging
        return [
            MonitorFact(
                String(localized: "Power source"),
                power.isPluggedIn ? String(localized: "Power adapter") : String(localized: "Battery")
            ),
            MonitorFact(String(localized: "State"), source(power)),
            MonitorFact(
                String(localized: "Time estimate"),
                remaining(power, spoken: false)
                    ?? (isEstimated ? String(localized: "macOS is working it out") : String(localized: "None while plugged in")),
                spoken: remaining(power, spoken: true)
            ),
            MonitorFact(
                String(localized: "Low Power Mode"), power.isLowPowerMode ? String(localized: "On") : String(localized: "Off")
            ),
        ]
    }

    // MARK: Menu bar

    /// The figure in a few characters: "42%", "13.1", "12.4 M". A dash
    /// while there is none.
    static func short(_ reading: MonitorReading) -> String {
        guard reading.state == .ready else { return "—" }
        switch reading.metric {
        case .cpu, .memory, .battery: return reading.value
        case .network: return "\(reading.value)\u{00A0}\(reading.unit?.prefix(1) ?? "")"
        case .storage: return "\(reading.value)\u{00A0}\(reading.unit ?? "")"
        }
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Observation

/// Where raw figures come from: the kernel in production, a script in tests.
@MainActor
public protocol MetricsSource: AnyObject {
    /// One entry per logical core. Empty when it cannot be read.
    func processorTicks() -> [ProcessorTicks]
    func memory() -> (used: UInt64, total: UInt64)?
    func volumes() -> [VolumeReading]
    func interfaces() -> [InterfaceCounters]
    /// Tells `handler` when macOS reports a change of memory pressure.
    func startPressure(_ handler: @escaping @MainActor (MemoryPressure) -> Void)
    func stopPressure()
    /// What macOS calls each interface, by BSD name.
    func interfaceInfo() -> [String: NetworkInterfaceInfo]
    /// BSD name of the interface connections go through. `nil`: no route.
    func primaryInterface() -> String?
    /// `nil` when it cannot be read; `hasBattery` is false on a desktop Mac.
    func power() -> PowerReading?
    /// Tells `handler` when something about the power sources changed.
    func startPower(_ handler: @escaping @MainActor () -> Void)
    func stopPower()
}

/// For a source that only has counters.
public extension MetricsSource {
    func interfaceInfo() -> [String: NetworkInterfaceInfo] { [:] }
    func primaryInterface() -> String? { nil }
    func power() -> PowerReading? { nil }
    func startPower(_ handler: @escaping @MainActor () -> Void) {}
    func stopPower() {}
}

/// What a consumer needs, and for how long. Released explicitly, or when
/// the last reference goes away.
@MainActor
public final class MetricsLease {
    fileprivate let token: UInt64
    private weak var service: MetricsService?

    fileprivate init(token: UInt64, service: MetricsService) {
        self.token = token
        self.service = service
    }

    public var isActive: Bool { service?.holds(token) ?? false }

    public func release() {
        service?.release(token)
        service = nil
    }

    deinit {
        let token = token
        guard let service else { return }
        Task { @MainActor in service.release(token) }
    }
}

/// The one reader of system metrics in MONO (D29). Monitor and the Island
/// observe it; neither reads the system itself.
///
/// It samples only while someone holds a lease, only the kinds that are
/// asked for, each at the pace of its most demanding consumer. With no lease
/// there is no timer, no observer and no history (D30).
@MainActor
@Observable
public final class MetricsService {
    /// Two minutes at the usual pace of two seconds.
    public static let historyCapacity = 60
    public static let minimumInterval: Duration = .seconds(1)
    /// Free space barely moves: never read more often than this.
    public static let storageInterval: Duration = .seconds(30)

    public private(set) var processor: ProcessorReading?
    public private(set) var memory: MemoryReading?
    /// The startup volume first.
    public private(set) var volumes: [VolumeReading] = []
    public private(set) var network: NetworkReading?
    /// Names of the interfaces and the one in use. `nil` before the first reading.
    public private(set) var networkLinks: NetworkLinks?
    public private(set) var power: PowerReading?

    /// The kinds asked for whose last reading failed. A kind that is only
    /// waiting for its first figure is not among them.
    public private(set) var unreadable: Set<MetricKind> = []

    public private(set) var processorHistory = MetricHistory<Double>(capacity: historyCapacity)
    public private(set) var memoryHistory = MetricHistory<Double>(capacity: historyCapacity)
    public private(set) var receivedHistory = MetricHistory<Double>(capacity: historyCapacity)
    public private(set) var sentHistory = MetricHistory<Double>(capacity: historyCapacity)

    public private(set) var isSuspended = false

    private struct Need {
        var kinds: Set<MetricKind>
        var interval: Duration
    }

    @ObservationIgnored private let source: any MetricsSource
    @ObservationIgnored private let now: @MainActor () -> Duration
    @ObservationIgnored private let runsTimer: Bool
    @ObservationIgnored private var needs: [UInt64: Need] = [:]
    @ObservationIgnored private var nextToken: UInt64 = 1
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var lastSample: [MetricKind: Duration] = [:]
    @ObservationIgnored private var previousTicks: [ProcessorTicks] = []
    @ObservationIgnored private var previousCounters: (at: Duration, values: [InterfaceCounters])?
    /// Physical interfaces present when the names were last read.
    @ObservationIgnored private var namedInterfaces: Set<String> = []
    @ObservationIgnored private var pressure: MemoryPressure?
    @ObservationIgnored private var listensToPressure = false
    @ObservationIgnored private var listensToPower = false

    /// - Parameters:
    ///   - now: time since any fixed point.
    ///   - runsTimer: tests pass `false` and call `sampleDue()`.
    public init(
        source: any MetricsSource,
        now: @escaping @MainActor () -> Duration = MetricsService.uptime(),
        runsTimer: Bool = true
    ) {
        self.source = source
        self.now = now
        self.runsTimer = runsTimer
    }

    public static func uptime() -> @MainActor () -> Duration {
        let start = ContinuousClock.now
        return { ContinuousClock.now - start }
    }

    // MARK: Leases

    public var activeKinds: Set<MetricKind> { needs.values.reduce(into: []) { $0.formUnion($1.kinds) } }
    public var leaseCount: Int { needs.count }
    /// Nothing runs and nothing is kept.
    public var isIdle: Bool { needs.isEmpty && loop == nil && !listensToPressure && !listensToPower }
    public var isSampling: Bool { loop != nil }

    public func lease(_ kinds: Set<MetricKind>, every interval: Duration = .seconds(2)) -> MetricsLease {
        let token = nextToken
        nextToken += 1
        needs[token] = Need(kinds: kinds, interval: max(interval, Self.minimumInterval))
        needsDidChange()
        return MetricsLease(token: token, service: self)
    }

    fileprivate func holds(_ token: UInt64) -> Bool { needs[token] != nil }

    fileprivate func release(_ token: UInt64) {
        guard needs.removeValue(forKey: token) != nil else { return }
        needsDidChange()
    }

    /// How often a kind is read now. `nil` when nobody asks for it.
    public func interval(for kind: MetricKind) -> Duration? {
        guard let asked = needs.values.filter({ $0.kinds.contains(kind) }).map(\.interval).min() else { return nil }
        return kind == .storage ? max(asked, Self.storageInterval) : asked
    }

    private func needsDidChange() {
        let active = activeKinds
        for kind in MetricKind.allCases where !active.contains(kind) { forget(kind) }
        let wantsPressure = active.contains(.memory) && !isSuspended
        if wantsPressure, !listensToPressure {
            listensToPressure = true
            source.startPressure { [weak self] in self?.pressureDidChange($0) }
        } else if !wantsPressure, listensToPressure {
            listensToPressure = false
            source.stopPressure()
        }
        let wantsPower = active.contains(.power) && !isSuspended
        if wantsPower, !listensToPower {
            listensToPower = true
            source.startPower { [weak self] in self?.readPower() }
            readPower()
        } else if !wantsPower, listensToPower {
            listensToPower = false
            source.stopPower()
        }
        restartLoop()
    }

    // MARK: Sleep

    public func suspend() {
        guard !isSuspended else { return }
        isSuspended = true
        needsDidChange()
    }

    /// The counters read before sleep are dropped: a rate over the hours
    /// asleep would be a true average and a false reading.
    public func resume() {
        guard isSuspended else { return }
        isSuspended = false
        previousTicks = []
        previousCounters = nil
        lastSample = [:]
        needsDidChange()
    }

    // MARK: Sampling

    private func restartLoop() {
        loop?.cancel()
        loop = nil
        guard !isSuspended, activeKinds.contains(where: { $0 != .power }) else { return }
        // At once, so a surface that opens has figures on its first frame.
        sampleDue()
        guard runsTimer else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let pause = self?.untilNextSample() else { return }
                try? await Task.sleep(for: pause, tolerance: pause / 10)
                guard !Task.isCancelled else { return }
                self?.sampleDue()
            }
        }
    }

    /// Usage and rates need two readings: the second comes early, so that
    /// they appear promptly.
    private static let secondReading: Duration = .milliseconds(600)

    private func dueDate(of kind: MetricKind) -> Duration? {
        guard kind != .power, let interval = interval(for: kind) else { return nil }
        guard let last = lastSample[kind] else { return .zero }
        let isFirst = (kind == .cpu && processor == nil) || (kind == .network && network == nil)
        return last + (isFirst ? min(Self.secondReading, interval) : interval)
    }

    private func untilNextSample() -> Duration? {
        guard let due = MetricKind.allCases.compactMap({ dueDate(of: $0) }).min() else { return nil }
        return max(due - now(), .milliseconds(50))
    }

    /// Reads the kinds whose time has come. The timer's tolerance is allowed
    /// for, so that kinds asked at one pace are read together.
    public func sampleDue() {
        guard !isSuspended else { return }
        let time = now()
        for kind in MetricKind.allCases {
            guard let due = dueDate(of: kind), due <= time + .milliseconds(50) else { continue }
            lastSample[kind] = time
            sample(kind, at: time)
        }
    }

    private func sample(_ kind: MetricKind, at time: Duration) {
        switch kind {
        case .cpu: sampleProcessor()
        case .memory: sampleMemory()
        case .storage:
            let read = source.volumes()
            if volumes != read { volumes = read }
            note(.storage, isReadable: !read.isEmpty)
        case .network: sampleNetwork(at: time)
        case .power: break
        }
    }

    /// Written only when it changes: a write wakes the views that read it.
    private func note(_ kind: MetricKind, isReadable: Bool) {
        if isReadable, unreadable.contains(kind) { unreadable.remove(kind) }
        if !isReadable, !unreadable.contains(kind) { unreadable.insert(kind) }
    }

    private func readPower() {
        guard listensToPower else { return }
        let reading = source.power()
        if power != reading { power = reading }
        note(.power, isReadable: reading != nil)
    }

    private func sampleProcessor() {
        let ticks = source.processorTicks()
        defer { previousTicks = ticks }
        note(.cpu, isReadable: !ticks.isEmpty)
        if ticks.isEmpty, processor != nil { processor = nil }
        guard !ticks.isEmpty, ticks.count == previousTicks.count else { return }
        func sum(_ all: [ProcessorTicks]) -> ProcessorTicks {
            all.reduce(ProcessorTicks(busy: 0, idle: 0)) {
                ProcessorTicks(busy: $0.busy + $1.busy, idle: $0.idle + $1.idle)
            }
        }
        guard let usage = ProcessorTicks.usage(from: sum(previousTicks), to: sum(ticks)) else { return }
        let cores = zip(previousTicks, ticks).map { ProcessorTicks.usage(from: $0, to: $1) ?? 0 }
        let reading = ProcessorReading(usage: usage, cores: cores)
        if processor != reading { processor = reading }
        processorHistory.append(usage)
    }

    private func sampleMemory() {
        guard let read = source.memory() else {
            if memory != nil { memory = nil }
            note(.memory, isReadable: false)
            return
        }
        note(.memory, isReadable: true)
        let reading = MemoryReading(used: read.used, total: read.total, pressure: pressure)
        if memory != reading { memory = reading }
        memoryHistory.append(reading.fraction)
    }

    private func pressureDidChange(_ level: MemoryPressure) {
        guard listensToPressure else { return }
        pressure = level
        if memory != nil { memory?.pressure = level }
    }

    private func sampleNetwork(at time: Duration) {
        let counters = source.interfaces()
        defer { previousCounters = (time, counters) }
        note(.network, isReadable: !counters.isEmpty)
        readLinks(for: counters)
        if counters.isEmpty, network != nil { network = nil }
        guard let previous = previousCounters else { return }
        let elapsed = (time - previous.at).components
        let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        guard let reading = NetworkReading.rates(from: previous.values, to: counters, seconds: seconds) else { return }
        if network != reading { network = reading }
        receivedHistory.append(reading.received)
        sentHistory.append(reading.sent)
    }

    /// The names are asked again only when an interface has no name yet:
    /// they do not change under a cable that stays plugged in.
    private func readLinks(for counters: [InterfaceCounters]) {
        var links = networkLinks ?? NetworkLinks()
        let physical = Set(counters.lazy.filter(\.isPhysical).map(\.name))
        if networkLinks == nil || !physical.isSubset(of: namedInterfaces) {
            links.interfaces = source.interfaceInfo()
            namedInterfaces = physical
        }
        links.primary = source.primaryInterface()
        if networkLinks != links { networkLinks = links }
    }

    /// Nobody reads this kind any more: its figures would only get old.
    private func forget(_ kind: MetricKind) {
        note(kind, isReadable: true)
        if kind == .power, power != nil { power = nil }
        guard lastSample.removeValue(forKey: kind) != nil else { return }
        switch kind {
        case .cpu:
            processor = nil
            previousTicks = []
            processorHistory.removeAll()
        case .memory:
            memory = nil
            pressure = nil
            memoryHistory.removeAll()
        case .storage:
            volumes = []
        case .power: break
        case .network:
            network = nil
            networkLinks = nil
            namedInterfaces = []
            previousCounters = nil
            receivedHistory.removeAll()
            sentHistory.removeAll()
        }
    }
}

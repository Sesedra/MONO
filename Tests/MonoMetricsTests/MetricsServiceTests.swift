// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
@testable import MonoMetrics
import Testing

@MainActor
private final class FakeSource: MetricsSource {
    var ticks: [ProcessorTicks] = []
    var used: UInt64? = 4
    var mounted: [VolumeReading] = []
    var counters: [InterfaceCounters] = []
    private(set) var reads: [MetricKind: Int] = [:]
    private(set) var pressure: (@MainActor (MemoryPressure) -> Void)?

    func processorTicks() -> [ProcessorTicks] { reads[.cpu, default: 0] += 1; return ticks }
    func memory() -> (used: UInt64, total: UInt64)? { reads[.memory, default: 0] += 1; return used.map { ($0, 16) } }
    func volumes() -> [VolumeReading] { reads[.storage, default: 0] += 1; return mounted }
    func interfaces() -> [InterfaceCounters] { reads[.network, default: 0] += 1; return counters }
    func startPressure(_ handler: @escaping @MainActor (MemoryPressure) -> Void) { pressure = handler }
    func stopPressure() { pressure = nil }

    var names: [String: NetworkInterfaceInfo] = [:]
    var primary: String?
    var battery: PowerReading?
    private(set) var nameReads = 0
    private(set) var powerChanged: (@MainActor () -> Void)?
    func interfaceInfo() -> [String: NetworkInterfaceInfo] { nameReads += 1; return names }
    func primaryInterface() -> String? { primary }
    func power() -> PowerReading? { reads[.power, default: 0] += 1; return battery }
    func startPower(_ handler: @escaping @MainActor () -> Void) { powerChanged = handler }
    func stopPower() { powerChanged = nil }
}

@MainActor
private final class Rig {
    let source = FakeSource()
    var time: Duration = .zero
    private(set) var service: MetricsService!

    init() { service = MetricsService(source: source, now: { [unowned self] in time }, runsTimer: false) }

    func advance(_ duration: Duration) {
        time += duration
        service.sampleDue()
    }
}

@Suite("Metrics service")
@MainActor
struct MetricsServiceTests {
    @Test("nobody asks: nothing is read; the last release forgets everything")
    func idle() {
        let rig = Rig()
        rig.advance(.seconds(10))
        #expect(rig.source.reads.isEmpty && rig.service.isIdle)
        let lease = rig.service.lease([.memory])
        #expect(rig.service.memory?.used == 4 && lease.isActive && rig.source.pressure != nil)
        #expect(rig.source.reads == [.memory: 1], "only what was asked for")
        lease.release()
        lease.release()
        #expect(rig.service.memory == nil && rig.service.memoryHistory.values.isEmpty)
        #expect(rig.service.isIdle && rig.source.pressure == nil && !lease.isActive)
    }

    @Test("two consumers, one reading, at the pace of the more demanding; the other goes on when one leaves")
    func shared() {
        let rig = Rig()
        let island = rig.service.lease([.memory], every: .seconds(4))
        let monitor = rig.service.lease([.memory, .storage], every: .seconds(2))
        let before = rig.source.reads[.memory] ?? 0
        #expect(before == 1, "the second consumer finds a fresh figure")
        for _ in 0..<4 { rig.advance(.seconds(1)) }
        #expect(rig.source.reads[.memory] == before + 2)
        monitor.release()
        #expect(rig.service.interval(for: .memory) == .seconds(4) && rig.service.interval(for: .storage) == nil)
        #expect(rig.service.memory != nil, "the Island still has its figure")
        for _ in 0..<4 { rig.advance(.seconds(1)) }
        #expect(rig.source.reads[.memory] == before + 3)
        island.release()
        #expect(rig.service.isIdle)
    }

    @Test("a lease dropped without being released ends too")
    func droppedLease() async {
        let rig = Rig()
        var lease: MetricsLease? = rig.service.lease([.cpu])
        #expect(lease?.isActive == true)
        lease = nil
        for _ in 0..<200 where !rig.service.isIdle { await Task.yield() }
        #expect(rig.service.isIdle)
    }

    @Test("processor: two readings to say anything, a second one early, per core and overall")
    func processor() {
        let rig = Rig()
        rig.source.ticks = [.init(busy: 100, idle: 100), .init(busy: 100, idle: 100)]
        let lease = rig.service.lease([.cpu])
        #expect(rig.service.processor == nil && rig.service.processorHistory.values.isEmpty)
        rig.source.ticks = [.init(busy: 200, idle: 100), .init(busy: 100, idle: 200)]
        rig.advance(.milliseconds(600))
        #expect(rig.service.processor == ProcessorReading(usage: 0.5, cores: [1, 0]))
        rig.source.ticks = [.init(busy: 10, idle: 10), .init(busy: 10, idle: 10)]
        rig.advance(.seconds(2))
        #expect(rig.service.processor?.usage == 0.5, "counters that went backwards say nothing")
        lease.release()
    }

    @Test("the history is bounded")
    func bounded() {
        let rig = Rig()
        let lease = rig.service.lease([.memory], every: .zero)
        #expect(rig.service.interval(for: .memory) == MetricsService.minimumInterval)
        for _ in 0..<200 { rig.advance(.seconds(1)) }
        #expect(rig.service.memoryHistory.values.count == MetricsService.historyCapacity)
        lease.release()
    }

    @Test("storage is read twice a minute at most")
    func storage() {
        let rig = Rig()
        let lease = rig.service.lease([.storage], every: .seconds(1))
        for _ in 0..<60 { rig.advance(.seconds(1)) }
        #expect(rig.source.reads[.storage] == 3)
        lease.release()
    }

    @Test("network: rates over the real elapsed time; an interface that appears or restarts makes no burst; tunnels are not added")
    func network() {
        let rig = Rig()
        rig.source.counters = [.init(name: "en0", received: 1_000, sent: 0)]
        let lease = rig.service.lease([.network])
        rig.source.counters = [
            .init(name: "en0", received: 5_000, sent: 2_000), .init(name: "en7", received: 9_000_000, sent: 0),
        ]
        rig.advance(.seconds(2))
        #expect(rig.service.network?.interfaces.map(\.name) == ["en0"])
        #expect(rig.service.network?.received == 2_000 && rig.service.network?.sent == 1_000)
        rig.source.counters = [
            .init(name: "en0", received: 10, sent: 10), .init(name: "en7", received: 9_000_200, sent: 0),
            .init(name: "utun3", received: 50, sent: 0, isPhysical: false),
        ]
        rig.advance(.seconds(2))
        #expect(rig.service.network?.interfaces.map(\.name) == ["en7"])
        rig.source.counters[1].received += 200
        rig.source.counters[2].received += 400
        rig.advance(.seconds(2))
        #expect(rig.service.network?.interfaces.count == 3 && rig.service.network?.received == 100)
        lease.release()
    }

    @Test("sleep: nothing is read, and waking does not average over the night")
    func sleep() {
        let rig = Rig()
        rig.source.counters = [.init(name: "en0", received: 0, sent: 0)]
        let lease = rig.service.lease([.network, .memory])
        rig.advance(.seconds(2))
        rig.service.suspend()
        let reads = rig.source.reads
        rig.advance(.seconds(30_000))
        #expect(rig.source.reads == reads && rig.source.pressure == nil)
        let samples = rig.service.receivedHistory.values.count
        rig.source.counters[0].received = 4_000_000_000
        rig.service.resume()
        #expect(rig.service.receivedHistory.values.count == samples, "one reading makes no rate")
        #expect(rig.source.pressure != nil)
        lease.release()
    }

    @Test("memory pressure is unknown until macOS says something")
    func pressure() {
        let rig = Rig()
        let lease = rig.service.lease([.memory])
        #expect(rig.service.memory?.pressure == nil)
        rig.source.pressure?(.warning)
        #expect(rig.service.memory?.pressure == .warning)
        rig.advance(.seconds(2))
        #expect(rig.service.memory?.pressure == .warning)
        rig.source.used = nil
        rig.advance(.seconds(2))
        #expect(rig.service.memory == nil, "unreadable is not zero")
        lease.release()
    }

    @Test("power is pushed: no timer, no second reading until the system says so; it stops with the lease and with sleep")
    func power() {
        let rig = Rig()
        rig.source.battery = PowerReading(hasBattery: true, level: 0.6, isPluggedIn: false)
        let live = MetricsService(source: rig.source)
        let alone = live.lease([.power])
        #expect(!live.isSampling && live.power?.level == 0.6 && !live.isIdle)
        alone.release()
        #expect(live.isIdle && live.power == nil && rig.source.powerChanged == nil)

        let lease = rig.service.lease([.power, .memory])
        let reads = rig.source.reads[.power]
        for _ in 0..<20 { rig.advance(.seconds(1)) }
        #expect(rig.source.reads[.power] == reads)
        rig.source.battery?.level = 0.59
        rig.source.powerChanged?()
        #expect(rig.service.power?.level == 0.59)
        rig.service.suspend()
        #expect(rig.source.powerChanged == nil && rig.service.power != nil)
        rig.source.battery?.level = 0.5
        rig.service.resume()
        #expect(rig.service.power?.level == 0.5, "read again on waking")
        lease.release()
        #expect(rig.service.isIdle)
    }

    @Test("a reading that fails is told apart from one that is on its way")
    func unreadable() {
        let rig = Rig()
        rig.source.ticks = [.init(busy: 1, idle: 1)]
        rig.source.used = nil
        let lease = rig.service.lease([.cpu, .memory, .storage, .power])
        #expect(rig.service.processor == nil && rig.service.unreadable == [.memory, .storage, .power])
        rig.source.used = 4
        rig.source.ticks = []
        rig.advance(.seconds(2))
        #expect(rig.service.unreadable == [.cpu, .storage, .power])
        lease.release()
        #expect(rig.service.unreadable.isEmpty)
    }

    @Test("interfaces are named once, and again when a new one appears; the primary one is followed")
    func links() {
        let rig = Rig()
        rig.source.counters = [.init(name: "en0", received: 0, sent: 0)]
        rig.source.names = ["en0": .init(displayName: "Wi-Fi", kind: .wifi)]
        rig.source.primary = "en0"
        let lease = rig.service.lease([.network])
        for _ in 0..<5 { rig.advance(.seconds(2)) }
        #expect(rig.source.nameReads == 1 && rig.service.networkLinks?.primary == "en0")
        #expect(rig.service.networkLinks?.interfaces["en0"]?.displayName == "Wi-Fi")
        rig.source.counters.append(.init(name: "en7", received: 0, sent: 0))
        rig.source.primary = nil
        rig.advance(.seconds(2))
        rig.advance(.seconds(2))
        #expect(rig.source.nameReads == 2 && rig.service.networkLinks?.primary == nil)
        lease.release()
        #expect(rig.service.networkLinks == nil)
    }

    @Test("power sources: battery, adapter, estimates still being computed, no battery")
    func powerParsing() {
        let battery: [String: Any] = [
            "Type": "InternalBattery", "Is Present": true, "Current Capacity": 61, "Max Capacity": 100,
            "Power Source State": "Battery Power", "Is Charging": false, "Time to Empty": 215, "Time to Full Charge": 0,
        ]
        let running = PowerReading.parse([battery], isLowPowerMode: false)
        #expect(running == PowerReading(hasBattery: true, level: 0.61, isPluggedIn: false, minutesToEmpty: 215))
        let charging = battery.merging(
            ["Power Source State": "AC Power", "Is Charging": true, "Time to Full Charge": -1]
        ) { $1 }
        let estimating = PowerReading.parse([["Type": "UPS"], charging], isLowPowerMode: true)
        #expect(estimating.isCharging && estimating.isPluggedIn && estimating.isLowPowerMode)
        #expect(estimating.minutesToFull == nil && estimating.minutesToEmpty == nil)
        #expect(PowerReading.parse([], isLowPowerMode: false) == PowerReading(hasBattery: false))
    }

    @Test("real: this Mac answers with plausible figures")
    func realSource() throws {
        let source = SystemMetricsSource()
        #expect(source.processorTicks().count == ProcessInfo.processInfo.processorCount)
        let memory = try #require(source.memory())
        #expect(memory.used > 0 && memory.used < memory.total)
        let volumes = source.volumes()
        #expect(volumes.first?.isStartup == true && volumes.allSatisfy { $0.available <= $0.total })
        #expect(!source.interfaces().contains { $0.name.hasPrefix("lo") })
        let power = try #require(source.power())
        #expect(power.level.map { (0...1).contains($0) } ?? !power.hasBattery)
        let names = source.interfaceInfo()
        #expect(names.keys.contains { SystemMetricsSource.isPhysical($0) } && names.values.contains { $0.displayName != nil })
        #expect(SystemMetricsSource.isPhysical("en0") && !SystemMetricsSource.isPhysical("en") && !SystemMetricsSource.isPhysical("utun0"))
    }

    @Test("real: the timer samples, and stops with the lease")
    func timer() async {
        let source = FakeSource()
        let service = MetricsService(source: source)
        let lease = service.lease([.cpu])
        #expect(service.isSampling)
        let deadline = ContinuousClock.now + .seconds(60)
        while source.reads[.cpu, default: 0] < 2, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(source.reads[.cpu, default: 0] >= 2)
        lease.release()
        #expect(!service.isSampling && service.isIdle)
    }
}

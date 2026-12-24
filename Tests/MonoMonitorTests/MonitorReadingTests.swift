// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoDesignSystem
import MonoMetrics
@testable import MonoMonitor
import Testing

@Suite("Monitor readings")
@MainActor
struct MonitorReadingTests {
    /// Compares figures whatever the region's separators and spaces are.
    private func plain(_ text: String?) -> String {
        (text ?? "nil").replacingOccurrences(of: ",", with: ".")
            .filter { !$0.isWhitespace && $0 != "\u{00A0}" && $0 != "\u{202F}" }
    }

    @Test("before the second reading, processor and network say they are collecting; the others already answer")
    func collecting() {
        let rig = Rig()
        let lease = rig.metrics.lease(Set(MetricKind.allCases))
        let states = Dictionary(uniqueKeysWithValues: MonitorMetric.allCases.map { ($0, MonitorReader.reading($0, from: rig.metrics).state) })
        #expect(states == [.cpu: .collecting, .network: .collecting, .memory: .ready, .storage: .ready, .battery: .ready])
        #expect(MonitorReader.reading(.cpu, from: rig.metrics).value == "—")
        lease.release()
    }

    @Test("processor and network after two readings")
    func ready() {
        let rig = Rig()
        let lease = rig.metrics.lease([.cpu, .network])
        rig.source.ticks = [.init(busy: 80, idle: 20), .init(busy: 20, idle: 80)]
        rig.source.counters = [
            .init(name: "en0", received: 24_800_000, sent: 2_200_000),
            .init(name: "utun4", received: 0, sent: 0, isPhysical: false),
        ]
        rig.advance()
        let cpu = MonitorReader.reading(.cpu, from: rig.metrics)
        #expect(plain(cpu.value) == "50%" && cpu.cores == [0.8, 0.2] && cpu.drawing == .activity([0.5], capacity: 30))
        #expect(plain(cpu.spoken).contains("80%"))
        let network = MonitorReader.reading(.network, from: rig.metrics)
        #expect(plain(network.value) == "12.4" && network.caption == "Wi-Fi · en0" && network.symbol == "wifi")
        #expect(network.spoken.count > 40 && !network.spoken.contains("/s"), "words for VoiceOver: \(network.spoken)")

        rig.source.counters[0].received += 1_000
        rig.source.counters[1].received += 1_000
        rig.advance()
        let facts = MonitorReader.detail(.network, from: rig.metrics).facts
        #expect(facts.map(\.id) == ["en0", "utun4"] && facts.map(\.isDimmed) == [false, true])
        rig.source.primary = nil
        rig.advance()
        #expect(MonitorReader.reading(.network, from: rig.metrics).symbol == "network.slash")
        lease.release()
    }

    @Test("the time axis says the time the drawing covers, at any pace")
    func span() {
        for (seconds, count, minutes) in [(1, 60, 1), (2, 30, 1), (5, 12, 1)] {
            let rig = Rig()
            let lease = rig.metrics.lease([.cpu], every: .seconds(seconds))
            let short = MonitorReader.history(.cpu, rig.metrics, isLong: false)
            #expect(short.count == count && short.span.contains("\(minutes)"))
            #expect(MonitorReader.history(.cpu, rig.metrics, isLong: true).span.contains("\(seconds)"), "60 readings")
            lease.release()
        }
    }

    @Test("memory: no pressure is claimed until macOS reports one; critical is red and said")
    func memory() {
        let rig = Rig()
        let lease = rig.metrics.lease([.memory])
        var reading = MonitorReader.reading(.memory, from: rig.metrics)
        #expect(plain(reading.value) == "13.1" && reading.status == nil && reading.hue == .memory)
        rig.source.pressure?(.critical)
        reading = MonitorReader.reading(.memory, from: rig.metrics)
        #expect(reading.hue == .alert && reading.status != nil && reading.spoken.contains(reading.status ?? "?"))
        lease.release()
    }

    @Test("battery: none, low, estimating, charging")
    func battery() {
        let rig = Rig()
        let model = MonitorPanelModel(metrics: rig.metrics, settings: rig.settings, announce: { _ in })
        func read(_ power: PowerReading?) -> MonitorReading {
            rig.source.battery = power
            let lease = rig.metrics.lease([.power])
            defer { lease.release() }
            #expect(model.visibleMetrics.contains(.battery) == (power?.hasBattery != false))
            return MonitorReader.reading(.battery, from: rig.metrics)
        }
        #expect(read(PowerReading(hasBattery: false)).state == .unavailable)
        #expect(read(nil).state == .failed)
        let low = read(PowerReading(hasBattery: true, level: 0.08, isPluggedIn: false))
        #expect(low.isCritical && low.status != nil && low.note == nil, "no estimate is made up")
        #expect(!read(PowerReading(hasBattery: true, level: 0.08, isPluggedIn: true)).isCritical)
        let charging = read(PowerReading(hasBattery: true, level: 0.5, isCharging: true, minutesToFull: 70))
        #expect(charging.note?.contains("1") == true && charging.symbol == "powerplug.fill")
    }

    @Test("storage: free space first, almost full in words, several volumes all said")
    func storage() {
        let rig = Rig()
        rig.source.disks = [
            VolumeReading(id: "/", name: "Startup", available: 9_000_000_000, total: 494_000_000_000, isStartup: true),
            VolumeReading(id: "/Volumes/B", name: "Archive", available: 1_300_000_000_000, total: 2_000_000_000_000, isStartup: false),
        ]
        let lease = rig.metrics.lease([.storage])
        let reading = MonitorReader.reading(.storage, from: rig.metrics)
        #expect(plain(reading.value) == "9" && reading.isCritical && reading.note != nil)
        #expect(plain(reading.volumes[1].value) == "1.3" && reading.spoken.contains("Archive"))
        lease.release()
    }

    @Test("one metric that fails says so, the others go on")
    func failure() {
        let rig = Rig()
        rig.source.used = nil
        let lease = rig.metrics.lease([.memory, .storage])
        let memory = MonitorReader.reading(.memory, from: rig.metrics)
        #expect(memory.state == .failed && memory.hue == .neutral && memory.value == "—" && memory.note != nil)
        #expect(MonitorReader.reading(.storage, from: rig.metrics).state == .ready)
        #expect(MonitorReader.detail(.memory, from: rig.metrics).facts.isEmpty)
        lease.release()
    }

    @Test("numbers: unit changes, tenths, zero")
    func numbers() {
        #expect(plain(MonitorFormat.rate(0).value) == "0")
        #expect(plain(MonitorFormat.rate(999_400).value) == "999" && plain(MonitorFormat.rate(999_600).value) == "1.0")
        #expect(plain(MonitorFormat.rate(13_000_000).value) == "13.0", "a rate keeps its width")
        #expect(plain(MonitorFormat.memoryTotal(17_179_869_184).value) == "16")
        #expect(plain(MonitorFormat.storage(2_000_000_000_000).value) == "2")
        #expect(MonitorFormat.clamped(.nan) == 0 && MonitorFormat.clamped(2) == 1)
    }

    @Test("real: this Mac, through the real source, gives every metric a figure")
    func real() async throws {
        let service = MetricsService(source: SystemMetricsSource())
        let lease = service.lease(Set(MetricKind.allCases), every: .seconds(1))
        let deadline = ContinuousClock.now + .seconds(60)
        while service.processor == nil || service.network == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        for metric in MonitorMetric.allCases {
            let detail = MonitorReader.detail(metric, from: service)
            let isDesktop = metric == .battery && service.power?.hasBattery == false
            #expect(detail.reading.state == (isDesktop ? .unavailable : .ready), "\(metric)")
            #expect(!detail.reading.spoken.isEmpty)
            print("real", metric, detail.reading.value, detail.reading.unit ?? "", "|", detail.reading.spoken.replacingOccurrences(of: "\n", with: " "))
        }
        lease.release()
        #expect(service.isIdle)
    }
}

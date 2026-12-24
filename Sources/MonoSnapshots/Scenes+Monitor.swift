// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoApp
import MonoCore
import MonoDesignSystem
import MonoMetrics
import MonoMonitor
import SwiftUI

// Scenes for: monitor. The figures are synthetic: they come from a scripted
// source through the real service and the real view models, never from this
// Mac.

@MainActor
private final class ScriptedMetrics: MetricsSource {
    var step = 0
    var coreCount = 8
    var battery: PowerReading? = PowerReading(hasBattery: true, level: 0.61, isPluggedIn: false, minutesToEmpty: 215)
    var usedMemory: UInt64 = 14_066_000_000
    var hasNetwork = true
    var disks = [
        VolumeReading(id: "/", name: "Macintosh HD", available: 393_000_000_000, total: 494_000_000_000, isStartup: true),
        VolumeReading(id: "/Volumes/A", name: "Archive", available: 520_000_000_000, total: 2_000_000_000_000, isStartup: false),
    ]
    private(set) var pressure: (@MainActor (MemoryPressure) -> Void)?
    private var ticks: [ProcessorTicks] = []
    private var counters = [
        InterfaceCounters(name: "en0", received: 0, sent: 0), InterfaceCounters(name: "en7", received: 0, sent: 0),
        InterfaceCounters(name: "utun4", received: 0, sent: 0, isPhysical: false),
    ]

    func advance() {
        step += 1
        let wave = 0.5 + 0.5 * sin(Double(step) / 5)
        if ticks.isEmpty { ticks = Array(repeating: ProcessorTicks(busy: 0, idle: 0), count: coreCount) }
        for core in ticks.indices {
            let busy = UInt64(max(4, (0.2 + 0.6 * wave) * 1_000 * (1 - Double(core) / Double(coreCount + 2))))
            ticks[core].busy += busy
            ticks[core].idle += 1_000 - busy
        }
        let received = 4_000_000 + 9_000_000 * wave * (step % 3 == 0 ? 0.8 : 1)
        counters[0].received += UInt64(received * 2)
        counters[0].sent += UInt64(2_200_000 + 400_000 * cos(Double(step)))
        counters[2].received += 4_000_000
        counters[2].sent += 400_000
    }

    func processorTicks() -> [ProcessorTicks] { ticks }
    func memory() -> (used: UInt64, total: UInt64)? { (usedMemory, 17_179_869_184) }
    func volumes() -> [VolumeReading] { disks }
    func interfaces() -> [InterfaceCounters] { hasNetwork ? counters : [] }
    func startPressure(_ handler: @escaping @MainActor (MemoryPressure) -> Void) { pressure = handler }
    func stopPressure() { pressure = nil }
    func interfaceInfo() -> [String: NetworkInterfaceInfo] {
        ["en0": .init(displayName: "Wi-Fi", kind: .wifi), "en7": .init(displayName: "Ethernet", kind: .wired)]
    }
    func primaryInterface() -> String? { "en0" }
    func power() -> PowerReading? { battery }
}

/// A service that has been read for a while, and what observes it.
@MainActor
private final class MonitorFixture {
    private static var live: [MonitorFixture] = []

    let source = ScriptedMetrics()
    let settings = MonitorSettings(store: InMemoryPreferences())
    private(set) var service: MetricsService!
    private var time: Duration = .zero
    private var lease: MetricsLease?

    init(readings: Int = 70, pressure: MemoryPressure? = .normal, _ configure: (ScriptedMetrics) -> Void = { _ in }) {
        configure(source)
        source.advance()
        service = MetricsService(source: source, now: { [unowned self] in time }, runsTimer: false)
        lease = service.lease(Set(MetricKind.allCases), every: .seconds(2))
        for _ in 0..<readings {
            source.advance()
            time += .seconds(2)
            service.sampleDue()
        }
        if let pressure { source.pressure?(pressure) }
        Self.live.append(self)
    }

    func panel(_ detail: MonitorMetric? = nil, cursor: Bool = false) -> some View {
        let model = MonitorPanelModel(metrics: service, settings: settings, detail: detail, announce: { _ in })
        model.openSettings = {}
        if cursor { _ = model.handle(.next); _ = model.handle(.next) }
        return MonitorPanelView(model: model).padding(32)
    }

    func island() -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                MonitorIslandPreview(MonitorReader.reading(.cpu, from: service))
                MonitorIslandPreview(MonitorReader.reading(.memory, from: service))
            }
            HStack(spacing: 8) {
                MonitorIslandPreview(MonitorReader.reading(.network, from: service))
                MonitorIslandPreview(MonitorReader.reading(.storage, from: service))
            }
        }
        .padding(18)
        .background(Color.black)
    }
}

extension SnapshotScenes {
    static var monitor: [SnapshotScene] {
        [
            SnapshotScene("monitor-panel") { MonitorFixture().panel(cursor: true) },
            SnapshotScene("monitor-collecting", schemes: [.dark]) { MonitorFixture(readings: 0, pressure: nil).panel() },
            SnapshotScene("monitor-desktop", schemes: [.dark]) {
                MonitorFixture(pressure: nil) {
                    $0.battery = PowerReading(hasBattery: false)
                    $0.coreCount = 24
                    $0.disks.append(VolumeReading(
                        id: "/Volumes/P", name: "Projects", available: 550_000_000_000, total: 1_000_000_000_000, isStartup: false
                    ))
                }.panel()
            },
            SnapshotScene("monitor-alerts", schemes: [.dark]) {
                MonitorFixture(pressure: .critical) {
                    $0.hasNetwork = false
                    $0.usedMemory = 16_900_000_000
                    $0.battery = PowerReading(hasBattery: true, level: 0.08, isPluggedIn: false, minutesToEmpty: 19)
                    $0.disks = [VolumeReading(id: "/", name: "Macintosh HD", available: 9_000_000_000, total: 494_000_000_000, isStartup: true)]
                }.panel()
            },
            SnapshotScene("monitor-charging", schemes: [.dark]) {
                MonitorFixture(pressure: .warning) {
                    $0.battery = PowerReading(hasBattery: true, level: 0.61, isCharging: true, minutesToFull: 70)
                }.panel()
            },
        ] + MonitorMetric.allCases.map { metric in
            SnapshotScene("monitor-detail-\(metric.rawValue)", schemes: metric == .cpu ? [.dark, .light] : [.dark]) {
                MonitorFixture().panel(metric)
            }
        } + [
            SnapshotScene("monitor-island", schemes: [.dark]) { MonitorFixture().island() },
            SnapshotScene("monitor-island-collecting", schemes: [.dark]) { MonitorFixture(readings: 0, pressure: nil).island() },
            SnapshotScene("monitor-menubar") {
                let service = MonitorFixture().service!
                VStack(alignment: .trailing, spacing: 12) {
                    MonitorMenuBarPreview([MonitorReader.reading(.cpu, from: service)])
                    MonitorMenuBarPreview([.cpu, .memory, .network].map { MonitorReader.reading($0, from: service) })
                    MonitorMenuBarPreview([.storage, .battery].map { MonitorReader.reading($0, from: service) })
                    MonitorMenuBarPreview([.cpu, .network].map { MonitorReader.reading($0, from: MonitorFixture(readings: 0).service) })
                }
                .padding(16)
            },
            SnapshotScene("monitor-settings", size: CGSize(width: 560, height: 700)) {
                MonitorPane(settings: MonitorSettings(store: InMemoryPreferences()))
            },
        ]
    }
}

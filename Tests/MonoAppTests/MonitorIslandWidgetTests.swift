// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

@testable import MonoApp
import MonoCore
import MonoIsland
import MonoMetrics
import MonoMonitor
import Testing

@Suite("Monitor on the Island")
@MainActor
struct MonitorIslandWidgetTests {
    private final class Source: MetricsSource {
        var used: UInt64? = 4
        func processorTicks() -> [ProcessorTicks] { [.init(busy: 1, idle: 1)] }
        func memory() -> (used: UInt64, total: UInt64)? { used.map { ($0, 16) } }
        func volumes() -> [VolumeReading] { [] }
        func interfaces() -> [InterfaceCounters] { [] }
        func startPressure(_ handler: @escaping @MainActor (MemoryPressure) -> Void) {}
        func stopPressure() {}
    }

    @Test("each widget leases its own metric, only while the Island is open")
    func lifetime() {
        let service = MetricsService(source: Source(), runsTimer: false)
        let widgets = MonitorIslandWidget.all(service: service, monitor: nil)
        #expect(widgets.map(\.id.rawValue) == ["monitor.cpu", "monitor.memory", "monitor.network", "monitor.storage"])
        #expect(widgets.map(\.priority) == widgets.map(\.priority).sorted(by: >))
        let memory = widgets[1]
        memory.setVisible(true)
        #expect(service.isIdle && memory.availability == .loading, "not started")
        memory.start()
        #expect(service.isIdle, "started and hidden reads nothing")
        memory.setVisible(true)
        memory.setVisible(true)
        #expect(service.activeKinds == [.memory] && service.leaseCount == 1 && memory.availability == .available)
        memory.setVisible(false)
        #expect(service.isIdle && memory.availability == .loading)
        memory.setVisible(true)
        memory.stop()
        #expect(service.isIdle)
    }

    @Test("a figure macOS does not give is an error, not a zero")
    func failure() {
        let source = Source()
        source.used = nil
        let service = MetricsService(source: source, runsTimer: false)
        let widget = MonitorIslandWidget(.memory, service: service, monitor: nil)
        widget.start()
        widget.setVisible(true)
        #expect(widget.availability == .error(message: "macOS did not give this figure."))
        widget.stop()
    }
}

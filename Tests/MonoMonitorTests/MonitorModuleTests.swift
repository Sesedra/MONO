// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import MonoMetrics
@testable import MonoMonitor
import Testing

@Suite("Monitor module")
@MainActor
struct MonitorModuleTests {
    @Test("running with nothing on screen reads nothing")
    func idle() async throws {
        let rig = Rig()
        try await rig.start()
        rig.advance(60)
        #expect(rig.metrics.isIdle && rig.source.reads == 0 && rig.handle.isRunning && rig.panels.isEmpty && rig.menuBar == nil)
        #expect(rig.shortcuts.handlers.keys.map(\.rawValue) == ["monitor.toggle"])
        #expect(Set(rig.actions.actions.map(\.id)) == ["monitor.toggle", "monitor.cpu", "monitor.memory", "monitor.network", "monitor.storage"])
        #expect(rig.actions.actions.allSatisfy { $0.takesKeyboard && $0.owner == .monitor })
        await rig.module.stop()
    }

    @Test("the panel holds a lease at its own pace, and gives it back when it closes")
    func panelLease() async throws {
        let rig = Rig()
        try await rig.start()
        #expect(await rig.actions.run("monitor.toggle").isSuccess)
        #expect(rig.metrics.activeKinds == Set(MetricKind.allCases) && rig.metrics.interval(for: .cpu) == .seconds(2))
        #expect(rig.focus.holds(.monitor) && rig.handle.isPanelVisible)
        rig.settings.refresh = 1
        #expect(rig.metrics.interval(for: .cpu) == .seconds(1) && rig.metrics.leaseCount == 1)
        rig.settings.setShown(.network, false)
        #expect(!rig.metrics.activeKinds.contains(.network))
        _ = rig.handle.toggle()
        #expect(rig.metrics.isIdle && rig.focus.holder == nil && !rig.handle.isPanelVisible)
        #expect(rig.panel?.dismissals == [true])
        await rig.module.stop()
    }

    @Test("a figure another version added to the choice stays in it")
    func foreignMetric() {
        let store = InMemoryPreferences()
        store.set("cpu,gpu,memory", forKey: "monitor.metrics")
        let settings = MonitorSettings(store: store)
        settings.setShown(.memory, false)
        settings.setShown(.battery, true)
        #expect(store.string(forKey: "monitor.metrics") == "cpu,battery,gpu")
        #expect(MonitorSettings(store: store).metrics == [.cpu, .battery])
    }

    @Test("a metric hidden from the panel is still read when its detail is asked for")
    func directDetail() async throws {
        let rig = Rig()
        for metric in MonitorMetric.allCases { rig.settings.setShown(metric, false) }
        try await rig.start()
        #expect(await rig.actions.run("monitor.storage").isSuccess)
        #expect(rig.model?.detail == .storage && rig.metrics.activeKinds == [.storage])
        #expect(await rig.actions.run("monitor.memory").isSuccess)
        #expect(rig.panels.count == 1 && rig.model?.detail == .memory && rig.metrics.activeKinds == [.memory])
        _ = rig.model?.handle(.cancel)
        #expect(rig.model?.detail == nil && rig.metrics.isIdle && rig.model?.visibleMetrics == [])
        await rig.module.stop()
    }

    @Test("the menu bar: off by default, slower, asleep with the displays, on its own lease")
    func menuBar() async throws {
        let rig = Rig()
        try await rig.start()
        rig.settings.showsInMenuBar = true
        #expect(rig.menuBar?.shown == [.cpu] && rig.metrics.activeKinds == [.cpu])
        #expect(rig.metrics.interval(for: .cpu) == .seconds(5))
        rig.menuBar?.onClick?()
        #expect(rig.handle.isPanelVisible && rig.metrics.interval(for: .cpu) == .seconds(2))
        for _ in 0..<5 { rig.source.ticks[0].busy += 10; rig.source.ticks[1].idle += 10; rig.advance() }
        rig.menuBar?.onClick?()
        #expect(!rig.handle.isPanelVisible && rig.metrics.activeKinds == [.cpu] && rig.metrics.interval(for: .cpu) == .seconds(5))
        #expect(!rig.metrics.processorHistory.values.isEmpty, "the menu bar still wants it")
        rig.menuBar?.onDisplaySleep?(true)
        #expect(rig.metrics.isIdle)
        rig.menuBar?.onDisplaySleep?(false)
        #expect(!rig.metrics.isIdle)
        rig.settings.showsInMenuBar = false
        #expect(rig.metrics.isIdle && rig.menuBar?.shown == nil)
        await rig.module.stop()
    }

    @Test("stop and sleep leave no lease, whatever was showing")
    func stopAndSleep() async throws {
        let rig = Rig()
        rig.settings.showsInMenuBar = true
        try await rig.start()
        _ = rig.handle.show()
        await rig.module.suspend()
        #expect(rig.metrics.isIdle && rig.handle.isPanelVisible)
        await rig.module.resume()
        #expect(rig.metrics.leaseCount == 2)
        await rig.module.stop()
        #expect(rig.metrics.isIdle && rig.panel?.isVisible == false && rig.menuBar?.shown == nil)
        #expect(rig.actions.actions.isEmpty && rig.shortcuts.handlers.isEmpty && rig.focus.holder == nil && !rig.handle.isRunning)
        #expect(rig.handle.toggle() == .unavailable(reason: "Monitor is off"))
        rig.settings.showsInMenuBar = false
        rig.settings.showsInMenuBar = true
        #expect(rig.metrics.isIdle, "a stopped module does not follow the settings")
        rig.scope.cancelAll()
    }

    @Test("the scope alone is enough to give everything back")
    func scopeOnly() async throws {
        let rig = Rig()
        try await rig.start()
        _ = rig.handle.show()
        rig.scope.cancelAll()
        #expect(rig.metrics.isIdle && !rig.handle.isRunning)
    }

    @Test("a click elsewhere closes the panel; a pinned one stays, without the keyboard")
    func pin() async throws {
        let rig = Rig()
        try await rig.start()
        _ = rig.handle.show()
        rig.model?.isPinned = true
        rig.panel?.onResignKey?()
        #expect(rig.handle.isPanelVisible && rig.focus.holder == nil && !rig.metrics.isIdle)
        rig.panel?.onBecomeKey?()
        #expect(rig.focus.holds(.monitor))
        rig.focus.acquire(.command) {}
        #expect(rig.handle.isPanelVisible && rig.focus.holds(.command), "another MONO surface takes the keyboard, not its place")
        rig.model?.isPinned = false
        rig.panel?.onBecomeKey?()
        rig.focus.acquire(.command) {}
        #expect(!rig.handle.isPanelVisible && rig.panel?.dismissals == [false] && rig.focus.holds(.command))
        await rig.module.stop()
    }

    @Test("a pinned panel nobody can see reads nothing, and reads again when it is seen")
    func unseen() async throws {
        let rig = Rig()
        try await rig.start()
        _ = rig.handle.show()
        rig.model?.isPinned = true
        rig.panel?.onVisibilityChange?(false)
        #expect(rig.metrics.isIdle && rig.handle.isPanelVisible)
        rig.panel?.onVisibilityChange?(true)
        #expect(!rig.metrics.isIdle)
        await rig.module.stop()
        #expect(rig.metrics.isIdle)
    }

    @Test("the settings button closes the panel first")
    func openSettings() async throws {
        let rig = Rig()
        try await rig.start()
        _ = rig.handle.show()
        #expect(rig.model?.openSettings == nil, "no button that does nothing")
        rig.handle.close()
        var opened = 0
        rig.handle.openSettings = { opened += 1 }
        _ = rig.handle.show()
        rig.model?.openSettings?()
        #expect(opened == 1 && !rig.handle.isPanelVisible)
        await rig.module.stop()
    }

    @Test("what fades out is what was shown, not the dashes of a service that has let go")
    func frozen() async throws {
        let rig = Rig()
        try await rig.start()
        _ = rig.handle.show(.memory)
        let model = try #require(rig.model)
        let before = model.detail(.memory)
        rig.handle.close()
        #expect(rig.metrics.memory == nil && model.detail(.memory) == before && model.reading(.storage).state == .ready)
        await rig.module.stop()
    }
}

@Suite("Monitor settings")
@MainActor
struct MonitorSettingsTests {
    @Test("defaults: every metric, two seconds, nothing in the menu bar")
    func defaults() {
        let settings = MonitorSettings(store: InMemoryPreferences())
        #expect(settings.orderedMetrics == MonitorMetric.allCases && settings.refresh == 2)
        #expect(!settings.showsInMenuBar && settings.orderedMenuBarMetrics == [.cpu] && settings.menuBarRefresh == 5)
    }

    @Test("choices persist; the menu bar holds one to three")
    func persistence() {
        let store = InMemoryPreferences()
        let settings = MonitorSettings(store: store)
        for metric in MonitorMetric.allCases { settings.setShown(metric, false) }
        settings.setInMenuBar(.cpu, false)
        #expect(settings.menuBarMetrics == [.cpu], "never none")
        for metric in MonitorMetric.allCases { settings.setInMenuBar(metric, true) }
        #expect(settings.orderedMenuBarMetrics == [.cpu, .memory, .network])
        settings.refresh = 5
        let again = MonitorSettings(store: store)
        #expect(again.metrics.isEmpty && again.orderedMenuBarMetrics == [.cpu, .memory, .network] && again.refresh == 5)
    }

    @Test("values MONO never wrote are ignored")
    func garbage() {
        let store = InMemoryPreferences()
        store.set("cpu,fan,battery", forKey: "monitor.metrics")
        store.set("gpu", forKey: "monitor.menuBarMetrics")
        store.set(0, forKey: "monitor.refreshSeconds")
        let settings = MonitorSettings(store: store)
        #expect(settings.metrics == [.cpu, .battery] && settings.menuBarMetrics == [.cpu] && settings.refresh == 2)
    }
}

@Suite("Monitor panel keys and layout")
@MainActor
struct MonitorPanelTests {
    private func model(_ rig: Rig) -> MonitorPanelModel {
        MonitorPanelModel(metrics: rig.metrics, settings: rig.settings, announce: { _ in })
    }

    @Test("rows: the processor alone, the others by two, a lone one across")
    func rows() {
        #expect(MonitorGrid.rows(MonitorMetric.allCases) == [[.cpu], [.memory, .network], [.storage, .battery]])
        #expect(MonitorGrid.rows([.cpu, .memory, .network, .storage]) == [[.cpu], [.memory, .network], [.storage]])
        #expect(MonitorGrid.rows([.memory]) == [[.memory]] && MonitorGrid.rows([]).isEmpty)
    }

    @Test("arrows move, Return opens, Escape goes back and then closes")
    func keys() {
        let rig = Rig()
        let lease = rig.metrics.lease([.power])
        let model = model(rig)
        var closed = 0
        model.onClose = { closed += 1 }
        #expect(!model.handle(.confirm), "nothing chosen yet")
        for key in [MonitorPanelKey.move(.down), .move(.down), .move(.right), .move(.down), .move(.down)] { _ = model.handle(key) }
        #expect(model.cursor == .battery)
        _ = model.handle(.next)
        #expect(model.cursor == .cpu)
        _ = model.handle(.previous)
        #expect(model.cursor == .battery && model.handle(.confirm) && model.detail == .battery)
        #expect(model.handle(.cancel) && model.detail == nil && closed == 0 && model.cursor == .battery)
        #expect(model.handle(.cancel) && closed == 1)
        lease.release()
    }

    @Test("key codes")
    func keyCodes() {
        #expect(MonitorPanelKey(keyCode: 53, modifiers: []) == .cancel)
        #expect(MonitorPanelKey(keyCode: 48, modifiers: .shift) == .previous)
        #expect(MonitorPanelKey(keyCode: 33, modifiers: .command) == .back && MonitorPanelKey(keyCode: 33, modifiers: []) == nil)
        #expect(MonitorPanelKey(keyCode: 126, modifiers: [.function, .numericPad]) == .move(.up))
    }

    @Test("the panel stays on the screen, whatever its height")
    func frame() {
        let visible = CGRect(x: 100, y: 50, width: 1_400, height: 800)
        for height in [200.0, 620, 790] {
            let frame = MonitorPanelLayout.frame(content: CGSize(width: 560, height: height), in: visible)
                .insetBy(dx: MonitorPanelLayout.margin, dy: MonitorPanelLayout.margin)
            #expect(visible.contains(frame) && abs(frame.midX - visible.midX) <= 1)
        }
    }

    @Test("the menu bar image keeps its width when the figures change")
    func menuBarWidth() {
        func reading(_ value: String, _ unit: String?, _ metric: MonitorMetric) -> MonitorReading {
            MonitorReading(metric: metric, value: value, unit: unit, caption: "", spoken: "")
        }
        func width(_ readings: [MonitorReading]) -> CGFloat {
            MonitorMenuBarImage.image(readings.map(MonitorMenuBarImage.segment)).size.width
        }
        let idle = [reading("1%", nil, .cpu), reading("0", "KB/s", .network)]
        let busy = [reading("100%", nil, .cpu), reading("99.9", "MB/s", .network)]
        #expect(width(idle) == width(busy) && width(idle) > 0)
        #expect(MonitorMenuBarImage.image([]).isTemplate)
        #expect(MonitorReader.short(busy[1]) == "99.9\u{00A0}M")
    }
}

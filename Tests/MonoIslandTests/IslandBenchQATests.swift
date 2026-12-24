// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Testing
@testable import MonoIsland

// QA, iteration 02. Micro-benchmarks of the Island's logic, without a window.
//
//     MONO_BENCH=1 scripts/test.sh -j 3 --filter BenchQATests 2>&1 | grep BENCH

private enum IslandBench {
    static var isEnabled: Bool { ProcessInfo.processInfo.environment["MONO_BENCH"] == "1" }

    static func report(_ name: String, _ samples: [Duration]) {
        let sorted = samples.map { Double($0.components.seconds) * 1e9 + Double($0.components.attoseconds) / 1e9 }.sorted()
        guard !sorted.isEmpty else { return }
        func pick(_ fraction: Double) -> Double { sorted[min(sorted.count - 1, Int(Double(sorted.count) * fraction))] }
        func text(_ ns: Double) -> String {
            ns >= 1e6 ? String(format: "%.2f ms", ns / 1e6) : ns >= 1e3 ? String(format: "%.2f µs", ns / 1e3) : String(format: "%.0f ns", ns)
        }
        let mean = sorted.reduce(0, +) / Double(sorted.count)
        print("BENCH \(name): mean \(text(mean)), p50 \(text(pick(0.5))), p95 \(text(pick(0.95))), max \(text(sorted.last!)) (n=\(sorted.count))")
    }
}

@MainActor
@Suite("QA · Island micro-benchmarks", .enabled(if: IslandBench.isEnabled), .serialized)
struct IslandBenchQATests {
    @Test("one state transition: the pure machine, then the controller with its presentation maths")
    func stateTransition() {
        let clock = ContinuousClock()
        // The pure machine: a full open/close cycle is eight events.
        var machine = IslandStateMachine()
        _ = machine.handle(.enabled(.resting))
        var pure: [Duration] = []
        for _ in 0..<200 {
            pure.append(clock.measure {
                for _ in 0..<1_000 {
                    _ = machine.handle(.pointerEntered)
                    _ = machine.handle(.timerFired(.hoverIntent))
                    _ = machine.handle(.setPinned(true))
                    _ = machine.handle(.setPinned(false))
                    _ = machine.handle(.pointerExited)
                    _ = machine.handle(.timerFired(.collapse))
                    _ = machine.handle(.timerFired(.dismiss))
                    _ = machine.handle(.pointerExited)
                }
            } / 8_000)
        }
        IslandBench.report("island state machine, one event (pure)", pure)

        // The controller: event, effects, timers, widget visibility, sizes, model update. No window.
        let rig = IslandRig()
        for index in 0..<3 { rig.registry.register(ProbeWidget("bench\(index)", span: index == 0 ? .full : .half)) }
        rig.controller.start()
        var open: [Duration] = []
        var close: [Duration] = []
        for _ in 0..<500 {
            open.append(clock.measure { rig.controller.send(.summon) })
            close.append(clock.measure {
                rig.controller.send(.collapse)
                rig.controller.send(.timerFired(.dismiss))
            })
        }
        rig.controller.stop()
        IslandBench.report("island controller, open (event → model updated, five widgets, no window)", open)
        IslandBench.report("island controller, close (two events → model updated)", close)
    }

    @Test("composing five widgets: order, rows, heights, compact slots, surface size")
    func composeFiveWidgets() {
        let registry = IslandWidgetRegistry()
        let ids = ["battery", "nowPlaying", "calendar", "system", "clipboard"]
        for (index, id) in ids.enumerated() {
            registry.register(ProbeWidget(id, priority: 100 - index * 10, span: index == 1 ? .full : .half, compact: index < 3 ? .standard : .none))
        }
        let order = [IslandWidgetID.calendar, .battery, .clipboard]
        let placement = IslandLayout.placement(screens: [Screens.notched], mode: .auto)!
        let clock = ContinuousClock()
        var samples: [Duration] = []
        var checksum: CGFloat = 0
        for _ in 0..<200 {
            samples.append(clock.measure {
                for _ in 0..<1_000 {
                    let resolved = registry.resolved(order: order, disabled: [])
                    let items = resolved.map { IslandComposer.Item(id: $0.id, span: $0.span, height: $0.expandedHeight(for: .regular)) }
                    let board = IslandLayout.boardHeight(items: items, density: .regular, showsDetail: false)
                    let slots = IslandComposer.compactSlots(resolved.map {
                        IslandComposer.CompactCandidate(id: $0.id, presence: $0.compactPresence)
                    })
                    let size = IslandLayout.size(
                        for: .expanded, resting: .compact, placement: placement,
                        expandedBodyHeight: IslandLayout.expandedBodyHeight(boardHeight: board)
                    )
                    let frame = IslandLayout.panelFrame(for: size, margin: IslandLayout.expandedPanelMargin, placement: placement)
                    checksum += frame.height + (slots.leading == nil ? 0 : 1)
                }
            } / 1_000)
        }
        #expect(checksum > 0)
        IslandBench.report("island composition of five widgets (order, rows, slots, size, window frame)", samples)
    }
}

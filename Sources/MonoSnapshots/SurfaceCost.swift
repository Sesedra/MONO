// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import MonoIsland
import SwiftUI

// `MonoSnapshots --surface-cost [repeats] [widgets]`: the processor time
// and the layout passes of what the whole Island does: opening, closing,
// turning a page, showing a detail, a change of the composition that changes
// nothing. `widgets` keeps only those named ("battery,clock", "none"), to know
// what each adds. MONO_REDUCED=1 measures the same with reduced motion, which
// is what is left when nothing travels.
//
// `MonoSnapshots --idle-cost [name-filter]`: what each scene still costs once
// it has settled, over three seconds. Anything above nothing is a loop, a
// timer or an animation that never ends. Render-server loops do not show here:
// the layers that carry one are counted instead.
//
// Same window and same limits as `--motion-cost`: almost transparent,
// deaf to the mouse, in a real run loop. Compare builds that alternate in one
// run, never two machines. With MONO_PROBE set it also counts bodies; do not
// read its times then.

/// Counts what AppKit asks of the tree: one pass per frame that SwiftUI animates.
private final class CountingHost: NSHostingView<AnyView> {
    var layouts = 0
    var layoutTime = 0.0
    override func layout() {
        let start = CACurrentMediaTime()
        super.layout()
        layouts += 1
        layoutTime += (CACurrentMediaTime() - start) * 1000
    }
}

@MainActor
enum SurfaceCost {
    private struct Step {
        let name: String
        var settle = 1.1
        let action: () async -> Void
    }

    static func run(_ arguments: [String]) -> Never {
        NSApplication.shared.setActivationPolicy(.accessory)
        let repeats = arguments.first.flatMap(Int.init) ?? 5
        let widgets = arguments.dropFirst().first.map { Set($0.split(separator: ",").map(String.init)) }
        Task { @MainActor in
            await measure(repeats: repeats, only: widgets)
            exit(0)
        }
        NSApplication.shared.run()
        exit(0)
    }

    static func runIdle(_ filter: String?) -> Never {
        NSApplication.shared.setActivationPolicy(.accessory)
        Task { @MainActor in
            for scene in SnapshotScenes.all where filter.map({ scene.name.contains($0) }) ?? true { await idle(scene) }
            exit(0)
        }
        NSApplication.shared.run()
        exit(0)
    }

    private static func idle(_ scene: SnapshotScene) async {
        let root = AnyView(scene.makeView().monoEnvironment())
        let size = scene.size ?? MonoPanelHosting.measured(root).1
        let host = CountingHost(rootView: root)
        host.sizingOptions = []
        let window = invisibleWindow(size: size, content: host)
        try? await Task.sleep(for: .seconds(2.5))
        let before = (processorTime(), host.layouts)
        try? await Task.sleep(for: .seconds(3))
        let cost = processorTime() - before.0
        var loops = 0
        func count(_ layer: CALayer?) {
            guard let layer else { return }
            let endless = (layer.animationKeys() ?? []).contains { layer.animation(forKey: $0)?.repeatCount == .infinity }
            if endless { loops += 1 }
            layer.sublayers?.forEach(count)
        }
        count(host.layer)
        print(String(format: "%@ | %.1f ms in 3 s | %d layouts | %d looping layers",
                     scene.name.padding(toLength: 40, withPad: " ", startingAt: 0), cost, host.layouts - before.1, loops))
        window.close()
    }

    private static func invisibleWindow(size: CGSize, content: NSView) -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: 300, y: 300), size: size), styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = content
        window.alphaValue = 0.02
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        return window
    }

    private static func processorTime() -> Double { Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e6 }

    private static func measure(repeats: Int, only kept: Set<String>?) async {
        var used: IslandSettings?
        let reduced = ProcessInfo.processInfo.environment["MONO_REDUCED"] != nil
        let island = SnapshotIsland(
            display: .notchless, battery: SnapshotIsland.onBattery, extraWidgets: SnapshotIsland.manyWidgets()
        ) { used = $0 }
        guard let settings = used else { return }
        let controller = island.controller
        if let kept {
            for widget in controller.model.widgets where !kept.contains(widget.id.rawValue) {
                settings.setWidget(widget.id, enabled: false)
            }
        }
        let host = CountingHost(rootView: AnyView(
            IslandSurface(model: controller.model).padding(26)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).monoEnvironment(motion: reduced ? .reduced : .system)
        ))
        host.sizingOptions = []
        let window = invisibleWindow(size: CGSize(width: 520, height: 560), content: host)
        try? await Task.sleep(for: .seconds(1))

        let steps = [
            Step(name: "nothing (at rest)") {},
            Step(name: "open") { controller.toggleExpanded() },
            Step(name: "nothing (open)") {},
            Step(name: "composition, unchanged") { settings.activityDuration += settings.activityDuration > 4 ? -1 : 1 },
            Step(name: "page 2") { controller.showPage(1) },
            Step(name: "page 1") { controller.showPage(0) },
            Step(name: "swipe, 40 events") {
                for step in 1...40 {
                    controller.debugSwipe(CGFloat(-5 * step))
                    try? await Task.sleep(for: .milliseconds(8))
                }
                controller.showPage(0)
            },
            Step(name: "detail") { island.selectDetail(.system) },
            Step(name: "back") { controller.model.debugSelectDetail(nil) },
            Step(name: "close") { controller.close() },
        ]
        var costs: [String: [(cpu: Double, layouts: Int, layoutTime: Double)]] = [:]
        // The first turn builds caches that every later one finds.
        for turn in 0...repeats {
            for step in steps {
                let before = (processorTime(), host.layouts, host.layoutTime)
                await step.action()
                try? await Task.sleep(for: .seconds(step.settle))
                guard turn > 0 else { continue }
                costs[step.name, default: []].append(
                    (processorTime() - before.0, host.layouts - before.1, host.layoutTime - before.2)
                )
            }
        }
        for step in steps {
            let all = (costs[step.name] ?? []).sorted { $0.cpu < $1.cpu }
            guard let least = all.first, let most = all.last else { continue }
            let middle = all[all.count / 2]
            print(String(
                format: "%@ | %.1f ms (%.1f to %.1f) | %d layouts, %.1f ms", step.name.padding(toLength: 24, withPad: " ", startingAt: 0),
                middle.cpu, least.cpu, most.cpu, middle.layouts, middle.layoutTime
            ))
        }
        window.close()
        controller.stop()
    }
}

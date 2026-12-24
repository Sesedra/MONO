// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import MonoIsland
import Observation
import SwiftUI

// `MonoSnapshots --motion-cost`: the processor time of one hover inside a full
// Island, in a real run loop. A pointer cannot be synthesised for SwiftUI, so
// the control is told that it is hovered. The window is almost transparent
// and lets every click through. Compare the lines, not two machines.

@MainActor @Observable
private final class Hover { var isOn = false }

private struct HoverSubject: View {
    let hover: Hover
    let kind: String

    var body: some View {
        switch kind {
        case "control":
            MonoTile(height: 60, action: {}) { Text(verbatim: "Control") }
                .monoInteractionOverride(hover.isOn ? .hovered : [])
        case "SwiftUI fade":
            // What a control did before: the reference to stay far from.
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.white.opacity(hover.isOn ? 0.2 : 0.1))
                .monoAnimation(.hover, value: hover.isOn)
        default:
            Color.clear
        }
    }
}

@MainActor
private final class HoverWidget: IslandWidget {
    let id = IslandWidgetID(rawValue: "motion-cost")
    let title = "Motion"
    let symbolName = "circle"
    let priority = 1000
    let availability = IslandWidgetAvailability.available
    let hover = Hover()
    private let kind: String

    init(_ kind: String) { self.kind = kind }

    func expandedHeight(for density: IslandDensity) -> CGFloat { 98 }
    func makeExpandedView(context: IslandWidgetContext) -> AnyView { AnyView(HoverSubject(hover: hover, kind: kind)) }
    func start() {}
    func stop() {}
}

@MainActor
enum MotionCost {
    static func run() -> Never {
        NSApplication.shared.setActivationPolicy(.accessory)
        Task { @MainActor in
            for kind in ["nothing", "control", "SwiftUI fade"] { await measure(kind) }
            exit(0)
        }
        NSApplication.shared.run()
        exit(0)
    }

    private static func processorTime() -> Double { Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e6 }

    private static func measure(_ kind: String) async {
        let widget = HoverWidget(kind)
        let island = SnapshotIsland(
            display: .notchless, battery: SnapshotIsland.onBattery, extraWidgets: [widget] + SnapshotIsland.manyWidgets()
        ) { _ in }
        island.controller.toggleExpanded()
        let host = NSHostingView(rootView: IslandSurface(model: island.controller.model).padding(26))
        host.sizingOptions = []
        let window = NSWindow(
            contentRect: CGRect(x: 300, y: 300, width: 520, height: 460), styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = host
        window.alphaValue = 0.02
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(2))
        let before = processorTime(), changes = 6
        for _ in 0..<changes {
            widget.hover.isOn.toggle()
            try? await Task.sleep(for: .milliseconds(700))
        }
        print("\(kind): \(String(format: "%.1f", (processorTime() - before) / Double(changes))) ms per change")
        window.close()
        island.controller.stop()
    }
}

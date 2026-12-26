// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import MonoIsland
import Observation
import SwiftUI

// `MonoSnapshots --motion-cost [filter] [changes]`: the processor time of one
// interaction inside a full Island, in a real run loop. SwiftUI hears no
// synthetic pointer, so a control is told that it is hovered; a layer that
// follows the pointer by itself is sent the event AppKit would send it. The
// window is almost transparent and lets every click through. Compare the
// lines, not two machines. `before` lines are what the control did until
// 0d421f7, kept as references.

@MainActor @Observable
private final class Hover { var isOn = false }

private enum Kind: String, CaseIterable {
    case nothing, control
    case fadeBefore = "fade, SwiftUI (before)"
    case glyph = "glyph of an icon button"
    case glyphBefore = "glyph fade, SwiftUI (reference)"
    case swell = "Lyrics button swell"
    case swellBefore = "Lyrics button swell, SwiftUI (before)"
    case coinSwell = "coin swell"
    case toss = "coin toss"
    case bar = "music bar hover"
    case barTold = "music bar hover, told"
    case second = "a second of music"
    case hiddenSecond = "a second of music, window hidden"
    case pausedSecond = "a second of music, paused"
    /// The price of what the lines above gain: more hosting views to make.
    case opening = "the whole Island drawn for the first time"

    /// The class of the view that follows the pointer by itself.
    var follower: String? {
        switch self {
        case .swell: "MonoSpringBoxView"
        case .coinSwell: "CoinView"
        case .bar: "MonoScrubberView"
        default: nil
        }
    }

    var pause: Duration {
        switch self {
        case .second, .hiddenSecond, .pausedSecond: .seconds(1)
        case .toss: .milliseconds(1800)
        default: .milliseconds(1200)
        }
    }
}

private struct HoverSubject: View {
    let hover: Hover
    let kind: Kind
    let coin: CoinWidget
    let music: NowPlayingWidget
    let context: IslandWidgetContext

    var body: some View {
        switch kind {
        case .nothing: Color.clear
        case .control:
            MonoTile(height: 60, action: {}) { Text(verbatim: "Control") }
                .monoInteractionOverride(hover.isOn ? .hovered : [])
        case .fadeBefore:
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.white.opacity(hover.isOn ? 0.2 : 0.1))
                .monoAnimation(.hover, value: hover.isOn)
        case .glyph:
            MonoIconButton(symbol: "gearshape", label: "Settings", variant: .filled) {}
                .monoInteractionOverride(hover.isOn ? .hovered : [])
        case .glyphBefore:
            MonoIcon("gearshape")
                .foregroundStyle(Color.white.opacity(hover.isOn ? 1 : 0.6))
                .monoAnimation(.hover, value: hover.isOn)
        case .swell: button.monoSpringy(hover: 1.05)
        case .swellBefore:
            button
                .scaleEffect(hover.isOn ? 1.05 : 1)
                .animation(MonoMotion.activity.spring, value: hover.isOn)
        case .coinSwell, .toss: coin.makeExpandedView(context: context)
        case .bar, .second, .hiddenSecond, .pausedSecond, .opening: music.makeExpandedView(context: context)
        case .barTold:
            MonoProgressBar(value: .constant(0.4)).monoInteractionOverride(hover.isOn ? .hovered : [])
        }
    }

    private var button: some View {
        Button {} label: {
            HStack(spacing: MonoSpacing.xs) {
                MonoIcon("quote.bubble", scale: .micro)
                Text(verbatim: "Lyrics").monoTextStyle(.captionEmphasised)
            }
            .foregroundStyle(MonoHue.media.label)
            .padding(.horizontal, MonoSpacing.sm)
            .frame(height: 20)
            .background(MonoHue.media.track, in: Capsule())
        }
        .buttonStyle(.plain)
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
    let coin = CoinWidget(announce: { _ in })
    let music: NowPlayingWidget
    private let kind: Kind

    init(_ kind: Kind) {
        self.kind = kind
        var state = WidgetSamples.playing()
        if kind == .pausedSecond { state.status = .paused }
        music = WidgetSamples.nowPlaying(state)
    }

    func expandedHeight(for density: IslandDensity) -> CGFloat { 98 }
    func makeExpandedView(context: IslandWidgetContext) -> AnyView {
        AnyView(HoverSubject(hover: hover, kind: kind, coin: coin, music: music, context: context))
    }
    func start() {}
    func stop() {}
}

@MainActor
enum MotionCost {
    static func run(filter: String? = nil, changes: Int = 6) -> Never {
        NSApplication.shared.setActivationPolicy(.accessory)
        Task { @MainActor in
            for kind in Kind.allCases where filter.map({ $0.isEmpty || kind.rawValue.contains($0) }) ?? true {
                if kind == .opening { await measureOpening(changes) } else { await measure(kind, changes: changes) }
            }
            exit(0)
        }
        NSApplication.shared.run()
        exit(0)
    }

    /// `MonoSnapshots --motion-hands`: a click and a drag sent to the window
    /// itself, on a plain SwiftUI control (the reference) and on ours, which
    /// live in a tree of their own.
    static func hands() -> Never {
        NSApplication.shared.setActivationPolicy(.accessory)
        Task { @MainActor in
            final class Heard { var plain = 0, springy = 0, value = 0.5, edits: [Bool] = [] }
            let heard = Heard()
            let red = Color.red.frame(width: 60, height: 40).contentShape(Rectangle())
            let host = NSHostingView(rootView: HStack(spacing: 0) {
                Button { heard.plain += 1 } label: { red }.buttonStyle(.plain)
                Button { heard.springy += 1 } label: { red }.buttonStyle(.plain).monoSpringy()
                MonoLeaf {
                    MonoProgressBar(value: Binding(get: { heard.value }, set: { heard.value = $0 })) { heard.edits.append($0) }
                }
                .frame(width: 100, height: 16)
            }.frame(width: 220, height: 40))
            let window = NSWindow(
                contentRect: CGRect(x: 300, y: 300, width: 220, height: 40), styleMask: .borderless, backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.alphaValue = 0.02
            window.ignoresMouseEvents = true
            window.level = .statusBar
            window.orderFrontRegardless()
            try? await Task.sleep(for: .seconds(1))
            @MainActor func send(_ type: NSEvent.EventType, _ x: CGFloat) async {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: x, y: 20), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
                ) else { return }
                window.sendEvent(event)
                try? await Task.sleep(for: .milliseconds(60))
            }
            for x in [30.0, 90] {
                await send(.leftMouseDown, x)
                await send(.leftMouseUp, x)
            }
            await send(.leftMouseDown, 140)
            await send(.leftMouseDragged, 180)
            await send(.leftMouseDragged, 200)
            await send(.leftMouseUp, 200)
            print("plain button: \(heard.plain) click; springy button: \(heard.springy) click")
            print("bar dragged from 0.2 to 0.8: \(String(format: "%.2f", heard.value)), edits \(heard.edits)")
            exit(0)
        }
        NSApplication.shared.run()
        exit(0)
    }

    private static func processorTime() -> Double { Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e6 }

    private static func views(named name: String, in view: NSView) -> [NSView] {
        (String(describing: type(of: view)).hasPrefix(name) ? [view] : []) + view.subviews.flatMap { views(named: name, in: $0) }
    }

    /// The pointer comes or goes, for one view that listens to AppKit.
    private static func send(_ isInside: Bool, to view: NSView) {
        guard let window = view.window, let event = NSEvent.enterExitEvent(
            with: isInside ? .mouseEntered : .mouseExited, location: view.convert(view.bounds.origin, to: nil),
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, trackingNumber: 0, userData: nil
        ) else { return }
        if isInside { view.mouseEntered(with: event) } else { view.mouseExited(with: event) }
    }

    /// A full Island in a window nobody notices.
    private static func open(_ widget: HoverWidget) -> (SnapshotIsland, NSHostingView<some View>, NSWindow) {
        // One player at most: its seconds are a line of their own. No system
        // sampler either: its readings would fall into other lines.
        let others = SnapshotIsland.manyWidgets().filter { $0.id != .nowPlaying }
        let island = SnapshotIsland(
            display: .notchless, battery: SnapshotIsland.onBattery, extraWidgets: [widget] + others
        ) { $0.setWidget(.system, enabled: false) }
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
        // Over the other windows, like the Island: covered, nothing would move.
        window.level = .statusBar
        window.orderFrontRegardless()
        return (island, host, window)
    }

    private static func measureOpening(_ changes: Int) async {
        var costs: [Double] = []
        // The first one also loads fonts and symbols: not counted.
        for turn in 0...changes {
            let before = processorTime()
            let (island, _, window) = open(HoverWidget(.opening))
            try? await Task.sleep(for: .milliseconds(1200))
            if turn > 0 { costs.append(processorTime() - before) }
            window.close()
            island.controller.stop()
        }
        report(.opening, costs)
    }

    private static func report(_ kind: Kind, _ costs: [Double]) {
        let costs = costs.sorted()
        let figures = [costs[costs.count / 2], costs[0], costs[costs.count - 1]].map { String(format: "%.1f", $0) }
        print("\(kind.rawValue): \(figures[0]) ms per change (\(figures[1]) to \(figures[2]))")
        fflush(stdout)
    }

    private static func measure(_ kind: Kind, changes: Int) async {
        let widget = HoverWidget(kind)
        let (island, host, window) = open(widget)
        try? await Task.sleep(for: .seconds(2))
        if kind == .hiddenSecond {
            window.orderOut(nil)
            try? await Task.sleep(for: .seconds(1))
        }
        defer {
            window.close()
            island.controller.stop()
        }
        let follower = kind.follower.flatMap { views(named: $0, in: host).first }
        if let name = kind.follower, follower == nil { return print("\(kind.rawValue): no \(name)") }

        var costs: [Double] = []
        for _ in 0..<changes {
            let before = processorTime()
            widget.hover.isOn.toggle()
            if let follower { send(widget.hover.isOn, to: follower) }
            if kind == .toss { widget.coin.toss() }
            try? await Task.sleep(for: kind.pause)
            costs.append(processorTime() - before)
        }
        // Another space, a locked session: nothing moves there, and the figure
        // says nothing.
        if kind != .hiddenSecond, !window.occlusionState.contains(.visible) { print("(the window could not be seen)") }
        report(kind, costs)
    }
}

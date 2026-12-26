// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoDesignSystem
import SwiftUI

// What moves in Creative. Each movement answers the hand or an event, uses a
// spring of `MonoMotion`, and becomes a short fade with Reduce Motion. Two
// things run in the render server (Core Animation) and not in SwiftUI: the
// light that passes over an image while its text is read, the only loop here,
// and the shutter. Shapes and images scale; text only fades or travels.

/// Where the pointer was last seen over the panel. Not observed: it is read
/// when something happens, and redraws nothing.
@MainActor
final class CreativePointer {
    static let space = "creative.panel"
    var location: CGPoint?
}

extension View {
    func creativeTracksPointer(_ pointer: CreativePointer) -> some View {
        coordinateSpace(.named(CreativePointer.space))
            .onContinuousHover(coordinateSpace: .named(CreativePointer.space)) { phase in
                if case .active(let point) = phase { pointer.location = point } else { pointer.location = nil }
            }
    }
}

// MARK: - Flood

/// A colour surface. When `generation` changes, the new colour floods it from
/// the point of the click (from the eyedropper when there was none); when only
/// the colour changes (a slider under the hand), it simply is the new colour.
struct CreativeFlood: View {
    let color: CreativeColor
    let generation: Int
    /// The colour a new surface starts from, if it arrives with a flood.
    var arrivingOver: CreativeColor?
    let pointer: CreativePointer

    @Environment(\.monoReduceMotion) private var reduceMotion
    /// What lies under the flood. `nil`: nothing is moving.
    @ViewState private var under: CreativeColor?
    @ViewState private var progress: CGFloat = 1
    @ViewState private var origin: CGPoint = .zero

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if let under { CreativeColorFill(color: under) }
                if reduceMotion || under == nil {
                    CreativeColorFill(color: color).opacity(reduceMotion ? progress : 1)
                } else {
                    let radius = Self.reach(from: origin, in: proxy.size)
                    CreativeColorFill(color: color).mask {
                        Circle().frame(width: radius * 2, height: radius * 2).scaleEffect(max(progress, 0.001)).position(origin)
                    }
                }
            }
            .onAppear {
                guard let arrivingOver, arrivingOver != color else { return }
                flood(over: arrivingOver, in: proxy, from: nil)
            }
            .onChange(of: Change(color: color, generation: generation)) { old, new in
                if old.generation != new.generation, old.color != new.color {
                    flood(over: old.color, in: proxy, from: pointer.location)
                }
            }
        }
    }

    private struct Change: Equatable {
        let color: CreativeColor
        let generation: Int
    }

    private func flood(over old: CreativeColor, in proxy: GeometryProxy, from point: CGPoint?) {
        let frame = proxy.frame(in: .named(CreativePointer.space))
        origin = point.map { CGPoint(x: $0.x - frame.minX, y: $0.y - frame.minY) }
            ?? CGPoint(x: proxy.size.width - 30, y: 30)
        under = old
        progress = 0
        withAnimation(MonoMotion.event.animation(reduceMotion: reduceMotion)) {
            progress = 1
        } completion: {
            if progress == 1 { under = nil }
        }
    }

    /// The radius that covers every corner from `point`, wherever it is.
    static func reach(from point: CGPoint, in size: CGSize) -> CGFloat {
        [CGPoint.zero, CGPoint(x: size.width, y: 0), CGPoint(x: 0, y: size.height), CGPoint(x: size.width, y: size.height)]
            .map { hypot($0.x - point.x, $0.y - point.y) }.max() ?? 0
    }
}

// MARK: - Small answers

/// Refused: a short shake, twice left and right, that ends where it began.
struct CreativeShake: GeometryEffect {
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 5 * sin(animatableData * .pi * 4), y: 0))
    }
}

/// A symbol that jumps once when the pointer arrives on its tile.
struct CreativeHoverBounce: ViewModifier {
    let isHovered: Bool
    @Environment(\.monoReduceMotion) private var reduceMotion
    @ViewState private var count = 0

    func body(content: Content) -> some View {
        content
            .symbolEffect(.bounce, value: count)
            .onChange(of: isHovered) { _, hovered in if hovered, !reduceMotion { count += 1 } }
    }
}

/// An image arriving: it comes down a little and settles.
struct CreativeDrop: ViewModifier {
    @Environment(\.monoReduceMotion) private var reduceMotion
    @ViewState private var hasLanded = false

    func body(content: Content) -> some View {
        let isUp = !hasLanded && !reduceMotion
        content
            .scaleEffect(isUp ? 1.08 : 1)
            .offset(y: isUp ? -28 : 0)
            .opacity(hasLanded ? 1 : 0)
            .onAppear {
                withAnimation(MonoMotion.activity.animation(reduceMotion: reduceMotion)) { hasLanded = true }
            }
    }
}

/// How a list of lines appears: one after the other, all within a bounded time.
enum CreativeReveal {
    static let longest: TimeInterval = 0.7

    static func delay(of index: Int, count: Int) -> TimeInterval {
        Double(index) * min(0.06, longest / Double(max(count, 1)))
    }

    /// When the last line has faded in.
    static func duration(count: Int) -> TimeInterval {
        delay(of: max(count - 1, 0), count: count) + MonoMotion.content.settlingTime
    }
}

/// Fades one line in, after its turn. Text does not move or scale.
struct CreativeLineFade: ViewModifier {
    let index: Int
    let count: Int
    @Environment(\.monoReduceMotion) private var reduceMotion
    @ViewState private var isShown = false

    func body(content: Content) -> some View {
        content.opacity(isShown ? 1 : 0).onAppear {
            let delay = reduceMotion ? 0 : CreativeReveal.delay(of: index, count: count)
            withAnimation(MonoMotion.content.animation(reduceMotion: reduceMotion).delay(delay)) { isShown = true }
        }
    }
}

// MARK: - Render server

/// A band of light that passes over the image while it is read. The view
/// exists only during the reading; its one animation belongs to the render
/// server and leaves with the layer.
struct CreativeScanLight: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ScanView() }
    func updateNSView(_ view: NSView, context: Context) {}

    final class ScanView: NSView {
        let light = CAGradientLayer()

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            layer?.masksToBounds = true
            let accent = NSColor(MonoHue.network.accent)
            light.colors = [accent.withAlphaComponent(0).cgColor, accent.withAlphaComponent(0.55).cgColor, accent.withAlphaComponent(0).cgColor]
            layer?.addSublayer(light)
            setAccessibilityElement(false)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            restart()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            restart()
        }

        private func restart() {
            light.removeAllAnimations()
            guard window != nil, bounds.height > 0 else { return }
            let height = bounds.height * 0.3
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            light.frame = CGRect(x: 0, y: -height, width: bounds.width, height: height)
            CATransaction.commit()
            let pass = CABasicAnimation(keyPath: "position.y")
            pass.fromValue = bounds.height + height / 2
            pass.toValue = -height / 2
            pass.duration = 1.4
            pass.repeatCount = .infinity
            pass.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            pass.monoFrameRate(.glide)
            light.add(pass, forKey: "pass")
        }
    }
}

/// The answer to a capture, over what was captured: one soft flash and the
/// four corners closing in. It starts once the image is in hand, so it is
/// never in it, and it lets every click through.
@MainActor
final class CaptureShutter {
    static let duration: TimeInterval = 0.34

    private var window: NSPanel?
    private var removal: Task<Void, Never>?

    func fire(over rect: CGRect, reduceMotion: Bool) {
        cancel()
        guard rect.width > 0, rect.height > 0 else { return }
        let window = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.setAccessibilityElement(false)
        let view = NSView(frame: CGRect(origin: .zero, size: rect.size))
        view.wantsLayer = true
        window.contentView = view

        let flash = CALayer()
        flash.frame = view.bounds
        flash.backgroundColor = NSColor.white.cgColor
        flash.opacity = 0
        view.layer?.addSublayer(flash)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = reduceMotion ? 0.2 : 0.5
        fade.toValue = 0
        fade.duration = Self.duration
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        flash.add(fade, forKey: "flash")

        if !reduceMotion {
            let corners = CAShapeLayer()
            corners.frame = view.bounds
            corners.path = CaptureOverlayView.brackets(around: view.bounds.insetBy(dx: 3, dy: 3))
            corners.fillColor = nil
            corners.strokeColor = NSColor(MonoHue.creative.accent).cgColor
            corners.lineWidth = 4
            corners.lineCap = .round
            corners.opacity = 0
            view.layer?.addSublayer(corners)
            let close = CABasicAnimation(keyPath: "transform.scale")
            close.fromValue = 1
            close.toValue = 0.9
            let vanish = CABasicAnimation(keyPath: "opacity")
            vanish.fromValue = 1
            vanish.toValue = 0
            let group = CAAnimationGroup()
            group.animations = [close, vanish]
            group.duration = Self.duration
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            corners.add(group, forKey: "close")
        }
        window.orderFrontRegardless()
        self.window = window
        removal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.duration))
            if !Task.isCancelled { self?.remove() }
        }
    }

    func cancel() {
        removal?.cancel()
        remove()
    }

    private func remove() {
        removal = nil
        window?.orderOut(nil)
        window?.contentView = nil
        window = nil
    }
}

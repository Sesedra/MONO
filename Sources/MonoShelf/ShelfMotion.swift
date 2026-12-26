// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoDesignSystem
import SwiftUI

// How the cards of the Shelf move. Every movement answers an event (a drop,
// an undo, a press) or the pointer; the one thing that loops, the light of
// the zone, exists only while a drag is over it and runs in the render
// server. Reduce Motion turns all of it into short fades. Only cards move:
// no text is scaled or interpolated.

/// Where an item that has just come in comes from.
struct ShelfArrival: Equatable {
    enum Origin { case drop, undo }

    let origin: Origin
    /// Its place in the delivery: cards land one after the other.
    let order: Int

    /// The last cards of a long delivery land together.
    var delay: TimeInterval { Double(min(order, 7)) * 0.045 }
    /// Neighbours lean to opposite sides.
    var angle: Double { order.isMultiple(of: 2) ? -14 : 11 }
    /// A drop falls in; an undo comes back up from where the cards went.
    var height: CGFloat { origin == .drop ? -56 : 64 }
}

/// A card landing on the Shelf, once, when it first appears.
struct ShelfLanding: ViewModifier {
    private let arrival: ShelfArrival?
    @ViewState private var hasLanded: Bool
    @Environment(\.monoReduceMotion) private var reduceMotion

    init(_ arrival: ShelfArrival?) {
        self.arrival = arrival
        _hasLanded = ViewState(initialValue: arrival == nil)
    }

    func body(content: Content) -> some View {
        let isAway = !hasLanded && !reduceMotion
        content
            .scaleEffect(isAway ? 0.72 : 1)
            .rotationEffect(.degrees(isAway ? arrival?.angle ?? 0 : 0))
            .offset(y: isAway ? arrival?.height ?? 0 : 0)
            .opacity(hasLanded ? 1 : 0)
            .onAppear {
                guard !hasLanded else { return }
                let delay = reduceMotion ? 0 : arrival?.delay ?? 0
                withAnimation(MonoMotion.activity.animation(reduceMotion: reduceMotion).delay(delay)) { hasLanded = true }
            }
    }
}

/// A card under the pointer rises; a card held leans, ready to go.
struct ShelfCardPosture: ViewModifier {
    let isHovered: Bool
    let isHeld: Bool
    @Environment(\.monoReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let moves = !reduceMotion
        content
            .scaleEffect(moves && isHeld ? 1.05 : 1)
            .rotationEffect(.degrees(moves && isHeld ? -4 : (moves && isHovered ? 1.2 : 0)))
            .offset(y: moves && isHeld ? -4 : (moves && isHovered ? -2 : 0))
            .brightness(!moves && (isHeld || isHovered) ? 0.06 : 0)
            .animation(MonoMotion.transition.animation(reduceMotion: reduceMotion), value: isHeld)
            .animation(MonoMotion.hover.animation(reduceMotion: reduceMotion), value: isHovered)
    }
}

private struct ShelfDeparture: ViewModifier {
    let isGone: Bool

    func body(content: Content) -> some View {
        content.rotationEffect(.degrees(isGone ? 9 : 0)).offset(y: isGone ? 64 : 0).opacity(isGone ? 0 : 1)
    }
}

extension AnyTransition {
    /// Removed cards drop towards the undo, which sends them back up. The
    /// arrival is `ShelfLanding`'s.
    static func shelfCard(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .asymmetric(
            insertion: .identity,
            removal: .modifier(active: ShelfDeparture(isGone: true), identity: ShelfDeparture(isGone: false))
        )
    }
}

/// Tells when the pointer is over a view although the Shelf's window is not
/// the key one. Lets every click through.
struct ShelfHoverArea: NSViewRepresentable {
    let onChange: @MainActor (Bool) -> Void

    final class Area: NSView {
        var onChange: (@MainActor (Bool) -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            for area in trackingAreas { removeTrackingArea(area) }
            addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self
            ))
        }

        override func mouseEntered(with event: NSEvent) { onChange?(true) }
        override func mouseExited(with event: NSEvent) { onChange?(false) }
    }

    func makeNSView(context: Context) -> Area {
        let area = Area()
        area.onChange = onChange
        area.setAccessibilityElement(false)
        return area
    }

    func updateNSView(_ area: Area, context: Context) { area.onChange = onChange }
}

/// The light that breathes at the bottom of the zone under a drag. A layer
/// animated by the render server: no work per frame in MONO, and nothing at
/// all once the view leaves the window.
struct ShelfBreathingLight: NSViewRepresentable {
    let color: Color
    let reduceMotion: Bool

    final class Light: NSView {
        static let key = "breathing"
        let light = CAGradientLayer()
        var breathes = false { didSet { if breathes != oldValue { update() } } }

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            light.type = .radial
            light.startPoint = CGPoint(x: 0.5, y: 0)
            light.endPoint = CGPoint(x: 1, y: 1)
            layer?.addSublayer(light)
            setAccessibilityElement(false)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            light.anchorPoint = CGPoint(x: 0.5, y: 0)
            light.bounds = bounds
            light.position = CGPoint(x: bounds.midX, y: bounds.minY)
            CATransaction.commit()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            update()
        }

        private func update() {
            guard breathes, window != nil else {
                light.removeAnimation(forKey: Self.key)
                return
            }
            guard light.animation(forKey: Self.key) == nil else { return }
            let opacity = CABasicAnimation(keyPath: "opacity")
            opacity.fromValue = 0.45
            opacity.toValue = 1
            let height = CABasicAnimation(keyPath: "transform.scale.y")
            height.fromValue = 0.8
            height.toValue = 1.15
            let breath = CAAnimationGroup()
            breath.animations = [opacity, height]
            breath.duration = 0.9
            breath.autoreverses = true
            breath.repeatCount = .infinity
            breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            breath.monoFrameRate(.loop)
            light.add(breath, forKey: Self.key)
        }
    }

    func makeNSView(context: Context) -> Light { Light() }

    func updateNSView(_ view: Light, context: Context) {
        let color = NSColor(color)
        view.light.colors = [color.withAlphaComponent(0.6).cgColor, color.withAlphaComponent(0).cgColor]
        view.breathes = !reduceMotion
    }
}

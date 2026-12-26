// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoDesignSystem
import SwiftUI

// The strip of pages, moved by Core Animation.
//
// Moved by SwiftUI, a page turn updated the tree of the whole window at each
// of some ninety frames, and a swipe did it at each event. Here the pages are
// a tree of their own inside a view; the view is put where it belongs at once
// and the render server makes the journey. See docs/performance.md.

/// A SwiftUI tree of its own inside another. What animates in it updates it
/// alone, and what animates around it does not update it.
///
/// It answers the pointer as the Island's own view does: in a panel that is
/// never key, at the first click, and at the same pace.
final class IslandSubtreeHost: IslandPointerHostingView<AnyView> {
    override class var keepsPointerNews: Bool { true }

    required init(rootView: AnyView) {
        super.init(rootView: rootView)
        // The camera housing is the Island's business, not that of a part of it.
        safeAreaRegions = []
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var safeAreaInsets: NSEdgeInsets { NSEdgeInsetsZero }
    override var safeAreaRect: NSRect { bounds }

    /// Everything the surroundings say (theme, density, motion, liveness)
    /// holds inside too.
    static func root(_ content: some View, _ environment: EnvironmentValues) -> AnyView {
        AnyView(content.environment(\.self, environment))
    }
}

/// The pages side by side, at their place.
struct IslandPageStrip<Pages: View>: NSViewRepresentable {
    let pager: IslandPager
    /// From one page to the next.
    let stride: CGFloat
    let pages: Pages

    init(pager: IslandPager, stride: CGFloat, @ViewBuilder pages: () -> Pages) {
        self.pager = pager
        self.stride = stride
        self.pages = pages()
    }

    func makeNSView(context: Context) -> IslandPageStripView {
        let view = IslandPageStripView(rootView: IslandSubtreeHost.root(pages, context.environment))
        view.pager = pager
        pager.strip = view
        return view
    }

    func updateNSView(_ view: IslandPageStripView, context: Context) {
        view.host.rootView = IslandSubtreeHost.root(pages, context.environment)
        view.reduceMotion = context.environment.monoReduceMotion
        view.stride = stride
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: IslandPageStripView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }
}

final class IslandPageStripView: NSView {
    let host: IslandSubtreeHost
    weak var pager: IslandPager?
    var reduceMotion = false
    var stride: CGFloat = 0 { didSet { if stride != oldValue { place(animated: false) } } }

    init(rootView: AnyView) {
        host = IslandSubtreeHost(rootView: rootView)
        super.init(frame: .zero)
        wantsLayer = true
        // The Island's own shape hides the pages that are not on screen.
        layer?.masksToBounds = false
        addSubview(host)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    /// The host is as wide as every page; only the view's own clicks are its.
    override func layout() {
        super.layout()
        place(animated: false)
    }

    /// Where the strip is now, whatever is still on its way on screen.
    var offset: CGFloat { pager.map { -CGFloat($0.page) * stride + $0.drag } ?? 0 }

    /// Puts the strip where the pager says. Animated, the strip is there at
    /// once for the pointer and glides there on screen. A new journey is
    /// added to one under way: neither the place nor the speed jumps.
    func place(animated: Bool) {
        let count = CGFloat(max(pager?.count ?? 1, 1))
        let old = host.frame.minX
        let frame = CGRect(x: offset, y: 0, width: stride * count, height: bounds.height)
        guard frame != host.frame else { return }
        host.frame = frame
        guard animated, window != nil, frame.minX != old, let layer = host.layer else { return }
        let slide = MonoLayerMotion(.layout, reduceMotion: reduceMotion)
            .animation(keyPath: "position.x", from: old - frame.minX, to: CGFloat(0))
        slide.isAdditive = true
        // To the last pixel: a page is a long way, and it is not MONO that draws.
        if let spring = slide as? CASpringAnimation { spring.duration = spring.settlingDuration }
        layer.addJourney(slide)
    }
}

private extension CALayer {
    /// Beside the journeys still under way, never in place of one: added
    /// together, additive animations keep the place and the speed. Each
    /// leaves by itself when it ends.
    func addJourney(_ animation: CAAnimation) {
        let taken = Set(animationKeys() ?? [])
        let place = (0...taken.count).first { !taken.contains("mono.journey.\($0)") } ?? taken.count
        add(animation, forKey: "mono.journey.\(place)")
    }
}

// MARK: - Dots

/// Where the dots stand. Pure.
enum IslandPageDotGeometry {
    static let side: CGFloat = 6
    static let currentWidth: CGFloat = 16

    static func width(of index: Int, on page: Int) -> CGFloat { index == page ? currentWidth : side }

    /// How far a dot is pushed by the current one before it.
    static func push(of index: Int, on page: Int) -> CGFloat { index > page ? currentWidth - side : 0 }
}

/// One dot, drawn by a layer. SwiftUI puts it in its new place at once; the
/// layer makes the journey, the growth and the change of shade.
struct IslandPageDot: NSViewRepresentable {
    let index: Int
    let page: Int
    let color: Color

    func makeNSView(context: Context) -> IslandPageDotView { IslandPageDotView() }

    func updateNSView(_ view: IslandPageDotView, context: Context) {
        view.show(
            index: index, page: page, color: NSColor(color).cgColor,
            motion: MonoLayerMotion(.layout, reduceMotion: context.environment.monoReduceMotion)
        )
    }
}

final class IslandPageDotView: NSView {
    let dot = CALayer()
    private(set) var page: Int?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        dot.anchorPoint = CGPoint(x: 0, y: 0.5)
        dot.cornerRadius = IslandPageDotGeometry.side / 2
        layer?.addSublayer(dot)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Clicks go to the button it is the label of.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dot.position = CGPoint(x: 0, y: bounds.midY)
        CATransaction.commit()
    }

    func show(index: Int, page: Int, color: CGColor, motion: MonoLayerMotion) {
        let old = self.page
        let oldColor = dot.backgroundColor
        self.page = page
        let size = CGSize(width: IslandPageDotGeometry.width(of: index, on: page), height: IslandPageDotGeometry.side)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dot.bounds = CGRect(origin: .zero, size: size)
        dot.backgroundColor = color
        CATransaction.commit()
        guard let old, old != page, window != nil else { return }
        // Added to what is still under way, like the strip.
        func travel(_ keyPath: String, _ distance: CGFloat) {
            guard distance != 0 else { return }
            let animation = motion.animation(keyPath: keyPath, from: distance, to: CGFloat(0))
            animation.isAdditive = true
            dot.addJourney(animation)
        }
        travel("position.x", IslandPageDotGeometry.push(of: index, on: old) - IslandPageDotGeometry.push(of: index, on: page))
        travel("bounds.size.width", IslandPageDotGeometry.width(of: index, on: old) - size.width)
        if let oldColor, oldColor != color {
            dot.add(motion.animation(keyPath: "backgroundColor", from: oldColor, to: color), forKey: "mono.shade")
        }
    }
}

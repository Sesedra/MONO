// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

// The moving selection: one highlight that travels between rows, instead of
// each row lighting up in turn.
//
// How it is built, and why:
//
//  - The highlight is a Core Animation layer. A keyboard cursor is retargeted
//    at the rate of a held arrow key; iteration 02 measured what it costs to
//    drive that kind of motion with SwiftUI frames. Here the app sets a
//    target and the render server does the rest.
//  - It lives in the *background* of the list's content, so it scrolls with
//    the rows and never takes part in their layout. Moving the selection
//    changes one value read by the background; no row is laid out again.
//  - Each retarget starts from where the highlight is on screen at that
//    instant, so a move can be interrupted by the next one.
//  - With Reduce Motion the highlight jumps.
//
// Use, in a list driven by arrow keys while the text focus stays in a field:
//
//     ScrollView {
//         VStack(spacing: 0) {
//             ForEach(results) { result in
//                 MonoResultRow(…, isSelected: result.id == selection)
//                     .monoSelectionAnchor(result.id)
//             }
//         }
//         .monoSelectionHighlight(selection, generation: resultsGeneration)
//     }
//
// Rules for the views that use it:
//
//  1. A row does not draw its own selection (`MonoResultRow` does not), and
//     does not change size when it is selected.
//  2. `generation` is a counter the caller bumps when the list's content is
//     replaced (a new query). The highlight then jumps to the selected row
//     instead of gliding across rows that have nothing to do with each other.
//  3. The highlight needs the selected row to exist: with a lazy stack,
//     scroll to the selection first.

// MARK: - Gliding layers (shared by the selection, the layout preview and the
// placement overlay)

/// How one gliding region is drawn. Colours are resolved against the view's
/// appearance, so dynamic colours follow light and dark.
struct MonoGlideStyle {
    var fill: Color
    var stroke: Color = .clear
    var lineWidth: CGFloat = 0
    var radius: CGFloat
    /// A second line outside the first, for a region drawn over arbitrary
    /// content (the placement overlay).
    var outerStroke: Color = .clear
    var outerLineWidth: CGFloat = 0
}

/// Rounded rectangles that glide to their targets. Internal: use
/// `MonoSelectionHighlight`, `MonoDisplayArrangement` or
/// `MonoPlacementOverlay`.
struct MonoGlideLayers: NSViewRepresentable {
    let rects: [CGRect]
    let style: MonoGlideStyle
    var motion: MonoMotion = .cursor
    /// When it changes, the regions jump to their targets.
    var generation: Int = 0

    func makeNSView(context: Context) -> MonoGlideView { MonoGlideView() }

    func updateNSView(_ view: MonoGlideView, context: Context) {
        view.apply(
            rects: rects, style: style, spring: motion.parameters,
            generation: generation, reduceMotion: context.environment.monoReduceMotion
        )
    }
}

/// A flipped view (origin at the top left, like SwiftUI) whose sublayers are
/// the regions. Nothing is drawn by the app while they move: each move is a
/// spring animation added to a layer.
final class MonoGlideView: NSView {
    private struct Region {
        let outer: CALayer
        let inner: CALayer
        var target: CGRect?
    }

    private var regions: [Region] = []
    private var style: MonoGlideStyle?
    private var generation = 0
    private var hasApplied = false

    /// Duration of the fade of a region that appears or goes away.
    static let fadeDuration: CFTimeInterval = 0.09

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { true }

    /// The regions are decoration behind or above real controls.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyStyle()
    }

    func apply(rects: [CGRect], style: MonoGlideStyle, spring: MonoSpring, generation: Int, reduceMotion: Bool) {
        let jumps = reduceMotion || generation != self.generation || !hasApplied
        self.generation = generation
        self.style = style
        hasApplied = true

        while regions.count < rects.count {
            let outer = CALayer()
            let inner = CALayer()
            outer.opacity = 0
            outer.addSublayer(inner)
            layer?.addSublayer(outer)
            regions.append(Region(outer: outer, inner: inner, target: nil))
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyStyle()
        for index in regions.indices {
            let target: CGRect? = index < rects.count ? Self.usable(rects[index]) : nil
            move(index, to: target, spring: spring, jumps: jumps)
        }
        CATransaction.commit()
    }

    private static func usable(_ rect: CGRect) -> CGRect? {
        guard rect.width > 0, rect.height > 0, rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.width.isFinite, rect.height.isFinite
        else { return nil }
        return rect
    }

    private func move(_ index: Int, to target: CGRect?, spring: MonoSpring, jumps: Bool) {
        let region = regions[index]
        let previous = region.target
        guard target != previous else { return }
        regions[index].target = target

        guard let target else {
            // Going away: a short fade, where it is.
            fade(region.outer, to: 0)
            return
        }
        let position = CGPoint(x: target.midX, y: target.midY)
        let bounds = CGRect(origin: .zero, size: target.size)

        if previous == nil || jumps {
            region.outer.removeAnimation(forKey: "mono.position")
            region.outer.removeAnimation(forKey: "mono.bounds")
            region.inner.removeAnimation(forKey: "mono.position")
            region.inner.removeAnimation(forKey: "mono.bounds")
            setGeometry(region, position: position, bounds: bounds)
            if previous == nil { fade(region.outer, to: 1) }
            return
        }

        // Start from where the region is on screen now, so a move that is
        // interrupted bends instead of restarting.
        let shown = region.outer.presentation() ?? region.outer
        let fromPosition = shown.position
        let fromBounds = shown.bounds
        setGeometry(region, position: position, bounds: bounds)
        add(spring, to: region.outer, keyPath: "position", key: "mono.position",
            from: NSValue(point: fromPosition), to: NSValue(point: position))
        add(spring, to: region.outer, keyPath: "bounds", key: "mono.bounds",
            from: NSValue(rect: fromBounds), to: NSValue(rect: bounds))
        let inset = style?.outerLineWidth ?? 0
        add(spring, to: region.inner, keyPath: "position", key: "mono.position",
            from: NSValue(point: CGPoint(x: fromBounds.midX, y: fromBounds.midY)),
            to: NSValue(point: CGPoint(x: bounds.midX, y: bounds.midY)))
        add(spring, to: region.inner, keyPath: "bounds", key: "mono.bounds",
            from: NSValue(rect: CGRect(origin: .zero, size: fromBounds.insetBy(dx: inset, dy: inset).size)),
            to: NSValue(rect: CGRect(origin: .zero, size: bounds.insetBy(dx: inset, dy: inset).size)))
    }

    private func setGeometry(_ region: Region, position: CGPoint, bounds: CGRect) {
        let inset = style?.outerLineWidth ?? 0
        region.outer.position = position
        region.outer.bounds = bounds
        let innerBounds = bounds.insetBy(dx: inset, dy: inset)
        region.inner.position = CGPoint(x: bounds.midX, y: bounds.midY)
        region.inner.bounds = CGRect(origin: .zero, size: CGSize(
            width: max(innerBounds.width, 0), height: max(innerBounds.height, 0)
        ))
    }

    private func add(
        _ spring: MonoSpring, to layer: CALayer, keyPath: String, key: String, from: NSValue, to: NSValue
    ) {
        let animation = CASpringAnimation(keyPath: keyPath)
        // The same spring as the SwiftUI token: response and damping
        // fraction, expressed as stiffness and damping for a mass of one.
        animation.mass = 1
        animation.stiffness = pow(2 * .pi / spring.response, 2)
        animation.damping = 4 * .pi * spring.dampingFraction / spring.response
        animation.fromValue = from
        animation.toValue = to
        animation.duration = animation.settlingDuration
        layer.add(animation, forKey: key)
    }

    private func fade(_ layer: CALayer, to opacity: Float) {
        let shown = layer.presentation()?.opacity ?? layer.opacity
        layer.opacity = opacity
        guard window != nil, shown != opacity else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = shown
        animation.toValue = opacity
        animation.duration = Self.fadeDuration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(animation, forKey: "mono.opacity")
    }

    private func applyStyle() {
        guard let style else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let fill = NSColor(style.fill).cgColor
            let stroke = NSColor(style.stroke).cgColor
            let outerStroke = NSColor(style.outerStroke).cgColor
            for region in regions {
                region.outer.cornerRadius = style.radius
                region.outer.cornerCurve = .continuous
                region.outer.borderWidth = style.outerLineWidth
                region.outer.borderColor = outerStroke
                region.inner.cornerRadius = max(style.radius - style.outerLineWidth, 0)
                region.inner.cornerCurve = .continuous
                region.inner.backgroundColor = fill
                region.inner.borderWidth = style.lineWidth
                region.inner.borderColor = stroke
            }
        }
    }
}

// MARK: - Selection highlight

/// The fill of the selected row of a list, as one shape that glides from row
/// to row. Fills the area it is given; `frame` is the selected row's frame in
/// that area (origin at the top left), or `nil` when nothing is selected.
///
/// Most lists use `monoSelectionAnchor(_:)` and `monoSelectionHighlight(_:)`
/// instead, which find the frame themselves.
public struct MonoSelectionHighlight: View {
    let frame: CGRect?
    let radius: CGFloat?
    let generation: Int
    let isOutlined: Bool
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoMetrics) private var metrics
    @Environment(\.colorSchemeContrast) private var contrast

    /// - Parameters:
    ///   - radius: corner radius; the row radius of the density by default.
    ///   - generation: bump it when the list's content is replaced, so the
    ///     highlight jumps rather than glides.
    ///   - isOutlined: draws the selection outline around the fill, in
    ///     every appearance and not only with Increase Contrast. For a
    ///     surface whose cursor is the keyboard focus itself (a grid with no
    ///     text field: the layout picker): the fill alone is a step of
    ///     1.3:1, the outline is the ring that is seen.
    public init(frame: CGRect?, radius: CGFloat? = nil, generation: Int = 0, isOutlined: Bool = false) {
        self.frame = frame
        self.radius = radius
        self.generation = generation
        self.isOutlined = isOutlined
    }

    public var body: some View {
        MonoGlideLayers(
            rects: frame.map { [$0] } ?? [],
            // The fill is a quiet step above the surface (about 1.3:1 to
            // 1.6:1). With Increase Contrast it gains the selection outline.
            style: MonoGlideStyle(
                fill: theme.fillSelected,
                stroke: isOutlined || contrast == .increased ? theme.selectionStroke : .clear,
                lineWidth: isOutlined || contrast == .increased ? MonoStroke.selection : 0,
                radius: radius ?? metrics.rowRadius
            ),
            motion: .cursor,
            generation: generation
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct MonoSelectionAnchorKey: PreferenceKey {
    static var defaultValue: [AnyHashable: Anchor<CGRect>] { [:] }

    static func reduce(value: inout [AnyHashable: Anchor<CGRect>], nextValue: () -> [AnyHashable: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

public extension View {
    /// Declares this view as a place the selection highlight can rest on.
    /// The identifier is the one handed to `monoSelectionHighlight(_:)`.
    func monoSelectionAnchor<ID: Hashable>(_ id: ID) -> some View {
        anchorPreference(key: MonoSelectionAnchorKey.self, value: .bounds) { [AnyHashable(id): $0] }
    }

    /// Draws the moving selection highlight behind this container, on the
    /// child that declared `monoSelectionAnchor(selection)`. Apply it to the
    /// content of the scroll view, not to the scroll view, so the highlight
    /// scrolls with the rows.
    ///
    /// - Parameters:
    ///   - inset: grows (negative) or shrinks the highlight around the row.
    ///   - generation: bump it when the content is replaced; the highlight
    ///     then jumps instead of gliding.
    func monoSelectionHighlight<ID: Hashable>(
        _ selection: ID?, radius: CGFloat? = nil, inset: CGFloat = 0, generation: Int = 0,
        isOutlined: Bool = false
    ) -> some View {
        backgroundPreferenceValue(MonoSelectionAnchorKey.self) { anchors in
            GeometryReader { proxy in
                MonoSelectionHighlight(
                    frame: selection
                        .flatMap { anchors[AnyHashable($0)] }
                        .map { proxy[$0].insetBy(dx: inset, dy: inset) },
                    radius: radius, generation: generation, isOutlined: isOutlined
                )
            }
        }
    }
}

// MARK: - Moving in a grid

/// A direction of the arrow keys.
public enum MonoMoveDirection: Sendable, CaseIterable {
    case up, down, left, right
}

/// Where the cursor of a grid goes when an arrow key is pressed. Pure: the
/// view that owns the keys calls it and stores the result.
public enum MonoGridNavigation {
    /// The index reached from `index` in a grid of `count` cells laid out in
    /// rows of `columns`. The cursor stops at the edges (it does not wrap),
    /// and going down from a column that the last row does not have lands on
    /// the last cell.
    ///
    /// - Parameter isEnabled: cells that cannot be selected are skipped in
    ///   the direction of travel; when there is none further, the cursor
    ///   stays where it is.
    public static func index(
        from index: Int?, moving direction: MonoMoveDirection, count: Int, columns: Int,
        isEnabled: (Int) -> Bool = { _ in true }
    ) -> Int? {
        guard count > 0, columns > 0 else { return nil }
        guard let index, (0..<count).contains(index) else {
            return (0..<count).first(where: isEnabled)
        }
        var current = index
        while let next = step(from: current, direction, count: count, columns: columns) {
            if isEnabled(next) { return next }
            current = next
        }
        return index
    }

    private static func step(from index: Int, _ direction: MonoMoveDirection, count: Int, columns: Int) -> Int? {
        let column = index % columns
        switch direction {
        case .left:
            return column > 0 ? index - 1 : nil
        case .right:
            return column < columns - 1 && index + 1 < count ? index + 1 : nil
        case .up:
            return index - columns >= 0 ? index - columns : nil
        case .down:
            if index + columns < count { return index + columns }
            // A shorter last row: land on its last cell.
            let lastRowStart = ((count - 1) / columns) * columns
            return index < lastRowStart ? count - 1 : nil
        }
    }
}

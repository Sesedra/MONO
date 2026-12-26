// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

// Gauges and meters: how MONO shows a quantity. All of them take a value
// from 0 to 1 and a tone. The tone is redundant on purpose: the length of the
// fill, a glyph or the number next to it always says the same thing.

func monoClamp(_ value: Double) -> Double {
    // A value that is not a number (a division by zero upstream) is drawn
    // as empty, never passed on to a frame or a percentage (QA3-37).
    guard value.isFinite else { return 0 }
    return min(max(value, 0), 1)
}

private func monoPercentText(_ value: Double) -> Text {
    Text(monoClamp(value), format: .percent.precision(.fractionLength(0)))
}

// MARK: - Ring gauge

/// A ring that fills clockwise from the top. For one quantity that deserves a
/// glance: battery in a tile, CPU, a timer. `label` is drawn in the centre.
///
/// Like the linear meter, the ring is two Core Animation layers and its arc
/// moves in the render server: the same spring, no work in the app per frame.
public struct MonoRingGauge<Label: View>: View {
    let value: Double?
    let tone: MonoTone
    let size: CGFloat
    let lineWidth: CGFloat
    let label: Label
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoReduceMotion) private var reduceMotion

    /// - Parameters:
    ///   - value: 0…1, or `nil` when the value is not known yet (track only).
    ///   - size: outer diameter. 20 sits in a row, 36 in a tile, 56 is a hero.
    ///   - lineWidth: defaults to an eleventh of the diameter, at least 2 points.
    public init(
        value: Double?,
        tone: MonoTone = .neutral,
        size: CGFloat = 36,
        lineWidth: CGFloat? = nil,
        @ViewBuilder label: () -> Label
    ) {
        self.value = value
        self.tone = tone
        self.size = size
        self.lineWidth = lineWidth ?? max(2, (size / 11).rounded())
        self.label = label()
    }

    public var body: some View {
        ZStack {
            MonoRingRepresentable(
                fraction: value.map { CGFloat(monoClamp($0)) },
                lineWidth: lineWidth,
                stroke: NSColor(theme.color(tone)),
                track: NSColor(theme.surfaceSunken),
                motion: MonoLayerMotion(.gauge, reduceMotion: reduceMotion)
            )
            // Layers, not controls: a click goes to what is around them.
            .allowsHitTesting(false)
            label
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityValue(value.map { monoPercentText($0) } ?? Text(verbatim: "—"))
    }
}

public extension MonoRingGauge where Label == EmptyView {
    init(value: Double?, tone: MonoTone = .neutral, size: CGFloat = 36, lineWidth: CGFloat? = nil) {
        self.init(value: value, tone: tone, size: size, lineWidth: lineWidth) { EmptyView() }
    }
}

// MARK: - Linear meter

/// A horizontal bar for a quantity in a row or a tile: memory, storage,
/// battery in the compact Island. Give it a width; it is 4 points high.
///
/// The continuous bar is drawn with Core Animation layers, and its fill
/// moves to a new value in the system's render server: the app does no work
/// per frame. Measured on the real app (docs/performance.md, iteration 03):
/// animated by SwiftUI, each new reading cost about 36 frames of the whole
/// window's update cycle per meter, which was nearly all of the CPU the open
/// Island used.
public struct MonoLinearMeter: View {
    let value: Double?
    let tone: MonoTone
    let height: CGFloat
    let segments: Int?
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoReduceMotion) private var reduceMotion

    /// - Parameter segments: when set, the meter is drawn as that many
    ///   separate steps, for quantities that read better as "3 of 5".
    public init(value: Double?, tone: MonoTone = .neutral, height: CGFloat = 4, segments: Int? = nil) {
        self.value = value
        self.tone = tone
        self.height = height
        self.segments = segments.map { max($0, 2) }
    }

    public var body: some View {
        let _ = MonoProbe.hit("body.MonoLinearMeter")
        Group {
            if let segments {
                let lit = value.map { $0 <= 0 ? 0 : max(1, Int((monoClamp($0) * Double(segments)).rounded())) } ?? 0
                HStack(spacing: 2) {
                    ForEach(0..<segments, id: \.self) { index in
                        Capsule().fill(index < lit ? theme.color(tone) : theme.surfaceSunken)
                    }
                }
                // Steps change colour a few times in a meter's life: SwiftUI
                // animates those.
                .monoAnimation(.gauge, value: value)
            } else {
                MonoMeterBarRepresentable(
                    fraction: value.map { CGFloat(monoClamp($0)) },
                    fill: NSColor(theme.color(tone)),
                    track: NSColor(theme.surfaceSunken),
                    motion: MonoLayerMotion(.gauge, reduceMotion: reduceMotion)
                )
                // Layers, not controls: a click goes to what is around them.
                .allowsHitTesting(false)
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityValue(value.map { monoPercentText($0) } ?? Text(verbatim: "—"))
    }
}

/// How a layer moves to a new value: a motion token translated for Core
/// Animation. The spring is the token's own (same response, same damping),
/// cut where the remaining travel is far below a pixel; with reduced motion
/// it is the same short ease the token becomes in SwiftUI.
public struct MonoLayerMotion: Equatable {
    enum Curve: Equatable {
        case spring(response: Double, dampingFraction: Double)
        case easeOut
    }

    let curve: Curve
    let duration: TimeInterval

    public init(_ motion: MonoMotion, reduceMotion: Bool) {
        if reduceMotion {
            curve = .easeOut
            duration = motion.reducedDuration
        } else {
            let spring = motion.parameters
            curve = .spring(response: spring.response, dampingFraction: spring.dampingFraction)
            // A critically damped spring has 0.5 % of its way left after
            // 1.2 × its response: nothing a meter can show.
            duration = max(motion.settlingTime, spring.response * 1.2)
        }
    }

    public func animation(keyPath: String, from: Any?, to: Any?) -> CABasicAnimation {
        let animation: CABasicAnimation
        switch curve {
        case .spring(let response, let dampingFraction):
            let spring = CASpringAnimation(keyPath: keyPath)
            // The same spring as SwiftUI's `spring(response:dampingFraction:)`:
            // unit mass, the stiffness that gives the response, the damping
            // that gives the fraction.
            let omega = 2 * Double.pi / response
            spring.mass = 1
            spring.stiffness = omega * omega
            spring.damping = 2 * dampingFraction * omega
            animation = spring
        case .easeOut:
            animation = CABasicAnimation(keyPath: keyPath)
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        }
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        return animation
    }
}

/// Where the fill of a meter ends. Pure, so it is tested without a window.
enum MonoMeterGeometry {
    /// Width of the fill for `fraction` (0…1, `nil`: unknown) in a bar of
    /// `size`. Nothing for nothing; otherwise never shorter than a dot, so
    /// that "a little" is visible.
    static func fillWidth(fraction: CGFloat?, in size: CGSize) -> CGFloat {
        guard let fraction, fraction > 0, size.width > 0 else { return 0 }
        return min(size.width, max(size.height, size.width * min(fraction, 1)))
    }
}

/// Hosts the ring as Core Animation layers.
private struct MonoRingRepresentable: NSViewRepresentable {
    let fraction: CGFloat?
    let lineWidth: CGFloat
    let stroke: NSColor
    let track: NSColor
    let motion: MonoLayerMotion

    func makeNSView(context: Context) -> MonoRingView { MonoRingView() }

    func updateNSView(_ view: MonoRingView, context: Context) {
        view.configure(fraction: fraction, lineWidth: lineWidth, stroke: stroke, track: track, motion: motion)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MonoRingView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 36, height: 36))
    }
}

/// A track and an arc, both stroked circles that start at the top and turn
/// clockwise. The arc's end is animated by the render server.
final class MonoRingView: NSView {
    private static let endKey = "mono.ring.end"
    private static let opacityKey = "mono.ring.opacity"
    private static let colorKey = "mono.ring.color"

    private let trackLayer = CAShapeLayer()
    private let arcLayer = CAShapeLayer()
    private var fraction: CGFloat?
    private var lineWidth: CGFloat = 3
    private var strokeColor = NSColor.white
    private var trackColor = NSColor.gray
    private var motion: MonoLayerMotion?
    private var isConfigured = false
    private var hasDrawnValue = false

    /// The number of animations started, for tests.
    private(set) var animationCount = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setAccessibilityElement(false)
        for shape in [trackLayer, arcLayer] {
            shape.fillColor = nil
            layer?.addSublayer(shape)
        }
        arcLayer.lineCap = .round
        arcLayer.opacity = 0
        arcLayer.strokeEnd = 0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(fraction: CGFloat?, lineWidth: CGFloat, stroke: NSColor, track: NSColor, motion: MonoLayerMotion) {
        self.fraction = fraction
        self.lineWidth = lineWidth
        self.motion = motion
        strokeColor = stroke
        trackColor = track
        isConfigured = true
        apply(animated: true)
    }

    override func layout() {
        super.layout()
        apply(animated: false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        apply(animated: false)
    }

    /// Where the arc is heading to (0…1), for tests. 0 while nothing is known.
    var arcEnd: CGFloat { arcLayer.opacity > 0 ? arcLayer.strokeEnd : 0 }

    /// The circle both layers stroke: from twelve o'clock, clockwise, in the
    /// layer's own coordinates (y upwards, or downwards when AppKit flips
    /// the geometry of the tree).
    static func ringPath(in size: CGSize, lineWidth: CGFloat, yPointsDown: Bool) -> CGPath {
        let radius = max(0, (min(size.width, size.height) - lineWidth) / 2)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let top: CGFloat = yPointsDown ? -.pi / 2 : .pi / 2
        let path = CGMutablePath()
        // `clockwise` is meant for y upwards; with y downwards the same turn
        // on screen is the other way round in the path's coordinates.
        path.addArc(
            center: center, radius: radius, startAngle: top,
            endAngle: yPointsDown ? top + 2 * .pi : top - 2 * .pi, clockwise: !yPointsDown
        )
        return path
    }

    private func apply(animated: Bool) {
        let size = bounds.size
        let isVisible = fraction != nil
        let end = fraction ?? arcLayer.strokeEnd
        var strokeCG = arcLayer.strokeColor
        var trackCG = trackLayer.strokeColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            strokeCG = strokeColor.cgColor
            trackCG = trackColor.cgColor
        }

        let shown = arcLayer.presentation() ?? arcLayer
        let oldEnd = arcLayer.animation(forKey: Self.endKey) != nil ? shown.strokeEnd : arcLayer.strokeEnd
        let oldOpacity = arcLayer.animation(forKey: Self.opacityKey) != nil ? shown.opacity : arcLayer.opacity
        let oldColor = arcLayer.strokeColor
        let wasVisible = arcLayer.opacity > 0

        let path = Self.ringPath(
            in: size, lineWidth: lineWidth, yPointsDown: layer?.contentsAreFlipped() ?? false
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for shape in [trackLayer, arcLayer] {
            shape.frame = CGRect(origin: .zero, size: size)
            shape.path = path
            shape.lineWidth = lineWidth
        }
        trackLayer.strokeColor = trackCG
        arcLayer.strokeColor = strokeCG
        arcLayer.strokeEnd = end
        arcLayer.opacity = isVisible ? 1 : 0
        CATransaction.commit()

        let canAnimate = animated && hasDrawnValue && window != nil && size.width > 0
        if isConfigured, size.width > 0 { hasDrawnValue = true }
        guard canAnimate, let motion else {
            if !animated { return }
            arcLayer.removeAnimation(forKey: Self.endKey)
            arcLayer.removeAnimation(forKey: Self.opacityKey)
            arcLayer.removeAnimation(forKey: Self.colorKey)
            return
        }
        // The arc's travel in points, to leave out a move nobody can see.
        let circumference = CGFloat.pi * max(0, min(size.width, size.height) - lineWidth)
        if isVisible, wasVisible, abs(oldEnd - end) * circumference >= MonoMeterBarView.smallestVisibleMove {
            add(motion.animation(keyPath: "strokeEnd", from: oldEnd, to: end), key: Self.endKey)
        }
        if isVisible != wasVisible {
            add(motion.animation(keyPath: "opacity", from: oldOpacity, to: isVisible ? 1 : 0), key: Self.opacityKey)
        }
        if isVisible, wasVisible, let oldColor, let strokeCG, oldColor != strokeCG {
            add(motion.animation(keyPath: "strokeColor", from: oldColor, to: strokeCG), key: Self.colorKey)
        }
    }

    private func add(_ animation: CABasicAnimation, key: String) {
        // A reading moves by itself, not under the hand.
        animation.monoFrameRate(.glide)
        animationCount += 1
        arcLayer.add(animation, forKey: key)
    }
}

/// Hosts the bar as Core Animation layers.
private struct MonoMeterBarRepresentable: NSViewRepresentable {
    let fraction: CGFloat?
    let fill: NSColor
    let track: NSColor
    let motion: MonoLayerMotion

    func makeNSView(context: Context) -> MonoMeterBarView { MonoMeterBarView() }

    func updateNSView(_ view: MonoMeterBarView, context: Context) {
        view.configure(fraction: fraction, fill: fill, track: track, motion: motion)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MonoMeterBarView, context: Context) -> CGSize? {
        // As wide and as high as it is given, like the shape it replaces.
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 40, height: 4))
    }
}

/// A track and a fill, both capsules. The fill is a layer anchored on its
/// leading edge whose width is animated by the render server: no layout, no
/// drawing and no frame callback in the app while it moves, and the
/// animation ends by itself.
final class MonoMeterBarView: NSView {
    private static let widthKey = "mono.meter.width"
    private static let opacityKey = "mono.meter.opacity"
    private static let colorKey = "mono.meter.color"
    /// Half a pixel on a Retina display. A smaller move is applied without
    /// an animation: nobody can see it travel.
    static let smallestVisibleMove: CGFloat = 0.25

    private let trackLayer = CALayer()
    private let fillLayer = CALayer()
    private var fraction: CGFloat?
    private var fillColor = NSColor.white
    private var trackColor = NSColor.gray
    private var motion: MonoLayerMotion?
    private var isConfigured = false
    /// False until what it was first given has been drawn at a real size:
    /// the meter appears at its value, and only later changes are animated.
    private var hasDrawnValue = false

    /// The number of animations started, for tests.
    private(set) var animationCount = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setAccessibilityElement(false)
        fillLayer.anchorPoint = CGPoint(x: 0, y: 0.5)
        fillLayer.opacity = 0
        layer?.addSublayer(trackLayer)
        layer?.addSublayer(fillLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // Layers, not a control: clicks belong to whatever is around the meter.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(fraction: CGFloat?, fill: NSColor, track: NSColor, motion: MonoLayerMotion) {
        self.fraction = fraction
        self.motion = motion
        fillColor = fill
        trackColor = track
        isConfigured = true
        apply(animated: true)
    }

    override func layout() {
        super.layout()
        // A new size is not a new value: the fill follows at once.
        apply(animated: false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        apply(animated: false)
    }

    /// The width the fill is heading to, for tests.
    var fillWidth: CGFloat { fillLayer.opacity > 0 ? fillLayer.bounds.width : 0 }

    private func apply(animated: Bool) {
        let size = bounds.size
        let width = MonoMeterGeometry.fillWidth(fraction: fraction, in: size)
        let isVisible = width > 0
        var fillCG = fillLayer.backgroundColor
        var trackCG = trackLayer.backgroundColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            fillCG = fillColor.cgColor
            trackCG = trackColor.cgColor
        }

        // What is on screen now, read before the model changes: a fill that
        // is still moving starts its next move from where it is.
        let shown = fillLayer.presentation() ?? fillLayer
        let oldWidth = fillLayer.animation(forKey: Self.widthKey) != nil ? shown.bounds.width : fillLayer.bounds.width
        let oldOpacity = fillLayer.animation(forKey: Self.opacityKey) != nil ? shown.opacity : fillLayer.opacity
        let oldColor = fillLayer.backgroundColor
        let wasVisible = fillLayer.opacity > 0

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trackLayer.frame = CGRect(origin: .zero, size: size)
        trackLayer.cornerRadius = size.height / 2
        trackLayer.backgroundColor = trackCG
        fillLayer.position = CGPoint(x: 0, y: size.height / 2)
        fillLayer.cornerRadius = size.height / 2
        // Leaving, the fill keeps its width and fades.
        fillLayer.bounds = CGRect(x: 0, y: 0, width: isVisible ? width : fillLayer.bounds.width, height: size.height)
        fillLayer.opacity = isVisible ? 1 : 0
        fillLayer.backgroundColor = fillCG
        CATransaction.commit()

        let canAnimate = animated && hasDrawnValue && window != nil && size.width > 0
        if isConfigured, size.width > 0 { hasDrawnValue = true }
        guard canAnimate, let motion else {
            if !animated { return }
            // First value, or not on screen: no stale animation may replay.
            fillLayer.removeAnimation(forKey: Self.widthKey)
            fillLayer.removeAnimation(forKey: Self.opacityKey)
            fillLayer.removeAnimation(forKey: Self.colorKey)
            return
        }
        if isVisible, wasVisible, abs(oldWidth - width) >= Self.smallestVisibleMove {
            add(motion.animation(keyPath: "bounds.size.width", from: oldWidth, to: width), key: Self.widthKey)
        }
        if isVisible != wasVisible {
            // A reading arriving or going away fades; it does not grow from nothing.
            add(motion.animation(keyPath: "opacity", from: oldOpacity, to: isVisible ? 1 : 0), key: Self.opacityKey)
        }
        if isVisible, wasVisible, let oldColor, let fillCG, oldColor != fillCG {
            add(motion.animation(keyPath: "backgroundColor", from: oldColor, to: fillCG), key: Self.colorKey)
        }
    }

    private func add(_ animation: CABasicAnimation, key: String) {
        // A reading moves by itself, not under the hand.
        animation.monoFrameRate(.glide)
        animationCount += 1
        fillLayer.add(animation, forKey: key)
    }
}

// MARK: - Battery

/// A battery drawn by MONO rather than picked from five symbol variants, so
/// the fill is exact and the same shape works from 11 to 40 points and more.
///
/// Charging is always the bolt next to the body, never the colour alone. Low
/// and critical are the short fill and the colour together.
public struct MonoBatteryIndicator: View {
    let level: Double?
    let condition: MonoBatteryCondition
    let height: CGFloat
    let segments: Int?
    @Environment(\.monoTheme) private var theme

    /// - Parameters:
    ///   - level: 0…1, or `nil` when unknown (empty outline).
    ///   - height: height of the body. 11–13 next to text, 40 as a hero.
    ///   - segments: draws the charge as steps. Meant for large sizes.
    public init(
        level: Double?,
        condition: MonoBatteryCondition = .normal,
        height: CGFloat = 12,
        segments: Int? = nil
    ) {
        self.level = level
        self.condition = condition
        self.height = height
        self.segments = segments.map { max($0, 2) }
    }

    /// Opacity of the outline over the primary text colour. The outline is
    /// the whole drawing when the level is unknown, so it is held to the
    /// 3:1 of a graphic that informs (QA3-11): 30 % gave 2.4:1 on the
    /// Island. On a window the label colour is itself translucent, hence
    /// the higher figures there.
    nonisolated static func outlineOpacity(isLevelKnown: Bool, context: MonoSurfaceContext) -> Double {
        switch context {
        case .island: isLevelKnown ? 0.48 : 0.40
        case .standard: isLevelKnown ? 0.62 : 0.55
        }
    }

    public var body: some View {
        let stroke = max(1, (height * 0.085 * 2).rounded() / 2)
        let gap = max(1, (height * 0.08 * 2).rounded() / 2)
        let bodyWidth = (height * 1.92).rounded()
        let radius = height * 0.30
        let inset = stroke + gap
        let innerWidth = bodyWidth - inset * 2
        let innerHeight = height - inset * 2
        let innerRadius = max(radius - inset, 1)
        let outline = theme.textPrimary.opacity(MonoBatteryIndicator.outlineOpacity(
            isLevelKnown: level != nil, context: theme.context
        ))
        let color = theme.color(condition.tone)
        let nubWidth = max(1.5, (height * 0.10 * 2).rounded() / 2)

        HStack(spacing: max(1, height * 0.07)) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(outline, lineWidth: stroke)
                if let level {
                    Group {
                        if let segments {
                            let lit = level <= 0 ? 0 : max(1, Int((monoClamp(level) * Double(segments)).rounded(.up)))
                            HStack(spacing: gap) {
                                ForEach(0..<segments, id: \.self) { index in
                                    RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                                        .fill(index < lit ? color : color.opacity(0.16))
                                }
                            }
                            .frame(width: innerWidth, height: innerHeight)
                        } else {
                            RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                                .fill(color)
                                .frame(
                                    width: level <= 0 ? 0 : max(innerHeight * 0.42, innerWidth * monoClamp(level)),
                                    height: innerHeight
                                )
                        }
                    }
                    .padding(.leading, inset)
                }
            }
            .frame(width: bodyWidth, height: height)

            UnevenRoundedRectangle(
                topLeadingRadius: 0, bottomLeadingRadius: 0,
                bottomTrailingRadius: nubWidth, topTrailingRadius: nubWidth,
                style: .continuous
            )
            .fill(outline)
            .frame(width: nubWidth, height: height * 0.36)

            if condition == .charging {
                Image(systemName: "bolt.fill")
                    .font(.system(size: height * 0.78, weight: .semibold))
                    .foregroundStyle(color)
                    .padding(.leading, max(1, height * 0.06))
            }
        }
        .monoAnimation(.gauge, value: level)
        .accessibilityElement(children: .ignore)
        .accessibilityValue(level.map { monoPercentText($0) } ?? Text(verbatim: "—"))
    }
}

// MARK: - Sparkline

public enum MonoSparklineStyle: Sendable {
    /// A line with a dot on the latest value.
    case line
    /// The same line over a flat wash.
    case area
    /// One bar per value; the latest is the strongest.
    case bars
}

/// A short history: the last minute of CPU, a week of something. It shows a
/// shape, not numbers: put the current value next to it as text. Hidden from
/// VoiceOver for that reason.
public struct MonoSparkline: View {
    let values: [Double]
    let range: ClosedRange<Double>?
    let tone: MonoTone
    let style: MonoSparklineStyle
    @Environment(\.monoTheme) private var theme

    /// - Parameter range: the scale. Defaults to zero up to the largest value,
    ///   so that bars start from an honest baseline.
    public init(
        _ values: [Double],
        range: ClosedRange<Double>? = nil,
        tone: MonoTone = .neutral,
        style: MonoSparklineStyle = .line
    ) {
        self.values = values
        self.range = range
        self.tone = tone
        self.style = style
    }

    private var normalised: [Double] {
        let lower = range?.lowerBound ?? 0
        let upper = range?.upperBound ?? max(values.max() ?? 1, .leastNonzeroMagnitude)
        let span = max(upper - lower, .leastNonzeroMagnitude)
        return values.map { monoClamp(($0 - lower) / span) }
    }

    public var body: some View {
        let points = normalised
        let color = theme.color(tone)
        Group {
            switch style {
            case .bars:
                GeometryReader { proxy in
                    HStack(alignment: .bottom, spacing: 2) {
                        ForEach(Array(points.enumerated()), id: \.offset) { index, point in
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(index == points.count - 1 ? color : color.opacity(0.42))
                                .frame(height: max(2, proxy.size.height * point))
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .bottom)
                }
            case .line, .area:
                ZStack {
                    if style == .area {
                        MonoSparklineShape(points: points, isClosed: true).fill(color.opacity(0.16))
                    }
                    MonoSparklineShape(points: points, isClosed: false)
                        .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    MonoSparklineShape(points: points, isClosed: false, marksEndOnly: true).fill(color)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct MonoSparklineShape: Shape {
    let points: [Double]
    let isClosed: Bool
    var marksEndOnly = false

    func path(in rect: CGRect) -> Path {
        guard points.count > 1 else { return Path() }
        // Room for the stroke and the end dot, so nothing is clipped.
        let dot: CGFloat = 2.5
        let area = rect.insetBy(dx: dot, dy: dot)
        let step = area.width / CGFloat(points.count - 1)
        func position(_ index: Int) -> CGPoint {
            CGPoint(x: area.minX + CGFloat(index) * step, y: area.maxY - area.height * points[index])
        }

        var path = Path()
        if marksEndOnly {
            let end = position(points.count - 1)
            path.addEllipse(in: CGRect(x: end.x - dot, y: end.y - dot, width: dot * 2, height: dot * 2))
            return path
        }
        path.move(to: position(0))
        for index in 1..<points.count { path.addLine(to: position(index)) }
        if isClosed {
            path.addLine(to: CGPoint(x: area.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: area.minX, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}

// MARK: - Metric

/// A labelled value: an overline label above a number with tabular digits
/// and an optional unit. The basic reading of a tile.
public struct MonoMetric: View {
    let label: LocalizedStringKey
    let value: String
    let unit: String?
    let style: MonoTextStyle
    let tone: MonoTone
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoReduceMotion) private var reduceMotion

    /// - Parameters:
    ///   - value: already formatted ("42", "6.1").
    ///   - unit: drawn smaller and quieter after the value ("%", "GB").
    ///   - style: one of the metric roles of `MonoTextStyle`.
    public init(
        _ label: LocalizedStringKey,
        value: String,
        unit: String? = nil,
        style: MonoTextStyle = .metricSmall,
        tone: MonoTone = .neutral
    ) {
        self.label = label
        self.value = value
        self.unit = unit
        self.style = style
        self.tone = tone
    }

    public var body: some View {
        let _ = MonoProbe.hit("body.MonoMetric")
        VStack(alignment: .leading, spacing: style.pointSize >= 17 ? MonoSpacing.xxs : 3) {
            // A long label in a narrow column steps down a little rather
            // than losing its end.
            Text(label).monoText(.overline, .secondary).lineLimit(1).minimumScaleFactor(0.8)
            HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.xxs) {
                Text(verbatim: value)
                    .font(style.font)
                    .foregroundStyle(theme.textColor(tone))
                    // The value changes in place, without rolling digits.
                    // Measured on the real app: interpolating text (the
                    // numeric-text transition, and SwiftUI's default
                    // interpolation of any text that changes inside an
                    // animation) rasterises glyphs at intermediate positions
                    // on every frame; the bitmaps stay in the glyph cache and
                    // cost about 1 MB per opening of the Island, never given back.
                    .contentTransition(.identity)
                if let unit {
                    Text(verbatim: unit)
                        .font(.system(size: unitSize, weight: .medium))
                        .foregroundStyle(theme.textSecondary)
                }
            }
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    /// The unit steps down the caption sizes as the value steps up, so it
    /// stays a label and never competes with the number.
    private var unitSize: CGFloat {
        switch style.pointSize {
        case ..<15: 10
        case ..<20: 11
        case ..<30: 13
        default: 15
        }
    }
}

// MARK: - Probes (Debug builds only)

/// Counts how often something happens (a body evaluated, an animation
/// frame, a sample taken), to attribute cost by measurement rather than by
/// intuition. See `docs/performance.md`.
///
/// A Release build compiles every call to nothing. A Debug build counts only
/// when it was launched with the environment variable `MONO_PROBE` set to
/// the path of a file; one line per second with activity is appended there:
///
///     open -n --env MONO_PROBE=/tmp/probe.txt build/Bench/MONOBench.app
///
/// The counters cost a lock and a dictionary write each: read the counts,
/// do not read CPU figures from a probed run.
public enum MonoProbe {
    @inlinable
    public static func hit(_ name: @autoclosure () -> String) {
        #if DEBUG
        if isEnabled { record(name()) }
        #endif
    }

    #if DEBUG
    @usableFromInline static let isEnabled = MonoProbeRecorder.shared != nil

    @usableFromInline
    static func record(_ name: String) {
        MonoProbeRecorder.shared?.record(name)
    }
    #endif
}

#if DEBUG
private final class MonoProbeRecorder: @unchecked Sendable {
    static let shared: MonoProbeRecorder? = {
        guard let path = ProcessInfo.processInfo.environment["MONO_PROBE"], path.hasPrefix("/") else { return nil }
        return MonoProbeRecorder(path: path)
    }()

    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    private let handle: FileHandle?
    private let timer: DispatchSourceTimer
    private let start = ProcessInfo.processInfo.systemUptime

    private init(path: String) {
        FileManager.default.createFile(atPath: path, contents: nil)
        handle = FileHandle(forWritingAtPath: path)
        timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "mono.probe", qos: .utility))
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in self?.flush() }
        timer.resume()
    }

    func record(_ name: String) {
        lock.lock()
        counts[name, default: 0] += 1
        lock.unlock()
    }

    private func flush() {
        lock.lock()
        let drained = counts
        counts.removeAll(keepingCapacity: true)
        lock.unlock()
        guard !drained.isEmpty else { return }
        let elapsed = String(format: "%7.1f", ProcessInfo.processInfo.systemUptime - start)
        let fields = drained.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        handle?.write(Data("\(elapsed) \(fields)\n".utf8))
    }
}

/// Counts the frames an animated value goes through: SwiftUI sets
/// `animatableData` once per frame while the animation runs.
private struct MonoFrameProbe: ViewModifier, @preconcurrency Animatable {
    var value: Double
    let name: String

    var animatableData: Double {
        get { value }
        set {
            value = newValue
            MonoProbe.hit(name)
        }
    }

    func body(content: Content) -> some View { content }
}
#endif

public extension View {
    /// Debug builds: counts the animation frames `value` goes through under
    /// `name` (see `MonoProbe`). Release builds: the view, unchanged.
    @ViewBuilder
    func monoFrameProbe(_ name: String, value: Double?) -> some View {
        #if DEBUG
        if MonoProbe.isEnabled {
            modifier(MonoFrameProbe(value: value ?? 0, name: name))
        } else {
            self
        }
        #else
        self
        #endif
    }
}

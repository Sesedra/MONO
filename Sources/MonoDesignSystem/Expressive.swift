// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

// The expressive style of MONO's widgets (decisions D36 and D37): one hue per
// domain, one very large number, one drawing particular to the value. It is
// for the Island, the widgets and contextual interactions. Settings, the
// Command palette and long lists stay on `MonoTheme` and use none of this.
//
// Figma: page 02 (collection "Expressive"), page 03 (components "Widget / …").

/// The signature hue of a domain. Red (`alert`) is a state, never a domain,
/// and always comes with a glyph or a word.
public enum MonoHue: String, CaseIterable, Sendable {
    case energy, cpu, memory, storage, network, media, shelf, creative, focus, companion, neutral, alert

    private var hex: (accent: UInt32, top: UInt32, bottom: UInt32) {
        switch self {
        case .energy: (0xFFE019, 0x141200, 0x403800)
        case .cpu: (0xC6F62E, 0x0E1200, 0x2B3900)
        case .memory: (0xB7A0FF, 0x100C1A, 0x44356B)
        case .storage: (0xFF6B2C, 0x180A04, 0x522108)
        case .network: (0x3FA6FF, 0x031223, 0x0A3D7A)
        case .media: (0x37DCC6, 0x031B19, 0x0C514B)
        case .shelf: (0x2FE6A0, 0x02170E, 0x0A4B31)
        case .creative: (0xFF5C9A, 0x1B0610, 0x5C1535)
        case .focus: (0x9AA5FF, 0x07091E, 0x232A78)
        case .companion: (0x9BE7C4, 0x06120D, 0x1D3B30)
        case .neutral: (0xF5F5F7, 0x0E0E10, 0x2A2A2E)
        case .alert: (0xFF4245, 0x1A0506, 0x5A1214)
        }
    }

    /// What is alive: the current value, the glyph, a call to act.
    public var accent: Color { Color(monoRGB: hex.accent) }
    /// The part of a drawing that is past, free or empty.
    public var track: Color { accent.opacity(0.22) }
    /// Captions on the canvas: halfway to Snow, because the accent alone is
    /// too dark for small text on half of the hues.
    public var label: Color { Color(monoRGB: labelHex) }
    var labelHex: UInt32 {
        [16, 8, 0].reduce(0) { result, shift in
            let mixed = (((hex.accent >> UInt32(shift)) & 0xFF) + ((0xF5F5F7 >> UInt32(shift)) & 0xFF)) / 2
            return result | (mixed << UInt32(shift))
        }
    }
    public var canvas: LinearGradient {
        LinearGradient(colors: [Color(monoRGB: hex.top), Color(monoRGB: hex.bottom)], startPoint: .top, endPoint: .bottom)
    }

    /// Components for contrast checks: accent, then the lighter end of the canvas.
    public var contrastPair: (accent: UInt32, canvas: UInt32) { (hex.accent, hex.bottom) }
}

extension Color {
    init(monoRGB value: UInt32) {
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

/// The one number of an expressive widget.
public enum MonoHeroSize: Sendable {
    case extraLarge, large, medium

    var points: CGFloat {
        switch self {
        case .extraLarge: 52
        case .large: 38
        case .medium: 26
        }
    }
}

public extension View {
    /// Tabular digits: the number changes in place. Never animate the text itself.
    func monoHero(_ size: MonoHeroSize = .large) -> some View {
        font(.system(size: size.points, weight: .semibold).monospacedDigit())
            .tracking(-size.points * 0.025)
            .contentTransition(.identity)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }
}

/// The surface of an expressive widget: always dark, in every appearance.
/// With an `action` it is a button, with the pressed and focus states of MONO.
public struct MonoExpressiveTile<Content: View>: View {
    @Environment(\.monoReduceMotion) private var reduceMotion
    private let hue: MonoHue
    private let radius: CGFloat
    private let padding: CGFloat
    private let clipsContent: Bool
    private let fill: Color?
    private let action: (() -> Void)?
    private let content: Content

    /// - Parameter clipsContent: for a drawing that runs to the edge of the
    ///   tile. Leave it off inside a surface that is clipped itself (the
    ///   Island): one clip inside another drew the outer shape on the tile.
    /// - Parameter fill: replaces the canvas when the tile is itself a colour.
    ///   The content then chooses its own ink.
    public init(
        _ hue: MonoHue, radius: CGFloat = 24, padding: CGFloat = 14, clipsContent: Bool = true, fill: Color? = nil,
        action: (() -> Void)? = nil, @ViewBuilder content: () -> Content
    ) {
        self.hue = hue
        self.radius = radius
        self.padding = padding
        self.clipsContent = clipsContent
        self.fill = fill
        self.action = action
        self.content = content()
    }

    public var body: some View {
        if let action {
            Button(action: action) { surface }
                .buttonStyle(ExpressivePressStyle(reduceMotion: reduceMotion))
                .contentShape(.focusEffect, MonoRadius.shape(radius))
        } else {
            surface
        }
    }

    @ViewBuilder
    private var surface: some View {
        if clipsContent { plate.clipShape(MonoRadius.shape(radius)) } else { plate }
    }

    private var plate: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background { MonoPointerLight(hue: hue, radius: radius) }
            .background(fill.map { AnyShapeStyle($0) } ?? AnyShapeStyle(hue.canvas), in: MonoRadius.shape(radius))
            .contentShape(MonoRadius.shape(radius))
            .monoSurfaceContext(.island)
            .foregroundStyle(MonoPalette.snow)
    }
}

private struct ExpressivePressStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? 0.06 : 0)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .animation(MonoMotion.feedback.animation(reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}

// MARK: - Drawings
//
// Each is a static drawing of the values it is given, hidden from VoiceOver:
// the widget says the value in words. None runs a timer or loops.

/// A charge as an arc: the lit part is what is there. It springs up from
/// empty when it appears, and to each new value.
///
/// Drawn by layers, moved by the render server. Made by SwiftUI, each frame
/// blurred the light of the arc again and updated the whole window: opening
/// the Island cost twice as much with the battery as without.
public struct MonoArcMeter: View {
    @Environment(\.monoReduceMotion) private var reduceMotion
    private let value: Double?
    private let hue: MonoHue
    private let lineWidth: CGFloat

    public init(value: Double?, hue: MonoHue, lineWidth: CGFloat = 9) {
        self.value = value.map { min(max($0, 0), 1) }
        self.hue = hue
        self.lineWidth = lineWidth
    }

    public var body: some View {
        ArcMeterRepresentable(value: value, hue: hue, lineWidth: lineWidth, reduceMotion: reduceMotion)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    struct Arc: Shape {
        let inset: CGFloat

        private func points(_ size: CGSize) -> (CGPoint, CGPoint, CGPoint) {
            (CGPoint(x: inset, y: size.height - inset),
             CGPoint(x: size.width / 2, y: inset - (size.height - 2 * inset)),
             CGPoint(x: size.width - inset, y: size.height - inset))
        }

        func path(in rect: CGRect) -> Path {
            let (start, control, end) = points(rect.size)
            // Sampled at equal steps of the horizontal, which is what
            // `point(at:)` uses too: `trim` measures length, and a flat curve
            // keeps the two within a point of each other.
            return Path { $0.move(to: start); $0.addQuadCurve(to: end, control: control) }
        }

        /// The same curve in short steps of equal length. A layer measures
        /// `strokeEnd` along a curve by its parameter, `trim` by its length:
        /// up to nine points apart on Monitor's arc. On equal steps the two
        /// are the same thing.
        func evenPath(in size: CGSize, steps: Int = 128) -> CGPath {
            let (start, control, end) = points(size)
            func point(_ t: CGFloat) -> CGPoint {
                let u = 1 - t
                return CGPoint(
                    x: u * u * start.x + 2 * u * t * control.x + t * t * end.x,
                    y: u * u * start.y + 2 * u * t * control.y + t * t * end.y
                )
            }
            let samples = (0...steps * 8).map { point(CGFloat($0) / CGFloat(steps * 8)) }
            var lengths: [CGFloat] = [0]
            for (from, to) in zip(samples, samples.dropFirst()) {
                lengths.append(lengths[lengths.count - 1] + hypot(to.x - from.x, to.y - from.y))
            }
            let total = lengths[lengths.count - 1]
            let path = CGMutablePath()
            path.move(to: start)
            var place = 0
            for step in 1..<steps {
                let wanted = total * CGFloat(step) / CGFloat(steps)
                while place < samples.count - 2, lengths[place + 1] < wanted { place += 1 }
                let part = (wanted - lengths[place]) / max(lengths[place + 1] - lengths[place], .leastNonzeroMagnitude)
                let (from, to) = (samples[place], samples[place + 1])
                path.addLine(to: CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part))
            }
            path.addLine(to: end)
            return path
        }

        func point(at t: Double, in size: CGSize) -> CGPoint {
            path(in: CGRect(origin: .zero, size: size)).trimmedPath(from: 0, to: max(t, 0.001)).currentPoint ?? .zero
        }
    }
}

private struct ArcMeterRepresentable: NSViewRepresentable {
    let value: Double?
    let hue: MonoHue
    let lineWidth: CGFloat
    let reduceMotion: Bool

    func makeNSView(context: Context) -> ArcMeterView { ArcMeterView() }

    func updateNSView(_ view: ArcMeterView, context: Context) {
        view.configure(
            value: value, accent: NSColor(hue.accent).cgColor, track: NSColor(hue.track).cgColor, lineWidth: lineWidth,
            reduceMotion: reduceMotion
        )
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ArcMeterView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

final class ArcMeterView: NSView {
    let track = CAShapeLayer()
    let lit = CAShapeLayer()
    /// The end of the lit part: a line without length, whose round ends make
    /// a disc. Moved along the same curve by the same spring, it stays on it.
    let dot = CAShapeLayer()
    private var value: Double?
    private var reduceMotion = false
    private var drawn = CGSize.zero
    private var hasAppeared = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        for shape in [track, lit, dot] {
            shape.fillColor = nil
            shape.lineCap = .round
            layer?.addSublayer(shape)
        }
        lit.shadowOpacity = 0.55
        lit.shadowRadius = 10
        lit.shadowOffset = .zero
        lit.strokeEnd = 0
        dot.strokeColor = .white
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// The curve is written for y downwards, like SwiftUI's.
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(value: Double?, accent: CGColor, track trackColor: CGColor, lineWidth: CGFloat, reduceMotion: Bool) {
        self.reduceMotion = reduceMotion
        still {
            track.strokeColor = trackColor
            lit.strokeColor = accent
            lit.shadowColor = accent
            if lit.lineWidth != lineWidth {
                track.lineWidth = lineWidth
                lit.lineWidth = lineWidth
                dot.lineWidth = lineWidth + 4
                drawn = .zero
                needsLayout = true
            }
            lit.isHidden = value == nil
            dot.isHidden = value == nil
        }
        guard value != self.value else { return }
        self.value = value
        if hasAppeared { settle(with: .gauge) }
    }

    override func layout() {
        super.layout()
        guard bounds.size != drawn, bounds.width > 0, bounds.height > 0 else { return }
        drawn = bounds.size
        let path = MonoArcMeter.Arc(inset: lit.lineWidth).evenPath(in: bounds.size)
        still {
            for shape in [track, lit, dot] {
                shape.frame = bounds
                shape.path = path
            }
        }
        appear()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        appear()
    }

    private func appear() {
        guard !hasAppeared, window != nil, drawn != .zero else { return }
        hasAppeared = true
        settle(with: .event)
    }

    private func settle(with motion: MonoMotion) {
        let end = CGFloat(max(value ?? 0, 0.001))
        let old = (lit.animation(forKey: "mono.arc") == nil ? nil : lit.presentation())?.strokeEnd ?? lit.strokeEnd
        still {
            lit.strokeEnd = end
            dot.strokeEnd = end
            dot.strokeStart = end - 0.0005
        }
        guard !reduceMotion, old != end, window != nil else {
            for shape in [lit, dot] { shape.removeAllAnimations() }
            return
        }
        let spring = MonoLayerMotion(motion, reduceMotion: false)
        lit.add(spring.animation(keyPath: "strokeEnd", from: old, to: end), forKey: "mono.arc")
        dot.add(spring.animation(keyPath: "strokeEnd", from: old, to: end), forKey: "mono.arc")
        dot.add(spring.animation(keyPath: "strokeStart", from: old - 0.0005, to: end - 0.0005), forKey: "mono.arc.start")
    }

    private func still(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}

/// A bounded history, one capsule per reading, the newest at the trailing
/// edge and brightest. Missing readings leave their place empty. The capsules
/// rise one after the other when the drawing appears; a new reading does not
/// replay it.
public struct MonoCapsuleHistory: View {
    @Environment(\.monoReduceMotion) private var reduceMotion
    @ViewState private var rise: Double = 0
    private let values: [Double]
    private let capacity: Int
    private let hue: MonoHue

    public init(_ values: [Double], capacity: Int = 24, hue: MonoHue) {
        self.capacity = max(capacity, 1)
        self.values = Array(values.suffix(self.capacity))
        self.hue = hue
    }

    public var body: some View {
        RisingCapsules(rise: rise, values: values, capacity: capacity, accent: hue.accent)
            .onAppear {
                guard !reduceMotion else { rise = 1; return }
                withAnimation(.easeOut(duration: 0.55)) { rise = 1 }
            }
            .accessibilityHidden(true)
    }

    private struct RisingCapsules: View, Animatable {
        var rise: Double
        let values: [Double]
        let capacity: Int
        let accent: Color

        nonisolated var animatableData: Double {
            get { rise }
            set { rise = newValue }
        }

        var body: some View {
            Canvas { context, size in
                let step = size.width / CGFloat(capacity)
                let width = max(2, step * 0.62)
                let first = capacity - values.count
                for (offset, value) in values.enumerated() {
                    let place = Double(first + offset + 1) / Double(capacity)
                    let height = max(width, size.height * min(max(value, 0), 1) * MonoCascade.progress(rise, at: place))
                    let rect = CGRect(
                        x: CGFloat(first + offset) * step + (step - width) / 2, y: size.height - height,
                        width: width, height: height
                    )
                    let opacity = place > 0.55 ? 1 : (place > 0.33 ? 0.62 : 0.26)
                    context.fill(Path(roundedRect: rect, cornerRadius: width / 2), with: .color(accent.opacity(opacity)))
                }
            }
        }
    }
}

/// A level that fills its area from the bottom, like a liquid: memory in use.
/// It moves in the render server, only while it is on screen.
public struct MonoLevelFill: View {
    @Environment(\.monoReduceMotion) private var reduceMotion
    private let value: Double
    private let hue: MonoHue
    private let cornerRadius: CGFloat

    /// - Parameter cornerRadius: of the bottom corners, when the level runs to
    ///   the edge of a tile that does not clip its content.
    public init(value: Double, hue: MonoHue, cornerRadius: CGFloat = 0) {
        self.value = min(max(value, 0), 1)
        self.hue = hue
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        MonoLiquid(level: value, color: NSColor(hue.accent), cornerRadius: cornerRadius, isMoving: !reduceMotion)
            .accessibilityHidden(true)
    }
}

/// Ten blocks, each a tenth of the whole; the last lit one is partly filled.
public struct MonoBlockMeter: View {
    private let value: Double
    private let hue: MonoHue
    private let columns: Int

    public init(value: Double, hue: MonoHue, columns: Int = 5) {
        self.value = min(max(value, 0), 1)
        self.hue = hue
        self.columns = min(max(columns, 1), 10)
    }

    public var body: some View {
        Canvas { context, size in
            let rows = Int((10.0 / Double(columns)).rounded(.up))
            let gap: CGFloat = 4
            let side = min(
                (size.width - gap * CGFloat(columns - 1)) / CGFloat(columns),
                (size.height - gap * CGFloat(rows - 1)) / CGFloat(rows)
            )
            guard side > 0 else { return }
            for index in 0..<10 {
                let rect = CGRect(
                    x: CGFloat(index % columns) * (side + gap), y: CGFloat(index / columns) * (side + gap),
                    width: side, height: side
                )
                let block = Path(roundedRect: rect, cornerRadius: side * 0.32, style: .continuous)
                context.fill(block, with: .color(hue.track))
                let part = min(max(value * 10 - Double(index), 0), 1)
                guard part > 0 else { continue }
                context.drawLayer { layer in
                    layer.clip(to: block)
                    layer.fill(Path(CGRect(x: rect.minX, y: rect.minY, width: side * part, height: side)), with: .color(hue.accent))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// One or two rates over time, newest at the trailing edge with a marker.
/// Both share one scale, given by `peak` (the largest value drawn when `nil`).
public struct MonoFlowChart: View {
    private let primary: [Double]
    private let secondary: [Double]
    private let peak: Double
    private let capacity: Int
    private let hue: MonoHue
    private let cornerRadius: CGFloat

    public init(
        primary: [Double], secondary: [Double] = [], peak: Double? = nil, capacity: Int = 30, hue: MonoHue,
        cornerRadius: CGFloat = 0
    ) {
        self.cornerRadius = cornerRadius
        self.capacity = max(capacity, 2)
        self.primary = Array(primary.suffix(self.capacity))
        self.secondary = Array(secondary.suffix(self.capacity))
        self.peak = max(peak ?? max(primary.max() ?? 0, secondary.max() ?? 0), .leastNonzeroMagnitude)
        self.hue = hue
    }

    public var body: some View {
        Canvas { context, size in
            let marker: CGFloat = 9
            let area = CGRect(x: 0, y: marker, width: size.width - marker, height: size.height - marker * 1.5)
            func points(_ values: [Double]) -> [CGPoint] {
                let step = area.width / CGFloat(capacity - 1)
                return values.enumerated().map { index, value in
                    CGPoint(
                        x: area.maxX - CGFloat(values.count - 1 - index) * step,
                        y: area.maxY - area.height * min(max(value / peak, 0), 1)
                    )
                }
            }
            func line(_ points: [CGPoint]) -> Path {
                Path { path in
                    guard let first = points.first else { return }
                    path.move(to: first)
                    for (from, to) in zip(points, points.dropFirst()) {
                        let middle = (from.x + to.x) / 2
                        path.addCurve(to: to, control1: CGPoint(x: middle, y: from.y), control2: CGPoint(x: middle, y: to.y))
                    }
                }
            }
            if cornerRadius > 0 {
                context.clip(to: Path(roundedRect: CGRect(x: 0, y: -100, width: size.width, height: size.height + 100), cornerRadius: cornerRadius, style: .continuous))
            }
            let main = points(primary)
            if let first = main.first, let last = main.last {
                var fill = line(main)
                fill.addLine(to: CGPoint(x: last.x, y: size.height))
                fill.addLine(to: CGPoint(x: first.x, y: size.height))
                fill.closeSubpath()
                context.fill(fill, with: .linearGradient(
                    Gradient(colors: [hue.accent.opacity(0.42), hue.accent.opacity(0.04)]),
                    startPoint: CGPoint(x: 0, y: area.minY), endPoint: CGPoint(x: 0, y: size.height)
                ))
            }
            context.stroke(line(points(secondary)), with: .color(hue.accent.opacity(0.6)), lineWidth: 1.5)
            context.stroke(line(main), with: .color(hue.accent), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            if let last = main.last {
                context.fill(Path(ellipseIn: CGRect(x: last.x - 8, y: last.y - 8, width: 16, height: 16)), with: .color(hue.accent))
                context.fill(Path(ellipseIn: CGRect(x: last.x - 5, y: last.y - 5, width: 10, height: 10)), with: .color(.white))
            }
        }
        .accessibilityHidden(true)
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import CoreText
import SwiftUI

// The playful widgets of the Island: each has its own flat colours and one
// object drawn for it. Shapes come from the Figma file (page 03, "Playful
// widgets") as vectors, not as fonts or images. Nothing here loops.

/// A flat colour whose contrast can be checked.
public struct PlayfulColor: Equatable, Sendable {
    public let hex: UInt32
    public init(_ hex: UInt32) { self.hex = hex }
    public var color: Color { Color(monoRGB: hex) }
}

/// The colours of the playful widgets. They do not follow the appearance: a
/// tile is an object, and keeps its paint.
public enum PlayfulPalette {
    /// Text and strokes on every light colour below.
    public static let ink = PlayfulColor(0x16130F)
    /// Cut paper: text and figures on every dark colour below.
    public static let paper = PlayfulColor(0xF6EFDF)
    public static let paperShade = PlayfulColor(0xDDD2BA)
    public static let white = PlayfulColor(0xF5F5F7)

    /// Year. The design's coral is FF5238; one notch deeper here, so that the
    /// paper figures reach 3:1 on it (they had 2.8).
    public static let coralCanvas = PlayfulColor(0xF74A30)
    public static let coralShade = PlayfulColor(0xC8331D)

    /// Clock.
    public static let coral = PlayfulColor(0xFF5238)
    public static let daySky = PlayfulColor(0x8CC8FF)
    public static let nightSky = PlayfulColor(0x0B1030)
    /// The dial at night: 2B62E3 at 28 % on the night sky.
    public static let nightDial = PlayfulColor(0x142762)

    /// Flip calendar, and the "now" side of the coin.
    public static let sun = PlayfulColor(0xFFC83A)
    public static let sunShade = PlayfulColor(0xD99A12)
    /// The "never" side of the coin.
    public static let lilac = PlayfulColor(0xC9B6FF)
    public static let lilacShade = PlayfulColor(0x8E76DB)

    /// Look away.
    public static let forest = PlayfulColor(0x12694A)
    public static let leaf = PlayfulColor(0x7ED67A)
    /// Small text on the forest: the leaf is 3.8:1 there.
    public static let leafText = PlayfulColor(0xA6EBA2)

    /// Weather. Clear and rain use the day sky, the night its own.
    public static let greySky = PlayfulColor(0xB9C4D0)
    public static let snowSky = PlayfulColor(0xA9C6E8)
    public static let stormSky = PlayfulColor(0x3A3F78)
    public static let rainDrop = PlayfulColor(0x2B62E3)
}

/// The surface of a playful widget. It does not clip: the Island is clipped
/// itself, and one clip inside another drew the outer shape on the tile.
public struct PlayfulTile<Content: View>: View {
    private let canvas: PlayfulColor
    private let radius: CGFloat
    private let content: Content

    public init(_ canvas: PlayfulColor, radius: CGFloat, @ViewBuilder content: () -> Content) {
        self.canvas = canvas
        self.radius = radius
        self.content = content()
    }

    public var body: some View {
        content
            .padding(MonoSpacing.md)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(canvas.color, in: MonoRadius.shape(radius))
            .contentShape(MonoRadius.shape(radius))
            .monoSurfaceContext(.island)
    }
}

/// A whole tile that answers a click: it gives a little under the press.
public struct PlayfulPressStyle: ButtonStyle {
    @Environment(\.monoReduceMotion) private var reduceMotion
    private let radius: CGFloat

    public init(radius: CGFloat) { self.radius = radius }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? 0.04 : 0)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .animation(MonoMotion.feedback.animation(reduceMotion: reduceMotion), value: configuration.isPressed)
            .contentShape(.focusEffect, MonoRadius.shape(radius))
    }
}

/// Closes something by its height and opens it again, once per change of
/// `trigger`: a blink.
public struct PlayfulBlink: ViewModifier {
    @Environment(\.monoReduceMotion) private var reduceMotion
    private let trigger: Int

    public init(trigger: Int) { self.trigger = trigger }

    public func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: CGFloat(1), trigger: reduceMotion ? 0 : trigger) { view, height in
            view.scaleEffect(x: 1, y: height)
        } keyframes: { _ in
            KeyframeTrack {
                CubicKeyframe(0.08, duration: 0.07)
                LinearKeyframe(0.08, duration: 0.05)
                CubicKeyframe(1, duration: 0.14)
            }
        }
    }
}

// MARK: - Vectors

/// A drawing in its own coordinates, fitted to the frame it is given.
public struct PlayfulVector: Shape {
    public let path: Path
    public let box: CGRect

    /// - Parameter box: the part of the drawing that fills the frame. Its own
    ///   bounds when `nil`.
    public init(_ path: Path, box: CGRect? = nil) {
        self.path = path
        self.box = box ?? path.boundingRect
    }

    /// `M`, `L`, `C` and `Z`, absolute, separated by spaces: what Figma gives.
    public init(svg: String, box: CGRect? = nil) { self.init(Self.parse(svg), box: box) }

    public func path(in rect: CGRect) -> Path {
        guard box.width > 0, box.height > 0 else { return Path() }
        return path.applying(
            CGAffineTransform(translationX: rect.minX, y: rect.minY)
                .scaledBy(x: rect.width / box.width, y: rect.height / box.height)
                .translatedBy(x: -box.minX, y: -box.minY)
        )
    }

    static func parse(_ text: String) -> Path {
        var path = Path()
        var command: Substring = ""
        var numbers: [CGFloat] = []
        for token in text.split(separator: " ") {
            guard let number = Double(token) else {
                command = token
                numbers.removeAll()
                if token == "Z" { path.closeSubpath() }
                continue
            }
            numbers.append(number)
            switch (command, numbers.count) {
            case ("M", 2): path.move(to: CGPoint(x: numbers[0], y: numbers[1]))
            case ("L", 2): path.addLine(to: CGPoint(x: numbers[0], y: numbers[1]))
            case ("C", 6):
                path.addCurve(
                    to: CGPoint(x: numbers[4], y: numbers[5]),
                    control1: CGPoint(x: numbers[0], y: numbers[1]), control2: CGPoint(x: numbers[2], y: numbers[3])
                )
            default: continue
            }
            numbers.removeAll()
        }
        return path
    }
}

/// Words and digits turned into outlines once. A drawing that turns or falls
/// then moves a path: scaled text would fill the system's glyph cache.
@MainActor
public enum PlayfulLettering {
    public enum Width: Sendable { case expanded, compressed }

    private struct Key: Hashable {
        let text: String
        let width: Width
    }

    private static var cache: [Key: Path] = [:]

    /// The outline of `text` in the heaviest system face, 100 points, y down.
    public static func outline(_ text: String, width: Width) -> Path {
        let key = Key(text: text, width: width)
        if let known = cache[key] { return known }
        let font = NSFont.systemFont(ofSize: 100, weight: .black, width: width == .expanded ? .expanded : .compressed)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        let outline = CGMutablePath()
        for run in (CTLineGetGlyphRuns(line) as? [CTRun]) ?? [] {
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &positions)
            // The font that really draws the run: another one for a script
            // the system face does not hold.
            let attributes = CTRunGetAttributes(run) as NSDictionary
            let runFont = (attributes[kCTFontAttributeName as String] as? NSFont) ?? font
            for (glyph, position) in zip(glyphs, positions) {
                guard let shape = CTFontCreatePathForGlyph(runFont, glyph, nil) else { continue }
                outline.addPath(shape, transform: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: position.x, ty: -position.y))
            }
        }
        // The words of a coin and the days of a month: a bound, not a policy.
        if cache.count > 64 { cache.removeAll() }
        let path = Path(outline)
        cache[key] = path
        return path
    }
}

// MARK: - Hand-cut numerals

/// Ten digits and a percent sign cut out of paper with scissors, drawn for MONO.
public struct CutPaperNumeral: Shape {
    public let character: Character

    /// `nil` for a character that was not cut.
    public init?(_ character: Character) {
        guard Self.vectors[character] != nil else { return nil }
        self.character = character
    }

    /// Width for a height of 1.
    public var aspect: CGFloat {
        guard let box = Self.vectors[character]?.box, box.height > 0 else { return 0 }
        return box.width / box.height
    }

    public func path(in rect: CGRect) -> Path { Self.vectors[character]?.path(in: rect) ?? Path() }

    static let vectors: [Character: PlayfulVector] = sources.mapValues { PlayfulVector(svg: $0) }

    private static let sources: [Character: String] = [
        "0": "M 8.4 6 L 36 0 L 56.4 13.2 L 60 50.4 L 50.4 79.2 L 24 84 L 3.6 70.8 L 0 31.2 L 8.4 6 Z M 24 25.2 L 21.6 42 L 26.4 61.2 L 39.6 57.6 L 36 22.8 L 24 25.2 Z",
        "1": "M 0 13.2 L 22.8 0 L 33.6 1.8 L 32.4 84 L 9.6 82.8 L 11.4 31.2 L 1.2 34.8 L 0 13.2 Z",
        "2": "M 2.4 18 L 18 1.2 L 46.8 0 L 58.8 18 L 54 39.6 L 30 61.2 L 58.8 58.8 L 60 82.8 L 1.2 84 L 0 62.4 L 32.4 33.6 L 33.6 24 L 24 22.8 L 18 31.2 L 1.2 30 L 2.4 18 Z",
        "3": "M 1.2 2.4 L 52.8 0 L 55.2 20.4 L 40.8 34.8 L 56.4 49.2 L 54 73.2 L 34.8 84 L 3.6 81.6 L 0 61.2 L 27.6 62.4 L 33.6 55.2 L 28.8 48 L 12 48 L 10.8 31.2 L 25.2 21.6 L 0 24 L 1.2 2.4 Z",
        "4": "M 30 1.2 L 52.8 0 L 51.6 43.2 L 61.2 43.2 L 60 62.4 L 51.6 63.6 L 52.8 84 L 31.2 82.8 L 31.2 64.8 L 0 66 L 1.2 45.6 L 30 1.2 Z M 31.2 26.4 L 20.4 45.6 L 31.2 45 L 31.2 26.4 Z",
        "5": "M 3.6 1.2 L 54 0 L 52.8 21.6 L 24 22.8 L 24 31.2 L 45.6 30 L 57.6 45.6 L 55.2 70.8 L 36 84 L 1.2 81.6 L 0 61.2 L 27.6 62.4 L 33.6 55.2 L 28.8 49.2 L 1.2 50.4 L 3.6 1.2 Z",
        "6": "M 34.8 0 L 54 8.4 L 31.2 32.4 L 51.6 34.8 L 60 52.8 L 52.8 78 L 27.6 84 L 6 74.4 L 0 50.4 L 10.8 24 L 34.8 0 Z M 25.2 49.2 L 21.6 56.4 L 26.4 63.6 L 37.2 61.2 L 36 50.4 L 25.2 49.2 Z",
        "7": "M 1.2 3.6 L 57 0 L 58.8 22.8 L 36 84 L 12 81.6 L 32.4 26.4 L 0 28.2 L 1.2 3.6 Z",
        "8": "M 28.8 0 L 51.6 7.2 L 54 26.4 L 45.6 38.4 L 57.6 52.8 L 55.2 75.6 L 32.4 84 L 4.8 78 L 0 56.4 L 10.8 39.6 L 2.4 27.6 L 6 7.2 L 28.8 0 Z M 22.8 18 L 24 28.8 L 33.6 27.6 L 33.6 19.2 L 22.8 18 Z M 21.6 52.8 L 22.8 66 L 36 64.8 L 34.8 51.6 L 21.6 52.8 Z",
        "9": "M 25.2 84 L 6 75.6 L 28.8 51.6 L 8.4 49.2 L 0 31.2 L 7.2 6 L 32.4 0 L 54 9.6 L 60 33.6 L 49.2 60 L 25.2 84 Z M 34.8 34.8 L 38.4 27.6 L 33.6 20.4 L 22.8 22.8 L 24 33.6 L 34.8 34.8 Z",
        "%": "M 48 0 L 63.6 4.8 L 20.4 81.6 L 4.8 76.8 L 48 0 Z M 3.6 7.2 L 19.2 1.2 L 30 13.2 L 26.4 31.2 L 10.8 34.8 L 0 22.8 L 3.6 7.2 Z M 12 14.4 L 10.8 22.8 L 18 24 L 20.4 15.6 L 12 14.4 Z M 44.4 48 L 60 45.6 L 69.6 58.8 L 64.8 76.8 L 49.2 81.6 L 39.6 68.4 L 44.4 48 Z M 51.6 57.6 L 50.4 67.2 L 57.6 69.6 L 60 60 L 51.6 57.6 Z",
    ]
}

/// A number in cut paper, as large as its frame allows. The pieces drop in
/// one by one, crooked, when it appears; a later change does not replay it.
public struct CutPaperFigure: View {
    @Environment(\.monoReduceMotion) private var reduceMotion
    @ViewState private var hasLanded = false
    private let numerals: [CutPaperNumeral]
    private let paper: PlayfulColor
    private let shade: PlayfulColor

    public init(_ text: String, paper: PlayfulColor, shade: PlayfulColor) {
        numerals = text.compactMap(CutPaperNumeral.init)
        self.paper = paper
        self.shade = shade
    }

    /// Between two pieces, for a height of 1.
    private static let gap: CGFloat = 0.07

    /// The largest height at which the pieces hold in `size`.
    static func height(of numerals: [CutPaperNumeral], in size: CGSize) -> CGFloat {
        let width = numerals.reduce(0) { $0 + $1.aspect } + gap * CGFloat(numerals.count)
        return width > 0 ? max(0, min(size.height, size.width / width)) : 0
    }

    /// Crooked, but the same way each time: a lean to the left, one to the right.
    static func lean(at index: Int, of numeral: CutPaperNumeral) -> Angle {
        .degrees(numeral.character == "%" ? -5 : (index.isMultiple(of: 2) ? -4 : 4))
    }

    public var body: some View {
        GeometryReader { proxy in
            let height = Self.height(of: numerals, in: proxy.size)
            HStack(spacing: height * Self.gap) {
                ForEach(Array(numerals.enumerated()), id: \.offset) { index, numeral in
                    piece(numeral, height: height)
                        .rotationEffect(Self.lean(at: index, of: numeral) + .degrees(hasLanded || reduceMotion ? 0 : 24))
                        .offset(y: hasLanded || reduceMotion ? 0 : -height * 0.45)
                        .opacity(hasLanded || reduceMotion ? 1 : 0)
                        .animation(
                            reduceMotion ? nil : MonoMotion.event.spring.delay(0.08 + Double(index) * 0.09), value: hasLanded
                        )
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
        }
        .onAppear { hasLanded = true }
        .accessibilityHidden(true)
    }

    private func piece(_ numeral: CutPaperNumeral, height: CGFloat) -> some View {
        let fill = FillStyle(eoFill: true)
        return ZStack {
            numeral.fill(shade.color, style: fill).offset(x: height * 0.05, y: height * 0.05)
            numeral.fill(paper.color, style: fill)
        }
        .frame(width: height * numeral.aspect, height: height)
    }
}

/// Twelve blocks of cut paper in a row, lit from the left; the last lit one
/// is cut where the value stops.
public struct CutPaperBlocks: View {
    private let value: Double
    private let lit: PlayfulColor
    private let track: PlayfulColor

    public init(value: Double, lit: PlayfulColor, track: PlayfulColor) {
        self.value = value
        self.lit = lit
        self.track = track
    }

    public var body: some View {
        ZStack {
            Row(share: 1).fill(track.color)
            Row(share: value).fill(lit.color)
        }
        .accessibilityHidden(true)
    }

    struct Row: Shape {
        let share: Double

        /// Heights of the corners, from the top left one, clockwise.
        private static let corners: [[CGFloat]] = [
            [2.7, 4, 21.1, 20.5], [0.1, 3.1, 19.7, 22], [1.1, 0.7, 20.6, 21.7], [3, 2.3, 19.6, 22.1],
            [1.6, 2.6, 22.4, 22.8], [2.2, 0.3, 21.5, 20], [0.8, 2.4, 18.5, 22.2], [0, 2.2, 22.5, 21.8],
            [4.4, 3.2, 19.4, 21.9], [3.4, 4.5, 19.2, 19], [1.3, 0.2, 21.9, 19.7], [3.9, 0.8, 21, 19.3],
        ]
        static let count = corners.count
        private static let box = CGSize(width: 297, height: 22.8)

        func path(in rect: CGRect) -> Path {
            let lit = min(max(share, 0), 1) * Double(Self.count)
            let x = rect.width / Self.box.width, y = rect.height / Self.box.height
            return Path { path in
                for (index, corner) in Self.corners.enumerated() {
                    let part = CGFloat(min(max(lit - Double(index), 0), 1))
                    // Less than a couple of days is not a shape.
                    guard part > 0.06 else { break }
                    let left = CGFloat(index) * 25
                    let right = left + 22 * part
                    path.addLines([
                        CGPoint(x: left, y: corner[0]),
                        CGPoint(x: right, y: corner[0] + (corner[1] - corner[0]) * part),
                        CGPoint(x: max(right - 1, left + 1), y: corner[3] + (corner[2] - corner[3]) * part),
                        CGPoint(x: left + 1, y: corner[3]),
                    ].map { CGPoint(x: rect.minX + $0.x * x, y: rect.minY + $0.y * y) })
                    path.closeSubpath()
                }
            }
        }
    }
}

// MARK: - Countdown ring

/// The time left as a ring that empties, clockwise from the top. One linear
/// animation for the whole duration, handed to the render server once.
public struct MonoCountdownRing: NSViewRepresentable {
    private let end: Date?
    private let total: TimeInterval
    private let lineWidth: CGFloat
    private let color: PlayfulColor

    /// - Parameter end: `nil`: a full ring, at rest.
    public init(end: Date?, total: TimeInterval, lineWidth: CGFloat, color: PlayfulColor) {
        self.end = end
        self.total = max(total, 0.1)
        self.lineWidth = lineWidth
        self.color = color
    }

    public func makeNSView(context: Context) -> CountdownRingView { CountdownRingView() }
    public func updateNSView(_ view: CountdownRingView, context: Context) {
        // Reduce Motion: the ring stays full, the words count.
        let end = context.environment.monoReduceMotion ? nil : end
        view.isLive = context.environment.monoIsLive
        view.configure(end: end, total: total, lineWidth: lineWidth, color: NSColor(color.color))
    }
}

public final class CountdownRingView: MonoLoopingView {
    private let ring = CAShapeLayer()
    private var end: Date?
    private var total: TimeInterval = 1

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        ring.fillColor = nil
        ring.lineCap = .round
        layer?.addSublayer(ring)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var isAnimating: Bool { ring.animation(forKey: "mono.ring") != nil }

    func configure(end: Date?, total: TimeInterval, lineWidth: CGFloat, color: NSColor) {
        ring.strokeColor = color.cgColor
        let isNew = end != self.end || total != self.total
        self.end = end
        self.total = total
        if ring.lineWidth != lineWidth {
            ring.lineWidth = lineWidth
            needsLayout = true
        }
        if isNew { run() }
    }

    public override func layout() {
        super.layout()
        let radius = max(0, min(bounds.width, bounds.height) / 2 - ring.lineWidth / 2)
        let path = CGMutablePath()
        path.addArc(
            center: CGPoint(x: bounds.midX, y: bounds.midY), radius: radius,
            startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true
        )
        ring.path = path
        run()
    }

    public override func visibilityDidChange() { run() }
    public override func clockDidJump() { run() }
    var shownShare: CGFloat { ring.strokeEnd }

    private func run() {
        ring.removeAnimation(forKey: "mono.ring")
        let left = end.map { max(0, $0.timeIntervalSinceNow) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Unseen, it stands where it is.
        ring.strokeEnd = left.map { isSeen ? 0 : min(1, $0 / total) } ?? 1
        CATransaction.commit()
        guard let left, left > 0, isSeen else { return }
        let countdown = CABasicAnimation(keyPath: "strokeEnd")
        countdown.fromValue = min(1, left / total)
        countdown.toValue = 0
        countdown.duration = left
        let circumference = .pi * max(0, min(bounds.width, bounds.height) - ring.lineWidth)
        countdown.monoFrameRate(.countdown(points: circumference * min(1, left / total), over: left))
        ring.add(countdown, forKey: "mono.ring")
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import Observation
import SwiftUI

/// A coin for small decisions: now, or never. A fair draw from the system's
/// generator; the answer is forgotten when the Island closes.
@MainActor
@Observable
public final class CoinWidget: IslandWidget {
    public enum Side: Equatable, Sendable {
        case now, never

        var other: Side { self == .now ? .never : .now }
        /// Key of the word as VoiceOver says it.
        var spoken: String { self == .now ? "Now" : "Never" }
        /// Key of the word on the coin.
        var printed: String { self == .now ? "NOW" : "NEVER" }
    }

    public let id = IslandWidgetID.coin
    public let title = "Now or Never"
    public let symbolName = "circle.lefthalf.filled"
    public let priority = 6
    public let drawsOwnTile = true
    public let isOffByDefault = true

    /// `nil`: not tossed yet. The coin then shows no answer.
    public private(set) var side: Side?
    /// Grows at each toss: what the drawing follows.
    public private(set) var tosses = 0

    @ObservationIgnored private let draw: @MainActor () -> Bool
    @ObservationIgnored private let announce: @MainActor (String) -> Void

    /// - Parameters:
    ///   - draw: true for "now". `Bool.random()` uses the system generator.
    ///   - announce: says a localisation key aloud.
    public init(
        draw: @escaping @MainActor () -> Bool = { .random() },
        announce: @escaping @MainActor (String) -> Void = { MonoAnnouncement.post(key: $0, priority: .high) }
    ) {
        self.draw = draw
        self.announce = announce
    }

    public var availability: IslandWidgetAvailability { .available }
    public func expandedHeight(for density: IslandDensity) -> CGFloat { IslandExpressiveTile.height(for: density) }
    public func makeExpandedView(context: IslandWidgetContext) -> AnyView {
        AnyView(CoinTileView(widget: self, density: context.density))
    }

    public func start() {}
    public func stop() { side = nil }
    public func setVisible(_ visible: Bool) { if !visible { side = nil } }

    public func toss() {
        let side: Side = draw() ? .now : .never
        self.side = side
        tosses += 1
        announce(side.spoken)
    }
}

private struct CoinTileView: View {
    let widget: CoinWidget
    let density: IslandDensity

    var body: some View {
        // In a tree of its own: the press gives without updating the Island.
        MonoLeaf { tile }
    }

    private var tile: some View {
        Button { widget.toss() } label: {
            PlayfulTile(PlayfulPalette.ink, radius: IslandExpressiveTile.radius) {
                HStack(spacing: MonoSpacing.md) {
                    // The drawing is a view cut to whole pixels: it stands on
                    // the place, and the words beside it do not move.
                    Color.clear
                        .aspectRatio(CoinDrawing.box.width / CoinDrawing.box.height, contentMode: .fit)
                        .overlay { CoinDrawing(side: widget.side, tosses: widget.tosses) }
                    Text("Click to flip")
                        .playfulCaption(PlayfulPalette.paper)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .buttonStyle(PlayfulPressStyle(radius: IslandExpressiveTile.radius))
        .accessibilityLabel(Text("Now or Never"))
        .accessibilityValue(widget.side.map { Text(LocalizedStringKey($0.spoken)) } ?? Text("Not tossed yet"))
        .accessibilityHint(Text("Flips the coin"))
    }
}

private struct CoinDrawing: NSViewRepresentable {
    let side: CoinWidget.Side?
    let tosses: Int

    /// The coin with its rim and the marks of the air around it.
    static let box = CGSize(width: 136, height: 114)

    func makeNSView(context: Context) -> CoinView { CoinView(side: side, tosses: tosses) }

    func updateNSView(_ view: CoinView, context: Context) {
        view.hoverScale = 1.04
        view.reduceMotion = context.environment.monoReduceMotion
        view.isHeldHovered = context.environment.monoInteractionOverride.contains(.hovered)
        view.show(side, tosses: tosses)
    }
}

/// Which side shows, and how flat the coin looks, along its three turns.
struct CoinFlight: Equatable {
    static let turns = 3.0
    let side: CoinWidget.Side?
    /// 0…1: how much of the face is seen.
    let height: CGFloat

    init(progress: Double, departure: CoinWidget.Side?, landing: CoinWidget.Side?) {
        let halfTurns = progress * Self.turns * 2
        height = max(0.04, abs(cos(halfTurns * .pi)))
        let face = Int((halfTurns + 0.5).rounded(.down))
        // An even number of half turns: it lands as it ends. The first face
        // is the one it had when it left.
        if face <= 0 {
            side = departure
        } else {
            side = face.isMultiple(of: 2) ? landing : landing?.other
        }
    }
}

extension CoinFlight {
    static let spring = MonoSpring(response: 0.85, dampingFraction: 0.74)
    /// After this the coin is less than a tenth of a point from its place.
    static let duration: TimeInterval = 1.3

    /// How far the toss is (0: it leaves, 1: it has landed) after `time`.
    static func progress(at time: TimeInterval) -> Double {
        let omega = 2 * Double.pi / spring.response, zeta = spring.dampingFraction
        let damped = omega * (1 - zeta * zeta).squareRoot()
        return 1 - exp(-zeta * omega * time) * (cos(damped * time) + zeta * omega / damped * sin(damped * time))
    }

    /// How high it is, as a share of the jump.
    static func jump(at progress: Double) -> Double { sin(min(max(progress, 0), 1) * .pi) }
}

/// The coin as layers. A toss is computed once, when it leaves, and played by
/// the render server: drawn by SwiftUI, it updated the whole Island at each
/// step of its flight.
final class CoinView: MonoSpringView {
    private let air = CAShapeLayer()
    /// What jumps: the rim, the band that joins it to the face, the face.
    private let coin = CALayer()
    private let rim = CAShapeLayer()
    private let band = CALayer()
    private let face = CALayer()
    private let disc = CAShapeLayer()
    private let dots = CAShapeLayer()
    private let word = CAShapeLayer()
    private(set) var side: CoinWidget.Side?
    private var tosses: Int

    static let steps = 156

    init(side: CoinWidget.Side?, tosses: Int) {
        self.side = side
        self.tosses = tosses
        super.init(frame: .zero)
        for shape in [air, dots] {
            shape.fillColor = nil
            shape.lineCap = .round
        }
        word.fillColor = NSColor(PlayfulPalette.ink.color).cgColor
        for part in [disc, dots, word] { face.addSublayer(part) }
        for part in [rim, band, face] { coin.addSublayer(part) }
        for part in [air, coin] { layer?.addSublayer(part) }
        setAccessibilityElement(false)
    }

    override var isFlipped: Bool { true }
    /// The whole tile is the button.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var isFlying: Bool { coin.animation(forKey: "mono.toss") != nil }

    func show(_ side: CoinWidget.Side?, tosses: Int) {
        guard side != self.side || tosses != self.tosses else { return }
        let departure = self.side
        let isToss = tosses != self.tosses
        self.side = side
        self.tosses = tosses
        for part in [air, coin, rim, band, face, disc, dots, word] { part.removeAllAnimations() }
        paint()
        if isToss, !reduceMotion, window != nil { toss(from: departure) }
    }

    override func layout() {
        super.layout()
        paint()
    }

    private struct Paint {
        let face: CGColor, rim: CGColor, air: CGColor

        init(_ side: CoinWidget.Side?) {
            let isNever = side == .never
            let color = NSColor((isNever ? PlayfulPalette.lilac : PlayfulPalette.sun).color)
            face = color.cgColor
            rim = NSColor((isNever ? PlayfulPalette.lilacShade : PlayfulPalette.sunShade).color).cgColor
            air = color.withAlphaComponent(0.6).cgColor
        }
    }

    private static let airDrawing = PlayfulVector(
        svg: "M 6 18 C 9.59 11.23 14.32 5.14 20 0 M 130 18 C 126.41 11.23 121.68 5.14 116 0 M 0 36 C 0.51 33.3 1.18 30.63 2 28 M 136 36 C 135.49 33.3 134.82 30.63 134 28",
        box: CGRect(x: 0, y: 0, width: 136, height: 36)
    )

    private var unit: CGFloat { bounds.height / CoinDrawing.box.height }

    /// Around the middle of the coin and seen from there, on whole pixels.
    private func centred(_ size: CGSize) -> CGRect {
        monoSnapped(CGRect(
            x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height
        )).offsetBy(dx: -bounds.midX, dy: -bounds.midY)
    }

    /// The coin at rest.
    private func paint() {
        guard bounds.height > 0 else { return }
        let unit = unit, middle = CGPoint(x: bounds.midX, y: bounds.midY)
        func square(_ side: CGFloat) -> CGRect { centred(CGSize(width: side, height: side)) }
        let whole = square(104 * unit)
        let circle = CGPath(ellipseIn: whole, transform: nil)
        let top = middle.y - 52 * unit
        let paint = Paint(side)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let drawing = monoSnapped(CGRect(x: middle.x - 68 * unit, y: middle.y - 47 * unit, width: 136 * unit, height: 36 * unit))
        air.path = Self.airDrawing.path(in: drawing).cgPath
        air.lineWidth = 4 * unit
        air.strokeColor = paint.air
        coin.position = middle
        rim.position = CGPoint(x: 0, y: monoSnapped(top + 5 * unit) - monoSnapped(top))
        rim.path = circle
        rim.fillColor = paint.rim
        band.bounds = CGRect(x: 0, y: 0, width: whole.width, height: 10 * unit)
        band.position = CGPoint(x: whole.midX, y: whole.midY)
        band.backgroundColor = paint.rim
        face.position = CGPoint(x: 0, y: monoSnapped(top - 5 * unit) - monoSnapped(top))
        disc.path = circle
        disc.fillColor = paint.face
        dots.path = Circle().path(in: square(88 * unit)).cgPath
        dots.lineWidth = 3 * unit
        dots.lineDashPattern = [0.1, NSNumber(value: 7 * unit)]
        dots.strokeColor = paint.rim
        word.path = lettering(side)
        CATransaction.commit()
    }

    private func toss(from departure: CoinWidget.Side?) {
        let times = (0...Self.steps).map { CoinFlight.duration * Double($0) / Double(Self.steps) }
        let ways = times.map(CoinFlight.progress(at:))
        let steps = ways.map { CoinFlight(progress: $0, departure: departure, landing: side) }
        let unit = unit

        add("transform.translation.y", ways.map { -10 * unit * CoinFlight.jump(at: $0) }, to: coin)
        for part in [rim, face] { add("transform.scale.y", steps.map(\.height), to: part) }

        // A side shows until the next one does.
        var sides: [CoinWidget.Side?] = [], starts: [NSNumber] = []
        for (index, step) in steps.enumerated() where index == 0 || step.side != steps[index - 1].side {
            sides.append(step.side)
            starts.append(NSNumber(value: Double(index) / Double(Self.steps)))
        }
        starts.append(1)
        let paints = sides.map(Paint.init)
        add("strokeColor", paints.map(\.air), at: starts, to: air)
        add("fillColor", paints.map(\.rim), at: starts, to: rim)
        add("backgroundColor", paints.map(\.rim), at: starts, to: band)
        add("fillColor", paints.map(\.face), at: starts, to: disc)
        add("strokeColor", paints.map(\.rim), at: starts, to: dots)
        add("path", sides.map(lettering), at: starts, to: word)
    }

    private func add(_ path: String, _ values: [Any], at starts: [NSNumber]? = nil, to layer: CALayer) {
        let animation = CAKeyframeAnimation(keyPath: path)
        animation.values = values
        animation.keyTimes = starts
        animation.calculationMode = starts == nil ? .linear : .discrete
        animation.duration = CoinFlight.duration
        // One per layer and property; the two of `rim` and `face` differ.
        layer.add(animation, forKey: starts == nil ? "mono.toss" : "mono.toss.side")
    }

    /// An outline, not text: it is squashed at each step of the flight.
    private func lettering(_ side: CoinWidget.Side?) -> CGPath {
        let text = side.map { Bundle.main.localizedString(forKey: $0.printed, value: nil, table: nil) } ?? "?"
        let outline = PlayfulLettering.outline(text, width: .expanded)
        let bounds = outline.boundingRect
        guard bounds.width > 0, bounds.height > 0 else { return CGMutablePath() }
        // As wide as the inside of the dotted line, and no taller than 24.
        let fit = min(74 / bounds.width, (side == nil ? 44 : 18) / bounds.height) * unit
        let place = centred(CGSize(width: bounds.width * fit, height: bounds.height * fit))
        let turn = CGAffineTransform(translationX: place.midX, y: place.midY)
            .rotated(by: side == nil ? 0 : -7 * .pi / 180)
            .translatedBy(x: -place.midX, y: -place.midY)
        return PlayfulVector(outline).path(in: place).applying(turn).cgPath
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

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
    public func makeCompactView(context: IslandWidgetContext) -> AnyView { AnyView(EmptyView()) }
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
        Button { widget.toss() } label: {
            PlayfulTile(PlayfulPalette.ink, radius: IslandExpressiveTile.radius) {
                HStack(spacing: MonoSpacing.md) {
                    CoinDrawing(side: widget.side, tosses: widget.tosses)
                        .aspectRatio(CoinDrawing.box.width / CoinDrawing.box.height, contentMode: .fit)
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

private struct CoinDrawing: View {
    @Environment(\.monoReduceMotion) private var reduceMotion
    /// 0: about to leave; 1: landed.
    @ViewState private var flight: Double = 1
    /// What the coin showed when it left.
    @ViewState private var departure: CoinWidget.Side?
    let side: CoinWidget.Side?
    let tosses: Int

    /// The coin with its rim and the marks of the air around it.
    static let box = CGSize(width: 136, height: 114)

    var body: some View {
        TurningCoin(flight: flight, departure: departure, landing: side)
            .monoSpringy(hover: 1.04)
            .onChange(of: Toss(side: side, count: tosses)) { old, new in
                departure = old.side
                if new.count != old.count { toss() }
            }
            .accessibilityHidden(true)
    }

    /// Watched as one: the same answer twice is still a toss.
    private struct Toss: Equatable {
        let side: CoinWidget.Side?
        let count: Int
    }

    private func toss() {
        guard !reduceMotion else { flight = 1; return }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { flight = 0 }
        // On the next turn, once the coin is back where it leaves from.
        Task { @MainActor in
            withAnimation(.spring(response: 0.85, dampingFraction: 0.74)) { flight = 1 }
        }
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

private struct TurningCoin: View, Animatable {
    var flight: Double
    let departure: CoinWidget.Side?
    let landing: CoinWidget.Side?

    nonisolated var animatableData: Double {
        get { flight }
        set { flight = newValue }
    }

    private static let air = PlayfulVector(
        svg: "M 6 18 C 9.59 11.23 14.32 5.14 20 0 M 130 18 C 126.41 11.23 121.68 5.14 116 0 M 0 36 C 0.51 33.3 1.18 30.63 2 28 M 136 36 C 135.49 33.3 134.82 30.63 134 28",
        box: CGRect(x: 0, y: 0, width: 136, height: 36)
    )

    var body: some View {
        let coin = CoinFlight(progress: flight, departure: departure, landing: landing)
        let isNever = coin.side == .never
        let face = isNever ? PlayfulPalette.lilac : PlayfulPalette.sun
        let rim = isNever ? PlayfulPalette.lilacShade : PlayfulPalette.sunShade
        GeometryReader { proxy in
            let scale = proxy.size.height / CoinDrawing.box.height
            let jump = sin(min(max(flight, 0), 1) * .pi) * 10 * scale
            ZStack {
                Self.air.stroke(face.color.opacity(0.6), style: StrokeStyle(lineWidth: 4 * scale, lineCap: .round))
                    .frame(width: 136 * scale, height: 36 * scale)
                    .offset(y: -29 * scale)
                ZStack {
                    Circle().fill(rim.color).scaleEffect(x: 1, y: coin.height).offset(y: 5 * scale)
                    Rectangle().fill(rim.color).frame(height: 10 * scale)
                    ZStack {
                        Circle().fill(face.color)
                        Circle()
                            .stroke(rim.color, style: StrokeStyle(lineWidth: 3 * scale, lineCap: .round, dash: [0.1, 7 * scale]))
                            .padding(8 * scale)
                        word(coin.side, scale: scale)
                    }
                    .scaleEffect(x: 1, y: coin.height)
                    .offset(y: -5 * scale)
                }
                .frame(width: 104 * scale, height: 104 * scale)
                .offset(y: -jump)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        // This view is evaluated at each step of the flight already.
        .transaction { $0.animation = nil }
    }

    /// An outline, not text: it is squashed at each step of the flight.
    private func word(_ side: CoinWidget.Side?, scale: CGFloat) -> some View {
        let text = side.map { Bundle.main.localizedString(forKey: $0.printed, value: nil, table: nil) } ?? "?"
        let outline = PlayfulLettering.outline(text, width: .expanded)
        let bounds = outline.boundingRect
        // As wide as the inside of the dotted line, and no taller than 24.
        let fit = bounds.width > 0 ? min(74 / bounds.width, (side == nil ? 44 : 18) / bounds.height) : 0
        return PlayfulVector(outline)
            .fill(PlayfulPalette.ink.color)
            .frame(width: bounds.width * fit * scale, height: bounds.height * fit * scale)
            .rotationEffect(.degrees(side == nil ? 0 : -7))
    }
}

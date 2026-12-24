// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoDesignSystem
import SwiftUI

// The Shelf's own drawings: a card per item, the pile, the zone that says
// what a drop would do. Used by the panel, and by the Island through the app
// shell. Always on black, in the hue of the domain (D36).

enum ShelfMetrics {
    static let width: CGFloat = 420
    static let radius = MonoRadius.xl + MonoSpacing.sm
    static let inset = MonoSpacing.md
    static let blockRadius = MonoRadius.nested(in: radius, inset: inset) + MonoSpacing.sm
    static let gap = MonoSpacing.snug
    static let tileHeight: CGFloat = 96
    static let cellHeight: CGFloat = 132
    static let rowHeight: CGFloat = 44
    static let visibleRows = 3
    static let summaryHeight: CGFloat = 108
    static let zoneHeight: CGFloat = 188
    static let emptyHeight: CGFloat = 280
    static let moreHeight: CGFloat = 120
    /// The most the header, the summary, a message, a notice and the undo
    /// row take together.
    static let aroundItems: CGFloat = 340
}

/// An item as a card: its thumbnail, or the colour and glyph of its kind.
struct ShelfCard: View {
    let kind: ShelfItemKind
    var image: NSImage?
    var radius: CGFloat = MonoRadius.lg
    var glyph: CGFloat = MonoIconSize.xlarge

    var body: some View {
        let shape = MonoRadius.shape(radius)
        ZStack {
            background
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
            } else {
                Image(systemName: kind.symbolName)
                    .font(.system(size: glyph, weight: .medium))
                    .foregroundStyle(foreground)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(shape)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var background: some View {
        switch kind {
        case .folder: MonoHue.shelf.accent
        case .image, .video, .audio: Rectangle().fill(MonoHue.media.canvas)
        case .document, .archive, .application, .other: MonoPalette.snow
        }
    }

    private var foreground: Color {
        switch kind {
        case .image, .video, .audio: MonoHue.media.accent
        default: MonoPalette.void
        }
    }
}

/// Up to three cards, fanned. The same three the Shelf lists first. A new
/// card lands on it; under the pointer it opens.
public struct ShelfPile: View {
    struct Entry: Identifiable {
        let id: AnyHashable
        let kind: ShelfItemKind
        var image: NSImage?
        var arrival: ShelfArrival?
    }

    private let entries: [Entry]
    private let cardSize: CGSize
    private let isOpen: Bool
    @ViewState private var isHovered = false
    @Environment(\.monoReduceMotion) private var reduceMotion

    /// Kinds only: what the Island may show without naming a file.
    public init(kinds: [ShelfItemKind], cardHeight: CGFloat = 62) {
        self.init(entries: kinds.prefix(3).enumerated().map { Entry(id: $0.offset, kind: $0.element) }, cardHeight: cardHeight)
    }

    init(entries: [Entry], cardHeight: CGFloat = 62, isOpen: Bool = false) {
        self.entries = Array(entries.prefix(3))
        cardSize = CGSize(width: cardHeight * 0.8, height: cardHeight)
        self.isOpen = isOpen
    }

    public var body: some View {
        let isFanned = !reduceMotion && (isOpen || isHovered)
        let count = entries.count
        ZStack {
            // The first item is on top: draw it last.
            ForEach(Array(entries.enumerated().reversed()), id: \.element.id) { index, entry in
                let place = CGFloat(count - 1) / 2 - CGFloat(index)
                let angle: Double = count == 1 ? (isFanned ? -4 : 8) : Double(place) * (isFanned ? 17 : 12)
                ShelfCard(
                    kind: entry.kind, image: entry.image, radius: cardSize.height * 0.2, glyph: cardSize.height * 0.28
                )
                .frame(width: cardSize.width, height: cardSize.height)
                .shadow(color: .black.opacity(0.35), radius: 4, x: 0, y: 2)
                .rotationEffect(.degrees(angle))
                .offset(
                    x: place * cardSize.width * (isFanned ? 0.84 : 0.62),
                    y: abs(place) * (isFanned ? cardSize.height * 0.1 : 2) - (isFanned ? cardSize.height * 0.05 : 0)
                )
                .modifier(ShelfLanding(entry.arrival))
                .transition(.shelfCard(reduceMotion: reduceMotion))
            }
        }
        .animation(MonoMotion.activity.animation(reduceMotion: reduceMotion), value: isFanned)
        .animation(MonoMotion.layout.animation(reduceMotion: reduceMotion), value: entries.map(\.id))
        .frame(
            width: cardSize.width * (1.3 + 0.62 * CGFloat(max(count - 1, 0))), height: cardSize.height * 1.25
        )
        .overlay { ShelfHoverArea { isHovered = $0 }.allowsHitTesting(false) }
        .accessibilityHidden(true)
    }
}

/// The place to drop, and what a drop would do: said before the release.
public struct ShelfDropZone: View {
    /// The words of a zone at rest.
    public enum Invitation: Sendable { case first, more }

    private let state: ShelfDropState
    private let invitation: Invitation
    private let cardHeight: CGFloat
    @Environment(\.monoReduceMotion) private var reduceMotion

    public init(_ state: ShelfDropState, invitation: Invitation = .first, cardHeight: CGFloat = 54) {
        self.state = state
        self.invitation = invitation
        self.cardHeight = cardHeight
    }

    public var body: some View {
        let shape = MonoRadius.shape(ShelfMetrics.blockRadius)
        VStack(spacing: MonoSpacing.tight) {
            if invitation == .first, !isRefusal {
                // An empty Shelf shows what it is for: three blank cards that
                // fall into place once, and open for the files on their way.
                ShelfPile(entries: Self.blankCards, cardHeight: cardHeight, isOpen: !state.isIdle)
                    .padding(.bottom, MonoSpacing.tight)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: MonoIconSize.xlarge, weight: .medium))
                    .foregroundStyle(isRefusal ? MonoPalette.snow : MonoHue.shelf.accent)
                    .accessibilityHidden(true)
            }
            Text(verbatim: title)
                .monoText(.title2)
                .contentTransition(.identity)
            Text(verbatim: message)
                .monoTextStyle(.caption)
                .foregroundStyle(isRefusal ? MonoHue.neutral.label : MonoHue.shelf.label)
        }
        .multilineTextAlignment(.center)
        .padding(MonoSpacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { background(shape) }
        .overlay {
            shape.strokeBorder(
                isRefusal ? MonoPalette.snow : MonoHue.shelf.accent,
                style: StrokeStyle(lineWidth: state.isIdle ? 1.5 : 2, dash: state.isIdle ? [6, 5] : [])
            )
        }
        .clipShape(shape)
        .monoSurfaceContext(.island)
        .animation(MonoMotion.hover.animation(reduceMotion: reduceMotion), value: state.isIdle)
        .accessibilityElement(children: .combine)
    }

    private static let blankCards: [ShelfPile.Entry] = [ShelfItemKind.document, .image, .folder].enumerated().map {
        ShelfPile.Entry(id: $0.offset, kind: $0.element, arrival: ShelfArrival(origin: .drop, order: 2 - $0.offset))
    }

    private var isRefusal: Bool {
        switch state {
        case .full, .refused: true
        case .idle, .ready: false
        }
    }

    @ViewBuilder private func background(_ shape: RoundedRectangle) -> some View {
        switch state {
        case .idle: Color.clear
        case .full, .refused: shape.fill(MonoHue.neutral.canvas)
        case .ready:
            shape.fill(MonoHue.shelf.canvas).overlay(alignment: .bottom) {
                // The light rises from where the files will land.
                ShelfBreathingLight(color: MonoHue.shelf.accent, reduceMotion: reduceMotion)
                    .frame(width: 320, height: 84)
            }
        }
    }

    private var symbol: String {
        switch state {
        case .idle, .ready: "tray.and.arrow.down"
        case .full, .refused: "nosign"
        }
    }

    private var title: String {
        switch state {
        case .idle: invitation == .first ? String(localized: "Drop files here") : String(localized: "Drop more")
        case .ready(let count): ShelfCopy.release(count)
        case .full(let count, _): ShelfCopy.noRoom(count)
        case .refused: String(localized: "This cannot be kept")
        }
    }

    private var message: String {
        switch state {
        case .idle, .ready: String(localized: "Originals stay where they are")
        case .full(_, let limit): ShelfCopy.limit(limit)
        case .refused: String(localized: "Files, folders and images only")
        }
    }
}

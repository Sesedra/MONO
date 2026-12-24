// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import MonoIsland
import MonoShelf
import Observation
import SwiftUI

public extension IslandWidgetID {
    static let shelf = IslandWidgetID(rawValue: "shelf")
}

/// The Shelf on the Island. An adapter: MonoIsland and MonoShelf do not know
/// each other. Registered only while the Shelf runs.
///
/// It shows a count and the kinds of the first items. File names appear only
/// if the user allowed them (off by default).
@MainActor
@Observable
public final class ShelfIslandWidget: IslandWidget {
    public let id = IslandWidgetID.shelf
    public let title = "Shelf"
    public let symbolName = "tray"
    public let priority = 15

    @ObservationIgnored private let shelf: ShelfHandle

    public init(shelf: ShelfHandle) { self.shelf = shelf }

    public var availability: IslandWidgetAvailability {
        guard shelf.isRunning else { return .unavailable(message: "Shelf is off") }
        return shelf.itemCount == 0 ? .empty(message: "The Shelf is empty") : .available
    }

    public var hue: MonoHue? { .shelf }

    public func expandedHeight(for density: IslandDensity) -> CGFloat {
        if availability.isAvailable { return IslandExpressiveTile.height(for: density) }
        return switch density {
        case .compact: 44
        case .regular: 54
        case .comfortable: 64
        }
    }

    /// Worth a glance only while something waits there.
    public var compactPresence: IslandCompactPresence { shelf.itemCount > 0 ? .standard : .none }

    public var actions: [IslandWidgetAction] {
        [IslandWidgetAction(id: "shelf.open", title: "Open the Shelf", symbolName: "tray") { [shelf] in shelf.showPanel() }]
    }

    public func makeCompactView(context: IslandWidgetContext) -> AnyView {
        AnyView(ShelfCompactView(shelf: shelf))
    }

    public func makeExpandedView(context: IslandWidgetContext) -> AnyView {
        AnyView(ShelfWidgetTile(shelf: shelf))
    }

    public func makeDetailView(context: IslandWidgetContext) -> AnyView? {
        AnyView(ShelfWidgetDetail(shelf: shelf, density: context.density))
    }

    // Everything it shows comes from the handle as it changes.
    public func start() {}
    public func stop() {}
}

private struct ShelfCompactView: View {
    let shelf: ShelfHandle

    var body: some View {
        HStack(spacing: MonoSpacing.xs) {
            Image(systemName: "tray.fill").font(.system(size: MonoIconSize.small, weight: .semibold))
            Text(verbatim: shelf.itemCount.formatted())
                .font(MonoFont.metric(size: 12, weight: .semibold)).contentTransition(.identity)
        }
        .foregroundStyle(MonoHue.shelf.accent)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Shelf"))
        .accessibilityValue(Text("\(shelf.itemCount) items"))
    }
}

/// The caption under the count, shared by the tile and the detail.
private struct ShelfCaption: View {
    let count: Int

    var body: some View {
        Group { if count == 1 { Text("Item on the Shelf") } else { Text("Items on the Shelf") } }
            .monoTextStyle(.overline)
            .foregroundStyle(MonoHue.shelf.label)
            .lineLimit(1)
    }
}

private struct ShelfWidgetTile: View {
    let shelf: ShelfHandle

    var body: some View {
        HStack(alignment: .bottom, spacing: MonoSpacing.sm) {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: shelf.itemCount.formatted()).monoHero(.medium)
                Spacer(minLength: 0)
                // Half of the Island has no room for the sentence.
                ViewThatFits(in: .horizontal) {
                    ShelfCaption(count: shelf.itemCount)
                    Text("Shelf").monoTextStyle(.overline).foregroundStyle(MonoHue.shelf.label).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            ShelfPile(kinds: shelf.items.prefix(3).map(\.kind), cardHeight: 44)
        }
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

private struct ShelfWidgetDetail: View {
    let shelf: ShelfHandle
    let density: IslandDensity

    var body: some View {
        HStack(alignment: .center, spacing: MonoSpacing.md) {
            VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                Text(verbatim: shelf.itemCount.formatted()).monoHero(.large)
                ShelfCaption(count: shelf.itemCount)
            }
            .fixedSize()
            Spacer(minLength: 0)
            if shelf.settings.showsNamesOnIsland {
                let rows = max(1, Int(IslandLayout.detailHeight(for: density) / MonoMetrics(.compact).rowHeight))
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(shelf.items.prefix(rows)) { item in
                        MonoListRow(title: Text(verbatim: item.name)) { MonoRowIcon(item.kind.symbolName) }
                    }
                }
                .monoDensity(.compact)
                .frame(maxWidth: 220)
            } else {
                ShelfPile(kinds: shelf.items.prefix(3).map(\.kind), cardHeight: 66)
            }
        }
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// What the Island shows in place of its content while a drag is over it.
/// The Island's view asks for it with the state the receiver reported.
public struct ShelfIslandDropView: View {
    private let state: ShelfDropState

    public init(state: ShelfDropState) { self.state = state }

    public var body: some View {
        if !state.isIdle { ShelfDropZone(state, cardHeight: 32) }
    }
}

/// Makes the Island a place to drop files for the Shelf, without the Island
/// knowing what a file is: the view that hosts it is wrapped, sees every
/// click and pointer move as before, and only drags stop here.
///
/// Nothing watches the screen: the system calls when a drag is over the
/// Island's own window.
@MainActor
public final class ShelfIslandDropTarget {
    /// Follow it to open the Island and show `ShelfIslandDropView`.
    public var onStateChange: (@MainActor (ShelfDropState) -> Void)? {
        didSet { receiver.onStateChange = onStateChange }
    }
    /// What came of a drop, refusals included.
    public var onReport: (@MainActor (ShelfAddReport) -> Void)? {
        didSet { receiver.onReport = onReport }
    }

    private let receiver: ShelfDropReceiver

    public init(shelf: ShelfHandle) { receiver = shelf.makeIslandDropReceiver() }

    /// The view to give the Island's window in place of `content`.
    public func wrap(_ content: NSView) -> NSView { ShelfDropTargetView(receiver: receiver, content: content) }
}

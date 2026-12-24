// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoClipboard
import MonoCore
import MonoDesignSystem
import MonoIsland
import Observation
import SwiftUI

/// Clipboard on the Island. An adapter: MonoIsland and MonoClipboard do not
/// know each other, so the widget that joins them lives in the app shell.
///
/// It is registered only while the Clipboard module runs, so a disabled
/// Clipboard leaves no trace on the Island. It shows the kind and age of the
/// latest item; text is shown only if the user turned on "show latest item
/// preview on the Island" (off by default).
@MainActor
@Observable
final class ClipboardIslandWidget: IslandWidget {
    let id = IslandWidgetID.clipboard
    let title = "Clipboard"
    let symbolName = "doc.on.clipboard"
    let priority = 20
    var hue: MonoHue? { .neutral }

    func expandedHeight(for density: IslandDensity) -> CGFloat {
        guard availability.isAvailable else {
            switch density {
            case .compact: return 44
            case .regular: return 54
            case .comfortable: return 64
            }
        }
        return IslandExpressiveTile.height(for: density)
    }


    @ObservationIgnored private let clipboard: ClipboardHandle
    @ObservationIgnored private let settings: ClipboardSettings

    init(clipboard: ClipboardHandle, settings: ClipboardSettings) {
        self.clipboard = clipboard
        self.settings = settings
    }

    var availability: IslandWidgetAvailability {
        guard clipboard.isRunning else { return .unavailable(message: "Clipboard is off") }
        // The history may still hold older items; what matters is that new
        // copies are being lost.
        if !clipboard.storageHealth.canStore { return .error(message: "Copies are not being saved") }
        if clipboard.itemCount == 0 {
            return .empty(message: clipboard.isPaused ? "Capture is paused" : "Nothing copied yet")
        }
        return .available
    }

    var actions: [IslandWidgetAction] {
        [
            IslandWidgetAction(id: "clipboard.history", title: "Show History", symbolName: "clock.arrow.circlepath") { [clipboard] in
                clipboard.togglePanel()
            },
            IslandWidgetAction(
                id: "clipboard.pause",
                title: clipboard.isPaused ? "Resume Capture" : "Pause Capture",
                symbolName: clipboard.isPaused ? "play.fill" : "pause.fill"
            ) { [clipboard] in
                clipboard.setPaused(!clipboard.isPaused, for: nil)
            },
        ]
    }

    func makeCompactView(context: IslandWidgetContext) -> AnyView {
        AnyView(ClipboardCompactView(symbolName: symbolName))
    }

    func makeExpandedView(context: IslandWidgetContext) -> AnyView {
        AnyView(ClipboardTileView(content: content))
    }

    func makeDetailView(context: IslandWidgetContext) -> AnyView? {
        AnyView(ClipboardDetailView(content: content, density: context.density) { [clipboard] item in
            Task { await clipboard.copy(item) }
        })
    }

    /// What the views draw, read from the handle at each render (so they
    /// follow it) and already filtered by the user's privacy choice.
    private var content: ClipboardIslandContent {
        ClipboardIslandContent(
            latest: clipboard.latest, recent: clipboard.recent, itemCount: clipboard.itemCount,
            isPaused: clipboard.isPaused, showsPreview: settings.showsPreviewOnIsland
        )
    }

    func start() {}
    func stop() {}
}

/// The values the Clipboard tile and detail show.
struct ClipboardIslandContent {
    var latest: ClipboardLatestSummary?
    var recent: [ClipboardItem]
    var itemCount: Int
    var isPaused: Bool
    /// False (the default): kinds only, never text.
    var showsPreview: Bool
}

extension ClipboardContentKind {
    var symbolName: String {
        switch self {
        case .text: "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .file: "doc"
        case .color: "paintpalette"
        }
    }

    var label: LocalizedStringKey {
        switch self {
        case .text: "Text"
        case .link: "Link"
        case .image: "Image"
        case .file: "File"
        case .color: "Colour"
        }
    }
}

/// The resting Island's mark for Clipboard. `MonoIcon` hides itself from
/// accessibility (it repeats adjacent text everywhere else), so the label
/// is on a container that is an element of its own (QA3-18).
private struct ClipboardCompactView: View {
    let symbolName: String

    var body: some View {
        HStack(spacing: 0) {
            MonoIcon(symbolName, scale: .small).monoTextColor(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Clipboard"))
    }
}

/// The tile: what was copied last (its kind, and its text only if allowed),
/// when, and how many items the history holds.
private struct ClipboardTileView: View {
    let content: ClipboardIslandContent

    var body: some View {
        if let latest = content.latest {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: MonoSpacing.tight) {
                    Text(verbatim: "\(content.itemCount)").monoHero(.medium)
                    Spacer(minLength: 0)
                    MonoIcon(latest.kind.symbolName, scale: .medium).monoTextColor(.primary)
                }
                Spacer(minLength: 0)
                Group {
                    if let preview = latest.preview, content.showsPreview {
                        Text(verbatim: preview)
                    } else {
                        Text(latest.kind.label)
                    }
                }
                .monoText(.bodyEmphasised)
                .lineLimit(1)
                .truncationMode(.tail)
                if content.isPaused {
                    Text("Paused").monoText(.caption, .secondary).lineLimit(1)
                } else {
                    // In words, redrawn once a minute and only while shown.
                    MonoTimeText(.relative(to: latest.date), style: .caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
}

/// The detail: the latest items, one click to copy any of them back. Rows
/// show text only when the user allowed previews on the Island. "Show
/// History" and "Pause Capture" are the widget's actions, in the bar above.
private struct ClipboardDetailView: View {
    let content: ClipboardIslandContent
    let density: IslandDensity
    let copy: (ClipboardItem) -> Void

    var body: some View {
        // As many one-line rows as the fixed detail area holds.
        let count = max(1, Int(IslandLayout.detailHeight(for: density) / MonoMetrics(.compact).rowHeight))
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(content.recent.prefix(count).enumerated()), id: \.element.id) { index, item in
                MonoListRow(
                    title: title(of: item, position: index + 1),
                    metadata: Text(verbatim: MonoTimeText.relative(item.usedAt, to: .now)),
                    isFavourite: item.isFavourite,
                    action: { copy(item) }
                ) {
                    MonoRowIcon(item.kind.symbolName)
                }
                .accessibilityHint(Text("Copies this item"))
            }
        }
        .frame(maxHeight: .infinity, alignment: .center)
        // The rows carry their own padding: line them up with the tile's.
        .padding(.horizontal, -MonoMetrics(.compact).rowPadding + MonoSpacing.xxs)
        .monoDensity(.compact)
    }

    /// With previews off a row is a kind and an age: two texts copied in
    /// the same minute would read alike. Its place in the list, most recent
    /// first, tells them apart without showing anything of the content
    /// (QA-D13).
    private func title(of item: ClipboardItem, position: Int) -> Text {
        if content.showsPreview, !item.preview.isEmpty { return Text(verbatim: item.preview) }
        return Text(verbatim: "\(position). ") + Text(item.kind.label)
    }
}

#if DEBUG
/// The Clipboard widget's views with fixed content, for off-screen renders.
/// It reads no pasteboard and no history: what it shows is what it is given.
@MainActor
@Observable
public final class ClipboardIslandPreviewWidget: IslandWidget {
    public let id = IslandWidgetID.clipboard
    public let title = "Clipboard"
    public let symbolName = "doc.on.clipboard"
    public let priority = 20
    public var hue: MonoHue? { .neutral }

    public func expandedHeight(for density: IslandDensity) -> CGFloat {
        guard availability.isAvailable else {
            switch density {
            case .compact: return 44
            case .regular: return 54
            case .comfortable: return 64
            }
        }
        return IslandExpressiveTile.height(for: density)
    }

    public let availability: IslandWidgetAvailability
    @ObservationIgnored private let content: ClipboardIslandContent

    /// - Parameter items: most recent first. Empty: the "nothing copied yet" state.
    public init(items: [ClipboardItem], itemCount: Int? = nil, isPaused: Bool = false, showsPreview: Bool = false) {
        let latest = items.first.map {
            ClipboardLatestSummary(
                itemID: $0.id, kind: $0.kind, date: $0.usedAt,
                preview: $0.kind == .image || !showsPreview ? nil : String($0.preview.prefix(80))
            )
        }
        content = ClipboardIslandContent(
            latest: latest, recent: items, itemCount: itemCount ?? items.count,
            isPaused: isPaused, showsPreview: showsPreview
        )
        availability = items.isEmpty
            ? .empty(message: isPaused ? "Capture is paused" : "Nothing copied yet")
            : .available
    }

    public var actions: [IslandWidgetAction] {
        [
            IslandWidgetAction(id: "clipboard.history", title: "Show History", symbolName: "clock.arrow.circlepath") {},
            IslandWidgetAction(
                id: "clipboard.pause", title: content.isPaused ? "Resume Capture" : "Pause Capture",
                symbolName: content.isPaused ? "play.fill" : "pause.fill"
            ) {},
        ]
    }

    public func makeCompactView(context: IslandWidgetContext) -> AnyView {
        AnyView(ClipboardCompactView(symbolName: symbolName))
    }

    public func makeExpandedView(context: IslandWidgetContext) -> AnyView {
        AnyView(ClipboardTileView(content: content))
    }

    public func makeDetailView(context: IslandWidgetContext) -> AnyView? {
        AnyView(ClipboardDetailView(content: content, density: context.density) { _ in })
    }

    public func start() {}
    public func stop() {}
}
#endif

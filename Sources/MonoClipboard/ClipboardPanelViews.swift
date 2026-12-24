// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import SwiftUI

/// Sizes of the history panel. One place, so a restyle touches one file.
public enum ClipboardPanelMetrics {
    public static let size = CGSize(width: 440, height: 520)
    static let searchFontSize: CGFloat = 14
    static let searchHeight: CGFloat = 32
    static let footerHeight: CGFloat = 36
}

// MARK: - Panel

/// The history panel's content: search, filters, list, key hints. Built from
/// the design system's search look, chips, banner, list rows and key hints.
public struct ClipboardPanelView: View {
    @Bindable var model: ClipboardPanelModel

    public init(model: ClipboardPanelModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: MonoSpacing.snug) {
                ClipboardPanelHeader(model: model)
                ClipboardFilterBar(selection: $model.filter)
                notice
            }
            .padding(.horizontal, MonoSpacing.md)
            .padding(.top, MonoSpacing.md)
            .padding(.bottom, MonoSpacing.snug)
            MonoSeparator()
            ClipboardHistoryList(model: model)
            MonoSeparator()
            ClipboardPanelFooter(isPaused: model.isPaused, hasQuery: !model.query.isEmpty)
        }
        .frame(width: ClipboardPanelMetrics.size.width, height: ClipboardPanelMetrics.size.height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Clipboard history")
        // What changes away from the search field is said: capture pausing
        // or resuming from the keyboard, and copies no longer being kept.
        .onChange(of: model.isPaused) { _, paused in
            MonoAnnouncement.post(key: paused ? "Capture is paused" : "Capture resumed")
        }
        .onChange(of: model.storageHealth) { _, health in
            if ClipboardStorageNotice.message(for: health) != nil {
                MonoAnnouncement.post(key: ClipboardStorageNotice.title, priority: .high)
            }
        }
    }

    /// One notice above the list, when capture is not happening: the one
    /// that costs the most first. Copies that are not kept come before a
    /// pause, which the user chose.
    @ViewBuilder
    private var notice: some View {
        if let problem = ClipboardStorageNotice.message(for: model.storageHealth) {
            MonoBanner(
                .error, title: LocalizedStringKey(ClipboardStorageNotice.title),
                message: LocalizedStringKey(problem)
            )
        } else if model.availability != .available {
            MonoBanner(
                .warning,
                title: "macOS is not letting MONO read the clipboard",
                message: "Choose Allow for MONO in System Settings ▸ Privacy & Security ▸ Paste from Other Apps."
            )
        } else if model.isPaused {
            MonoBanner(
                .info, title: "Capture is paused",
                message: "What you copy now is not recorded, and is never added later.",
                actionTitle: "Resume"
            ) { model.setPaused(false) }
        }
    }
}

/// What the panel says when the history cannot be written to while
/// Clipboard runs. English keys, shared with MONO Control; never a path.
public enum ClipboardStorageNotice {
    public static let title = "Copies are not being saved"

    /// `nil` when the storage is healthy.
    public static func message(for health: ClipboardStoreHealth) -> String? {
        switch health {
        case .healthy: nil
        case .readOnly: "The history's folder or its volume is read-only. What you copy is not kept until that is repaired."
        case .diskFull: "The disk is full. What you copy is not kept until space is freed."
        case .failing: "The history could not be written to. What you copy is not kept. Turning Clipboard off and on again reopens it."
        }
    }
}

private struct ClipboardPanelHeader: View {
    @Bindable var model: ClipboardPanelModel
    @Environment(\.monoTheme) private var theme
    @ViewState private var isFieldFocused = false

    var body: some View {
        let fieldShape = MonoRadius.shape(MonoRadius.sm + 2)
        HStack(spacing: MonoSpacing.sm) {
            HStack(spacing: MonoSpacing.sm) {
                MonoIcon("magnifyingglass", scale: .regular)
                    .foregroundStyle(theme.textSecondary)
                // The design system's input: it hands over the keyboard
                // deterministically and says when it has it. The keys of the
                // list are the panel's, so none is passed on from here.
                MonoPaletteTextInput(
                    text: $model.query, prompt: "Search history",
                    fontSize: ClipboardPanelMetrics.searchFontSize, focusRequest: model.focusRequest,
                    onFocusChange: { isFieldFocused = $0 }
                )
                .frame(height: 20)
                if !model.query.isEmpty {
                    Button {
                        model.query = ""
                    } label: {
                        MonoIcon("xmark.circle.fill", scale: .small)
                            .foregroundStyle(theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                    .help("Clear search (esc)")
                }
            }
            .padding(.horizontal, MonoSpacing.snug)
            .frame(height: ClipboardPanelMetrics.searchHeight)
            .monoSurfaceLevel(.sunken, radius: MonoRadius.sm + 2)
            // The field removes the system's focus ring (it has no frame of
            // its own); its box draws MONO's in its place (QA3-21).
            .monoFocusRing(isFieldFocused, in: fieldShape)

            // ⌘P does the same; the key is in the footer.
            if model.isPaused {
                MonoIconButton(symbol: "play.fill", label: "Resume capture", size: .large, isActive: true) {
                    model.setPaused(false)
                }
                .help("Resume capture (⌘P)")
            } else {
                MonoIconButton(symbol: "pause.fill", label: "Pause capture", size: .large) { model.setPaused(true) }
                    .help("Pause capture (⌘P)")
            }
        }
    }
}

/// The keys of the panel. Every action of the panel has one: what a row
/// offers, the pause, the filters, and Escape, which empties the search
/// before it closes. Escape is shown while a search is typed, which is
/// when it does something new ("esc Clear"); with no search it closes, as
/// everywhere. A longer language drops the last hints before it clips one.
struct ClipboardPanelFooter: View {
    let isPaused: Bool
    let hasQuery: Bool

    var body: some View {
        HStack(spacing: MonoSpacing.md) {
            ViewThatFits(in: .horizontal) {
                hints(count: 5)
                hints(count: 4)
                hints(count: 3)
                hints(count: 2)
            }
            Spacer(minLength: 0)
            if hasQuery { MonoKeyHint(["esc"], label: "Clear").fixedSize() }
        }
        .padding(.horizontal, MonoSpacing.lg)
        .frame(height: ClipboardPanelMetrics.footerHeight)
        // The same actions are on each row and on the buttons for
        // VoiceOver; the caps are decoration.
        .accessibilityHidden(true)
    }

    private func hints(count: Int) -> some View {
        HStack(spacing: MonoSpacing.md) {
            MonoKeyHint(["↩"], label: "Copy")
            MonoKeyHint(["⌘", "D"], label: "Favourite")
            if count > 2 { MonoKeyHint(["⌘", "⌫"], label: "Delete") }
            if count > 3 { MonoKeyHint(["⌘", "P"], label: isPaused ? "Resume" : "Pause") }
            if count > 4 { MonoKeyHint(["⇥"], label: "Filter") }
        }
        .fixedSize()
    }
}

// MARK: - Filters

struct ClipboardFilterBar: View {
    @Binding var selection: ClipboardFilter

    var body: some View {
        HStack(spacing: MonoSpacing.sm) {
            // The kinds are chips. A longer language scrolls rather than clips.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: MonoSpacing.tight) {
                    ForEach(ClipboardFilter.allCases.filter { $0 != .favourites }) { filter in
                        MonoChip(LocalizedStringKey(filter.title), isSelected: filter == selection) {
                            selection = filter
                        }
                    }
                }
                .padding(.vertical, 1)
            }
            // Favourites cut across the kinds: a star that is on or off.
            // (Tab still walks through it with the others.)
            MonoIconButton(
                symbol: "star", label: LocalizedStringKey(ClipboardFilter.favourites.title),
                isActive: selection == .favourites
            ) {
                selection = selection == .favourites ? .all : .favourites
            }
        }
    }
}

// MARK: - List

private struct ClipboardHistoryList: View {
    @Bindable var model: ClipboardPanelModel

    var body: some View {
        if model.items.isEmpty {
            emptyState
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: MonoSpacing.xxs) {
                        ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                            ClipboardRowView(
                                item: item,
                                index: index,
                                isSelected: item.id == model.selectedID,
                                now: model.now,
                                thumbnails: model.thumbnails,
                                action: { model.activate(item) }
                            )
                            .id(item.id)
                            .onAppear { model.loadMoreIfNeeded(after: item) }
                            .contextMenu {
                                Button("Copy") { model.activate(item) }
                                Button(item.isFavourite ? "Remove from Favourites" : "Add to Favourites") {
                                    model.toggleFavourite(item)
                                }
                                if let command = model.fileCommand(for: item) {
                                    Button(LocalizedStringKey(command)) { model.sendFiles(item) }
                                }
                                Divider()
                                Button("Delete", role: .destructive) { model.delete(item) }
                            }
                            .accessibilityAction { model.activate(item) }
                            .accessibilityAction(named: Text(item.isFavourite ? "Remove from Favourites" : "Add to Favourites")) {
                                model.toggleFavourite(item)
                            }
                            .accessibilityAction(named: Text("Delete")) { model.delete(item) }
                        }
                    }
                    .padding(.horizontal, MonoSpacing.sm)
                    .padding(.vertical, MonoSpacing.sm)
                }
                .onChange(of: model.selectedID) { _, selected in
                    guard let selected else { return }
                    proxy.scrollTo(selected)
                    // The text focus stays in the search field while the
                    // arrows move this cursor: VoiceOver is told where it is.
                    if let item = model.items.first(where: { $0.id == selected }) {
                        MonoAnnouncement.post(ClipboardFormat.accessibilityLabel(of: item, now: model.now))
                    }
                }
                .onChange(of: model.items.count) { old, new in
                    // A row was deleted (the list never shrinks otherwise
                    // while it is open with the same search).
                    if new == old - 1 { MonoAnnouncement.post(key: "Deleted") }
                }
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        Group {
            if !model.hasLoaded {
                Color.clear
            } else if !model.query.isEmpty {
                MonoStateView(
                    .empty, title: "No results", message: "Nothing in the history matches your search.",
                    symbol: "magnifyingglass", layout: .stacked
                )
            } else if model.filter == .favourites {
                MonoStateView(
                    .empty, title: "No favourites yet",
                    message: "Press ⌘D on an item to keep it. Favourites are never removed automatically.",
                    symbol: "star", layout: .stacked
                )
            } else if model.filter != .all {
                MonoStateView(
                    .empty, title: "Nothing of this kind", message: "No item of this kind is in the history.",
                    symbol: "tray", layout: .stacked
                )
            } else {
                MonoStateView(
                    .empty, title: "Nothing copied yet",
                    message: "What you copy appears here, in a history kept on this Mac.",
                    symbol: "doc.on.clipboard", layout: .stacked
                )
            }
        }
        .padding(.horizontal, MonoSpacing.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Row

/// One item of the history: the design system's list row, with the item's
/// thumbnail, swatch, file icon or kind symbol in the leading column and the
/// ⌘-digit that copies it at the trailing edge.
///
/// `isSelected` is the list's cursor, moved by the arrow keys while the text
/// focus stays in the search field.
struct ClipboardRowView: View {
    let item: ClipboardItem
    let index: Int
    let isSelected: Bool
    let now: Date
    let thumbnails: ClipboardThumbnailCache
    var action: (() -> Void)?
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoMetrics) private var metrics

    var body: some View {
        MonoListRow(
            title: Text(verbatim: ClipboardFormat.title(of: item))
                .font(item.kind == .color ? MonoFont.mono : MonoFont.body),
            subtitle: Text(verbatim: ClipboardFormat.subtitle(of: item, now: now)),
            metadata: index < 9 ? Text(verbatim: "⌘\(index + 1)") : nil,
            isFavourite: item.isFavourite,
            isSelected: isSelected,
            action: action
        ) {
            ClipboardGlyphView(item: item, thumbnails: thumbnails)
        } trailing: {
            // An item that removes itself says so, and when (QA3-07).
            if let expiry = ClipboardFormat.expiry(of: item, now: now) {
                MonoStatusPill(verbatim: expiry, symbol: "timer")
                    .fixedSize()
                    .help(ClipboardFormat.expiryExplanation(of: item, now: now) ?? "")
            }
            // The cursor of the list, said by something else than a shade
            // of grey: the Return cap, in a place every row reserves, and
            // the selection outline (QA-D4).
            ShortcutBadge(["↩"])
                .opacity(isSelected ? 1 : 0)
                .accessibilityHidden(true)
        }
        .overlay(
            MonoRadius.shape(metrics.rowRadius)
                .strokeBorder(theme.selectionStroke, lineWidth: MonoStroke.selection)
                .opacity(isSelected ? 1 : 0)
                .allowsHitTesting(false)
        )
        .truncationMode(item.kind == .link || item.kind == .file ? .middle : .tail)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: ClipboardFormat.accessibilityLabel(of: item, now: now)))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// The leading square of a row: thumbnail, swatch, file icon or kind symbol,
/// all in the row's leading column.
struct ClipboardGlyphView: View {
    let item: ClipboardItem
    let thumbnails: ClipboardThumbnailCache
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoMetrics) private var metrics

    var body: some View {
        let side = MonoRowIcon.side(for: metrics)
        let shape = MonoRadius.shape(MonoRadius.sm + 1)
        Group {
            switch item.kind {
            case .color:
                if let color = ClipboardFormat.color(hex: item.detail) {
                    shape.fill(color).overlay(shape.strokeBorder(theme.hairline, lineWidth: 1))
                } else {
                    MonoRowIcon(item.kind.symbolName)
                }
            case .image:
                ClipboardThumbnailView(item: item, thumbnails: thumbnails, side: side)
            case .file:
                Image(nsImage: thumbnails.typeIcon(forPath: ClipboardFormat.firstFileName(of: item)))
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            case .text, .link:
                MonoRowIcon(item.kind.symbolName)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

private struct ClipboardThumbnailView: View {
    let item: ClipboardItem
    let thumbnails: ClipboardThumbnailCache
    let side: CGFloat
    @ViewState private var image: NSImage?

    var body: some View {
        // The placeholder has the size of the thumbnail: nothing jumps when
        // the image arrives.
        MonoArtwork(
            nsImage: image ?? thumbnails.cached(item.id), size: side, radius: MonoRadius.sm + 1,
            placeholderSymbol: "photo"
        )
        .task(id: item.id) { image = await thumbnails.thumbnail(for: item) }
    }
}

// MARK: - Formatting

/// Text shown in a row. Pure functions, unit-tested.
public enum ClipboardFormat {
    public static func title(of item: ClipboardItem) -> String {
        switch item.kind {
        case .image: String(localized: "Image")
        case .text, .link, .file, .color: item.preview
        }
    }

    /// Kind-specific facts, then the source application, then the age.
    public static func subtitle(of item: ClipboardItem, now: Date) -> String {
        var parts: [String] = []
        switch item.kind {
        case .text:
            break
        case .link:
            if let host = item.detail { parts.append(host) }
        case .image:
            if let width = item.pixelWidth, let height = item.pixelHeight { parts.append("\(width) × \(height)") }
            parts.append(byteCount(item.byteCount))
        case .file:
            if item.fileCount > 1 { parts.append(String(localized: "\(item.fileCount) files")) }
            if let folder = item.detail, !folder.isEmpty { parts.append(abbreviatingHome(folder)) }
        case .color:
            if let hex = item.detail { parts.append(hex) }
        }
        if let source = item.sourceName { parts.append(source) }
        parts.append(relativeTime(from: item.usedAt, to: now))
        return parts.joined(separator: " · ")
    }

    public static func accessibilityLabel(of item: ClipboardItem, now: Date) -> String {
        let kind = Bundle.main.localizedString(forKey: item.kind.title, value: nil, table: nil)
        var label = item.kind == .image ? kind : "\(kind): \(item.preview)"
        label += ". " + subtitle(of: item, now: now).replacingOccurrences(of: " · ", with: ", ")
        if item.isFavourite { label += ". " + String(localized: "Favourite") }
        if let expiry = expiryExplanation(of: item, now: now) { label += ". " + expiry }
        return label
    }

    /// "4 min": how long an item that removes itself has left, for the mark
    /// on its row. `nil` for an item that stays.
    public static func expiry(of item: ClipboardItem, now: Date) -> String? {
        guard let expiresAt = item.expiresAt else { return nil }
        let remaining = expiresAt.timeIntervalSince(now)
        if remaining < 60 { return String(localized: "< 1 min") }
        let minutes = Int((remaining / 60).rounded(.up))
        if minutes < 60 { return String(localized: "\(minutes) min") }
        return String(localized: "\(Int((remaining / 3600).rounded(.up))) h")
    }

    /// The same, as a sentence for VoiceOver and the tooltip.
    public static func expiryExplanation(of item: ClipboardItem, now: Date) -> String? {
        guard let expiresAt = item.expiresAt else { return nil }
        let remaining = expiresAt.timeIntervalSince(now)
        if remaining < 60 { return String(localized: "Disappears in less than a minute") }
        let minutes = Int((remaining / 60).rounded(.up))
        if minutes < 60 { return String(localized: "Disappears in \(minutes) min") }
        return String(localized: "Disappears in \(Int((remaining / 3600).rounded(.up))) h")
    }

    public static func relativeTime(from date: Date, to now: Date) -> String {
        let elapsed = now.timeIntervalSince(date)
        if elapsed < 60 { return String(localized: "Just now") }
        let formatter = RelativeDateTimeFormatter()
        // Short, and still a phrase in every language: the abbreviated
        // style reads "-2 min" in French.
        formatter.unitsStyle = .short
        formatter.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        return formatter.localizedString(for: date, relativeTo: now)
    }

    public static func byteCount(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    static func abbreviatingHome(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }

    static func firstFileName(of item: ClipboardItem) -> String {
        item.preview.components(separatedBy: ", ").first ?? item.preview
    }

    /// Parses `#RRGGBB` or `#RRGGBBAA`.
    public static func color(hex: String?) -> Color? {
        guard let hex, hex.hasPrefix("#"), hex.count == 7 || hex.count == 9,
              let value = UInt64(hex.dropFirst(), radix: 16)
        else { return nil }
        let hasAlpha = hex.count == 9
        let red = Double((value >> (hasAlpha ? 24 : 16)) & 0xFF) / 255
        let green = Double((value >> (hasAlpha ? 16 : 8)) & 0xFF) / 255
        let blue = Double((value >> (hasAlpha ? 8 : 0)) & 0xFF) / 255
        let alpha = hasAlpha ? Double(value & 0xFF) / 255 : 1
        return Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}

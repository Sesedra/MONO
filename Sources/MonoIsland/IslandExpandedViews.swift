// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoCore
import MonoDesignSystem
import SwiftUI

// The open Island: a header (time, date, pin, settings) above the widgets.
// The widget area is the same view in the Island and in the menu bar popover.
// Everything here is drawn with the design system's components, in the
// `.island` surface context and at the Island's density.

struct IslandExpandedView: View {
    let model: IslandModel
    let placement: IslandPlacement
    /// The open surface's size. The content is laid out at this size from
    /// its first frame and keeps it while the shape opens and closes around
    /// it: it is revealed and hidden, never resized.
    let size: CGSize
    /// False until the view is on screen: the content then arrives staged.
    @ViewState private var isRevealed = false

    var body: some View {
        let _ = MonoProbe.hit("body.IslandExpandedView")
        let width = max(0, size.width - 2 * IslandLayout.expandedHorizontalPadding)
        // Leaving: everything goes at once, before the shape closes.
        let isLeaving = model.state == .dismissing
        let isBeside = IslandLayout.headerSitsBesideHousing(placement)
        VStack(alignment: .leading, spacing: IslandLayout.expandedHeaderSpacing) {
            IslandHeaderView(
                isPinned: model.isPinned,
                housingWidth: isBeside ? placement.anchor.width : nil,
                onSetPinned: { model.onSetPinned?($0) },
                onOpenSettings: { model.onOpenSettings?() }
            )
            .frame(height: isBeside ? placement.anchor.height : IslandLayout.expandedHeaderHeight)
            .monoStagger(index: 0, isVisible: isRevealed, from: .top, distance: IslandStaging.distance)

            IslandWidgetBoard(
                widgets: model.widgets,
                density: model.density,
                width: width,
                isPinned: model.isPinned,
                isRevealed: isRevealed,
                pager: model.splitsIntoPages ? model.pager : nil,
                detail: Binding(
                    get: { model.detailWidgetID },
                    set: { model.onSelectDetail?($0) }
                )
            )
        }
        .padding(.horizontal, IslandLayout.expandedHorizontalPadding)
        // In notch mode everything starts below the housing: no control is
        // ever placed behind it.
        // Beside the housing, the header leaves its width empty.
        .padding(.top, isBeside ? 0 : IslandLayout.expandedTopInset(for: placement) + IslandLayout.expandedTopPadding)
        .padding(.bottom, IslandLayout.expandedBottomPadding)
        .frame(width: size.width, height: size.height, alignment: .top)
        .fixedSize()
        .opacity(isLeaving ? 0 : 1)
        .onAppear {
            isRevealed = true
            model.onOpenContentAppeared?()
        }
    }
}

/// How the open content arrives: the header first, then each tile, a few
/// points down from the top edge they come out of.
enum IslandStaging {
    static let distance: CGFloat = 5
}

struct IslandHeaderView: View {
    let isPinned: Bool
    /// Set when the header stands on both sides of the camera housing.
    var housingWidth: CGFloat?
    var onSetPinned: ((Bool) -> Void)?
    var onOpenSettings: (() -> Void)?

    var body: some View {
        let _ = MonoProbe.hit("body.IslandHeaderView")
        HStack(alignment: .center, spacing: MonoSpacing.sm) {
            TimelineView(.everyMinute) { context in
                HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.snug) {
                    Text(context.date, format: .dateTime.hour().minute())
                        .monoText(housingWidth == nil ? .metricLarge : .metricMedium)
                        .fixedSize()
                    Text(context.date, format: housingWidth == nil
                        ? .dateTime.weekday(.wide).day().month(.wide) : .dateTime.weekday(.abbreviated).day())
                        .monoText(housingWidth == nil ? .body : .caption, .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .accessibilityElement(children: .combine)
            }
            .frame(maxWidth: housingWidth == nil ? nil : .infinity, alignment: .leading)
            if let housingWidth {
                Color.clear.frame(width: housingWidth)
            } else {
                Spacer(minLength: MonoSpacing.sm)
            }
            HStack(spacing: MonoSpacing.sm) {
            if let onSetPinned {
                // Pinned is the inverted disc with the filled pin: a shape
                // and a fill change, not a shade.
                MonoIconButton(
                    symbol: "pin",
                    label: isPinned ? "Unpin the Island" : "Keep the Island open",
                    variant: isPinned ? .prominent : .filled,
                    isActive: isPinned
                ) { onSetPinned(!isPinned) }
                    .monoAnimation(.selection, value: isPinned)
            }
            if let onOpenSettings {
                MonoIconButton(
                    symbol: "gearshape", label: "Open MONO Control", variant: .filled, action: onOpenSettings
                )
            }
            }
            .frame(maxWidth: housingWidth == nil ? nil : .infinity, alignment: .trailing)
        }
    }
}

// MARK: - Widget area

/// The widgets, laid out by `IslandComposer`, or the detail of one of them.
/// Its height is exactly `IslandLayout.boardHeight`, which is how the Island
/// knows how tall to be before anything is drawn.
struct IslandWidgetBoard: View {
    let widgets: [any IslandWidget]
    let density: IslandDensity
    let width: CGFloat
    let isPinned: Bool
    /// False before the open content is on screen: the tiles are staged in.
    var isRevealed = true
    /// Set when the widgets may be split into pages (the open Island).
    var pager: IslandPager?
    @Binding var detail: IslandWidgetID?
    /// Rows laid out so far, and those of them already shown. One more per
    /// frame: laying out every tile at once took 20 ms of the first frame,
    /// just when the Island starts to move. Their places are kept meanwhile.
    /// None in the first frame, which has the surface to build: with a row in
    /// it, it was half as heavy again.
    @ViewState private var mountedRows = 0
    @ViewState private var shownRows = 0
    /// The row laid out first: the first one, or the first of the page one
    /// comes back to.
    @ViewState private var leadingRow = 0
    static let framePause: Duration = .milliseconds(9)
    /// After this a board replaced by a detail has left the screen.
    static let departure: Duration = .milliseconds(600)

    private var tilePadding: CGFloat { MonoMetrics(density.mono).tilePadding }

    /// Below this width two tiles side by side would truncate their text:
    /// every widget then takes a row of its own (the menu bar popover).
    static let singleColumnWidth: CGFloat = 340

    /// The widgets as the composer sees them at a given width.
    static func items(
        for widgets: [any IslandWidget], density: IslandDensity, width: CGFloat
    ) -> [IslandComposer.Item] {
        widgets.map {
            IslandComposer.Item(
                id: $0.id, span: width < singleColumnWidth ? .full : $0.span,
                height: $0.expandedHeight(for: density), unfolded: $0.unfoldedHeight
            )
        }
    }

    var body: some View {
        let _ = MonoProbe.hit("body.IslandWidgetBoard")
        let items = Self.items(for: widgets, density: density, width: width)
        let detailed = detailedWidget
        let pages = IslandLayout.pages(items: items, density: density, inPages: pager != nil)
        let rowCount = pages.reduce(0) { $0 + $1.count }
        // Read only when the pages differ in height: turning a page then
        // evaluates the board, and otherwise nothing.
        let page = items.contains { $0.unfolded > 0 } ? pager?.page ?? 0 : 0
        let height = IslandLayout.boardHeight(
            items: items, density: density, showsDetail: detailed != nil, inPages: pager != nil, page: page
        )
        ZStack(alignment: .top) {
            if let detailed {
                IslandWidgetDetailView(
                    widget: detailed.widget, content: detailed.view, density: density,
                    onBack: { detail = nil }
                )
                .transition(.monoContentSwap)
            } else if widgets.isEmpty {
                MonoTile(height: IslandLayout.emptyBoardHeight, alignment: .leading) {
                    MonoStateView(
                        .empty, title: "No widget is enabled", message: "Choose them in MONO Control.",
                        symbol: "square.grid.2x2"
                    )
                }
                .monoStagger(index: 1, isVisible: isRevealed, from: .top, distance: IslandStaging.distance)
                .transition(.monoContentSwap)
            } else {
                Group {
                    if let pager, pages.count > 1 {
                        paged(pages, of: rowCount, height: height, pager: pager)
                    } else {
                        rows(pages.first ?? [], of: rowCount)
                    }
                }
                .transition(.monoContentSwap)
            }
        }
        .frame(
            width: width,
            height: height,
            alignment: .top
        )
        .monoAnimation(.content, value: detailed?.widget.id)
        // Around both: a board that is on its way out and called back is the
        // same one, and must still get its rows.
        .task(id: detailed == nil ? rowCount : 0) {
            if detailed == nil { await mount(rowCount) } else { await unmount(pages.map(\.count)) }
        }
        .monoDensity(density.mono)
    }

    private var detailedWidget: (widget: any IslandWidget, view: AnyView)? {
        guard let detail,
              let widget = widgets.first(where: { $0.id == detail }),
              widget.availability.isAvailable,
              let view = widget.makeDetailView(context: context(width: width - 2 * tilePadding))
        else { return nil }
        return (widget, view)
    }

    /// The pages side by side, one board apart, above their dots. The
    /// Island's own shape hides the ones that are not on screen. They are
    /// laid out like the rest, a row per frame, the first page first: a swipe
    /// has nothing left to build.
    private func paged(_ pages: [[[IslandComposer.Item]]], of rowCount: Int, height boardHeight: CGFloat, pager: IslandPager) -> some View {
        let gap = 2 * IslandLayout.expandedHorizontalPadding
        let firstRows = pages.indices.map { page in pages[..<page].reduce(0) { $0 + $1.count } }
        let spacing = IslandLayout.rowSpacing(for: density)
        let height = pages.map { IslandComposer.height(of: $0, spacing: spacing) }.max() ?? 0
        return VStack(spacing: 0) {
            IslandPageStrip(pager: pager, stride: width + gap) {
                HStack(alignment: .top, spacing: gap) {
                    ForEach(pages.indices, id: \.self) { page in
                        rows(pages[page], startingAt: firstRows[page], of: rowCount)
                            .modifier(IslandPagePresence(pager: pager, index: page))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(width: width, height: height)
            // A taller page goes on below while it leaves; the dots stay in place.
            .frame(height: boardHeight - IslandLayout.pageDotsSpacing - IslandLayout.pageDotsHeight, alignment: .top)
            Spacer(minLength: IslandLayout.pageDotsSpacing)
            IslandPageDots(pager: pager)
                .monoStagger(index: 1, isVisible: isRevealed, from: .top, distance: IslandStaging.distance)
        }
    }

    /// The board comes back from a detail as it opens, a row per frame: every
    /// row at once was the longest block of the Island, some 60 ms. The rows
    /// fade in with the board, so they are not staged a second time.
    private func unmount(_ pages: [Int]) async {
        do { try await Task.sleep(for: Self.departure) } catch { return }
        leadingRow = pages.prefix(pager?.page ?? 0).reduce(0, +)
        mountedRows = 0
    }

    private func isMounted(_ row: Int, of total: Int) -> Bool {
        // Those before the leading row come last.
        row >= leadingRow ? row < leadingRow + mountedRows : row < leadingRow + mountedRows - total
    }

    private func mount(_ count: Int) async {
        while mountedRows < count || shownRows < count {
            shownRows = max(shownRows, mountedRows)
            mountedRows = min(mountedRows + 1, count)
            do { try await Task.sleep(for: Self.framePause) } catch { return }
        }
    }

    /// `first` is the place of the first of these rows among all the pages'.
    private func rows(_ rows: [[IslandComposer.Item]], startingAt first: Int = 0, of total: Int) -> some View {
        let spacing = IslandLayout.rowSpacing(for: density)
        // Position in reading order, for the staged arrival.
        let order = Dictionary(
            uniqueKeysWithValues: rows.flatMap { $0 }.enumerated().map { ($0.element.id, $0.offset) }
        )
        return VStack(spacing: spacing) {
            ForEach(Array(rows.enumerated()), id: \.offset) { indexOnPage, row in
                let rowIndex = first + indexOnPage
                let height = row.map(\.height).max() ?? 0
                HStack(spacing: spacing) {
                    ForEach(isMounted(rowIndex, of: total) ? row : [], id: \.id) { item in
                        if let widget = widgets.first(where: { $0.id == item.id }) {
                            // A half left alone takes the row.
                            let tileWidth = row.count == 1 ? width : (width - spacing) / 2
                            IslandWidgetTile(
                                widget: widget,
                                context: context(width: tileWidth - 2 * tilePadding),
                                height: height,
                                onShowDetail: { detail = widget.id }
                            )
                            .equatable()
                            .frame(width: tileWidth)
                            .monoStagger(
                                index: 1 + (order[item.id] ?? 0), isVisible: isRevealed && rowIndex < shownRows,
                                from: .top, distance: IslandStaging.distance
                            )
                        }
                    }
                }
                .frame(width: width, height: height)
            }
        }
    }

    private func context(width: CGFloat) -> IslandWidgetContext {
        IslandWidgetContext(density: density, width: max(0, width), isPinned: isPinned)
    }
}

/// One widget in the open Island. The tile draws the chrome and every state
/// other than `available`, so all widgets look and fail alike.
///
/// A widget with a detail view gets a tile that is a button, with every
/// interaction state and a chevron that says so. (Such a tile should not
/// carry controls of its own: a widget offers either a detail or inline
/// controls. Extra commands belong in `actions`, shown in the detail's bar.)
///
/// Compared by what it draws, not by its action (always "show the detail of
/// this widget"): laying the rows out one per frame evaluated every tile
/// already there again, up to seven times in one opening.
struct IslandWidgetTile: View, @MainActor Equatable {
    static func == (old: IslandWidgetTile, new: IslandWidgetTile) -> Bool {
        old.widget === new.widget && old.context == new.context && old.height == new.height
    }

    /// Room the disclosure chevron takes from the widget's content.
    static let disclosureWidth: CGFloat = MonoIconScale.micro.box + MonoSpacing.tight

    let widget: any IslandWidget
    let context: IslandWidgetContext
    let height: CGFloat
    let onShowDetail: () -> Void
    @Environment(\.monoTheme) private var theme

    var body: some View {
        let _ = MonoProbe.hit("body.IslandWidgetTile.\(widget.id.rawValue)")
        let availability = widget.availability
        let hasDetail = availability.isAvailable && widget.makeDetailView(context: context) != nil
        if availability.isAvailable, widget.drawsOwnTile {
            widget.makeExpandedView(context: context).frame(height: height)
        } else if hasDetail {
            let narrowed = IslandWidgetContext(
                density: context.density, width: max(0, context.width - Self.disclosureWidth),
                isPinned: context.isPinned
            )
            Group {
                if let hue = widget.hue {
                    // The drawing takes the whole width; pointing at the tile
                    // and its hint say that it opens.
                    MonoExpressiveTile(hue, radius: IslandExpressiveTile.radius, clipsContent: false, fill: widget.tileFill, action: onShowDetail) {
                        widget.makeExpandedView(context: context)
                    }
                    .frame(height: height)
                } else {
                    MonoTile(height: height, alignment: .leading, action: onShowDetail) {
                        HStack(spacing: MonoSpacing.tight) {
                            widget.makeExpandedView(context: narrowed)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            MonoIcon("chevron.right", scale: .micro)
                                .foregroundStyle(theme.textTertiary)
                        }
                    }
                }
            }
            .help("Show details")
            // As for a tile without a detail: a group named after the widget,
            // whose content is read as the widget describes it, with the
            // detail as a named action.
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(LocalizedStringKey(widget.title)))
            // The group is what VoiceOver lands on first: it says it is a
            // button and opens the detail like the tile inside it (QA-D2).
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(Text("Show details"))
            .accessibilityAction(.default, onShowDetail)
            .accessibilityAction(named: Text("Show details"), onShowDetail)
        } else {
            Group {
                if availability.isAvailable, let hue = widget.hue {
                    MonoExpressiveTile(hue, radius: IslandExpressiveTile.radius, clipsContent: false, fill: widget.tileFill) {
                        widget.makeExpandedView(context: context)
                    }
                    .frame(height: height)
                } else {
                    MonoTile(height: height, alignment: .leading) {
                        if availability.isAvailable {
                            widget.makeExpandedView(context: context)
                        } else {
                            IslandWidgetStateView(widget: widget, availability: availability)
                        }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(LocalizedStringKey(widget.title)))
        }
    }
}

/// How every widget shows that it has nothing to show, and why: the design
/// system's state view, with the widget's name as its title.
struct IslandWidgetStateView: View {
    let widget: any IslandWidget
    let availability: IslandWidgetAvailability

    var body: some View {
        let title = LocalizedStringKey(widget.title)
        switch availability {
        case .available:
            EmptyView()
        case .loading:
            MonoStateView(.loading, title: title, message: "Loading…")
        case .empty(let message):
            // Working, with nothing to show: the widget keeps its own glyph.
            MonoStateView(.empty, title: title, message: LocalizedStringKey(message), symbol: widget.symbolName)
        case .unavailable(let message):
            MonoStateView(.unavailable, title: title, message: LocalizedStringKey(message))
        case .error(let message):
            MonoStateView(.error, title: title, message: LocalizedStringKey(message))
        case .locked(let message):
            if let unlock = widget.unlockAction {
                MonoStateView(
                    .locked, title: title, message: LocalizedStringKey(message),
                    actionTitle: LocalizedStringKey(unlock.title), actionSymbol: unlock.symbolName,
                    isActionEnabled: unlock.isEnabled, action: unlock.perform
                )
            } else {
                MonoStateView(.locked, title: title, message: LocalizedStringKey(message))
            }
        }
    }
}

/// A widget's detail, in place of the tiles: a bar to go back (and the
/// widget's actions), then the widget's own view in a fixed-height area.
struct IslandWidgetDetailView: View {
    let widget: any IslandWidget
    let content: AnyView
    let density: IslandDensity
    let onBack: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: IslandLayout.detailBarSpacing) {
            HStack(spacing: MonoSpacing.tight) {
                Button(action: onBack) {
                    HStack(spacing: MonoSpacing.xs) {
                        MonoIcon("chevron.left", scale: .micro)
                        MonoIcon(widget.symbolName, scale: .small)
                        Text(LocalizedStringKey(widget.title))
                            .monoTextStyle(.captionEmphasised)
                            .padding(.leading, 1)
                    }
                    .monoTextColor(.secondary)
                    .padding(.leading, MonoSpacing.tight)
                    .padding(.trailing, MonoSpacing.snug)
                    .frame(height: IslandLayout.detailBarHeight)
                }
                .buttonStyle(.monoPressable(radius: IslandLayout.detailBarHeight / 2, role: .subtle))
                .help("Back to all widgets")
                .accessibilityLabel("Back to all widgets")

                Spacer(minLength: 0)

                ForEach(widget.actions) { action in
                    MonoIconButton(
                        symbol: action.symbolName, label: LocalizedStringKey(action.title),
                        size: .small, variant: .filled, action: action.perform
                    )
                    .disabled(!action.isEnabled)
                }
            }
            .frame(height: IslandLayout.detailBarHeight)

            MonoTile(height: IslandLayout.detailHeight(for: density), alignment: .topLeading) {
                content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .clipShape(MonoRadius.shape(MonoMetrics(density.mono).tileRadius))
        }
    }
}

/// One line of a widget's detail view: what it is, and its value.
public struct IslandDetailRow<Value: View>: View {
    private let title: LocalizedStringKey
    private let value: Value

    public init(_ title: LocalizedStringKey, @ViewBuilder value: () -> Value) {
        self.title = title
        self.value = value()
    }

    public var body: some View {
        HStack(spacing: MonoSpacing.sm) {
            Text(title)
                .monoText(.caption, .secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: MonoSpacing.sm)
            value
                .monoText(.callout)
                .lineLimit(1)
                .fixedSize()
        }
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Renders

/// One part of a widget on its own, drawn exactly as the Island draws it,
/// for off-screen renders and tools.
public struct IslandWidgetPreview: View {
    public enum Part: Sendable {
        /// The tile of the open Island, in any availability state.
        case tile
        /// The detail that replaces the tiles, with its bar.
        case detail
    }

    private let widget: any IslandWidget
    private let part: Part
    private let width: CGFloat
    private let density: IslandDensity

    /// `width` is the outer width of the tile or the detail.
    public init(widget: any IslandWidget, part: Part = .tile, width: CGFloat, density: IslandDensity = .regular) {
        self.widget = widget
        self.part = part
        self.width = width
        self.density = density
    }

    public var body: some View {
        let padding = MonoMetrics(density.mono).tilePadding
        Group {
            switch part {
            case .tile:
                IslandWidgetTile(
                    widget: widget,
                    context: IslandWidgetContext(density: density, width: max(0, width - 2 * padding)),
                    height: widget.expandedHeight(for: density),
                    onShowDetail: {}
                )
                .frame(width: width)
            case .detail:
                let context = IslandWidgetContext(density: density, width: max(0, width - 2 * padding))
                if let view = widget.makeDetailView(context: context) {
                    IslandWidgetDetailView(widget: widget, content: view, density: density, onBack: {})
                        .frame(width: width)
                }
            }
        }
        .monoDensity(density.mono)
        .monoSurfaceContext(.island)
    }
}

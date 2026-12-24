// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

// Surfaces: the tile that holds widget content, the uniform states a widget
// can be in, sections, separators and inline notices.

// MARK: - Surface levels

/// How far a region stands out from the canvas. Levels are fills of the
/// label colour, not materials, so they need no blur and stay legible with
/// Reduce Transparency.
public enum MonoSurfaceLevel: Sendable {
    /// The canvas itself: no fill.
    case base
    /// A tile or a grouped region.
    case raised
    /// A well: a track, a field, the inside of an image placeholder.
    case sunken
}

public extension MonoTheme {
    func surface(_ level: MonoSurfaceLevel) -> Color {
        switch level {
        case .base: .clear
        case .raised: surfaceRaised
        case .sunken: surfaceSunken
        }
    }
}

private struct MonoSurfaceLevelModifier<S: InsettableShape>: ViewModifier {
    @Environment(\.monoTheme) private var theme
    @Environment(\.displayScale) private var displayScale
    let level: MonoSurfaceLevel
    let shape: S

    func body(content: Content) -> some View {
        content
            .background(theme.surface(level), in: shape)
            .overlay(
                shape
                    .strokeBorder(theme.hairline, lineWidth: MonoStroke.hairline(scale: displayScale))
                    .opacity(level == .raised ? 1 : 0)
                    .allowsHitTesting(false)
            )
    }
}

public extension View {
    /// Draws the view on a surface level of the current context, with the
    /// hairline that defines the edge of a raised surface.
    func monoSurfaceLevel(_ level: MonoSurfaceLevel, in shape: some InsettableShape) -> some View {
        modifier(MonoSurfaceLevelModifier(level: level, shape: shape))
    }

    func monoSurfaceLevel(_ level: MonoSurfaceLevel, radius: CGFloat = MonoRadius.md) -> some View {
        monoSurfaceLevel(level, in: MonoRadius.shape(radius))
    }
}

// MARK: - Tile

/// The container of widget content: on the Island, in the quick panel, in a
/// settings pane. Padding and radius follow the density. With an `action` the
/// tile is a button with every interaction state; without one it is a quiet
/// surface. Do not put a tile inside a tile.
///
/// `height` fixes the outer height, for a host that sizes its window from the
/// heights of its tiles (the Island). The content is then placed in that
/// height with the horizontal padding only, so a short tile is not eaten by
/// its own vertical padding.
public struct MonoTile<Content: View>: View {
    let isSelected: Bool
    let minHeight: CGFloat?
    let height: CGFloat?
    let alignment: Alignment
    let action: (() -> Void)?
    let content: Content
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoMetrics) private var metrics

    public init(
        isSelected: Bool = false,
        minHeight: CGFloat? = nil,
        height: CGFloat? = nil,
        alignment: Alignment = .topLeading,
        action: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.isSelected = isSelected
        self.minHeight = minHeight
        self.height = height
        self.alignment = alignment
        self.action = action
        self.content = content()
    }

    public var body: some View {
        let shape = MonoRadius.shape(metrics.tileRadius)
        if let action {
            Button(action: action) { padded }
                .buttonStyle(MonoTileButtonStyle(isSelected: isSelected, radius: metrics.tileRadius))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
        } else {
            padded
                .background(isSelected ? theme.fillSelected : theme.surfaceRaised, in: shape)
                .overlay(MonoTileEdge(shape: shape, isSelected: isSelected))
        }
    }

    @ViewBuilder
    private var padded: some View {
        if let height {
            content
                .padding(.horizontal, metrics.tilePadding)
                .frame(maxWidth: .infinity, alignment: alignment)
                .frame(height: height, alignment: alignment)
        } else {
            content
                .padding(metrics.tilePadding)
                .frame(maxWidth: .infinity, minHeight: minHeight, alignment: alignment)
        }
    }
}

/// The edge of a tile: a hairline at rest, the selection outline when selected.
private struct MonoTileEdge<S: InsettableShape>: View {
    let shape: S
    let isSelected: Bool
    @Environment(\.monoTheme) private var theme
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        shape
            .strokeBorder(
                isSelected ? theme.selectionStroke : theme.hairline,
                lineWidth: isSelected ? MonoStroke.selection : MonoStroke.hairline(scale: displayScale)
            )
            .allowsHitTesting(false)
    }
}

private struct MonoTileButtonStyle: ButtonStyle {
    let isSelected: Bool
    let radius: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        TileBody(configuration: configuration, isSelected: isSelected, shape: MonoRadius.shape(radius))
    }

    private struct TileBody: View {
        let configuration: ButtonStyle.Configuration
        let isSelected: Bool
        let shape: RoundedRectangle
        @Environment(\.monoTheme) private var theme

        var body: some View {
            MonoInteractionReader(isPressed: configuration.isPressed, isSelected: isSelected) { state in
                configuration.label
                    .monoPressableFill(
                        theme.fill(.raised, state), state, in: shape, pressScale: MonoPressScale.surface
                    ) {
                        MonoTileEdge(shape: shape, isSelected: isSelected)
                    }
                    .monoInteractiveChrome(state, in: shape)
            }
        }
    }
}

// MARK: - Widget states

/// The states every widget shares besides "showing its content".
public enum MonoStateKind: Sendable {
    /// Working, nothing to show: no event today, nothing copied yet.
    case empty
    /// Needs a permission or a setting. Offers the one action that unlocks it.
    case locked
    /// Waiting for a first value.
    case loading
    /// Cannot work here: no battery on this Mac, no player running.
    case unavailable
    /// Failed. Says what failed and offers a retry when one makes sense.
    case error

    var defaultSymbol: String {
        switch self {
        case .empty: "tray"
        case .locked: "lock.fill"
        case .loading: "ellipsis"
        case .unavailable: "slash.circle"
        case .error: MonoTone.critical.symbol
        }
    }
}

public enum MonoStateLayout: Sendable {
    /// Mark, text and action on one line. For tiles that are wider than tall.
    case row
    /// Centred column. For square tiles and panels.
    case stacked
}

/// One of the uniform states of a widget, sized to sit in a `MonoTile`.
/// Every widget uses this view for these states, so "locked" or "unavailable"
/// looks and reads the same everywhere.
public struct MonoStateView: View {
    let kind: MonoStateKind
    let title: LocalizedStringKey
    let message: Text?
    let symbol: String?
    let layout: MonoStateLayout
    let actionTitle: LocalizedStringKey?
    let actionSymbol: String?
    let isActionEnabled: Bool
    let action: (() -> Void)?
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoMetrics) private var metrics

    /// - Parameters:
    ///   - actionSymbol: the glyph of the action. In a row too narrow for the
    ///     labelled button (half of the Island) the action becomes a round
    ///     button with this glyph, and the mark steps aside for the text.
    ///   - isActionEnabled: false draws the action disabled.
    public init(
        _ kind: MonoStateKind,
        title: LocalizedStringKey,
        message: LocalizedStringKey? = nil,
        symbol: String? = nil,
        layout: MonoStateLayout = .row,
        actionTitle: LocalizedStringKey? = nil,
        actionSymbol: String? = nil,
        isActionEnabled: Bool = true,
        action: (() -> Void)? = nil
    ) {
        self.kind = kind
        self.title = title
        self.message = message.map { Text($0) }
        self.symbol = symbol
        self.layout = layout
        self.actionTitle = actionTitle
        self.actionSymbol = actionSymbol
        self.isActionEnabled = isActionEnabled
        self.action = action
    }

    /// For a message that is not a localisation key, such as an error
    /// description coming from the system.
    public init(
        _ kind: MonoStateKind,
        title: LocalizedStringKey,
        detail: String,
        symbol: String? = nil,
        layout: MonoStateLayout = .row,
        actionTitle: LocalizedStringKey? = nil,
        actionSymbol: String? = nil,
        isActionEnabled: Bool = true,
        action: (() -> Void)? = nil
    ) {
        self.kind = kind
        self.title = title
        message = Text(verbatim: detail)
        self.symbol = symbol
        self.layout = layout
        self.actionTitle = actionTitle
        self.actionSymbol = actionSymbol
        self.isActionEnabled = isActionEnabled
        self.action = action
    }

    public var body: some View {
        Group {
            switch layout {
            case .row:
                if let actionTitle, let action, let actionSymbol {
                    // The labelled button when the row has room for it;
                    // otherwise the text keeps the room and the action is
                    // a round button that carries the same label for
                    // VoiceOver and the tooltip.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: metrics.itemSpacing + 2) {
                            mark(side: 28)
                            texts(alignment: .leading, wraps: false)
                            Spacer(minLength: MonoSpacing.sm)
                            actionButton
                        }
                        HStack(spacing: metrics.itemSpacing) {
                            texts(alignment: .leading, wraps: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            MonoIconButton(
                                symbol: actionSymbol, label: actionTitle, size: .regular,
                                variant: .prominent, action: action
                            )
                            .disabled(!isActionEnabled)
                        }
                    }
                } else {
                    HStack(spacing: metrics.itemSpacing + 2) {
                        mark(side: 28)
                        texts(alignment: .leading, wraps: true)
                        Spacer(minLength: 0)
                        actionButton
                    }
                }
            case .stacked:
                VStack(spacing: metrics.itemSpacing + 2) {
                    mark(side: 36)
                    texts(alignment: .center, wraps: true)
                    actionButton
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func mark(side: CGFloat) -> some View {
        ZStack {
            Circle().fill(theme.fillSubtle)
            if kind == .loading {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(side > 30 ? 1 : 0.8)
            } else {
                MonoIcon(symbol ?? kind.defaultSymbol, scale: side > 30 ? .medium : .regular)
                    .foregroundStyle(kind == .error ? theme.critical : theme.textSecondary)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }

    /// - Parameter wraps: false asks for the text on single lines at its
    ///   natural width, which is what `ViewThatFits` measures.
    private func texts(alignment: HorizontalAlignment, wraps: Bool) -> some View {
        VStack(alignment: alignment, spacing: MonoSpacing.xxs) {
            Text(title)
                .font(MonoFont.bodyEmphasised)
                .foregroundStyle(kind == .unavailable ? theme.textSecondary : theme.textPrimary)
                .lineLimit(1)
            if let message {
                if wraps {
                    message
                        .font(MonoFont.caption)
                        .foregroundStyle(theme.textSecondary)
                        .multilineTextAlignment(alignment == .center ? .center : .leading)
                        // A compact row is too short for a second line;
                        // the tooltip has the whole sentence.
                        .lineLimit(layout == .row ? (metrics.density == .compact ? 1 : 2) : 3)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(message)
                } else {
                    message
                        .font(MonoFont.caption)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var actionButton: some View {
        if let actionTitle, let action {
            Button(actionTitle, action: action)
                .buttonStyle(.mono(kind == .locked ? .primary : .secondary))
                .fixedSize()
                .disabled(!isActionEnabled)
        }
    }
}

// MARK: - Sections and separators

/// A line between rows or regions. One point by default; `hairline` draws a
/// single device pixel for the finest divisions.
public struct MonoSeparator: View {
    let axis: Axis
    let inset: CGFloat
    let isHairline: Bool
    @Environment(\.monoTheme) private var theme
    @Environment(\.displayScale) private var displayScale

    /// - Parameter inset: leading inset, to align the line with the text of
    ///   the rows it separates rather than with their icons.
    public init(_ axis: Axis = .horizontal, inset: CGFloat = 0, hairline: Bool = false) {
        self.axis = axis
        self.inset = inset
        isHairline = hairline
    }

    public var body: some View {
        let thickness = isHairline ? MonoStroke.hairline(scale: displayScale) : MonoStroke.separator
        Rectangle()
            .fill(theme.separator)
            .frame(
                width: axis == .vertical ? thickness : nil,
                height: axis == .horizontal ? thickness : nil
            )
            .padding(axis == .horizontal ? .leading : .top, inset)
            .accessibilityHidden(true)
    }
}

public enum MonoSectionHeaderStyle: Sendable {
    /// Small uppercase label. Panels, the Island, dense lists.
    case overline
    /// 13 semibold. Forms and settings panes.
    case title
}

/// The label above a group, with an optional trailing accessory (a count, a
/// "Clear" action).
public struct MonoSectionHeader<Trailing: View>: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey?
    let style: MonoSectionHeaderStyle
    let trailing: Trailing
    @Environment(\.monoTheme) private var theme

    public init(
        _ title: LocalizedStringKey,
        subtitle: LocalizedStringKey? = nil,
        style: MonoSectionHeaderStyle = .overline,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.style = style
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.sm) {
            VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                switch style {
                case .overline: Text(title).monoText(.overline, .secondary)
                case .title: Text(title).monoText(.headline)
                }
                if let subtitle {
                    Text(subtitle)
                        .monoText(.caption, .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: MonoSpacing.sm)
            trailing
        }
    }
}

public extension MonoSectionHeader where Trailing == EmptyView {
    init(
        _ title: LocalizedStringKey,
        subtitle: LocalizedStringKey? = nil,
        style: MonoSectionHeaderStyle = .overline
    ) {
        self.init(title, subtitle: subtitle, style: style) { EmptyView() }
    }
}

/// A header and a grouped region of rows, for panels that are not a system
/// `Form`. Put `MonoSeparator(inset:)` between the rows.
public struct MonoSection<Content: View>: View {
    let title: LocalizedStringKey?
    let style: MonoSectionHeaderStyle
    let content: Content
    @Environment(\.monoMetrics) private var metrics

    public init(
        _ title: LocalizedStringKey? = nil,
        style: MonoSectionHeaderStyle = .overline,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.style = style
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: metrics.itemSpacing) {
            if let title {
                MonoSectionHeader(title, style: style)
                    .padding(.horizontal, metrics.tilePadding)
            }
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .monoSurfaceLevel(.raised, radius: metrics.tileRadius)
        }
    }
}

// MARK: - Banner

public enum MonoBannerKind: Sendable {
    /// Something worth knowing. No chroma.
    case info
    /// Something that needs attention soon.
    case warning
    /// Something failed.
    case error

    var tone: MonoTone {
        switch self {
        case .info: .neutral
        case .warning: .caution
        case .error: .critical
        }
    }
}

/// An inline notice inside a pane or a panel: what happened, optionally why,
/// and at most one action. It states a fact about this surface; it is not a
/// notification and it does not move.
public struct MonoBanner: View {
    let kind: MonoBannerKind
    let title: LocalizedStringKey
    let message: Text?
    let actionTitle: LocalizedStringKey?
    let action: (() -> Void)?
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoMetrics) private var metrics

    public init(
        _ kind: MonoBannerKind,
        title: LocalizedStringKey,
        message: LocalizedStringKey? = nil,
        actionTitle: LocalizedStringKey? = nil,
        action: (() -> Void)? = nil
    ) {
        self.kind = kind
        self.title = title
        self.message = message.map { Text($0) }
        self.actionTitle = actionTitle
        self.action = action
    }

    /// For a message that is not a localisation key.
    public init(
        _ kind: MonoBannerKind,
        title: LocalizedStringKey,
        detail: String,
        actionTitle: LocalizedStringKey? = nil,
        action: (() -> Void)? = nil
    ) {
        self.kind = kind
        self.title = title
        message = Text(verbatim: detail)
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        let shape = MonoRadius.shape(metrics.tileRadius - 2)
        HStack(alignment: .top, spacing: MonoSpacing.snug) {
            MonoIcon(kind.tone.symbol, scale: .regular)
                .foregroundStyle(theme.color(kind.tone, neutral: theme.textSecondary))
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                Text(title).font(MonoFont.bodyEmphasised).foregroundStyle(theme.textPrimary)
                if let message {
                    message
                        .font(MonoFont.caption)
                        .foregroundStyle(theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: MonoSpacing.sm)
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(.mono(.secondary))
            }
        }
        .padding(.horizontal, metrics.tilePadding)
        .padding(.vertical, metrics.tilePadding - 2)
        .background(theme.wash(kind.tone), in: shape)
        .overlay(
            shape.strokeBorder(
                kind == .info ? theme.hairline : theme.color(kind.tone).opacity(0.35),
                lineWidth: 1
            )
        )
    }
}

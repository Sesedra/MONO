// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoDesignSystem
import SwiftUI
import UniformTypeIdentifiers

// The design system gallery: every token and every component, in every
// state, on both surface contexts. Standard pages render in dark and light;
// Island pages render once, on black.
//
//   swift run MonoSnapshots <folder> design
//
// Hover, pressed and focused are forced with `monoInteractionOverride`, since
// nothing points at an off-screen view. All data here is specimen data.

extension SnapshotScenes {
    static var design: [SnapshotScene] {
        var scenes: [SnapshotScene] = []
        func add(_ name: String, @ViewBuilder _ page: @escaping @MainActor (MonoSurfaceContext) -> some View) {
            scenes.append(SnapshotScene("design-\(name)") { page(.standard) })
            scenes.append(SnapshotScene("design-\(name)-island", schemes: [.dark], backdrop: .black) { page(.island) })
        }
        add("01-colour") { ColourPage(context: $0) }
        add("02-type") { TypePage(context: $0) }
        add("03-layout") { LayoutPage(context: $0) }
        add("04-controls") { ControlsPage(context: $0) }
        add("05-tiles") { TilesPage(context: $0) }
        add("06-gauges") { GaugesPage(context: $0) }
        add("07-media") { MediaPage(context: $0) }
        add("08-lists") { ListsPage(context: $0) }
        add("09-feedback") { FeedbackPage(context: $0) }
        add("10-density") { DensityPage(context: $0) }
        scenes.append(SnapshotScene("design-11-motion") { MotionPage() })
        scenes.append(SnapshotScene("design-12-composition-island", schemes: [.dark], backdrop: .black) {
            IslandComposition()
        })
        scenes.append(SnapshotScene("design-13-composition-panel") { PanelComposition() })
        // Iteration 03: palette, layouts, profiles, panels.
        add("14-palette") { PalettePage(context: $0) }
        add("15-palette-parts") { PaletteParts(context: $0) }
        add("16-layouts") { LayoutsPage(context: $0) }
        add("17-profiles") { ProfilesPage(context: $0) }
        add("18-panels") { PanelsPage(context: $0) }
        scenes.append(SnapshotScene("design-19-composition-command") { CommandComposition(variant: .results) })
        scenes.append(SnapshotScene("design-19-composition-command-empty") { CommandComposition(variant: .empty) })
        scenes.append(SnapshotScene("design-19-composition-command-noresult") { CommandComposition(variant: .noResults) })
        scenes.append(SnapshotScene("design-19-composition-command-calculator") { CommandComposition(variant: .calculator) })
        scenes.append(SnapshotScene("design-19-composition-command-actions") { CommandComposition(variant: .actions) })
        scenes.append(SnapshotScene("design-19-composition-command-confirm") { CommandComposition(variant: .confirm) })
        scenes.append(SnapshotScene("design-20-composition-windows-picker") { WindowsPickerComposition() })
        scenes.append(SnapshotScene("design-20-composition-windows-report") { ProfileReportComposition() })
        scenes.append(SnapshotScene("design-21-composition-history") { HistoryComposition() })
        return scenes
    }
}

// MARK: - Gallery scaffolding

private struct GalleryPage<Content: View>: View {
    let title: String
    let summary: String
    let context: MonoSurfaceContext
    var width: CGFloat = 960
    @ViewBuilder let content: Content

    var body: some View {
        GalleryCanvas(title: title, summary: summary, context: context, content: content)
            .frame(width: width, alignment: .leading)
            .monoSurfaceContext(context)
    }
}

private struct GalleryCanvas<Content: View>: View {
    let title: String
    let summary: String
    let context: MonoSurfaceContext
    let content: Content
    @Environment(\.monoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: MonoSpacing.xxl) {
            VStack(alignment: .leading, spacing: MonoSpacing.xs) {
                HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.sm) {
                    Text(verbatim: title).monoText(.title)
                    MonoTag(context == .island ? "Island context" : "Standard context")
                }
                Text(verbatim: summary).monoText(.callout, .secondary)
            }
            content
        }
        .padding(MonoSpacing.xxl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.background)
    }
}

private struct GallerySection<Content: View>: View {
    let title: String
    var note: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: MonoSpacing.md) {
            HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.sm) {
                Text(verbatim: title).monoText(.overline, .secondary)
                if let note {
                    Text(verbatim: note).monoText(.caption, .tertiary)
                }
            }
            MonoSeparator()
            content
        }
    }
}

/// A specimen with its name underneath.
private struct Specimen<Content: View>: View {
    let label: String
    var alignment: HorizontalAlignment = .leading
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: alignment, spacing: MonoSpacing.tight) {
            content
            Text(verbatim: label).monoText(.monoSmall, .secondary).lineLimit(1)
        }
    }
}

private enum GalleryState: String, CaseIterable, Identifiable {
    case rest, hover, pressed, focused, selected, disabled
    var id: String { rawValue }

    var override: MonoInteractionOverride {
        switch self {
        case .hover: .hovered
        case .pressed: [.hovered, .pressed]
        case .focused: .focused
        case .rest, .selected, .disabled: []
        }
    }

    static let withoutSelected: [GalleryState] = [.rest, .hover, .pressed, .focused, .disabled]
}

/// One component drawn once per interaction state, in labelled columns.
private struct StateGrid<Rows: View>: View {
    var states: [GalleryState] = GalleryState.withoutSelected
    var labelWidth: CGFloat = 132
    var columnWidth: CGFloat = 132
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: MonoSpacing.md) {
            HStack(spacing: 0) {
                Color.clear.frame(width: labelWidth, height: 1)
                ForEach(states) { state in
                    Text(verbatim: state.rawValue)
                        .monoText(.monoSmall, .secondary)
                        .frame(width: columnWidth, alignment: .leading)
                }
            }
            rows
        }
        .environment(\.galleryStates, states)
        .environment(\.galleryColumnWidth, columnWidth)
        .environment(\.galleryLabelWidth, labelWidth)
    }
}

private struct StateRow<Cell: View>: View {
    let label: String
    @ViewBuilder let cell: (GalleryState) -> Cell
    @Environment(\.galleryStates) private var states
    @Environment(\.galleryColumnWidth) private var columnWidth
    @Environment(\.galleryLabelWidth) private var labelWidth

    var body: some View {
        HStack(spacing: 0) {
            Text(verbatim: label)
                .monoText(.caption, .secondary)
                .frame(width: labelWidth, alignment: .leading)
            ForEach(states) { state in
                cell(state)
                    .monoInteractionOverride(state.override)
                    .disabled(state == .disabled)
                    .padding(.trailing, MonoSpacing.lg)
                    .frame(width: columnWidth, alignment: .leading)
            }
        }
    }
}

private struct GalleryStatesKey: EnvironmentKey {
    static let defaultValue: [GalleryState] = GalleryState.withoutSelected
}

private struct GalleryColumnWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = 132
}

private struct GalleryLabelWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = 132
}

private extension EnvironmentValues {
    var galleryStates: [GalleryState] {
        get { self[GalleryStatesKey.self] }
        set { self[GalleryStatesKey.self] = newValue }
    }

    var galleryColumnWidth: CGFloat {
        get { self[GalleryColumnWidthKey.self] }
        set { self[GalleryColumnWidthKey.self] = newValue }
    }

    var galleryLabelWidth: CGFloat {
        get { self[GalleryLabelWidthKey.self] }
        set { self[GalleryLabelWidthKey.self] = newValue }
    }
}

/// Specimen artwork drawn in code: MONO ships no image asset.
@MainActor
private enum SpecimenArt {
    static let cover: Image = make { rect in
        NSColor(red: 0.86, green: 0.42, blue: 0.24, alpha: 1).setFill()
        rect.fill()
        NSColor(red: 0.16, green: 0.20, blue: 0.34, alpha: 1).setFill()
        NSBezierPath(ovalIn: rect.insetBy(dx: 18, dy: 18).offsetBy(dx: 22, dy: -22)).fill()
        NSColor(red: 0.96, green: 0.86, blue: 0.62, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 16, y: 62, width: 34, height: 34)).fill()
    }

    static let photo: Image = make { rect in
        NSColor(red: 0.62, green: 0.74, blue: 0.82, alpha: 1).setFill()
        rect.fill()
        NSColor(red: 0.22, green: 0.36, blue: 0.30, alpha: 1).setFill()
        let hill = NSBezierPath()
        hill.move(to: NSPoint(x: 0, y: 0))
        hill.line(to: NSPoint(x: 0, y: 40))
        hill.curve(
            to: NSPoint(x: 120, y: 30),
            controlPoint1: NSPoint(x: 40, y: 80), controlPoint2: NSPoint(x: 80, y: 10)
        )
        hill.line(to: NSPoint(x: 120, y: 0))
        hill.close()
        hill.fill()
    }

    private static func make(_ draw: @escaping (NSRect) -> Void) -> Image {
        Image(nsImage: NSImage(size: NSSize(width: 120, height: 120), flipped: false) { rect in
            draw(rect)
            return true
        })
    }
}

// MARK: - 01 Colour

private struct ColourPage: View {
    let context: MonoSurfaceContext

    var body: some View {
        GalleryPage(
            title: "Colour",
            summary: "Monochrome roles resolved per surface context. Chroma appears only as a tone, next to a glyph or a word.",
            context: context
        ) {
            GallerySection(title: "Reference palette", note: "MonoPalette — never used directly in views") {
                HStack(spacing: MonoSpacing.lg) {
                    PaletteChip(name: "Void", hex: "#0A0A0A", color: MonoPalette.void)
                    PaletteChip(name: "Graphite", hex: "#1C1C1E", color: MonoPalette.graphite)
                    PaletteChip(name: "Slate", hex: "#48484A", color: MonoPalette.slate)
                    PaletteChip(name: "Silver", hex: "#A1A1AA", color: MonoPalette.silver)
                    PaletteChip(name: "Snow", hex: "#F5F5F7", color: MonoPalette.snow)
                }
            }
            ThemeRoles()
            ToneRoles()
        }
    }
}

private struct PaletteChip: View {
    let name: String
    let hex: String
    let color: Color
    @Environment(\.monoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: MonoSpacing.tight) {
            MonoRadius.shape(MonoRadius.md)
                .fill(color)
                .frame(width: 148, height: 56)
                .overlay(MonoRadius.shape(MonoRadius.md).strokeBorder(theme.textPrimary.opacity(0.2), lineWidth: 1))
            Text(verbatim: name).monoText(.bodyEmphasised)
            Text(verbatim: hex).monoText(.monoSmall, .secondary)
        }
    }
}

private struct ThemeRoles: View {
    @Environment(\.monoTheme) private var theme

    var body: some View {
        GallerySection(title: "Text", note: "theme.textPrimary / textSecondary / textTertiary") {
            HStack(alignment: .top, spacing: MonoSpacing.xxl) {
                Specimen(label: "textPrimary") {
                    Text(verbatim: "Glanceable status").font(MonoFont.title2).foregroundStyle(theme.textPrimary)
                }
                Specimen(label: "textSecondary") {
                    Text(verbatim: "Glanceable status").font(MonoFont.title2).foregroundStyle(theme.textSecondary)
                }
                Specimen(label: "textTertiary — decoration only") {
                    Text(verbatim: "Glanceable status").font(MonoFont.title2).foregroundStyle(theme.textTertiary)
                }
            }
        }
        GallerySection(title: "Fills and surfaces", note: "control fills, surface levels, lines") {
            HStack(alignment: .top, spacing: MonoSpacing.md) {
                RoleChip(name: "fillSubtle", color: theme.fillSubtle)
                RoleChip(name: "fillHover", color: theme.fillHover)
                RoleChip(name: "fillPressed", color: theme.fillPressed)
                RoleChip(name: "fillSelected", color: theme.fillSelected)
                RoleChip(name: "surfaceRaised", color: theme.surfaceRaised)
                RoleChip(name: "surfaceSunken", color: theme.surfaceSunken)
                RoleChip(name: "surfaceOpaque", color: theme.surfaceOpaque)
            }
            HStack(alignment: .top, spacing: MonoSpacing.md) {
                RoleChip(name: "surfaceRaisedHover", color: theme.surfaceRaisedHover)
                RoleChip(name: "surfaceRaisedPressed", color: theme.surfaceRaisedPressed)
                RoleChip(name: "fillSelectedHover", color: theme.fillSelectedHover)
                RoleChip(name: "surfaceLifted", color: theme.surfaceLifted)
                RoleChip(name: "background", color: theme.background)
            }
            HStack(alignment: .top, spacing: MonoSpacing.md) {
                RoleChip(name: "prominentFill", color: theme.prominentFill)
                RoleChip(name: "onProminentFill", color: theme.onProminentFill)
                RoleChip(name: "accent", color: theme.accent)
                RoleChip(name: "separator", color: theme.separator)
                RoleChip(name: "hairline", color: theme.hairline)
                RoleChip(name: "selectionStroke", color: theme.selectionStroke)
                RoleChip(name: "focusRing", color: theme.focusRing)
            }
        }
    }
}

private struct RoleChip: View {
    let name: String
    let color: Color
    @Environment(\.monoTheme) private var theme

    var body: some View {
        Specimen(label: name) {
            MonoRadius.shape(MonoRadius.sm)
                .fill(color)
                .frame(width: 112, height: 40)
                .overlay(MonoRadius.shape(MonoRadius.sm).strokeBorder(theme.hairline, lineWidth: 1))
        }
    }
}

private struct ToneRoles: View {
    @Environment(\.monoTheme) private var theme

    private let tones: [(String, MonoTone)] = [
        ("neutral", .neutral), ("positive", .positive), ("caution", .caution), ("critical", .critical),
        ("custom (calendar)", .custom(Color(red: 0.35, green: 0.55, blue: 0.95))),
    ]

    var body: some View {
        GallerySection(title: "Tones", note: "MonoTone — glyph colour, text colour, wash; always with a glyph or a word") {
            HStack(alignment: .top, spacing: MonoSpacing.xl) {
                ForEach(tones, id: \.0) { name, tone in
                    VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                        HStack(spacing: MonoSpacing.sm) {
                            MonoIcon(tone.symbol, scale: .large).foregroundStyle(theme.color(tone))
                            Text(verbatim: "Text").font(MonoFont.bodyEmphasised).foregroundStyle(theme.textColor(tone))
                            MonoRadius.shape(MonoRadius.xs).fill(theme.wash(tone)).frame(width: 36, height: 20)
                        }
                        Text(verbatim: name).monoText(.monoSmall, .secondary)
                    }
                    .frame(width: 150, alignment: .leading)
                }
            }
        }
        GallerySection(title: "What the tones encode") {
            HStack(alignment: .top, spacing: MonoSpacing.xxl) {
                VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                    Text(verbatim: "Battery — MonoBatteryCondition").monoText(.caption, .secondary)
                    MappingRow(label: "normal") { MonoBatteryIndicator(level: 0.72, condition: .normal) }
                    MappingRow(label: "low ≤ 20 %") { MonoBatteryIndicator(level: 0.18, condition: .low) }
                    MappingRow(label: "critical ≤ 10 %") { MonoBatteryIndicator(level: 0.07, condition: .critical) }
                    MappingRow(label: "charging") { MonoBatteryIndicator(level: 0.46, condition: .charging) }
                }
                VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                    Text(verbatim: "System load — MonoLoadLevel").monoText(.caption, .secondary)
                    MappingRow(label: "nominal") { MonoLinearMeter(value: 0.34).frame(width: 90) }
                    MappingRow(label: "elevated ≥ 70 %") {
                        MonoLinearMeter(value: 0.78, tone: MonoLoadLevel.elevated.tone).frame(width: 90)
                    }
                    MappingRow(label: "high ≥ 90 %") {
                        MonoLinearMeter(value: 0.95, tone: MonoLoadLevel.high.tone).frame(width: 90)
                    }
                }
                VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                    Text(verbatim: "Permission and errors").monoText(.caption, .secondary)
                    MonoStatusPill("Granted", tone: .positive, symbol: "checkmark")
                    MonoStatusPill("Denied", tone: .critical, symbol: "xmark")
                    MonoStatusPill("Not requested", tone: .neutral, symbol: "questionmark")
                }
                VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                    Text(verbatim: "Calendar — the event's own colour").monoText(.caption, .secondary)
                    EventLine(title: "Design review", time: "14:00", color: Color(red: 0.35, green: 0.55, blue: 0.95))
                    EventLine(title: "Lunch with Aina", time: "12:30", color: Color(red: 0.95, green: 0.62, blue: 0.20))
                    EventLine(title: "Dentist", time: "17:15", color: Color(red: 0.85, green: 0.35, blue: 0.55))
                }
            }
        }
    }
}

private struct MappingRow<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: MonoSpacing.md) {
            content.frame(width: 96, alignment: .leading)
            Text(verbatim: label).monoText(.caption, .secondary)
        }
        .frame(height: 20)
    }
}

/// How a calendar colour is used: a small bar, never a fill.
private struct EventLine: View {
    let title: String
    let time: String
    let color: Color

    var body: some View {
        HStack(spacing: MonoSpacing.sm) {
            Capsule().fill(color).frame(width: 3, height: 16)
            Text(verbatim: title).monoText(.body)
            Text(verbatim: time).monoText(.metricMicro, .secondary)
        }
        .frame(height: 20)
    }
}

// MARK: - 02 Type

private struct TypePage: View {
    let context: MonoSurfaceContext

    private let textRoles: [(MonoTextStyle, String, String)] = [
        (.display, "display", "28 semibold"),
        (.title, "title", "17 semibold"),
        (.title2, "title2", "15 semibold"),
        (.headline, "headline", "13 semibold"),
        (.bodyEmphasised, "bodyEmphasised", "13 medium"),
        (.body, "body", "13 regular"),
        (.callout, "callout", "12 regular"),
        (.captionEmphasised, "captionEmphasised", "11 medium"),
        (.caption, "caption", "11 regular"),
        (.footnote, "footnote", "10 regular"),
        (.overline, "overline", "10 semibold, uppercase, +0.6"),
    ]

    private let metricRoles: [(MonoTextStyle, String, String, String)] = [
        (.metricHero, "metricHero", "34 semibold", "22:26"),
        (.metricLarge, "metricLarge", "26 semibold", "64%"),
        (.metricMedium, "metricMedium", "17 semibold", "6.1 GB"),
        (.metricSmall, "metricSmall", "13 medium", "1:42 remaining"),
        (.metricMicro, "metricMicro", "11 medium", "12:04 · 38%"),
    ]

    var body: some View {
        GalleryPage(
            title: "Typography",
            summary: "SF Pro for text, SF Mono for technical values, tabular digits for numbers that change in place.",
            context: context
        ) {
            GallerySection(title: "Text roles", note: "MonoTextStyle — Text(…).monoText(.role, .colour)") {
                VStack(alignment: .leading, spacing: MonoSpacing.md) {
                    ForEach(textRoles, id: \.1) { style, name, spec in
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            Text(verbatim: name).monoText(.monoSmall, .secondary).frame(width: 150, alignment: .leading)
                            Text(verbatim: spec).monoText(.caption, .secondary).frame(width: 190, alignment: .leading)
                            Text(verbatim: "The Island keeps what matters in sight").monoText(style)
                        }
                    }
                }
            }
            GallerySection(title: "Numeric roles", note: "tabular digits: the width of a value does not change with its digits") {
                HStack(alignment: .top, spacing: MonoSpacing.xxxl) {
                    VStack(alignment: .leading, spacing: MonoSpacing.md) {
                        ForEach(metricRoles, id: \.1) { style, name, spec, sample in
                            HStack(alignment: .firstTextBaseline, spacing: 0) {
                                Text(verbatim: name).monoText(.monoSmall, .secondary).frame(width: 150, alignment: .leading)
                                Text(verbatim: spec).monoText(.caption, .secondary).frame(width: 110, alignment: .leading)
                                Text(verbatim: sample).monoText(style)
                            }
                        }
                    }
                    Specimen(label: "tabular digits align in a column") {
                        VStack(alignment: .trailing, spacing: MonoSpacing.xxs) {
                            Text(verbatim: "111.11").monoText(.metricMedium)
                            Text(verbatim: "908.47").monoText(.metricMedium)
                            Text(verbatim: "100.00").monoText(.metricMedium)
                        }
                    }
                }
            }
            GallerySection(title: "Technical values", note: "SF Mono — identifiers, versions, paths, colour values") {
                HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.xxl) {
                    Specimen(label: "mono — 12") { Text(verbatim: "studio.sedra.mono · 0.2.0 (41)").monoText(.mono) }
                    Specimen(label: "monoSmall — 11") { Text(verbatim: "#1C1C1E  ~/Library/Application Support").monoText(.monoSmall) }
                }
            }
            GallerySection(title: "Text colours on this surface") {
                HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.xxl) {
                    Specimen(label: ".primary") { Text(verbatim: "Battery 64%").monoText(.body, .primary) }
                    Specimen(label: ".secondary") { Text(verbatim: "2:10 remaining").monoText(.body, .secondary) }
                    Specimen(label: ".tertiary") { Text(verbatim: "Not available").monoText(.body, .tertiary) }
                    Specimen(label: ".tone(.positive)") { Text(verbatim: "Charging").monoText(.body, .tone(.positive)) }
                    Specimen(label: ".tone(.caution)") { Text(verbatim: "Low Power").monoText(.body, .tone(.caution)) }
                    Specimen(label: ".tone(.critical)") { Text(verbatim: "Access denied").monoText(.body, .tone(.critical)) }
                }
            }
        }
    }
}

// MARK: - 03 Layout: spacing, radii, lines, icons, surfaces

private struct LayoutPage: View {
    let context: MonoSurfaceContext

    var body: some View {
        GalleryPage(
            title: "Spacing, shape, icons, surfaces",
            summary: "A 4-point scale with two half steps, continuous corners, SF Symbols at fixed sizes and weights, three surface levels.",
            context: context
        ) {
            LayoutTokens()
        }
    }
}

private struct LayoutTokens: View {
    @Environment(\.monoTheme) private var theme

    private let spacing: [(String, CGFloat)] = [
        ("hairline", MonoSpacing.hairline), ("xxs", MonoSpacing.xxs), ("xs", MonoSpacing.xs),
        ("tight", MonoSpacing.tight), ("sm", MonoSpacing.sm), ("snug", MonoSpacing.snug),
        ("md", MonoSpacing.md), ("lg", MonoSpacing.lg), ("xl", MonoSpacing.xl),
        ("xxl", MonoSpacing.xxl), ("xxxl", MonoSpacing.xxxl),
    ]

    private let radii: [(String, CGFloat)] = [
        ("xs", MonoRadius.xs), ("sm", MonoRadius.sm), ("md", MonoRadius.md),
        ("lg", MonoRadius.lg), ("xl", MonoRadius.xl),
    ]

    var body: some View {
        GallerySection(title: "Spacing", note: "MonoSpacing — 2–6 inside a component, 8–12 in a group, 16–24 between groups, 32–48 between sections") {
            HStack(alignment: .bottom, spacing: MonoSpacing.xl) {
                ForEach(spacing, id: \.0) { name, value in
                    VStack(spacing: MonoSpacing.tight) {
                        Rectangle().fill(theme.textPrimary).frame(width: value, height: 28)
                        Text(verbatim: name).monoText(.monoSmall, .secondary)
                        Text(verbatim: "\(Int(value))").monoText(.metricMicro, .secondary)
                    }
                    .frame(minWidth: 40)
                }
            }
        }
        GallerySection(title: "Radii and lines", note: "MonoRadius (continuous curve) · MonoStroke") {
            HStack(alignment: .bottom, spacing: MonoSpacing.lg) {
                ForEach(radii, id: \.0) { name, value in
                    Specimen(label: "\(name) · \(Int(value))") {
                        MonoRadius.shape(value)
                            .strokeBorder(theme.textPrimary, lineWidth: 1)
                            .frame(width: 64, height: 48)
                    }
                }
                Specimen(label: "nested") {
                    ZStack {
                        MonoRadius.shape(MonoRadius.lg).strokeBorder(theme.textPrimary, lineWidth: 1)
                        MonoRadius.shape(MonoRadius.nested(in: MonoRadius.lg, inset: 6))
                            .fill(theme.fillPressed)
                            .padding(6)
                    }
                    .frame(width: 64, height: 48)
                }
                Specimen(label: "hairline 1 px") { MonoSeparator(hairline: true).frame(width: 96).frame(height: 48) }
                Specimen(label: "separator 1 pt") { MonoSeparator().frame(width: 104).frame(height: 48) }
                Specimen(label: "selection 1.5") {
                    MonoRadius.shape(MonoRadius.md)
                        .strokeBorder(theme.selectionStroke, lineWidth: MonoStroke.selection)
                        .frame(width: 96, height: 48)
                }
            }
        }
        GallerySection(title: "Icons", note: "MonoIcon + MonoIconScale — size, weight and box fixed together") {
            HStack(alignment: .bottom, spacing: MonoSpacing.xl) {
                ForEach(MonoIconScale.allCases, id: \.self) { scale in
                    Specimen(label: "\(scale.rawValue) · \(Int(scale.pointSize))", alignment: .center) {
                        HStack(spacing: MonoSpacing.xs) {
                            MonoIcon("bolt.fill", scale: scale)
                            MonoIcon("calendar", scale: scale)
                            MonoIcon("doc.on.clipboard", scale: scale)
                        }
                        .foregroundStyle(theme.textPrimary)
                    }
                }
            }
            HStack(spacing: MonoSpacing.xxl) {
                Specimen(label: "glyphs of different widths share one column") {
                    VStack(alignment: .leading, spacing: MonoSpacing.xs) {
                        IconColumnRow(symbol: "wifi", text: "Network")
                        IconColumnRow(symbol: "i.circle", text: "About")
                        IconColumnRow(symbol: "bolt", text: "Power")
                        IconColumnRow(symbol: "music.note", text: "Now Playing")
                    }
                }
            }
        }
        GallerySection(title: "Surface levels", note: "monoSurfaceLevel(.base | .raised | .sunken) — fills of the label colour, no material") {
            HStack(spacing: MonoSpacing.lg) {
                SurfaceSpecimen(name: "base", level: .base)
                SurfaceSpecimen(name: "raised — tiles, groups", level: .raised)
                SurfaceSpecimen(name: "sunken — tracks, wells", level: .sunken)
            }
        }
    }
}

private struct IconColumnRow: View {
    let symbol: String
    let text: String
    @Environment(\.monoTheme) private var theme

    var body: some View {
        HStack(spacing: MonoSpacing.sm) {
            MonoIcon(symbol).foregroundStyle(theme.textSecondary)
            Text(verbatim: text).monoText(.body)
        }
    }
}

private struct SurfaceSpecimen: View {
    let name: String
    let level: MonoSurfaceLevel

    var body: some View {
        Specimen(label: name) {
            Text(verbatim: "Aa").monoText(.title2)
                .frame(width: 200, height: 64)
                .monoSurfaceLevel(level, radius: MonoRadius.md)
        }
    }
}

// MARK: - 04 Controls

private struct ControlsPage: View {
    let context: MonoSurfaceContext

    var body: some View {
        GalleryPage(
            title: "Controls",
            summary: "Rest, hover, pressed, focused, selected, disabled — the same six states everywhere.",
            context: context
        ) {
            GallerySection(title: "Buttons", note: ".buttonStyle(.mono(kind, large:))") {
                StateGrid {
                    StateRow(label: "primary") { _ in Button("Allow Access") {}.buttonStyle(.mono(.primary)) }
                    StateRow(label: "secondary") { _ in Button("Open Settings") {}.buttonStyle(.mono(.secondary)) }
                    StateRow(label: "quiet") { _ in Button("Not Now") {}.buttonStyle(.mono(.quiet)) }
                    StateRow(label: "destructive") { _ in Button("Clear History") {}.buttonStyle(.mono(.destructive)) }
                    StateRow(label: "primary, large") { _ in Button("Continue") {}.buttonStyle(.mono(.primary, large: true)) }
                    StateRow(label: "secondary, large") { _ in
                        Button {} label: { Label("Add", systemImage: "plus") }
                            .buttonStyle(.mono(.secondary, large: true))
                    }
                }
            }
            GallerySection(title: "Icon buttons", note: "MonoIconButton(symbol:label:size:variant:isActive:)") {
                StateGrid(states: GalleryState.allCases) {
                    StateRow(label: "plain") { state in
                        HStack(spacing: MonoSpacing.xs) {
                            MonoIconButton(symbol: "gearshape", label: "Settings", size: .small, isActive: state == .selected) {}
                            MonoIconButton(symbol: "gearshape", label: "Settings", isActive: state == .selected) {}
                            MonoIconButton(symbol: "gearshape", label: "Settings", size: .large, isActive: state == .selected) {}
                        }
                    }
                    StateRow(label: "filled") { state in
                        HStack(spacing: MonoSpacing.xs) {
                            MonoIconButton(symbol: "pin", label: "Pin", size: .small, variant: .filled, isActive: state == .selected) {}
                            MonoIconButton(symbol: "pin", label: "Pin", variant: .filled, isActive: state == .selected) {}
                            MonoIconButton(symbol: "pin", label: "Pin", size: .large, variant: .filled, isActive: state == .selected) {}
                        }
                    }
                }
            }
            GallerySection(title: "Chips", note: "MonoChip — selected is the inverted fill") {
                StateGrid(states: GalleryState.allCases) {
                    StateRow(label: "chip") { state in
                        MonoChip("Links", isSelected: state == .selected) {}
                    }
                    StateRow(label: "with symbol, count") { state in
                        MonoChip("Images", symbol: "photo", count: 12, isSelected: state == .selected) {}
                    }
                }
            }
            GallerySection(title: "Search field", note: "MonoSearchField") {
                HStack(alignment: .top, spacing: MonoSpacing.xl) {
                    Specimen(label: "empty") { MonoSearchField(text: .constant("")).frame(width: 200) }
                    Specimen(label: "focused") {
                        MonoSearchField(text: .constant("")).frame(width: 200).monoInteractionOverride(.focused)
                    }
                    Specimen(label: "with text") { MonoSearchField(text: .constant("invoice")).frame(width: 200) }
                    Specimen(label: "disabled") { MonoSearchField(text: .constant("")).frame(width: 200).disabled(true) }
                }
            }
            GallerySection(title: "Native controls", note: "MonoToggle · MonoSegmentedControl — drawn inactive off screen") {
                HStack(spacing: MonoSpacing.xl) {
                    Specimen(label: "on") { MonoToggle("On", isOn: .constant(true)) }
                    Specimen(label: "off") { MonoToggle("Off", isOn: .constant(false)) }
                    Specimen(label: "segmented") {
                        MonoSegmentedControl(
                            "Density", selection: .constant(1),
                            options: [(0, "Compact"), (1, "Regular"), (2, "Comfortable")]
                        )
                    }
                }
            }
            GallerySection(title: "Any view as a button", note: ".buttonStyle(.monoPressable(radius:role:isSelected:))") {
                StateGrid(states: GalleryState.allCases) {
                    StateRow(label: "role: .plain") { state in
                        Button {} label: { CustomLabel() }
                            .buttonStyle(.monoPressable(radius: MonoRadius.md, role: .plain, isSelected: state == .selected))
                    }
                    StateRow(label: "role: .raised") { state in
                        Button {} label: { CustomLabel() }
                            .buttonStyle(.monoPressable(radius: MonoRadius.md, role: .raised, isSelected: state == .selected))
                    }
                }
            }
        }
    }
}

private struct CustomLabel: View {
    var body: some View {
        HStack(spacing: MonoSpacing.sm) {
            MonoIcon("timer")
            Text(verbatim: "25:00").monoText(.metricSmall)
        }
        .padding(.horizontal, MonoSpacing.md)
        .frame(height: 36)
    }
}

// MARK: - 05 Tiles and widget states

private struct TilesPage: View {
    let context: MonoSurfaceContext

    var body: some View {
        GalleryPage(
            title: "Tiles and widget states",
            summary: "MonoTile holds widget content. MonoStateView is the one way to say empty, locked, loading, unavailable, error.",
            context: context
        ) {
            GallerySection(title: "Tile", note: "MonoTile(isSelected:action:) — a button with an action, a quiet surface without") {
                StateGrid(states: GalleryState.allCases, labelWidth: 0, columnWidth: 148) {
                    StateRow(label: "") { state in
                        MonoTile(isSelected: state == .selected, action: {}) { TileSample() }
                    }
                }
                HStack(alignment: .top, spacing: MonoSpacing.lg) {
                    Specimen(label: "static tile (no action)") {
                        MonoTile { TileSample() }.frame(width: 132)
                    }
                    Specimen(label: "static, selected") {
                        MonoTile(isSelected: true) { TileSample() }.frame(width: 132)
                    }
                }
            }
            GallerySection(title: "Widget states, row layout", note: "MonoStateView(kind, title:message:actionTitle:action:) in a MonoTile") {
                HStack(alignment: .top, spacing: MonoSpacing.lg) {
                    VStack(spacing: MonoSpacing.md) {
                        stateTile(.empty, "No upcoming events", "Nothing else today.", symbol: "calendar")
                        stateTile(.loading, "Reading calendar…", nil)
                        stateTile(.unavailable, "No battery", "This Mac runs on its power adapter.", symbol: "powerplug")
                    }
                    VStack(spacing: MonoSpacing.md) {
                        MonoTile {
                            MonoStateView(
                                .locked, title: "Calendar is locked",
                                message: "Allow access to see your next event.",
                                actionTitle: "Allow Access", action: {}
                            )
                        }
                        MonoTile {
                            MonoStateView(
                                .error, title: "Could not read Music",
                                detail: "The player did not answer.",
                                actionTitle: "Retry", action: {}
                            )
                        }
                        stateTile(.empty, "Nothing copied yet", "Copy something to start your history.", symbol: "doc.on.clipboard")
                    }
                }
            }
            GallerySection(title: "Widget states, stacked layout", note: "layout: .stacked — square tiles and panels") {
                HStack(alignment: .top, spacing: MonoSpacing.md) {
                    stacked(.empty, "Nothing playing", "Start something in Music.", symbol: "music.note")
                    MonoTile(minHeight: 156, alignment: .center) {
                        MonoStateView(
                            .locked, title: "Locked", message: "Needs Calendar access.",
                            layout: .stacked, actionTitle: "Allow", action: {}
                        )
                    }
                    stacked(.loading, "Loading…", nil)
                    stacked(.unavailable, "Unavailable", "No player is running.")
                    MonoTile(minHeight: 156, alignment: .center) {
                        MonoStateView(
                            .error, title: "Failed", message: "Try again in a moment.",
                            layout: .stacked, actionTitle: "Retry", action: {}
                        )
                    }
                }
            }
        }
    }

    private func stateTile(
        _ kind: MonoStateKind, _ title: LocalizedStringKey, _ message: LocalizedStringKey?, symbol: String? = nil
    ) -> some View {
        MonoTile { MonoStateView(kind, title: title, message: message, symbol: symbol) }
    }

    private func stacked(
        _ kind: MonoStateKind, _ title: LocalizedStringKey, _ message: LocalizedStringKey?, symbol: String? = nil
    ) -> some View {
        MonoTile(minHeight: 156, alignment: .center) {
            MonoStateView(kind, title: title, message: message, symbol: symbol, layout: .stacked)
        }
    }
}

private struct TileSample: View {
    var body: some View {
        MonoMetric("CPU", value: "20", unit: "%")
    }
}

// MARK: - 06 Gauges

private struct GaugesPage: View {
    let context: MonoSurfaceContext

    var body: some View {
        GalleryPage(
            title: "Gauges and meters",
            summary: "A value from 0 to 1 and a tone. The tone repeats what the fill, a glyph or the number already says.",
            context: context
        ) {
            GaugeSpecimens()
        }
    }
}

private struct GaugeSpecimens: View {
    @Environment(\.monoTheme) private var theme

    private let history: [Double] = [0.18, 0.22, 0.2, 0.34, 0.3, 0.52, 0.47, 0.61, 0.4, 0.33, 0.38, 0.72, 0.64, 0.5]

    var body: some View {
        GallerySection(title: "Ring gauge", note: "MonoRingGauge(value:tone:size:) { label }") {
            HStack(alignment: .bottom, spacing: MonoSpacing.xl) {
                Specimen(label: "20", alignment: .center) { MonoRingGauge(value: 0.42, size: 20) }
                Specimen(label: "36", alignment: .center) {
                    MonoRingGauge(value: 0.42) { Text(verbatim: "42").monoText(.metricMicro) }
                }
                Specimen(label: "56", alignment: .center) {
                    MonoRingGauge(value: 0.64, size: 56) { Text(verbatim: "64%").monoText(.metricSmall) }
                }
                Specimen(label: "elevated", alignment: .center) {
                    MonoRingGauge(value: 0.78, tone: .caution, size: 56) { Text(verbatim: "78%").monoText(.metricSmall) }
                }
                Specimen(label: "high", alignment: .center) {
                    MonoRingGauge(value: 0.96, tone: .critical, size: 56) { Text(verbatim: "96%").monoText(.metricSmall) }
                }
                Specimen(label: "charging", alignment: .center) {
                    MonoRingGauge(value: 0.46, tone: .positive, size: 56) {
                        MonoIcon("bolt.fill", scale: .medium).foregroundStyle(theme.positive)
                    }
                }
                Specimen(label: "unknown (nil)", alignment: .center) {
                    MonoRingGauge(value: nil, size: 56) { Text(verbatim: "—").monoText(.metricSmall, .secondary) }
                }
                Specimen(label: "empty · full", alignment: .center) {
                    HStack(spacing: MonoSpacing.sm) {
                        MonoRingGauge(value: 0)
                        MonoRingGauge(value: 1)
                    }
                }
            }
        }
        GallerySection(title: "Linear meter", note: "MonoLinearMeter(value:tone:height:segments:)") {
            HStack(alignment: .top, spacing: MonoSpacing.xxl) {
                VStack(alignment: .leading, spacing: MonoSpacing.md) {
                    meter("nominal · 34 %", 0.34, .neutral)
                    meter("elevated · 78 %", 0.78, .caution)
                    meter("high · 95 %", 0.95, .critical)
                    meter("positive · 46 %", 0.46, .positive)
                }
                VStack(alignment: .leading, spacing: MonoSpacing.md) {
                    meter("empty", 0, .neutral)
                    meter("full", 1, .neutral)
                    meter("unknown (nil)", nil, .neutral)
                    meter("minimum fill · 1 %", 0.01, .neutral)
                }
                VStack(alignment: .leading, spacing: MonoSpacing.md) {
                    HStack(spacing: MonoSpacing.md) {
                        MonoLinearMeter(value: 0.6, segments: 5).frame(width: 120)
                        Text(verbatim: "segments: 5").monoText(.monoSmall, .secondary)
                    }
                    HStack(spacing: MonoSpacing.md) {
                        MonoLinearMeter(value: 0.8, tone: .caution, segments: 10).frame(width: 120)
                        Text(verbatim: "segments: 10").monoText(.monoSmall, .secondary)
                    }
                    HStack(spacing: MonoSpacing.md) {
                        MonoLinearMeter(value: 0.5, height: 8).frame(width: 120)
                        Text(verbatim: "height: 8").monoText(.monoSmall, .secondary)
                    }
                    HStack(spacing: MonoSpacing.md) {
                        MonoLinearMeter(value: 0.5, height: 2).frame(width: 120)
                        Text(verbatim: "height: 2").monoText(.monoSmall, .secondary)
                    }
                }
            }
        }
        GallerySection(title: "Battery", note: "MonoBatteryIndicator(level:condition:height:segments:) — charging is always the bolt") {
            HStack(alignment: .bottom, spacing: MonoSpacing.xl) {
                ForEach([11, 13, 17, 24], id: \.self) { height in
                    Specimen(label: "\(height) pt") {
                        VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                            MonoBatteryIndicator(level: 0.82, condition: .normal, height: CGFloat(height))
                            MonoBatteryIndicator(level: 0.18, condition: .low, height: CGFloat(height))
                            MonoBatteryIndicator(level: 0.06, condition: .critical, height: CGFloat(height))
                            MonoBatteryIndicator(level: 0.46, condition: .charging, height: CGFloat(height))
                            MonoBatteryIndicator(level: nil, height: CGFloat(height))
                        }
                    }
                }
                Specimen(label: "40 pt") {
                    VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                        MonoBatteryIndicator(level: 0.64, condition: .normal, height: 40)
                        MonoBatteryIndicator(level: 0.18, condition: .low, height: 40)
                    }
                }
                Specimen(label: "40 pt, segments: 5") {
                    VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                        MonoBatteryIndicator(level: 0.64, condition: .normal, height: 40, segments: 5)
                        MonoBatteryIndicator(level: 0.46, condition: .charging, height: 40, segments: 5)
                    }
                }
                Specimen(label: "next to text") {
                    VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                        HStack(spacing: MonoSpacing.tight) {
                            MonoBatteryIndicator(level: 0.64, height: 11)
                            Text(verbatim: "64%").monoText(.metricMicro)
                        }
                        HStack(spacing: MonoSpacing.tight) {
                            MonoBatteryIndicator(level: 0.46, condition: .charging, height: 13)
                            Text(verbatim: "46%").monoText(.metricSmall)
                        }
                        HStack(spacing: MonoSpacing.sm) {
                            MonoBatteryIndicator(level: 0.08, condition: .critical, height: 17)
                            Text(verbatim: "8%").monoText(.metricMedium)
                        }
                    }
                }
            }
        }
        GallerySection(title: "Short history", note: "MonoSparkline(values, range:tone:style:) — a shape, with the value next to it as text") {
            HStack(alignment: .bottom, spacing: MonoSpacing.xl) {
                Specimen(label: ".line") { MonoSparkline(history, range: 0...1).frame(width: 110, height: 32) }
                Specimen(label: ".area") { MonoSparkline(history, range: 0...1, style: .area).frame(width: 110, height: 32) }
                Specimen(label: ".bars") { MonoSparkline(history, range: 0...1, style: .bars).frame(width: 110, height: 32) }
                Specimen(label: ".bars, caution") {
                    MonoSparkline(history.map { min($0 + 0.3, 1) }, range: 0...1, tone: .caution, style: .bars)
                        .frame(width: 110, height: 32)
                }
                Specimen(label: "in a row, 16 pt high") {
                    HStack(spacing: MonoSpacing.sm) {
                        MonoSparkline(history, range: 0...1).frame(width: 56, height: 16)
                        Text(verbatim: "50%").monoText(.metricSmall)
                    }
                }
            }
        }
        GallerySection(title: "Metric", note: "MonoMetric(label, value:unit:style:tone:)") {
            HStack(alignment: .bottom, spacing: MonoSpacing.xxl) {
                MonoMetric("CPU", value: "20", unit: "%")
                MonoMetric("Memory", value: "6.1", unit: "GB", style: .metricMedium)
                MonoMetric("Storage", value: "66", unit: "GB free", style: .metricLarge)
                MonoMetric("Battery", value: "8", unit: "%", style: .metricLarge, tone: .critical)
            }
        }
    }

    private func meter(_ label: String, _ value: Double?, _ tone: MonoTone) -> some View {
        HStack(spacing: MonoSpacing.md) {
            MonoLinearMeter(value: value, tone: tone).frame(width: 120)
            Text(verbatim: label).monoText(.monoSmall, .secondary)
        }
    }
}

// MARK: - 07 Media

private struct MediaPage: View {
    let context: MonoSurfaceContext

    var body: some View {
        GalleryPage(
            title: "Media",
            summary: "Progress and scrubbing, artwork, transport controls, and the one indicator that moves while something plays.",
            context: context
        ) {
            GallerySection(title: "Progress bar", note: "MonoProgressBar(value:) display-only · MonoProgressBar(value: $binding) scrubbable") {
                HStack(alignment: .top, spacing: MonoSpacing.xxl) {
                    VStack(alignment: .leading, spacing: MonoSpacing.lg) {
                        bar("display-only") { MonoProgressBar(value: 0.38) }
                        bar("display-only, tone") { MonoProgressBar(value: 0.9, tone: .caution) }
                        bar("scrubbable, rest") { MonoProgressBar(value: .constant(0.38)) }
                        bar("scrubbable, hover") {
                            MonoProgressBar(value: .constant(0.38)).monoInteractionOverride(.hovered)
                        }
                    }
                    VStack(alignment: .leading, spacing: MonoSpacing.lg) {
                        bar("scrubbable, dragging") {
                            MonoProgressBar(value: .constant(0.62)).monoInteractionOverride([.hovered, .pressed])
                        }
                        bar("scrubbable, keyboard focus") {
                            MonoProgressBar(value: .constant(0.38)).monoInteractionOverride(.focused)
                        }
                        bar("scrubbable, disabled") { MonoProgressBar(value: .constant(0.38)).disabled(true) }
                        bar("with times") {
                            HStack(spacing: MonoSpacing.sm) {
                                MonoTimeText(.duration(74))
                                MonoProgressBar(value: .constant(0.38))
                                MonoTimeText(.duration(194))
                            }
                        }
                    }
                }
            }
            GallerySection(title: "Artwork", note: "MonoArtwork(image:size:radius:placeholderSymbol:)") {
                HStack(alignment: .bottom, spacing: MonoSpacing.xl) {
                    ForEach([20, 28, 44, 64], id: \.self) { size in
                        Specimen(label: "\(size)", alignment: .center) {
                            HStack(alignment: .bottom, spacing: MonoSpacing.sm) {
                                MonoArtwork(image: SpecimenArt.cover, size: CGFloat(size))
                                MonoArtwork(image: nil, size: CGFloat(size))
                            }
                        }
                    }
                    Specimen(label: "other placeholders", alignment: .center) {
                        HStack(spacing: MonoSpacing.sm) {
                            MonoArtwork(image: nil, size: 44, placeholderSymbol: "photo")
                            MonoArtwork(image: nil, size: 44, placeholderSymbol: "app.dashed")
                            MonoArtwork(image: nil, size: 44, placeholderSymbol: "doc.text")
                        }
                    }
                }
            }
            GallerySection(title: "Transport controls", note: "MonoTransportControls(isPlaying:size:canSkipBackward:canSkipForward:…)") {
                HStack(alignment: .bottom, spacing: MonoSpacing.xxl) {
                    Specimen(label: ".compact, paused", alignment: .center) { transport(false, .compact) }
                    Specimen(label: ".regular, playing", alignment: .center) { transport(true, .regular) }
                    Specimen(label: ".large, paused", alignment: .center) { transport(false, .large) }
                }
                HStack(alignment: .bottom, spacing: MonoSpacing.xxl) {
                    Specimen(label: "hover", alignment: .center) {
                        transport(true, .regular).monoInteractionOverride(.hovered)
                    }
                    Specimen(label: "pressed", alignment: .center) {
                        transport(true, .regular).monoInteractionOverride([.hovered, .pressed])
                    }
                    Specimen(label: "focused", alignment: .center) {
                        transport(true, .regular).monoInteractionOverride(.focused)
                    }
                    Specimen(label: "no previous", alignment: .center) {
                        MonoTransportControls(
                            isPlaying: true, canSkipBackward: false, onPrevious: {}, onPlayPause: {}, onNext: {}
                        )
                    }
                    Specimen(label: "disabled", alignment: .center) { transport(false, .regular).disabled(true) }
                }
            }
            GallerySection(title: "Level indicator", note: "MonoLevelIndicator(isPlaying:) — moves only while playing and on screen; this render is one instant") {
                HStack(alignment: .bottom, spacing: MonoSpacing.xxl) {
                    Specimen(label: "playing", alignment: .center) { MonoLevelIndicator(isPlaying: true) }
                    Specimen(label: "paused", alignment: .center) { MonoLevelIndicator(isPlaying: false) }
                    Specimen(label: "playing, reduced motion", alignment: .center) {
                        MonoLevelIndicator(isPlaying: true).environment(\.monoReduceMotion, true)
                    }
                    Specimen(label: "height: 18, 5 bars", alignment: .center) {
                        MonoLevelIndicator(isPlaying: true, barCount: 5, height: 18).environment(\.monoReduceMotion, true)
                    }
                    Specimen(label: "height: 9, 3 bars", alignment: .center) {
                        MonoLevelIndicator(isPlaying: true, barCount: 3, height: 9).environment(\.monoReduceMotion, true)
                    }
                }
            }
            GallerySection(title: "Together", note: "the pieces of a player, composed") {
                HStack(alignment: .top, spacing: MonoSpacing.lg) {
                    NowPlayingSample(isPlaying: true).frame(width: 380)
                    NowPlayingSample(isPlaying: false, hasArtwork: false).frame(width: 380)
                }
            }
        }
    }

    private func bar(_ label: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: MonoSpacing.md) {
            content().frame(width: 220)
            Text(verbatim: label).monoText(.monoSmall, .secondary)
        }
        .frame(height: 20)
    }

    private func transport(_ isPlaying: Bool, _ size: MonoTransportSize) -> some View {
        MonoTransportControls(isPlaying: isPlaying, size: size, onPrevious: {}, onPlayPause: {}, onNext: {})
    }
}

private struct NowPlayingSample: View {
    let isPlaying: Bool
    var hasArtwork = true

    var body: some View {
        MonoTile {
            VStack(spacing: MonoSpacing.snug) {
                HStack(spacing: MonoSpacing.md) {
                    MonoArtwork(image: hasArtwork ? SpecimenArt.cover : nil, size: 44)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: "Paper Boats").monoText(.bodyEmphasised).lineLimit(1)
                        Text(verbatim: "The Example Band — Harbour").monoText(.caption, .secondary).lineLimit(1)
                    }
                    Spacer(minLength: MonoSpacing.sm)
                    MonoLevelIndicator(isPlaying: isPlaying).environment(\.monoReduceMotion, true)
                }
                HStack(spacing: MonoSpacing.sm) {
                    MonoTimeText(.duration(74))
                    MonoProgressBar(value: .constant(0.38))
                    MonoTimeText(.duration(194))
                }
                MonoTransportControls(isPlaying: isPlaying, onPrevious: {}, onPlayPause: {}, onNext: {})
            }
        }
    }
}

// MARK: - 08 Lists

private struct ListsPage: View {
    let context: MonoSurfaceContext

    var body: some View {
        GalleryPage(
            title: "Rows, pills, sections",
            summary: "History rows with their selection and keyboard cursor, the small labels around them, and rows for settings.",
            context: context
        ) {
            GallerySection(title: "List row states", note: "MonoListRow(title:subtitle:metadata:isFavourite:isSelected:isFocused:action:) { leading }") {
                HStack(alignment: .top, spacing: MonoSpacing.xl) {
                    VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                        rowState("rest", [], false, false)
                        rowState("hover", .hovered, false, false)
                        rowState("pressed", [.hovered, .pressed], false, false)
                    }
                    .frame(width: 420)
                    VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                        rowState("selected", [], true, false)
                        rowState("selected + keyboard cursor", [], true, true)
                        rowState("disabled", [], false, false).disabled(true)
                    }
                    .frame(width: 420)
                }
            }
            GallerySection(title: "Row content", note: "leading: MonoRowIcon, MonoArtwork, MonoColorSwatch · favourite marker · metadata") {
                HStack(alignment: .top, spacing: MonoSpacing.xl) {
                    VStack(spacing: MonoSpacing.xxs) { HistoryRows(selected: 1) }
                        .frame(width: 420)
                    VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                        Text(verbatim: "compact density — one line").monoText(.monoSmall, .secondary)
                        VStack(spacing: MonoSpacing.xxs) { HistoryRows(selected: 1) }
                            .monoDensity(.compact)
                    }
                    .frame(width: 420)
                }
            }
            GallerySection(title: "Pills, badges, tags, key hints", note: "MonoStatusPill · MonoCountBadge · MonoTag · ShortcutBadge · MonoKeyHint") {
                HStack(alignment: .center, spacing: MonoSpacing.lg) {
                    MonoStatusPill("Running", tone: .positive)
                    MonoStatusPill("Low Power", tone: .caution, symbol: "exclamationmark")
                    MonoStatusPill("Denied", tone: .critical, symbol: "xmark")
                    MonoStatusPill("Paused")
                    MonoStatusPill("Work", tone: .custom(Color(red: 0.35, green: 0.55, blue: 0.95)))
                    MonoSeparator(.vertical).frame(height: 20)
                    MonoTag("In development")
                    MonoTag("Pinned", symbol: "pin.fill")
                    MonoSeparator(.vertical).frame(height: 20)
                    MonoCountBadge(3)
                    MonoCountBadge(27)
                    MonoCountBadge(128)
                    MonoCountBadge(5, isProminent: true)
                }
                HStack(alignment: .center, spacing: MonoSpacing.xl) {
                    ShortcutBadge(["⌃", "⌥", "I"])
                    ShortcutBadge(["⌘", "⇧", "V"])
                    MonoKeyHint(["↩"], label: "Copy")
                    MonoKeyHint(["⌘", "↩"], label: "Copy as plain text")
                    MonoKeyHint(["↑", "↓"], label: "Navigate")
                    MonoKeyHint(["esc"], label: "Close")
                }
            }
            GallerySection(title: "Sections, settings rows, reorderable rows", note: "MonoSectionHeader · MonoSection · SettingsRow · MonoReorderableRow · MonoSeparator") {
                HStack(alignment: .top, spacing: MonoSpacing.xl) {
                    VStack(alignment: .leading, spacing: MonoSpacing.lg) {
                        MonoSectionHeader("Today") { MonoCountBadge(12) }
                        MonoSectionHeader("Behaviour", subtitle: "How the Island opens and what it shows at rest.", style: .title) {
                            Button("Reset") {}.buttonStyle(.mono(.quiet))
                        }
                        MonoSection("Display") {
                            SettingsRow("Open", subtitle: "A click always opens the Island.", symbol: "cursorarrow.rays") {
                                MonoSegmentedControl("Open", selection: .constant(0), options: [(0, "On hover"), (1, "On click")])
                            }
                            .padding(MonoSpacing.md)
                            MonoSeparator(inset: MonoSpacing.md + 20 + MonoSpacing.md)
                            SettingsRow("Charger activity", subtitle: "Announce the charger briefly.", symbol: "bolt") {
                                MonoToggle("Charger activity", isOn: .constant(true))
                            }
                            .padding(MonoSpacing.md)
                            MonoSeparator(inset: MonoSpacing.md + 20 + MonoSpacing.md)
                            SettingsValueRow("Version", value: "0.2.0 (41)", technical: true)
                                .padding(MonoSpacing.md)
                        }
                    }
                    .frame(width: 420)
                    VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                        MonoSection("Widgets") {
                            MonoReorderableRow("Now Playing", subtitle: "Music and podcasts", symbol: "music.note", isOn: .constant(true))
                            MonoSeparator(inset: MonoReorderableRowLayout.textInset(for: MonoMetrics(.regular)))
                            MonoReorderableRow("Calendar", subtitle: "Your next event", symbol: "calendar", isOn: .constant(true))
                                .monoInteractionOverride(.hovered)
                            MonoSeparator(inset: MonoReorderableRowLayout.textInset(for: MonoMetrics(.regular)))
                            MonoReorderableRow("System", subtitle: "CPU, memory, storage", symbol: "cpu", isOn: .constant(false))
                        }
                        Text(verbatim: "lifted while dragging").monoText(.monoSmall, .secondary).padding(.top, MonoSpacing.sm)
                        MonoReorderableRow("Battery", subtitle: "Level and time remaining", symbol: "battery.75percent", isOn: .constant(true), isLifted: true)
                            .padding(.bottom, MonoSpacing.md)
                    }
                    .frame(width: 420)
                }
            }
        }
    }

    private func rowState(
        _ label: String, _ override: MonoInteractionOverride, _ isSelected: Bool, _ isFocused: Bool
    ) -> some View {
        MonoListRow(
            title: Text(verbatim: "Quarterly figures, final version"),
            subtitle: Text(verbatim: label),
            metadata: Text(verbatim: "14:02"),
            isSelected: isSelected, isFocused: isFocused, action: {}
        ) {
            MonoRowIcon("doc.text")
        }
        .monoInteractionOverride(override)
    }
}

private struct HistoryRows: View {
    let selected: Int
    @Environment(\.monoMetrics) private var metrics

    var body: some View {
        MonoListRow(
            title: Text(verbatim: "Rendez-vous confirmé pour jeudi à 10 h"),
            subtitle: Text(verbatim: "Notes"),
            metadata: Text(verbatim: "now"),
            isSelected: selected == 0, action: {}
        ) { MonoRowIcon("text.alignleft") }
        MonoListRow(
            title: Text(verbatim: "https://developer.apple.com/design"),
            subtitle: Text(verbatim: "Safari"),
            metadata: Text(verbatim: "2 min"),
            isFavourite: true, isSelected: selected == 1, action: {}
        ) { MonoRowIcon("link") }
        MonoListRow(
            title: Text(verbatim: "#1C1C1E"),
            subtitle: Text(verbatim: "Colour"),
            metadata: Text(verbatim: "14:02"),
            isSelected: selected == 2, action: {}
        ) {
            MonoColorSwatch(color: MonoPalette.graphite, hex: "#1C1C1E", size: MonoRowIcon.side(for: metrics), showsValue: false)
        }
        MonoListRow(
            title: Text(verbatim: "Screenshot 2026-12-22 at 09.41"),
            subtitle: Text(verbatim: "Image · 1 284 × 820"),
            metadata: Text(verbatim: "Yesterday"),
            isSelected: selected == 3, action: {}
        ) {
            MonoArtwork(image: SpecimenArt.photo, size: MonoRowIcon.side(for: metrics), radius: metrics.density == .compact ? 4 : 6)
        }
        MonoListRow(
            title: Text(verbatim: "swift run MonoSnapshots out design"),
            subtitle: Text(verbatim: "Terminal"),
            metadata: Text(verbatim: "Mon"),
            isFavourite: true, isSelected: selected == 4, action: {}
        ) { MonoRowIcon("chevron.left.forwardslash.chevron.right") }
    }
}

// MARK: - 09 Feedback

private struct FeedbackPage: View {
    let context: MonoSurfaceContext

    var body: some View {
        GalleryPage(
            title: "Notices, time, colour, full-pane states",
            summary: "What MONO says about itself: inline banners, a transient confirmation, time, a copied colour, and the states of a whole pane.",
            context: context
        ) {
            GallerySection(title: "Banner", note: "MonoBanner(kind, title:message:actionTitle:action:)") {
                HStack(alignment: .top, spacing: MonoSpacing.lg) {
                    VStack(spacing: MonoSpacing.md) {
                        MonoBanner(.info, title: "History is kept on this Mac", message: "Nothing leaves your computer.")
                        MonoBanner(.warning, title: "Clipboard history is paused", message: "A password manager is in front.", actionTitle: "Resume", action: {})
                    }
                    VStack(spacing: MonoSpacing.md) {
                        MonoBanner(.error, title: "Could not save the history", detail: "The disk is full.", actionTitle: "Retry", action: {})
                        MonoBanner(.info, title: "One line, no message")
                    }
                }
            }
            GallerySection(title: "Confirmation, time, colour", note: "MonoCopiedMark · MonoTimeText · MonoColorSwatch") {
                HStack(alignment: .bottom, spacing: MonoSpacing.xxl) {
                    Specimen(label: "MonoCopiedMark") { MonoCopiedMark(isPresented: .constant(true)) }
                    Specimen(label: ".duration") { MonoTimeText(.duration(187), style: .metricSmall, color: .primary) }
                    Specimen(label: ".duration, hours") { MonoTimeText(.duration(3_765), style: .metricSmall, color: .primary) }
                    Specimen(label: ".countdown") {
                        MonoTimeText(.countdown(to: Date.now.addingTimeInterval(724)), style: .metricSmall, color: .primary)
                    }
                    Specimen(label: ".relative") {
                        MonoTimeText(.relative(to: Date.now.addingTimeInterval(1_500)), style: .metricSmall)
                    }
                    Specimen(label: "soon: tone") {
                        MonoTimeText(.duration(58), style: .metricSmall, color: .tone(.caution))
                    }
                }
                HStack(alignment: .bottom, spacing: MonoSpacing.xxl) {
                    Specimen(label: "20") { MonoColorSwatch(color: Color(monoHex: "#D96B3C") ?? .clear, hex: "#d96b3c") }
                    Specimen(label: "white stays visible") { MonoColorSwatch(color: .white, hex: "#FFFFFF") }
                    Specimen(label: "black stays visible") { MonoColorSwatch(color: .black, hex: "#000000") }
                    Specimen(label: "32") { MonoColorSwatch(color: Color(monoHex: "#3B6FE0") ?? .clear, hex: "#3B6FE0", size: 32) }
                    Specimen(label: "swatch only") {
                        MonoColorSwatch(color: Color(monoHex: "#2E9E5B") ?? .clear, hex: "#2E9E5B", showsValue: false)
                    }
                }
            }
            GallerySection(title: "Full-pane states", note: "EmptyStateView · ErrorStateView · PermissionStateRow") {
                HStack(alignment: .top, spacing: MonoSpacing.lg) {
                    EmptyStateView(
                        symbol: "doc.on.clipboard", title: "Nothing copied yet",
                        message: "What you copy appears here, newest first, in a history kept on this Mac.",
                        actionTitle: "Open Clipboard Settings", action: {}
                    )
                    .frame(width: 400, height: 240)
                    .monoSurfaceLevel(.raised, radius: MonoRadius.lg)
                    VStack(spacing: MonoSpacing.md) {
                        ErrorStateView(
                            title: "The Island could not start", message: "No display is available.",
                            retryTitle: "Retry", retry: {}
                        )
                        .padding(MonoSpacing.md)
                        .monoSurfaceLevel(.raised, radius: MonoRadius.md)
                        VStack(spacing: 0) {
                            PermissionStateRow(
                                title: "Calendar", rationale: "Shows your next event on the Island.",
                                symbol: "calendar", state: .granted, action: {}
                            )
                            .padding(MonoSpacing.md)
                            MonoSeparator(inset: MonoSpacing.md + 20 + MonoSpacing.md)
                            PermissionStateRow(
                                title: "Accessibility", rationale: "Lets MONO arrange windows.",
                                symbol: "accessibility", state: .denied, action: {}
                            )
                            .padding(MonoSpacing.md)
                            MonoSeparator(inset: MonoSpacing.md + 20 + MonoSpacing.md)
                            PermissionStateRow(
                                title: "Automation", rationale: "Reads what is playing in Music.",
                                symbol: "music.note", state: .notDetermined, actionTitle: "Request", action: {}
                            )
                            .padding(MonoSpacing.md)
                        }
                        .monoSurfaceLevel(.raised, radius: MonoRadius.md)
                    }
                }
            }
        }
    }
}

// MARK: - 10 Density

private struct DensityPage: View {
    let context: MonoSurfaceContext

    var body: some View {
        GalleryPage(
            title: "Density",
            summary: "The same content at compact, regular and comfortable: paddings, radii, row and control heights come from the environment.",
            context: context
        ) {
            HStack(alignment: .top, spacing: MonoSpacing.lg) {
                ForEach(MonoDensity.allCases, id: \.self) { density in
                    VStack(alignment: .leading, spacing: MonoSpacing.md) {
                        Text(verbatim: ".monoDensity(.\(density.rawValue))").monoText(.monoSmall, .secondary)
                        DensitySample().monoDensity(density)
                        DensityNumbers(metrics: MonoMetrics(density))
                    }
                    .frame(width: 286, alignment: .leading)
                }
            }
        }
    }
}

private struct DensitySample: View {
    @Environment(\.monoMetrics) private var metrics

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.groupSpacing) {
            HStack(spacing: metrics.itemSpacing) {
                MonoChip("All", isSelected: true) {}
                MonoChip("Text", isSelected: false) {}
                MonoChip("Links", isSelected: false) {}
            }
            MonoTile(action: {}) {
                HStack(spacing: metrics.itemSpacing + 2) {
                    MonoRingGauge(value: 0.42, size: metrics.rowLeadingSize + 4) { EmptyView() }
                    MonoMetric("CPU", value: "42", unit: "%")
                    Spacer(minLength: 0)
                    MonoSparkline([0.2, 0.3, 0.25, 0.5, 0.4, 0.6, 0.42], range: 0...1, style: .bars)
                        .frame(width: 44, height: metrics.rowLeadingSize)
                }
            }
            VStack(spacing: MonoSpacing.xxs) {
                MonoListRow(
                    title: Text(verbatim: "Design review"), subtitle: Text(verbatim: "Room 2"),
                    metadata: Text(verbatim: "14:00"), isSelected: true, action: {}
                ) { MonoRowIcon("calendar") }
                MonoListRow(
                    title: Text(verbatim: "Lunch with Aina"), subtitle: Text(verbatim: "Chez Mariette"),
                    metadata: Text(verbatim: "12:30"), isFavourite: true, action: {}
                ) { MonoRowIcon("fork.knife") }
            }
            HStack(spacing: metrics.itemSpacing) {
                Button("Allow Access") {}.buttonStyle(.mono(.primary))
                Button("Not Now") {}.buttonStyle(.mono(.secondary))
            }
        }
    }
}

private struct DensityNumbers: View {
    let metrics: MonoMetrics

    var body: some View {
        VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
            line("control", "\(Int(metrics.controlHeight)) / \(Int(metrics.controlHeightLarge))")
            line("row", "\(Int(metrics.rowHeight)) / \(Int(metrics.rowHeightTwoLine))")
            line("tile padding · radius", "\(Int(metrics.tilePadding)) · \(Int(metrics.tileRadius))")
            line("item · group · section", "\(Int(metrics.itemSpacing)) · \(Int(metrics.groupSpacing)) · \(Int(metrics.sectionSpacing))")
        }
        .padding(.top, MonoSpacing.sm)
    }

    private func line(_ name: String, _ value: String) -> some View {
        HStack(spacing: MonoSpacing.sm) {
            Text(verbatim: name).monoText(.caption, .secondary)
            Spacer(minLength: 0)
            Text(verbatim: value).monoText(.monoSmall, .secondary)
        }
    }
}

// MARK: - 11 Motion

private struct MotionPage: View {
    private let groups: [(String, [(MonoMotion, String, String)])] = [
        ("Feedback", [
            (.feedback, "feedback", "press, release"),
            (.hover, "hover", "pointer in and out"),
            (.selection, "selection", "selection, chip, toggle"),
            (.snappy, "snappy", "general control feedback (it. 01)"),
            (.scrub, "scrub", "value under the pointer"),
        ]),
        ("Transitions", [
            (.content, "content", "swap inside a surface"),
            (.transition, "transition", "main change of view or state"),
            (.panel, "panel", "Island and panels opening"),
            (.dismiss, "dismiss", "something leaving"),
            (.layout, "layout", "siblings making room"),
        ]),
        ("Events and values", [
            (.activity, "activity", "a live activity arriving"),
            (.event, "event", "an event announcing itself"),
            (.gauge, "gauge", "a reading changing, no overshoot"),
            (.ambient, "ambient", "one step of the level indicator"),
        ]),
    ]

    var body: some View {
        GalleryPage(
            title: "Motion",
            summary: "Every token as the curve of its spring from 0 to 1 over 800 ms. The dashed line is the target; anything above it is overshoot. Frame rate was not measured.",
            context: .standard
        ) {
            ForEach(groups, id: \.0) { title, tokens in
                GallerySection(title: title) {
                    HStack(alignment: .top, spacing: MonoSpacing.lg) {
                        ForEach(tokens, id: \.1) { motion, name, use in
                            SpringSpecimen(motion: motion, name: name, use: use)
                        }
                    }
                }
            }
            GallerySection(title: "Shared transitions", note: "each drawn at rest and at its starting phase; with Reduce Motion all four are a plain fade") {
                HStack(alignment: .top, spacing: MonoSpacing.xl) {
                    TransitionSpecimen(name: ".monoContentSwap", scale: 0.97, offset: .zero)
                    TransitionSpecimen(name: ".monoReveal(from: .top)", scale: 1, offset: CGSize(width: 0, height: -8))
                    TransitionSpecimen(name: ".monoScaleFade()", scale: 0.88, offset: .zero)
                    TransitionSpecimen(name: ".monoSlide(from: .trailing)", scale: 1, offset: CGSize(width: 16, height: 0))
                }
            }
            GallerySection(title: "Stagger", note: "monoStagger(index:isVisible:) — delay in ms per child: 35 ms a step, capped at 6 steps; no cascade with Reduce Motion") {
                StaggerSpecimen()
            }
        }
    }
}

private struct SpringSpecimen: View {
    let motion: MonoMotion
    let name: String
    let use: String
    @Environment(\.monoTheme) private var theme

    var body: some View {
        let spring = motion.parameters
        VStack(alignment: .leading, spacing: MonoSpacing.tight) {
            ZStack {
                MonoRadius.shape(MonoRadius.sm).fill(theme.surfaceRaised)
                SpringTargetLine().stroke(theme.textTertiary, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                SpringCurve(response: spring.response, damping: spring.dampingFraction)
                    .stroke(theme.textPrimary, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 164, height: 84)
            Text(verbatim: name).monoText(.bodyEmphasised)
            Text(verbatim: String(format: "%.0f ms · damping %.2f", spring.response * 1000, spring.dampingFraction))
                .monoText(.monoSmall, .secondary)
            Text(verbatim: String(format: "reduced: %.0f ms fade", motion.reducedDuration * 1000))
                .monoText(.monoSmall, .secondary)
            Text(verbatim: use).monoText(.caption, .secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 164, alignment: .leading)
    }
}

/// The level the spring settles on, at 70 % of the plot's height.
private struct SpringTargetLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let y = rect.maxY - rect.height * SpringCurve.targetHeight
        path.move(to: CGPoint(x: rect.minX, y: y))
        path.addLine(to: CGPoint(x: rect.maxX, y: y))
        return path
    }
}

/// Step response of a damped spring, the model behind `Animation.spring`.
private struct SpringCurve: Shape {
    let response: Double
    let damping: Double
    static let targetHeight: CGFloat = 0.7
    static let span: Double = 0.8

    func path(in rect: CGRect) -> Path {
        let omega = 2 * Double.pi / response
        var path = Path()
        let samples = 160
        for index in 0...samples {
            let time = Self.span * Double(index) / Double(samples)
            let value: Double
            if damping >= 1 {
                value = 1 - exp(-omega * time) * (1 + omega * time)
            } else {
                let damped = omega * (1 - damping * damping).squareRoot()
                value = 1 - exp(-damping * omega * time)
                    * (cos(damped * time) + damping * omega / damped * sin(damped * time))
            }
            let point = CGPoint(
                x: rect.minX + rect.width * CGFloat(index) / CGFloat(samples),
                y: rect.maxY - 6 - (rect.height - 6) * Self.targetHeight * CGFloat(value)
            )
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}

private struct TransitionSpecimen: View {
    let name: String
    let scale: CGFloat
    let offset: CGSize
    @Environment(\.monoTheme) private var theme

    var body: some View {
        Specimen(label: name) {
            ZStack {
                MonoRadius.shape(MonoRadius.sm)
                    .strokeBorder(theme.textTertiary, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .frame(width: 96, height: 48)
                    .scaleEffect(scale)
                    .offset(offset)
                MonoRadius.shape(MonoRadius.sm).fill(theme.fillPressed).frame(width: 96, height: 48)
            }
            .frame(width: 140, height: 76)
        }
    }
}

private struct StaggerSpecimen: View {
    @Environment(\.monoTheme) private var theme

    var body: some View {
        Specimen(label: "children 0…7") {
            HStack(alignment: .bottom, spacing: MonoSpacing.xs) {
                ForEach(0..<8, id: \.self) { index in
                    VStack(spacing: MonoSpacing.xxs) {
                        Text(verbatim: "\(Int(MonoStagger.delay(index: index) * 1000))")
                            .monoText(.footnote, .secondary)
                        MonoRadius.shape(MonoRadius.xs)
                            .fill(theme.fillPressed)
                            .frame(width: 22, height: 14 + CGFloat(MonoStagger.delay(index: index) * 180))
                    }
                }
            }
            .frame(height: 76, alignment: .bottom)
        }
    }
}

// MARK: - 12 Composition: the Island

/// The components assembled into an expanded Island, to judge how they sit
/// together on black. Specimen data; not the product's layout.
private struct IslandComposition: View {
    var body: some View {
        IslandCompositionBody()
            .padding(.horizontal, MonoSpacing.xl)
            .padding(.top, MonoSpacing.lg)
            .padding(.bottom, MonoSpacing.xl)
            .frame(width: 640)
            .background(Color.black)
            .monoSurfaceContext(.island)
            .monoDensity(.compact)
    }
}

private struct IslandCompositionBody: View {
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoMetrics) private var metrics

    private let cpu: [Double] = [0.18, 0.22, 0.2, 0.34, 0.3, 0.52, 0.47, 0.61, 0.4, 0.33, 0.38, 0.42]

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.groupSpacing + 2) {
            HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.snug) {
                Text(verbatim: "22:26").monoText(.metricLarge)
                Text(verbatim: "Tuesday, 22 December").monoText(.body, .secondary)
                Spacer()
                HStack(spacing: MonoSpacing.tight) {
                    MonoBatteryIndicator(level: 0.64, height: 11)
                    Text(verbatim: "64%").monoText(.metricMicro)
                }
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                MonoIconButton(symbol: "gearshape", label: "Open MONO Control", variant: .filled) {}
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            }
            HStack(alignment: .top, spacing: metrics.groupSpacing) {
                MonoTile(minHeight: 118) {
                    VStack(alignment: .leading, spacing: MonoSpacing.snug) {
                        HStack(spacing: MonoSpacing.snug) {
                            MonoArtwork(image: SpecimenArt.cover, size: 40)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(verbatim: "Paper Boats").monoText(.bodyEmphasised).lineLimit(1)
                                Text(verbatim: "The Example Band").monoText(.caption, .secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            MonoLevelIndicator(isPlaying: true).environment(\.monoReduceMotion, true)
                        }
                        HStack(spacing: MonoSpacing.sm) {
                            MonoTimeText(.duration(74))
                            MonoProgressBar(value: .constant(0.38))
                            MonoTimeText(.duration(194))
                        }
                        HStack {
                            Spacer()
                            MonoTransportControls(isPlaying: true, size: .compact, onPrevious: {}, onPlayPause: {}, onNext: {})
                            Spacer()
                        }
                    }
                }
                MonoTile(minHeight: 118) {
                    VStack(alignment: .leading, spacing: MonoSpacing.snug) {
                        HStack {
                            Text(verbatim: "Next").monoText(.overline, .secondary)
                            Spacer()
                            MonoStatusPill("In 12 min", tone: .caution, symbol: "clock")
                        }
                        HStack(alignment: .top, spacing: MonoSpacing.sm) {
                            Capsule().fill(Color(red: 0.35, green: 0.55, blue: 0.95)).frame(width: 3, height: 32)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(verbatim: "Design review").monoText(.bodyEmphasised).lineLimit(1)
                                Text(verbatim: "14:00 – 14:45 · Room 2").monoText(.metricMicro, .secondary).lineLimit(1)
                            }
                        }
                        HStack(alignment: .top, spacing: MonoSpacing.sm) {
                            Capsule().fill(Color(red: 0.95, green: 0.62, blue: 0.20)).frame(width: 3, height: 16)
                            Text(verbatim: "Call with Sam").monoText(.callout, .secondary).lineLimit(1)
                            Spacer(minLength: 0)
                            Text(verbatim: "16:30").monoText(.metricMicro, .secondary)
                        }
                    }
                }
            }
            HStack(alignment: .top, spacing: metrics.groupSpacing) {
                MonoTile(minHeight: 60, action: {}) {
                    HStack(spacing: MonoSpacing.sm) {
                        MonoMetric("CPU", value: "42", unit: "%")
                        Spacer(minLength: 0)
                        MonoSparkline(cpu, range: 0...1, style: .bars).frame(width: 52, height: 22)
                    }
                }
                MonoTile(minHeight: 60, action: {}) {
                    VStack(alignment: .leading, spacing: MonoSpacing.tight + 1) {
                        MonoMetric("Memory", value: "6.1", unit: "/ 8 GB")
                        MonoLinearMeter(value: 0.76, tone: MonoLoadLevel(fraction: 0.76).tone, height: 3)
                    }
                }
                MonoTile(minHeight: 60, action: {}) {
                    VStack(alignment: .leading, spacing: MonoSpacing.tight + 1) {
                        MonoMetric("Storage", value: "66", unit: "GB free")
                        MonoLinearMeter(value: 0.73, height: 3)
                    }
                }
            }
            HStack(spacing: MonoSpacing.lg) {
                MonoKeyHint(["⌃", "⌥", "I"], label: "Toggle Island")
                Spacer()
                MonoChip("Clipboard", symbol: "doc.on.clipboard", count: 12, isSelected: false) {}
                MonoChip("Focus", symbol: "moon.fill", isSelected: true) {}
            }
        }
    }
}

// MARK: - 13 Composition: a history panel

/// The components assembled into a clipboard history panel, in a standard
/// window context. Specimen data; not the product's layout.
private struct PanelComposition: View {
    @Environment(\.monoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: MonoSpacing.snug) {
                MonoSearchField("Search history", text: .constant(""))
                HStack(spacing: MonoSpacing.tight) {
                    MonoChip("All", count: 48, isSelected: true) {}
                    MonoChip("Text", isSelected: false) {}
                    MonoChip("Links", isSelected: false) {}
                    MonoChip("Images", isSelected: false) {}
                    MonoChip("Colours", isSelected: false) {}
                    Spacer(minLength: 0)
                    MonoIconButton(symbol: "star", label: "Favourites") {}
                }
            }
            .padding(MonoSpacing.md)
            MonoSeparator()
            VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                MonoSectionHeader("Today") { MonoCountBadge(5) }
                    .padding(.horizontal, MonoSpacing.snug)
                    .padding(.top, MonoSpacing.snug)
                    .padding(.bottom, MonoSpacing.xs)
                HistoryRows(selected: 1)
            }
            .padding(.horizontal, MonoSpacing.sm)
            .padding(.bottom, MonoSpacing.sm)
            MonoSeparator()
            HStack(spacing: MonoSpacing.lg) {
                MonoKeyHint(["↩"], label: "Copy")
                MonoKeyHint(["⌘", "F"], label: "Favourite")
                Spacer(minLength: 0)
                MonoCopiedMark(isPresented: .constant(true))
            }
            .padding(.horizontal, MonoSpacing.md)
            .frame(height: 40)
        }
        .frame(width: 460)
        .background(theme.background)
    }
}

// MARK: - Iteration 03: specimen data

/// Icons for the specimens. Icons of applications that ship with macOS are
/// read from the system; a drawn placeholder stands in when one is missing.
@MainActor
private enum SpecimenApps {
    static func icon(_ paths: String...) -> NSImage? {
        for path in paths where FileManager.default.fileExists(atPath: path) {
            return NSWorkspace.shared.icon(forFile: path)
        }
        return nil
    }

    static let safari = icon(
        "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app",
        "/Applications/Safari.app"
    )
    static let notes = icon("/System/Applications/Notes.app")
    static let terminal = icon("/System/Applications/Utilities/Terminal.app")
    static let calendar = icon("/System/Applications/Calendar.app")
    static let mail = icon("/System/Applications/Mail.app")
    static let settings = icon("/System/Applications/System Settings.app")
    static let document = NSWorkspace.shared.icon(for: .pdf)
    static let folder = NSWorkspace.shared.icon(for: .folder)
}

private func matched(_ text: String, _ offsets: Range<Int>...) -> [Range<String.Index>] {
    MonoMatchedText.ranges(in: text, offsets: offsets)
}

/// Rows with the moving highlight behind the one whose identifier is given.
private struct HighlightedRows<Content: View>: View {
    let selection: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .monoSelectionHighlight(selection)
    }
}

/// A flat stand-in for whatever is behind a floating panel.
private struct DeskBackdrop<Content: View>: View {
    var padding: CGFloat = MonoSpacing.xxl
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        content
            .padding(padding)
            .background(scheme == .dark ? Color(white: 0.11) : Color(white: 0.80))
    }
}

private enum SpecimenDisplays {
    static let builtIn = MonoDisplayDescriptor(
        id: "built-in", name: "Built-in",
        frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        visibleFrame: CGRect(x: 0, y: 72, width: 1512, height: 872)
    )
    /// To the right of the built-in display, top edges not aligned, Dock on
    /// its left edge.
    static let external = MonoDisplayDescriptor(
        id: "external", name: "Studio Display",
        frame: CGRect(x: 1512, y: -220, width: 2560, height: 1440),
        visibleFrame: CGRect(x: 1512, y: -220, width: 2560, height: 1415)
    )
    static let portrait = MonoDisplayDescriptor(
        id: "portrait", name: "Portrait",
        frame: CGRect(x: -1080, y: -300, width: 1080, height: 1920),
        visibleFrame: CGRect(x: -1080, y: -300, width: 1080, height: 1895)
    )
}

@MainActor
private enum SpecimenLayouts {
    static let all: [MonoLayoutPickerItem<String>] = [
        .init(id: "left", title: "Left half", shape: .leftHalf, keys: ["⌃", "⌥", "←"]),
        .init(id: "right", title: "Right half", shape: .rightHalf, keys: ["⌃", "⌥", "→"]),
        .init(id: "top", title: "Top half", shape: .topHalf, keys: ["⌃", "⌥", "↑"]),
        .init(id: "bottom", title: "Bottom half", shape: .bottomHalf, keys: ["⌃", "⌥", "↓"]),
        .init(id: "max", title: "Maximise", shape: .maximise, keys: ["⌃", "⌥", "↩"]),
        .init(id: "l3", title: "Left third", shape: .leftThird, keys: ["⌃", "⌥", "D"]),
        .init(id: "c3", title: "Centre third", shape: .centreThird, keys: ["⌃", "⌥", "F"]),
        .init(id: "r3", title: "Right third", shape: .rightThird, keys: ["⌃", "⌥", "G"]),
        .init(id: "l23", title: "Left two thirds", shape: .leftTwoThirds, keys: ["⌃", "⌥", "E"]),
        .init(id: "r23", title: "Right two thirds", shape: .rightTwoThirds, keys: ["⌃", "⌥", "T"]),
        .init(id: "tl", title: "Top left", shape: .topLeft, keys: ["⌃", "⌥", "U"]),
        .init(id: "tr", title: "Top right", shape: .topRight, keys: ["⌃", "⌥", "I"]),
        .init(id: "bl", title: "Bottom left", shape: .bottomLeft, keys: ["⌃", "⌥", "J"]),
        .init(id: "br", title: "Bottom right", shape: .bottomRight, keys: ["⌃", "⌥", "K"]),
        .init(id: "centre", title: "Centre", shape: .centre, keys: ["⌃", "⌥", "C"]),
    ]

    static func shape(_ id: String?) -> MonoLayoutShape {
        all.first { $0.id == id }?.shape ?? .maximise
    }
}

@MainActor
private enum SpecimenProfiles {
    static let writing: [MonoProfileAssignment] = [
        .init(id: "notes", appName: "Notes", icon: SpecimenApps.notes, shape: .leftTwoThirds, layoutTitle: "Left two thirds", displayName: "Built-in"),
        .init(id: "safari", appName: "Safari", icon: SpecimenApps.safari, shape: .rightThird, layoutTitle: "Right third", displayName: "Built-in"),
    ]
    static let desk: [MonoProfileAssignment] = [
        .init(id: "terminal", appName: "Terminal", icon: SpecimenApps.terminal, shape: .leftHalf, layoutTitle: "Left half", displayName: "Studio Display"),
        .init(id: "safari", appName: "Safari", icon: SpecimenApps.safari, shape: .rightHalf, layoutTitle: "Right half", displayName: "Studio Display"),
        .init(id: "mail", appName: "Mail", icon: SpecimenApps.mail, shape: .maximise, layoutTitle: "Maximise", displayName: "Built-in"),
        .init(id: "calendar", appName: "Calendar", icon: SpecimenApps.calendar, shape: .bottomRight, layoutTitle: "Bottom right", displayName: "Studio Display"),
    ]
    static let many: [MonoProfileAssignment] = desk + [
        .init(id: "notes", appName: "Notes", icon: SpecimenApps.notes, shape: .topLeft, layoutTitle: "Top left", displayName: "Built-in"),
        .init(id: "settings", appName: "System Settings", icon: SpecimenApps.settings, shape: .centre, layoutTitle: "Centre", displayName: "Built-in"),
        .init(id: "other", appName: "Preview", icon: nil, shape: .topRight, layoutTitle: "Top right", displayName: "Built-in"),
    ]

    static let partialReport: [MonoPlacementReportEntry] = [
        .init(id: "terminal", appName: "Terminal", icon: SpecimenApps.terminal, outcome: .placed),
        .init(id: "safari", appName: "Safari", icon: SpecimenApps.safari, outcome: .constrained,
              detail: Text(verbatim: "Its window cannot be narrower than 574 points: it is wider than the third.")),
        .init(id: "mail", appName: "Mail", icon: SpecimenApps.mail, outcome: .windowNotFound,
              detail: Text(verbatim: "Mail is running without an open window.")),
        .init(id: "calendar", appName: "Calendar", icon: SpecimenApps.calendar, outcome: .notRunning,
              detail: Text(verbatim: "MONO does not launch applications for a profile.")),
        .init(id: "notes", appName: "Notes", icon: SpecimenApps.notes, outcome: .failed,
              detail: Text(verbatim: "The window did not answer.")),
    ]
    static let completeReport: [MonoPlacementReportEntry] = [
        .init(id: "notes", appName: "Notes", icon: SpecimenApps.notes, outcome: .placed),
        .init(id: "safari", appName: "Safari", icon: SpecimenApps.safari, outcome: .placed),
    ]
    static let emptyReport: [MonoPlacementReportEntry] = [
        .init(id: "notes", appName: "Notes", icon: SpecimenApps.notes, outcome: .notRunning),
        .init(id: "safari", appName: "Safari", icon: SpecimenApps.safari, outcome: .notRunning),
    ]
}

// MARK: - 14 Palette: field and result rows

private struct PalettePage: View {
    let context: MonoSurfaceContext

    var body: some View {
        GalleryPage(
            title: "Palette: field and results",
            summary: "The field of a keyboard palette and the rows under it. One highlight travels between rows; matched characters are heavier, not coloured; a blocked result stays and says why.",
            context: context
        ) {
            GallerySection(title: "Field", note: "MonoPaletteField(text:prompt:size:symbol:scope:focusRequest:onCommand:) { MonoPaletteStatusView }") {
                HStack(alignment: .top, spacing: MonoSpacing.xl) {
                    VStack(alignment: .leading, spacing: MonoSpacing.md) {
                        field("empty: the prompt", "", status: .idle)
                        field("typed: result count", "saf", status: .count(9))
                        field("searching", "quarterly", status: .searching)
                        field("one result", "terminal", status: .count(1))
                    }
                    .frame(width: 436)
                    VStack(alignment: .leading, spacing: MonoSpacing.md) {
                        field("mode", "1284 × 3 / 12", status: .mode(title: "Calculator", symbol: "equal"))
                        field("nested level: esc goes back", "left", status: .count(3),
                              scope: [MonoPaletteScopeChip("Windows", symbol: "macwindow")])
                        field("two levels", "", status: .idle,
                              scope: [MonoPaletteScopeChip("Windows"), MonoPaletteScopeChip("Profiles")])
                        Specimen(label: ".regular, with a symbol — a panel with a list") {
                            MonoPaletteField(
                                text: .constant(""), prompt: "Search history", size: .regular, symbol: "magnifyingglass"
                            ) { MonoPaletteStatusView(.count(48)) }
                                .monoSurfaceLevel(.raised, radius: MonoRadius.md)
                        }
                    }
                    .frame(width: 436)
                }
            }
            GallerySection(title: "Result row states", note: "MonoResultRow(title:matches:subtitle:isFavourite:isSelected:availability:action:) { leading } trailing: { … }") {
                HStack(alignment: .top, spacing: MonoSpacing.xl) {
                    VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                        stateRow("rest", [])
                        stateRow("hover", .hovered)
                        stateRow("pressed", [.hovered, .pressed])
                    }
                    .frame(width: 436)
                    VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                        HighlightedRows(selection: "selected") {
                            stateRow("selected", [], isSelected: true)
                                .monoSelectionAnchor("selected")
                        }
                        HighlightedRows(selection: "selected") {
                            stateRow("selected + hover", .hovered, isSelected: true)
                                .monoSelectionAnchor("selected")
                        }
                        stateRow("disabled", [], availability: .disabled)
                    }
                    .frame(width: 436)
                }
            }
            GallerySection(title: "Unavailable, and explained", note: "availability: .blocked(reason) · .needsPermission(reason) · .failed(reason) — the row keeps its height and can still be selected") {
                HStack(alignment: .top, spacing: MonoSpacing.xl) {
                    VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                        MonoResultRow(
                            title: "Clear Clipboard History", matches: matched("Clear Clipboard History", 0..<2),
                            availability: .blocked(Text(verbatim: "Clipboard is off. Turn it on in MONO Control."))
                        ) { MonoResultIcon(symbol: "trash") }
                        MonoResultRow(
                            title: "Left Half", matches: matched("Left Half", 0..<2),
                            availability: .needsPermission(Text(verbatim: "Placing windows needs the Accessibility permission."))
                        ) { MonoResultIcon(symbol: "rectangle.lefthalf.filled") }
                        MonoResultRow(
                            title: "Budget 2026.pdf", matches: matched("Budget 2026.pdf", 0..<2),
                            availability: .failed(Text(verbatim: "The file was moved or deleted."))
                        ) { MonoResultIcon(image: SpecimenApps.document) }
                    }
                    .frame(width: 436)
                    VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                        HighlightedRows(selection: "blocked") {
                            MonoResultRow(
                                title: "Clear Clipboard History", isSelected: true,
                                availability: .blocked(Text(verbatim: "Clipboard is off. Turn it on in MONO Control."))
                            ) { MonoResultIcon(symbol: "trash") }
                                .monoSelectionAnchor("blocked")
                        }
                        HighlightedRows(selection: "permission") {
                            MonoResultRow(
                                title: "Left Half", isSelected: true,
                                availability: .needsPermission(Text(verbatim: "Placing windows needs the Accessibility permission."))
                            ) { MonoResultIcon(symbol: "rectangle.lefthalf.filled") }
                                .monoSelectionAnchor("permission")
                        }
                        Text(verbatim: "selected: a blocked row has no Return cap; a missing permission has one (Return asks for it)")
                            .monoText(.monoSmall, .secondary)
                            .padding(.top, MonoSpacing.xs)
                    }
                    .frame(width: 436)
                }
            }
            GallerySection(title: "Row content", note: "MonoResultIcon(image:) · MonoResultIcon(symbol:) · .mono — MonoResultKindLabel · ShortcutBadge · favourite") {
                HStack(alignment: .top, spacing: MonoSpacing.xl) {
                    VStack(alignment: .leading, spacing: 0) {
                        MonoResultSectionHeader("Top hit")
                        HighlightedRows(selection: "safari") { ContentRows() }
                    }
                    .frame(width: 436)
                    VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                        Text(verbatim: "compact density — one line").monoText(.monoSmall, .secondary)
                        HighlightedRows(selection: "safari") { ContentRows() }
                            .monoDensity(.compact)
                        Text(verbatim: "icon not loaded yet — same size").monoText(.monoSmall, .secondary)
                            .padding(.top, MonoSpacing.sm)
                        MonoResultRow(title: "Preview", subtitle: "/System/Applications") {
                            MonoResultIcon(image: nil)
                        } trailing: { MonoResultKindLabel("Application") }
                    }
                    .frame(width: 436)
                }
            }
            GallerySection(title: "Matched characters and section headers", note: "MonoMatchedText(_:matches:) — semibold on regular, one colour · MonoResultSectionHeader(_:count:)") {
                HStack(alignment: .top, spacing: MonoSpacing.xl) {
                    VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                        MonoMatchedText("Safari Technology Preview", matches: matched("Safari Technology Preview", 0..<3))
                        MonoMatchedText("System Settings", matches: matched("System Settings", 0..<1, 7..<8, 9..<10))
                        MonoMatchedText("Quarterly figures, final version.numbers", matches: matched("Quarterly figures, final version.numbers", 10..<17))
                        MonoMatchedText("No match: every character at the regular weight")
                        MonoMatchedText("Toggle the Island", matches: matched("Toggle the Island", 11..<17), style: .title2)
                    }
                    .frame(width: 436, alignment: .leading)
                    VStack(alignment: .leading, spacing: 0) {
                        MonoResultSectionHeader("Top hit")
                        MonoResultSectionHeader("Applications", count: 3)
                        MonoResultSectionHeader("Commands", count: 12)
                        MonoResultSectionHeader("Files", count: 48)
                        MonoResultSectionHeader("Calculator")
                        MonoResultSectionHeader("Recent")
                        MonoResultSectionHeader("Favourites", count: 5)
                    }
                    .frame(width: 436)
                }
            }
        }
    }

    private func field(
        _ label: String, _ text: String, status: MonoPaletteStatus, scope: [MonoPaletteScopeChip] = []
    ) -> some View {
        Specimen(label: label) {
            MonoPaletteField(text: .constant(text), prompt: "Search or type a command", scope: scope) {
                MonoPaletteStatusView(status)
            }
            .monoSurfaceLevel(.raised, radius: MonoRadius.lg)
        }
    }

    private func stateRow(
        _ label: String, _ override: MonoInteractionOverride, isSelected: Bool = false,
        availability: MonoResultAvailability = .available
    ) -> some View {
        MonoResultRow(
            title: "Safari", matches: matched("Safari", 0..<3), subtitle: label,
            isSelected: isSelected, availability: availability, action: {}
        ) {
            MonoResultIcon(image: SpecimenApps.safari)
        } trailing: {
            MonoResultKindLabel("Application")
        }
        .monoInteractionOverride(override)
    }
}

private struct ContentRows: View {
    var body: some View {
        MonoResultRow(
            title: "Safari", matches: matched("Safari", 0..<3), subtitle: "/Applications",
            isFavourite: true, isSelected: true
        ) { MonoResultIcon(image: SpecimenApps.safari) } trailing: { MonoResultKindLabel("Application") }
            .monoSelectionAnchor("safari")
        MonoResultRow(
            title: "Toggle the Island", subtitle: "Island"
        ) { MonoResultIcon.mono } trailing: { ShortcutBadge(["⌃", "⌥", "I"]) }
        MonoResultRow(
            title: "Left Half", subtitle: "Windows"
        ) { MonoResultIcon(symbol: "rectangle.lefthalf.filled") } trailing: { ShortcutBadge(["⌃", "⌥", "←"]) }
        MonoResultRow(
            title: "Safari notes — meeting of 12 December.pdf",
            matches: matched("Safari notes — meeting of 12 December.pdf", 0..<3),
            subtitle: "~/Documents/Projects/Atelier/Notes and minutes/2026/December"
        ) { MonoResultIcon(image: SpecimenApps.document) } trailing: { MonoResultKindLabel("PDF") }
        MonoResultRow(
            title: "Projects", subtitle: "~/Documents"
        ) { MonoResultIcon(image: SpecimenApps.folder) } trailing: { MonoResultKindLabel("Folder") }
        MonoResultRow(title: "Open MONO Control") { MonoResultIcon(symbol: "gearshape") }
    }
}

// MARK: - 15 Palette: calculator, actions, states, footer

private struct PaletteParts: View {
    let context: MonoSurfaceContext

    static let actions: [MonoActionMenuItem] = [
        .init(id: "open", title: "Open", symbol: "arrow.up.forward.app", keys: ["↩"]),
        .init(id: "reveal", title: "Show in Finder", symbol: "folder", keys: ["⌘", "↩"]),
        .init(id: "path", title: "Copy Path", symbol: "doc.on.doc", keys: ["⌘", "⇧", "C"]),
        .init(id: "favourite", title: "Add to Favourites", symbol: "star", keys: ["⌘", "D"], startsGroup: true),
        .init(id: "hide", title: "Hide from Results", symbol: "eye.slash", isEnabled: false),
        .init(id: "forget", title: "Remove from Recent Items", symbol: "trash", keys: ["⌘", "⌫"], isDestructive: true, startsGroup: true),
    ]

    var body: some View {
        GalleryPage(
            title: "Palette: calculator, actions, states",
            summary: "What a palette shows besides rows: a calculation, the secondary actions of the selection, the states of its results area, and its footer of key hints.",
            context: context
        ) {
            GallerySection(title: "Calculator result", note: "MonoCalculatorResult(expression:outcome:isSelected:isCopied:onCopy:) — one height, valid or not") {
                HStack(alignment: .top, spacing: MonoSpacing.xl) {
                    VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                        calc("value", "(1284 × 3) ÷ 12", .value("321"))
                        calc("selected: Return copies", "18.5 % of 2 460", .value("455,1"), isSelected: true)
                        calc("copied", "2^32", .value("4 294 967 296"), isCopied: true)
                    }
                    .frame(width: 436)
                    VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                        calc("a long value truncates in the middle", "99999999999 × 99999999999 × 99999999", .value("999 999 989 990 000 000 009 999 999 900 001"))
                        calc("unfinished: said calmly, and where", "(1284 × 3", .invalid(
                            reason: Text(verbatim: "A parenthesis is not closed"),
                            at: "(1284 × 3".startIndex..<"(1284 × 3".index(after: "(1284 × 3".startIndex)
                        ))
                        calc("no value", "12 ÷ 0", .invalid(reason: Text(verbatim: "Division by zero has no result"), at: nil))
                    }
                    .frame(width: 436)
                }
            }
            GallerySection(title: "Secondary actions", note: "MonoActionMenu(subject:items:selection:onActivate:) — shown with monoPalettePopover(isPresented:)") {
                HStack(alignment: .top, spacing: MonoSpacing.xl) {
                    Specimen(label: "selection on the first action") {
                        MonoActionMenu(subject: "Safari", items: Self.actions, selection: "open") { _ in }
                    }
                    Specimen(label: "selection further down") {
                        MonoActionMenu(subject: "Budget 2026.pdf", items: Self.actions, selection: "favourite") { _ in }
                    }
                    Specimen(label: "on the destructive action") {
                        MonoActionMenu(items: Self.actions, selection: "forget") { _ in }
                    }
                }
                .padding(.bottom, MonoSpacing.md)
            }
            GallerySection(title: "States of the results area", note: "MonoPaletteStateView(.empty | .loading | .noResults | .error | .permissionNeeded) — all \(Int(MonoPaletteLayout.stateHeight)) points high") {
                let columns = [GridItem(.fixed(284)), GridItem(.fixed(284)), GridItem(.fixed(284))]
                LazyVGrid(columns: columns, alignment: .leading, spacing: MonoSpacing.lg) {
                    state("empty query, nothing recent", .empty(
                        title: "Nothing recent yet",
                        message: "Applications and commands you use appear here.", symbol: "clock"
                    ))
                    state("loading (first search only)", .loading)
                    state("no result", .noResults(query: "qzx"))
                    state("error", .error(detail: "The file index is not available.", retry: {}))
                    state("error without retry", .error(detail: "The file index is not available.", retry: nil))
                    state("permission needed: one action", .permissionNeeded(
                        title: "Files are not searched",
                        message: "Searching your documents needs access to the folders you choose.",
                        actionTitle: "Choose Folders", action: {}
                    ))
                }
            }
            GallerySection(title: "Footer", note: "MonoPaletteFooter { MonoKeyHint… } trailing: { … } — \(Int(MonoPaletteLayout.footerHeight)) points") {
                VStack(alignment: .leading, spacing: MonoSpacing.md) {
                    Specimen(label: "a result is selected") {
                        MonoPaletteFooter {
                            MonoKeyHint(["↩"], label: "Open")
                            MonoKeyHint(["⌘", "K"], label: "Actions")
                            MonoKeyHint(["⌘", "D"], label: "Favourite")
                        } trailing: { MonoKeyHint(["esc"], label: "Close") }
                            .monoSurfaceLevel(.raised, radius: MonoRadius.md)
                    }
                    Specimen(label: "in a nested level; a confirmation in the trailing slot") {
                        MonoPaletteFooter {
                            MonoKeyHint(["↩"], label: "Place")
                            MonoKeyHint(["esc"], label: "Back")
                        } trailing: {
                            MonoTransientConfirmation(.constant(MonoConfirmation("Placed left half")))
                        }
                        .monoSurfaceLevel(.raised, radius: MonoRadius.md)
                    }
                }
                .frame(width: 640)
            }
        }
    }

    private func calc(
        _ label: String, _ expression: String, _ outcome: MonoCalculatorResult.Outcome,
        isSelected: Bool = false, isCopied: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
            HighlightedRows(selection: isSelected ? "calc" : nil) {
                MonoCalculatorResult(
                    expression: expression, outcome: outcome, isSelected: isSelected,
                    isCopied: .constant(isCopied), onCopy: {}
                )
                .monoSelectionAnchor("calc")
            }
            Text(verbatim: label).monoText(.monoSmall, .secondary).padding(.leading, MonoSpacing.snug)
        }
    }

    private func state(_ label: String, _ state: MonoPaletteState) -> some View {
        Specimen(label: label) {
            MonoPaletteStateView(state)
                .frame(width: 284)
                .monoSurfaceLevel(.raised, radius: MonoRadius.md)
        }
    }
}

// MARK: - 16 Layouts

private struct LayoutsPage: View {
    let context: MonoSurfaceContext
    @Environment(\.colorScheme) private var scheme

    private static let presets: [(String, MonoLayoutShape)] = [
        ("leftHalf", .leftHalf), ("rightHalf", .rightHalf), ("topHalf", .topHalf), ("bottomHalf", .bottomHalf),
        ("leftThird", .leftThird), ("centreThird", .centreThird), ("rightThird", .rightThird),
        ("leftTwoThirds", .leftTwoThirds), ("rightTwoThirds", .rightTwoThirds),
        ("topLeft", .topLeft), ("topRight", .topRight), ("bottomLeft", .bottomLeft), ("bottomRight", .bottomRight),
        ("centre", .centre), ("maximise", .maximise),
        ("custom", MonoLayoutShape(x: 0.1, y: 0.3, width: 0.45, height: 0.6)),
        ("two regions", MonoLayoutShape([CGRect(x: 0, y: 0, width: 0.6, height: 1), CGRect(x: 0.6, y: 0, width: 0.4, height: 0.5)])),
    ]

    var body: some View {
        GalleryPage(
            title: "Layouts",
            summary: "A layout is a region of a screen, and that is all that is drawn: glyphs from 16 to 64 points, a picker, the displays as they are arranged, and the overlay that shows the destination on the real screen.",
            context: context
        ) {
            GallerySection(title: "Layout glyph", note: "MonoLayoutGlyph(_ shape:size:emphasis:) — unit rectangles, origin top left") {
                VStack(alignment: .leading, spacing: MonoSpacing.lg) {
                    ForEach([16, 20, 32, 44, 64], id: \.self) { size in
                        HStack(alignment: .center, spacing: size >= 44 ? MonoSpacing.md : MonoSpacing.lg) {
                            Text(verbatim: "\(size)").monoText(.monoSmall, .secondary).frame(width: 24, alignment: .leading)
                            ForEach(Array(Self.presets.prefix(size >= 64 ? 11 : (size >= 44 ? 15 : 17)).enumerated()), id: \.offset) { _, preset in
                                MonoLayoutGlyph(preset.1, size: CGFloat(size))
                            }
                        }
                    }
                    HStack(alignment: .top, spacing: MonoSpacing.xl) {
                        ForEach(Array([
                            ("rest", MonoLayoutGlyphEmphasis.rest, true), ("hover", .hover, true),
                            ("selected", .selected, true), ("disabled", .rest, false),
                        ].enumerated()), id: \.offset) { _, state in
                            Specimen(label: state.0) {
                                HStack(spacing: MonoSpacing.md) {
                                    MonoLayoutGlyph(.leftTwoThirds, size: 16, emphasis: state.1)
                                    MonoLayoutGlyph(.leftTwoThirds, size: 32, emphasis: state.1)
                                    MonoLayoutGlyph(.topRight, size: 64, emphasis: state.1)
                                }
                                .disabled(!state.2)
                            }
                        }
                        Specimen(label: "onProminent") {
                            HStack(spacing: MonoSpacing.md) {
                                MonoLayoutGlyph(.leftTwoThirds, size: 16, emphasis: .onProminent)
                                MonoLayoutGlyph(.topRight, size: 32, emphasis: .onProminent)
                            }
                            .padding(MonoSpacing.sm)
                            .background(MonoTheme(context).prominentFill, in: MonoRadius.shape(MonoRadius.sm))
                        }
                    }
                }
            }
            GallerySection(title: "Layout picker", note: "MonoLayoutPicker(items:selection:columns:onHover:onActivate:) · MonoLayoutPicker.selection(from:moving:in:columns:)") {
                HStack(alignment: .top, spacing: MonoSpacing.xl) {
                    Specimen(label: "5 columns, selection on “Left two thirds”") {
                        MonoLayoutPicker(items: SpecimenLayouts.all, selection: "l23", columns: 5) { _ in }
                            .frame(width: 540)
                    }
                    Specimen(label: "3 columns, short last row, one disabled, no shortcuts") {
                        MonoLayoutPicker(
                            items: [
                                .init(id: "left", title: "Left half", shape: .leftHalf),
                                .init(id: "right", title: "Right half", shape: .rightHalf),
                                .init(id: "max", title: "Maximise", shape: .maximise),
                                .init(id: "next", title: "Next display", shape: .centre, isEnabled: false),
                                .init(id: "centre", title: "Centre", shape: .centre),
                            ],
                            selection: "right", columns: 3
                        ) { _ in }
                        .frame(width: 300)
                    }
                }
            }
            GallerySection(title: "Displays", note: "MonoDisplayArrangement(displays:targets:height:) — frames and usable areas as NSScreen gives them") {
                HStack(alignment: .top, spacing: MonoSpacing.xl) {
                    Specimen(label: "one display: menu bar and Dock insets") {
                        MonoDisplayArrangement(
                            displays: [SpecimenDisplays.builtIn],
                            targets: [MonoDisplayTarget(displayID: "built-in", shape: .leftTwoThirds)]
                        )
                        .frame(width: 250)
                    }
                    Specimen(label: "two displays, as arranged; target on the second") {
                        MonoDisplayArrangement(
                            displays: [SpecimenDisplays.builtIn, SpecimenDisplays.external],
                            targets: [MonoDisplayTarget(displayID: "external", shape: .topRight)]
                        )
                        .frame(width: 300)
                    }
                    Specimen(label: "three displays, a profile's targets") {
                        MonoDisplayArrangement(
                            displays: [SpecimenDisplays.portrait, SpecimenDisplays.builtIn, SpecimenDisplays.external],
                            targets: [
                                MonoDisplayTarget(displayID: "external", shape: .leftHalf),
                                MonoDisplayTarget(displayID: "external", shape: .rightHalf),
                                MonoDisplayTarget(displayID: "built-in", shape: .maximise),
                            ]
                        )
                        .frame(width: 300)
                    }
                }
            }
            GallerySection(title: "Placement overlay", note: "MonoPlacementOverlay(target:generation:) — hosted in a click-through window over the display; here over stand-in content") {
                HStack(alignment: .top, spacing: MonoSpacing.xl) {
                    Specimen(label: "over light and dark content") {
                        overlayStage(target: CGRect(x: 0, y: 0, width: 210, height: 196))
                    }
                    Specimen(label: "Reduce Transparency: the line alone") {
                        overlayStage(target: CGRect(x: 210, y: 0, width: 210, height: 98))
                            .environment(\.monoReduceTransparency, true)
                    }
                }
            }
        }
    }

    /// Stand-in screen content: a light window and a dark one side by side.
    private func overlayStage(target: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(0..<7, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 2).fill(Color.black.opacity(0.55))
                            .frame(width: index % 3 == 2 ? 90 : 170, height: 6)
                    }
                }
                .padding(20)
                .frame(width: 210, height: 196, alignment: .topLeading)
                .background(Color(white: 0.96))
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(0..<7, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.6))
                            .frame(width: index % 3 == 1 ? 80 : 160, height: 6)
                    }
                }
                .padding(20)
                .frame(width: 210, height: 196, alignment: .topLeading)
                .background(Color(white: 0.10))
            }
            MonoPlacementOverlay(target: target)
        }
        .frame(width: 420, height: 196)
        .clipShape(MonoRadius.shape(MonoRadius.sm))
    }
}

// MARK: - 17 Profiles

private struct ProfilesPage: View {
    let context: MonoSurfaceContext

    var body: some View {
        GalleryPage(
            title: "Work profiles",
            summary: "A profile maps applications to layouts on displays. Its row shows what it places; its editor lists the assignments; its report says what happened to each application, partial failures included.",
            context: context
        ) {
            GallerySection(title: "Profile row", note: "MonoProfileRow(name:assignments:isSelected:action:) { trailing }") {
                HStack(alignment: .top, spacing: MonoSpacing.xl) {
                    VStack(spacing: MonoSpacing.xxs) {
                        HighlightedRows(selection: "desk") {
                            MonoProfileRow(name: "Writing", assignments: SpecimenProfiles.writing) {
                                ShortcutBadge(["⌃", "⌥", "1"])
                            }
                            MonoProfileRow(name: "Desk, two displays", assignments: SpecimenProfiles.desk, isSelected: true) {
                                ShortcutBadge(["⌃", "⌥", "2"])
                            }
                            .monoSelectionAnchor("desk")
                            MonoProfileRow(name: "Everything", assignments: SpecimenProfiles.many)
                        }
                    }
                    .frame(width: 436)
                    VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                        MonoProfileRow(name: "hover", assignments: SpecimenProfiles.writing, action: {})
                            .monoInteractionOverride(.hovered)
                        MonoProfileRow(name: "pressed", assignments: SpecimenProfiles.writing, action: {})
                            .monoInteractionOverride([.hovered, .pressed])
                        MonoProfileRow(name: "disabled", assignments: SpecimenProfiles.writing, action: {})
                            .disabled(true)
                    }
                    .frame(width: 436)
                }
            }
            GallerySection(title: "Profile editor", note: "MonoProfileEditor(assignments:onPickLayout:onPickDisplay:onRemove:onAdd:) · MonoProfileAssignmentRow") {
                HStack(alignment: .top, spacing: MonoSpacing.xl) {
                    MonoProfileEditor(
                        assignments: SpecimenProfiles.desk,
                        onPickLayout: { _ in }, onPickDisplay: { _ in }, onRemove: { _ in }, onAdd: {}
                    )
                    .frame(width: 560)
                    MonoProfileEditor(
                        assignments: [], onPickLayout: { _ in }, onPickDisplay: { _ in }, onRemove: { _ in }, onAdd: {}
                    )
                    .frame(width: 312)
                }
            }
            GallerySection(title: "Placement report", note: "MonoPlacementReport(profileName:entries:) · MonoPlacementOutcome · MonoPlacementSummary") {
                HStack(alignment: .top, spacing: MonoSpacing.xl) {
                    Specimen(label: "partial: every outcome, each with a word and a glyph") {
                        MonoPlacementReport(profileName: "Desk, two displays", entries: SpecimenProfiles.partialReport)
                            .frame(width: 436)
                    }
                    VStack(alignment: .leading, spacing: MonoSpacing.lg) {
                        Specimen(label: "complete") {
                            MonoPlacementReport(profileName: "Writing", entries: SpecimenProfiles.completeReport)
                                .frame(width: 436)
                        }
                        Specimen(label: "nothing placed") {
                            MonoPlacementReport(profileName: "Writing", entries: SpecimenProfiles.emptyReport)
                                .frame(width: 436)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 18 Panels: elevation, confirmations, errors

private struct PanelsPage: View {
    let context: MonoSurfaceContext

    var body: some View {
        GalleryPage(
            title: "Panels, confirmations, errors",
            summary: "Three levels of elevation and one keyboard surface at a time. What MONO says after an action is short-lived and never blocks; a destructive action is confirmed where it was asked for, and cancelling is the default.",
            context: context
        ) {
            GallerySection(title: "Elevation", note: "monoElevated(.ambient | .panel | .popover) — the panel level is the system material; drawn here opaque, as with Reduce Transparency") {
                HStack(alignment: .top, spacing: MonoSpacing.xxl) {
                    ForEach(Array([
                        ("ambient", MonoElevation.ambient, "Island, placement overlay. Never takes the keyboard."),
                        ("panel", .panel, "Palette, layout picker, history panel. One at a time."),
                        ("popover", .popover, "Inside a panel, in its window: the actions menu."),
                    ].enumerated()), id: \.offset) { _, level in
                        VStack(alignment: .leading, spacing: MonoSpacing.xs) {
                            Text(verbatim: level.0).monoText(.headline)
                            Text(verbatim: level.2).monoText(.caption, .secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(MonoSpacing.lg)
                        .frame(width: 240, height: 96, alignment: .topLeading)
                        .monoElevated(level.1)
                        .environment(\.monoReduceTransparency, true)
                    }
                }
                .padding(.vertical, MonoSpacing.md)
            }
            GallerySection(title: "One surface asked for while another is on screen", note: "MonoPanelStacking.relation(presenting:over:)") {
                StackingTable()
            }
            GallerySection(title: "Transient confirmation", note: "MonoTransientConfirmation($confirmation) · MonoConfirmationMark — 1.4 s, then it clears its binding") {
                HStack(spacing: MonoSpacing.lg) {
                    MonoConfirmationMark(MonoConfirmation("Copied"))
                    MonoConfirmationMark(MonoConfirmation("Placed left half"))
                    MonoConfirmationMark(MonoConfirmation.profileApplied(placed: 4, of: 4))
                    MonoConfirmationMark(MonoConfirmation.profileApplied(placed: 3, of: 4))
                    Text(verbatim: "partial is never drawn as a success").monoText(.monoSmall, .secondary)
                }
            }
            GallerySection(title: "Contextual error", note: "MonoInlineError(reason, actionTitle:action:) — next to what failed; in a list, MonoResultRow(availability: .failed)") {
                HStack(alignment: .top, spacing: MonoSpacing.xl) {
                    VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                        MonoInlineError(Text(verbatim: "Safari could not be moved: its window did not answer."), actionTitle: "Try Again") {}
                        MonoInlineError(Text(verbatim: "The profile “Desk” was deleted."))
                    }
                    .frame(width: 436)
                    VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                        MonoResultRow(
                            title: "Budget 2026.pdf",
                            availability: .failed(Text(verbatim: "The file was moved or deleted."))
                        ) { MonoResultIcon(image: SpecimenApps.document) }
                        Text(verbatim: "the same, inside the row that failed").monoText(.monoSmall, .secondary)
                            .padding(.leading, MonoSpacing.snug)
                    }
                    .frame(width: 436)
                }
            }
            GallerySection(title: "Destructive action, confirmed in place", note: "MonoDestructiveConfirmation(question, consequence:confirmTitle:…) — replaces the row; Return cancels") {
                HStack(alignment: .top, spacing: MonoSpacing.xl) {
                    VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                        MonoResultRow(title: "Toggle the Island", subtitle: "Island") { MonoResultIcon.mono }
                        MonoDestructiveConfirmation(
                            Text(verbatim: "Clear the clipboard history?"),
                            consequence: Text(verbatim: "48 items are deleted. Favourites are kept."),
                            confirmTitle: "Clear", drawsSelection: true, onConfirm: {}, onCancel: {}
                        )
                        MonoResultRow(title: "Pause Clipboard Capture", subtitle: "Clipboard") {
                            MonoResultIcon(symbol: "pause")
                        }
                    }
                    .frame(width: 540)
                    VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                        Text(verbatim: "compact density").monoText(.monoSmall, .secondary)
                        MonoDestructiveConfirmation(
                            Text(verbatim: "Delete the profile “Desk”?"),
                            symbol: "trash", confirmTitle: "Delete", drawsSelection: true, onConfirm: {}, onCancel: {}
                        )
                        .monoDensity(.compact)
                    }
                    .frame(width: 332)
                }
            }
            GallerySection(title: "Motion for keyboard surfaces", note: "names for existing springs — no new value; not observed in motion") {
                VStack(alignment: .leading, spacing: MonoSpacing.tight) {
                    ForEach(Array([
                        ("paletteOpen", MonoMotion.paletteOpen, "hover", "A palette appears: fade and 6 points of rise. Ready before the second keystroke."),
                        ("paletteClose", .paletteClose, "feedback", "A palette leaves: fade only. At once when it launched something."),
                        ("cursor", .cursor, "scrub", "The selection highlight follows the arrow keys, on a Core Animation layer."),
                        ("preview", .preview, "selection", "A layout preview glides to another region."),
                    ].enumerated()), id: \.offset) { _, token in
                        HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.md) {
                            Text(verbatim: ".\(token.0)").monoText(.mono).frame(width: 110, alignment: .leading)
                            Text(verbatim: "= .\(token.2)").monoText(.mono, .secondary).frame(width: 96, alignment: .leading)
                            Text(verbatim: "\(Int(token.1.parameters.response * 1000)) ms · damping \(String(format: "%.2f", token.1.parameters.dampingFraction))")
                                .monoText(.metricSmall, .secondary).frame(width: 150, alignment: .leading)
                            Text(verbatim: token.3).monoText(.caption, .secondary)
                        }
                    }
                }
            }
        }
    }
}

private struct StackingTable: View {
    private let kinds: [MonoSurfaceKind] = [.island, .placementOverlay, .palette, .layoutPicker, .historyPanel, .actionMenu]

    var body: some View {
        VStack(alignment: .leading, spacing: MonoSpacing.tight) {
            HStack(spacing: 0) {
                Text(verbatim: "asked for ↓   on screen →").monoText(.monoSmall, .secondary)
                    .frame(width: 170, alignment: .leading)
                ForEach(kinds, id: \.self) { kind in
                    Text(verbatim: kind.rawValue).monoText(.monoSmall, .secondary).frame(width: 120, alignment: .leading)
                }
            }
            ForEach(kinds, id: \.self) { new in
                HStack(spacing: 0) {
                    Text(verbatim: new.rawValue).monoText(.mono).frame(width: 170, alignment: .leading)
                    ForEach(kinds, id: \.self) { current in
                        cell(MonoPanelStacking.relation(presenting: new, over: current))
                            .frame(width: 120, alignment: .leading)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func cell(_ relation: MonoSurfaceRelation) -> some View {
        switch relation {
        case .coexist: Text(verbatim: "coexist").monoText(.caption, .secondary)
        case .replace: Text(verbatim: "replace").monoText(.captionEmphasised)
        case .nest: Text(verbatim: "nest inside").monoText(.captionEmphasised)
        case .refuse: Text(verbatim: "—").monoText(.caption, .tertiary)
        }
    }
}

// MARK: - 19 Composition: a Command palette

/// The palette components assembled into a Command palette. Specimen data.
/// The surface is drawn opaque (Reduce Transparency): materials are not
/// reproduced off screen.
private struct CommandComposition: View {
    enum Variant { case results, empty, noResults, calculator, actions, confirm }
    let variant: Variant

    private var query: String {
        switch variant {
        case .results, .actions: "saf"
        case .empty: ""
        case .noResults: "qzx"
        case .calculator: "1284 × 3 / 12"
        case .confirm: "clear"
        }
    }

    private var selection: String? {
        switch variant {
        case .results, .actions: "safari"
        case .empty: "island"
        case .noResults: nil
        case .calculator: "calc"
        case .confirm: "confirm"
        }
    }

    var body: some View {
        DeskBackdrop {
            MonoPalettePanel(
                selection: selection,
                resultsHeight: MonoPaletteLayout.resultsHeightRange(usableHeight: 944, chromeHeight: 92)
            ) {
                MonoPaletteField(text: .constant(query), prompt: "Search or type a command") {
                    switch variant {
                    case .calculator: MonoPaletteStatusView(.mode(title: "Calculator", symbol: "equal"))
                    case .confirm: MonoPaletteStatusView(.count(2))
                    case .results, .actions: MonoPaletteStatusView(.count(8))
                    case .empty, .noResults: MonoPaletteStatusView(.idle)
                    }
                }
            } content: {
                VStack(spacing: 0) {
                    switch variant {
                    case .results, .actions: results
                    case .empty: emptyQuery
                    case .noResults: MonoPaletteStateView(.noResults(query: query))
                    case .calculator: calculator
                    case .confirm: confirm
                    }
                }
            } footer: {
                MonoPaletteFooter {
                    switch variant {
                    case .results:
                        MonoKeyHint(["↩"], label: "Open")
                        MonoKeyHint(["⌘", "K"], label: "Actions")
                        MonoKeyHint(["⌘", "D"], label: "Favourite")
                    case .empty:
                        MonoKeyHint(["↩"], label: "Run")
                        MonoKeyHint(["⌘", "K"], label: "Actions")
                        MonoKeyHint(["↑", "↓"], label: "Choose")
                    case .noResults:
                        MonoKeyHint(["⌫"], label: "Edit the Search")
                    case .actions:
                        MonoKeyHint(["↩"], label: "Open")
                        MonoKeyHint(["↑", "↓"], label: "Choose")
                    case .calculator:
                        MonoKeyHint(["↩"], label: "Copy Result")
                        MonoKeyHint(["⌘", "K"], label: "Actions")
                    case .confirm:
                        MonoKeyHint(["↩"], label: "Cancel")
                        MonoKeyHint(["⌘", "↩"], label: "Clear History")
                    }
                } trailing: {
                    MonoKeyHint(["esc"], label: variant == .actions ? "Back" : "Close")
                }
            }
            .frame(width: MonoPaletteLayout.width)
            .monoElevated(.panel)
            .monoPalettePopover(isPresented: variant == .actions) {
                MonoActionMenu(subject: "Safari", items: PaletteParts.actions, selection: "open") { _ in }
            }
            .environment(\.monoReduceTransparency, true)
        }
    }

    @ViewBuilder
    private var results: some View {
        MonoResultSectionHeader("Top hit")
        MonoResultRow(
            title: "Safari", matches: matched("Safari", 0..<3), subtitle: "/Applications",
            isFavourite: true, isSelected: true
        ) { MonoResultIcon(image: SpecimenApps.safari) } trailing: { MonoResultKindLabel("Application") }
            .monoPaletteItem("safari")
        MonoResultSectionHeader("Commands", count: 3)
        MonoResultRow(
            title: "Save Window Layout as Profile", matches: matched("Save Window Layout as Profile", 0..<2, 26..<27),
            subtitle: "Windows"
        ) { MonoResultIcon(symbol: "rectangle.3.group") }
        MonoResultRow(
            title: "Clear Safe Items from History", matches: matched("Clear Safe Items from History", 6..<9),
            availability: .blocked(Text(verbatim: "Clipboard is off. Turn it on in MONO Control."))
        ) { MonoResultIcon(symbol: "trash") }
        MonoResultRow(
            title: "Toggle the Island for Safari", matches: matched("Toggle the Island for Safari", 22..<25),
            subtitle: "Island"
        ) { MonoResultIcon.mono } trailing: { ShortcutBadge(["⌃", "⌥", "I"]) }
        MonoResultSectionHeader("Files", count: 4)
        MonoResultRow(
            title: "Safari notes — meeting of 12 December.pdf",
            matches: matched("Safari notes — meeting of 12 December.pdf", 0..<3),
            subtitle: "~/Documents/Projects/Atelier/Notes and minutes/2026/December"
        ) { MonoResultIcon(image: SpecimenApps.document) } trailing: { MonoResultKindLabel("PDF") }
        MonoResultRow(
            title: "Safety checklist.pdf", matches: matched("Safety checklist.pdf", 0..<3),
            subtitle: "~/Documents/Projects/Atelier"
        ) { MonoResultIcon(image: SpecimenApps.document) } trailing: { MonoResultKindLabel("PDF") }
        MonoResultRow(
            title: "Safaris", matches: matched("Safaris", 0..<3), subtitle: "~/Pictures"
        ) { MonoResultIcon(image: SpecimenApps.folder) } trailing: { MonoResultKindLabel("Folder") }
    }

    @ViewBuilder
    private var emptyQuery: some View {
        MonoResultSectionHeader("Favourites", count: 2)
        MonoResultRow(title: "Toggle the Island", subtitle: "Island", isFavourite: true, isSelected: true) {
            MonoResultIcon.mono
        } trailing: { ShortcutBadge(["⌃", "⌥", "I"]) }
            .monoPaletteItem("island")
        MonoResultRow(title: "Safari", subtitle: "/Applications", isFavourite: true) {
            MonoResultIcon(image: SpecimenApps.safari)
        } trailing: { MonoResultKindLabel("Application") }
        MonoResultSectionHeader("Recent")
        MonoResultRow(title: "Left Two Thirds", subtitle: "Windows") {
            MonoResultIcon(symbol: "rectangle.leadingthird.inset.filled")
        } trailing: { ShortcutBadge(["⌃", "⌥", "E"]) }
        MonoResultRow(title: "Notes", subtitle: "/System/Applications") {
            MonoResultIcon(image: SpecimenApps.notes)
        } trailing: { MonoResultKindLabel("Application") }
        MonoResultRow(
            title: "Open Clipboard History",
            availability: .blocked(Text(verbatim: "Clipboard is off. Turn it on in MONO Control."))
        ) { MonoResultIcon(symbol: "doc.on.clipboard") }
    }

    @ViewBuilder
    private var calculator: some View {
        MonoResultSectionHeader("Calculator")
        MonoCalculatorResult(expression: "1284 × 3 ÷ 12", outcome: .value("321"), isSelected: true, onCopy: {})
            .monoPaletteItem("calc")
        MonoResultSectionHeader("Recent")
        MonoResultRow(title: "Safari", subtitle: "/Applications") {
            MonoResultIcon(image: SpecimenApps.safari)
        } trailing: { MonoResultKindLabel("Application") }
        MonoResultRow(title: "Left Half", subtitle: "Windows") {
            MonoResultIcon(symbol: "rectangle.lefthalf.filled")
        } trailing: { ShortcutBadge(["⌃", "⌥", "←"]) }
    }

    @ViewBuilder
    private var confirm: some View {
        MonoResultSectionHeader("Commands", count: 2)
        MonoDestructiveConfirmation(
            Text(verbatim: "Clear the clipboard history?"),
            consequence: Text(verbatim: "48 items are deleted. Favourites are kept."),
            confirmTitle: "Clear", onConfirm: {}, onCancel: {}
        )
        .monoPaletteItem("confirm")
        MonoResultRow(
            title: "Clear Recent Items", matches: matched("Clear Recent Items", 0..<5), subtitle: "Command"
        ) { MonoResultIcon(symbol: "clock.arrow.circlepath") }
    }
}

// MARK: - 20 Composition: Windows

/// The layout components assembled into the Windows layout picker, with the
/// two-display preview. Specimen data.
private struct WindowsPickerComposition: View {
    @Environment(\.monoTheme) private var theme

    var body: some View {
        DeskBackdrop {
            VStack(spacing: 0) {
                MonoPanelHeader("Place Window") {
                    MonoSubjectChip("Safari", icon: SpecimenApps.safari)
                }
                MonoSeparator()
                MonoLayoutPicker(items: SpecimenLayouts.all, selection: "l23", columns: 5) { _ in }
                    .padding(MonoSpacing.sm)
                MonoSeparator()
                HStack(alignment: .center, spacing: MonoSpacing.lg) {
                    VStack(alignment: .leading, spacing: MonoSpacing.xs) {
                        Text(verbatim: "DESTINATION").monoText(.overline, .secondary)
                        Text(verbatim: "Left two thirds").monoText(.title2)
                        Text(verbatim: "Studio Display · 1 707 × 1 415").monoText(.caption, .secondary)
                        MonoKeyHint(["⇥"], label: "Next Display").padding(.top, MonoSpacing.sm)
                    }
                    .frame(width: 190, alignment: .leading)
                    MonoDisplayArrangement(
                        displays: [SpecimenDisplays.builtIn, SpecimenDisplays.external],
                        targets: [MonoDisplayTarget(displayID: "external", shape: .leftTwoThirds)],
                        height: 150
                    )
                }
                .padding(.horizontal, MonoSpacing.lg + 2)
                .padding(.vertical, MonoSpacing.lg)
                MonoSeparator()
                MonoPaletteFooter {
                    MonoKeyHint(["↩"], label: "Place")
                    MonoKeyHint(["←", "→", "↑", "↓"], label: "Choose")
                    MonoKeyHint(["⌘", "Z"], label: "Undo Last")
                } trailing: {
                    MonoKeyHint(["esc"], label: "Close")
                }
            }
            .frame(width: MonoPaletteLayout.width)
            .monoElevated(.panel)
            .environment(\.monoReduceTransparency, true)
        }
    }
}

/// A profile applied: the report, as a panel. Specimen data.
private struct ProfileReportComposition: View {
    var body: some View {
        DeskBackdrop {
            VStack(spacing: 0) {
                MonoPanelHeader("Profile Applied") {
                    MonoSubjectChip("Desk, two displays")
                }
                MonoSeparator()
                MonoDisplayArrangement(
                    displays: [SpecimenDisplays.builtIn, SpecimenDisplays.external],
                    targets: [
                        MonoDisplayTarget(displayID: "external", shape: .leftHalf),
                        MonoDisplayTarget(displayID: "external", shape: .rightHalf),
                    ],
                    height: 112
                )
                .padding(MonoSpacing.lg)
                MonoSeparator()
                MonoPlacementReport(entries: SpecimenProfiles.partialReport, isGrouped: false)
                    .padding(.horizontal, MonoSpacing.xs)
                MonoSeparator()
                MonoPaletteFooter {
                    MonoKeyHint(["↩"], label: "Done")
                    MonoKeyHint(["⌘", "R"], label: "Apply Again")
                    MonoKeyHint(["⌘", "Z"], label: "Undo")
                } trailing: {
                    MonoConfirmationMark(MonoPlacementSummary(outcomes: SpecimenProfiles.partialReport.map(\.outcome)).confirmation)
                }
            }
            .frame(width: 520)
            .monoElevated(.panel)
            .environment(\.monoReduceTransparency, true)
        }
    }
}

// MARK: - 21 Composition: a history panel from the palette components

/// The palette components at the size of the Clipboard history panel: the
/// regular field with a symbol, filters in the accessory row, rows under
/// the moving highlight, a fixed height. Specimen data; not the product's
/// layout.
private struct HistoryComposition: View {
    @Environment(\.monoMetrics) private var metrics

    var body: some View {
        DeskBackdrop {
            MonoPalettePanel(selection: "link", resultsHeight: 318...318) {
                MonoPaletteField(
                    text: .constant(""), prompt: "Search history", size: .regular, symbol: "magnifyingglass"
                ) { MonoPaletteStatusView(.count(48)) }
                    .padding(.top, MonoSpacing.xs)
            } accessory: {
                HStack(spacing: MonoSpacing.tight) {
                    MonoChip("All", count: 48, isSelected: true) {}
                    MonoChip("Text", isSelected: false) {}
                    MonoChip("Links", isSelected: false) {}
                    MonoChip("Images", isSelected: false) {}
                    Spacer(minLength: 0)
                    MonoIconButton(symbol: "star", label: "Favourites") {}
                }
                .padding(.horizontal, MonoSpacing.md)
                .padding(.bottom, MonoSpacing.snug)
            } content: {
                VStack(spacing: 0) {
                    MonoResultSectionHeader("Today", count: 5)
                    MonoResultRow(
                        title: "Rendez-vous confirmé pour jeudi à 10 h", subtitle: "Notes · now",
                        subtitleTruncation: .tail
                    ) { MonoResultIcon(symbol: "text.alignleft") } trailing: { MonoResultKindLabel("⌘1") }
                    MonoResultRow(
                        title: "https://developer.apple.com/design", subtitle: "Safari · 2 min. ago",
                        subtitleTruncation: .tail, isFavourite: true, isSelected: true
                    ) { MonoResultIcon(symbol: "link") } trailing: { MonoResultKindLabel("⌘2") }
                        .monoPaletteItem("link")
                    MonoResultRow(
                        title: "#1C1C1E", subtitle: "Colour · 14:02", subtitleTruncation: .tail
                    ) {
                        MonoColorSwatch(color: MonoPalette.graphite, hex: "#1C1C1E", size: MonoRowIcon.side(for: metrics), showsValue: false)
                    } trailing: { MonoResultKindLabel("⌘3") }
                    MonoResultRow(
                        title: "Screenshot 2026-12-22 at 09.41", subtitle: "Image · 1 284 × 820 · yesterday",
                        subtitleTruncation: .tail
                    ) {
                        MonoArtwork(image: SpecimenArt.photo, size: MonoRowIcon.side(for: metrics), radius: 6)
                    } trailing: { MonoResultKindLabel("⌘4") }
                    MonoResultRow(
                        title: "swift run MonoSnapshots out design", subtitle: "Terminal · Monday",
                        subtitleTruncation: .tail, isFavourite: true
                    ) { MonoResultIcon(symbol: "chevron.left.forwardslash.chevron.right") } trailing: { MonoResultKindLabel("⌘5") }
                }
            } footer: {
                MonoPaletteFooter {
                    MonoKeyHint(["↩"], label: "Copy")
                    MonoKeyHint(["⌘", "D"], label: "Favourite")
                    MonoKeyHint(["⌘", "⌫"], label: "Delete")
                } trailing: {
                    MonoKeyHint(["esc"], label: "Close")
                }
            }
            .frame(width: 440)
            .monoElevated(.panel)
            .environment(\.monoReduceTransparency, true)
        }
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

// Surface context, density and the theme resolved from them.
//
// MONO draws on two kinds of surface: standard windows, which follow the
// system appearance, and the Island, which is black whatever the appearance.
// Components never ask "am I on dark?"; they read `\.monoTheme` and
// `\.monoMetrics` from the environment, and the host sets the context once:
//
//     IslandContent().monoSurfaceContext(.island).monoDensity(.compact)

/// The kind of surface a view is drawn on.
public enum MonoSurfaceContext: String, CaseIterable, Sendable {
    /// A window, popover or panel that follows the system appearance.
    case standard
    /// The Island: always black, in light and dark alike.
    case island
}

/// How tightly a surface is packed. Components read it through `\.monoMetrics`.
public enum MonoDensity: String, CaseIterable, Sendable {
    case compact
    case regular
    case comfortable
}

/// Sizes that change with density. Everything else stays on `MonoSpacing`.
public struct MonoMetrics: Equatable, Sendable {
    public let density: MonoDensity
    /// Height of a standard control: button, chip, search field.
    public let controlHeight: CGFloat
    /// Height of the large variant of a control.
    public let controlHeightLarge: CGFloat
    /// Horizontal padding inside a control.
    public let controlPadding: CGFloat
    /// Height of a one-line row.
    public let rowHeight: CGFloat
    /// Height of a row with a title and a subtitle.
    public let rowHeightTwoLine: CGFloat
    /// Horizontal padding inside a row.
    public let rowPadding: CGFloat
    public let rowRadius: CGFloat
    /// Leading icon or thumbnail of a two-line row.
    public let rowLeadingSize: CGFloat
    public let tilePadding: CGFloat
    public let tileRadius: CGFloat
    /// Gap between elements of one component.
    public let itemSpacing: CGFloat
    /// Gap between components of one group.
    public let groupSpacing: CGFloat
    /// Gap between sections.
    public let sectionSpacing: CGFloat

    public init(_ density: MonoDensity) {
        self.density = density
        switch density {
        case .compact:
            controlHeight = 22
            controlHeightLarge = 26
            controlPadding = 10
            rowHeight = 28
            rowHeightTwoLine = 38
            rowPadding = 8
            rowRadius = 6
            rowLeadingSize = 24
            tilePadding = 10
            tileRadius = 10
            itemSpacing = 6
            groupSpacing = 8
            sectionSpacing = 16
        case .regular:
            controlHeight = 24
            controlHeightLarge = 30
            controlPadding = 12
            rowHeight = 32
            rowHeightTwoLine = 44
            rowPadding = 10
            rowRadius = 8
            rowLeadingSize = 28
            tilePadding = 12
            tileRadius = 12
            itemSpacing = 8
            groupSpacing = 12
            sectionSpacing = 24
        case .comfortable:
            controlHeight = 28
            controlHeightLarge = 34
            controlPadding = 14
            rowHeight = 38
            rowHeightTwoLine = 52
            rowPadding = 12
            rowRadius = 10
            rowLeadingSize = 34
            tilePadding = 16
            tileRadius = 14
            itemSpacing = 10
            groupSpacing = 16
            sectionSpacing = 32
        }
    }
}

/// Colours resolved for one surface context. Read it with
/// `@Environment(\.monoTheme)`.
public struct MonoTheme: Sendable {
    public let context: MonoSurfaceContext

    /// The canvas this context draws on.
    public let background: Color
    /// An opaque surface above the canvas: a row lifted for dragging, a
    /// floating element that must hide what is under it.
    public let surfaceOpaque: Color
    /// An opaque surface that reads as lifted off the canvas: a row being
    /// dragged. Lighter than the canvas in dark contexts, white in light.
    public let surfaceLifted: Color

    public let textPrimary: Color
    public let textSecondary: Color
    /// Decoration and disabled text only: too faint to carry information alone.
    public let textTertiary: Color

    // Fills of controls that have no surface of their own.
    public let fillSubtle: Color
    public let fillHover: Color
    public let fillPressed: Color
    public let fillSelected: Color
    public let fillSelectedHover: Color

    // Surface levels: a tile at rest, hovered, pressed; a well (track, field).
    public let surfaceRaised: Color
    public let surfaceRaisedHover: Color
    public let surfaceRaisedPressed: Color
    public let surfaceSunken: Color

    /// Between rows and regions.
    public let separator: Color
    /// The edge of a surface or an image.
    public let hairline: Color
    /// The outline of a selected surface.
    public let selectionStroke: Color

    public let accent: Color
    public let prominentFill: Color
    public let onProminentFill: Color
    public let focusRing: Color

    // Functional chroma.
    public let positive: Color
    public let caution: Color
    public let critical: Color
    /// Variants dark enough to be read as text on this context's canvas.
    public let positiveText: Color
    public let cautionText: Color
    public let criticalText: Color
    /// Opacity of a tone used as a background wash (pill, banner).
    public let toneWashOpacity: Double

    public init(_ context: MonoSurfaceContext) {
        self = context == .island ? .island : .standard
    }

    public static let standard = MonoTheme(
        context: .standard,
        background: MonoColor.windowBackground,
        surfaceOpaque: MonoColor.surfaceOpaque,
        surfaceLifted: MonoColor.dynamic(light: .white, dark: Color(white: 0.27)),
        textPrimary: MonoColor.textPrimary,
        textSecondary: MonoColor.textSecondary,
        textTertiary: MonoColor.textTertiary,
        fillSubtle: MonoColor.fillSubtle,
        fillHover: MonoColor.fillHover,
        fillPressed: MonoColor.fillPressed,
        fillSelected: Color(nsColor: .labelColor).opacity(0.14),
        fillSelectedHover: Color(nsColor: .labelColor).opacity(0.18),
        surfaceRaised: Color(nsColor: .labelColor).opacity(0.05),
        surfaceRaisedHover: Color(nsColor: .labelColor).opacity(0.08),
        surfaceRaisedPressed: Color(nsColor: .labelColor).opacity(0.12),
        surfaceSunken: Color(nsColor: .labelColor).opacity(0.12),
        separator: MonoColor.separator,
        hairline: Color(nsColor: .labelColor).opacity(0.09),
        selectionStroke: Color(nsColor: .labelColor).opacity(0.62),
        accent: MonoColor.accent,
        prominentFill: MonoColor.prominentFill,
        onProminentFill: MonoColor.onProminentFill,
        focusRing: Color(nsColor: .keyboardFocusIndicatorColor),
        positive: MonoColor.positive,
        caution: MonoColor.warning,
        critical: MonoColor.critical,
        positiveText: MonoColor.dynamic(
            light: Color(red: 0x1B / 255, green: 0x74 / 255, blue: 0x31 / 255),
            dark: Color(nsColor: .systemGreen)
        ),
        cautionText: MonoColor.dynamic(
            light: Color(red: 0x9A / 255, green: 0x52 / 255, blue: 0x00 / 255),
            dark: Color(nsColor: .systemOrange)
        ),
        criticalText: MonoColor.dynamic(
            light: Color(red: 0xC0 / 255, green: 0x27 / 255, blue: 0x1D / 255),
            dark: Color(nsColor: .systemRed)
        ),
        toneWashOpacity: 0.15
    )

    public static let island = MonoTheme(
        context: .island,
        background: MonoColor.islandBackground,
        surfaceOpaque: MonoPalette.graphite,
        surfaceLifted: Color(white: 0.17),
        textPrimary: MonoColor.islandTextPrimary,
        textSecondary: MonoColor.islandTextSecondary,
        textTertiary: MonoPalette.snow.opacity(0.50),
        fillSubtle: MonoColor.islandFill,
        fillHover: Color.white.opacity(0.15),
        fillPressed: Color.white.opacity(0.21),
        fillSelected: Color.white.opacity(0.19),
        fillSelectedHover: Color.white.opacity(0.24),
        surfaceRaised: Color.white.opacity(0.09),
        surfaceRaisedHover: Color.white.opacity(0.13),
        surfaceRaisedPressed: Color.white.opacity(0.17),
        surfaceSunken: Color.white.opacity(0.17),
        separator: MonoColor.islandSeparator,
        hairline: Color.white.opacity(0.09),
        selectionStroke: MonoPalette.snow.opacity(0.70),
        accent: MonoPalette.silver,
        prominentFill: MonoPalette.snow,
        onProminentFill: MonoPalette.void,
        // The system colour is translucent and nearly disappears on black:
        // same hue (the user's accent), made opaque enough to be seen.
        focusRing: Color(nsColor: NSColor(name: nil) { _ in
            NSColor.keyboardFocusIndicatorColor.withAlphaComponent(0.9)
        }),
        // The Island forces the dark appearance, so these resolve to the
        // dark variants of the system colours, tuned for black.
        positive: MonoColor.positive,
        caution: MonoColor.warning,
        critical: MonoColor.critical,
        positiveText: MonoColor.positive,
        cautionText: MonoColor.warning,
        criticalText: MonoColor.critical,
        toneWashOpacity: 0.22
    )

    private init(
        context: MonoSurfaceContext, background: Color, surfaceOpaque: Color, surfaceLifted: Color,
        textPrimary: Color, textSecondary: Color, textTertiary: Color,
        fillSubtle: Color, fillHover: Color, fillPressed: Color,
        fillSelected: Color, fillSelectedHover: Color,
        surfaceRaised: Color, surfaceRaisedHover: Color, surfaceRaisedPressed: Color,
        surfaceSunken: Color, separator: Color, hairline: Color, selectionStroke: Color,
        accent: Color, prominentFill: Color, onProminentFill: Color, focusRing: Color,
        positive: Color, caution: Color, critical: Color,
        positiveText: Color, cautionText: Color, criticalText: Color,
        toneWashOpacity: Double
    ) {
        self.context = context
        self.background = background
        self.surfaceOpaque = surfaceOpaque
        self.surfaceLifted = surfaceLifted
        self.textPrimary = textPrimary
        self.textSecondary = textSecondary
        self.textTertiary = textTertiary
        self.fillSubtle = fillSubtle
        self.fillHover = fillHover
        self.fillPressed = fillPressed
        self.fillSelected = fillSelected
        self.fillSelectedHover = fillSelectedHover
        self.surfaceRaised = surfaceRaised
        self.surfaceRaisedHover = surfaceRaisedHover
        self.surfaceRaisedPressed = surfaceRaisedPressed
        self.surfaceSunken = surfaceSunken
        self.separator = separator
        self.hairline = hairline
        self.selectionStroke = selectionStroke
        self.accent = accent
        self.prominentFill = prominentFill
        self.onProminentFill = onProminentFill
        self.focusRing = focusRing
        self.positive = positive
        self.caution = caution
        self.critical = critical
        self.positiveText = positiveText
        self.cautionText = cautionText
        self.criticalText = criticalText
        self.toneWashOpacity = toneWashOpacity
    }
}

// MARK: - Tone

/// Meaning carried by colour. Chroma exists in MONO only through a tone, and
/// a tone never travels alone: a glyph, a shape or a word says the same thing.
public enum MonoTone: Equatable, Sendable {
    /// No chroma: the monochrome default.
    case neutral
    /// Granted, charging, done.
    case positive
    /// Low battery, elevated load, something to look at.
    case caution
    /// Critical battery, high load, denied, failed.
    case critical
    /// A colour that belongs to the content, such as an event's calendar
    /// colour. Use it as a small accent (a bar, a dot), never as a fill.
    case custom(Color)

    /// The SF Symbol that says the same thing as the colour.
    public var symbol: String {
        switch self {
        case .neutral, .custom: "info.circle.fill"
        case .positive: "checkmark.circle.fill"
        case .caution: "exclamationmark.triangle.fill"
        case .critical: "exclamationmark.octagon.fill"
        }
    }
}

public extension MonoTheme {
    /// The colour of a tone for glyphs, strokes and fills. `neutral` is what
    /// the monochrome case resolves to (primary text by default).
    func color(_ tone: MonoTone, neutral: Color? = nil) -> Color {
        switch tone {
        case .neutral: neutral ?? textPrimary
        case .positive: positive
        case .caution: caution
        case .critical: critical
        case .custom(let color): color
        }
    }

    /// The colour of a tone when it is used for text. Darker than `color(_:)`
    /// on light surfaces so that small text keeps its contrast.
    func textColor(_ tone: MonoTone, neutral: Color? = nil) -> Color {
        switch tone {
        case .neutral: neutral ?? textPrimary
        case .positive: positiveText
        case .caution: cautionText
        case .critical: criticalText
        case .custom(let color): color
        }
    }

    /// A quiet background carrying a tone (status pill, banner).
    func wash(_ tone: MonoTone) -> Color {
        switch tone {
        case .neutral: fillSubtle
        default: color(tone).opacity(toneWashOpacity)
        }
    }
}

/// The state of a battery, as far as its colour is concerned.
public enum MonoBatteryCondition: Equatable, Sendable {
    case normal
    case low
    case critical
    case charging

    /// - Parameters:
    ///   - level: 0…1.
    ///   - lowThreshold: at or below it the battery is low (20 % by default).
    ///   - criticalThreshold: at or below it the battery is critical (10 %).
    public init(
        level: Double, isCharging: Bool,
        lowThreshold: Double = 0.20, criticalThreshold: Double = 0.10
    ) {
        if isCharging {
            self = .charging
        } else if level <= criticalThreshold {
            self = .critical
        } else if level <= lowThreshold {
            self = .low
        } else {
            self = .normal
        }
    }

    public var tone: MonoTone {
        switch self {
        case .normal: .neutral
        case .low: .caution
        case .critical: .critical
        case .charging: .positive
        }
    }
}

/// How loaded a resource is: CPU, memory pressure, storage.
public enum MonoLoadLevel: Equatable, Sendable {
    case nominal
    case elevated
    case high

    /// - Parameter fraction: 0…1 of the resource in use.
    public init(fraction: Double, elevatedAt: Double = 0.70, highAt: Double = 0.90) {
        if fraction >= highAt {
            self = .high
        } else if fraction >= elevatedAt {
            self = .elevated
        } else {
            self = .nominal
        }
    }

    public var tone: MonoTone {
        switch self {
        case .nominal: .neutral
        case .elevated: .caution
        case .high: .critical
        }
    }
}

// MARK: - Environment

private struct MonoSurfaceContextKey: EnvironmentKey {
    static let defaultValue = MonoSurfaceContext.standard
}

private struct MonoDensityKey: EnvironmentKey {
    static let defaultValue = MonoDensity.regular
}

public extension EnvironmentValues {
    /// The surface a view is drawn on. Set it with `monoSurfaceContext(_:)`.
    var monoSurfaceContext: MonoSurfaceContext {
        get { self[MonoSurfaceContextKey.self] }
        set { self[MonoSurfaceContextKey.self] = newValue }
    }

    var monoDensity: MonoDensity {
        get { self[MonoDensityKey.self] }
        set { self[MonoDensityKey.self] = newValue }
    }

    /// Colours for the current surface context.
    var monoTheme: MonoTheme { MonoTheme(monoSurfaceContext) }

    /// Sizes for the current density.
    var monoMetrics: MonoMetrics { MonoMetrics(monoDensity) }
}

private struct MonoSurfaceContextModifier: ViewModifier {
    let context: MonoSurfaceContext

    func body(content: Content) -> some View {
        switch context {
        case .standard:
            content.environment(\.monoSurfaceContext, .standard)
        case .island:
            // The Island is black in every appearance: force the dark variant
            // of system colours and controls, and the dark tint.
            content
                .environment(\.monoSurfaceContext, .island)
                .environment(\.colorScheme, .dark)
                .tint(MonoPalette.silver)
        }
    }
}

public extension View {
    /// Declares the surface this subtree is drawn on. Every MONO component
    /// below picks its colours from it. `.island` also forces the dark
    /// appearance for system controls.
    func monoSurfaceContext(_ context: MonoSurfaceContext) -> some View {
        modifier(MonoSurfaceContextModifier(context: context))
    }

    /// Sets the density of the subtree: paddings, row and control heights.
    func monoDensity(_ density: MonoDensity) -> some View {
        environment(\.monoDensity, density)
    }
}

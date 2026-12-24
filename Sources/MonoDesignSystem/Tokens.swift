// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

// MONO design tokens. Views use the semantic names (`MonoColor`, `MonoFont`…),
// never raw values, so the whole app moves together. See docs/design-system.md.

/// Reference palette. Do not use directly in views; go through `MonoColor`.
public enum MonoPalette {
    public static let void = Color(red: 0x0A / 255, green: 0x0A / 255, blue: 0x0A / 255)
    public static let graphite = Color(red: 0x1C / 255, green: 0x1C / 255, blue: 0x1E / 255)
    public static let slate = Color(red: 0x48 / 255, green: 0x48 / 255, blue: 0x4A / 255)
    public static let silver = Color(red: 0xA1 / 255, green: 0xA1 / 255, blue: 0xAA / 255)
    public static let snow = Color(red: 0xF5 / 255, green: 0xF5 / 255, blue: 0xF7 / 255)
}

/// Semantic colours. System dynamic colours wherever one exists, so light,
/// dark, increased contrast and vibrancy behave exactly as in a system app.
public enum MonoColor {
    // Text
    public static let textPrimary = Color(nsColor: .labelColor)
    public static let textSecondary = Color(nsColor: .secondaryLabelColor)
    public static let textTertiary = Color(nsColor: .tertiaryLabelColor)

    // Surfaces
    public static let windowBackground = Color(nsColor: .windowBackgroundColor)
    /// Opaque stand-in for a material when transparency is reduced.
    public static let surfaceOpaque = dynamic(light: .white, dark: MonoPalette.graphite)
    /// Quiet fill behind secondary controls and key caps.
    public static let fillSubtle = Color(nsColor: .labelColor).opacity(0.07)
    public static let fillHover = Color(nsColor: .labelColor).opacity(0.11)
    public static let fillPressed = Color(nsColor: .labelColor).opacity(0.16)
    public static let separator = Color(nsColor: .separatorColor)

    /// MONO's accent is monochrome: near-black on light, silver on dark.
    public static let accent = dynamic(light: MonoPalette.graphite, dark: MonoPalette.silver)
    /// Fill of the primary button: the strongest contrast available.
    public static let prominentFill = dynamic(light: MonoPalette.void, dark: MonoPalette.snow)
    public static let onProminentFill = dynamic(light: MonoPalette.snow, dark: MonoPalette.void)

    // Island. Constant in every appearance: the Island continues the hardware
    // notch, which is black whatever the system theme.
    public static let islandBackground = Color.black
    public static let islandTextPrimary = MonoPalette.snow
    public static let islandTextSecondary = MonoPalette.silver
    public static let islandFill = Color.white.opacity(0.10)
    public static let islandSeparator = Color.white.opacity(0.14)

    // Status. The only chroma in the product, reserved for meaning.
    public static let positive = Color(nsColor: .systemGreen)
    public static let warning = Color(nsColor: .systemOrange)
    public static let critical = Color(nsColor: .systemRed)
    /// Same colour as `warning`, under the name the tones use.
    public static let caution = warning

    /// The keyboard focus ring: the system's own colour, which follows the
    /// accent the user chose in System Settings.
    public static let focusRing = Color(nsColor: .keyboardFocusIndicatorColor)

    // Everything above is fixed to one surface context. Components that must
    // work both in a window and on the Island read `\.monoTheme` instead
    // (see SurfaceContext.swift), which resolves the same roles per context.

    static func dynamic(light: Color, dark: Color) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(isDark ? dark : light)
        })
    }
}

/// 4-point spacing scale, with two half steps (6 and 10) for the inside of
/// small components where 4 is cramped and 8 is loose.
///
/// Rhythm: 2–6 inside a component (glyph to text, lines of one label),
/// 8–12 between the components of a group, 16–24 between groups,
/// 32–48 between sections of a page.
public enum MonoSpacing {
    /// 1. Optical nudges only.
    public static let hairline: CGFloat = 1
    public static let xxs: CGFloat = 2
    public static let xs: CGFloat = 4
    /// 6. Glyph to its label; key caps; inside pills.
    public static let tight: CGFloat = 6
    public static let sm: CGFloat = 8
    /// 10. Inside rows and tiles at compact density.
    public static let snug: CGFloat = 10
    public static let md: CGFloat = 12
    public static let lg: CGFloat = 16
    public static let xl: CGFloat = 24
    public static let xxl: CGFloat = 32
    /// 48. Between the sections of a page; around a hero.
    public static let xxxl: CGFloat = 48
}

/// Corner radii. Always drawn with the continuous (squircle) curve.
public enum MonoRadius {
    public static let xs: CGFloat = 4
    public static let sm: CGFloat = 6
    public static let md: CGFloat = 10
    public static let lg: CGFloat = 14
    public static let xl: CGFloat = 20

    /// The radius of a shape nested inside another, so both curves stay
    /// concentric: outer radius minus the gap between them.
    public static func nested(in outer: CGFloat, inset: CGFloat) -> CGFloat {
        max(outer - inset, 2)
    }

    public static func shape(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }
}

/// System fonts only: SF Pro for text, SF Mono for technical values.
/// The roles, and when to use each, are described by `MonoTextStyle`.
public enum MonoFont {
    public static let display = Font.system(size: 28, weight: .semibold)
    public static let title = Font.system(size: 17, weight: .semibold)
    public static let title2 = Font.system(size: 15, weight: .semibold)
    public static let headline = Font.system(size: 13, weight: .semibold)
    public static let body = Font.system(size: 13)
    public static let bodyEmphasised = Font.system(size: 13, weight: .medium)
    public static let callout = Font.system(size: 12)
    public static let caption = Font.system(size: 11)
    public static let captionEmphasised = Font.system(size: 11, weight: .medium)
    public static let footnote = Font.system(size: 10)
    /// Uppercase label above a value or a section. Apply through
    /// `monoText(.overline)`, which adds the case and the tracking.
    public static let overline = Font.system(size: 10, weight: .semibold)
    /// Identifiers, versions, paths.
    public static let mono = Font.system(size: 12, design: .monospaced)
    public static let monoSmall = Font.system(size: 11, design: .monospaced)

    /// Numbers that change in place. Tabular digits keep the layout still.
    public static func metric(size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight).monospacedDigit()
    }
}

/// Two shadows, both restrained. Most surfaces need none.
public enum MonoShadow {
    case subtle
    case floating

    var color: Color { Color.black.opacity(self == .subtle ? 0.10 : 0.22) }
    var radius: CGFloat { self == .subtle ? 3 : 14 }
    var y: CGFloat { self == .subtle ? 1 : 6 }
}

public extension View {
    func monoShadow(_ shadow: MonoShadow) -> some View {
        self.shadow(color: shadow.color, radius: shadow.radius, x: 0, y: shadow.y)
    }
}

/// Icon sizes for SF Symbols, so glyphs line up across the app. Prefer
/// `MonoIcon` with a `MonoIconScale`, which also fixes the weight and the box.
public enum MonoIconSize {
    public static let micro: CGFloat = 9
    public static let small: CGFloat = 11
    public static let regular: CGFloat = 13
    public static let medium: CGFloat = 15
    public static let large: CGFloat = 17
    public static let xlarge: CGFloat = 22
    public static let hero: CGFloat = 40
}

/// Line widths. A hairline is one device pixel; a separator is one point.
public enum MonoStroke {
    /// One point: separators between rows and regions.
    public static let separator: CGFloat = 1
    /// Selection outlines.
    public static let selection: CGFloat = 1.5
    /// The keyboard focus ring.
    public static let focusRing: CGFloat = 3

    /// One device pixel at the given display scale: the edge of a surface.
    public static func hairline(scale: CGFloat) -> CGFloat {
        1 / max(scale, 1)
    }
}

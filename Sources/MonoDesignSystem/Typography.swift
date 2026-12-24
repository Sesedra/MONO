// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

// Typographic roles. `MonoFont` holds the fonts; `MonoTextStyle` adds what a
// font cannot carry (tracking, case) and `monoText(_:_:)` applies a role and
// a colour that follows the surface context in one call:
//
//     Text("Storage").monoText(.overline, .secondary)
//     Text(verbatim: "64%").monoText(.metricLarge)

/// A role in MONO's type hierarchy. SF Pro for text, SF Mono for technical
/// values, tabular digits for numbers that change in place.
public enum MonoTextStyle: String, CaseIterable, Sendable {
    /// 28 semibold. One per surface at most: onboarding, a hero value.
    case display
    /// 17 semibold. The title of a window or a panel.
    case title
    /// 15 semibold. The title of a tile or a group.
    case title2
    /// 13 semibold. The title of a row, a state, a banner.
    case headline
    /// 13 regular. Default text.
    case body
    /// 13 medium. Emphasis inside body text; primary line of a list row.
    case bodyEmphasised
    /// 12 regular. Secondary lines, control labels.
    case callout
    /// 11 regular. Explanations, metadata.
    case caption
    /// 11 medium. Tags, pills, small labels that must hold their own.
    case captionEmphasised
    /// 10 regular. Legal and tertiary notes.
    case footnote
    /// 10 semibold, uppercase, tracked. Labels above a value or a section.
    case overline
    /// 12 SF Mono. Identifiers, versions, paths, colour values.
    case mono
    /// 11 SF Mono. The same, in a row or under a swatch.
    case monoSmall
    /// 34 semibold, tabular. The clock of the expanded Island.
    case metricHero
    /// 26 semibold, tabular.
    case metricLarge
    /// 17 semibold, tabular.
    case metricMedium
    /// 13 medium, tabular. Values in tiles and rows.
    case metricSmall
    /// 11 medium, tabular. Values in the compact Island, timestamps.
    case metricMicro

    public var font: Font {
        switch self {
        case .display: MonoFont.display
        case .title: MonoFont.title
        case .title2: MonoFont.title2
        case .headline: MonoFont.headline
        case .body: MonoFont.body
        case .bodyEmphasised: MonoFont.bodyEmphasised
        case .callout: MonoFont.callout
        case .caption: MonoFont.caption
        case .captionEmphasised: MonoFont.captionEmphasised
        case .footnote: MonoFont.footnote
        case .overline: MonoFont.overline
        case .mono: MonoFont.mono
        case .monoSmall: MonoFont.monoSmall
        case .metricHero: MonoFont.metric(size: 34, weight: .semibold)
        case .metricLarge: MonoFont.metric(size: 26, weight: .semibold)
        case .metricMedium: MonoFont.metric(size: 17, weight: .semibold)
        case .metricSmall: MonoFont.metric(size: 13, weight: .medium)
        case .metricMicro: MonoFont.metric(size: 11, weight: .medium)
        }
    }

    /// Point size, for layout that must match the text (icon boxes, baselines).
    public var pointSize: CGFloat {
        switch self {
        case .display: 28
        case .title, .metricMedium: 17
        case .title2: 15
        case .headline, .body, .bodyEmphasised, .metricSmall: 13
        case .callout, .mono: 12
        case .caption, .captionEmphasised, .monoSmall, .metricMicro: 11
        case .footnote, .overline: 10
        case .metricHero: 34
        case .metricLarge: 26
        }
    }

    /// Extra tracking. The system already tracks SF optically by size; only
    /// the uppercase overline needs more air.
    public var tracking: CGFloat {
        self == .overline ? 0.6 : 0
    }

    public var isUppercased: Bool { self == .overline }
}

/// The colour of a piece of text, resolved against the surface context.
public enum MonoTextColor: Equatable, Sendable {
    case primary
    case secondary
    /// Decoration and disabled text only.
    case tertiary
    /// On the fill of a primary button or a selected chip.
    case onProminent
    /// A functional colour, darkened where needed to stay readable.
    case tone(MonoTone)
}

public extension MonoTheme {
    func textColor(_ color: MonoTextColor) -> Color {
        switch color {
        case .primary: textPrimary
        case .secondary: textSecondary
        case .tertiary: textTertiary
        case .onProminent: onProminentFill
        case .tone(let tone): textColor(tone)
        }
    }
}

private struct MonoTextModifier: ViewModifier {
    @Environment(\.monoTheme) private var theme
    let style: MonoTextStyle
    let color: MonoTextColor?

    func body(content: Content) -> some View {
        let styled = content
            .font(style.font)
            .tracking(style.tracking)
            .textCase(style.isUppercased ? .uppercase : nil)
        if let color {
            styled.foregroundStyle(theme.textColor(color))
        } else {
            styled
        }
    }
}

private struct MonoTextColorModifier: ViewModifier {
    @Environment(\.monoTheme) private var theme
    let color: MonoTextColor

    func body(content: Content) -> some View {
        content.foregroundStyle(theme.textColor(color))
    }
}

public extension View {
    /// Applies a text colour that follows the surface context, for text
    /// whose font is set by the caller (a custom metric size).
    func monoTextColor(_ color: MonoTextColor) -> some View {
        modifier(MonoTextColorModifier(color: color))
    }

    /// Applies a typographic role and a colour that follows the surface
    /// context (standard window or Island).
    func monoText(_ style: MonoTextStyle, _ color: MonoTextColor = .primary) -> some View {
        modifier(MonoTextModifier(style: style, color: color))
    }

    /// Applies a typographic role and leaves the colour to the caller.
    func monoTextStyle(_ style: MonoTextStyle) -> some View {
        modifier(MonoTextModifier(style: style, color: nil))
    }
}

// MARK: - Icons

/// The sizes at which MONO draws SF Symbols. Each size comes with the weight
/// that keeps its stroke close to the text it sits next to, and a square box
/// so that glyphs of different widths line up in a column.
public enum MonoIconScale: String, CaseIterable, Sendable {
    /// 9 pt. Markers inside a row (favourite, disclosure).
    case micro
    /// 11 pt. Next to caption text.
    case small
    /// 13 pt. Next to body text; the default.
    case regular
    /// 15 pt. Leading icon of a two-line row.
    case medium
    /// 17 pt. Next to a title.
    case large
    /// 22 pt. A tile's main glyph, a state.
    case xlarge
    /// 40 pt. Empty states and onboarding.
    case hero

    public var pointSize: CGFloat {
        switch self {
        case .micro: 9
        case .small: MonoIconSize.small
        case .regular: MonoIconSize.regular
        case .medium: MonoIconSize.medium
        case .large: MonoIconSize.large
        case .xlarge: MonoIconSize.xlarge
        case .hero: MonoIconSize.hero
        }
    }

    /// Small glyphs are drawn heavier and large ones lighter, so the stroke
    /// looks the same from 9 to 40 points.
    public var weight: Font.Weight {
        switch self {
        case .micro: .bold
        case .small: .semibold
        case .regular, .medium: .medium
        case .large, .xlarge: .regular
        case .hero: .light
        }
    }

    /// Side of the square the glyph is centred in.
    public var box: CGFloat {
        switch self {
        case .micro: 12
        case .small: 14
        case .regular: 16
        case .medium: 20
        case .large: 22
        case .xlarge: 28
        case .hero: 48
        }
    }
}

/// An SF Symbol at a MONO size, centred in a fixed square. Decorative by
/// default: hidden from VoiceOver, because the text next to it says the same.
public struct MonoIcon: View {
    let symbol: String
    let scale: MonoIconScale
    let weight: Font.Weight?

    public init(_ symbol: String, scale: MonoIconScale = .regular, weight: Font.Weight? = nil) {
        self.symbol = symbol
        self.scale = scale
        self.weight = weight
    }

    public var body: some View {
        Image(systemName: symbol)
            .font(.system(size: scale.pointSize, weight: weight ?? scale.weight))
            .frame(width: scale.box, height: scale.box)
            .accessibilityHidden(true)
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

// Two things every surface needs and no component can do for it: saying
// aloud what changed without moving the keyboard, and measuring whether a
// text can be read on what is under it.

// MARK: - Announcements

/// Speaks a change to the assistive technology in use.
///
/// MONO's keyboard surfaces keep the text focus in one place (a search
/// field, nothing at all on the Island) while a cursor, an activity or a
/// confirmation changes elsewhere. VoiceOver follows the focus, so it would
/// say nothing. The code or the view that makes the change posts it here.
///
/// It is a request: the system decides when it is spoken, and says nothing
/// when no assistive technology runs.
@MainActor
public enum MonoAnnouncement {
    /// How urgent an announcement is. `high` interrupts what is being read.
    public enum Priority: Sendable {
        case low, medium, high

        var level: NSAccessibilityPriorityLevel {
            switch self {
            case .low: .low
            case .medium: .medium
            case .high: .high
            }
        }
    }

    /// Posts `text`, already in the user's language.
    public static func post(_ text: String, priority: Priority = .medium) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let recorder {
            recorder(text)
            return
        }
        // Nothing listens without an assistive technology: do not build the
        // notification for nobody.
        guard NSWorkspace.shared.isVoiceOverEnabled, let application = NSApp else { return }
        NSAccessibility.post(
            element: element(in: application),
            notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: priority.level.rawValue]
        )
    }

    /// What the announcement is posted on. MONO's panels are non-activating:
    /// while one of them has the keyboard MONO is not the active
    /// application, and an announcement posted on an application that is
    /// not active may be dropped (QA3-73). So it is posted on the window
    /// that has the keyboard when MONO has one (the palette, the history,
    /// the layout picker, MONO Control), and on the application only when
    /// it has none (the Island, which is never key).
    static func element(in application: NSApplication) -> Any {
        application.keyWindow ?? application.mainWindow ?? application
    }

    /// Posts the translation of an English key.
    public static func post(key: String, priority: Priority = .medium) {
        post(Bundle.main.localizedString(forKey: key, value: nil, table: nil), priority: priority)
    }

    /// Receives the announcements instead of the system. For tests.
    static var recorder: ((String) -> Void)?
}

// MARK: - Contrast

/// A colour as four numbers in sRGB, 0…1.
public struct MonoRGBA: Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// `0xRRGGBB`.
    public init(hex: UInt32, alpha: Double = 1) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            alpha: alpha
        )
    }

    public static let black = MonoRGBA(red: 0, green: 0, blue: 0)
    public static let white = MonoRGBA(red: 1, green: 1, blue: 1)
}

/// Contrast between two colours, as WCAG 2 defines it: relative luminance in
/// sRGB, translucent colours composited on what is under them first.
///
/// The figures are computed from the values the system gives for a colour in
/// an appearance. They are not a measurement of a display, and they say
/// nothing of a material: what is behind glass is not known to the code.
/// 4.5:1 is the bar for text, 3:1 for a glyph or an edge that informs.
public enum MonoContrast {
    /// WCAG AA for text under 18 points (14 bold).
    public static let text: Double = 4.5
    /// WCAG AA for large text and for graphics that carry information.
    public static let graphic: Double = 3

    public static func luminance(_ color: MonoRGBA) -> Double {
        func linear(_ channel: Double) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue)
    }

    /// From 1 (the same) to 21 (black on white). Both colours opaque.
    public static func ratio(_ first: MonoRGBA, _ second: MonoRGBA) -> Double {
        let lighter = max(luminance(first), luminance(second))
        let darker = min(luminance(first), luminance(second))
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// `top` drawn over an opaque `bottom`.
    public static func composite(_ top: MonoRGBA, over bottom: MonoRGBA) -> MonoRGBA {
        let alpha = min(max(top.alpha, 0), 1)
        return MonoRGBA(
            red: top.red * alpha + bottom.red * (1 - alpha),
            green: top.green * alpha + bottom.green * (1 - alpha),
            blue: top.blue * alpha + bottom.blue * (1 - alpha)
        )
    }

    /// Layers drawn one over the other, the first at the bottom. The first
    /// must be opaque; if it is not, it is taken over black.
    public static func flatten(_ layers: [MonoRGBA]) -> MonoRGBA {
        layers.reduce(MonoRGBA.black) { composite($1, over: $0) }
    }

    /// The contrast of `foreground` drawn on `layers` (first at the bottom).
    public static func ratio(of foreground: MonoRGBA, on layers: [MonoRGBA]) -> Double {
        let surface = flatten(layers)
        return ratio(composite(foreground, over: surface), surface)
    }

    /// The value the system gives `color` in an appearance.
    @MainActor
    public static func resolve(_ color: Color, scheme: ColorScheme, increasedContrast: Bool = false) -> MonoRGBA {
        let name: NSAppearance.Name = switch (scheme, increasedContrast) {
        case (.dark, true): .accessibilityHighContrastDarkAqua
        case (.dark, false): .darkAqua
        case (_, true): .accessibilityHighContrastAqua
        default: .aqua
        }
        var resolved = MonoRGBA.black
        (NSAppearance(named: name) ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
            // Converted inside the appearance: a dynamic colour resolves here.
            guard let components = NSColor(color).usingColorSpace(.sRGB) else { return }
            resolved = MonoRGBA(
                red: components.redComponent, green: components.greenComponent,
                blue: components.blueComponent, alpha: components.alphaComponent
            )
        }
        return resolved
    }

    /// The contrast of a colour of the theme on a stack of others, in an
    /// appearance.
    @MainActor
    public static func ratio(
        of foreground: Color, on layers: [Color], scheme: ColorScheme, increasedContrast: Bool = false
    ) -> Double {
        ratio(
            of: resolve(foreground, scheme: scheme, increasedContrast: increasedContrast),
            on: layers.map { resolve($0, scheme: scheme, increasedContrast: increasedContrast) }
        )
    }
}

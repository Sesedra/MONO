// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import Testing
@testable import MonoDesignSystem

@Suite struct ExpressiveTests {
    private func luminance(_ rgb: UInt32) -> Double {
        func channel(_ value: UInt32) -> Double {
            let c = Double(value) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel((rgb >> 16) & 0xFF) + 0.7152 * channel((rgb >> 8) & 0xFF) + 0.0722 * channel(rgb & 0xFF)
    }

    /// The accent carries large figures and glyphs: 3:1 at the least, on the
    /// lighter end of its own canvas.
    @Test(arguments: MonoHue.allCases) func accentStandsOutOnItsCanvas(_ hue: MonoHue) {
        let pair = hue.contrastPair
        let ratio = (luminance(pair.accent) + 0.05) / (luminance(pair.canvas) + 0.05)
        #expect(ratio >= 3, "\(hue) \(ratio)")
    }

    /// Body text is Snow: 4.5:1 everywhere.
    @Test(arguments: MonoHue.allCases) func textIsReadableOnEveryCanvas(_ hue: MonoHue) {
        let ratio = (luminance(0xF5F5F7) + 0.05) / (luminance(hue.contrastPair.canvas) + 0.05)
        #expect(ratio >= 4.5, "\(hue) \(ratio)")
    }

    @Test(arguments: MonoHue.allCases) func captionsAreReadable(_ hue: MonoHue) {
        let ratio = (luminance(hue.labelHex) + 0.05) / (luminance(hue.contrastPair.canvas) + 0.05)
        #expect(ratio >= 4.5, "\(hue) \(ratio)")
    }

    @Test func theMarkerOfTheArcSitsOnTheArc() {
        let size = CGSize(width: 200, height: 40)
        let arc = MonoArcMeter.Arc(inset: 9)
        #expect(abs(arc.point(at: 1, in: size).x - 191) < 1)
        #expect(arc.point(at: 0, in: size).x < 11)
        #expect(arc.point(at: 0.5, in: size).y < arc.point(at: 0, in: size).y)
    }
}

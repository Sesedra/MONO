// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoDesignSystem
import Testing
@testable import MonoCreative

@Suite("Creative · colour arithmetic")
struct CreativeColorTests {
    private func parsed(_ text: String, _ format: CreativeColorFormat) -> CreativeColor? {
        try? CreativeColorParser.parse(text, as: format).get()
    }

    @Test("every written form reads back as exactly the same colour, across the whole cube")
    func roundTrips() {
        var checked = 0
        var failures: [String] = []
        // 17 is coprime with 256 steps enough to visit odd and even bytes; the
        // last value is always included.
        let bytes = Array(stride(from: 0, through: 255, by: 11)) + [1, 2, 127, 128, 254, 255]
        for r in bytes { for g in bytes { for b in bytes {
            let color = CreativeColor(red: UInt8(r), green: UInt8(g), blue: UInt8(b))
            for format in CreativeColorFormat.allCases where parsed(color.text(format), format) != color {
                failures.append(color.text(format))
            }
            checked += 1
        } } }
        #expect(checked > 25_000)
        #expect(failures.isEmpty, "\(failures.prefix(5))")
    }

    @Test("every opacity survives the three forms")
    func alphaRoundTrips() {
        for alpha in 0...255 {
            let color = CreativeColor(red: 18, green: 200, blue: 99, alpha: UInt8(alpha))
            for format in CreativeColorFormat.allCases { #expect(parsed(color.text(format), format) == color, "\(alpha) \(format)") }
        }
    }

    @Test("known values")
    func known() {
        let pink = CreativeColor(red: 0xFF, green: 0x5C, blue: 0x9A)
        #expect(pink.text(.hex) == "#FF5C9A" && pink.text(.hex, hash: false) == "FF5C9A")
        #expect(pink.text(.rgb) == "rgb(255, 92, 154)")
        #expect(pink.glanceHSL == "337° 100 68")
        #expect(CreativeColor(red: 255, green: 0, blue: 0).text(.hsl) == "hsl(0, 100%, 50%)")
        #expect(CreativeColor(red: 0, green: 0, blue: 0).text(.hsl) == "hsl(0, 0%, 0%)")
        #expect(CreativeColor(red: 255, green: 255, blue: 255).text(.hsl) == "hsl(0, 0%, 100%)")
        #expect(CreativeColor(red: 0, green: 0, blue: 255).hsl.hue == 240)
        #expect(CreativeColor(red: 0, green: 255, blue: 0).hsl.hue == 120)
        // Magenta side of red: the hue wraps instead of going negative.
        #expect((300..<360).contains(CreativeColor(red: 255, green: 0, blue: 10).hsl.hue))
        let half = CreativeColor(red: 255, green: 92, blue: 154, alpha: 128)
        #expect(half.text(.hex) == "#FF5C9A80")
        #expect(half.text(.rgb) == "rgba(255, 92, 154, 0.5)")
        // Whole numbers name fewer colours than bytes: decimals only then.
        #expect(CreativeColor(red: 1, green: 1, blue: 1).text(.hsl) == "hsl(0, 0%, 0.4%)")
    }

    @Test("what a field accepts")
    func accepts() {
        let pink = CreativeColor(red: 255, green: 92, blue: 154)
        for text in ["#ff5c9a", "FF5C9A", "  #FF5C9A\n", "ff5c9aff"] { #expect(parsed(text, .hex) == pink, "\(text)") }
        #expect(parsed("#abc", .hex) == CreativeColor(red: 0xAA, green: 0xBB, blue: 0xCC))
        #expect(parsed("#abc8", .hex)?.alpha == 0x88)
        for text in ["rgb(255, 92, 154)", "255 92 154", "255,92,154", "RGB(255 92 154)", "rgba(255, 92, 154, 1)", "rgb(255 92 154 / 100%)"] {
            #expect(parsed(text, .rgb) == pink, "\(text)")
        }
        #expect(parsed("hsl(360, 100%, 50%)", .hsl) == CreativeColor(red: 255, green: 0, blue: 0))
        #expect(parsed("120° 100 50", .hsl) == CreativeColor(red: 0, green: 255, blue: 0))
        #expect(parsed("hsla(120deg 100% 50% / .5)", .hsl)?.alpha == 128)
        #expect(CreativeColorParser.parse("hsl(120, 100%, 50%)") == CreativeColor(red: 0, green: 255, blue: 0))
        #expect(CreativeColorParser.parse("nothing") == nil)
    }

    @Test("what a field refuses, and why", arguments: [
        ("", CreativeColorFormat.hex, CreativeColorIssue.empty), ("#", .hex, .empty),
        ("FF5C9", .hex, .hexLength), ("GG0000", .hex, .hexDigits), ("+12345", .hex, .hexDigits),
        ("１２３", .hex, .hexDigits), (String(repeating: "A", count: 5_000), .hex, .hexLength),
        ("1, 2", .rgb, .valueCount), ("1 2 3 4 5", .rgb, .valueCount), ("256 0 0", .rgb, .rgbRange),
        ("-1 0 0", .rgb, .rgbRange), ("nan 0 0", .rgb, .notANumber), ("inf 0 0", .rgb, .notANumber),
        ("0x10 0 0", .rgb, .notANumber), ("1e2 0 0", .rgb, .notANumber), ("1 2 3 1.5", .rgb, .alphaRange),
        ("361 0 0", .hsl, .hslRange), ("10 101% 0%", .hsl, .hslRange), ("hsl(", .hsl, .valueCount),
    ])
    func refuses(text: String, format: CreativeColorFormat, issue: CreativeColorIssue) {
        #expect(CreativeColorParser.parse(text, as: format) == .failure(issue))
    }

    @Test("Display P3 is converted to sRGB, and a colour outside sRGB says so")
    func displayP3() throws {
        let p3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        func convert(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) throws -> CreativeColor.Conversion {
            let color = try #require(CGColor(colorSpace: p3, components: [r, g, b, 1]))
            return try #require(CreativeColor.converting(color))
        }
        let red = try convert(1, 0, 0)
        #expect(red.wasClipped && red.color == CreativeColor(red: 255, green: 0, blue: 0))
        // sRGB's own red, as Display P3 writes it.
        let inside = try convert(0.9175, 0.2003, 0.1387)
        #expect(!inside.wasClipped)
        #expect(inside.color.red >= 254 && inside.color.green <= 2 && inside.color.blue <= 2)
        // The numbers are not simply copied across.
        #expect(try convert(0.2, 0.6, 0.3).color != CreativeColor(unitRed: 0.2, green: 0.6, blue: 0.3))
        let grey = try convert(0.5, 0.5, 0.5)
        #expect(!grey.wasClipped && grey.color == CreativeColor(red: 128, green: 128, blue: 128))
        for white in [try convert(1, 1, 1), try convert(0, 0, 0)] { #expect(!white.wasClipped) }
    }

    @Test("colours of other models, and those that are not colours")
    func otherSpaces() {
        #expect(CreativeColor.converting(NSColor(white: 1, alpha: 0.5))?.color == CreativeColor(red: 255, green: 255, blue: 255, alpha: 128))
        #expect(CreativeColor.converting(NSColor(srgbRed: 1, green: 92 / 255, blue: 154 / 255, alpha: 1))?.color.hexDigits == "FF5C9A")
        #expect(CreativeColor.converting(NSColor(patternImage: NSImage(size: NSSize(width: 4, height: 4)))) == nil)
        #expect(CreativeColor(unitRed: .nan, green: 2, blue: -1) == CreativeColor(red: 0, green: 255, blue: 0))
    }

    @Test("the text on a colour can always be read")
    func ink() {
        for r in stride(from: 0, through: 255, by: 15) { for g in stride(from: 0, through: 255, by: 15) { for b in stride(from: 0, through: 255, by: 51) {
            let color = CreativeColor(red: UInt8(r), green: UInt8(g), blue: UInt8(b))
            #expect(MonoContrast.ratio(color.ink, color.components) >= MonoContrast.text)
        } } }
        #expect(CreativeColor(red: 0xFF, green: 0x5C, blue: 0x9A).ink == .black)
        #expect(CreativeColor(red: 20, green: 30, blue: 60).ink == .white)
        // Almost transparent black is a light surface.
        #expect(CreativeColor(red: 0, green: 0, blue: 0, alpha: 10).ink == .black)
    }
}

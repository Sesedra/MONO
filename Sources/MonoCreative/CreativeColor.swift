// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoDesignSystem

// The colour Creative works with, and the exact arithmetic between its three
// written forms.
//
// A colour is four bytes in sRGB. Every form MONO writes (HEX, RGB, HSL)
// denotes exactly those four bytes: reading back what was copied always gives
// the same colour. HSL is the only one that needs care, because whole numbers
// of degrees and percent name fewer colours than bytes do; it is written with
// as many decimals as that colour needs, usually none.

/// A colour in sRGB, eight bits per channel.
public struct CreativeColor: Hashable, Sendable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8
    public var alpha: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8 = 255) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// Channels 0…1, rounded to the nearest byte. Values outside are clamped.
    public init(unitRed red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.init(red: Self.byte(red), green: Self.byte(green), blue: Self.byte(blue), alpha: Self.byte(alpha))
    }

    static func byte(_ value: Double) -> UInt8 {
        guard value.isFinite else { return 0 }
        return UInt8((min(max(value, 0), 1) * 255).rounded())
    }

    public var isOpaque: Bool { alpha == 255 }
    public var opaque: CreativeColor { CreativeColor(red: red, green: green, blue: blue) }

    public var components: MonoRGBA {
        MonoRGBA(red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255, alpha: Double(alpha) / 255)
    }

    // MARK: HSL

    /// Hue 0..<360, saturation and lightness 0…100.
    public struct HSL: Equatable, Sendable {
        public var hue: Double
        public var saturation: Double
        public var lightness: Double

        public init(hue: Double, saturation: Double, lightness: Double) {
            self.hue = hue
            self.saturation = saturation
            self.lightness = lightness
        }
    }

    public var hsl: HSL {
        // Integer extremes: no comparison of rounded numbers.
        let (r, g, b) = (Int(red), Int(green), Int(blue))
        let high = max(r, g, b), low = min(r, g, b)
        let sum = high + low, spread = high - low
        let lightness = Double(sum) / 510 * 100
        guard spread > 0 else { return HSL(hue: 0, saturation: 0, lightness: lightness) }
        let saturation = Double(spread) / Double(sum <= 255 ? sum : 510 - sum) * 100
        let d = Double(spread)
        let sector: Double = if high == r {
            Double(g - b) / d + (g < b ? 6 : 0)
        } else if high == g {
            Double(b - r) / d + 2
        } else {
            Double(r - g) / d + 4
        }
        return HSL(hue: sector * 60, saturation: saturation, lightness: lightness)
    }

    public init(_ hsl: HSL, alpha: UInt8 = 255) {
        var hue = hsl.hue.truncatingRemainder(dividingBy: 360)
        if hue < 0 { hue += 360 }
        let s = min(max(hsl.saturation, 0), 100) / 100
        let l = min(max(hsl.lightness, 0), 100) / 100
        let a = s * min(l, 1 - l)
        func channel(_ n: Double) -> UInt8 {
            let k = (n + hue / 30).truncatingRemainder(dividingBy: 12)
            return Self.byte(l - a * max(-1, min(k - 3, 9 - k, 1)))
        }
        self.init(red: channel(0), green: channel(8), blue: channel(4), alpha: alpha)
    }

    // MARK: Colour spaces

    /// A colour of any space, converted to sRGB by ColorSync.
    public struct Conversion: Equatable, Sendable {
        public let color: CreativeColor
        /// The original lies outside sRGB (a saturated colour of a Display P3
        /// screen): what is kept is the nearest value per channel, not the
        /// colour itself. The interface says so.
        public let wasClipped: Bool
    }

    /// `nil` for a colour with no components to convert (a pattern).
    ///
    /// The conversion goes through *extended* sRGB, which can hold values
    /// under 0 and over 1. Converting straight to sRGB would clamp in
    /// silence and a P3 red would pass for an exact sRGB one.
    public static func converting(_ color: CGColor) -> Conversion? {
        guard color.pattern == nil,
              let space = CGColorSpace(name: CGColorSpace.extendedSRGB),
              let converted = color.converted(to: space, intent: .relativeColorimetric, options: nil),
              let c = converted.components, c.count == 4
        else { return nil }
        // Half a byte of tolerance: conversion noise is not a wider gamut.
        let tolerance = 0.5 / 255
        let clipped = c[0..<3].contains { $0 < -tolerance || $0 > 1 + tolerance }
        return Conversion(
            color: CreativeColor(unitRed: c[0], green: c[1], blue: c[2], alpha: c[3]), wasClipped: clipped
        )
    }

    public static func converting(_ color: NSColor) -> Conversion? {
        // Catalogue and pattern colours have no component of their own.
        guard color.type != .pattern else { return nil }
        return converting(color.cgColor)
    }

    // MARK: Ink

    /// The text colour that reads best on this colour: black or white. One of
    /// the two always reaches 4.5:1 on an opaque colour. A translucent one is
    /// judged over both squares of the checkerboard it is drawn on.
    public var ink: MonoRGBA {
        func worst(_ ink: MonoRGBA) -> Double {
            let grounds = isOpaque ? [MonoRGBA.white] : [Self.checkerLight, Self.checkerDark]
            return grounds.map { MonoContrast.ratio(of: ink, on: [$0, components]) }.min() ?? 1
        }
        return worst(.black) >= worst(.white) ? .black : .white
    }

    public static let checkerLight = MonoRGBA(red: 1, green: 1, blue: 1)
    public static let checkerDark = MonoRGBA(red: 0.8, green: 0.8, blue: 0.8)
}

// MARK: - Written forms

public enum CreativeColorFormat: String, CaseIterable, Sendable {
    case hex, rgb, hsl

    /// Not translated: these are names.
    public var name: String { rawValue.uppercased() }
}

public extension CreativeColor {
    /// The colour as text, ready to paste. Alpha is written only when the
    /// colour is translucent.
    func text(_ format: CreativeColorFormat, hash: Bool = true) -> String {
        switch format {
        case .hex:
            return (hash ? "#" : "") + hexDigits
        case .rgb:
            return isOpaque
                ? "rgb(\(red), \(green), \(blue))"
                : "rgba(\(red), \(green), \(blue), \(alphaText))"
        case .hsl:
            let (h, s, l) = hslText
            return isOpaque ? "hsl(\(h), \(s)%, \(l)%)" : "hsla(\(h), \(s)%, \(l)%, \(alphaText))"
        }
    }

    /// `RRGGBB`, or `RRGGBBAA` when translucent.
    var hexDigits: String {
        let bytes = isOpaque ? [red, green, blue] : [red, green, blue, alpha]
        return bytes.map { String(format: "%02X", $0) }.joined()
    }

    /// "336° 100 68": the short form under the value on a tile. Rounded, for
    /// the eye; what is copied is `text(.hsl)`.
    var glanceHSL: String {
        let hsl = hsl
        return "\(Int(hsl.hue.rounded()) % 360)° \(Int(hsl.saturation.rounded())) \(Int(hsl.lightness.rounded()))"
    }

    /// 0…1 with the fewest decimals that give the same byte back.
    private var alphaText: String {
        let value = Double(alpha) / 255
        for digits in 0...3 {
            let text = Self.decimal(value, digits: digits)
            if let read = Double(text), Self.byte(read) == alpha { return text }
        }
        return Self.decimal(value, digits: 4)
    }

    private var hslText: (String, String, String) {
        let exact = hsl
        for digits in 0...3 {
            let parts = [exact.hue, exact.saturation, exact.lightness].map { Self.decimal($0, digits: digits) }
            let read = parts.compactMap(Double.init)
            if CreativeColor(HSL(hue: read[0], saturation: read[1], lightness: read[2])) == opaque {
                return (parts[0] == "360" ? "0" : parts[0], parts[1], parts[2])
            }
        }
        // Unreachable: three decimals are finer than a byte everywhere.
        return ("\(exact.hue)", "\(exact.saturation)", "\(exact.lightness)")
    }

    /// Fixed decimals with a dot whatever the language, trailing zeros cut.
    private static func decimal(_ value: Double, digits: Int) -> String {
        var text = String(format: "%.\(digits)f", value)
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return text
    }
}

// MARK: - Reading what is typed

/// Why a typed value is not a colour. `message` is a localisation key.
public enum CreativeColorIssue: Error, Equatable, Sendable {
    case empty, hexDigits, hexLength, valueCount, notANumber, rgbRange, hslRange, alphaRange

    public var message: String {
        switch self {
        case .empty: "Type a value"
        case .hexDigits: "Only 0–9 and A–F"
        case .hexLength: "3, 4, 6 or 8 digits"
        case .valueCount: "Three values, and an optional opacity"
        case .notANumber: "One of the values is not a number"
        case .rgbRange: "Each value goes from 0 to 255"
        case .hslRange: "Hue 0 to 360, the others 0 to 100"
        case .alphaRange: "Opacity goes from 0 to 1"
        }
    }
}

public enum CreativeColorParser {
    /// Reads `text` in one form, strictly: nothing is guessed or clamped.
    public static func parse(_ text: String, as format: CreativeColorFormat) -> Result<CreativeColor, CreativeColorIssue> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return .failure(.empty) }
        // No colour is this long: a pasted document is refused before it is split.
        guard trimmed.utf8.count <= 64 else { return .failure(format == .hex ? .hexLength : .valueCount) }
        do {
            return .success(try format == .hex ? hex(trimmed) : functional(trimmed, format))
        } catch {
            return .failure(error)
        }
    }

    /// Reads a colour in whichever form it is written.
    public static func parse(_ text: String) -> CreativeColor? {
        let lowered = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let format: CreativeColorFormat = lowered.hasPrefix("rgb") ? .rgb : (lowered.hasPrefix("hsl") ? .hsl : .hex)
        return try? parse(text, as: format).get()
    }

    private static func hex(_ text: String) throws(CreativeColorIssue) -> CreativeColor {
        var digits = Array(text.utf8)
        if digits.first == UInt8(ascii: "#") { digits.removeFirst() }
        guard !digits.isEmpty else { throw .empty }
        var values: [UInt8] = []
        for digit in digits {
            switch digit {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): values.append(digit - UInt8(ascii: "0"))
            case UInt8(ascii: "a")...UInt8(ascii: "f"): values.append(digit - UInt8(ascii: "a") + 10)
            default: throw .hexDigits
            }
        }
        let bytes: [UInt8]
        switch values.count {
        case 3, 4: bytes = values.map { $0 * 17 }
        case 6, 8: bytes = stride(from: 0, to: values.count, by: 2).map { values[$0] * 16 + values[$0 + 1] }
        default: throw .hexLength
        }
        return CreativeColor(red: bytes[0], green: bytes[1], blue: bytes[2], alpha: bytes.count == 4 ? bytes[3] : 255)
    }

    /// `rgb(1, 2, 3)`, `1 2 3`, `hsl(336 100% 68% / 0.5)`…
    private static func functional(
        _ text: String, _ format: CreativeColorFormat
    ) throws(CreativeColorIssue) -> CreativeColor {
        var body = Substring(text)
        for prefix in [format.rawValue + "a", format.rawValue] where body.hasPrefix(prefix) {
            body = body.dropFirst(prefix.count)
            break
        }
        body = Substring(body.trimmingCharacters(in: .whitespaces))
        if body.hasPrefix("("), body.hasSuffix(")") { body = body.dropFirst().dropLast() }
        let parts = body.split { $0 == "," || $0 == "/" || $0.isWhitespace }.map(String.init)
        guard parts.count == 3 || parts.count == 4 else { throw .valueCount }

        var alpha: UInt8 = 255
        if parts.count == 4 {
            let isPercent = parts[3].hasSuffix("%")
            let value = try number(isPercent ? String(parts[3].dropLast()) : parts[3]) / (isPercent ? 100 : 1)
            guard (0...1).contains(value) else { throw .alphaRange }
            alpha = CreativeColor.byte(value)
        }
        if format == .rgb {
            var bytes: [UInt8] = []
            for part in parts[0..<3] {
                let value = try number(part)
                guard (0...255).contains(value) else { throw .rgbRange }
                bytes.append(UInt8(value.rounded()))
            }
            return CreativeColor(red: bytes[0], green: bytes[1], blue: bytes[2], alpha: alpha)
        }
        var hueText = parts[0]
        for unit in ["deg", "°"] where hueText.hasSuffix(unit) { hueText = String(hueText.dropLast(unit.count)) }
        let hue = try number(hueText)
        let saturation = try number(parts[1].hasSuffix("%") ? String(parts[1].dropLast()) : parts[1])
        let lightness = try number(parts[2].hasSuffix("%") ? String(parts[2].dropLast()) : parts[2])
        guard (0...360).contains(hue), (0...100).contains(saturation), (0...100).contains(lightness) else { throw .hslRange }
        return CreativeColor(.init(hue: hue, saturation: saturation, lightness: lightness), alpha: alpha)
    }

    /// Digits, one dot, an optional sign. `Double(_:)` alone would also take
    /// "nan", "inf" and "0x1p3".
    private static func number(_ text: String) throws(CreativeColorIssue) -> Double {
        guard text.allSatisfy({ ("0"..."9").contains($0) || $0 == "." || $0 == "-" }), let value = Double(text) else {
            throw .notANumber
        }
        return value
    }
}

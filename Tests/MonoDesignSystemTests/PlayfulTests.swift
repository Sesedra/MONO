// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import Testing
@testable import MonoDesignSystem

@Suite struct PlayfulPaletteTests {
    private func ratio(_ a: PlayfulColor, _ b: PlayfulColor) -> Double {
        MonoContrast.ratio(MonoRGBA(hex: a.hex), MonoRGBA(hex: b.hex))
    }

    /// Every pair of colours that carries small text.
    @Test func textIsReadable() {
        typealias P = PlayfulPalette
        let pairs: [(String, PlayfulColor, PlayfulColor)] = [
            ("year", P.ink, P.coralCanvas), ("clock, day", P.ink, P.daySky), ("clock, night", P.paper, P.nightSky),
            ("calendar", P.ink, P.sun), ("coin, tile", P.paper, P.ink), ("coin, now", P.ink, P.sun),
            ("coin, never", P.ink, P.lilac), ("look away", P.paper, P.forest), ("look away, time", P.leafText, P.forest),
        ]
        for (name, text, canvas) in pairs {
            #expect(ratio(text, canvas) >= MonoContrast.text, "\(name): \(ratio(text, canvas))")
        }
    }

    /// Large figures, and the parts of a drawing that say something.
    @Test func figuresStandOut() {
        typealias P = PlayfulPalette
        let pairs: [(String, PlayfulColor, PlayfulColor)] = [
            ("year, figure", P.paper, P.coralCanvas), ("year, blocks", P.paper, P.coralShade),
            ("calendar, upper", P.sun, P.ink), ("calendar, lower", P.ink, P.paper), ("calendar, falling", P.ink, P.paperShade),
            ("hands, day", P.ink, P.paper), ("hands, night", P.paper, P.nightDial), ("ring", P.leaf, P.forest),
        ]
        for (name, figure, canvas) in pairs {
            #expect(ratio(figure, canvas) >= MonoContrast.graphic, "\(name): \(ratio(figure, canvas))")
        }
    }
}

@MainActor
@Suite struct PlayfulShapesTests {
    @Test(arguments: Array("0123456789%")) func everyNumeralIsCut(_ character: Character) throws {
        let numeral = try #require(CutPaperNumeral(character))
        let rect = CGRect(x: 10, y: 20, width: 50, height: 70)
        let bounds = numeral.path(in: rect).boundingRect
        #expect(abs(bounds.minX - 10) < 0.01 && abs(bounds.maxY - 90) < 0.01)
        #expect(numeral.aspect > 0.3 && numeral.aspect < 1)
        #expect(CutPaperNumeral("x") == nil)
    }

    @Test(arguments: ["0%", "71%", "100%"]) func theFigureHoldsInItsFrame(_ text: String) {
        let numerals = text.compactMap(CutPaperNumeral.init)
        for size in [CGSize(width: 105, height: 54), CGSize(width: 300, height: 54), CGSize(width: 60, height: 80)] {
            let height = CutPaperFigure.height(of: numerals, in: size)
            #expect(height > 0 && height <= size.height)
            #expect(numerals.reduce(0) { $0 + $1.aspect } * height <= size.width)
        }
        #expect(CutPaperFigure.height(of: [], in: CGSize(width: 10, height: 10)) == 0)
    }

    @Test func theBlocksStopAtTheValue() {
        let rect = CGRect(x: 0, y: 0, width: 297, height: 22.8)
        #expect(CutPaperBlocks.Row(share: 0).path(in: rect).isEmpty)
        #expect(abs(CutPaperBlocks.Row(share: 1).path(in: rect).boundingRect.maxX - 297) < 0.01)
        #expect(abs(CutPaperBlocks.Row(share: 0.5).path(in: rect).boundingRect.maxX - 147) < 0.01)
        #expect(CutPaperBlocks.Row(share: 7).path(in: rect).boundingRect.maxX <= 297.01)
    }

    @Test func vectorsAreReadAsFigmaWritesThem() {
        let path = PlayfulVector.parse("M 0 53 C 65 -17 130 -17 196 53 L 0 60 Z")
        var kinds = ""
        path.forEach { element in
            switch element {
            case .move: kinds += "M"
            case .line: kinds += "L"
            case .curve: kinds += "C"
            case .quadCurve: kinds += "Q"
            case .closeSubpath: kinds += "Z"
            }
        }
        #expect(kinds == "MCLZ")
        #expect(PlayfulVector.parse("").isEmpty)
    }

    @Test func lettersBecomeOutlines() {
        let now = PlayfulLettering.outline("NOW", width: .expanded).boundingRect
        let narrow = PlayfulLettering.outline("NOW", width: .compressed).boundingRect
        #expect(now.width > narrow.width && narrow.width > 0)
        #expect(now.height > 50 && now.height < 100)
        #expect(PlayfulLettering.outline("", width: .expanded).isEmpty)
    }

    @Test func theRingRunsOnlyInAWindowAndOnlyWithAnEnd() {
        let ring = CountdownRingView(frame: NSRect(x: 0, y: 0, width: 40, height: 40))
        ring.seesWindow = { _ in true }
        ring.configure(end: Date(timeIntervalSinceNow: 20), total: 20, lineWidth: 3, color: .red)
        #expect(!ring.isAnimating)
        let window = NSWindow(contentRect: ring.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = ring
        #expect(ring.isAnimating)
        ring.configure(end: nil, total: 20, lineWidth: 3, color: .red)
        #expect(!ring.isAnimating)
        ring.configure(end: Date(timeIntervalSinceNow: -1), total: 20, lineWidth: 3, color: .red)
        #expect(!ring.isAnimating)
        window.contentView = nil
    }
}

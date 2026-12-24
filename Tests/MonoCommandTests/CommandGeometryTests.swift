// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import Testing
@testable import MonoCommand

private func screen(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, menuBar: CGFloat = 25, dock: CGFloat = 70) -> CommandScreen {
    CommandScreen(
        frame: CGRect(x: x, y: y, width: width, height: height),
        visibleFrame: CGRect(x: x, y: y + dock, width: width, height: height - menuBar - dock)
    )
}

private func contains(_ outer: CGRect, _ inner: CGRect) -> Bool {
    inner.minX >= outer.minX - 0.5 && inner.maxX <= outer.maxX + 0.5
        && inner.minY >= outer.minY - 0.5 && inner.maxY <= outer.maxY + 0.5
}

@Suite("Palette geometry")
struct CommandGeometryTests {
    @Test("on an ordinary display the palette has its ideal size, centred, a fifth of the way down")
    func ordinary() {
        let visible = screen(0, 0, 1440, 900).visibleFrame
        let frame = CommandPanelLayout.paletteFrame(in: visible)
        #expect(frame.size == CommandPanelLayout.idealSize)
        #expect(abs(frame.midX - visible.midX) <= 0.5)
        #expect(abs(frame.maxY - (visible.maxY - visible.height * 0.2)) <= 1)
        #expect(contains(visible, frame))
    }

    @Test("on a short display the palette is as tall as the usable area allows and stays inside it")
    func short() {
        let visible = CGRect(x: 0, y: 40, width: 1024, height: 420)
        let frame = CommandPanelLayout.paletteFrame(in: visible)
        let expectedHeight: CGFloat = 388
        #expect(frame.height == expectedHeight)
        #expect(frame.width == CommandPanelLayout.idealSize.width)
        #expect(contains(visible, frame))
        #expect(frame.minY - visible.minY >= 15.5)
        #expect(visible.maxY - frame.maxY >= 15.5)
    }

    @Test("on a narrow display the palette narrows, down to the full width of a tiny one")
    func narrow() {
        let narrow = CGRect(x: 0, y: 0, width: 500, height: 700)
        let expectedWidth: CGFloat = 468
        #expect(CommandPanelLayout.paletteFrame(in: narrow).width == expectedWidth)
        #expect(contains(narrow, CommandPanelLayout.paletteFrame(in: narrow)))

        let tiny = CGRect(x: 0, y: 0, width: 300, height: 150)
        let frame = CommandPanelLayout.paletteFrame(in: tiny)
        #expect(frame.width == 300)
        #expect(frame.height == 150)
        #expect(contains(tiny, frame))
    }

    @Test("on a very wide display the palette keeps its width and stays in the middle")
    func wide() {
        let visible = screen(0, 0, 5120, 1440).visibleFrame
        let frame = CommandPanelLayout.paletteFrame(in: visible)
        #expect(frame.width == CommandPanelLayout.idealSize.width)
        #expect(abs(frame.midX - 2560) <= 0.5)
        #expect(contains(visible, frame))
    }

    @Test("displays to the left of or below the main one have negative coordinates")
    func negativeCoordinates() {
        for visible in [
            CGRect(x: -1920, y: -180, width: 1920, height: 1055),
            CGRect(x: -2560, y: 900, width: 2560, height: 1415),
            CGRect(x: 200, y: -1440, width: 3440, height: 1415),
            CGRect(x: -800.5, y: -600.25, width: 800, height: 575),
        ] {
            let frame = CommandPanelLayout.paletteFrame(in: visible)
            #expect(contains(visible, frame))
            #expect(abs(frame.midX - visible.midX) <= 1)
            #expect(frame.origin.x == frame.origin.x.rounded())
            #expect(frame.origin.y == frame.origin.y.rounded())
        }
    }

    @Test("whatever the usable area, the palette is inside it and no larger than ideal")
    func alwaysInside() {
        var generator = SeededGenerator(seed: 42)
        for _ in 0..<500 {
            let visible = CGRect(
                x: CGFloat.random(in: -6000...6000, using: &generator).rounded(),
                y: CGFloat.random(in: -3000...3000, using: &generator).rounded(),
                width: CGFloat.random(in: 120...6000, using: &generator).rounded(),
                height: CGFloat.random(in: 80...3000, using: &generator).rounded()
            )
            let frame = CommandPanelLayout.paletteFrame(in: visible)
            #expect(contains(visible, frame), "\(visible) → \(frame)")
            #expect(frame.width <= CommandPanelLayout.idealSize.width)
            #expect(frame.height <= CommandPanelLayout.idealSize.height)
            #expect(frame.width >= min(CommandPanelLayout.minimumSize.width, visible.width) - 0.5)
            #expect(frame.height >= min(CommandPanelLayout.minimumSize.height, visible.height) - 0.5)
            #expect(CommandPanelLayout.paletteSize(in: visible) == frame.size)
        }
    }

    @Test("the window is the palette plus the shadow margin")
    func window() {
        let visible = screen(0, 0, 1440, 900).visibleFrame
        let palette = CommandPanelLayout.paletteFrame(in: visible)
        let window = CommandPanelLayout.windowFrame(in: visible)
        #expect(window == palette.insetBy(dx: -32, dy: -32))
    }

    @Test("the palette opens on the display that has the keyboard, else under the pointer, else the first")
    func screenChoice() {
        let main = screen(0, 0, 1440, 900)
        let left = screen(-1920, -100, 1920, 1080)
        let above = screen(0, 900, 2560, 1440)
        let screens = [main, left, above]
        #expect(CommandPanelLayout.screenIndex(screens: screens, keyboardScreen: 1, pointer: CGPoint(x: 100, y: 100)) == 1)
        #expect(CommandPanelLayout.screenIndex(screens: screens, keyboardScreen: nil, pointer: CGPoint(x: -500, y: 300)) == 1)
        #expect(CommandPanelLayout.screenIndex(screens: screens, keyboardScreen: nil, pointer: CGPoint(x: 700, y: 1500)) == 2)
        // A stale index (a display was unplugged) falls back to the pointer.
        #expect(CommandPanelLayout.screenIndex(screens: screens, keyboardScreen: 7, pointer: CGPoint(x: 700, y: 1500)) == 2)
        #expect(CommandPanelLayout.screenIndex(screens: screens, keyboardScreen: -1, pointer: CGPoint(x: 10, y: 10)) == 0)
        // The pointer is nowhere (between displays): the first.
        #expect(CommandPanelLayout.screenIndex(screens: screens, keyboardScreen: nil, pointer: CGPoint(x: 9000, y: 9000)) == 0)
        #expect(CommandPanelLayout.screenIndex(screens: [], keyboardScreen: 0, pointer: .zero) == nil)
    }

    @Test("a pointer on the edge shared by two displays belongs to one of them only")
    func sharedEdge() {
        let main = screen(0, 0, 1440, 900)
        let right = screen(1440, 0, 1440, 900)
        #expect(CommandPanelLayout.screenIndex(screens: [main, right], keyboardScreen: nil, pointer: CGPoint(x: 1440, y: 10)) == 1)
        #expect(CommandPanelLayout.screenIndex(screens: [main, right], keyboardScreen: nil, pointer: CGPoint(x: 1439.9, y: 10)) == 0)
    }

    @Test("the list is as tall as its rows and headers")
    func listHeight() {
        let empty = CommandPaletteMetrics.listHeight(sections: [], rowHeight: 44, showsNote: false)
        #expect(empty == 12)
        // Padding and three rows: the rows touch, the highlight separates them.
        let one = CommandPaletteMetrics.listHeight(sections: [(false, 3)], rowHeight: 44, showsNote: false)
        let expectedOne: CGFloat = 144
        #expect(one == expectedOne)
        // Padding 12; header and a row 72; header and two rows 116; the note 28.
        let two = CommandPaletteMetrics.listHeight(sections: [(true, 1), (true, 2), (false, 0)], rowHeight: 44, showsNote: true)
        let expectedTwo: CGFloat = 228
        #expect(two == expectedTwo)
        // The field (56), the footer (36) and two lines are not the list's.
        let expectedContent: CGFloat = 374
        #expect(CommandPaletteMetrics.maximumContentHeight(paletteHeight: 468) == expectedContent)
        #expect(CommandPaletteMetrics.maximumContentHeight(paletteHeight: 100) == 60)
    }
}

/// A small deterministic generator, so a failure can be reproduced.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

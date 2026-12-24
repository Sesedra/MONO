// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import MonoCore
import Testing
@testable import MonoWindows

// QA, iteration 03, wave 2.
//
// The frames below were derived by hand, in Accessibility coordinates
// (origin at the top-left corner of the primary display, y downwards, a
// window positioned by its top-left corner), from the size and position of
// each display alone. They do not go through `DisplayArrangement`: the
// windows are created with Accessibility frames written as numbers, and what
// the engine sends to the fake window system is compared with numbers.
//
// Every usable area here has even dimensions, so no expectation depends on
// which way a half point is rounded.
//
// Evidence class: simulated. No real window was moved.

/// A display written the way `NSScreen` reports it (AppKit coordinates).
private func display(
    _ id: UInt32, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat,
    top: CGFloat = 24, bottom: CGFloat = 0, left: CGFloat = 0, right: CGFloat = 0,
    primary: Bool = false, safeAreaTop: CGFloat = 0, scale: CGFloat = 2
) -> WindowDisplay {
    WindowDisplay(
        id: id, uuid: "QA-\(id)",
        frame: CGRect(x: x, y: y, width: width, height: height),
        visibleFrame: CGRect(x: x + left, y: y + bottom, width: width - left - right, height: height - top - bottom),
        safeAreaTop: safeAreaTop, backingScale: scale, isPrimary: primary, isBuiltIn: primary, name: "QA \(id)"
    )
}

struct WindowsHandCase: Sendable, CustomTestStringConvertible {
    let name: String
    let displays: [WindowDisplay]
    /// Where the window starts, in Accessibility coordinates.
    let start: CGRect
    let layout: WindowLayout
    /// Where it must end, in Accessibility coordinates.
    let expected: CGRect

    var testDescription: String { name }
}

/// 1440 × 900 at the origin, menu bar 24, Dock 76 at the bottom: the usable
/// area is 1440 × 800, from y = 24 to y = 824 in Accessibility coordinates.
private let primary = display(1, x: 0, y: 0, width: 1440, height: 900, top: 24, bottom: 76, primary: true)
/// 1920 × 1080 above the primary one, shifted 240 to the left. Its top-left
/// corner is 1080 above the origin: (−240, −1080). Usable from y = −1056.
private let above = display(2, x: -240, y: 900, width: 1920, height: 1080, scale: 1)
/// 1920 × 1080 below. Top-left corner at (0, 900). Usable from y = 924.
private let below = display(3, x: 0, y: -1080, width: 1920, height: 1080, scale: 1)
/// 1920 × 1080 to the left, its bottom 90 under the primary's. Its top is at
/// AppKit y = 990, that is 90 above the origin: top-left (−1920, −90).
private let leftward = display(4, x: -1920, y: -90, width: 1920, height: 1080, scale: 1)
/// 2560 × 1440 to the right, its bottom 270 under the primary's. Top at
/// AppKit y = 1170: top-left (1440, −270). Usable from y = −246, 1416 high.
private let rightward = display(5, x: 1440, y: -270, width: 2560, height: 1440, scale: 1)

let windowsHandCases: [WindowsHandCase] = [
    // The primary display alone.
    WindowsHandCase(name: "primary, left half", displays: [primary],
             start: CGRect(x: 300, y: 200, width: 600, height: 400), layout: .leftHalf,
             expected: CGRect(x: 0, y: 24, width: 720, height: 800)),
    WindowsHandCase(name: "primary, right half", displays: [primary],
             start: CGRect(x: 300, y: 200, width: 600, height: 400), layout: .rightHalf,
             expected: CGRect(x: 720, y: 24, width: 720, height: 800)),
    WindowsHandCase(name: "primary, top half", displays: [primary],
             start: CGRect(x: 300, y: 200, width: 600, height: 400), layout: .topHalf,
             expected: CGRect(x: 0, y: 24, width: 1440, height: 400)),
    WindowsHandCase(name: "primary, bottom half", displays: [primary],
             start: CGRect(x: 300, y: 200, width: 600, height: 400), layout: .bottomHalf,
             expected: CGRect(x: 0, y: 424, width: 1440, height: 400)),
    WindowsHandCase(name: "primary, top right quarter", displays: [primary],
             start: CGRect(x: 300, y: 200, width: 600, height: 400), layout: .topRight,
             expected: CGRect(x: 720, y: 24, width: 720, height: 400)),
    WindowsHandCase(name: "primary, bottom left quarter", displays: [primary],
             start: CGRect(x: 300, y: 200, width: 600, height: 400), layout: .bottomLeft,
             expected: CGRect(x: 0, y: 424, width: 720, height: 400)),
    WindowsHandCase(name: "primary, left third", displays: [primary],
             start: CGRect(x: 300, y: 200, width: 600, height: 400), layout: .leftThird,
             expected: CGRect(x: 0, y: 24, width: 480, height: 800)),
    WindowsHandCase(name: "primary, centre third", displays: [primary],
             start: CGRect(x: 300, y: 200, width: 600, height: 400), layout: .centreThird,
             expected: CGRect(x: 480, y: 24, width: 480, height: 800)),
    WindowsHandCase(name: "primary, right two thirds", displays: [primary],
             start: CGRect(x: 300, y: 200, width: 600, height: 400), layout: .rightTwoThirds,
             expected: CGRect(x: 480, y: 24, width: 960, height: 800)),
    WindowsHandCase(name: "primary, maximise", displays: [primary],
             start: CGRect(x: 300, y: 200, width: 600, height: 400), layout: .maximise,
             expected: CGRect(x: 0, y: 24, width: 1440, height: 800)),
    // Centre keeps 600 × 400: x = (1440 − 600) / 2, y = 24 + (800 − 400) / 2.
    WindowsHandCase(name: "primary, centre", displays: [primary],
             start: CGRect(x: 10, y: 30, width: 600, height: 400), layout: .centre,
             expected: CGRect(x: 420, y: 224, width: 600, height: 400)),

    // A display above: negative y in Accessibility coordinates.
    WindowsHandCase(name: "display above, left half", displays: [primary, above],
             start: CGRect(x: -200, y: -1000, width: 600, height: 400), layout: .leftHalf,
             expected: CGRect(x: -240, y: -1056, width: 960, height: 1056)),
    WindowsHandCase(name: "display above, bottom right quarter", displays: [primary, above],
             start: CGRect(x: -200, y: -1000, width: 600, height: 400), layout: .bottomRight,
             expected: CGRect(x: 720, y: -528, width: 960, height: 528)),
    // A display below: y beyond the primary's height.
    WindowsHandCase(name: "display below, right half", displays: [primary, below],
             start: CGRect(x: 100, y: 1000, width: 600, height: 400), layout: .rightHalf,
             expected: CGRect(x: 960, y: 924, width: 960, height: 1056)),
    WindowsHandCase(name: "display below, top half", displays: [primary, below],
             start: CGRect(x: 100, y: 1000, width: 600, height: 400), layout: .topHalf,
             expected: CGRect(x: 0, y: 924, width: 1920, height: 528)),
    // A display to the left: negative x, and a top edge above the origin.
    WindowsHandCase(name: "display left, maximise", displays: [primary, leftward],
             start: CGRect(x: -1500, y: 100, width: 600, height: 400), layout: .maximise,
             expected: CGRect(x: -1920, y: -66, width: 1920, height: 1056)),
    WindowsHandCase(name: "display left, right half", displays: [primary, leftward],
             start: CGRect(x: -1500, y: 100, width: 600, height: 400), layout: .rightHalf,
             expected: CGRect(x: -960, y: -66, width: 960, height: 1056)),
    // A larger display to the right, another scale factor: points are points.
    WindowsHandCase(name: "display right, top half", displays: [primary, rightward],
             start: CGRect(x: 2000, y: 0, width: 600, height: 400), layout: .topHalf,
             expected: CGRect(x: 1440, y: -246, width: 2560, height: 708)),
    WindowsHandCase(name: "display right, bottom left quarter", displays: [primary, rightward],
             start: CGRect(x: 2000, y: 0, width: 600, height: 400), layout: .bottomLeft,
             expected: CGRect(x: 1440, y: 462, width: 1280, height: 708)),
    // The primary display is not the first in the list the system gives.
    WindowsHandCase(name: "primary listed last, display above, maximise", displays: [above, primary],
             start: CGRect(x: -200, y: -1000, width: 600, height: 400), layout: .maximise,
             expected: CGRect(x: -240, y: -1056, width: 1920, height: 1056)),
    // Four displays around the primary one: each case above must still hold.
    WindowsHandCase(name: "five displays, window on the left one, left half", displays: [primary, above, below, leftward, rightward],
             start: CGRect(x: -1500, y: 100, width: 600, height: 400), layout: .leftHalf,
             expected: CGRect(x: -1920, y: -66, width: 960, height: 1056)),

    // The Dock on the left (80 wide), no Dock at the bottom: usable 1360 × 876 from x = 80.
    WindowsHandCase(name: "Dock on the left, left half",
             displays: [display(1, x: 0, y: 0, width: 1440, height: 900, top: 24, left: 80, primary: true)],
             start: CGRect(x: 300, y: 200, width: 600, height: 400), layout: .leftHalf,
             expected: CGRect(x: 80, y: 24, width: 680, height: 876)),
    WindowsHandCase(name: "Dock on the left, right half",
             displays: [display(1, x: 0, y: 0, width: 1440, height: 900, top: 24, left: 80, primary: true)],
             start: CGRect(x: 300, y: 200, width: 600, height: 400), layout: .rightHalf,
             expected: CGRect(x: 760, y: 24, width: 680, height: 876)),
    // The Dock on the right.
    WindowsHandCase(name: "Dock on the right, right half",
             displays: [display(1, x: 0, y: 0, width: 1440, height: 900, top: 24, right: 80, primary: true)],
             start: CGRect(x: 300, y: 200, width: 600, height: 400), layout: .rightHalf,
             expected: CGRect(x: 680, y: 24, width: 680, height: 876)),
    // Menu bar and Dock hidden: the whole display.
    WindowsHandCase(name: "menu bar and Dock hidden, maximise",
             displays: [display(1, x: 0, y: 0, width: 1440, height: 900, top: 0, primary: true)],
             start: CGRect(x: 300, y: 200, width: 600, height: 400), layout: .maximise,
             expected: CGRect(x: 0, y: 0, width: 1440, height: 900)),
    // A camera housing 38 points high, the system reporting the top as free
    // (menu bar hidden): nothing goes under the housing.
    WindowsHandCase(name: "camera housing with the top reported free, maximise",
             displays: [display(1, x: 0, y: 0, width: 1512, height: 982, top: 0, primary: true, safeAreaTop: 38)],
             start: CGRect(x: 300, y: 200, width: 600, height: 400), layout: .maximise,
             expected: CGRect(x: 0, y: 38, width: 1512, height: 944)),
    WindowsHandCase(name: "camera housing with the top reported free, top left quarter",
             displays: [display(1, x: 0, y: 0, width: 1512, height: 982, top: 0, primary: true, safeAreaTop: 38)],
             start: CGRect(x: 300, y: 200, width: 600, height: 400), layout: .topLeft,
             expected: CGRect(x: 0, y: 38, width: 756, height: 472)),
]

@MainActor
@Suite("QA · Windows geometry: frames derived by hand, in Accessibility coordinates")
struct WindowsHandDerivedGeometryQATests {
    /// A window that starts at an Accessibility frame written as numbers.
    private func scene(_ displays: [WindowDisplay], start: CGRect) -> (FakeWindowSystem, WindowsEngine, FakeWindow) {
        let system = FakeWindowSystem(displays: displays)
        system.launch(Fixture.editor, pid: 200)
        system.frontmostPID = 200
        let window = FakeWindow(id: 9_001, pid: 200, frame: start)
        window.minSize = CGSize(width: 50, height: 50)
        system.windows.insert(window, at: 0)
        system.focused[200] = window.id
        let engine = WindowsEngine(system: system, permissions: FakePermissions(system: system))
        return (system, engine, window)
    }

    @Test("every layout family, on displays above, below, left and right of the primary one", arguments: windowsHandCases)
    func handDerived(_ example: WindowsHandCase) {
        let (system, engine, window) = scene(example.displays, start: example.start)
        let report = engine.placeFrontWindow(example.layout)
        #expect(report.outcome == .placed)
        #expect(window.frame == example.expected)
        // What was sent, not only where the fake ended up.
        let positions = system.calls.compactMap { call -> CGPoint? in
            if case .setPosition(_, let point) = call { return point }
            return nil
        }
        #expect(positions.last == example.expected.origin)
        let sizes = system.calls.compactMap { call -> CGSize? in
            if case .setSize(_, let size) = call { return size }
            return nil
        }
        if example.start.size != example.expected.size {
            #expect(sizes.first == example.expected.size)
        }
    }

    @Test("next display keeps the relative position and proportion; the numbers are worked out by hand")
    func nextDisplay() {
        // On the primary display the window is the middle half of the usable
        // area in both directions: x = 1440 / 4, y = 24 + 800 / 4.
        let (_, engine, window) = scene([primary, rightward], start: CGRect(x: 360, y: 224, width: 720, height: 400))
        #expect(engine.placeFrontWindow(.nextDisplay).outcome == .placed)
        // On the right display (usable 2560 × 1416 from (1440, −246)):
        // x = 1440 + 2560 / 4, y = −246 + 1416 / 4, half of each dimension.
        #expect(window.frame == CGRect(x: 2080, y: 108, width: 1280, height: 708))
        #expect(engine.placeFrontWindow(.previousDisplay).outcome == .placed)
        #expect(window.frame == CGRect(x: 360, y: 224, width: 720, height: 400))
    }

    @Test("restore returns to the hand-written frame on a display with negative coordinates")
    func restoreAcrossNegativeCoordinates() {
        let start = CGRect(x: -200, y: -1000, width: 600, height: 400)
        let (_, engine, window) = scene([primary, above], start: start)
        #expect(engine.placeFrontWindow(.rightHalf).outcome == .placed)
        #expect(window.frame == CGRect(x: 720, y: -1056, width: 960, height: 1056))
        #expect(engine.restoreFrontWindow().outcome == .placed)
        #expect(window.frame == start)
    }

    @Test("the conversion agrees with a derivation that goes through the display, not through the primary's height")
    func conversionByAnotherRoute() {
        // Another route to the same number: how far the display's top edge is
        // from the primary's (measured upwards in AppKit, so it is subtracted),
        // plus how far the rectangle's top edge is below its display's.
        let all = [primary, above, below, leftward, rightward]
        let arrangement = DisplayArrangement(all)
        var generator = SplitMix64(seed: 0x51A3)
        for display in all {
            for _ in 0..<200 {
                let width = CGFloat(generator.next(in: 1...Int(display.frame.width)))
                let height = CGFloat(generator.next(in: 1...Int(display.frame.height)))
                let x = display.frame.minX + CGFloat(generator.next(in: 0...Int(display.frame.width - width)))
                let y = display.frame.minY + CGFloat(generator.next(in: 0...Int(display.frame.height - height)))
                let rect = CGRect(x: x, y: y, width: width, height: height)

                let displayTopAboveOrigin = display.frame.maxY - primary.frame.maxY
                let belowDisplayTop = display.frame.maxY - rect.maxY
                let expected = CGRect(x: x, y: -displayTopAboveOrigin + belowDisplayTop, width: width, height: height)

                let converted = arrangement.accessibilityRect(fromAppKit: rect)
                #expect(converted == expected)
                #expect(arrangement.appKitRect(fromAccessibility: converted) == rect)
            }
        }
    }
}

/// A small deterministic generator: the same seed gives the same cases on
/// every run and every machine.
struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func next(in range: ClosedRange<Int>) -> Int {
        let span = UInt64(range.upperBound - range.lowerBound + 1)
        return range.lowerBound + Int(next() % span)
    }

    mutating func pick<Element>(_ elements: [Element]) -> Element {
        elements[next(in: 0...(elements.count - 1))]
    }
}

@Suite("QA · Windows geometry: properties over generated displays")
struct WindowsGeneratedGeometryQATests {
    /// A usable area as the system could report it: any origin, negative
    /// included, any size from a sliver to an ultra-wide display.
    private static func usableAreas(count: Int, seed: UInt64) -> [CGRect] {
        var generator = SplitMix64(seed: seed)
        return (0..<count).map { _ in
            let width = CGFloat(generator.pick([1, 2, 3, 40, 319, 640, 1024, 1360, 1440, 1707, 2560, 3008, 5120]))
            let height = CGFloat(generator.pick([1, 2, 3, 30, 200, 480, 805, 876, 1056, 1416, 1692]))
            let x = CGFloat(generator.next(in: -6000...6000))
            let y = CGFloat(generator.next(in: -4000...4000))
            return CGRect(x: x, y: y, width: width, height: height)
        }
    }

    private static let tiled: [WindowLayout] = WindowLayout.allCases.filter { $0.unitRect != nil }

    @Test("every layout is on whole points, inside the usable area, at least one point wide and high")
    func insideAndWhole() {
        for usable in Self.usableAreas(count: 600, seed: 0xC0FFEE) {
            for gap in [0, 1, 7, 8, 32] as [CGFloat] {
                for layout in Self.tiled {
                    let frame = WindowLayoutGeometry.frame(for: layout.unitRect!, in: usable, gap: gap)
                    #expect(frame.isOnWholePoints)
                    #expect(frame.width >= 1 && frame.height >= 1)
                    #expect(frame.width.isFinite && frame.height.isFinite)
                    // A usable area narrower than one point per tile cannot
                    // hold the tile: it may stick out by that one point.
                    let slack: CGFloat = usable.width < 4 || usable.height < 4 ? 1 : 0
                    #expect(usable.insetBy(dx: -slack, dy: -slack).encloses(frame), "\(layout) in \(usable), gap \(gap): \(frame)")
                }
            }
        }
    }

    @Test("without a gap, neighbours meet exactly and together they are the usable area")
    func tiling() {
        func frame(_ layout: WindowLayout, _ usable: CGRect) -> CGRect {
            WindowLayoutGeometry.frame(for: layout.unitRect!, in: usable, gap: 0)
        }
        for usable in Self.usableAreas(count: 600, seed: 0xBADC0DE) where usable.width >= 6 && usable.height >= 6 {
            let left = frame(.leftHalf, usable), right = frame(.rightHalf, usable)
            #expect(left.minX == usable.minX && right.maxX == usable.maxX)
            #expect(left.maxX == right.minX)
            #expect(left.minY == usable.minY && left.maxY == usable.maxY)
            #expect(abs(left.width - right.width) <= 1)

            let top = frame(.topHalf, usable), bottom = frame(.bottomHalf, usable)
            // AppKit coordinates: the top half is the one with the larger y.
            #expect(top.maxY == usable.maxY && bottom.minY == usable.minY)
            #expect(top.minY == bottom.maxY)
            #expect(abs(top.height - bottom.height) <= 1)

            let thirds = [frame(.leftThird, usable), frame(.centreThird, usable), frame(.rightThird, usable)]
            #expect(thirds[0].minX == usable.minX && thirds[2].maxX == usable.maxX)
            #expect(thirds[0].maxX == thirds[1].minX && thirds[1].maxX == thirds[2].minX)
            #expect(frame(.leftTwoThirds, usable).maxX == thirds[2].minX)
            #expect(frame(.rightTwoThirds, usable).minX == thirds[1].minX)

            let quarters = [frame(.topLeft, usable), frame(.topRight, usable), frame(.bottomLeft, usable), frame(.bottomRight, usable)]
            #expect(quarters[0].maxX == quarters[1].minX && quarters[2].maxX == quarters[3].minX)
            #expect(quarters[0].minY == quarters[2].maxY && quarters[1].minY == quarters[3].maxY)
            #expect(quarters[0].maxY == usable.maxY && quarters[3].minY == usable.minY)
            let area = quarters.reduce(CGFloat(0)) { $0 + $1.width * $1.height }
            #expect(area == usable.width * usable.height)

            #expect(frame(.maximise, usable) == usable)
        }
    }

    @Test("with a gap, the borders get the whole gap and two neighbours are one gap apart, within a point")
    func gaps() {
        for usable in Self.usableAreas(count: 400, seed: 0xFEED) where usable.width >= 200 && usable.height >= 200 {
            for gap in [1, 7, 8, 15, 32] as [CGFloat] {
                let left = WindowLayoutGeometry.frame(for: WindowLayout.leftHalf.unitRect!, in: usable, gap: gap)
                let right = WindowLayoutGeometry.frame(for: WindowLayout.rightHalf.unitRect!, in: usable, gap: gap)
                #expect(left.minX - usable.minX == gap)
                #expect(usable.maxX - right.maxX == gap)
                #expect(usable.maxY - left.maxY == gap && left.minY - usable.minY == gap)
                #expect(abs((right.minX - left.maxX) - gap) <= 1)
                #expect(right.minX >= left.maxX, "two tiles never overlap")
            }
        }
    }

    @Test("a usable area on half points still gives whole points, never more than half a point outside")
    func fractionalUsableArea() {
        let usable = CGRect(x: -1279.5, y: 22.5, width: 1279, height: 777)
        for layout in Self.tiled {
            let frame = WindowLayoutGeometry.frame(for: layout.unitRect!, in: usable, gap: 0)
            #expect(frame.isOnWholePoints)
            #expect(usable.insetBy(dx: -0.5, dy: -0.5).encloses(frame))
        }
    }

    @Test("a window keeps its place when it goes to another display and comes back, whatever the two displays")
    func transposeRoundTrip() {
        let areas = Self.usableAreas(count: 200, seed: 0xD15C).filter { $0.width >= 640 && $0.height >= 480 }
        for (source, destination) in zip(areas, areas.dropFirst()) {
            // A window that is a quarter of the source, a quarter in.
            let window = CGRect(
                x: (source.minX + source.width / 4).rounded(), y: (source.minY + source.height / 4).rounded(),
                width: (source.width / 2).rounded(), height: (source.height / 2).rounded()
            )
            let there = WindowLayoutGeometry.transposed(window, from: source, to: destination)
            #expect(destination.encloses(there))
            #expect(there.isOnWholePoints)
            let back = WindowLayoutGeometry.transposed(there, from: destination, to: source)
            // Rounding on a small display loses at most a few points on a large one.
            let tolerance = max(source.width / destination.width, source.height / destination.height, 1) + 1
            #expect(abs(back.minX - window.minX) <= tolerance && abs(back.minY - window.minY) <= tolerance)
            #expect(abs(back.width - window.width) <= tolerance && abs(back.height - window.height) <= tolerance)
        }
    }

    @Test("the usable area never leaves the display and never reaches under the housing, whatever the system reports")
    func usableAreaIsBounded() {
        var generator = SplitMix64(seed: 0xA11CE)
        for _ in 0..<500 {
            let frame = CGRect(
                x: CGFloat(generator.next(in: -5000...5000)), y: CGFloat(generator.next(in: -3000...3000)),
                width: CGFloat(generator.next(in: 320...5120)), height: CGFloat(generator.next(in: 240...2880))
            )
            // A visible frame that may stick out, be empty or be elsewhere.
            let visible = CGRect(
                x: frame.minX + CGFloat(generator.next(in: -200...200)), y: frame.minY + CGFloat(generator.next(in: -200...200)),
                width: frame.width + CGFloat(generator.next(in: -200...200)), height: frame.height + CGFloat(generator.next(in: -200...200))
            )
            let housing = CGFloat(generator.pick([0, 0, 32, 37, 38]))
            let display = WindowDisplay(id: 1, frame: frame, visibleFrame: visible, safeAreaTop: housing, isPrimary: true)
            let usable = display.usableArea
            #expect(frame.encloses(usable))
            #expect(usable.maxY <= frame.maxY - housing + 0.001)
            #expect(usable.width >= 0 && usable.height >= 0)
        }
    }
}

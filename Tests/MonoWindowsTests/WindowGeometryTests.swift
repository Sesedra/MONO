// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import Testing
@testable import MonoWindows

@Suite("Windows geometry: coordinates and usable areas")
struct WindowCoordinateTests {
    @Test("the top-left corner of the primary display is the Accessibility origin")
    func origin() {
        let arrangement = DisplayArrangement([Displays.laptop()])
        // AppKit: a 400×300 window whose top edge touches the top of a 900-point display.
        let appKit = CGRect(x: 0, y: 600, width: 400, height: 300)
        #expect(arrangement.accessibilityRect(fromAppKit: appKit) == CGRect(x: 0, y: 0, width: 400, height: 300))
        // Bottom-left corner of the display.
        #expect(arrangement.accessibilityRect(fromAppKit: CGRect(x: 0, y: 0, width: 10, height: 10)).origin == CGPoint(x: 0, y: 890))
    }

    @Test("displays above, below and left of the primary get the signs the Accessibility API uses")
    func negativeCoordinates() {
        let above = DisplayArrangement([Displays.laptop(), Displays.external(at: CGPoint(x: -300, y: 900))])
        // The external display's top-left corner: AppKit (-300, 900 + 1440).
        let topLeftAbove = above.accessibilityRect(fromAppKit: CGRect(x: -300, y: 900 + 1440 - 100, width: 100, height: 100))
        #expect(topLeftAbove.origin == CGPoint(x: -300, y: -1440))

        let below = DisplayArrangement([Displays.laptop(), Displays.external(at: CGPoint(x: 0, y: -1440))])
        let bottomBelow = below.accessibilityRect(fromAppKit: CGRect(x: 0, y: -1440, width: 100, height: 100))
        #expect(bottomBelow.origin == CGPoint(x: 0, y: 900 + 1440 - 100))

        let left = DisplayArrangement([Displays.laptop(), Displays.external(at: CGPoint(x: -2560, y: 100))])
        let onLeft = left.accessibilityRect(fromAppKit: CGRect(x: -2560, y: 100, width: 50, height: 50))
        #expect(onLeft.origin == CGPoint(x: -2560, y: 900 - 150))
    }

    @Test("conversion is its own inverse on every arrangement", arguments: Displays.arrangements.map(\.name))
    func roundTrip(name: String) throws {
        let displays = try #require(Displays.arrangements.first { $0.name == name }).displays
        let arrangement = DisplayArrangement(displays)
        for display in displays {
            for frame in [
                display.frame, display.visibleFrame,
                CGRect(x: display.frame.midX - 123.5, y: display.frame.midY - 77.25, width: 311, height: 207),
                CGRect(x: display.frame.minX - 40, y: display.frame.maxY - 10, width: 200, height: 100),
            ] {
                let there = arrangement.accessibilityRect(fromAppKit: frame)
                #expect(arrangement.appKitRect(fromAccessibility: there) == frame)
                #expect(there.size == frame.size)
                #expect(there.minX == frame.minX)
            }
        }
    }

    @Test("the primary display decides the flip, wherever it is in the list")
    func primaryNotFirst() {
        let external = Displays.external(at: CGPoint(x: -2560, y: 0))
        let arrangement = DisplayArrangement([external, Displays.laptop()])
        #expect(arrangement.primary?.id == 1)
        #expect(arrangement.accessibilityRect(fromAppKit: CGRect(x: 0, y: 800, width: 100, height: 100)).origin == .zero)
    }

    @Test("with no display the conversion still returns finite values")
    func noDisplay() {
        let arrangement = DisplayArrangement([])
        let rect = arrangement.accessibilityRect(fromAppKit: CGRect(x: 10, y: 20, width: 30, height: 40))
        #expect(rect == CGRect(x: 10, y: -60, width: 30, height: 40))
        #expect(arrangement.display(containing: rect) == nil)
        #expect(arrangement.primary == nil)
    }

    @Test("the usable area excludes the menu bar and the Dock, wherever the Dock is")
    func usableAreas() {
        #expect(Displays.laptop().usableArea == CGRect(x: 0, y: 70, width: 1440, height: 805))
        #expect(Displays.laptop(dock: .left(68)).usableArea == CGRect(x: 68, y: 0, width: 1372, height: 875))
        #expect(Displays.laptop(dock: .right(68)).usableArea == CGRect(x: 0, y: 0, width: 1372, height: 875))
        #expect(Displays.laptop(dock: .hidden).usableArea == CGRect(x: 0, y: 0, width: 1440, height: 875))
        #expect(Displays.laptop(dock: .hidden, menuBar: 0).usableArea == CGRect(x: 0, y: 0, width: 1440, height: 900))
    }

    @Test("the usable area never reaches under the camera housing, even if the system says the top is free")
    func notch() {
        let reported = Displays.notched()
        #expect(reported.usableArea.maxY == 944, "\(reported.usableArea) \(reported.visibleFrame)")

        // Menu bar hidden: the visible frame claims the whole height.
        var hidden = reported
        hidden.visibleFrame = hidden.frame
        #expect(hidden.usableArea.maxY == 944, "\(hidden.usableArea)")
        #expect(hidden.usableArea.minY == 0)
    }

    @Test("a visible frame that sticks out of the display, or is empty, is corrected")
    func defensiveUsableArea() {
        var display = Displays.laptop()
        display.visibleFrame = CGRect(x: -100, y: -100, width: 3000, height: 3000)
        #expect(display.usableArea == display.frame)
        display.visibleFrame = .zero
        #expect(display.usableArea == display.frame)
    }
}

@Suite("Windows geometry: which display")
struct WindowDisplayChoiceTests {
    let arrangement = DisplayArrangement([Displays.laptop(), Displays.external(at: CGPoint(x: 1440, y: 0))])

    @Test("a window belongs to the display it overlaps most")
    func largestIntersection() {
        #expect(arrangement.display(containing: CGRect(x: 100, y: 100, width: 400, height: 300))?.id == 1)
        #expect(arrangement.display(containing: CGRect(x: 1200, y: 100, width: 1000, height: 300))?.id == 2)
        #expect(arrangement.display(containing: CGRect(x: 900, y: 100, width: 700, height: 300))?.id == 1)
    }

    @Test("equal overlaps go to the display that contains the centre")
    func tie() {
        // 300 points on each side of the border at x = 1440; the centre is
        // exactly on it, which belongs to the display on the right.
        let straddling = CGRect(x: 1140, y: 100, width: 600, height: 300)
        #expect(arrangement.display(containing: straddling)?.id == 2)
        // Reversed list: the answer does not depend on the order.
        let reversed = DisplayArrangement(arrangement.displays.reversed())
        #expect(reversed.display(containing: straddling)?.id == 2)
    }

    @Test("a window that touches no display belongs to the nearest one")
    func offScreen() {
        #expect(arrangement.display(containing: CGRect(x: 5000, y: 100, width: 300, height: 200))?.id == 2)
        #expect(arrangement.display(containing: CGRect(x: -900, y: -900, width: 300, height: 200))?.id == 1)
    }

    @Test("next and previous walk the displays left to right and wrap around")
    func order() throws {
        let three = DisplayArrangement([
            Displays.laptop(),
            Displays.external(id: 3, at: CGPoint(x: 1440, y: 0)),
            Displays.external(id: 2, at: CGPoint(x: -2560, y: 0)),
        ])
        #expect(three.ordered.map(\.id) == [2, 1, 3])
        let laptop = try #require(three.display(id: 1))
        #expect(three.display(after: laptop, offset: 1)?.id == 3)
        #expect(three.display(after: laptop, offset: -1)?.id == 2)
        let last = try #require(three.display(id: 3))
        #expect(three.display(after: last, offset: 1)?.id == 2)
    }

    @Test("stacked displays are ordered top to bottom")
    func stacked() {
        let stacked = DisplayArrangement([Displays.laptop(), Displays.external(at: CGPoint(x: 0, y: 900))])
        #expect(stacked.ordered.map(\.id) == [2, 1])
    }

    @Test("with one display there is no other display")
    func single() {
        let single = DisplayArrangement([Displays.laptop()])
        #expect(single.display(after: single.displays[0], offset: 1) == nil)
        #expect(single.display(after: single.displays[0], offset: -1) == nil)
    }
}

@Suite("Windows geometry: layouts")
struct WindowLayoutGeometryTests {
    static let names = Displays.arrangements.map(\.name)

    private func displays(_ name: String) throws -> [WindowDisplay] {
        try #require(Displays.arrangements.first { $0.name == name }).displays
    }

    private func frame(_ layout: WindowLayout, in usable: CGRect, gap: CGFloat = 0) throws -> CGRect {
        WindowLayoutGeometry.frame(for: try #require(layout.unitRect), in: usable, gap: gap)
    }

    @Test("every tiling layout stays inside the usable area, on whole points, on every display", arguments: names)
    func insideUsableArea(name: String) throws {
        for display in try displays(name) {
            let usable = display.usableArea
            for layout in WindowLayout.allCases {
                guard let unit = layout.unitRect else { continue }
                let frame = WindowLayoutGeometry.frame(for: unit, in: usable)
                #expect(frame.isOnWholePoints, "\(layout) on \(name)")
                #expect(usable.insetBy(dx: -0.5, dy: -0.5).encloses(frame), "\(layout) on \(name): \(frame) in \(usable)")
                #expect(frame.width >= 1 && frame.height >= 1)
                // Never under the camera housing, never under the menu bar.
                #expect(frame.maxY <= display.frame.maxY - display.safeAreaTop + 0.5)
                #expect(frame.maxY <= display.visibleFrame.maxY + 0.5)
            }
        }
    }

    @Test("halves, thirds and quarters meet exactly: no seam, no overlap", arguments: names)
    func partitions(name: String) throws {
        for display in try displays(name) {
            let usable = display.usableArea
            let whole = try frame(.maximise, in: usable)

            let left = try frame(.leftHalf, in: usable), right = try frame(.rightHalf, in: usable)
            #expect(left.maxX == right.minX)
            #expect(left.minX == whole.minX && right.maxX == whole.maxX)
            #expect(left.height == whole.height && right.height == whole.height)
            #expect(abs(left.width - right.width) <= 1)

            let top = try frame(.topHalf, in: usable), bottom = try frame(.bottomHalf, in: usable)
            #expect(bottom.maxY == top.minY)
            #expect(top.maxY == whole.maxY && bottom.minY == whole.minY)

            let first = try frame(.leftThird, in: usable), second = try frame(.centreThird, in: usable)
            let third = try frame(.rightThird, in: usable)
            #expect(first.maxX == second.minX && second.maxX == third.minX)
            #expect(first.minX == whole.minX && third.maxX == whole.maxX)
            #expect(first.width + second.width + third.width == whole.width)

            let wideLeft = try frame(.leftTwoThirds, in: usable), wideRight = try frame(.rightTwoThirds, in: usable)
            #expect(wideLeft.maxX == third.minX)
            #expect(wideRight.minX == first.maxX)

            let topLeft = try frame(.topLeft, in: usable), topRight = try frame(.topRight, in: usable)
            let bottomLeft = try frame(.bottomLeft, in: usable), bottomRight = try frame(.bottomRight, in: usable)
            #expect(topLeft.maxX == topRight.minX && bottomLeft.maxX == bottomRight.minX)
            #expect(topLeft.minY == bottomLeft.maxY && topRight.minY == bottomRight.maxY)
            #expect(topLeft == left.intersection(top) && bottomRight == right.intersection(bottom))
            let area = [topLeft, topRight, bottomLeft, bottomRight].reduce(0) { $0 + $1.width * $1.height }
            #expect(area == whole.width * whole.height)
        }
    }

    @Test("maximise fills the usable area and nothing more: it is not full screen", arguments: names)
    func maximise(name: String) throws {
        for display in try displays(name) {
            let frame = try frame(.maximise, in: display.usableArea)
            #expect(FrameComparison.same(frame, display.usableArea))
            if display.frame.height - display.usableArea.height > 2 {
                #expect(frame.height < display.frame.height)
            }
        }
    }

    @Test("known values on a 1440×900 display with a 70-point Dock and a 25-point menu bar")
    func knownValues() throws {
        let usable = Displays.laptop().usableArea
        #expect(try frame(.leftHalf, in: usable) == CGRect(x: 0, y: 70, width: 720, height: 805))
        #expect(try frame(.rightHalf, in: usable) == CGRect(x: 720, y: 70, width: 720, height: 805))
        // The top half is the upper one: higher y in AppKit coordinates.
        #expect(try frame(.topHalf, in: usable).minY > (try frame(.bottomHalf, in: usable)).minY)
        #expect(try frame(.topLeft, in: usable).origin == CGPoint(x: 0, y: (try frame(.bottomLeft, in: usable)).maxY))
        #expect(try frame(.leftThird, in: usable).width == 480)
        #expect(try frame(.rightTwoThirds, in: usable) == CGRect(x: 480, y: 70, width: 960, height: 805))
    }

    @Test("a gap is kept to the edges and between neighbours", arguments: [4, 8, 16, 32] as [CGFloat])
    func gaps(gap: CGFloat) throws {
        let usable = Displays.laptop().usableArea
        let left = try frame(.leftHalf, in: usable, gap: gap), right = try frame(.rightHalf, in: usable, gap: gap)
        #expect(left.minX - usable.minX == gap)
        #expect(usable.maxX - right.maxX == gap)
        #expect(right.minX - left.maxX == gap)
        #expect(usable.maxY - left.maxY == gap && left.minY - usable.minY == gap)
        let whole = try frame(.maximise, in: usable, gap: gap)
        #expect(whole == usable.insetBy(dx: gap, dy: gap))
        let middle = try frame(.centreThird, in: usable, gap: gap)
        #expect(middle.minX - (try frame(.leftThird, in: usable, gap: gap)).maxX == gap)
    }

    @Test("a gap larger than the setting allows is bounded, and never inverts a tile on a tiny display")
    func gapBounds() throws {
        let usable = Displays.laptop().usableArea
        #expect(try frame(.maximise, in: usable, gap: 500) == usable.insetBy(dx: 32, dy: 32))
        #expect(try frame(.maximise, in: usable, gap: -5) == usable)
        let tiny = CGRect(x: 0, y: 0, width: 40, height: 30)
        for layout in WindowLayout.allCases {
            guard let unit = layout.unitRect else { continue }
            let frame = WindowLayoutGeometry.frame(for: unit, in: tiny, gap: 32)
            #expect(frame.width >= 1 && frame.height >= 1, "\(layout)")
        }
    }

    @Test("centre keeps the window's size and clamps a window larger than the area")
    func centre() {
        let usable = Displays.laptop().usableArea
        let centred = WindowLayoutGeometry.centred(size: CGSize(width: 801, height: 500), in: usable)
        #expect(centred.size == CGSize(width: 801, height: 500))
        #expect(abs(centred.midX - usable.midX) <= 1 && abs(centred.midY - usable.midY) <= 1)
        #expect(centred.isOnWholePoints)

        let huge = WindowLayoutGeometry.centred(size: CGSize(width: 4000, height: 3000), in: usable)
        #expect(huge == usable)
        let wide = WindowLayoutGeometry.centred(size: CGSize(width: 4000, height: 300), in: usable)
        #expect(wide.width == usable.width && wide.height == 300)
    }

    @Test("clamp moves before it shrinks")
    func clamp() {
        let usable = CGRect(x: 0, y: 70, width: 1440, height: 805)
        #expect(WindowLayoutGeometry.clamp(CGRect(x: 1300, y: 700, width: 400, height: 300), to: usable)
            == CGRect(x: 1040, y: 575, width: 400, height: 300))
        #expect(WindowLayoutGeometry.clamp(CGRect(x: -50, y: 0, width: 400, height: 300), to: usable)
            == CGRect(x: 0, y: 70, width: 400, height: 300))
        #expect(WindowLayoutGeometry.clamp(CGRect(x: 10, y: 80, width: 2000, height: 100), to: usable).width == 1440)
    }

    @Test("unit rectangles round-trip through frames")
    func unitRoundTrip() {
        let usable = Displays.external(at: CGPoint(x: -2560, y: 100)).usableArea
        for layout in WindowLayout.allCases {
            guard let unit = layout.unitRect else { continue }
            let frame = WindowLayoutGeometry.frame(for: unit, in: usable)
            let back = WindowLayoutGeometry.unitRect(of: frame, in: usable)
            #expect(abs(back.x - unit.x) < 0.001 && abs(back.y - unit.y) < 0.001)
            #expect(abs(back.width - unit.width) < 0.001 && abs(back.height - unit.height) < 0.001)
            #expect(WindowLayoutGeometry.frame(for: back, in: usable) == frame)
        }
    }

    @Test("a unit rectangle is forced inside the unit square, whatever was stored")
    func unitClamp() {
        #expect(UnitRect(x: -1, y: 2, width: 5, height: 0).clamped == UnitRect(x: 0, y: 0.95, width: 1, height: 0.05))
        #expect(UnitRect(x: 0.9, y: 0.9, width: 0.5, height: 0.5).clamped == UnitRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))
        let odd = UnitRect(x: .nan, y: .infinity, width: -.infinity, height: .nan).clamped
        #expect(odd.x.isFinite && odd.y.isFinite && odd.width > 0 && odd.height > 0)
    }

    @Test("moving to another display keeps the relative position and proportion")
    func transposed() {
        let source = Displays.laptop().usableArea
        let destination = Displays.external(at: CGPoint(x: 1440, y: -200)).usableArea
        let leftHalf = WindowLayoutGeometry.frame(for: UnitRect(x: 0, y: 0, width: 0.5, height: 1), in: source)
        let moved = WindowLayoutGeometry.transposed(leftHalf, from: source, to: destination)
        #expect(moved == WindowLayoutGeometry.frame(for: UnitRect(x: 0, y: 0, width: 0.5, height: 1), in: destination))

        // A window that stuck out of the source is brought inside.
        let sticking = CGRect(x: source.maxX - 100, y: source.minY - 50, width: 400, height: 300)
        #expect(destination.encloses(WindowLayoutGeometry.transposed(sticking, from: source, to: destination)))
    }

    @Test("a window that kept its own size is settled against the edges, top-left first")
    func settled() {
        let usable = CGRect(x: 0, y: 70, width: 1440, height: 805)
        let rightHalf = CGRect(x: 720, y: 70, width: 720, height: 805)
        // Wider than the layout: pushed back so its right edge is the display's.
        #expect(WindowLayoutGeometry.settled(target: rightHalf, actualSize: CGSize(width: 900, height: 805), in: usable)
            == CGRect(x: 540, y: 70, width: 900, height: 805))
        // Narrower: stays at the target's top-left corner.
        #expect(WindowLayoutGeometry.settled(target: rightHalf, actualSize: CGSize(width: 600, height: 400), in: usable)
            == CGRect(x: 720, y: 475, width: 600, height: 400))
        // Taller than a bottom half: pushed up to stay above the Dock.
        let bottomHalf = CGRect(x: 0, y: 70, width: 1440, height: 402)
        #expect(WindowLayoutGeometry.settled(target: bottomHalf, actualSize: CGSize(width: 1440, height: 600), in: usable).minY == 70)
        // Larger than the area: the top-left corner stays visible.
        let giant = WindowLayoutGeometry.settled(target: usable, actualSize: CGSize(width: 2000, height: 1200), in: usable)
        #expect(giant.minX == 0 && giant.maxY == usable.maxY)
    }
}

@Suite("Windows geometry: outcome of a placement")
struct PlacementOutcomeTests {
    let target = CGRect(x: 720, y: 70, width: 720, height: 805)
    let before = CGRect(x: 100, y: 100, width: 500, height: 400)

    private func classify(actual: CGRect, settled: CGRect? = nil, canResize: Bool = true) -> PlacementOutcome {
        PlacementOutcome.classify(target: target, settled: settled ?? target, before: before, actual: actual, canResize: canResize)
    }

    @Test("within one point of the target is placed")
    func placed() {
        #expect(classify(actual: target) == .placed)
        #expect(classify(actual: target.offsetBy(dx: 0.5, dy: -1)) == .placed)
        #expect(classify(actual: CGRect(x: 720, y: 70, width: 721, height: 804.5)) == .placed)
    }

    @Test("a window that stayed larger hit a minimum size, on the dimension concerned")
    func minimum() {
        let settled = CGRect(x: 540, y: 70, width: 900, height: 805)
        #expect(classify(actual: settled, settled: settled) == .constrained([.minimumWidth]))
        let both = CGRect(x: 540, y: 70, width: 900, height: 850)
        #expect(classify(actual: both, settled: both) == .constrained([.minimumWidth, .minimumHeight]))
    }

    @Test("a window that stayed smaller hit a maximum size or a size step")
    func maximum() {
        let settled = CGRect(x: 720, y: 275, width: 600, height: 600)
        #expect(classify(actual: settled, settled: settled) == .constrained([.maximumWidth, .maximumHeight]))
    }

    @Test("a window that cannot be resized is reported as such, not as a minimum or a maximum")
    func fixedSize() {
        let settled = CGRect(x: 720, y: 475, width: 500, height: 400)
        #expect(classify(actual: settled, settled: settled, canResize: false) == .constrained([.fixedSize]))
    }

    @Test("the right size at the wrong place is a position limit")
    func position() {
        #expect(classify(actual: target.offsetBy(dx: -40, dy: 0)) == .constrained([.position]))
    }

    @Test("a window that did not move at all, and is not where it should be, is a failure")
    func refused() {
        #expect(classify(actual: before) == .failed(.refused))
    }

    @Test("limits are reported in a stable order for the one-line explanation")
    func mainLimit() {
        #expect(PlacementOutcome.constrained([.position, .maximumHeight, .minimumWidth]).mainLimit == .minimumWidth)
        #expect(PlacementOutcome.placed.mainLimit == nil)
    }

    @Test("every outcome maps to a truthful action result and event outcome")
    func results() {
        #expect(PlacementOutcome.placed.actionResult == .success())
        #expect(PlacementOutcome.placed.eventOutcome == .placed)
        #expect(PlacementOutcome.constrained([.minimumWidth]).actionResult
            == .success(message: "The application keeps this window wider than the layout"))
        #expect(PlacementOutcome.constrained([.minimumWidth]).eventOutcome == .constrained)
        #expect(PlacementOutcome.failed(.permissionMissing).actionResult == .permissionRequired(.accessibility))
        #expect(PlacementOutcome.failed(.noWindow).actionResult == .unavailable(reason: "No window to place"))
        #expect(PlacementOutcome.failed(.fullScreen).actionResult == .unavailable(reason: "The window is in full screen"))
        #expect(PlacementOutcome.failed(.notResponding).actionResult == .failed(message: "The application did not answer"))
        #expect(PlacementOutcome.failed(.windowClosed).actionResult
            == .failed(message: "The window was closed before it could be placed"))
        #expect(PlacementOutcome.failed(.refused).eventOutcome == .failed)
    }
}

@Suite("Windows geometry: displays of a profile")
struct DisplayReferenceTests {
    let laptop = Displays.laptop()
    let external = Displays.external(at: CGPoint(x: 1440, y: 0))

    @Test("a reference resolves by role or by stable identifier")
    func resolves() {
        let arrangement = DisplayArrangement([laptop, external])
        #expect(arrangement.resolve(.primary, fallback: .skip, current: external)?.id == 1)
        #expect(arrangement.resolve(.builtIn, fallback: .skip, current: external)?.id == 1)
        #expect(arrangement.resolve(.external, fallback: .skip, current: laptop)?.id == 2)
        #expect(arrangement.resolve(.specific(uuid: "UUID-2"), fallback: .skip, current: laptop)?.id == 2)
        #expect(arrangement.resolve(.current, fallback: .skip, current: external)?.id == 2)
    }

    @Test("an absent display follows the assignment's rule: stay, main display, or skip")
    func fallback() {
        let alone = DisplayArrangement([laptop])
        #expect(alone.resolve(.external, fallback: .current, current: laptop)?.id == 1)
        #expect(alone.resolve(.specific(uuid: "UUID-9"), fallback: .primary, current: nil)?.id == 1)
        #expect(alone.resolve(.specific(uuid: "UUID-9"), fallback: .skip, current: laptop) == nil)
        #expect(alone.resolve(.external, fallback: .skip, current: laptop) == nil)

        let externalOnly = DisplayArrangement([Displays.make(id: 5, size: CGSize(width: 1920, height: 1080), primary: true)])
        #expect(externalOnly.resolve(.builtIn, fallback: .skip, current: nil) == nil)
        #expect(externalOnly.resolve(.builtIn, fallback: .primary, current: nil)?.id == 5)
    }

    @Test("references and placements survive encoding; unknown values fall back instead of failing")
    func coding() throws {
        for reference in [DisplayReference.current, .primary, .builtIn, .external, .specific(uuid: "ABC-1")] {
            let data = try JSONEncoder().encode([reference])
            #expect(try JSONDecoder().decode([DisplayReference].self, from: data) == [reference])
        }
        #expect(try JSONDecoder().decode([DisplayReference].self, from: Data(#"["somethingNew"]"#.utf8)) == [.current])

        for placement in [WindowPlacement.layout(.leftHalf), .layout(.centre), .custom(UnitRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))] {
            let data = try JSONEncoder().encode(placement)
            #expect(try JSONDecoder().decode(WindowPlacement.self, from: data) == placement)
        }
        let unknown = try JSONDecoder().decode(WindowPlacement.self, from: Data(#"{"layout":"hologram"}"#.utf8))
        #expect(unknown == .layout(.maximise))
        // A display move is not something a profile stores.
        let move = try JSONDecoder().decode(WindowPlacement.self, from: Data(#"{"layout":"nextDisplay"}"#.utf8))
        #expect(move == .layout(.maximise))
    }
}

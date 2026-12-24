// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MonoDesignSystem

// Design & Motion, iteration 03. The pure logic behind the palette, the
// layout components and the stacking rules: sizes, navigation, geometry,
// counts. Nothing here judges how a view looks or moves.

@Suite("Design system · palette: sizes, matches, keys")
struct PaletteLogicTests {
    @Test("the palette's top edge depends on the display, never on its height")
    func frameKeepsItsTop() {
        let usable = CGRect(x: 0, y: 72, width: 1512, height: 872)
        let short = MonoPaletteLayout.frame(inUsableFrame: usable, height: 268)
        let tall = MonoPaletteLayout.frame(inUsableFrame: usable, height: 520)
        #expect(short.maxY == tall.maxY)
        #expect(short.width == 640)
        #expect(short.midX == usable.midX)
        // At its tallest it stays inside the usable area.
        let tallest = MonoPaletteLayout.frame(
            inUsableFrame: usable, height: MonoPaletteLayout.maximumHeight(forUsableHeight: usable.height)
        )
        #expect(usable.contains(tallest))
        #expect(tallest.height == 523)
    }

    @Test("a display on another origin, and a narrow one")
    func frameOnOtherDisplays() {
        let external = CGRect(x: 1512, y: -220, width: 2560, height: 1415)
        let frame = MonoPaletteLayout.frame(inUsableFrame: external, height: 400)
        #expect(external.contains(frame))
        #expect(frame.midX == external.midX)
        #expect(MonoPaletteLayout.maximumHeight(forUsableHeight: 1415) == 560)
        #expect(MonoPaletteLayout.width(forUsableWidth: 600) == 552)
        #expect(MonoPaletteLayout.width(forUsableWidth: 200) == 320)
    }

    @Test("the results area is clamped between the state height and what the display allows")
    func resultsHeight() {
        let range = MonoPaletteLayout.resultsHeightRange(usableHeight: 872, chromeHeight: 92)
        #expect(range.lowerBound == MonoPaletteLayout.stateHeight)
        #expect(range.upperBound == 431)
        #expect(MonoPaletteLayout.resultsHeight(forContentHeight: 0, in: range) == 176)
        #expect(MonoPaletteLayout.resultsHeight(forContentHeight: 300.2, in: range) == 301)
        #expect(MonoPaletteLayout.resultsHeight(forContentHeight: 5000, in: range) == 431)
        // A display too small for anything but the minimum.
        let tiny = MonoPaletteLayout.resultsHeightRange(usableHeight: 300, chromeHeight: 92)
        #expect(tiny.lowerBound == tiny.upperBound)
    }

    @Test("character offsets become ranges; offsets outside the text are clamped or dropped")
    func matchRanges() {
        let text = "Safari"
        let ranges = MonoMatchedText.ranges(in: text, offsets: [0..<3, 5..<40, 9..<12, 2..<2])
        #expect(ranges.map { String(text[$0]) } == ["Saf", "i"])
        // Characters, not UTF-16 units.
        let accented = "Café 👩‍💻 notes"
        let found = MonoMatchedText.ranges(in: accented, offsets: [3..<4, 5..<6, 7..<12])
        #expect(found.map { String(accented[$0]) } == ["é", "👩‍💻", "notes"])
        #expect(MonoMatchedText.ranges(in: "", offsets: [0..<3]).isEmpty)
    }

    @Test("matched ranges carry the emphasis; a range from another string is ignored")
    func attributedMatches() {
        let text = "Safari notes"
        let ranges = MonoMatchedText.ranges(in: text, offsets: [0..<3])
        let attributed = MonoMatchedText.attributed(
            text, matches: ranges, font: MonoFont.body, emphasis: MonoFont.body.weight(.semibold)
        )
        #expect(String(attributed.characters) == text)
        let runs = attributed.runs.map { String(attributed[$0.range].characters) }
        #expect(runs == ["Saf", "ari notes"])
        let longer = "A much longer string than the title"
        let foreign = longer.index(longer.startIndex, offsetBy: 20)..<longer.endIndex
        let untouched = MonoMatchedText.attributed(
            "Short", matches: [foreign], font: MonoFont.body, emphasis: MonoFont.headline
        )
        #expect(untouched.runs.count == 1)
    }

    @Test("a long query is shortened before it is repeated")
    func shortenedQuery() {
        #expect(MonoPaletteStateView.shortened("  qzx ") == "qzx")
        let long = String(repeating: "a", count: 80)
        #expect(MonoPaletteStateView.shortened(long) == String(repeating: "a", count: 32) + "…")
    }

    @Test("the field hands over the navigation keys, and Delete only when it is empty")
    @MainActor
    func fieldCommands() {
        typealias Coordinator = MonoPaletteTextInput.Coordinator
        #expect(Coordinator.command(for: #selector(NSResponder.moveUp(_:)), isEmpty: false) == .moveUp)
        #expect(Coordinator.command(for: #selector(NSResponder.moveDown(_:)), isEmpty: false) == .moveDown)
        #expect(Coordinator.command(for: #selector(NSResponder.insertNewline(_:)), isEmpty: false) == .confirm)
        #expect(Coordinator.command(for: #selector(NSResponder.cancelOperation(_:)), isEmpty: false) == .cancel)
        #expect(Coordinator.command(for: #selector(NSResponder.insertTab(_:)), isEmpty: false) == .nextField)
        #expect(Coordinator.command(for: #selector(NSResponder.insertBacktab(_:)), isEmpty: false) == .previousField)
        #expect(Coordinator.command(for: #selector(NSResponder.scrollPageDown(_:)), isEmpty: false) == .pageDown)
        #expect(Coordinator.command(for: #selector(NSResponder.moveToBeginningOfDocument(_:)), isEmpty: false) == .moveToStart)
        #expect(Coordinator.command(for: #selector(NSResponder.deleteBackward(_:)), isEmpty: true) == .deleteAtStart)
        #expect(Coordinator.command(for: #selector(NSResponder.deleteBackward(_:)), isEmpty: false) == nil)
        // Editing keys stay with the field.
        #expect(Coordinator.command(for: #selector(NSResponder.moveLeft(_:)), isEmpty: false) == nil)
        #expect(Coordinator.command(for: #selector(NSResponder.deleteForward(_:)), isEmpty: true) == nil)
    }

    @Test("the actions menu skips entries that are not enabled and stops at both ends")
    @MainActor
    func actionMenuSelection() {
        let items: [MonoActionMenuItem] = [
            .init(id: "open", title: "Open", symbol: "arrow.up.forward.app"),
            .init(id: "hide", title: "Hide", symbol: "eye.slash", isEnabled: false),
            .init(id: "copy", title: "Copy Path", symbol: "doc.on.doc"),
        ]
        #expect(MonoActionMenu.selection(from: nil, moving: .down, in: items) == "open")
        #expect(MonoActionMenu.selection(from: "open", moving: .down, in: items) == "copy")
        #expect(MonoActionMenu.selection(from: "copy", moving: .down, in: items) == "copy")
        #expect(MonoActionMenu.selection(from: "copy", moving: .up, in: items) == "open")
        #expect(MonoActionMenu.selection(from: "open", moving: .up, in: items) == "open")
        #expect(MonoActionMenu.selection(from: "gone", moving: .down, in: items) == "open")
        #expect(MonoActionMenu.selection(from: nil, moving: .down, in: []) == nil)
    }
}

@Suite("Design system · selection: grid navigation and the gliding highlight")
struct SelectionLogicTests {
    @Test("the cursor of a grid stops at the edges")
    func gridEdges() {
        // 5 columns, 15 cells.
        func go(_ index: Int, _ direction: MonoMoveDirection) -> Int? {
            MonoGridNavigation.index(from: index, moving: direction, count: 15, columns: 5)
        }
        #expect(go(0, .left) == 0)
        #expect(go(0, .up) == 0)
        #expect(go(0, .right) == 1)
        #expect(go(0, .down) == 5)
        #expect(go(4, .right) == 4)
        #expect(go(5, .left) == 5)
        #expect(go(14, .down) == 14)
        #expect(go(14, .right) == 14)
        #expect(go(7, .up) == 2)
    }

    @Test("a short last row: down lands on its last cell, right stops at it")
    func gridShortLastRow() {
        // 3 columns, 5 cells: rows [0 1 2] [3 4].
        func go(_ index: Int, _ direction: MonoMoveDirection) -> Int? {
            MonoGridNavigation.index(from: index, moving: direction, count: 5, columns: 3)
        }
        #expect(go(2, .down) == 4)
        #expect(go(1, .down) == 4)
        #expect(go(0, .down) == 3)
        #expect(go(4, .right) == 4)
        #expect(go(4, .up) == 1)
        #expect(go(3, .down) == 3)
    }

    @Test("cells that are not enabled are skipped; with none further the cursor stays")
    func gridSkipsDisabled() {
        let disabled: Set<Int> = [1, 2]
        func go(_ index: Int?, _ direction: MonoMoveDirection) -> Int? {
            MonoGridNavigation.index(from: index, moving: direction, count: 6, columns: 3) { !disabled.contains($0) }
        }
        #expect(go(0, .right) == 0)
        #expect(go(4, .up) == 4)
        #expect(go(nil, .down) == 0)
        #expect(go(99, .down) == 0)
        #expect(MonoGridNavigation.index(from: nil, moving: .down, count: 0, columns: 3) == nil)
        #expect(MonoGridNavigation.index(from: 0, moving: .down, count: 3, columns: 0) == nil)
        #expect(MonoGridNavigation.index(from: nil, moving: .down, count: 2, columns: 1) { _ in false } == nil)
    }

    @Test("the layout picker moves by identifier")
    @MainActor
    func pickerSelection() {
        let items: [MonoLayoutPickerItem<String>] = [
            .init(id: "left", title: "Left half", shape: .leftHalf),
            .init(id: "right", title: "Right half", shape: .rightHalf),
            .init(id: "max", title: "Maximise", shape: .maximise, isEnabled: false),
            .init(id: "centre", title: "Centre", shape: .centre),
        ]
        #expect(MonoLayoutPicker.selection(from: "left", moving: .right, in: items, columns: 2) == "right")
        #expect(MonoLayoutPicker.selection(from: "left", moving: .down, in: items, columns: 2) == "left")
        #expect(MonoLayoutPicker.selection(from: "right", moving: .down, in: items, columns: 2) == "centre")
        #expect(MonoLayoutPicker.selection(from: nil, moving: .down, in: items, columns: 2) == "left")
    }

    @Test("the highlight's layer sits on its target, in top-left coordinates, and hides without one")
    @MainActor
    func glideGeometry() throws {
        let view = MonoGlideView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        #expect(view.isFlipped)
        #expect(view.hitTest(NSPoint(x: 10, y: 10)) == nil)
        let style = MonoGlideStyle(fill: .white, radius: 8)
        let spring = MonoMotion.cursor.parameters
        let first = CGRect(x: 8, y: 6, width: 284, height: 44)
        view.apply(rects: [first], style: style, spring: spring, generation: 0, reduceMotion: false)
        let region = try #require(view.layer?.sublayers?.first)
        #expect(region.frame == first)
        #expect(region.opacity == 1)
        #expect(region.cornerRadius == 8)
        // A move sets the model geometry at once; the animation is what is
        // seen on the way. Reduce Motion adds no animation.
        let second = CGRect(x: 8, y: 94, width: 284, height: 84)
        view.apply(rects: [second], style: style, spring: spring, generation: 0, reduceMotion: true)
        #expect(region.frame == second)
        #expect(region.animation(forKey: "mono.position") == nil)
        view.apply(rects: [first], style: style, spring: spring, generation: 0, reduceMotion: false)
        #expect(region.frame == first)
        #expect(region.animation(forKey: "mono.position") != nil)
        // A new generation jumps.
        view.apply(rects: [second], style: style, spring: spring, generation: 1, reduceMotion: false)
        #expect(region.animation(forKey: "mono.position") == nil)
        // No target, or one that cannot be drawn: hidden, layer kept.
        view.apply(rects: [], style: style, spring: spring, generation: 1, reduceMotion: false)
        #expect(region.opacity == 0)
        view.apply(
            rects: [CGRect(x: 0, y: 0, width: 0, height: 10)], style: style, spring: spring,
            generation: 1, reduceMotion: false
        )
        #expect(region.opacity == 0)
        #expect(view.layer?.sublayers?.count == 1)
    }

    @Test("the palette's intents are existing springs")
    func motionIntents() {
        #expect(MonoMotion.paletteOpen.parameters == MonoMotion.hover.parameters)
        #expect(MonoMotion.paletteClose.parameters == MonoMotion.feedback.parameters)
        #expect(MonoMotion.cursor.parameters == MonoMotion.scrub.parameters)
        #expect(MonoMotion.preview.parameters == MonoMotion.selection.parameters)
        // Opening is shorter than the Island's panel and does not overshoot.
        #expect(MonoMotion.paletteOpen.parameters.response < MonoMotion.panel.parameters.response / 2)
        #expect(MonoMotion.paletteOpen.parameters.dampingFraction == 1)
        #expect(MonoMotion.paletteClose.parameters.response < MonoMotion.paletteOpen.parameters.response)
        #expect(MonoTiming.notice > MonoTiming.confirmation)
    }
}

@Suite("Design system · layouts: shapes, glyph geometry, displays, reports")
struct LayoutLogicTests {
    @Test("a layout shape is clamped to the unit square; AppKit rectangles are flipped")
    func shapes() {
        #expect(MonoLayoutShape.leftHalf.regions == [CGRect(x: 0, y: 0, width: 0.5, height: 1)])
        let wild = MonoLayoutShape(x: -0.5, y: 0.8, width: 2, height: 2)
        #expect(wild.regions == [CGRect(x: 0, y: 0.8, width: 1, height: 1 - 0.8)])
        // Bottom-left quarter in AppKit is the bottom-left quarter drawn.
        let flipped = MonoLayoutShape(appKitUnitRect: CGRect(x: 0, y: 0, width: 0.5, height: 0.5))
        #expect(flipped == .bottomLeft)
        #expect(MonoLayoutShape(appKitUnitRect: CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)) == .topRight)
    }

    @Test("at every size the regions stay inside the outline and at least a pixel wide",
          arguments: [16, 20, 32, 44, 64, 128] as [CGFloat], [1, 2] as [CGFloat])
    func glyphGeometry(size: CGFloat, scale: CGFloat) {
        let geometry = MonoLayoutGlyphGeometry(size: size, scale: scale)
        let pixel = 1 / scale
        let presets: [MonoLayoutShape] = [
            .maximise, .leftHalf, .rightHalf, .topHalf, .bottomHalf, .leftThird, .centreThird, .rightThird,
            .leftTwoThirds, .rightTwoThirds, .topLeft, .topRight, .bottomLeft, .bottomRight, .centre,
        ]
        let bounds = CGRect(origin: .zero, size: geometry.size).insetBy(dx: geometry.lineWidth, dy: geometry.lineWidth)
        for shape in presets {
            for rect in geometry.regionRects(for: shape) {
                #expect(rect.width >= pixel && rect.height >= pixel)
                #expect(bounds.insetBy(dx: -pixel, dy: -pixel).contains(rect))
                // Snapped to device pixels.
                #expect((rect.minX * scale).rounded() == rect.minX * scale)
                #expect((rect.minY * scale).rounded() == rect.minY * scale)
            }
        }
        // Two halves do not touch: there is a gap between them.
        let left = geometry.regionRects(for: .leftHalf)[0]
        let right = geometry.regionRects(for: .rightHalf)[0]
        #expect(right.minX - left.maxX >= pixel)
        #expect(geometry.size.height < geometry.size.width)
    }

    private static let builtIn = MonoDisplayDescriptor(
        id: "a", name: "Built-in",
        frame: CGRect(x: 0, y: 0, width: 1000, height: 600),
        visibleFrame: CGRect(x: 0, y: 50, width: 1000, height: 520)
    )
    /// To the right, taller, its bottom 200 points lower.
    private static let external = MonoDisplayDescriptor(
        id: "b", name: "External",
        frame: CGRect(x: 1000, y: -200, width: 1000, height: 1000),
        visibleFrame: CGRect(x: 1000, y: -200, width: 1000, height: 970)
    )

    @Test("displays are drawn as arranged: scaled to fit, centred, y flipped")
    func arrangement() throws {
        let layout = MonoDisplayArrangementLayout(displays: [Self.builtIn, Self.external], in: CGSize(width: 400, height: 300))
        // The union is 2000 × 1000: 0.2 points per point, centred vertically.
        #expect(layout.scale == 0.2)
        let a = try #require(layout.placements.first { $0.id == "a" })
        let b = try #require(layout.placements.first { $0.id == "b" })
        #expect(b.frame == CGRect(x: 200, y: 50, width: 200, height: 200))
        // The built-in display's top is 200 points under the external's top.
        #expect(a.frame == CGRect(x: 0, y: 50 + 40, width: 200, height: 120))
        // Menu bar (30) at the top, Dock (50) at the bottom.
        #expect(a.usable.minY - a.frame.minY == 6)
        #expect(a.frame.maxY - a.usable.maxY == 10)
        // A destination is a layout of the usable area.
        let rects = layout.rects(for: MonoDisplayTarget(displayID: "a", shape: .rightHalf))
        #expect(rects == [CGRect(x: 100, y: a.usable.minY, width: 100, height: a.usable.height)])
        #expect(layout.rects(for: MonoDisplayTarget(displayID: "missing", shape: .maximise)).isEmpty)
    }

    @Test("no display, or no room: nothing to draw")
    func arrangementDegenerate() {
        #expect(MonoDisplayArrangementLayout(displays: [], in: CGSize(width: 100, height: 100)).placements.isEmpty)
        #expect(MonoDisplayArrangementLayout(displays: [Self.builtIn], in: .zero).placements.isEmpty)
        let empty = MonoDisplayDescriptor(id: "z", name: "", frame: .zero, visibleFrame: .zero)
        #expect(MonoDisplayArrangementLayout(displays: [empty], in: CGSize(width: 100, height: 100)).placements.isEmpty)
    }

    @Test("a screen rectangle in the coordinates of the overlay that covers the display")
    func overlayRect() {
        let screen = CGRect(x: 1000, y: -200, width: 1000, height: 1000)
        // The top-left quarter of that display, in AppKit coordinates.
        let target = CGRect(x: 1000, y: 300, width: 500, height: 500)
        #expect(
            MonoPlacementOverlay.rect(forScreenRect: target, inScreenFrame: screen)
                == CGRect(x: 0, y: 0, width: 500, height: 500)
        )
        let bottomRight = CGRect(x: 1500, y: -200, width: 500, height: 500)
        #expect(
            MonoPlacementOverlay.rect(forScreenRect: bottomRight, inScreenFrame: screen)
                == CGRect(x: 500, y: 500, width: 500, height: 500)
        )
    }

    @Test("a report counts every outcome; only a complete one is a success")
    func placementSummary() {
        let partial = MonoPlacementSummary(outcomes: [.placed, .constrained, .windowNotFound, .notRunning, .failed])
        #expect(partial.total == 5)
        #expect(partial.moved == 2)
        #expect(!partial.isComplete)
        #expect(partial.tone == .caution)
        #expect(partial.confirmation.outcome == .partial)

        let complete = MonoPlacementSummary(outcomes: [.placed, .placed])
        #expect(complete.isComplete)
        #expect(complete.tone == .positive)
        #expect(complete.confirmation.outcome == .done)

        // Limited by the app is placed, but it is not "as asked".
        let limited = MonoPlacementSummary(outcomes: [.placed, .constrained])
        #expect(limited.moved == 2)
        #expect(!limited.isComplete)
        #expect(limited.tone == .caution)

        #expect(MonoPlacementSummary(outcomes: [.notRunning, .notRunning]).tone == .caution)
        #expect(MonoPlacementSummary(outcomes: [.failed, .notRunning]).tone == .critical)
        let none = MonoPlacementSummary(outcomes: [])
        #expect(!none.isComplete)
        #expect(none.confirmation.outcome == .partial)
    }

    @Test("every outcome has its own glyph, and only failure is critical")
    func outcomes() {
        let symbols = Set(MonoPlacementOutcome.allCases.map(\.symbol))
        #expect(symbols.count == MonoPlacementOutcome.allCases.count)
        #expect(MonoPlacementOutcome.allCases.filter { $0.tone == .critical } == [.failed])
        #expect(MonoPlacementOutcome.allCases.filter(\.didPlace) == [.placed, .constrained])
    }

    @Test("the heading of a report names every outcome that is not placed")
    @MainActor
    func reportBreakdown() {
        let summary = MonoPlacementSummary(outcomes: [.placed, .constrained, .windowNotFound, .notRunning, .failed])
        let text = MonoPlacementReport.breakdown(summary, profileName: "Desk")
        #expect(text?.components(separatedBy: " · ").count == 5)
        #expect(MonoPlacementReport.breakdown(MonoPlacementSummary(outcomes: [.placed]), profileName: nil) == nil)
    }
}

@Suite("Design system · panels: stacking rules")
struct PanelStackingTests {
    private let keyboardSurfaces: [MonoSurfaceKind] = [.palette, .layoutPicker, .historyPanel]

    @Test("a keyboard surface replaces another: there is one at a time")
    func keyboardSurfacesReplace() {
        for new in keyboardSurfaces {
            #expect(MonoPanelStacking.takesKeyboard(new))
            for current in keyboardSurfaces {
                #expect(MonoPanelStacking.relation(presenting: new, over: current) == .replace)
            }
            // Replacing a panel replaces its popover with it.
            #expect(MonoPanelStacking.relation(presenting: new, over: .actionMenu) == .replace)
        }
    }

    @Test("ambient surfaces never take the keyboard and never push anything out")
    func ambientCoexists() {
        for ambient in [MonoSurfaceKind.island, .placementOverlay] {
            #expect(!MonoPanelStacking.takesKeyboard(ambient))
            #expect(MonoPanelStacking.elevation(of: ambient) == .ambient)
            for current in MonoSurfaceKind.allCases {
                #expect(MonoPanelStacking.relation(presenting: ambient, over: current) == .coexist)
            }
            for panel in keyboardSurfaces {
                #expect(MonoPanelStacking.relation(presenting: panel, over: ambient) == .coexist)
            }
        }
    }

    @Test("the actions menu lives inside a palette or the history panel, nowhere else")
    func actionMenuNests() {
        #expect(MonoPanelStacking.relation(presenting: .actionMenu, over: .palette) == .nest)
        #expect(MonoPanelStacking.relation(presenting: .actionMenu, over: .historyPanel) == .nest)
        #expect(MonoPanelStacking.relation(presenting: .actionMenu, over: .layoutPicker) == .refuse)
        #expect(MonoPanelStacking.relation(presenting: .actionMenu, over: .island) == .refuse)
        #expect(MonoPanelStacking.relation(presenting: .actionMenu, over: .placementOverlay) == .refuse)
        #expect(MonoPanelStacking.relation(presenting: .actionMenu, over: .actionMenu) == .refuse)
    }

    @Test("nothing dims the screen; only a popover makes its own panel recede")
    func noScrim() {
        #expect(MonoSurfaceKind.allCases.filter(MonoPanelStacking.dimsWhatIsBehind) == [.actionMenu])
        #expect(MonoElevation.ambient < .panel && MonoElevation.panel < .popover)
    }

    @Test("a profile applied in part is not confirmed as done")
    func confirmations() {
        #expect(MonoConfirmation.profileApplied(placed: 4, of: 4).outcome == .done)
        #expect(MonoConfirmation.profileApplied(placed: 3, of: 4).outcome == .partial)
        #expect(MonoConfirmation.profileApplied(placed: 0, of: 0).outcome == .partial)
        #expect(MonoConfirmation("Copied").outcome == .done)
    }
}

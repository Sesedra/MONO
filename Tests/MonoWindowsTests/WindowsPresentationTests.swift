// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import MonoDesignSystem
import Testing
@testable import MonoWindows

// What the Windows views show for a state of their models, without a screen.

@Suite("Windows · presentation: glyphs, destinations, reports")
struct WindowsPresentationTests {
    private let builtIn = MonoDisplayDescriptor(
        id: "1", name: "Built-in", frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        visibleFrame: CGRect(x: 0, y: 70, width: 1512, height: 874)
    )
    private let external = MonoDisplayDescriptor(
        id: "2", name: "Studio Display", frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440),
        visibleFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1415)
    )

    @Test("a layout is drawn as the region it fills, origin at the top left")
    func shapes() {
        #expect(WindowLayout.leftHalf.layoutShape == MonoLayoutShape.leftHalf)
        #expect(WindowLayout.topRight.layoutShape == MonoLayoutShape.topRight)
        #expect(WindowLayout.bottomHalf.layoutShape == MonoLayoutShape.bottomHalf)
        #expect(WindowLayout.maximise.layoutShape == MonoLayoutShape.maximise)
        // A captured position, and one that overflows: clamped to the screen.
        let custom = WindowPlacement.custom(UnitRect(x: 0.5, y: 0.5, width: 0.9, height: 0.5)).layoutShape
        #expect(custom.regions.count == 1)
        #expect((custom.regions.first?.maxX ?? 2) <= 1.0001)
        // Every layout has a glyph, including the ones without a fixed rectangle.
        for layout in WindowLayout.allCases {
            let region = layout.layoutShape.regions.first
            #expect((region?.width ?? 0) > 0 && (region?.height ?? 0) > 0)
        }
    }

    @Test("a preview frame becomes a region of the usable area of its display, y flipped")
    func target() throws {
        let displays = [builtIn, external]
        // The left half of the built-in display's usable area, in AppKit coordinates.
        let left = CGRect(x: 0, y: 70, width: 756, height: 874)
        let target = try #require(WindowsPresentation.target(for: left, in: displays))
        #expect(target.displayID == "1")
        let region = try #require(target.shape.regions.first)
        #expect(abs(region.minX) < 0.001 && abs(region.width - 0.5) < 0.001)
        #expect(abs(region.minY) < 0.001 && abs(region.height - 1) < 0.001)
        // The top right quarter of the external display: AppKit's top is a high y.
        let topRight = CGRect(x: 1512 + 1280, y: 707.5, width: 1280, height: 707.5)
        let other = try #require(WindowsPresentation.target(for: topRight, in: displays))
        #expect(other.displayID == "2")
        let quarter = try #require(other.shape.regions.first)
        #expect(abs(quarter.minX - 0.5) < 0.001 && abs(quarter.minY) < 0.001)
        #expect(abs(quarter.height - 0.5) < 0.001)
        // Nothing to draw without a frame, or without a display.
        #expect(WindowsPresentation.target(for: nil, in: displays) == nil)
        #expect(WindowsPresentation.target(for: left, in: []) == nil)
        #expect(WindowsPresentation.target(for: .zero, in: displays) == nil)
        // A frame that straddles two displays belongs to the one holding its centre.
        let straddling = CGRect(x: 1400, y: 100, width: 600, height: 400)
        #expect(WindowsPresentation.display(holding: straddling, in: displays)?.id == "2")
    }

    @Test("the destination is said in words: the display when there are several, and the size")
    func destinationText() {
        let frame = CGRect(x: 1512, y: 0, width: 1706.6, height: 1415)
        let locale = Locale(identifier: "en_US")
        #expect(WindowsPresentation.destinationText(for: frame, in: [builtIn, external], locale: locale) == "Studio Display · 1,707 × 1,415")
        // One display: naming it says nothing.
        #expect(WindowsPresentation.destinationText(for: CGRect(x: 0, y: 70, width: 756, height: 874), in: [builtIn], locale: locale) == "756 × 874")
        #expect(WindowsPresentation.destinationText(for: nil, in: [builtIn], locale: locale) == nil)
        // The figures follow the region.
        #expect(WindowsPresentation.destinationText(for: frame, in: [external], locale: Locale(identifier: "fr_FR"))?.contains(",") == false)
    }

    @Test("what was tried and failed comes before what cannot apply, which comes before the preview")
    func pickerStatus() {
        let frame = CGRect(x: 0, y: 70, width: 756, height: 874)
        let displays = [builtIn]
        let locale = Locale(identifier: "en_US")
        #expect(
            WindowsPresentation.pickerStatus(previewFrame: frame, previewIssue: nil, failure: nil, displays: displays, locale: locale)
                == .preview(destination: "756 × 874")
        )
        #expect(
            WindowsPresentation.pickerStatus(previewFrame: nil, previewIssue: .noOtherDisplay, failure: nil, displays: displays)
                == .cannotApply(reason: WindowsIssue.noOtherDisplay.reason)
        )
        #expect(
            WindowsPresentation.pickerStatus(previewFrame: frame, previewIssue: .noOtherDisplay, failure: .windowClosed, displays: displays)
                == .notPlaced(reason: WindowsIssue.windowClosed.reason)
        )
        // Three states, three headings: none is told by a colour.
        let headings = [
            WindowsPickerStatus.preview(destination: nil).heading,
            WindowsPickerStatus.cannotApply(reason: "").heading,
            WindowsPickerStatus.notPlaced(reason: "").heading,
        ]
        #expect(Set(headings).count == 3)
        let said = WindowsPresentation.pickerAnnouncement(
            layoutTitle: "Left Half", status: .preview(destination: "756 × 874"), localize: { $0 }
        )
        #expect(said == "Left Half, 756 × 874")
        #expect(WindowsPresentation.pickerAnnouncement(
            layoutTitle: "Next Display", status: .cannotApply(reason: "There is no other display"), localize: { $0 }
        ) == "Next Display, There is no other display")
    }

    @Test("the picker's grid is the model's rows, five to a row")
    @MainActor
    func pickerItems() {
        let model = WindowsPickerModel(hasSeveralDisplays: true) { _ in .failure(.noWindow) }
        let items = WindowsPresentation.pickerItems(rows: model.rows)
        #expect(items.map(\.id) == model.layouts)
        #expect(items.count == 17)
        #expect(WindowsPresentation.pickerColumns == WindowsPickerModel.baseRows[0].count)
        // The arrows of the model and the grid of the view agree.
        model.select(.leftThird)
        model.handle(.down)
        #expect(model.selection == .topLeft)
        #expect(MonoLayoutPicker.selection(from: WindowLayout.leftThird, moving: .down, in: items, columns: 5) == .topLeft)
    }

    @Test("a report keeps apart: not running, no window, cannot be placed, failed")
    func outcomes() {
        typealias P = WindowsPresentation
        #expect(P.outcome(for: .placed) == .placed)
        #expect(P.outcome(for: .constrained([.minimumWidth])) == .constrained)
        #expect(P.outcome(for: .failed(.applicationNotRunning)) == .notRunning)
        #expect(P.outcome(for: .failed(.otherSpace)) == .windowNotFound)
        #expect(P.outcome(for: .failed(.applicationHidden)) == .windowNotFound)
        #expect(P.outcome(for: .failed(.fullScreen)) == .incompatible)
        #expect(P.outcome(for: .failed(.minimised)) == .incompatible)
        #expect(P.outcome(for: .failed(.displayMissing)) == .incompatible)
        #expect(P.outcome(for: .failed(.refused)) == .failed)
        #expect(P.outcome(for: .failed(.permissionMissing)) == .failed)
        #expect(P.outcome(for: .failed(.system(code: -25204))) == .failed)
        // Only what is no fault of the request is kept out of "failed".
        let issues: [WindowsIssue] = [
            .permissionMissing, .noWindow, .ownWindow, .notRegularApplication, .notAWindow, .windowClosed,
            .targetChanged, .minimised, .fullScreen, .otherSpace, .applicationHidden, .applicationNotRunning,
            .notResponding, .notMovable, .refused, .noDisplay, .noOtherDisplay, .displayMissing,
            .nothingToRestore, .nothingToUndo, .system(code: 1),
        ]
        for issue in issues {
            #expect((P.outcome(for: issue) == .failed) == !issue.isUnavailability, "\(issue)")
        }
        // Every line that did not go as asked has its sentence.
        #expect(P.detail(for: .placed) == nil)
        #expect(P.detail(for: .constrained([.position, .minimumWidth])) == PlacementLimit.minimumWidth.explanation)
        #expect(P.detail(for: .failed(.fullScreen)) == WindowsIssue.fullScreen.reason)
    }

    @Test("the report is said with every count, and a partial result is never said as a success")
    func reportAnnouncement() {
        let format: (String) -> String = { $0 }
        let said = WindowsPresentation.reportAnnouncement(
            [.placed, .placed, .constrained, .notRunning, .incompatible, .failed], localize: format
        )
        #expect(said == "3 of 6 windows placed, 1 limited by the app, 1 not running, 1 that cannot be placed, 1 failed")
        #expect(WindowsPresentation.reportAnnouncement([.placed], localize: format) == "1 of 1 windows placed")
    }
}

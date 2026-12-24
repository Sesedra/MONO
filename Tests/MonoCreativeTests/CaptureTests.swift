// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import ImageIO
import ScreenCaptureKit
import Testing
@testable import MonoCreative

@Suite("Creative · where a capture falls on the displays")
struct CaptureGeometryTests {
    private let both = [Displays.retina, Displays.external]

    @Test("an area on a Retina display is read in its own pixels, from its top left")
    func retina() throws {
        let plan = try #require(CaptureGeometry.plan(for: CGRect(x: 100, y: 50, width: 200, height: 100), on: both))
        #expect(plan.pieces.count == 1 && plan.size == CGSize(width: 400, height: 200) && plan.scale == 2)
        #expect(plan.pieces[0].sourceRect == CGRect(x: 100, y: 450, width: 200, height: 100))
        #expect(plan.pieces[0].displayID == 1)
    }

    @Test("an area across two displays: one piece each, at each one's resolution, side by side")
    func spanning() throws {
        let area = CGRect(x: 900, y: 200, width: 300, height: 100)
        let plan = try #require(CaptureGeometry.plan(for: area, on: both))
        #expect(plan.pieces.map(\.displayID) == [1, 2])
        #expect(plan.pieces.map(\.pixelSize) == [CGSize(width: 200, height: 200), CGSize(width: 200, height: 100)])
        #expect(plan.size == CGSize(width: 600, height: 200))
        #expect(plan.pieces[0].destination == CGRect(x: 0, y: 0, width: 200, height: 200))
        #expect(plan.pieces[1].destination == CGRect(x: 200, y: 0, width: 400, height: 200))
        #expect(plan.pieces[1].sourceRect == CGRect(x: 0, y: 1180 - 300, width: 200, height: 100))
    }

    @Test("a part on no display is left out, an area on none is refused")
    func outside() throws {
        // Under the external display, whose bottom is 100 points higher.
        let plan = try #require(CaptureGeometry.plan(for: CGRect(x: 900, y: 0, width: 300, height: 200), on: both))
        #expect(plan.pieces[1].destination.minY == 200 && plan.pieces[1].destination.height == 200)
        #expect(CaptureGeometry.plan(for: CGRect(x: -500, y: 0, width: 100, height: 100), on: both) == nil)
        #expect(CaptureGeometry.plan(for: .zero, on: both) == nil)
        #expect(CaptureGeometry.plan(for: CGRect(x: 0, y: 0, width: 9, height: 9), on: []) == nil)
    }

    @Test("edges fall between pixels, and nothing is thinner than one")
    func snapping() throws {
        let plan = try #require(CaptureGeometry.plan(for: CGRect(x: 10.3, y: 10.2, width: 20.1, height: 0.01), on: [Displays.retina]))
        #expect(plan.size == CGSize(width: 40, height: 1) || plan.size == CGSize(width: 41, height: 1))
        let edge = try #require(CaptureGeometry.plan(for: CGRect(x: 999.99, y: 599.99, width: 50, height: 50), on: [Displays.retina]))
        #expect(edge.pieces[0].sourceRect.maxX <= 1000 && edge.pieces[0].sourceRect.minY >= 0)
    }

    @Test("coordinates flip and come back; the nearest display answers for a point between two")
    func coordinates() {
        let rect = CGRect(x: 5, y: 20, width: 30, height: 40)
        #expect(CaptureGeometry.flipped(rect, primaryHeight: 600) == CGRect(x: 5, y: 540, width: 30, height: 40))
        #expect(CaptureGeometry.flipped(CaptureGeometry.flipped(rect, primaryHeight: 600), primaryHeight: 600) == rect)
        #expect(CaptureGeometry.display(at: CGPoint(x: 1200, y: 20), in: both)?.id == 2)
        #expect(CaptureGeometry.display(at: .zero, in: []) == nil)
    }

    @Test("the system's errors: a refusal is a permission, never a failure")
    func errors() {
        func translate(_ code: SCStreamError.Code) -> CreativeCaptureError {
            ScreenCaptureKitSource.translate(NSError(domain: SCStreamErrorDomain, code: code.rawValue))
        }
        #expect(translate(.userDeclined) == .permissionMissing)
        #expect(translate(.noCaptureSource) == .targetGone)
        #expect(translate(.internalError) == .system(-3811))
        #expect(ScreenCaptureKitSource.translate(NSError(domain: "x", code: -3801)) == .system(-3801))
    }
}

@MainActor
@Suite("Creative · choosing what to capture")
struct CaptureSelectionTests {
    private let windows = [
        CaptureWindow(id: 10, applicationName: "Front", frame: CGRect(x: 100, y: 100, width: 300, height: 200)),
        CaptureWindow(id: 11, applicationName: "Behind", frame: CGRect(x: 50, y: 50, width: 600, height: 400)),
    ]

    private func model(_ target: CaptureTarget, displays: [CaptureDisplay] = [Displays.retina, Displays.external]) -> CaptureSelectionModel {
        let model = CaptureSelectionModel(target: target, displays: displays, windows: windows, pointer: CGPoint(x: 10, y: 10))
        model.announce = { _ in }
        return model
    }

    private func draw(_ model: CaptureSelectionModel, _ from: CGPoint, _ to: CGPoint) {
        model.pointerDown(at: from)
        model.pointerDragged(to: to)
        model.pointerUp(at: to)
    }

    @Test("a drag in any direction, across displays; Return captures it")
    func drawing() {
        let model = model(.area)
        var result: CaptureSelectionResult?
        model.onFinish = { result = $0 }
        draw(model, CGPoint(x: 1100, y: 400), CGPoint(x: 900, y: 200))
        #expect(model.area == CGRect(x: 900, y: 200, width: 200, height: 200))
        #expect(model.dimensions == "200 × 200" && model.pixelDimensions == "400 × 400 px")
        model.handle(.confirm)
        #expect(result == .area(CGRect(x: 900, y: 200, width: 200, height: 200)))
    }

    @Test("a click is not an area; a double click inside captures; a drag inside moves")
    func clicks() {
        let model = model(.area)
        var finished = 0
        model.onFinish = { _ in finished += 1 }
        draw(model, CGPoint(x: 50, y: 50), CGPoint(x: 51, y: 51))
        #expect(model.area == nil && !model.canConfirm)
        draw(model, CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 200))
        draw(model, CGPoint(x: 150, y: 150), CGPoint(x: 160, y: 140))
        #expect(model.area == CGRect(x: 110, y: 90, width: 100, height: 100))
        draw(model, CGPoint(x: 150, y: 150), CGPoint(x: -900, y: 150))
        #expect(model.area?.minX == 0, "kept on the displays, at the same size")
        #expect(model.area?.width == 100)
        model.pointerDown(at: CGPoint(x: 50, y: 150), clickCount: 2)
        #expect(finished == 1)
        model.confirm()
        model.cancel()
        #expect(finished == 1, "it answers once")
    }

    @Test("Space held while drawing carries the area")
    func space() {
        let model = model(.area)
        model.pointerDown(at: CGPoint(x: 100, y: 100))
        model.pointerDragged(to: CGPoint(x: 200, y: 200))
        model.isSpaceHeld = true
        model.pointerDragged(to: CGPoint(x: 250, y: 220))
        #expect(model.area == CGRect(x: 150, y: 120, width: 100, height: 100))
        model.isSpaceHeld = false
        model.pointerDragged(to: CGPoint(x: 260, y: 220))
        #expect(model.area?.width == 110)
    }

    @Test("the keyboard alone: an area appears, moves, is resized, never leaves")
    func keyboard() throws {
        let model = model(.area, displays: [Displays.retina])
        var result: CaptureSelectionResult?
        model.onFinish = { result = $0 }
        model.handle(.confirm)
        #expect(model.area == CGRect(x: 250, y: 150, width: 500, height: 300) && result == nil)
        model.handle(.move(dx: 1, dy: 0, large: true))
        model.handle(.move(dx: 0, dy: -1, large: false))
        #expect(model.area == CGRect(x: 260, y: 149, width: 500, height: 300))
        let top = try #require(model.area?.maxY)
        model.handle(.resize(dx: 0, dy: -1, large: true))
        model.handle(.resize(dx: -1, dy: 0, large: false))
        #expect(model.area?.size == CGSize(width: 499, height: 310) && model.area?.maxY == top)
        for _ in 0..<200 { model.handle(.move(dx: -1, dy: 0, large: true)) }
        for _ in 0..<200 { model.handle(.resize(dx: 1, dy: 0, large: true)) }
        #expect(model.area?.minX == 0 && model.area?.maxX == 1000)
        for _ in 0..<200 { model.handle(.resize(dx: -1, dy: 0, large: true)) }
        #expect(model.area?.width == CaptureSelectionModel.minimumSide)
        model.handle(.cancel)
        #expect(result == nil)
    }

    @Test("windows: the front one under the pointer, then by the keyboard")
    func windowMode() {
        let model = model(.window)
        var result: CaptureSelectionResult?
        model.onFinish = { result = $0 }
        model.pointerMoved(to: CGPoint(x: 150, y: 150))
        #expect(model.windowID == 10)
        model.pointerMoved(to: CGPoint(x: 60, y: 60))
        #expect(model.windowID == 11)
        model.pointerMoved(to: CGPoint(x: 900, y: 590))
        #expect(model.windowID == 11, "over the desktop the choice stays")
        model.pointerDown(at: CGPoint(x: 900, y: 590))
        #expect(result == nil, "a click on the desktop captures nothing")
        model.handle(.next)
        #expect(model.windowID == 10)
        model.handle(.confirm)
        #expect(result == .window(10))
    }

    @Test("the target changes during the selection; windows may arrive late")
    func switching() {
        let model = CaptureSelectionModel(target: .area, displays: [Displays.retina, Displays.external], pointer: CGPoint(x: 60, y: 60))
        model.announce = { _ in }
        #expect(model.windows == nil)
        model.handle(.target(.window))
        #expect(model.windowID == nil && !model.canConfirm)
        model.supply(windows: windows)
        #expect(model.windowID == 11 && model.canConfirm)
        model.handle(.target(.display))
        #expect(model.displayID == 1)
        model.handle(.next)
        #expect(model.displayID == 2)
        var result: CaptureSelectionResult?
        model.onFinish = { result = $0 }
        model.pointerDown(at: CGPoint(x: 5, y: 5))
        #expect(result == .display(1))
    }

    @Test("keys")
    func keys() {
        #expect(CaptureKey(keyCode: 123, modifiers: [.shift]) == .move(dx: -1, dy: 0, large: true))
        #expect(CaptureKey(keyCode: 126, modifiers: [.option]) == .resize(dx: 0, dy: 1, large: false))
        #expect(CaptureKey(keyCode: 123, modifiers: [.command]) == nil)
        #expect(CaptureKey(keyCode: 53, modifiers: [.shift]) == .cancel)
        #expect(CaptureKey(keyCode: 13, modifiers: [], characters: "w") == .target(.window))
        #expect(CaptureKey(keyCode: 13, modifiers: [.command], characters: "w") == nil)
    }
}

@Suite("Creative · images in and out")
struct CreativeImageTests {
    @Test("two displays are drawn side by side, each the right way up")
    func compose() throws {
        let red = CreativeColor(red: 255, green: 0, blue: 0), blue = CreativeColor(red: 0, green: 0, blue: 255)
        let image = try #require(CreativeImageCodec.compose([
            (Images.solid(20, 20, red), CGRect(x: 0, y: 0, width: 20, height: 20)),
            // Read at one pixel per point, drawn at two; its lower half is missing.
            (Images.solid(10, 5, blue), CGRect(x: 20, y: 10, width: 20, height: 10)),
        ], size: CGSize(width: 40, height: 20)))
        #expect(image.width == 40 && image.height == 20)
        #expect(Images.pixel(image, x: 5, yFromTop: 15) == red)
        #expect(Images.pixel(image, x: 30, yFromTop: 3) == blue)
        #expect(Images.pixel(image, x: 30, yFromTop: 15).alpha == 0, "on no display: transparent")
    }

    @Test("a PNG keeps its pixels and the resolution of its display")
    func png() throws {
        let color = CreativeColor(red: 0xFF, green: 0x5C, blue: 0x9A)
        let data = try CreativeImageCodec.png(CreativeImage(cgImage: Images.solid(80, 40, color), scale: 2, origin: .capture(.area)))
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect((properties[kCGImagePropertyDPIWidth] as? Double).map { abs($0 - 144) < 0.1 } == true)
        let back = try CreativeImageCodec.load(data)
        #expect(back.pixelSize == CGSize(width: 80, height: 40) && !back.wasReduced)
        #expect(Images.pixel(back.cgImage, x: 10, yFromTop: 10) == color)
    }

    @Test("what is not an image is refused")
    func notAnImage() {
        #expect(throws: CreativeImageError.self) { try CreativeImageCodec.load(Data("hello".utf8)) }
        #expect(throws: CreativeImageError.self) { try CreativeImageCodec.load(Data()) }
        #expect(throws: CreativeImageError.self) { try CreativeImageCodec.load(URL(fileURLWithPath: "/nonexistent.png")) }
    }

    @Test("a very large image is reduced while it is decoded")
    func reduced() throws {
        #expect(CreativeImageCodec.longestSide(width: 1000, height: 40_000) == 40_000)
        let side = CreativeImageCodec.longestSide(width: 20_000, height: 10_000)
        #expect(side * side / 2 <= CreativeImageCodec.maximumPixels && side > 8_900)
        #expect(CreativeImageCodec.longestSide(width: Int(Int32.max), height: Int(Int32.max)) <= 6_325)
        // For real: 60 megapixels of white, a few kilobytes once compressed.
        let data = try CreativeImageCodec.png(CreativeImage(
            cgImage: Images.solid(10_000, 6_000, .init(red: 255, green: 255, blue: 255)), scale: 1, origin: .file
        ))
        let image = try CreativeImageCodec.load(data)
        #expect(image.wasReduced && image.cgImage.width * image.cgImage.height <= CreativeImageCodec.maximumPixels)
        #expect(abs(image.pixelSize.width / image.pixelSize.height - 10.0 / 6) < 0.01)
    }

    @Test("the suggested name is a date and nothing else")
    func names() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        #expect(CreativeImageCodec.fileName(for: Date(timeIntervalSince1970: 0), prefix: "Capture", calendar: calendar) == "Capture 1970-01-01 00.00.00")
    }
}

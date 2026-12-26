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

@MainActor
@Suite struct ArcMeterLayerTests {
    private func meter(_ value: Double?, reduceMotion: Bool = false) -> (NSWindow, ArcMeterView) {
        let window = NSWindow(
            contentRect: CGRect(x: -4000, y: -4000, width: 120, height: 60), styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        let view = ArcMeterView(frame: CGRect(x: 0, y: 0, width: 120, height: 60))
        show(value, on: view, reduceMotion: reduceMotion)
        window.contentView?.addSubview(view)
        view.layoutSubtreeIfNeeded()
        return (window, view)
    }

    private func show(_ value: Double?, on view: ArcMeterView, reduceMotion: Bool = false) {
        view.configure(
            value: value, accent: CGColor(gray: 1, alpha: 1), track: CGColor(gray: 0.2, alpha: 1), lineWidth: 8, reduceMotion: reduceMotion
        )
    }

    @Test("the arc springs up from empty when it appears, once, and ends on the value")
    func arrival() {
        let (window, view) = meter(0.6)
        defer { window.close() }
        let spring = view.lit.animation(forKey: "mono.arc") as? CABasicAnimation
        #expect(view.lit.strokeEnd == 0.6 && view.dot.strokeEnd == 0.6)
        #expect(spring?.fromValue as? CGFloat == 0)
        #expect(spring?.duration == MonoLayerMotion(.event, reduceMotion: false).duration)
        #expect(spring?.repeatCount == 0)
        view.lit.removeAllAnimations()
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()
        #expect(view.lit.animationKeys() == nil, "a new layout is not a new arrival")
    }

    /// Read from a drawing: a layer measures a plain curve by its parameter.
    @Test("the lit part ends where the value is along the arc", arguments: [0.2, 0.42, 0.71, 0.9])
    func place(_ value: Double) throws {
        let size = CGSize(width: 380, height: 120), arc = MonoArcMeter.Arc(inset: 12)
        let layer = CAShapeLayer()
        layer.frame = CGRect(origin: .zero, size: size)
        layer.path = arc.evenPath(in: size)
        layer.fillColor = nil
        layer.strokeColor = .white
        layer.lineWidth = 12
        layer.lineCap = .round
        layer.strokeStart = value - 0.0005
        layer.strokeEnd = value
        let (width, height) = (Int(size.width), Int(size.height))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            layer.render(in: context)
        }
        var sum = 0.0, weight = 0.0
        for index in 0..<width * height {
            let alpha = Double(pixels[index * 4 + 3])
            sum += alpha * (Double(index % width) + 0.5)
            weight += alpha
        }
        #expect(abs(sum / weight - arc.point(at: value, in: size).x) < 0.5)
    }

    @Test("a new value moves with the gauge's spring; the same one moves nothing")
    func change() {
        let (window, view) = meter(0.6)
        defer { window.close() }
        view.lit.removeAllAnimations()
        show(0.6, on: view)
        #expect(view.lit.animationKeys() == nil)
        show(0.5, on: view)
        #expect(view.lit.strokeEnd == 0.5)
        #expect(view.lit.animation(forKey: "mono.arc")?.duration == MonoLayerMotion(.gauge, reduceMotion: false).duration)
    }

    @Test("reduced motion: there at once. Unknown: the track alone")
    func stillness() {
        let (window, view) = meter(0.6, reduceMotion: true)
        defer { window.close() }
        #expect(view.lit.strokeEnd == 0.6 && view.lit.animationKeys() == nil)
        show(nil, on: view, reduceMotion: true)
        #expect(view.lit.isHidden && view.dot.isHidden && !view.track.isHidden)
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Metal
import Testing
@testable import MonoDesignSystem

/// A display that exists only here.
private struct Display: CustomTestStringConvertible {
    let testDescription: String
    /// Refreshes a second, at most.
    let rate: Double
    let scale: CGFloat

    static let all = [
        Display(testDescription: "ordinary, 60 Hz, 1x", rate: 60, scale: 1),
        Display(testDescription: "Retina, 60 Hz, 2x", rate: 60, scale: 2),
        Display(testDescription: "fixed, 120 Hz, 1x", rate: 120, scale: 1),
        // Its rate varies, 24 to 120: Core Animation is offered 120.
        Display(testDescription: "ProMotion, 120 Hz, 2x", rate: 120, scale: 2),
    ]
}

/// Core Animation's own renderer, without a window: how many frames a second
/// it asks for while `layer` moves, on a clock of `rate` ticks. A simulation:
/// what the display server does with the same request is not seen here.
@MainActor
private func frames(_ add: (CALayer) -> Void, rate: Double) throws -> Double {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 200, height: 40, mipmapped: false)
    description.usage = .renderTarget
    let texture = try #require(device.makeTexture(descriptor: description))
    let renderer = CARenderer(mtlTexture: texture, options: nil)
    let root = CALayer(), mark = CALayer()
    root.frame = CGRect(x: 0, y: 0, width: 200, height: 40)
    mark.frame = CGRect(x: 0, y: 10, width: 20, height: 20)
    mark.backgroundColor = .white
    root.addSublayer(mark)
    add(mark)
    renderer.layer = root
    renderer.bounds = root.bounds
    CATransaction.flush()
    let start = CACurrentMediaTime()
    var due = start, count = 0
    for tick in 0..<Int(rate * 2) {
        let now = start + Double(tick) / rate
        guard due <= now + 0.0005 else { continue }
        renderer.beginFrame(atTime: now, timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        due = renderer.nextFrameTime()
        renderer.endFrame()
        count += 1
    }
    return Double(count) / 2
}

private func movement(_ kind: MonoFrameRate?) -> CABasicAnimation {
    let move = CABasicAnimation(keyPath: "position.x")
    move.fromValue = 10
    move.toValue = 190
    move.duration = 1
    move.repeatCount = .infinity
    if let kind { move.monoFrameRate(kind) }
    return move
}

@MainActor
@Suite("Frame rate: what each movement asks for")
struct FrameRateTests {
    nonisolated static let hasRenderer = MTLCreateSystemDefaultDevice() != nil
    private static let kinds: [MonoFrameRate] = [
        .answer, .glide, .loop, .countdown(points: 300, over: 1500), .countdown(points: 300, over: 20),
    ]

    @Test("nothing asks for more than 60 a second; an answer asks for nothing and has the display's rate")
    func modest() {
        #expect(MonoFrameRate.answer.range == .default)
        for kind in Self.kinds where kind != .answer { #expect(kind.range.maximum <= 60) }
    }

    @Test("every rate divides 60 and 120, and is always named")
    func even() throws {
        for kind in Self.kinds where kind != .answer {
            let preferred = try #require(kind.range.preferred)
            #expect(preferred > 0 && Float(60).truncatingRemainder(dividingBy: preferred) == 0)
            #expect(kind.range.minimum <= preferred && preferred <= kind.range.maximum)
        }
    }

    @Test("the end of a countdown never jumps a pixel, and no lower rate would do", arguments: Display.all)
    private func countdown(on display: Display) throws {
        // The rest of twenty seconds, a song, a timer, on small and large drawings.
        for (points, seconds) in [(300.0, 20.0), (320, 210), (320, 1500), (60, 20), (900, 60)] {
            let rate = Double(try #require(MonoFrameRate.countdown(points: points, over: seconds).range.preferred))
            #expect(points / seconds * display.scale / rate <= 1, "\(points) points in \(seconds) s")
            if display.scale == 2, let lower = MonoFrameRate.countdownRates.last(where: { Double($0) < rate }) {
                #expect(points / seconds * 2 / Double(lower) > 1, "\(points) points in \(seconds) s: \(lower) would do")
            }
        }
    }

    @Test("a countdown without length or time asks for the least, a sudden one for 60 at most")
    func limits() {
        #expect(MonoFrameRate.countdown(points: 0, over: 10).range.preferred == 5)
        #expect(MonoFrameRate.countdown(points: 100, over: 0).range.preferred == 5)
        #expect(MonoFrameRate.countdown(points: 5000, over: 1).range.preferred == 60)
    }

    @Test("Core Animation draws what was asked, on every display", .enabled(if: hasRenderer), arguments: Display.all)
    private func rendered(on display: Display) throws {
        for kind in Self.kinds {
            let expected = kind.range.preferred.map { min(Double($0), display.rate) } ?? display.rate
            let wanted = kind == .answer ? display.rate : expected
            let drawn = try frames({ $0.add(movement(kind), forKey: "move") }, rate: display.rate)
            #expect(abs(drawn - wanted) <= 1, "\(kind)")
        }
    }

    @Test("in a group, the group's request counts", .enabled(if: hasRenderer))
    func group() throws {
        func grouped(_ kind: MonoFrameRate?, child: MonoFrameRate?) -> CAAnimationGroup {
            let group = CAAnimationGroup()
            group.animations = [movement(child)]
            group.duration = 1
            group.repeatCount = .infinity
            if let kind { group.monoFrameRate(kind) }
            return group
        }
        #expect(try frames({ $0.add(grouped(.loop, child: nil), forKey: "move") }, rate: 120) <= 31)
        #expect(try frames({ $0.add(grouped(nil, child: .loop), forKey: "move") }, rate: 120) >= 119)
    }

    @Test("one loop that asks for nothing takes the others to the full rate", .enabled(if: hasRenderer))
    func company() throws {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 5
        let alone = try frames({ $0.add(movement(.loop), forKey: "move") }, rate: 120)
        let beside = try frames({ $0.add(movement(.loop), forKey: "move"); $0.add(fade, forKey: "fade") }, rate: 120)
        #expect(alone <= 31 && beside >= 119)
    }
}

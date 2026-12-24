// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import QuartzCore
import Testing
@testable import MonoDesignSystem

// Performance, iteration 03. The linear meter is drawn with Core Animation
// layers so that a new reading costs the app nothing per frame. What can be
// checked without a screen: where the fill ends, what a motion token becomes
// for a layer, and when the meter starts an animation at all.

@Suite("Performance · Meter layers")
@MainActor
struct MeterLayerTests {
    // MARK: Geometry

    @Test("fill width: nothing for nothing, never shorter than a dot, never wider than the bar")
    func fillWidth() {
        let size = CGSize(width: 120, height: 4)
        #expect(MonoMeterGeometry.fillWidth(fraction: nil, in: size) == 0)
        #expect(MonoMeterGeometry.fillWidth(fraction: 0, in: size) == 0)
        #expect(MonoMeterGeometry.fillWidth(fraction: -0.2, in: size) == 0)
        #expect(MonoMeterGeometry.fillWidth(fraction: 0.001, in: size) == 4)
        #expect(MonoMeterGeometry.fillWidth(fraction: 0.5, in: size) == 60)
        #expect(MonoMeterGeometry.fillWidth(fraction: 1, in: size) == 120)
        #expect(MonoMeterGeometry.fillWidth(fraction: 3, in: size) == 120)
        // Not laid out yet.
        #expect(MonoMeterGeometry.fillWidth(fraction: 0.5, in: .zero) == 0)
        // A bar narrower than it is high cannot overflow itself.
        #expect(MonoMeterGeometry.fillWidth(fraction: 0.5, in: CGSize(width: 2, height: 4)) == 2)
    }

    // MARK: Motion

    @Test("a token becomes the same spring for a layer, and it ends")
    func springMotion() throws {
        let motion = MonoLayerMotion(.gauge, reduceMotion: false)
        let parameters = MonoMotion.gauge.parameters
        #expect(motion.curve == .spring(response: parameters.response, dampingFraction: parameters.dampingFraction))
        // Finite, and no shorter than the token's nominal settling time.
        #expect(motion.duration >= MonoMotion.gauge.settlingTime)
        #expect(motion.duration <= 1)

        let animation = motion.animation(keyPath: "bounds.size.width", from: 10, to: 50)
        let spring = try #require(animation as? CASpringAnimation)
        let omega = 2 * Double.pi / parameters.response
        #expect(abs(spring.stiffness - omega * omega) < 1e-9)
        #expect(abs(spring.damping - 2 * parameters.dampingFraction * omega) < 1e-9)
        #expect(spring.mass == 1)
        #expect(spring.duration == motion.duration)
        // It is not a loop and it does not stay.
        #expect(spring.repeatCount == 0)
        #expect(spring.isRemovedOnCompletion)
        #expect(spring.fromValue as? Int == 10)
        #expect(spring.toValue as? Int == 50)
    }

    @Test("every token is cut where less than 1 % of the way is left")
    func springIsCutWhereNothingIsLeftToSee() {
        for token in MonoMotion.allCases {
            let motion = MonoLayerMotion(token, reduceMotion: false)
            let spring = token.parameters
            // Envelope of the spring at the cut, as a share of the travel.
            let omega = 2 * Double.pi / spring.response
            let zeta = spring.dampingFraction
            let decay = omega * zeta * motion.duration
            let remaining = zeta >= 1
                ? (1 + decay) * exp(-decay)
                : exp(-decay) / (1 - zeta * zeta).squareRoot()
            #expect(remaining < 0.01, "\(token): \(remaining) of the way left at \(motion.duration) s")
        }
    }

    @Test("with reduced motion: the token's short ease, no spring")
    func reducedMotion() {
        let motion = MonoLayerMotion(.gauge, reduceMotion: true)
        #expect(motion.curve == .easeOut)
        #expect(motion.duration == MonoMotion.gauge.reducedDuration)
        let animation = motion.animation(keyPath: "opacity", from: 0, to: 1)
        #expect(!(animation is CASpringAnimation))
        #expect(animation.duration == MonoMotion.gauge.reducedDuration)
    }

    // MARK: When the meter animates

    /// A meter in a window that is never shown: layers exist, nothing is drawn.
    private func makeMeter(width: CGFloat = 120) -> (MonoMeterBarView, NSWindow) {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 200, height: 40), styleMask: [.borderless],
            backing: .buffered, defer: true
        )
        window.isReleasedWhenClosed = false
        let meter = MonoMeterBarView(frame: CGRect(x: 0, y: 0, width: width, height: 4))
        window.contentView?.addSubview(meter)
        return (meter, window)
    }

    private let motion = MonoLayerMotion(.gauge, reduceMotion: false)

    @Test("the first value is shown at once; later values move; an equal value does nothing")
    func animatesOnlyChanges() {
        let (meter, window) = makeMeter()
        defer { window.close() }
        meter.configure(fraction: 0.5, fill: .white, track: .gray, motion: motion)
        #expect(meter.fillWidth == 60)
        #expect(meter.animationCount == 0)

        meter.configure(fraction: 0.75, fill: .white, track: .gray, motion: motion)
        #expect(meter.fillWidth == 90)
        #expect(meter.animationCount == 1)

        meter.configure(fraction: 0.75, fill: .white, track: .gray, motion: motion)
        #expect(meter.animationCount == 1)
    }

    @Test("a move too small to see is applied without an animation")
    func ignoresInvisibleMoves() {
        let (meter, window) = makeMeter()
        defer { window.close() }
        meter.configure(fraction: 0.5, fill: .white, track: .gray, motion: motion)
        // 0.1 point on a 120-point bar.
        meter.configure(fraction: 0.5 + 0.1 / 120, fill: .white, track: .gray, motion: motion)
        #expect(meter.animationCount == 0)
        #expect(abs(meter.fillWidth - 60.1) < 0.001)
    }

    @Test("a reading that arrives or goes away fades; a resize is not a change of value")
    func arrivalAndResize() {
        let (meter, window) = makeMeter()
        defer { window.close() }
        meter.configure(fraction: nil, fill: .white, track: .gray, motion: motion)
        #expect(meter.fillWidth == 0)
        #expect(meter.animationCount == 0)

        meter.configure(fraction: 0.25, fill: .white, track: .gray, motion: motion)
        #expect(meter.fillWidth == 30)
        #expect(meter.animationCount == 1) // the fade in

        meter.setFrameSize(CGSize(width: 240, height: 4))
        meter.layout()
        #expect(meter.fillWidth == 60)
        #expect(meter.animationCount == 1)

        meter.configure(fraction: nil, fill: .white, track: .gray, motion: motion)
        #expect(meter.fillWidth == 0)
        #expect(meter.animationCount == 2) // the fade out
    }

    @Test("outside a window nothing is animated")
    func noAnimationOffScreen() {
        let meter = MonoMeterBarView(frame: CGRect(x: 0, y: 0, width: 120, height: 4))
        meter.configure(fraction: 0.2, fill: .white, track: .gray, motion: motion)
        meter.configure(fraction: 0.8, fill: .white, track: .gray, motion: motion)
        #expect(meter.fillWidth == 96)
        #expect(meter.animationCount == 0)
    }

    @Test("the meter takes no click")
    func takesNoClick() {
        let (meter, window) = makeMeter()
        defer { window.close() }
        #expect(meter.hitTest(CGPoint(x: 10, y: 2)) == nil)
    }

    // MARK: Ring

    private func makeRing(side: CGFloat = 52) -> (MonoRingView, NSWindow) {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.borderless],
            backing: .buffered, defer: true
        )
        window.isReleasedWhenClosed = false
        let ring = MonoRingView(frame: CGRect(x: 0, y: 0, width: side, height: side))
        window.contentView?.addSubview(ring)
        return (ring, window)
    }

    private func configure(_ ring: MonoRingView, _ fraction: CGFloat?) {
        ring.configure(fraction: fraction, lineWidth: 5, stroke: .white, track: .gray, motion: motion)
    }

    @Test("ring: the first value is shown at once; later values move; an equal or invisible change does nothing")
    func ringAnimatesOnlyChanges() {
        let (ring, window) = makeRing()
        defer { window.close() }
        configure(ring, 0.42)
        #expect(ring.arcEnd == 0.42)
        #expect(ring.animationCount == 0)

        configure(ring, 0.64)
        #expect(ring.arcEnd == 0.64)
        #expect(ring.animationCount == 1)

        configure(ring, 0.64)
        #expect(ring.animationCount == 1)

        // A thousandth of a turn of a 52-point ring is 0.15 point.
        configure(ring, 0.641)
        #expect(ring.arcEnd == 0.641)
        #expect(ring.animationCount == 1)
        #expect(ring.hitTest(CGPoint(x: 26, y: 26)) == nil)
    }

    @Test("ring: unknown is the track alone; a value arriving or leaving fades; zero is a value")
    func ringArrival() {
        let (ring, window) = makeRing()
        defer { window.close() }
        configure(ring, nil)
        #expect(ring.arcEnd == 0)
        #expect(ring.animationCount == 0)
        configure(ring, 0.5)
        #expect(ring.arcEnd == 0.5)
        #expect(ring.animationCount == 1) // the fade in
        configure(ring, 0)
        #expect(ring.animationCount == 2) // the arc closing
        configure(ring, nil)
        #expect(ring.arcEnd == 0)
        #expect(ring.animationCount == 3) // the fade out
    }

    @Test("ring: the circle starts at twelve o'clock and turns clockwise, whichever way y points")
    func ringPathStartsAtTheTop() {
        func points(yPointsDown: Bool) -> (start: CGPoint, quarter: CGPoint) {
            let path = MonoRingView.ringPath(
                in: CGSize(width: 50, height: 50), lineWidth: 10, yPointsDown: yPointsDown
            )
            // A quarter of the way round, cut out of the path.
            let dashed = path.copy(dashingWithPhase: 0, lengths: [CGFloat.pi * 40 / 4, 10_000])
            var all: [CGPoint] = []
            dashed.applyWithBlock { element in
                let count: Int
                switch element.pointee.type {
                case .moveToPoint, .addLineToPoint: count = 1
                case .addQuadCurveToPoint: count = 2
                case .addCurveToPoint: count = 3
                default: count = 0
                }
                if count > 0 { all.append(element.pointee.points[count - 1]) }
            }
            return (path.currentPointAtStart, all.last ?? .zero)
        }

        // y upwards: the top is the larger y, and clockwise goes on to the right.
        let up = points(yPointsDown: false)
        #expect(abs(up.start.x - 25) < 0.001 && abs(up.start.y - 45) < 0.001)
        #expect(abs(up.quarter.x - 45) < 0.5 && abs(up.quarter.y - 25) < 0.5)
        // y downwards: the top is the smaller y, and it still goes on to the right.
        let down = points(yPointsDown: true)
        #expect(abs(down.start.x - 25) < 0.001 && abs(down.start.y - 5) < 0.001)
        #expect(abs(down.quarter.x - 45) < 0.5 && abs(down.quarter.y - 25) < 0.5)
    }
}

private extension CGPath {
    /// The first point of the path.
    var currentPointAtStart: CGPoint {
        var first: CGPoint?
        applyWithBlock { element in
            if first == nil, element.pointee.type == .moveToPoint { first = element.pointee.points[0] }
        }
        return first ?? .zero
    }
}

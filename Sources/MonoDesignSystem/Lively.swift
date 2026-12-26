// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

// What makes the expressive surfaces alive (decision D38): the pointer lights
// them, drawings arrive with a spring, a success is celebrated.
//
// Three rules keep it cheap and polite:
// - an animation answers an event or the pointer;
// - what loops is a Core Animation layer, exists only while its view is on
//   screen, and costs MONO's process nothing between two events;
// - Reduce Motion removes all of it.

/// How far each element of a staggered drawing is, from one shared progress.
public enum MonoCascade {
    /// - Parameters:
    ///   - overall: 0…1 for the whole drawing.
    ///   - place: 0…1, where the element stands; later elements start later.
    public static func progress(_ overall: Double, at place: Double, overlap: Double = 0.6) -> Double {
        let start = min(max(place, 0), 1) * (1 - overlap)
        let local = min(max((overall - start) / overlap, 0), 1)
        return 1 - pow(1 - local, 3)
    }
}

/// A soft light under the pointer: one gradient layer that follows it. SwiftUI
/// is not involved while the pointer moves (its first version evaluated a view
/// at every move and was the largest cost of hovering the Island).
struct MonoPointerLight: NSViewRepresentable {
    let hue: MonoHue
    let radius: CGFloat

    func makeNSView(context: Context) -> PointerLightView { PointerLightView() }
    func updateNSView(_ view: PointerLightView, context: Context) {
        view.configure(color: NSColor(hue.accent), radius: radius, follows: !context.environment.monoReduceMotion)
    }
}

final class PointerLightView: NSView {
    static let diameter: CGFloat = 260
    let light = CAGradientLayer()
    private var follows = true

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
        light.type = .radial
        light.startPoint = CGPoint(x: 0.5, y: 0.5)
        light.endPoint = CGPoint(x: 1, y: 1)
        light.bounds = CGRect(x: 0, y: 0, width: Self.diameter, height: Self.diameter)
        light.opacity = 0
        layer?.addSublayer(light)
        setAccessibilityElement(false)
        // One area for the life of the view: `.inVisibleRect` follows its size.
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Clicks go to what is around it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(color: NSColor, radius: CGFloat, follows: Bool) {
        self.follows = follows
        layer?.cornerRadius = radius
        light.colors = [color.withAlphaComponent(0.30).cgColor, color.withAlphaComponent(0).cgColor]
    }

    override func mouseEntered(with event: NSEvent) {
        move(to: event)
        fade(to: 1)
    }

    override func mouseMoved(with event: NSEvent) { move(to: event) }
    override func mouseExited(with event: NSEvent) { fade(to: 0) }

    private func move(to event: NSEvent) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        light.position = follows
            ? convert(event.locationInWindow, from: nil) : CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    private func fade(to opacity: Float) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.18)
        light.opacity = opacity
        CATransaction.commit()
    }
}

public extension View {
    /// The control swells a little under the pointer. Core Animation carries
    /// the spring: scaled by SwiftUI, it updated the whole tree of the Island
    /// at each frame. The control lives in a tree of its own, at its own size:
    /// set its accessibility traits before this, not after.
    func monoSpringy(hover: CGFloat = 1.08) -> some View {
        // The place is laid out here, by an invisible copy that draws nothing
        // and that nobody reaches: a hosting view that gives its own size adds
        // constraints to the window, 15 to 40 ms for one button at each opening.
        hidden().overlay {
            GeometryReader { proxy in MonoSpringBox(hover: hover, size: proxy.size, content: self) }
        }
    }
}

// MARK: - Celebration

/// A short burst of particles each time `trigger` changes. Render server only;
/// the layer is empty the rest of the time.
public struct MonoBurst: View {
    public enum Particle: Sendable { case confetti, hearts }

    @Environment(\.monoReduceMotion) private var reduceMotion
    private let trigger: Int
    private let particle: Particle
    private let colors: [Color]

    public init(trigger: Int, particle: Particle = .confetti, colors: [Color]) {
        self.trigger = trigger
        self.particle = particle
        self.colors = colors
    }

    public var body: some View {
        BurstRepresentable(
            trigger: reduceMotion ? 0 : trigger, particle: particle, colors: colors.map { NSColor($0) }
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct BurstRepresentable: NSViewRepresentable {
    let trigger: Int
    let particle: MonoBurst.Particle
    let colors: [NSColor]

    func makeNSView(context: Context) -> BurstView { BurstView(trigger: trigger) }
    func updateNSView(_ view: BurstView, context: Context) {
        view.update(trigger: trigger, particle: particle, colors: colors)
    }
}

final class BurstView: NSView {
    private var trigger: Int
    private let emitter = CAEmitterLayer()

    init(trigger: Int) {
        self.trigger = trigger
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        emitter.birthRate = 0
        emitter.emitterShape = .point
        layer?.addSublayer(emitter)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        emitter.frame = bounds
        emitter.emitterPosition = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    func update(trigger: Int, particle: MonoBurst.Particle, colors: [NSColor]) {
        guard trigger != self.trigger else { return }
        self.trigger = trigger
        guard trigger > 0 else { return }
        emitter.emitterCells = colors.map { Self.cell(particle, color: $0) }
        emitter.beginTime = CACurrentMediaTime()
        // On for a moment, then off by itself: no timer to cancel.
        let pulse = CAKeyframeAnimation(keyPath: "birthRate")
        pulse.values = [1, 0]
        pulse.keyTimes = [0, 0.12, 1]
        pulse.calculationMode = .discrete
        pulse.duration = 1.2
        emitter.add(pulse, forKey: "mono.burst")
    }

    private static func cell(_ particle: MonoBurst.Particle, color: NSColor) -> CAEmitterCell {
        let cell = CAEmitterCell()
        cell.contents = image(particle, color: color)
        cell.contentsScale = 2
        cell.birthRate = particle == .hearts ? 48 : 70
        cell.lifetime = particle == .hearts ? 1.0 : 0.9
        cell.lifetimeRange = 0.3
        cell.velocity = particle == .hearts ? 46 : 150
        cell.velocityRange = 60
        cell.emissionLongitude = .pi / 2
        cell.emissionRange = particle == .hearts ? .pi / 3 : 2 * .pi
        cell.yAcceleration = particle == .hearts ? 20 : -220
        cell.spinRange = particle == .hearts ? 0.6 : 8
        cell.scaleRange = 0.4
        cell.alphaSpeed = -1.1
        return cell
    }

    private static func image(_ particle: MonoBurst.Particle, color: NSColor) -> CGImage? {
        let size = particle == .hearts ? CGSize(width: 18, height: 18) : CGSize(width: 8, height: 14)
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor((color.usingColorSpace(.sRGB) ?? .white).cgColor)
        switch particle {
        case .confetti:
            context.addPath(CGPath(
                roundedRect: CGRect(origin: .zero, size: size), cornerWidth: 2, cornerHeight: 2, transform: nil
            ))
        case .hearts:
            let w = size.width, h = size.height
            context.move(to: CGPoint(x: w / 2, y: 1))
            context.addCurve(to: CGPoint(x: w / 2, y: h * 0.75), control1: CGPoint(x: -w * 0.35, y: h * 0.5), control2: CGPoint(x: w * 0.2, y: h * 1.15))
            context.addCurve(to: CGPoint(x: w / 2, y: 1), control1: CGPoint(x: w * 0.8, y: h * 1.15), control2: CGPoint(x: w * 1.35, y: h * 0.5))
        }
        context.fillPath()
        return context.makeImage()
    }
}

// MARK: - Liquid

struct MonoLiquid: NSViewRepresentable {
    let level: Double
    let color: NSColor
    let cornerRadius: CGFloat
    let isMoving: Bool

    func makeNSView(context: Context) -> LiquidView { LiquidView() }
    func updateNSView(_ view: LiquidView, context: Context) {
        view.isLive = context.environment.monoIsLive
        view.configure(level: level, color: color, cornerRadius: cornerRadius, isMoving: isMoving)
    }
}

/// Two waves, twice as wide as the view, sliding by one period for ever.
final class LiquidView: MonoLoopingView {
    private let back = CAShapeLayer()
    private let front = CAShapeLayer()
    private let line = CAShapeLayer()
    private(set) lazy var loops = [back, front, line].map { MonoLoop($0, key: "mono.slide") }
    private var level = 0.0
    private var isMoving = true
    private var drawnWidth: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        line.fillColor = nil
        line.lineWidth = 2.5
        line.shadowOpacity = 0.7
        line.shadowRadius = 5
        line.shadowOffset = .zero
        for wave in [back, front, line] { layer?.addSublayer(wave) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(level: Double, color: NSColor, cornerRadius: CGFloat, isMoving: Bool) {
        layer?.cornerRadius = cornerRadius
        back.fillColor = color.withAlphaComponent(0.16).cgColor
        front.fillColor = color.withAlphaComponent(0.26).cgColor
        line.strokeColor = color.cgColor
        line.shadowColor = color.cgColor
        let movementChanged = isMoving != self.isMoving
        self.isMoving = isMoving
        if level != self.level {
            self.level = level
            place(animated: isMoving && drawnWidth > 0)
        }
        if movementChanged { slide() }
    }

    override func layout() {
        super.layout()
        guard bounds.width > 0, bounds.width != drawnWidth else { return place(animated: false) }
        drawnWidth = bounds.width
        let swell = min(5, bounds.height * 0.05)
        front.path = wave(swell: swell, phase: 0, closed: true)
        line.path = wave(swell: swell, phase: 0, closed: false)
        back.path = wave(swell: swell * 1.5, phase: .pi * 0.8, closed: true)
        place(animated: false)
        // Another width is another way to slide.
        for loop in loops { loop.stop() }
        slide()
    }

    override func visibilityDidChange() { slide() }

    private func wave(swell: CGFloat, phase: CGFloat, closed: Bool) -> CGPath {
        let path = CGMutablePath()
        let width = drawnWidth
        for step in 0...80 {
            let x = CGFloat(step) / 40 * width
            let point = CGPoint(x: x, y: sin(x / width * 2 * .pi + phase) * swell)
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        if closed {
            path.addLine(to: CGPoint(x: width * 2, y: -2000))
            path.addLine(to: CGPoint(x: 0, y: -2000))
            path.closeSubpath()
        }
        return path
    }

    private func place(animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.8)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.2, 1.4, 0.4, 1))
        for wave in [back, front, line] { wave.position.y = bounds.height * level }
        CATransaction.commit()
    }

    private func slide() {
        for (loop, seconds) in zip(loops, [9.0, 6, 6]) {
            guard isMoving, isSeen, drawnWidth > 0 else { loop.stop(); continue }
            let slide = CABasicAnimation(keyPath: "position.x")
            slide.fromValue = 0
            slide.toValue = -drawnWidth
            slide.duration = seconds
            slide.monoFrameRate(.loop)
            loop.run(slide)
        }
    }
}

// MARK: - Countdown

/// The time left as a row of bars that go out one by one. One linear
/// animation for the whole duration, handed to the render server once.
public struct MonoCountdownBars: NSViewRepresentable {
    private let remaining: TimeInterval
    private let total: TimeInterval
    private let isRunning: Bool
    private let hue: MonoHue

    public init(remaining: TimeInterval, total: TimeInterval, isRunning: Bool, hue: MonoHue) {
        self.remaining = remaining
        self.total = max(total, 1)
        self.isRunning = isRunning
        self.hue = hue
    }

    public func makeNSView(context: Context) -> CountdownBarsView { CountdownBarsView() }
    public func updateNSView(_ view: CountdownBarsView, context: Context) {
        view.isLive = context.environment.monoIsLive
        view.configure(remaining: remaining, total: total, isRunning: isRunning, color: NSColor(hue.accent))
    }
}

public final class CountdownBarsView: MonoLoopingView {
    private struct Setting: Equatable {
        var remaining: TimeInterval
        var total: TimeInterval
        var isRunning: Bool
    }

    private let track = CAShapeLayer()
    private let bars = CAShapeLayer()
    private var setting = Setting(remaining: 0, total: 1, isRunning: false)
    /// By the time of day: the layers' own clock stops while the Mac sleeps.
    private var setAt = Date()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for shape in [track, bars] {
            shape.lineDashPattern = [3, 3]
            shape.fillColor = nil
            layer?.addSublayer(shape)
        }
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(remaining: TimeInterval, total: TimeInterval, isRunning: Bool, color: NSColor) {
        track.strokeColor = color.withAlphaComponent(0.22).cgColor
        bars.strokeColor = color.cgColor
        let new = Setting(remaining: remaining, total: total, isRunning: isRunning)
        guard new != setting else { return }
        setting = new
        setAt = Date()
        run()
    }

    public override func layout() {
        super.layout()
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: bounds.midY))
        path.addLine(to: CGPoint(x: bounds.width, y: bounds.midY))
        for shape in [track, bars] {
            shape.path = path
            shape.lineWidth = bounds.height
        }
        run()
    }

    public override func visibilityDidChange() { run() }
    public override func clockDidJump() { run() }

    var isAnimating: Bool { bars.animation(forKey: "mono.countdown") != nil }
    var shownShare: CGFloat { bars.strokeEnd }

    private func run() {
        bars.removeAnimation(forKey: "mono.countdown")
        let elapsed = setting.isRunning ? Date().timeIntervalSince(setAt) : 0
        let left = max(0, setting.remaining - elapsed)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Unseen, it stands where it is.
        bars.strokeEnd = setting.isRunning && isSeen ? 0 : left / setting.total
        CATransaction.commit()
        guard setting.isRunning, left > 0, isSeen else { return }
        let countdown = CABasicAnimation(keyPath: "strokeEnd")
        countdown.fromValue = left / setting.total
        countdown.toValue = 0
        countdown.duration = left
        countdown.monoFrameRate(.countdown(points: bounds.width * left / setting.total, over: left))
        bars.add(countdown, forKey: "mono.countdown")
    }
}

// MARK: - Pixel sprites

/// A drawing in square pixels, one character each. `.` is empty; every other
/// character is looked up in the palette of the view that shows it.
public struct MonoPixelFrame: Equatable, Sendable {
    public let rows: [String]
    /// Seconds on screen.
    public let duration: Double

    public init(_ rows: [String], duration: Double) {
        self.rows = rows
        self.duration = duration
    }

    public var width: Int { rows.map(\.count).max() ?? 0 }
    public var height: Int { rows.count }
}

/// Plays frames for ever while on screen, in the render server.
public struct MonoPixelSprite: NSViewRepresentable {
    private let frames: [MonoPixelFrame]
    private let palette: [Character: Color]
    private let isPlaying: Bool
    /// Points the sprite hops at each loop. 0: it stays put.
    private let hop: CGFloat

    public init(_ frames: [MonoPixelFrame], palette: [Character: Color], isPlaying: Bool, hop: CGFloat = 0) {
        self.frames = frames
        self.palette = palette
        self.isPlaying = isPlaying
        self.hop = hop
    }

    public func makeNSView(context: Context) -> PixelSpriteView { PixelSpriteView() }
    public func updateNSView(_ view: PixelSpriteView, context: Context) {
        let playing = isPlaying && !context.environment.monoReduceMotion
        view.isLive = context.environment.monoIsLive
        view.configure(frames: frames, palette: palette, isPlaying: playing, hop: hop)
    }
}

public final class PixelSpriteView: MonoLoopingView {
    private let sprite = CALayer()
    private(set) lazy var film = MonoLoop(sprite, key: "mono.film")
    private(set) lazy var jump = MonoLoop(sprite, key: "mono.hop")
    private var frames: [MonoPixelFrame] = []
    private var images: [CGImage] = []
    private var isPlaying = false
    private var hop: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        sprite.minificationFilter = .trilinear
        sprite.contentsGravity = .resizeAspect
        layer?.addSublayer(sprite)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(frames: [MonoPixelFrame], palette: [Character: Color], isPlaying: Bool, hop: CGFloat) {
        guard frames != self.frames || isPlaying != self.isPlaying || hop != self.hop else { return }
        let isAnother = frames != self.frames || hop != self.hop
        if frames != self.frames { images = frames.compactMap { Self.image($0, palette: palette) } }
        self.frames = frames
        self.isPlaying = isPlaying
        self.hop = hop
        if isAnother { rewind() }
        play()
    }

    public override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Not `frame`: a hop moves the layer by its transform.
        sprite.bounds = CGRect(origin: .zero, size: bounds.size)
        sprite.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
        play()
    }

    public override func visibilityDidChange() { play() }

    /// The first picture of these frames, standing.
    private func rewind() {
        film.rewind()
        jump.rewind()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sprite.contents = images.first
        sprite.transform = CATransform3DIdentity
        CATransaction.commit()
    }

    private func play() {
        let total = frames.reduce(0) { $0 + $1.duration }
        guard isPlaying, isSeen, images.count == frames.count, images.count > 1, total > 0 else {
            film.stop()
            jump.stop()
            return
        }
        var elapsed = 0.0
        var times: [NSNumber] = []
        for frame in frames {
            times.append(NSNumber(value: elapsed / total))
            elapsed += frame.duration
        }
        times.append(1)
        let pictures = CAKeyframeAnimation(keyPath: "contents")
        pictures.values = images
        pictures.keyTimes = times
        pictures.calculationMode = .discrete
        pictures.duration = total
        film.run(pictures)
        guard hop > 0 else { return }
        let leap = CAKeyframeAnimation(keyPath: "transform.translation.y")
        leap.values = [0, hop, 0]
        leap.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeIn)]
        leap.duration = total / 2
        leap.monoFrameRate(.loop)
        jump.run(leap)
    }

    private static func image(_ frame: MonoPixelFrame, palette: [Character: Color]) -> CGImage? {
        // Drawn large, so that the squares stay sharp at any size.
        let scale = 10
        guard frame.width > 0, frame.height > 0, let context = CGContext(
            data: nil, width: frame.width * scale, height: frame.height * scale, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        for (y, row) in frame.rows.enumerated() {
            for (x, character) in row.enumerated() {
                guard let color = palette[character].flatMap({ NSColor($0).usingColorSpace(.sRGB) }) else { continue }
                context.setFillColor(color.cgColor)
                context.fill(CGRect(x: x * scale, y: (frame.height - 1 - y) * scale, width: scale, height: scale))
            }
        }
        return context.makeImage()
    }
}

// MARK: - Falling

/// Rain or snow behind a drawing. One layer slides by its own height and
/// starts again, in the render server: MONO does no work between two frames.
/// Still when it may not move, and with Reduce Motion.
public struct MonoFalling: NSViewRepresentable {
    public enum Mark: Sendable { case rain, snow }

    private let mark: Mark
    private let color: Color
    private let isMoving: Bool

    public init(_ mark: Mark, color: Color, isMoving: Bool) {
        self.mark = mark
        self.color = color
        self.isMoving = isMoving
    }

    public func makeNSView(context: Context) -> FallingView { FallingView() }
    public func updateNSView(_ view: FallingView, context: Context) {
        view.isLive = context.environment.monoIsLive
        view.configure(mark, color: NSColor(color), isMoving: isMoving && !context.environment.monoReduceMotion)
    }
}

public final class FallingView: MonoLoopingView {
    private let marks = CAShapeLayer()
    private(set) lazy var fall = MonoLoop(marks, key: "mono.falling")
    private var mark = MonoFalling.Mark.rain
    private var isMoving = false
    private var drawn = CGSize.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        marks.lineCap = .round
        layer?.addSublayer(marks)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(_ mark: MonoFalling.Mark, color: NSColor, isMoving: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        marks.strokeColor = color.cgColor
        CATransaction.commit()
        if isMoving != self.isMoving {
            self.isMoving = isMoving
            run()
        }
        guard mark != self.mark else { return }
        self.mark = mark
        drawn = .zero
        needsLayout = true
    }

    public override func layout() {
        super.layout()
        guard bounds.size != drawn, bounds.height > 0 else { return }
        drawn = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        marks.path = Self.path(mark, in: bounds.size)
        marks.lineWidth = mark == .rain ? 2 : 3.5
        CATransaction.commit()
        fall.stop()
        run()
    }

    public override func visibilityDidChange() { run() }

    /// Where the marks are, as shares of the view. Drawn twice, one view
    /// apart, so that the end of a slide is its beginning.
    private static let places: [(x: CGFloat, y: CGFloat)] = [
        (0.06, 0.12), (0.2, 0.55), (0.3, 0.86), (0.42, 0.28), (0.58, 0.66), (0.7, 0.08), (0.82, 0.44), (0.94, 0.8),
    ]

    static func path(_ mark: MonoFalling.Mark, in size: CGSize) -> CGPath {
        let path = CGMutablePath()
        for turn in [CGFloat(0), 1] {
            for place in places {
                let point = CGPoint(x: place.x * size.width, y: (place.y + turn) * size.height)
                path.move(to: point)
                // A round cap makes a flake of a line without length.
                path.addLine(to: mark == .rain ? CGPoint(x: point.x - 3, y: point.y - 9) : CGPoint(x: point.x + 0.01, y: point.y))
            }
        }
        return path
    }

    private func run() {
        guard isMoving, isSeen, bounds.height > 0 else { return fall.stop() }
        let slide = CABasicAnimation(keyPath: "transform.translation.y")
        slide.fromValue = 0
        slide.toValue = -bounds.height
        slide.duration = mark == .rain ? 1.1 : 6
        // Rain is a hard mark at a hundred points a second.
        slide.monoFrameRate(mark == .rain ? .glide : .loop)
        fall.run(slide)
    }
}

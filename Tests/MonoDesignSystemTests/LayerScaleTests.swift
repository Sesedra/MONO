// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Metal
import SwiftUI
import Testing
@testable import MonoDesignSystem

/// A window on a display that exists only here.
private final class InventedWindow: NSWindow {
    var scale: CGFloat = 2
    override var backingScaleFactor: CGFloat { scale }

    init(_ view: NSView, scale: CGFloat) {
        super.init(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        self.scale = scale
        contentView = view
    }

    /// What AppKit does when the window arrives on another display.
    func move(to scale: CGFloat) {
        self.scale = scale
        func tell(_ view: NSView) {
            view.viewDidChangeBackingProperties()
            view.subviews.forEach(tell)
        }
        if let contentView { tell(contentView) }
        contentView?.layoutSubtreeIfNeeded()
    }
}

private func layers(under layer: CALayer?) -> [CALayer] {
    guard let layer else { return [] }
    return [layer] + (layer.sublayers ?? []).flatMap(layers)
}

/// The pixels of a layer on a display of `scale`, by Core Animation's own
/// renderer. The display server is not seen here.
@MainActor
private func pixels(_ layer: CALayer, size: CGSize, scale: CGFloat) throws -> [UInt8] {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let queue = try #require(device.makeCommandQueue())
    let width = Int(size.width * scale), height = Int(size.height * scale)
    let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
    description.usage = [.renderTarget, .shaderRead]
    description.storageMode = device.hasUnifiedMemory ? .shared : .managed
    let texture = try #require(device.makeTexture(descriptor: description))
    let renderer = CARenderer(mtlTexture: texture, options: [kCARendererMetalCommandQueue: queue])
    let root = CALayer(), display = CALayer()
    root.frame = CGRect(x: 0, y: 0, width: width, height: height)
    root.backgroundColor = .black
    display.anchorPoint = .zero
    display.bounds = CGRect(origin: .zero, size: size)
    display.transform = CATransform3DMakeScale(scale, scale, 1)
    root.addSublayer(display)
    display.addSublayer(layer)
    renderer.layer = root
    renderer.bounds = root.bounds
    CATransaction.flush()
    renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
    renderer.addUpdate(renderer.bounds)
    renderer.render()
    renderer.endFrame()
    let commands = try #require(queue.makeCommandBuffer())
    if !device.hasUnifiedMemory {
        let copy = try #require(commands.makeBlitCommandEncoder())
        copy.synchronize(resource: texture)
        copy.endEncoding()
    }
    commands.commit()
    commands.waitUntilCompleted()
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
    layer.removeFromSuperlayer()
    return bytes
}

/// The largest gap between two pictures, in levels of 255.
private func gap(_ one: [UInt8], _ other: [UInt8]) -> Int {
    guard one.count == other.count else { return 255 }
    return zip(one, other).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) }
}

/// A layer that draws itself, which `contentsScale` does change.
private final class DrawnLayer: CALayer {
    override func draw(in context: CGContext) {
        context.setFillColor(.white)
        context.fillEllipse(in: CGRect(x: 10, y: 8, width: 25, height: 25))
    }
}

@MainActor
@Suite("Layers from one display to another")
struct LayerScaleTests {
    nonisolated static let hasRenderer = MTLCreateSystemDefaultDevice() != nil
    private static let size = CGSize(width: 80, height: 40)

    /// Every view of the design system that makes layers, still.
    private static func views() -> [(name: String, view: NSView)] {
        let blue = NSColor.systemBlue
        let fill = MonoLayerFillView()
        fill.path = { CGPath(roundedRect: $0, cornerWidth: 9, cornerHeight: 9, transform: nil) }
        fill.show(blue.cgColor, over: 0)
        let motion = MonoLayerMotion(.gauge, reduceMotion: true)
        let ring = MonoRingView()
        ring.configure(fraction: 0.6, lineWidth: 3, stroke: blue, track: .gray, motion: motion)
        let meter = MonoMeterBarView()
        meter.configure(fraction: 0.6, fill: blue, track: .gray, motion: motion)
        let levels = LevelBarsView()
        levels.configure(frames: [[1, 0.5, 0.7, 1]], stepInterval: 0.3, barWidth: 2, spacing: 1.5, height: 12, color: blue)
        let liquid = LiquidView()
        liquid.configure(level: 0.5, color: blue, cornerRadius: 8, isMoving: false)
        let bars = CountdownBarsView()
        bars.configure(remaining: 30, total: 60, isRunning: false, color: blue)
        let countdown = CountdownRingView()
        countdown.configure(end: nil, total: 20, lineWidth: 4, color: blue)
        let falling = FallingView()
        falling.configure(.snow, color: blue, isMoving: false)
        let sprite = PixelSpriteView()
        sprite.configure(frames: [MonoPixelFrame(["a.a", ".a."], duration: 1)], palette: ["a": .blue], isPlaying: false, hop: 0)
        let light = PointerLightView()
        light.configure(color: blue, radius: 8, follows: true)
        light.light.opacity = 1
        let glide = MonoGlideView()
        glide.apply(
            rects: [CGRect(x: 5, y: 5, width: 40, height: 20)],
            style: MonoGlideStyle(fill: .blue, stroke: .white, lineWidth: 1, radius: 6),
            spring: MonoMotion.cursor.parameters, generation: 0, reduceMotion: true
        )
        let all: [(name: String, view: NSView)] = [
            ("fill", fill), ("ring", ring), ("meter", meter), ("levels", levels), ("liquid", liquid), ("bars", bars),
            ("countdown ring", countdown), ("falling", falling), ("sprite", sprite), ("pointer light", light), ("glide", glide),
        ]
        for (_, view) in all {
            view.frame = CGRect(origin: .zero, size: size)
            view.needsLayout = true
            view.layoutSubtreeIfNeeded()
        }
        return all
    }

    /// Their layers hold paths, plain colours, gradients and stretched
    /// pictures: `contentsScale` changes none of their pixels, so none has to
    /// follow the display. A layer that draws itself (text, `draw(in:)`)
    /// would, and must then answer `viewDidChangeBackingProperties`.
    ///
    /// The same to one level of 255: some graphics processors round a gradient
    /// or the edge of a curve the other way from one drawing to the next
    /// (GitHub's Intel machines, 2026-12-26: 98 for 99, on 3 to 180 values). A
    /// layer that does depend on its scale is well beyond that: see below.
    @Test("no layer looks different for its contentsScale, at 1x or 2x", .enabled(if: hasRenderer), arguments: [CGFloat(1), 2])
    func contentsScale(on display: CGFloat) throws {
        for (name, view) in Self.views() {
            let drawn = try drawings(of: try #require(view.layer), on: display)
            let difference = gap(drawn[0], drawn[1])
            #expect(difference <= 1, "\(name)")
            #expect(Set(drawn[0]).count > 2, "\(name) drew nothing")
        }
    }

    @Test("a layer that does depend on its contentsScale is seen by that comparison", .enabled(if: hasRenderer), arguments: [CGFloat(1), 2])
    func contentsScaleControl(on display: CGFloat) throws {
        let layer = DrawnLayer()
        layer.frame = CGRect(origin: .zero, size: Self.size)
        let drawn = try drawings(of: layer, on: display)
        let difference = gap(drawn[0], drawn[1])
        // Measured on an M1 Pro: 9 at 1x, more than 20 at 2x.
        #expect(difference > 4)
    }

    /// The same layers told that they are at 1x, then at 2x.
    private func drawings(of layer: CALayer, on display: CGFloat) throws -> [[UInt8]] {
        try [CGFloat(1), 2].map { scale in
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layers(under: layer).forEach {
                $0.contentsScale = scale
                if $0 is DrawnLayer { $0.setNeedsDisplay() }
            }
            CATransaction.commit()
            return try pixels(layer, size: Self.size, scale: display)
        }
    }

    @Test("to a 1x display and back: the layers are where they were")
    func thereAndBack() {
        for (name, view) in Self.views() {
            let window = InventedWindow(view, scale: 2)
            func places() -> [CGRect] { layers(under: view.layer).map(\.frame) }
            let before = places()
            window.move(to: 1)
            window.move(to: 2)
            #expect(places() == before, "\(name)")
            window.contentView = nil
        }
    }

    @Test("the marks of a countdown are sharp on a 1x display", .enabled(if: hasRenderer))
    func sharpBars() throws {
        let view = try #require(Self.views().first { $0.name == "bars" }?.view.layer)
        let row = try pixels(view, size: Self.size, scale: 1)[(20 * 80 * 4)..<(21 * 80 * 4)]
        // The lit half: a mark or a gap, nothing between.
        let blues = Set(stride(from: row.startIndex, to: row.startIndex + 38 * 4, by: 4).map { row[$0] })
        #expect(blues.count == 2)
    }

    @Test("the level bars stand on whole pixels, and go back to their places")
    func levelBars() throws {
        let view = try #require(Self.views().first { $0.name == "levels" }?.view as? LevelBarsView)
        let window = InventedWindow(view, scale: 2)
        func edges() -> [CGFloat] { (view.layer?.sublayers ?? []).map { $0.position.x - $0.bounds.width / 2 } }
        // On a Retina display they are where they were drawn.
        #expect(edges() == [0, 3.5, 7, 10.5])
        window.move(to: 1)
        #expect(edges() == [0, 3, 7, 10])
        window.move(to: 2)
        #expect(edges() == [0, 3.5, 7, 10.5])
        window.contentView = nil
    }

    @Test("whatever moves for long asks for the frames it is worth, never for the display's rate")
    func requests() {
        let blue = NSColor.systemBlue
        let levels = LevelBarsView()
        levels.configure(frames: [[1, 0.5], [0.4, 1]], stepInterval: 0.3, barWidth: 2, spacing: 1.5, height: 12, color: blue)
        let liquid = LiquidView()
        liquid.configure(level: 0.5, color: blue, cornerRadius: 8, isMoving: true)
        let bars = CountdownBarsView()
        bars.configure(remaining: 1500, total: 1500, isRunning: true, color: blue)
        let ring = CountdownRingView()
        ring.configure(end: .now + 20, total: 20, lineWidth: 4, color: blue)
        let rain = FallingView()
        rain.configure(.rain, color: blue, isMoving: true)
        let sprite = PixelSpriteView()
        let frames = [MonoPixelFrame(["a"], duration: 1), MonoPixelFrame(["."], duration: 1)]
        sprite.configure(frames: frames, palette: ["a": .blue], isPlaying: true, hop: 5)
        for view in [levels, liquid, bars, ring, rain, sprite] as [MonoLoopingView] {
            // An invented window is never seen by the system.
            view.seesWindow = { _ in true }
            view.frame = CGRect(origin: .zero, size: Self.size)
            let window = InventedWindow(view, scale: 2)
            view.needsLayout = true
            view.layoutSubtreeIfNeeded()
            let moving = layers(under: view.layer)
                .flatMap { layer in (layer.animationKeys() ?? []).compactMap(layer.animation(forKey:)) }
                // A film of still pictures asks for nothing between two of them.
                .filter { ($0 as? CAKeyframeAnimation)?.calculationMode != .discrete }
            #expect(!moving.isEmpty, "\(type(of: view))")
            for animation in moving {
                #expect((1...60).contains(animation.preferredFrameRateRange.maximum), "\(type(of: view))")
            }
            window.contentView = nil
        }
    }
}

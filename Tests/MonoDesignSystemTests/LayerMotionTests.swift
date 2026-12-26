// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import Testing
@testable import MonoDesignSystem

// Movement carried by layers inside the Island. What can be checked without a
// screen: where a layer is heading, when it starts and stops, and that the
// pointer's news stays in the control.

@MainActor
private func window(_ view: NSView, size: CGSize = CGSize(width: 200, height: 40)) -> NSWindow {
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    view.frame = CGRect(origin: .zero, size: size)
    window.contentView?.addSubview(view)
    view.layoutSubtreeIfNeeded()
    return window
}

private func pointer(_ type: NSEvent.EventType) throws -> NSEvent {
    try #require(NSEvent.enterExitEvent(
        with: type, location: CGPoint(x: 5, y: 5), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
        eventNumber: 0, trackingNumber: 0, userData: nil
    ))
}

@MainActor
private func find<V: NSView>(_ type: V.Type, in view: NSView) -> [V] {
    ((view as? V).map { [$0] } ?? []) + view.subviews.flatMap { find(type, in: $0) }
}

/// Stands for the Island: it closes when it is told that the pointer left.
private final class Listener<Root: View>: NSHostingView<Root> {
    var heard = 0
    override func mouseEntered(with event: NSEvent) { heard += 1 }
    override func mouseExited(with event: NSEvent) { heard += 1 }
}

@MainActor
@Suite("Layer motion · swell")
struct SwellTests {
    @Test("the spring starts where it is, ends on its target, and turns back without a jump")
    func track() {
        var track = MonoSpringTrack(spring: MonoMotion.activity.parameters, at: 1)
        track.retarget(to: 1.05, at: 10)
        #expect(track.state(at: 10).value == 1)
        #expect(abs(track.state(at: 12).value - 1.05) < 1e-6)
        let before = track.state(at: 10.1)
        // The speed is the slope of the value.
        let slope = (track.state(at: 10.1001).value - track.state(at: 10.0999).value) / 0.0002
        #expect(abs(before.speed - slope) < 1e-3)
        track.retarget(to: 1, at: 10.1)
        let after = track.state(at: 10.1)
        #expect(abs(before.value - after.value) < 1e-9 && abs(before.speed - after.speed) < 1e-9)
        #expect(abs(track.state(at: 12).value - 1) < 1e-6)
    }

    @Test("critically damped too")
    func criticalTrack() {
        var track = MonoSpringTrack(spring: MonoMotion.feedback.parameters, at: 0)
        track.retarget(to: 1, at: 0)
        #expect(track.state(at: 0).value == 0 && track.state(at: 0).speed == 0)
        let slope = (track.state(at: 0.0301).value - track.state(at: 0.0299).value) / 0.0002
        #expect(abs(track.state(at: 0.03).speed - slope) < 1e-2)
        #expect(abs(track.state(at: 1).value - 1) < 1e-6)
    }

    private func spring() -> (MonoSpringView, NSWindow) {
        let view = MonoSpringView(frame: .zero)
        view.hoverScale = 1.05
        return (view, window(view))
    }

    @Test("the pointer makes one Core Animation spring, with the token's parameters")
    func pointerSwells() throws {
        let (view, window) = spring()
        defer { window.close() }
        #expect(view.layer?.animation(forKey: MonoSpringView.key) == nil)
        view.mouseEntered(with: try pointer(.mouseEntered))
        let animation = try #require(view.layer?.animation(forKey: MonoSpringView.key) as? CASpringAnimation)
        let omega = 2 * Double.pi / MonoMotion.activity.parameters.response
        #expect(abs(animation.stiffness - omega * omega) < 1e-9)
        #expect(abs(try #require(view.layer).sublayerTransform.m11 - 1.05) < 1e-9)
        view.mouseExited(with: try pointer(.mouseExited))
        #expect(try #require(view.layer).sublayerTransform.m11 == 1)
        #expect(view.restingScale == 1)
    }

    @Test("Reduce Motion: it does not swell")
    func reduced() throws {
        let (view, window) = spring()
        defer { window.close() }
        view.reduceMotion = true
        view.mouseEntered(with: try pointer(.mouseEntered))
        #expect(view.layer?.animation(forKey: MonoSpringView.key) == nil)
        #expect(view.restingScale == 1)
    }

    @Test("a control taken away under the pointer comes back at rest")
    func removal() throws {
        let (view, window) = spring()
        defer { window.close() }
        view.mouseEntered(with: try pointer(.mouseEntered))
        view.removeFromSuperview()
        #expect(view.restingScale == 1)
        #expect(view.layer?.animation(forKey: MonoSpringView.key) == nil)
    }

    /// 24 records for one round of use were kept by AppKit for good, one for
    /// each question a part asked about the display's safe areas: the memory
    /// grew by a megabyte in an hour of the endurance run.
    @Test("a part of a panel asks nothing about the display's safe areas")
    func safeAreas() {
        let host = MonoLeafHost(rootView: Color.clear)
        #expect(host.safeAreaRegions.isEmpty)
        #expect(host.safeAreaInsets.top == 0 && host.safeAreaInsets.bottom == 0)
        host.frame = CGRect(x: 0, y: 0, width: 30, height: 20)
        #expect(host.safeAreaRect == host.bounds)
    }

    @Test("what surrounds a control does not hear the pointer leave it: the Island would close")
    func newsStayInside() throws {
        let island = Listener(rootView: HStack {
            Button("Lyrics") {}.buttonStyle(.plain).monoSpringy()
            MonoLeaf { MonoProgressBar(value: .constant(0.5)) }
        })
        let window = window(island)
        defer { window.close() }
        let box = try #require(find(MonoSpringView.self, in: island).first)
        let bar = try #require(find(MonoScrubberView.self, in: island).first)
        var parts = [box, bar] + box.subviews
        // The leaf's own host, above the bar.
        var above = bar.superview
        while let view = above, view !== island {
            if String(describing: type(of: view)).hasPrefix("MonoLeafHost") { parts.append(view) }
            above = view.superview
        }
        #expect(parts.count == 4)
        for view in parts {
            view.mouseEntered(with: try pointer(.mouseEntered))
            view.mouseExited(with: try pointer(.mouseExited))
            #expect(view.nextResponder != nil)
        }
        #expect(island.heard == 0)
    }

    @Test("a springy control has its own size, its content is hit, and a click counts in a panel that is not key")
    func springyControl() throws {
        let label = Color.red.frame(width: 61, height: 20)
        let host = NSHostingView(rootView: Button {} label: { label }.buttonStyle(.plain).monoSpringy(hover: 1.05))
        #expect(host.fittingSize == CGSize(width: 61, height: 20))
        let window = window(host, size: host.fittingSize)
        defer { window.close() }
        let box = try #require(find(MonoSpringView.self, in: host).first)
        let inner = try #require(box.subviews.first)
        #expect(inner.acceptsFirstMouse(for: nil))
        #expect(host.hitTest(CGPoint(x: 30, y: 10))?.isDescendant(of: inner) == true)
        #expect(!box.clipsToBounds && !inner.clipsToBounds)
    }

    @Test("held hovered by the environment: drawn swollen, sharp, with nothing left to the layer")
    func held() throws {
        let host = NSHostingView(rootView: Text("Go").monoSpringy(hover: 1.05).monoInteractionOverride(.hovered))
        let window = window(host)
        defer { window.close() }
        let box = try #require(find(MonoSpringView.self, in: host).first)
        #expect(box.restingScale == 1.05)
        #expect(try #require(box.layer).sublayerTransform.m11 == 1)
    }

    @Test("a leaf takes the space it is offered and hands its environment down")
    func leaf() throws {
        final class Seen { var isLive: Bool?; var size = CGSize.zero }
        struct Probe: View {
            let seen: Seen
            @Environment(\.monoIsLive) private var isLive
            var body: some View {
                GeometryReader { proxy in
                    let _ = (seen.isLive = isLive, seen.size = proxy.size)
                    Color.clear
                }
            }
        }
        let seen = Seen()
        let host = NSHostingView(rootView: MonoLeaf { Probe(seen: seen) }.frame(width: 80.3, height: 16).environment(\.monoIsLive, false))
        let window = window(host)
        defer { window.close() }
        #expect(seen.isLive == false)
        // Not cut to whole pixels.
        #expect(abs(seen.size.width - 80.3) < 0.001)
    }
}

@MainActor
@Suite("Layer motion · only while seen")
struct LoopTests {
    @Test("a loop stops where it is and goes on from there")
    func resumes() throws {
        var time = 100.0
        let layer = CALayer()
        let loop = MonoLoop(layer, key: "loop") { time }
        func slide() -> CABasicAnimation {
            let slide = CABasicAnimation(keyPath: "position.x")
            slide.fromValue = 0
            slide.toValue = 10
            slide.duration = 4
            return slide
        }
        loop.run(slide())
        #expect(layer.animation(forKey: "loop")?.timeOffset == 0)
        time += 5
        loop.stop()
        #expect(layer.animationKeys() == nil)
        // An hour out of sight does not count.
        time += 3600
        loop.run(slide())
        #expect(layer.animation(forKey: "loop")?.timeOffset == 1)
        #expect(layer.animation(forKey: "loop")?.repeatCount == .infinity)
        // Asked again, it is not started again.
        time += 1
        loop.run(slide())
        #expect(loop.position == 6)
        loop.rewind()
        #expect(loop.position == 0 && layer.animationKeys() == nil)
    }

    /// Runs `check` with the view seen, on a hidden page, and in a hidden window.
    private func seenAndNot(_ view: MonoLoopingView, _ isRunning: () -> Bool) {
        var isVisible = true
        view.seesWindow = { _ in isVisible }
        let window = window(view)
        defer { window.close() }
        #expect(isRunning())
        view.isLive = false
        #expect(!isRunning())
        view.isLive = true
        #expect(isRunning())
        isVisible = false
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        #expect(!isRunning())
        isVisible = true
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        #expect(isRunning())
        view.removeFromSuperview()
        #expect(!isRunning())
    }

    @Test func liquid() {
        let view = LiquidView()
        view.configure(level: 0.5, color: .white, cornerRadius: 0, isMoving: true)
        seenAndNot(view) { view.loops.allSatisfy(\.isRunning) }
    }

    @Test func falling() {
        let view = FallingView()
        view.configure(.snow, color: .white, isMoving: true)
        seenAndNot(view) { view.fall.isRunning }
    }

    @Test func sprite() {
        let view = PixelSpriteView()
        let frames = [MonoPixelFrame(["a."], duration: 0.2), MonoPixelFrame([".a"], duration: 0.2)]
        view.configure(frames: frames, palette: ["a": .white], isPlaying: true, hop: 5)
        seenAndNot(view) { view.film.isRunning && view.jump.isRunning }
    }

    @Test func levelBars() {
        let view = LevelBarsView()
        view.configure(frames: [[0.2, 0.8], [0.9, 0.3]], stepInterval: 0.3, barWidth: 2, spacing: 1, height: 10, color: .white)
        seenAndNot(view) { view.isMoving }
    }

    @Test("a countdown is right again after an absence or a night's sleep")
    func countdowns() {
        let bars = CountdownBarsView()
        bars.configure(remaining: 60, total: 120, isRunning: true, color: .white)
        seenAndNot(bars) { bars.isAnimating }
        // Out of sight it stands at the time left.
        #expect(abs(bars.shownShare - 0.5) < 0.02)

        let ring = CountdownRingView()
        ring.configure(end: Date().addingTimeInterval(5), total: 20, lineWidth: 2, color: .white)
        seenAndNot(ring) { ring.isAnimating }
        #expect(abs(ring.shownShare - 0.25) < 0.02)
    }
}

@MainActor
@Suite("Layer motion · progress bar")
struct ScrubberTests {
    private typealias Setting = MonoScrubberView.Setting

    private func bar(_ setting: MonoScrubberView.Setting) -> (MonoScrubberView, NSWindow) {
        let view = MonoScrubberView()
        view.seesWindow = { _ in true }
        view.configure(setting, fill: .white, track: .gray)
        return (view, window(view, size: CGSize(width: 100, height: 16)))
    }

    @Test("a value: the part that is done, never shorter than a dot")
    func value() {
        let (view, window) = bar(Setting(fraction: 0.5))
        defer { window.close() }
        #expect(view.done.bounds.size == CGSize(width: 50, height: 4))
        #expect(view.knob.isHidden)
        #expect(!view.isClockRunning)
        #expect(MonoScrubberView.doneWidth(0, in: 100, thickness: 4) == 0)
        #expect(MonoScrubberView.doneWidth(0.001, in: 100, thickness: 4) == 4)
    }

    @Test("the pointer thickens the bar and shows the knob without any view being evaluated; a bar that cannot move ignores it")
    func pointerOnBar() throws {
        let (view, window) = bar(Setting(fraction: 0.5, hasKnob: true, followsPointer: true))
        defer { window.close() }
        #expect(view.knob.opacity == 0)
        view.mouseEntered(with: try pointer(.mouseEntered))
        #expect(view.track.bounds.height == 6 && view.knob.opacity == 1)
        #expect(view.track.animation(forKey: "bounds.size.height") is CASpringAnimation)
        view.mouseExited(with: try pointer(.mouseExited))
        #expect(view.track.bounds.height == 4 && view.knob.opacity == 0)

        let (still, other) = bar(Setting(fraction: 0.5))
        defer { other.close() }
        still.mouseEntered(with: try pointer(.mouseEntered))
        #expect(still.track.bounds.height == 4)
    }

    @Test("Reduce Motion: a short ease, and the knob fades at its size")
    func reduced() throws {
        let (view, window) = bar(Setting(fraction: 0.5, hasKnob: true, followsPointer: true, reduceMotion: true))
        defer { window.close() }
        #expect(view.knob.transform.m11 == 1)
        view.mouseEntered(with: try pointer(.mouseEntered))
        let fade = try #require(view.knob.animation(forKey: "opacity"))
        #expect(!(fade is CASpringAnimation) && fade.duration == MonoMotion.hover.reducedDuration)
    }

    @Test("a track that plays is one animation to its end, from where it is")
    func clock() throws {
        let clock = MonoProgressClock(start: Date().addingTimeInterval(-60), duration: 240)
        let (view, window) = bar(Setting(fraction: 0.25, clock: clock, hasKnob: true))
        defer { window.close() }
        let grow = try #require(view.done.animation(forKey: MonoScrubberView.clockKey) as? CAKeyframeAnimation)
        #expect(abs(grow.duration - 180) < 1)
        let first = try #require((grow.values?.first as? NSNumber)?.doubleValue), last = try #require((grow.values?.last as? NSNumber)?.doubleValue)
        #expect(abs(first - 25) < 0.5 && last == 100)
        // It asks no display to run fast.
        #expect(grow.preferredFrameRateRange.maximum <= 30)
    }

    @Test("a second that passes hands nothing over again; a seek, a pause and a wake do")
    func events() throws {
        var setting = Setting(fraction: 0.25, clock: MonoProgressClock(start: Date().addingTimeInterval(-60), duration: 240))
        let (view, window) = bar(setting)
        defer { window.close() }
        let runs = view.clockRuns
        for second in 1...5 {
            setting.fraction = (60 + Double(second)) / 240
            view.configure(setting, fill: .white, track: .gray)
        }
        #expect(view.clockRuns == runs)

        setting.clock = MonoProgressClock(start: Date().addingTimeInterval(-120), duration: 240)
        view.configure(setting, fill: .white, track: .gray)
        #expect(view.clockRuns == runs + 1)
        let grow = try #require(view.done.animation(forKey: MonoScrubberView.clockKey) as? CAKeyframeAnimation)
        #expect(abs(try #require((grow.values?.first as? NSNumber)?.doubleValue) - 50) < 0.5)

        // The layers' clock slept with the Mac: the way is made again.
        view.clockDidJump()
        #expect(view.clockRuns == runs + 2 && view.isClockRunning)

        setting.clock = nil
        setting.fraction = 0.5
        view.configure(setting, fill: .white, track: .gray)
        #expect(!view.isClockRunning && view.done.bounds.width == 50)
    }

    @Test("out of sight nothing runs, and the bar stands where the track is")
    func unseen() {
        let clock = MonoProgressClock(start: Date().addingTimeInterval(-60), duration: 240)
        let (view, window) = bar(Setting(clock: clock))
        defer { window.close() }
        view.isLive = false
        #expect(!view.isClockRunning)
        #expect(abs(view.done.bounds.width - 25) < 0.5)
        view.isLive = true
        #expect(view.isClockRunning)
    }

    @Test("what ticks in SwiftUI is told when its window can be seen, and when it cannot")
    func seenReader() async throws {
        let view = MonoSeenView()
        var isVisible = true
        var told: [Bool] = []
        view.seesWindow = { _ in isVisible }
        view.onChange = { told.append($0) }
        let window = window(view)
        defer { window.close() }
        for _ in 0..<50 where told.isEmpty { await Task.yield() }
        #expect(told == [true])
        isVisible = false
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        for _ in 0..<50 where told.count < 2 { await Task.yield() }
        #expect(told == [true, false])
    }

    @Test("a clock says where a track is, and no further than its end")
    func fractions() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let clock = MonoProgressClock(start: start, duration: 200)
        #expect(clock.fraction(at: start.addingTimeInterval(50)) == 0.25)
        #expect(clock.fraction(at: start.addingTimeInterval(-5)) == 0)
        #expect(clock.fraction(at: start.addingTimeInterval(500)) == 1)
    }
}

@MainActor
@Suite("Layer motion · glyph under the pointer")
struct GlyphTintTests {
    private func fills(_ surface: MonoSurfaceContext, hovered: Bool) -> [MonoLayerFillView] {
        let host = NSHostingView(rootView: MonoIconButton(symbol: "gearshape", label: "Settings", variant: .filled) {}
            .monoInteractionOverride(hovered ? .hovered : []).monoSurfaceContext(surface))
        host.frame = CGRect(x: 0, y: 0, width: 28, height: 28)
        host.layoutSubtreeIfNeeded()
        return find(MonoLayerFillView.self, in: host)
    }

    @Test("on the Island the glyph's colour is a layer too; in a window it is SwiftUI's")
    func whereItApplies() {
        #expect(fills(.island, hovered: false).count == 2)
        #expect(fills(.standard, hovered: false).isEmpty)
    }

    @Test("both the fill and the glyph change under the pointer")
    func colours() {
        let rest = fills(.island, hovered: false).map(\.fill.fillColor), hover = fills(.island, hovered: true).map(\.fill.fillColor)
        #expect(rest.count == 2 && zip(rest, hover).allSatisfy { $0 != $1 })
    }

    @Test("a second colour is reached by a fade")
    func fades() throws {
        let view = MonoLayerFillView()
        let window = window(view)
        defer { window.close() }
        view.show(NSColor.gray.cgColor, over: 0.15)
        #expect(view.fill.animation(forKey: "fillColor") == nil)
        view.show(NSColor.white.cgColor, over: 0.15)
        #expect(view.fill.fillColor == NSColor.white.cgColor)
    }
}

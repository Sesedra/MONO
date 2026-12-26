// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import Observation
import SwiftUI
import Testing
@testable import MonoIsland

// What must not wake what: the open Island is one large tree, and each thing
// that updates it for nothing costs milliseconds (docs/performance.md).

@MainActor
private final class Changes {
    private(set) var count = 0
    private let read: @MainActor () -> Void

    init(_ read: @escaping @MainActor () -> Void) {
        self.read = read
        arm()
    }

    private func arm() {
        withObservationTracking { read() } onChange: { [weak self] in
            Task { @MainActor in
                self?.count += 1
                self?.arm()
            }
        }
    }
}

/// A reference that counts the evaluations of the view that holds it.
@MainActor private final class Evaluations { var count = 0 }

private struct Counted: View {
    let evaluations: Evaluations
    @Environment(\.monoDensity) private var density

    var body: some View {
        evaluations.count += 1
        return Color.clear.accessibilityLabel(density.rawValue)
    }
}

@MainActor
private func window(_ content: some View, size: CGSize = CGSize(width: 200, height: 60)) -> NSWindow {
    let window = NSWindow(
        contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: size), styleMask: .borderless,
        backing: .buffered, defer: false
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: content)
    window.contentView?.layoutSubtreeIfNeeded()
    return window
}

@MainActor
private func descendants<V: NSView>(_ type: V.Type, of view: NSView?) -> [V] {
    guard let view else { return [] }
    return (view as? V).map { [$0] } ?? view.subviews.flatMap { descendants(type, of: $0) }
}

@MainActor
@Suite struct IslandInvalidationTests {
    @Test("a setting that changes no widget does not wake the board")
    func unchangedWidgets() async {
        let rig = IslandRig(builtIns: false)
        let probe = ProbeWidget("one")
        rig.registry.register(probe)
        rig.controller.start()
        let model = rig.controller.model
        let changes = Changes { _ = model.widgets }

        rig.settings.activityDuration += 1
        #expect(await eventually { rig.controller.configuration.activityDuration == rig.settings.configuration.activityDuration })
        probe.compactPresence = .prominent
        #expect(await eventually { model.idleMark != nil })
        await settle()
        #expect(changes.count == 0)

        rig.settings.setWidget(probe.id, enabled: false)
        #expect(await eventually { model.widgets.isEmpty })
        #expect(await eventually { changes.count == 1 })
        rig.controller.stop()
    }

    @Observable @MainActor
    final class Shown { var detail: IslandWidgetID? }

    private struct Board: View {
        let widgets: [ProbeWidget]
        let pager: IslandPager?
        @Bindable var shown: Shown
        var body: some View {
            IslandWidgetBoard(widgets: widgets, density: .regular, width: 400, isPinned: false, pager: pager, detail: $shown.detail)
        }
    }

    @Test("closing a detail lays the rows out one per frame, like an opening", arguments: [false, true])
    func detailCloses(inPages: Bool) async throws {
        let widgets = (0..<16).map { ProbeWidget("\($0)", span: .full) }
        widgets[0].hasDetail = true
        let shown = Shown()
        let pager = inPages ? IslandPager() : nil
        pager?.count = 4
        let window = window(Board(widgets: widgets, pager: pager, shown: shown), size: CGSize(width: 400, height: 1_000))
        defer { window.close() }
        func drawn() -> Int { widgets.count { $0.expandedViews > 0 } }
        #expect(await eventually { drawn() == widgets.count })
        if let pager {
            // Come back to where one was.
            pager.settle(on: 1)
            await settle()
        }
        shown.detail = widgets[0].id
        await settle()
        window.contentView?.layoutSubtreeIfNeeded()
        // Until the board has gone: turned back on its way out, it is the same one.
        try await Task.sleep(for: .milliseconds(900))
        for widget in widgets { widget.expandedViews = 0 }

        shown.detail = nil
        for _ in 0..<50 where drawn() == 0 {
            window.contentView?.layoutSubtreeIfNeeded()
            await Task.yield()
        }
        #expect((1...4).contains(drawn()), "\(drawn()) rows at once")
        let first = widgets.firstIndex { $0.expandedViews > 0 }
        if inPages { #expect(first != 0, "the page on screen first") } else { #expect(first == 0) }
        #expect(await eventually { drawn() == widgets.count })
    }

    @Test("a tile is the same while its widget, its place and its height are")
    func equalTiles() {
        let widget = ProbeWidget("one")
        func tile(_ widget: ProbeWidget, width: CGFloat = 100, height: CGFloat = 54) -> IslandWidgetTile {
            IslandWidgetTile(
                widget: widget, context: IslandWidgetContext(density: .regular, width: width), height: height, onShowDetail: {}
            )
        }
        #expect(tile(widget) == tile(widget))
        #expect(tile(widget) != tile(widget, width: 90))
        #expect(tile(widget) != tile(widget, height: 60))
        #expect(tile(widget) != tile(ProbeWidget("one")))
    }
}

@MainActor
@Suite struct IslandPageStripTests {
    /// Stands for the Island: told that the pointer left, it closes.
    private final class Surroundings: NSHostingView<AnyView> {
        var heard = 0
        override func mouseEntered(with event: NSEvent) { heard += 1 }
        override func mouseExited(with event: NSEvent) { heard += 1 }
        override func mouseMoved(with event: NSEvent) { heard += 1 }
    }

    @Test("going from the pages to the dots does not tell the Island that the pointer left")
    func pointerNewsStaysInTheStrip() async throws {
        let around = Surroundings(rootView: AnyView(
            IslandPageStrip(pager: IslandPager(), stride: 100) { Color.clear }.frame(width: 100, height: 40)
        ))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 100, height: 40), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = around
        defer { window.close() }
        around.layoutSubtreeIfNeeded()
        let host = try #require(descendants(IslandPageStripView.self, of: around).first).host
        func crossing(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(NSEvent.enterExitEvent(
                with: type, location: CGPoint(x: 5, y: 5), modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, trackingNumber: 0, userData: nil
            ))
        }
        func move(at time: TimeInterval) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(
                with: .mouseMoved, location: CGPoint(x: 5, y: 5), modifierFlags: [], timestamp: time,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
            ))
        }
        host.mouseEntered(with: try crossing(.mouseEntered))
        host.mouseMoved(with: try move(at: 1))
        // Held back, then told later.
        host.mouseMoved(with: try move(at: 1.01))
        for _ in 0..<200 where host.forwardedMoves < 2 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(host.forwardedMoves == 2)
        host.mouseExited(with: try crossing(.mouseExited))
        #expect(around.heard == 0)
        // Clicks and swipes still go up.
        #expect(host.nextResponder != nil)
    }

    private func strip(_ pager: IslandPager, _ evaluations: Evaluations = Evaluations()) throws -> (NSWindow, IslandPageStripView) {
        let window = window(
            IslandPageStrip(pager: pager, stride: 200) { Counted(evaluations: evaluations) }
                .monoDensity(.compact)
        )
        return (window, try #require(descendants(IslandPageStripView.self, of: window.contentView).first))
    }

    @Test("a page turn puts the strip in place at once; only the picture travels")
    func turn() throws {
        let pager = IslandPager()
        pager.count = 2
        let (window, view) = try strip(pager)
        defer { window.close() }
        #expect(view.host.frame == CGRect(x: 0, y: 0, width: 400, height: 60))
        pager.settle(on: 1)
        #expect(view.host.frame.minX == -200)
        let layer = try #require(view.host.layer)
        let slides = (layer.animationKeys() ?? []).compactMap { layer.animation(forKey: $0) as? CABasicAnimation }
        #expect(slides.count == 1)
        #expect(slides.first?.isAdditive == true)
        #expect(slides.first?.fromValue as? CGFloat == 200)
        #expect(slides.first?.toValue as? CGFloat == 0)
        #expect((slides.first?.duration ?? 9) < 1, "a slide ends: nothing loops")
        // Turned back on its way: added to the first, so nothing jumps.
        pager.settle(on: 0)
        #expect(view.host.frame.minX == 0)
        #expect(layer.animationKeys()?.count == 2)
    }

    @Test("with reduced motion the slide is the token's short ease")
    func reducedMotion() throws {
        let pager = IslandPager()
        pager.count = 2
        let (window, view) = try strip(pager)
        defer { window.close() }
        view.reduceMotion = true
        pager.settle(on: 1)
        let slide = try #require(view.host.layer.flatMap { layer in layer.animationKeys()?.first.flatMap { layer.animation(forKey: $0) } })
        #expect(!(slide is CASpringAnimation))
        #expect(slide.duration == MonoMotion.layout.reducedDuration)
    }

    @Test("a swipe moves the strip without evaluating a view")
    func swipe() async throws {
        let pager = IslandPager()
        pager.count = 2
        let evaluations = Evaluations()
        let (window, view) = try strip(pager, evaluations)
        defer { window.close() }
        await settle()
        let before = evaluations.count
        #expect(before > 0)
        for step in 1...30 {
            pager.pull(by: CGFloat(-step))
            #expect(view.host.frame.minX == CGFloat(-step))
        }
        #expect(view.host.layer?.animationKeys()?.isEmpty != false, "it follows the fingers, it does not chase them")
        await settle()
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(evaluations.count == before)
    }

    @Test("the surroundings hold inside the strip")
    func environment() throws {
        let pager = IslandPager()
        var seen: MonoDensity?
        struct Reader: View {
            let report: (MonoDensity) -> Void
            @Environment(\.monoDensity) private var density
            var body: some View {
                report(density)
                return Color.clear
            }
        }
        let window = window(IslandPageStrip(pager: pager, stride: 200) { Reader { seen = $0 } }.monoDensity(.compact))
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(seen == .compact)
    }

    @Test("a first click reaches a control in the strip, and only on the page on screen")
    func click() async throws {
        let pager = IslandPager()
        pager.count = 2
        var clicks: [Int] = []
        let window = window(
            IslandPageStrip(pager: pager, stride: 200) {
                HStack(spacing: 0) {
                    ForEach(0..<2) { page in
                        Button { clicks.append(page) } label: { Color.white.contentShape(Rectangle()) }
                            .buttonStyle(.plain)
                            .frame(width: 200, height: 60)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(width: 200, height: 60)
        )
        defer { window.close() }
        window.orderFrontRegardless()
        await settle()
        #expect(!window.isKeyWindow)
        func click(at point: CGPoint) throws {
            let hit = try #require(window.contentView?.hitTest(point))
            #expect(hit.acceptsFirstMouse(for: nil))
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
                ))
                window.sendEvent(event)
            }
        }
        try click(at: CGPoint(x: 100, y: 30))
        #expect(await eventually(timeout: .seconds(2)) { clicks == [0] })
        pager.settle(on: 1)
        try click(at: CGPoint(x: 100, y: 30))
        #expect(await eventually(timeout: .seconds(2)) { clicks == [0, 1] })
    }
}

@MainActor
@Suite struct IslandPageDotTests {
    @Test("a dot starts its journey where it was: in the row, in width and in shade")
    func journey() {
        let window = window(Color.clear)
        defer { window.close() }
        let motion = MonoLayerMotion(.layout, reduceMotion: false)
        let light = CGColor(gray: 1, alpha: 1), dark = CGColor(gray: 0.4, alpha: 1)
        let (first, second) = (IslandPageDotView(), IslandPageDotView())
        for dot in [first, second] { window.contentView?.addSubview(dot) }
        first.show(index: 0, page: 0, color: light, motion: motion)
        second.show(index: 1, page: 0, color: dark, motion: motion)
        #expect(first.dot.animationKeys() == nil, "a first drawing is simply there")

        first.show(index: 0, page: 1, color: dark, motion: motion)
        second.show(index: 1, page: 1, color: light, motion: motion)
        func distances(_ view: IslandPageDotView) -> [String: CGFloat] {
            var found: [String: CGFloat] = [:]
            for key in view.dot.animationKeys() ?? [] {
                guard let animation = view.dot.animation(forKey: key) as? CABasicAnimation, animation.isAdditive else { continue }
                found[animation.keyPath ?? ""] = animation.fromValue as? CGFloat
            }
            return found
        }
        #expect(first.dot.bounds.width == 6 && second.dot.bounds.width == 16)
        #expect(distances(first) == ["bounds.size.width": 10])
        #expect(distances(second) == ["bounds.size.width": -10, "position.x": 10])
        #expect(second.dot.animation(forKey: "mono.shade") != nil)
    }
}

@MainActor
@Suite struct IslandSessionTests {
    @Test("behind another user's session an open Island reads nothing, and comes back at rest")
    func away() async {
        let rig = IslandRig()
        rig.controller.start()
        rig.controller.open()
        #expect(rig.systemWidget?.isSampling == true)
        rig.controller.sessionDidResign()
        #expect(rig.systemWidget?.isSampling == false)
        #expect(!rig.controller.showsWidgets && !rig.controller.isActivityPresenter)
        #expect(rig.controller.activeTimerCount == 0)
        // The Mac sleeps and wakes meanwhile: still nobody here.
        rig.controller.systemWillSleep()
        rig.controller.systemDidWake()
        #expect(!rig.controller.isActivityPresenter)
        rig.controller.open()
        #expect(rig.systemWidget?.isSampling == false)
        rig.controller.sessionDidReturn()
        #expect(rig.controller.isActivityPresenter)
        rig.controller.stop()
    }

    @Test("the menu bar panel left open is quiet too, and reads again on return")
    func menuBar() {
        let rig = IslandRig()
        rig.controller.start()
        rig.controller.setMenuBarContentVisible(true)
        #expect(rig.systemWidget?.isSampling == true)
        rig.controller.sessionDidResign()
        #expect(rig.systemWidget?.isSampling == false)
        rig.controller.sessionDidReturn()
        #expect(rig.systemWidget?.isSampling == true)
        rig.controller.stop()
    }
}

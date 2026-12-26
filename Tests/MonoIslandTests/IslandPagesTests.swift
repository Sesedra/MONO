// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import Testing
@testable import MonoIsland

@MainActor
@Suite("Island: pages")
struct IslandPagesTests {
    private func rows(_ heights: [CGFloat]) -> [[IslandComposer.Item]] {
        heights.enumerated().map {
            [IslandComposer.Item(id: IslandWidgetID(rawValue: "r\($0.offset)"), span: .full, height: $0.element)]
        }
    }

    private func shape(_ heights: [CGFloat], limit: CGFloat) -> [Int] {
        IslandComposer.pages(of: rows(heights), spacing: 10, limit: limit).map(\.count)
    }

    @Test("what fits stays on one page; what does not is shared out evenly, in as few pages as possible")
    func composition() {
        #expect(shape([], limit: 320) == [0])
        #expect(shape([100, 100, 100], limit: 320) == [3])
        #expect(shape([100, 100, 100, 100], limit: 320) == [2, 2])
        #expect(shape([100, 100, 100, 100, 100], limit: 320) == [3, 2])
        #expect(shape([100, 100, 100, 100, 100, 100, 100], limit: 320) == [3, 3, 1])
        // Taller than a page: alone on its own.
        #expect(shape([50, 500, 50], limit: 320) == [1, 1, 1])
        #expect(shape([500], limit: 320) == [1])
    }

    @Test("no row is lost, repeated or moved, and no page is taller than the limit (500 generated boards)")
    func compositionHolds() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<500 {
            let heights = (0..<Int.random(in: 1...14, using: &random)).map { _ in CGFloat(Int.random(in: 40...160, using: &random)) }
            let all = rows(heights)
            let pages = IslandComposer.pages(of: all, spacing: 8, limit: 320)
            #expect(pages.flatMap { $0 } == all, "\(heights)")
            #expect(pages.allSatisfy { !$0.isEmpty && IslandComposer.height(of: $0, spacing: 8) <= 320 }, "\(heights)")
        }
    }

    // MARK: Swipes

    private struct Hand {
        var scroll = IslandPageScroll()
        var time: TimeInterval = 100

        mutating func send(_ phase: IslandPageScroll.Phase, _ x: CGFloat = 0, _ y: CGFloat = 0, after: TimeInterval = 0.016, page: Int = 0, count: Int = 3) -> IslandPageScroll.Outcome {
            time += after
            return scroll.handle(.init(phase: phase, deltaX: x, deltaY: y, time: time), page: page, count: count, stride: 460)
        }
    }

    @Test("a slow swipe past the threshold turns one page; short of it, the page comes back")
    func slowSwipe() {
        var hand = Hand()
        #expect(hand.send(.began, -2) == .ignored)
        #expect(hand.send(.changed, -100, after: 0.5) == .dragged(-102))
        #expect(hand.send(.changed, -60, after: 0.5) == .dragged(-162))
        #expect(hand.send(.ended, after: 0.3) == .settled(1))

        _ = hand.send(.began, -2)
        _ = hand.send(.changed, -60, after: 0.5)
        #expect(hand.send(.ended, after: 0.3) == .settled(0))
    }

    @Test("a short flick turns the page, either way; what the system adds afterwards turns nothing more")
    func flick() {
        var hand = Hand()
        _ = hand.send(.began, -10)
        _ = hand.send(.changed, -20)
        #expect(hand.send(.ended) == .settled(1))
        #expect(hand.send(.momentum, -80, page: 1) == .ignored)
        _ = hand.send(.began, 10, page: 1)
        _ = hand.send(.changed, 20, page: 1)
        #expect(hand.send(.ended, page: 1) == .settled(0))
    }

    @Test("at either end the strip resists and comes back")
    func edges() {
        var hand = Hand()
        _ = hand.send(.began, 10)
        #expect(hand.send(.changed, 190) == .dragged(40))
        #expect(hand.send(.ended) == .settled(0))
        _ = hand.send(.began, -10, page: 2)
        #expect(hand.send(.changed, -190, page: 2) == .dragged(-40))
        #expect(hand.send(.ended, page: 2) == .settled(2))
    }

    @Test("a vertical swipe is left alone to its end; an interrupted one goes back; one page never moves")
    func otherSwipes() {
        var hand = Hand()
        #expect(hand.send(.began, 1, 10) == .ignored)
        #expect(hand.send(.changed, -200, 0) == .ignored)
        #expect(hand.send(.ended) == .ignored)
        _ = hand.send(.began, -200)
        #expect(hand.send(.cancelled) == .settled(0))
        #expect(hand.send(.began, -200, count: 1) == .ignored)
        #expect(hand.send(.wheel, 0, -3, count: 1) == .ignored)
    }

    @Test("a wheel turns one page per notch, whatever its axis, and stops at the ends")
    func wheel() {
        var hand = Hand()
        #expect(hand.send(.wheel, 0, -1) == .settled(1))
        #expect(hand.send(.wheel, 0, -4, page: 1) == .ignored)
        #expect(hand.send(.wheel, -1, 0, after: 0.4, page: 1) == .settled(2))
        #expect(hand.send(.wheel, 0, -1, after: 0.4, page: 2) == .ignored)
        #expect(hand.send(.wheel, 0, 1, after: 0.4, page: 2) == .settled(1))
    }

    // MARK: The running Island

    /// Five full rows: 3 + 2 at the regular density.
    private func rig(_ configure: (IslandSettings) -> Void = { _ in }) -> (IslandRig, [ProbeWidget]) {
        let rig = IslandRig(builtIns: false, configure: configure)
        let probes = (0..<5).map { index -> ProbeWidget in
            let probe = ProbeWidget("p\(index)", priority: 10 - index, span: .full)
            probe.height = 98
            probe.hasDetail = index == 0
            rig.registry.register(probe)
            return probe
        }
        rig.controller.start()
        return (rig, probes)
    }

    @Test("only the widgets of the page on screen read their sources; closing stops them all and goes back to the first page")
    func visibility() {
        let (rig, probes) = rig()
        rig.controller.toggleExpanded()
        let model = rig.controller.model
        #expect(model.pager.count == 2)
        #expect(probes.map(\.isVisible) == [true, true, true, false, false])
        let size = model.surfaceSize

        model.pager.onSelect?(1)
        #expect(model.pager.page == 1)
        #expect(probes.map(\.isVisible) == [false, false, false, true, true])
        #expect(model.surfaceSize == size)

        rig.controller.showPage(9)
        #expect(model.pager.page == 1)

        rig.controller.dismiss()
        rig.controller.restore()
        #expect(probes.allSatisfy { !$0.isVisible })
        rig.controller.toggleExpanded()
        #expect(model.pager.page == 0)
        #expect(probes.map(\.isVisible) == [true, true, true, false, false])
        rig.controller.stop()
        #expect(probes.allSatisfy { !$0.isVisible && !$0.isStarted })
    }

    @Test("pages make the Island shorter; switched off, it is one column with every widget awake")
    func setting() async {
        let (rig, probes) = rig()
        rig.controller.toggleExpanded()
        let short = rig.controller.model.surfaceSize.height
        rig.controller.showPage(1)
        rig.settings.splitsIntoPages = false
        #expect(await eventually { rig.controller.model.pager.count == 1 })
        #expect(rig.controller.model.pager.page == 0)
        #expect(rig.controller.model.surfaceSize.height > short)
        #expect(probes.allSatisfy { $0.isVisible })
        #expect(!IslandSettings(store: rig.preferences).splitsIntoPages)
        rig.controller.stop()
    }

    @Test("a widget that unfolds stays on its page, under the pointer; only that page is taller")
    func unfolding() async {
        let (rig, probes) = rig()
        rig.controller.toggleExpanded()
        let model = rig.controller.model
        let folded = model.surfaceSize.height
        probes[1].unfoldedHeight = 148
        #expect(await eventually { model.surfaceSize.height == folded + 148 })
        // Less of it (no words after all): the Island follows.
        probes[1].unfoldedHeight = 40
        #expect(await eventually { model.surfaceSize.height == folded + 40 })
        probes[1].unfoldedHeight = 148
        #expect(await eventually { model.surfaceSize.height == folded + 148 })
        #expect(model.pager.count == 2 && model.pager.page == 0)
        #expect(probes.map(\.isVisible) == [true, true, true, false, false])
        // The other page has no hole at its foot.
        rig.controller.showPage(1)
        #expect(model.surfaceSize.height == folded)
        rig.controller.showPage(0)
        #expect(model.surfaceSize.height == folded + 148)
        probes[1].unfoldedHeight = 0
        #expect(await eventually { model.surfaceSize.height == folded })
        rig.controller.stop()
    }

    @Test("switching widgets off until one page is left brings the user back to it")
    func fewerWidgets() async {
        let (rig, probes) = rig()
        rig.controller.toggleExpanded()
        rig.controller.showPage(1)
        for index in 2...4 { rig.settings.setWidget(probes[index].id, enabled: false) }
        #expect(await eventually { rig.controller.model.pager.count == 1 })
        #expect(rig.controller.model.pager.page == 0)
        #expect(probes.map(\.isVisible) == [true, true, false, false, false])
        rig.controller.stop()
    }

    @Test("a swipe does nothing over a detail or on a closed Island")
    func whenNotToSwipe() {
        let (rig, probes) = rig()
        func wheel(_ time: TimeInterval) -> Bool {
            rig.controller.pageDidScroll(.init(phase: .wheel, deltaX: 0, deltaY: -1, time: time))
        }
        #expect(!wheel(1))
        rig.controller.toggleExpanded()
        rig.controller.model.onSelectDetail?(probes[0].id)
        #expect(!wheel(2))
        rig.controller.model.onSelectDetail?(nil)
        #expect(wheel(3))
        #expect(rig.controller.model.pager.page == 1)
        rig.controller.stop()
    }

    @Test("the page a swipe uncovers wakes as it arrives, and sleeps again if the swipe is given up")
    func wakingWhileSwiping() {
        let (rig, probes) = rig()
        rig.controller.toggleExpanded()
        func send(_ phase: IslandPageScroll.Phase, _ x: CGFloat, _ time: TimeInterval) {
            _ = rig.controller.pageDidScroll(.init(phase: phase, deltaX: x, deltaY: 0, time: time))
        }
        send(.began, -20, 1)
        #expect(probes.allSatisfy { $0.isVisible })
        #expect(rig.controller.model.pager.drag == -20)
        send(.cancelled, 0, 2)
        #expect(probes.map(\.isVisible) == [true, true, true, false, false])
        #expect(rig.controller.model.pager.drag == 0)
        send(.began, -200, 3)
        send(.ended, 0, 4)
        #expect(probes.map(\.isVisible) == [false, false, false, true, true])
        // Closing in the middle of a swipe leaves nothing displaced.
        send(.began, 50, 5)
        rig.controller.close()
        #expect(rig.controller.model.pager.drag == 0)
        rig.controller.stop()
    }

    @Test("the menu bar panel shows every widget: all of them are awake there")
    func menuBar() {
        let (rig, probes) = rig()
        rig.controller.setMenuBarContentVisible(true)
        #expect(probes.allSatisfy { $0.isVisible })
        rig.controller.setMenuBarContentVisible(false)
        #expect(probes.allSatisfy { !$0.isVisible })
        rig.controller.stop()
    }

    @Test("the Island's view passes real wheel events on")
    func hostedEvents() throws {
        let host = IslandHostingView(rootView: IslandRootView(model: IslandModel()))
        var received: [IslandPageScroll.Input] = []
        host.onScroll = {
            received.append(IslandPageScroll.Input($0))
            return true
        }
        let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: -1, wheel2: 0, wheel3: 0))
        host.scrollWheel(with: try #require(NSEvent(cgEvent: event)))
        #expect(received.count == 1)
        #expect(received.first?.phase == .wheel)
        #expect((received.first?.deltaY ?? 0) < 0)
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import MonoCore
import SwiftUI
import Testing
@testable import MonoIsland

/// Independent review of 2026-12-24 (pages and Smart Idle). The numbers are
/// those of its findings; every one failed before its correction.
@MainActor
@Suite("Island: stabilisation review")
struct IslandStabilisationQATests {
    /// Five full rows: 3 + 2 at the regular density.
    private func pagedRig() -> (IslandRig, [ProbeWidget]) {
        let rig = IslandRig(builtIns: false)
        let probes = (0..<5).map { index -> ProbeWidget in
            let probe = ProbeWidget("p\(index)", priority: 10 - index, span: .full)
            probe.height = 98
            probe.hasDetail = index == 0
            rig.registry.register(probe)
            return probe
        }
        rig.controller.start()
        rig.controller.toggleExpanded()
        return (rig, probes)
    }

    private func swipe(_ rig: IslandRig, _ phase: IslandPageScroll.Phase, _ x: CGFloat, at time: TimeInterval) {
        _ = rig.controller.pageDidScroll(.init(phase: phase, deltaX: x, deltaY: 0, time: time))
    }

    @Test("SQ-2: without a housing, the resting edge leaves the top of a known title free")
    func edgeOverATitle() throws {
        var screen = Screens.notchless
        screen.menuBar = .items(minX: 1200)
        // A title as high as the menu bar, under the middle of the display:
        // what an application with some 700 points of menus puts there.
        let title = CGRect(x: 690, y: 876, width: 60, height: 24)
        screen.menus = [CGRect(x: 10, y: 876, width: 680, height: 24), title]
        let placement = try #require(IslandLayout.placement(screens: [screen], mode: .auto))
        #expect(!placement.hasRoomBeside)
        let size = IslandLayout.size(for: .compact, resting: .compact, placement: placement, idle: .edge)
        let surface = IslandLayout.frame(for: size, placement: placement)
        #expect(placement.presence == .onDemand || !surface.intersects(title))
    }

    @Test("SQ-2: a pointer thrown at that title does not open the Island over the menus")
    func pointerOnTheTitle() async {
        var screen = Screens.notchless
        screen.menuBar = .items(minX: 1200)
        let rig = IslandRig(screens: [screen], builtIns: false)
        rig.menus.frames = [CGRect(x: 10, y: 876, width: 740, height: 24)]
        rig.controller.start()
        rig.controller.send(.pointerEntered)
        // Until the hover delay has run out, however busy this Mac is.
        #expect(await eventually { rig.controller.activeTimerCount == 0 })
        #expect(!rig.controller.state.isOpen)
        rig.controller.stop()
    }

    @Test("SQ-4: the widget whose detail is on screen stays awake when it moves to another page")
    func detailMovedToAnotherPage() async {
        let (rig, probes) = pagedRig()
        let model = rig.controller.model
        model.onSelectDetail?(probes[0].id)
        #expect(model.detailWidgetID == probes[0].id && probes[0].isVisible)
        // The user drags it to the end of the list in MONO Control.
        rig.settings.widgetOrder = [1, 2, 3, 4, 0].map { probes[$0].id }
        #expect(await eventually { model.widgets.last?.id == probes[0].id })
        await settle()
        #expect(model.detailWidgetID == probes[0].id)
        #expect(probes[0].isVisible)
        rig.controller.stop()
    }

    @Test("SQ-5: a swipe interrupted by an overlay leaves the pages in place")
    func overlayDuringASwipe() {
        let (rig, probes) = pagedRig()
        swipe(rig, .began, -100, at: 1)
        #expect(rig.controller.model.pager.drag == -100)
        rig.controller.present(IslandOverlay(height: 100) { EmptyView() })
        swipe(rig, .ended, 0, at: 2)
        rig.controller.present(nil)
        #expect(rig.controller.model.pager.drag == 0)
        #expect(probes.map(\.isVisible) == [true, true, true, false, false])
        rig.controller.stop()
    }

    @Test("SQ-5: a swipe interrupted by the end of the second page leaves nothing displaced when it returns")
    func pageLostDuringASwipe() async {
        let (rig, probes) = pagedRig()
        let model = rig.controller.model
        swipe(rig, .began, -100, at: 1)
        for index in 2...4 { rig.settings.setWidget(probes[index].id, enabled: false) }
        #expect(await eventually { model.pager.count == 1 })
        swipe(rig, .ended, 0, at: 2)
        for index in 2...4 { rig.settings.setWidget(probes[index].id, enabled: true) }
        #expect(await eventually { model.pager.count == 2 })
        #expect(model.pager.drag == 0)
        rig.controller.stop()
    }

    @Test("SQ-6: a change of display reads the menus again")
    func displayChange() {
        let rig = IslandRig(screens: [Screens.notched], builtIns: false)
        rig.controller.start()
        let before = rig.menus.refreshes
        rig.display.screens = [Screens.notchedSecondary, Screens.external(primary: true)]
        // What the notification of the system calls, and nothing else.
        rig.controller.displaysDidChange()
        #expect(rig.menus.refreshes > before)
        rig.controller.stop()
    }

    /// Prominent, and with nothing to draw.
    @MainActor
    private final class Markless: IslandWidget {
        let id = IslandWidgetID(rawValue: "markless")
        let priority = 100
        let title = "Markless"
        let symbolName = "circle"
        let availability = IslandWidgetAvailability.available
        let compactPresence = IslandCompactPresence.prominent
        func expandedHeight(for density: IslandDensity) -> CGFloat { 54 }
        func makeExpandedView(context: IslandWidgetContext) -> AnyView { AnyView(EmptyView()) }
        func start() {}
        func setVisible(_ visible: Bool) {}
        func stop() {}
    }

    @Test("SQ-7: a widget without a mark does not hide the mark of another")
    func marklessWidget() {
        let rig = IslandRig(builtIns: false)
        rig.registry.register(Markless())
        rig.registry.register(ProbeWidget("charging", compact: .standard))
        rig.controller.start()
        #expect(rig.controller.model.idleMark?.label == "charging")
        rig.controller.stop()
    }

    // MARK: Checked, and right

    @Test("every value an earlier build stored is still read")
    func storedValues() {
        for resting in ["compact", "minimal"] {
            for behavior in ["automatic", "compact", "quiet", "onDemand", "off"] {
                let store = InMemoryPreferences()
                let old = IslandSettings(store: store)
                old.restingStyle = IslandRestingStyle(rawValue: resting)!
                old.setBehavior(IslandDisplayBehavior(rawValue: behavior)!, on: .housing)
                let read = IslandSettings(store: store)
                #expect(read.restingStyle.rawValue == resting)
                #expect(read.behavior(on: .housing).rawValue == behavior)
                #expect(read.splitsIntoPages, "a key that build never wrote")
            }
        }
    }

    @Test("stopping in the middle of a swipe leaves nothing awake, displaced or listening")
    func stopDuringASwipe() {
        let (rig, probes) = pagedRig()
        swipe(rig, .began, -100, at: 1)
        rig.controller.stop()
        #expect(rig.controller.model.pager.drag == 0 && rig.controller.model.pager.page == 0)
        #expect(probes.allSatisfy { !$0.isVisible && !$0.isStarted })
        #expect(!rig.menus.isStarted)
        #expect(rig.controller.model.pager.onSelect == nil)
        #expect(rig.controller.activeTimerCount == 0 && rig.controller.observationCount == 0)
    }

    @Test("full screen and a hidden menu bar: nothing beside a housing, nothing at rest without one")
    func hiddenMenuBar() throws {
        var notched = Screens.notched
        notched.menuBar = .hidden
        notched.menus = [CGRect(x: 10, y: 955, width: 100, height: 22)]
        let housing = try #require(IslandLayout.placement(screens: [notched], mode: .auto))
        #expect(!housing.hasRoomBeside && housing.restingStyle == .minimal)
        let bare = try #require(IslandLayout.placement(screens: [Screens.notchlessMenuBarHidden], mode: .auto))
        #expect(!bare.hasRoomBeside && bare.presence == .onDemand)
    }
}

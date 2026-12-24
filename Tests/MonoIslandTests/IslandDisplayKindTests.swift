// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import MonoCore
import Testing
@testable import MonoIsland

/// The displays MONO may meet. Values are geometry, never a Mac model; the
/// first is what a MacBook Pro 14-inch really reported on 2026-12-23.
private enum Attached {
    static func housing(
        width: CGFloat = 1512, height: CGFloat = 982, notch: CGFloat = 185, top: CGFloat = 32,
        active: Bool = true, menuBar: MenuBarReading = .items(minX: 1116)
    ) -> ScreenDescriptor {
        let side = (width - notch) / 2
        return ScreenDescriptor(
            id: 1, frame: CGRect(x: 0, y: 0, width: width, height: height),
            visibleFrame: CGRect(x: 0, y: 73, width: width, height: height - 73 - top - 1),
            safeAreaTop: top, auxiliaryTopLeftWidth: side, auxiliaryTopRightWidth: side,
            isBuiltIn: true, isPrimary: true, uuid: "A", isActive: active, menuBar: menuBar
        )
    }

    static func builtIn(menuBar: MenuBarReading = .items(minX: 1100)) -> ScreenDescriptor {
        ScreenDescriptor(
            id: 2, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 70, width: 1440, height: 806),
            isBuiltIn: true, isPrimary: true, uuid: "B", isActive: true, menuBar: menuBar
        )
    }

    static func external(
        width: CGFloat = 1920, x: CGFloat = 1512, primary: Bool = false, active: Bool = false,
        menuBar: MenuBarReading = .unknown
    ) -> ScreenDescriptor {
        ScreenDescriptor(
            id: 3, frame: CGRect(x: x, y: 0, width: width, height: 1080),
            visibleFrame: CGRect(x: x, y: 0, width: width, height: 1055), backingScale: 1,
            isPrimary: primary, uuid: "C", isActive: active, menuBar: menuBar
        )
    }
}

@Suite struct IslandDisplayKindTests {
    @Test func theKindComesFromTheGeometry() {
        #expect(Attached.housing().kind == .housing)
        #expect(Attached.builtIn().kind == .builtIn)
        #expect(Attached.external().kind == .external)
    }

    /// Any housing: other sizes, other scaled resolutions, one not yet made.
    @Test(arguments: [(1512, 982, 185, 32), (1728, 1117, 185, 32), (1800, 1169, 220, 38), (1147, 745, 140, 25), (2000, 1300, 90, 20)] as [(CGFloat, CGFloat, CGFloat, CGFloat)])
    func everyHousingIsWrappedAndCentred(width: CGFloat, height: CGFloat, notch: CGFloat, top: CGFloat) throws {
        let screen = Attached.housing(width: width, height: height, notch: notch, top: top, menuBar: .unknown)
        let placement = try #require(IslandLayout.placement(screens: [screen], mode: .auto))
        #expect(placement.mode == .notch)
        let size = IslandLayout.size(for: .compact, resting: .compact, placement: placement)
        let frame = IslandLayout.frame(for: size, placement: placement)
        #expect(abs(frame.midX - placement.anchor.midX) <= 0.5)
        #expect(frame.height == top)
        let sides = IslandLayout.sideFrames(for: size, placement: placement)
        #expect(sides.leading.maxX <= placement.anchor.minX && sides.trailing.minX >= placement.anchor.maxX)
    }

    @Test func statusItemsInTheWayMakeTheIslandStepBack() throws {
        let clear = try #require(IslandLayout.placement(screens: [Attached.housing()], mode: .auto))
        #expect(clear.restingStyle == nil)
        let crowded = Attached.housing(menuBar: .items(minX: 900))
        #expect(IslandLayout.placement(screens: [crowded], mode: .auto)?.restingStyle == .minimal)
        // The user's word wins over the guess.
        #expect(IslandLayout.placement(screens: [crowded], mode: .auto, behaviors: [.housing: .compact])?.restingStyle == .compact)
    }

    /// Measured: the frames of the display do not change in full screen.
    @Test func fullScreenIsSeenThroughTheStatusItems() throws {
        let notched = Attached.housing(menuBar: .hidden)
        #expect(notched.isMenuBarHidden)
        let placement = try #require(IslandLayout.placement(screens: [notched], mode: .auto))
        #expect(placement.presence == .resting && placement.restingStyle == .minimal)
        let floating = try #require(IslandLayout.placement(screens: [Attached.builtIn(menuBar: .hidden)], mode: .auto))
        #expect(floating.presence == .onDemand)
    }

    @Test func eachKindHasItsOwnBehaviour() throws {
        let screens = [Attached.housing(), Attached.external()]
        #expect(IslandLayout.placement(screens: screens, mode: .auto)?.screenID == 1)
        #expect(IslandLayout.placement(screens: screens, mode: .auto, behaviors: [.housing: .off])?.screenID == 3)
        #expect(IslandLayout.placement(screens: screens, mode: .auto, behaviors: [.housing: .onDemand])?.presence == .onDemand)
        #expect(IslandLayout.placement(screens: screens, mode: .auto, behaviors: [.housing: .off, .external: .off]) == nil)
        // Another mode is the same wish for every display.
        #expect(IslandLayout.placement(screens: screens, mode: .floating, behaviors: [.housing: .off])?.screenID == 1)
    }

    @Test func closedLidMovesToTheExternalDisplay() throws {
        let alone = Attached.external(x: 0, primary: true, active: true, menuBar: .items(minX: 1500))
        let placement = try #require(IslandLayout.placement(screens: [alone], mode: .auto))
        #expect(placement.mode == .floating && placement.presence == .resting)
        #expect(placement.anchor.midX == 960)
        #expect(IslandLayout.placement(screens: [alone], mode: .auto, behaviors: [.external: .onDemand])?.presence == .onDemand)
    }

    @Test func theIslandCanFollowTheDisplayInUse() {
        let working = [Attached.housing(active: false), Attached.external(active: true)]
        #expect(IslandLayout.placement(screens: working, mode: .auto, preference: .active)?.screenID == 3)
        #expect(IslandLayout.placement(screens: working, mode: .auto)?.screenID == 1)
        // Nothing active is reported: as automatic.
        let none = [Attached.housing(active: false), Attached.external()]
        #expect(IslandLayout.placement(screens: none, mode: .auto, preference: .active)?.screenID == 1)
    }

    @Test func ultrawideStaysCentred() throws {
        let wide = Attached.external(width: 3440, x: -3440, active: true)
        let placement = try #require(IslandLayout.placement(screens: [wide], mode: .auto))
        let frame = IslandLayout.frame(for: IslandLayout.size(for: .expanded, resting: .compact, placement: placement), placement: placement)
        #expect(frame.midX == -1720 && frame.maxY == 1080)
    }
}

@Suite struct MenuBarReadingTests {
    private let display = CGRect(x: 0, y: 0, width: 1512, height: 982)

    @Test func readsTheLeftmostItemOfThisDisplay() {
        let items = [CGRect(x: 1300, y: 0, width: 30, height: 33), CGRect(x: 1116, y: 0, width: 40, height: 33)]
        #expect(MenuBarReading.reading(items: items, displayFrame: display, primaryTop: 982) == .items(minX: 1116))
    }

    @Test func noItemAnywhereMeansHidden() {
        #expect(MenuBarReading.reading(items: [], displayFrame: display, primaryTop: 982) == .hidden)
        #expect(MenuBarReading.reading(items: nil, displayFrame: display, primaryTop: 982) == .unknown)
    }

    /// A system that never shows a status item is not in full screen for ever.
    @Test func noItemIsEvidenceOnlyWhereOneWasSeen() throws {
        var seen = false
        #expect(MenuBarReading.trusted([], hasSeenItems: &seen) == nil && !seen)
        let reading = MenuBarReading.reading(items: MenuBarReading.trusted([], hasSeenItems: &seen), displayFrame: display, primaryTop: 982)
        let placement = try #require(IslandLayout.placement(screens: [Attached.builtIn(menuBar: reading)], mode: .auto))
        #expect(placement.presence == .resting, "the Island is there")
        let item = CGRect(x: 1300, y: 0, width: 30, height: 33)
        #expect(MenuBarReading.trusted([item], hasSeenItems: &seen) == [item] && seen)
        #expect(MenuBarReading.trusted([], hasSeenItems: &seen) == [], "seen before, gone now: hidden")
        #expect(MenuBarReading.trusted(nil, hasSeenItems: &seen) == nil)
    }

    /// Items elsewhere prove nothing about this display.
    @Test func itemsOnAnotherDisplayAreNotEvidence() {
        let external = CGRect(x: 1512, y: 200, width: 1920, height: 1080)
        let top = 982 - external.maxY
        let there = [CGRect(x: 3000, y: top, width: 30, height: 24)]
        #expect(MenuBarReading.reading(items: there, displayFrame: display, primaryTop: 982) == .unknown)
        #expect(MenuBarReading.reading(items: there, displayFrame: external, primaryTop: 982) == .items(minX: 3000))
    }
}

@MainActor
@Suite struct IslandDisplaySettingsTests {
    @Test func behavioursAreKeptPerKind() {
        let store = InMemoryPreferences()
        let settings = IslandSettings(store: store)
        #expect(IslandDisplayKind.allCases.allSatisfy { settings.behavior(on: $0) == .automatic })
        settings.setBehavior(.quiet, on: .housing)
        settings.setBehavior(.off, on: .external)
        settings.screenPreference = .active
        let reloaded = IslandSettings(store: store)
        #expect(reloaded.behavior(on: .housing) == .quiet)
        #expect(reloaded.behavior(on: .builtIn) == .automatic)
        #expect(reloaded.behavior(on: .external) == .off)
        #expect(reloaded.screenPreference == .active)
    }
}

@Suite struct CalendarApproachTests {
    @Test func theLineCoversTheFourHoursBefore() {
        let start = Date(timeIntervalSince1970: 100_000)
        #expect(CalendarApproachLine.fraction(start: start, now: start) == 1)
        #expect(CalendarApproachLine.fraction(start: start, now: start.addingTimeInterval(60)) == 1)
        #expect(CalendarApproachLine.fraction(start: start, now: start.addingTimeInterval(-2 * 3600)) == 0.5)
        #expect(CalendarApproachLine.fraction(start: start, now: start.addingTimeInterval(-9 * 3600)) == 0)
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoCore
import Testing
@testable import MonoIsland

@MainActor
@Suite("Low battery warning")
struct IslandLowBatteryTests {
    func battery(_ level: Int, plugged: Bool = false) -> BatteryState {
        BatteryState(hasBattery: true, level: level, isCharging: plugged, isCharged: false, isPluggedIn: plugged)
    }

    @Test("crossing the threshold on battery raises one critical activity")
    func crossing() throws {
        let request = try #require(IslandController.lowBatteryActivity(from: battery(11), to: battery(10)))
        #expect(request.priority == .critical)
        #expect(request.kind == .power)
        #expect(request.tone == .critical)
        #expect(request.value == "10%")
    }

    @Test("it is raised once per crossing, not at every percent below")
    func oncePerCrossing() {
        #expect(IslandController.lowBatteryActivity(from: battery(10), to: battery(9)) == nil)
        #expect(IslandController.lowBatteryActivity(from: battery(5), to: battery(4)) == nil)
    }

    @Test("removing the charger below the threshold warns; plugged in or above it never does")
    func chargerAndLevels() {
        #expect(IslandController.lowBatteryActivity(from: battery(8, plugged: true), to: battery(8)) != nil)
        #expect(IslandController.lowBatteryActivity(from: battery(11), to: battery(10, plugged: true)) == nil)
        #expect(IslandController.lowBatteryActivity(from: battery(50), to: battery(49)) == nil)
        #expect(IslandController.lowBatteryActivity(from: .desktop, to: .desktop) == nil)
    }

    @Test("the warning passes silent mode and pre-empts an ordinary activity")
    func silentModeAndPriority() throws {
        let arbiter = ActivityArbiter()
        arbiter.attachPresenter()
        let warning = try #require(IslandController.lowBatteryActivity(from: battery(11), to: battery(10)))

        let copy = ActivityRequest(source: .clipboard, kind: .clipboard, priority: .low, symbolName: "doc", title: "Copied")
        arbiter.submit(copy)
        #expect(arbiter.submit(warning) == .presented(preempted: copy.id))

        arbiter.reset()
        arbiter.isSilenced = true
        #expect(arbiter.submit(copy) == .dropped(.silenced))
        #expect(arbiter.submit(warning) == .presented(preempted: nil))
    }
}

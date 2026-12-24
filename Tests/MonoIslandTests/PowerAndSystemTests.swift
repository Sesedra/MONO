// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import MonoIsland

@Suite("Battery detection")
struct BatteryStateTests {
    // Dictionaries in the shape IOKit returns from IOPSGetPowerSourceDescription.
    func source(
        current: Int = 42, max: Int = 100, charging: Bool = false, charged: Bool = false,
        state: String = "Battery Power", toEmpty: Int? = nil, toFull: Int? = nil, present: Bool = true
    ) -> [String: Any] {
        var dictionary: [String: Any] = [
            "Type": "InternalBattery",
            "Current Capacity": current,
            "Max Capacity": max,
            "Is Charging": charging,
            "Is Charged": charged,
            "Is Present": present,
            "Power Source State": state,
        ]
        if let toEmpty { dictionary["Time to Empty"] = toEmpty }
        if let toFull { dictionary["Time to Full Charge"] = toFull }
        return dictionary
    }

    @Test("discharging on battery")
    func discharging() {
        let state = BatteryState.parse(sources: [source(current: 42, toEmpty: 230)], adapter: nil, lowPowerMode: false)
        #expect(state.hasBattery)
        #expect(state.level == 42)
        #expect(!state.isPluggedIn)
        #expect(!state.isCharging)
        #expect(state.minutesRemaining == 230)
        #expect(state.minutesToFull == nil)
        #expect(!state.isLow)
    }

    @Test("charging from the adapter")
    func charging() {
        let state = BatteryState.parse(
            sources: [source(current: 61, charging: true, state: "AC Power", toEmpty: 0, toFull: 48)],
            adapter: ["Watts": 30], lowPowerMode: false
        )
        #expect(state.isPluggedIn)
        #expect(state.isCharging)
        #expect(state.level == 61)
        #expect(state.minutesToFull == 48)
        #expect(state.minutesRemaining == nil)
        #expect(state.adapterWatts == 30)
    }

    @Test("plugged in and full")
    func charged() {
        let state = BatteryState.parse(
            sources: [source(current: 100, charged: true, state: "AC Power")], adapter: nil, lowPowerMode: false
        )
        #expect(state.isCharged)
        #expect(state.isPluggedIn)
        #expect(!state.isCharging)
        #expect(state.minutesToFull == nil)
    }

    @Test("plugged in but not charging (charge limit, weak adapter)")
    func pluggedNotCharging() {
        let state = BatteryState.parse(
            sources: [source(current: 80, state: "AC Power")], adapter: nil, lowPowerMode: false
        )
        #expect(state.isPluggedIn)
        #expect(!state.isCharging)
        #expect(!state.isCharged)
    }

    @Test("the system's 'still calculating' estimate (-1) is not shown as a time")
    func estimateUnknown() {
        let state = BatteryState.parse(sources: [source(toEmpty: -1)], adapter: nil, lowPowerMode: false)
        #expect(state.minutesRemaining == nil)
        let chargingState = BatteryState.parse(
            sources: [source(charging: true, state: "AC Power", toFull: -1)], adapter: nil, lowPowerMode: false
        )
        #expect(chargingState.minutesToFull == nil)
    }

    @Test("level is computed against the maximum capacity and clamped")
    func levelMaths() {
        #expect(BatteryState.parse(sources: [source(current: 2600, max: 5200)], adapter: nil, lowPowerMode: false).level == 50)
        #expect(BatteryState.parse(sources: [source(current: 120, max: 100)], adapter: nil, lowPowerMode: false).level == 100)
        #expect(BatteryState.parse(sources: [source(current: 5, max: 0)], adapter: nil, lowPowerMode: false).level == nil)
    }

    @Test("low battery only counts when running on battery")
    func low() {
        #expect(BatteryState.parse(sources: [source(current: 15)], adapter: nil, lowPowerMode: false).isLow)
        #expect(!BatteryState.parse(sources: [source(current: 15, charging: true, state: "AC Power")], adapter: nil, lowPowerMode: false).isLow)
        #expect(!BatteryState.parse(sources: [source(current: 21)], adapter: nil, lowPowerMode: false).isLow)
    }

    @Test("a Mac without a battery is a desktop on mains power")
    func desktop() {
        let state = BatteryState.parse(sources: [], adapter: ["Watts": 140], lowPowerMode: false)
        #expect(!state.hasBattery)
        #expect(state.level == nil)
        #expect(state.isPluggedIn)
        #expect(state.adapterWatts == 140)

        let ups = BatteryState.parse(sources: [["Type": "UPS", "Current Capacity": 90, "Max Capacity": 100]], adapter: nil, lowPowerMode: false)
        #expect(!ups.hasBattery)
        let absent = BatteryState.parse(sources: [source(present: false)], adapter: nil, lowPowerMode: false)
        #expect(!absent.hasBattery)
    }

    @Test("Low Power Mode is carried through")
    func lowPowerMode() {
        #expect(BatteryState.parse(sources: [source()], adapter: nil, lowPowerMode: true).isLowPowerMode)
        #expect(BatteryState.parse(sources: [], adapter: nil, lowPowerMode: true).isLowPowerMode)
    }

    @Test("durations format as h:mm")
    func duration() {
        #expect(BatteryState.duration(230) == "3:50")
        #expect(BatteryState.duration(9) == "0:09")
        #expect(BatteryState.duration(60) == "1:00")
    }

    @MainActor
    @Test("the real power source answers with plausible values")
    func liveRead() {
        let state = SystemPowerSource().current
        if state.hasBattery {
            let level = state.level ?? -1
            #expect((0...100).contains(level))
            #expect(!(state.isCharging && !state.isPluggedIn))
        } else {
            #expect(state.isPluggedIn)
        }
    }
}

@Suite("System snapshot")
struct SystemSnapshotTests {
    @Test("CPU usage is the busy share between two readings")
    func usage() {
        let before = CPUTicks(user: 100, system: 50, idle: 800, nice: 0)
        let after = CPUTicks(user: 160, system: 70, idle: 1000, nice: 20)
        // busy = 60 + 20 + 20 = 100, idle = 200 → 1/3
        let usage = CPUTicks.usage(from: before, to: after)
        #expect(usage != nil)
        #expect(abs((usage ?? 0) - 1.0 / 3.0) < 0.0001)
    }

    @Test("no elapsed time or a counter going backwards yields no value rather than a wrong one")
    func degenerate() {
        let ticks = CPUTicks(user: 10, system: 10, idle: 10, nice: 0)
        #expect(CPUTicks.usage(from: ticks, to: ticks) == nil)
        #expect(CPUTicks.usage(from: ticks, to: CPUTicks(user: 5, system: 10, idle: 20, nice: 0)) == nil)
    }

    @MainActor
    @Test("the real sampler returns coherent numbers and needs two readings for CPU")
    func liveSample() async throws {
        let sampler = SystemSampler()
        let first = sampler.sample()
        #expect(first.cpuUsage == nil)
        #expect(first.memoryTotal == ProcessInfo.processInfo.physicalMemory)
        #expect(first.memoryUsed > 0 && first.memoryUsed <= first.memoryTotal)
        #expect((first.storageAvailable ?? 0) > 0)
        #expect((first.storageTotal ?? 0) >= (first.storageAvailable ?? 0))

        try await Task.sleep(for: .milliseconds(120))
        let second = sampler.sample()
        if let usage = second.cpuUsage { #expect((0...1).contains(usage)) }

        sampler.reset()
        #expect(sampler.sample().cpuUsage == nil)
    }
}

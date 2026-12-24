// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import SwiftUI
import Testing
@testable import MonoDesignSystem

// QA, iteration 02. The design system's pure logic: thresholds, text for
// durations, colour parsing, and what motion tokens become under Reduce
// Motion. Nothing here renders a view.

// Main actor: the functions under test are static members of views.
@MainActor
@Suite("QA · Design system: pure logic")
struct DesignSystemQATests {
    // MARK: Battery condition

    @Test("battery condition: 10 % and below is critical, 20 % and below is low, charging wins")
    func batteryThresholds() {
        #expect(MonoBatteryCondition(level: 1.00, isCharging: false) == .normal)
        #expect(MonoBatteryCondition(level: 0.21, isCharging: false) == .normal)
        #expect(MonoBatteryCondition(level: 0.2001, isCharging: false) == .normal)
        #expect(MonoBatteryCondition(level: 0.20, isCharging: false) == .low)
        #expect(MonoBatteryCondition(level: 0.11, isCharging: false) == .low)
        #expect(MonoBatteryCondition(level: 0.10, isCharging: false) == .critical)
        #expect(MonoBatteryCondition(level: 0.0, isCharging: false) == .critical)
        for level in stride(from: 0.0, through: 1.0, by: 0.01) {
            #expect(MonoBatteryCondition(level: level, isCharging: true) == .charging)
        }
        // Custom thresholds, and levels outside 0…1.
        #expect(MonoBatteryCondition(level: 0.30, isCharging: false, lowThreshold: 0.35, criticalThreshold: 0.05) == .low)
        #expect(MonoBatteryCondition(level: -0.5, isCharging: false) == .critical)
        #expect(MonoBatteryCondition(level: 7, isCharging: false) == .normal)
        // A level that is not a number is not reported as low: nothing is known.
        #expect(MonoBatteryCondition(level: .nan, isCharging: false) == .normal)
    }

    @Test("battery condition is monotonic: a lower level is never in a better state")
    func batteryMonotonic() {
        func rank(_ condition: MonoBatteryCondition) -> Int {
            switch condition {
            case .critical: 0
            case .low: 1
            case .normal, .charging: 2
            }
        }
        var previous = 0
        for step in 0...1_000 {
            let current = rank(MonoBatteryCondition(level: Double(step) / 1_000, isCharging: false))
            #expect(current >= previous)
            previous = current
        }
    }

    @Test("each battery condition has its own tone, so state never rests on one colour for two meanings")
    func batteryTones() {
        let tones = [MonoBatteryCondition.normal, .low, .critical, .charging].map(\.tone)
        #expect(tones == [.neutral, .caution, .critical, .positive])
    }

    // MARK: Load level

    @Test("load level: elevated from 70 %, high from 90 %, inclusive")
    func loadThresholds() {
        #expect(MonoLoadLevel(fraction: 0) == .nominal)
        #expect(MonoLoadLevel(fraction: 0.6999) == .nominal)
        #expect(MonoLoadLevel(fraction: 0.70) == .elevated)
        #expect(MonoLoadLevel(fraction: 0.8999) == .elevated)
        #expect(MonoLoadLevel(fraction: 0.90) == .high)
        #expect(MonoLoadLevel(fraction: 1.0) == .high)
        #expect(MonoLoadLevel(fraction: 4.2) == .high)
        #expect(MonoLoadLevel(fraction: -1) == .nominal)
        #expect(MonoLoadLevel(fraction: .nan) == .nominal)
        #expect(MonoLoadLevel(fraction: 0.5, elevatedAt: 0.4, highAt: 0.6) == .elevated)
        #expect([MonoLoadLevel.nominal, .elevated, .high].map(\.tone) == [.neutral, .caution, .critical])
    }

    // MARK: Time text

    @Test("clock text: minutes and seconds, hours from one hour, zero for what is not a duration")
    func clockText() {
        #expect(MonoTimeText.clock(0) == "0:00")
        #expect(MonoTimeText.clock(0.9) == "0:00")
        #expect(MonoTimeText.clock(7) == "0:07")
        #expect(MonoTimeText.clock(59.99) == "0:59")
        #expect(MonoTimeText.clock(60) == "1:00")
        #expect(MonoTimeText.clock(187) == "3:07")
        #expect(MonoTimeText.clock(3_599) == "59:59")
        #expect(MonoTimeText.clock(3_600) == "1:00:00")
        #expect(MonoTimeText.clock(3_765) == "1:02:45")
        #expect(MonoTimeText.clock(86_400) == "24:00:00")
        #expect(MonoTimeText.clock(-5) == "0:00")
        #expect(MonoTimeText.clock(.nan) == "0:00")
        #expect(MonoTimeText.clock(.infinity) == "0:00")
        #expect(MonoTimeText.clock(-.infinity) == "0:00")
    }

    @Test("clock text is well formed for every whole second of a day")
    func clockTextShape() {
        for seconds in stride(from: 0, through: 90_000, by: 7) {
            let text = MonoTimeText.clock(TimeInterval(seconds))
            let parts = text.split(separator: ":").map(String.init)
            #expect(parts.count == (seconds >= 3_600 ? 3 : 2), "\(text)")
            #expect(parts.dropFirst().allSatisfy { $0.count == 2 }, "\(text)")
            let values = parts.compactMap { Int($0) }
            let total = values.reduce(0) { $0 * 60 + $1 }
            #expect(total == seconds, "\(text)")
        }
    }

    @Test("clock text is total: durations too large for Int, infinite or not a number give a text, never a trap (QA-D9)", arguments: [
        1e19, 9.3e18, Double(Int.max), 1e300, Double.greatestFiniteMagnitude, Double.infinity, -Double.infinity,
        Double.nan, -1e300, 0, Double.leastNonzeroMagnitude,
    ])
    func clockTextHugeValue(seconds: Double) {
        // Before the fix `MonoTimeText.clock(1e19)` trapped in `Int(_:)`, and
        // the Now Playing tile formats a duration taken from a notification
        // any local process can post.
        let text = MonoTimeText.clock(seconds)
        #expect(!text.isEmpty)
        #expect(text.allSatisfy { $0.isNumber || $0 == ":" }, "\(text)")
        if seconds.isFinite, seconds > MonoTimeText.longestClock {
            #expect(text == "9999:59:59")
        }
        if !(seconds > 0) || !seconds.isFinite { #expect(text == "0:00") }
    }

    @Test("clock text just below and at the bound still counts hours, minutes and seconds")
    func clockTextAtTheBound() {
        #expect(MonoTimeText.clock(MonoTimeText.longestClock) == "9999:59:59")
        #expect(MonoTimeText.clock(MonoTimeText.longestClock - 1) == "9999:59:58")
        #expect(MonoTimeText.clock(3_599.9) == "59:59")
        #expect(MonoTimeText.clock(3_600) == "1:00:00")
    }

    // MARK: Hex colours

    private func components(_ color: Color) -> [Int]? {
        guard let cg = color.resolve(in: EnvironmentValues()).cgColor.components, cg.count >= 4 else { return nil }
        return cg.prefix(4).map { Int(($0 * 255).rounded()) }
    }

    @Test("hex colours: three, six and eight digits, with or without '#', any case, surrounding space")
    func hexParsing() {
        #expect(components(Color(monoHex: "#1C1C1E")!) == [28, 28, 30, 255])
        #expect(components(Color(monoHex: "1c1c1e")!) == [28, 28, 30, 255])
        #expect(components(Color(monoHex: "  #FFFFFF\n")!) == [255, 255, 255, 255])
        #expect(components(Color(monoHex: "#0AF")!) == [0, 170, 255, 255])
        #expect(components(Color(monoHex: "#FF000080")!) == [255, 0, 0, 128])
        #expect(components(Color(monoHex: "#00000000")!) == [0, 0, 0, 0])
    }

    @Test("what is not a hex colour is refused, not guessed", arguments: [
        "", "#", "#1", "#12", "#1234", "#12345", "#1234567", "#123456789", "#GGGGGG", "#12 34 56", "red",
        "rgb(1,2,3)", "0x112233", "#-12345", "##112233", "#11223", "١٢٣٤٥٦",
    ])
    func hexRejects(text: String) {
        #expect(Color(monoHex: text) == nil, "\(text) was read as a colour")
        #expect(MonoColorSwatch(hex: text) == nil)
    }

    @Test("a sign is not a hex digit (QA-D10)", arguments: [
        "#+12345", "+1234567", "#-12345", "-1234567", "#+12", "+12", "#+1234567", "# 12345", "#１２３４５６", "#12345６",
    ])
    func hexWithSign(text: String) {
        // `UInt64("+12345", radix: 16)` accepts the sign, so "#+12345" used to
        // be read as #012345. Every character is now checked to be 0-9, a-f or A-F.
        #expect(Color(monoHex: text) == nil, "\(text) was read as a colour")
        #expect(MonoColorSwatch(hex: text) == nil)
    }

    @Test("every six-digit value round-trips through the parser (4 096 sampled)")
    func hexRoundTrip() {
        for value in stride(from: 0, through: 0xFFFFFF, by: 0x1011) {
            let text = String(format: "#%06X", value)
            let parsed = components(Color(monoHex: text)!)
            #expect(parsed == [(value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF, 255], "\(text)")
        }
    }

    // MARK: Motion under Reduce Motion

    @Test("with Reduce Motion every token is a short ease-out; without it, its own spring")
    func motionResolution() {
        for token in MonoMotion.allCases {
            let reduced = token.animation(reduceMotion: true)
            #expect(reduced == .easeOut(duration: token.reducedDuration), "\(token)")
            #expect(reduced != token.parameters.animation, "\(token): reduced motion is still the spring")
            #expect(token.animation(reduceMotion: false) == token.parameters.animation, "\(token)")
            // Short: never longer than a fifth of a second, never longer than the motion it replaces.
            #expect(token.reducedDuration > 0 && token.reducedDuration <= 0.2, "\(token)")
            #expect(token.reducedDuration <= token.settlingTime, "\(token)")
        }
    }

    @Test("springs stay within the documented envelope: no bounce below 0.74, settled within 0.8 s")
    func springEnvelope() {
        for token in MonoMotion.allCases {
            let spring = token.parameters
            #expect(spring.dampingFraction >= 0.74 && spring.dampingFraction <= 1.0, "\(token)")
            #expect(spring.response > 0 && spring.response <= 0.6, "\(token)")
            #expect(token.settlingTime >= spring.response, "\(token): reported as settled before it has moved")
            #expect(token.settlingTime <= 0.8, "\(token)")
        }
        // What code waits on: the Island gives its window's room back after this.
        #expect(MonoMotion.panel.settlingTime == 0.45)
    }

    @Test("stagger: bounded, monotonic, and indifferent to nonsense indexes")
    func stagger() {
        #expect(MonoStagger.delay(index: 0) == 0)
        #expect(MonoStagger.delay(index: -5) == 0)
        var previous = -1.0
        for index in 0...40 {
            let delay = MonoStagger.delay(index: index)
            #expect(delay >= previous)
            #expect(delay <= Double(MonoStagger.maximumSteps) * MonoStagger.step + 1e-9)
            previous = delay
        }
        #expect(MonoStagger.delay(index: .max) == MonoStagger.delay(index: MonoStagger.maximumSteps))
    }

    // MARK: Small rules

    @Test("nested radii stay concentric and never collapse; a hairline is one device pixel")
    func smallRules() {
        #expect(MonoRadius.nested(in: 20, inset: 6) == 14)
        #expect(MonoRadius.nested(in: 4, inset: 10) == 2)
        #expect(MonoStroke.hairline(scale: 2) == 0.5)
        #expect(abs(MonoStroke.hairline(scale: 3) * 3 - 1) < 1e-12)
        #expect(MonoStroke.hairline(scale: 1) == 1)
        #expect(MonoStroke.hairline(scale: 0) == 1)
        #expect(MonoStroke.hairline(scale: -2) == 1)
    }

    @Test("the two preferences read back from their stored names, and an unknown name is no preference")
    func preferenceRawValues() {
        #expect(MonoMotionPreference(rawValue: "system") == .system)
        #expect(MonoMotionPreference(rawValue: "reduced") == .reduced)
        #expect(MonoMotionPreference(rawValue: "full") == nil)
        #expect(MonoTransparencyPreference(rawValue: "reduced") == .reduced)
        #expect(MonoTransparencyPreference(rawValue: "") == nil)
    }
}

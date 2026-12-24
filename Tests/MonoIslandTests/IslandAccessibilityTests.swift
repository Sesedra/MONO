// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import SwiftUI
import Testing
@testable import MonoIsland

// QA-D3 and QA-D5: what the Island says in words, where it used to rely on
// motion or on a tint.

@Suite("Island · accessibility: words for what was only seen")
@MainActor
struct IslandAccessibilityTests {
    private func battery(_ level: Int, plugged: Bool = false, charging: Bool = false) -> BatteryState {
        BatteryState(hasBattery: true, level: level, isCharging: charging, isCharged: false, isPluggedIn: plugged)
    }

    @Test("low and critical battery are words in the status, which is also what VoiceOver reads")
    func batteryWords() {
        #expect(battery(55).statusText == "On battery")
        #expect(battery(20).statusText == "Low, on battery")
        #expect(battery(10).statusText == "Critical, on battery")
        #expect(battery(5).statusText == "Critical, on battery")
        #expect(battery(15, plugged: true).statusText == "Low, not charging")
        #expect(battery(8, plugged: true).statusText == "Critical, not charging")
        #expect(battery(60, plugged: true).statusText == "Plugged in, not charging")
        // Charging is not low, whatever the level: the bolt and the word say so.
        #expect(battery(5, plugged: true, charging: true).statusText == "Charging")
    }

    @Test("an activity that arrives is announced with its title and its value")
    func activityAnnouncement() {
        let translated: (String) -> String = { $0 == "Copied" ? "Copié" : $0 }
        let copied = ActivityRequest(source: nil, kind: .clipboard, symbolName: "doc.on.doc", title: "Copied")
        #expect(IslandActivityView.announcement(for: copied, localize: translated) == "Copié")
        let track = ActivityRequest(
            source: nil, kind: .media, symbolName: "music.note", title: "Blue in Green",
            isTitleVerbatim: true, value: "Miles Davis"
        )
        // A verbatim title is content: never looked up, never altered.
        #expect(IslandActivityView.announcement(for: track, localize: { _ in "wrong" }) == "Blue in Green, Miles Davis")
    }
}

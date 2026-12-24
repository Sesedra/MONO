// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import MonoClipboard

// QA3-07, row part: an item that will remove itself says so on its row and
// to VoiceOver.

@Suite("Clipboard · rows: the mark of an item that removes itself")
struct ClipboardRowPresentationTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func item(expiresIn: TimeInterval?, favourite: Bool = false) -> ClipboardItem {
        ClipboardItem(
            id: 1, kind: .text, preview: "482 913", sourceName: "Messages",
            createdAt: now.addingTimeInterval(-30), usedAt: now.addingTimeInterval(-30),
            isFavourite: favourite, expiresAt: expiresIn.map { now.addingTimeInterval($0) }
        )
    }

    @Test("an item that stays has no mark and no sentence")
    func none() {
        let item = item(expiresIn: nil)
        #expect(ClipboardFormat.expiry(of: item, now: now) == nil)
        #expect(ClipboardFormat.expiryExplanation(of: item, now: now) == nil)
        #expect(!ClipboardFormat.accessibilityLabel(of: item, now: now).contains("Disappears"))
    }

    @Test("the time left is rounded up to the minute, then to the hour",
          arguments: [(255.0, "5 min"), (60.0, "1 min"), (61.0, "2 min"), (3540.0, "59 min"), (3600.0, "1 h"),
                      (5400.0, "2 h"), (30.0, "< 1 min"), (-5.0, "< 1 min")])
    func mark(remaining: TimeInterval, expected: String) {
        #expect(ClipboardFormat.expiry(of: item(expiresIn: remaining), now: now) == expected)
    }

    @Test("VoiceOver hears it, after the rest of the row")
    func label() {
        let label = ClipboardFormat.accessibilityLabel(of: item(expiresIn: 255, favourite: true), now: now)
        #expect(label.hasSuffix("Disappears in 5 min"))
        #expect(label.contains("482 913"))
        #expect(label.contains("Favourite"))
        #expect(ClipboardFormat.expiryExplanation(of: item(expiresIn: 20), now: now) == "Disappears in less than a minute")
        #expect(ClipboardFormat.expiryExplanation(of: item(expiresIn: 7200), now: now) == "Disappears in 2 h")
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import Testing
@testable import MonoClipboard

// The keys the design pass B gave the history panel (QA-D6): every action
// on screen has one. And the sentence for a storage that fails (QA3-06).

@MainActor
@Suite("History panel · keys for pause, resume and the search (QA-D6)")
struct ClipboardPanelDesignBTests {
    @Test("⌘P is pause and resume; ⌃P still moves the cursor up")
    func pauseKey() {
        #expect(ClipboardPanelKey(keyCode: 35, characters: "p", modifiers: [.command]) == .togglePause)
        #expect(ClipboardPanelKey(keyCode: 35, characters: "P", modifiers: [.command]) == .togglePause)
        #expect(ClipboardPanelKey(keyCode: 35, characters: "p", modifiers: [.control]) == .moveUp)
        #expect(ClipboardPanelKey(keyCode: 35, characters: "p", modifiers: []) == nil, "a typed p goes to the search")
        #expect(ClipboardPanelKey(keyCode: 35, characters: "p", modifiers: [.command, .shift]) == nil)
    }

    @Test("⌘P pauses, then resumes: the key of the pause button and of the banner's Resume")
    func pauseAndResume() {
        let model = ClipboardPanelModel(provider: FakeHistory(count: 3))
        var asked: [Bool] = []
        model.onSetPaused = { asked.append($0) }
        #expect(model.handle(.togglePause))
        #expect(model.isPaused && asked == [true])
        #expect(model.handle(.togglePause))
        #expect(!model.isPaused && asked == [true, false])
    }

    @Test("Escape empties a search first, as in a search field, and closes when there is none")
    func escapeClearsThenCloses() async {
        // The model holds its provider weakly.
        let history = FakeHistory(count: 20)
        let model = ClipboardPanelModel(provider: history)
        var closes = 0
        model.onClose = { closes += 1 }
        model.prepareForPresentation()
        await model.waitForLoad()

        model.query = "item 1"
        await model.waitForLoad()
        let narrowed = model.items.count
        #expect(narrowed > 0 && narrowed < 20)

        #expect(model.handle(.close))
        #expect(model.query.isEmpty && closes == 0, "the first Escape is “Clear search”")
        await model.waitForLoad()
        #expect(model.items.count == 20, "the list comes back whole")

        #expect(model.handle(.close))
        #expect(closes == 1, "the next one closes")
        #expect(history.copied.isEmpty && history.deleted.isEmpty, "Escape acts on nothing")
    }

    @Test("QA3-06: a storage that fails has a sentence for the panel, with no path in it")
    func storageNotice() {
        #expect(ClipboardStorageNotice.message(for: .healthy) == nil)
        let messages = [ClipboardStoreHealth.readOnly, .diskFull, .failing].compactMap(ClipboardStorageNotice.message(for:))
        #expect(messages.count == 3 && Set(messages).count == 3)
        for message in messages {
            #expect(message.contains("not kept"), "\(message)")
            #expect(!message.contains("/") && !message.contains("~"))
        }
        #expect(ClipboardStorageNotice.title == "Copies are not being saved")
    }
}

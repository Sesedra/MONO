// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import MonoStorage
import Testing
@testable import MonoClipboard

// QA, iteration 02. Hostile and unusual inputs, damaged storage, ordering.

@MainActor
@Suite("QA · Clipboard robustness")
struct ClipboardRobustnessQATests {
    // MARK: Sizes

    @Test("a text just over the limit is skipped whole, never truncated; just under, it is kept whole")
    func hugeText() async throws {
        let harness = ClipboardHarness()
        harness.settings.maxTextKilobytes = 64
        try await harness.start()
        let limit = 64 * 1024
        await harness.userCopies(String(repeating: "a", count: limit + 1))
        #expect(await harness.items().isEmpty)
        #expect(harness.module?.service?.skipCounts[.tooLarge] == 1)

        let fitting = String(repeating: "word ", count: limit / 5)
        await harness.userCopies(fitting)
        let item = try #require(await harness.items().first)
        #expect(item.byteCount == fitting.utf8.count)
        #expect(item.preview.count <= 240)
        // Multi-byte text is measured in bytes, not characters.
        await harness.userCopies(String(repeating: "é", count: limit / 2 + 1))
        #expect(harness.module?.service?.skipCounts[.tooLarge] == 2)
        await harness.stop()
    }

    @Test("an image over the limit is refused before anything is written to the blob folder")
    func hugeImage() async throws {
        let harness = ClipboardHarness()
        harness.settings.maxImageMegabytes = 1
        try await harness.start()
        // 2 MB of bytes announced as PNG: refused on size alone, never decoded.
        harness.pasteboard.put([PasteboardTypeName.png: Data(repeating: 0x89, count: 2 * 1024 * 1024)])
        await harness.tick()
        #expect(await harness.items().isEmpty)
        #expect(harness.directory.fileNames(in: "Clipboard/blobs").isEmpty)
        // Bytes that are not an image at all.
        harness.pasteboard.put([PasteboardTypeName.png: Data("not an image".utf8)])
        await harness.tick()
        #expect(await harness.items().isEmpty)
        #expect(harness.directory.fileNames(in: "Clipboard/blobs").isEmpty)
        #expect(harness.captureEvents.isEmpty)
        await harness.stop()
    }

    @Test("5 000 file references are one item with a bounded preview")
    func manyFiles() async throws {
        let harness = ClipboardHarness()
        harness.settings.maxTextKilobytes = 2048
        try await harness.start()
        let urls = (0..<5_000).map { URL(fileURLWithPath: "/Volumes/Archive/project/folder-\($0 / 100)/document-\($0).pdf") }
        harness.pasteboard.put([PasteboardTypeName.fileURL: Data()], files: urls)
        await harness.tick()
        let item = try #require(await harness.items().first)
        #expect(item.kind == .file)
        #expect(item.fileCount == 5_000)
        #expect(item.preview.count <= 240)
        #expect(await harness.handle.copy(item))
        guard case .files(let paths)? = harness.pasteboard.writes.last?.body else {
            Issue.record("the files were not written back")
            return
        }
        #expect(paths.count == 5_000)
        await harness.stop()
    }

    @Test("a list of file references larger than the text limit is skipped like any oversized text")
    func fileListObeysTheSizeLimit() async throws {
        let harness = ClipboardHarness()
        harness.settings.maxTextKilobytes = 64
        try await harness.start()
        // About 300 KB of paths against a 64 KB limit.
        let urls = (0..<5_000).map { URL(fileURLWithPath: "/Volumes/Archive/project/folder-\($0 / 100)/document-\($0).pdf") }
        harness.pasteboard.put([PasteboardTypeName.fileURL: Data()], files: urls)
        await harness.tick()
        #expect(await harness.items().isEmpty, "an unbounded list of paths was stored")
        #expect(harness.module?.service?.skipCounts[.tooLarge] == 1)
        await harness.stop()
    }

    // MARK: Odd content

    @Test("bytes that are not UTF-8 are not text: nothing is stored and nothing crashes")
    func invalidUTF8() async throws {
        let harness = ClipboardHarness()
        try await harness.start()
        harness.pasteboard.put([PasteboardTypeName.string: Data([0xFF, 0xFE, 0xC3, 0x28, 0xA0, 0xA1])])
        await harness.tick()
        #expect(await harness.items().isEmpty)
        // Valid text with unpaired-looking and unusual scalars survives a round trip.
        let odd = "a\u{0301}\u{200B}\u{FEFF}👨‍👩‍👧‍👦\u{202E}txt.exe\u{FFFD}"
        await harness.userCopies(odd)
        let item = try #require(await harness.items().first)
        #expect(await harness.handle.copy(item))
        #expect(harness.pasteboard.writes.last?.body == .text(odd))
        await harness.stop()
    }

    @Test("a text with a NUL character comes back whole when it is copied again")
    func embeddedNUL() async throws {
        let harness = ClipboardHarness()
        try await harness.start()
        let text = "before\u{0}after the NUL"
        await harness.userCopies(text)
        let item = try #require(await harness.items().first)
        #expect(await harness.handle.copy(item))
        #expect(harness.pasteboard.writes.last?.body == .text(text), "the text was cut at the NUL character")
        await harness.stop()
    }

    @Test("a file whose name contains a line break is written back as the same single file")
    func fileNameWithLineBreak() async throws {
        let harness = ClipboardHarness()
        try await harness.start()
        let odd = URL(fileURLWithPath: "/tmp/first line\nsecond line.txt")
        harness.pasteboard.put([PasteboardTypeName.fileURL: Data()], files: [odd])
        await harness.tick()
        let item = try #require(await harness.items().first)
        #expect(item.fileCount == 1)
        #expect(await harness.handle.copy(item))
        // QA-C7, fixed in iteration 03: the list of paths has its own column
        // (schema 2) and is no longer rebuilt by splitting text on line breaks.
        #expect(harness.pasteboard.writes.last?.body == .files([odd.path]))
        // After a relaunch as well.
        await harness.stop()
        try await harness.start()
        let again = try #require(await harness.items().first)
        #expect(await harness.handle.copy(again))
        #expect(harness.pasteboard.writes.last?.body == .files([odd.path]))
        await harness.stop()
    }

    // MARK: Search

    @Test("no search text can break the query: quotes, operators, column filters, control characters (3 000 generated)")
    func searchNeverThrows() async throws {
        let directory = TemporaryDirectory()
        let store = try await ClipboardStore(directory: directory.url)
        for index in 0..<40 {
            _ = try await store.insert(ClipboardContent(kind: .text, body: .text("alpha beta \(index) NEAR gamma \"quoted\" text:source_name")))
        }
        let fixed = [
            "\"", "\"\"", "\"*", "a\"b", "a\" OR \"b", "NOT", "AND", "OR", "NEAR(a b)", "a NEAR b", "text:alpha",
            "source_name : x", "{text source_name}: a", "^alpha", "alpha*", "*", "a* b*", "-alpha", "+alpha",
            "(", ")", "(alpha", "alpha)", "a:b:c", "\\", "%", "_", "'; DROP TABLE items; --", "\u{0}", "a\u{0}b",
            "①②③", "ⅷ", "é", "e\u{0301}", "日本語", "👍", "a👍b", "\u{200B}", "\u{FEFF}x", "x\u{202E}y", "٣", "½",
            String(repeating: "a", count: 5_000), String(repeating: "\" ", count: 500),
        ]
        var random = QARandom(seed: 7)
        let alphabet = "ab \"*()-+:^{}\\%_'NEARORANDNOT\u{0}é日👍①\t\n."
        var queries = fixed
        for _ in 0..<3_000 { queries.append(random.string(1 + Int(random.next() % 12), from: alphabet)) }
        var failures: [String] = []
        for query in queries {
            do {
                _ = try await store.page(ClipboardQuery(text: query), limit: 5)
                _ = try await store.page(ClipboardQuery(text: query, kinds: [.text], favouritesOnly: true), limit: 5)
            } catch {
                failures.append(String(reflecting: query))
            }
        }
        #expect(failures.isEmpty, "queries that threw: \(failures.prefix(8))")
        // The table survived every one of them.
        #expect(try await store.count() == 40)
        // Operators are searched for as words, not obeyed.
        #expect(try await store.page(ClipboardQuery(text: "NEAR")).count == 40)
        #expect(try await store.page(ClipboardQuery(text: "alpha NOT beta")).isEmpty)
        await store.close()
    }

    @Test("a search expression is always quoted terms followed by a star")
    func matchExpressionShape() {
        var random = QARandom(seed: 8)
        for _ in 0..<2_000 {
            let text = random.string(1 + Int(random.next() % 20), from: "ab \"*()-:^NEAR OR\u{0}é")
            guard let expression = ClipboardStore.matchExpression(for: text) else { continue }
            // Outside doubled quotes, only: "term"* separated by single spaces.
            let unescaped = expression.replacingOccurrences(of: "\"\"", with: "")
            let parts = unescaped.components(separatedBy: "\"")
            #expect(parts.count % 2 == 1, "unbalanced quotes in \(String(reflecting: expression))")
            for (offset, part) in parts.enumerated() where offset % 2 == 0 {
                #expect(["", "*", "* "].contains(part), "text outside quotes in \(String(reflecting: expression))")
            }
        }
    }

    // MARK: Damaged storage

    @Test("a file that is not a database fails the start, leaves nothing running, and can be erased")
    func corruptedDatabase() async throws {
        let harness = ClipboardHarness()
        try FileManager.default.createDirectory(at: harness.storageURL, withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: 8_192).write(to: harness.storageURL.appendingPathComponent("clipboard.sqlite"))

        await #expect(throws: (any Error).self) { try await harness.start() }
        #expect(harness.scheduler.active.isEmpty)
        // The handle was attached before the store failed? It must not claim to run.
        harness.scope.cancelAll()
        #expect(!harness.handle.isRunning)
        #expect(harness.actions.actions.isEmpty)
        #expect(harness.shortcuts.registered.isEmpty)

        // "Clear history" with the module off is the way out.
        await harness.handle.clear()
        #expect(!FileManager.default.fileExists(atPath: harness.storageURL.path))
        try await harness.start()
        await harness.userCopies("after the repair")
        #expect(await harness.items().count == 1)
        await harness.stop()
    }

    @Test("a truncated database is refused or repaired, never read as garbage")
    func truncatedDatabase() async throws {
        let harness = ClipboardHarness()
        try await harness.start()
        for index in 0..<200 { await harness.userCopies("QATRUNC entry number \(index) with some padding text") }
        await harness.stop()
        let file = harness.storageURL.appendingPathComponent("clipboard.sqlite")
        let whole = try Data(contentsOf: file)
        try whole.prefix(whole.count / 2).write(to: file)

        do {
            try await harness.start()
            // SQLite may open a cut file and fail on the damaged pages only:
            // reading must then return rows or nothing, not crash.
            _ = await harness.items(limit: 500)
            _ = await harness.items(ClipboardQuery(text: "QATRUNC"), limit: 500)
            await harness.userCopies("after truncation")
            await harness.stop()
        } catch {
            #expect(!harness.handle.isRunning || harness.module == nil)
        }
    }

    @Test("a history that cannot be written does not start as if it could: the module fails, says why, and leaves nothing running")
    func readOnlyDatabase() async throws {
        let harness = ClipboardHarness()
        try await harness.start()
        await harness.userCopies("stored before the lock")
        await harness.stop()

        let fileManager = FileManager.default
        let names = try fileManager.contentsOfDirectory(atPath: harness.storageURL.path)
        for name in names where name.hasPrefix("clipboard.sqlite") {
            try fileManager.setAttributes([.posixPermissions: 0o400], ofItemAtPath: harness.storageURL.appendingPathComponent(name).path)
        }
        try fileManager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: harness.storageURL.path)
        defer {
            try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: harness.storageURL.path)
        }

        // QA-C8. In iteration 02 this start succeeded: the module reported
        // "running" and every capture then failed with one log line. The
        // store now takes the write lock once when it opens.
        await #expect(throws: ClipboardStoreError.readOnly) { try await harness.start() }
        harness.scope.cancelAll()
        #expect(!harness.handle.isRunning, "the handle says Clipboard runs while it cannot record")
        #expect(harness.scheduler.active.isEmpty)
        #expect(harness.actions.actions.isEmpty)
        #expect(harness.shortcuts.registered.isEmpty)
        // What the module manager shows the user is this text.
        #expect(ClipboardStoreError.readOnly.errorDescription?.contains("read-only") == true)

        // Once the folder is writable again the module starts and the
        // history from before is there.
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: harness.storageURL.path)
        for name in names where name.hasPrefix("clipboard.sqlite") {
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: harness.storageURL.appendingPathComponent(name).path)
        }
        try await harness.start()
        #expect(await harness.items().map(\.preview) == ["stored before the lock"])
        await harness.userCopies("recorded after the repair")
        #expect(await harness.items().count == 2)
        await harness.stop()
    }

    @Test("when writes start failing while the module runs, nothing is announced for what was not stored")
    func failingWritesAnnounceNothing() async throws {
        let harness = ClipboardHarness()
        try await harness.start()
        await harness.userCopies("stored while healthy")
        // From a second connection: every insert now aborts, as on a damaged file.
        let other = try SQLiteDatabase(url: harness.storageURL.appendingPathComponent("clipboard.sqlite"))
        try await other.execute("CREATE TRIGGER qa_refuse BEFORE INSERT ON items BEGIN SELECT RAISE(ABORT, 'refused for the test'); END;")
        await other.close()

        let before = harness.captureEvents.count
        harness.activities.cancelAll(from: .clipboard)
        await harness.userCopies("QAFAILING must not be announced")
        #expect(harness.captureEvents.count == before, "an event was published for an item that was not stored")
        #expect(harness.activities.current == nil)
        #expect(await harness.items().allSatisfy { !$0.preview.contains("QAFAILING") })
        #expect(!harness.directory.containsBytes("QAFAILING"))
        // Known gap, in the registry as QA-C8b for the Integration agent: the
        // store knows (`health`), the handle and the panel do not show it yet.
        await harness.stop()
    }

    // MARK: Ordering

    @Test("300 rapid captures are stored once each, in order, with one event per capture")
    func rapidCaptures() async throws {
        let harness = ClipboardHarness()
        try await harness.start()
        for index in 0..<300 {
            harness.pasteboard.copy("rapid \(index)")
            harness.now.addTimeInterval(0.01)
            harness.scheduler.tick() // no waiting: captures pile up on the queue
        }
        await harness.drain()
        let items = await harness.items(limit: 500)
        #expect(items.count == 300)
        #expect(items.first?.preview == "rapid 299")
        #expect(items.last?.preview == "rapid 0")
        #expect(harness.captureEvents.count == 300)
        #expect(Set(harness.captureEvents.map(\.itemID)).count == 300)
        #expect(harness.handle.itemCount == 300)
        await harness.stop()
    }

    @Test("a clear issued between captures erases exactly the captures accepted before it")
    func captureThenClearOrdering() async throws {
        let harness = ClipboardHarness()
        try await harness.start()
        for index in 0..<40 {
            harness.pasteboard.copy("QAORDER before \(index)")
            harness.now.addTimeInterval(0.01)
            harness.scheduler.tick()
        }
        // Main-actor tasks run in the order they were created: after one
        // yield the clear has been accepted by the module's queue.
        let cleared = Task { @MainActor in await harness.handle.clear() }
        await Task.yield()
        for index in 0..<40 {
            harness.pasteboard.copy("QAORDER after \(index)")
            harness.now.addTimeInterval(0.01)
            harness.scheduler.tick()
        }
        await cleared.value
        await harness.drain()
        let previews = await harness.items(limit: 500).map(\.preview)
        #expect(previews.count == 40)
        #expect(previews.allSatisfy { $0.contains("after") })
        await harness.stop()
        #expect(!harness.directory.containsBytes("QAORDER before"))
    }

    @Test("stopping with captures still queued stores nothing afterwards and leaves no timer")
    func stopWithQueuedCaptures() async throws {
        let harness = ClipboardHarness()
        try await harness.start()
        for index in 0..<50 {
            harness.pasteboard.copy("queued \(index)")
            harness.scheduler.tick()
        }
        let eventsBefore = harness.captureEvents.count
        await harness.stop()
        #expect(harness.scheduler.active.isEmpty)
        #expect(!harness.handle.isRunning)
        #expect(harness.handle.recent.isEmpty)
        // Whatever was queued was dropped or finished before the store closed:
        // no event may arrive after the module stopped.
        let eventsAtStop = harness.captureEvents.count
        try await Task.sleep(for: .milliseconds(50))
        #expect(harness.captureEvents.count == eventsAtStop)
        #expect(eventsAtStop >= eventsBefore)
    }

    // MARK: Teardown on unusual paths

    @Test("stop while suspended, and stop while paused with a timed resume, leave no timer")
    func stopWhileSuspendedOrPaused() async throws {
        let harness = ClipboardHarness()
        try await harness.start()
        await harness.module?.suspend()
        #expect(harness.scheduler.active.isEmpty)
        await harness.stop()
        #expect(harness.scheduler.active.isEmpty)

        try await harness.start()
        harness.handle.setPaused(true, for: 300)
        #expect(harness.scheduler.activeOneShot.count == 1)
        #expect(harness.scheduler.activeRepeating.isEmpty)
        await harness.module?.suspend()
        #expect(harness.scheduler.active.isEmpty, "the auto-resume timer runs during sleep")
        await harness.module?.resume()
        #expect(harness.scheduler.activeOneShot.count == 1)
        await harness.stop()
        #expect(harness.scheduler.active.isEmpty)
        #expect(harness.settings.isPaused, "the pause is the user's choice and survives the stop")
    }

    @Test("disabling while the 'Copied' activity is on screen and the panel is open leaves neither")
    func stopWithActivityAndPanel() async throws {
        let harness = ClipboardHarness()
        try await harness.start()
        await harness.userCopies("something")
        #expect(harness.activities.current?.source == .clipboard)
        harness.handle.showPanel()
        #expect(harness.panels.first?.isVisible == true)
        await harness.stop()
        // What the manager does for every module on stop.
        harness.activities.cancelAll(from: .clipboard)
        harness.events.cancelAll(ownedBy: .clipboard)
        #expect(harness.activities.current == nil)
        #expect(harness.panels.first?.isVisible == false)
        #expect(harness.panels.first?.model.items.isEmpty == true)
        #expect(harness.actions.actions.isEmpty)
        #expect(harness.shortcuts.registered.isEmpty)
        #expect(!harness.handle.isPanelVisible)
    }

    // MARK: Settings

    @Test("limits stored out of range cannot crash the capture or the pruning")
    func absurdStoredLimits() {
        let preferences = InMemoryPreferences()
        for key in ["clipboard.maxItems", "clipboard.maxAgeDays", "clipboard.maxImageMegabytes",
                    "clipboard.maxTextKilobytes", "clipboard.maxTotalMegabytes", "clipboard.autoResumeMinutes"] {
            preferences.set(Int.max, forKey: key)
        }
        let huge = ClipboardSettings(store: preferences)
        #expect(huge.capturePolicy.maxTextBytes > 0)
        #expect(huge.capturePolicy.maxImageBytes > 0)
        #expect(huge.retentionPolicy.maxTotalBytes > 0)
        #expect(huge.retentionPolicy.maxItems > 0)

        for key in ["clipboard.maxItems", "clipboard.maxAgeDays", "clipboard.maxImageMegabytes",
                    "clipboard.maxTextKilobytes", "clipboard.maxTotalMegabytes"] {
            preferences.set(Int.min, forKey: key)
        }
        let negative = ClipboardSettings(store: preferences)
        #expect(negative.capturePolicy.maxTextBytes >= 1024)
        #expect(negative.capturePolicy.maxImageBytes >= 1024 * 1024)
        #expect(negative.retentionPolicy.maxItems >= 1)
        #expect(negative.retentionPolicy.maxAge == nil)
        #expect(negative.retentionPolicy.maxTotalBytes >= 1024 * 1024)
    }
}

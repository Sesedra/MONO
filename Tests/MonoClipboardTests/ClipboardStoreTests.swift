// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Testing
@testable import MonoClipboard

private func text(_ string: String) -> ClipboardContent {
    ClipboardContent(kind: .text, body: .text(string))
}

private let day: TimeInterval = 86_400
private let epoch = Date(timeIntervalSince1970: 1_800_000_000)

@Suite("History store")
struct ClipboardStoreTests {
    let directory = TemporaryDirectory()

    private func makeStore() async throws -> ClipboardStore {
        try await ClipboardStore(directory: directory.url.appendingPathComponent("Clipboard"))
    }

    @Test("an inserted item reads back with its metadata")
    func insertAndRead() async throws {
        let store = try await makeStore()
        let result = try await store.insert(
            text("first line\n   second line"),
            source: ClipboardSourceApp(bundleID: "com.example.editor", name: "Editor"),
            at: epoch
        )
        #expect(result.isNew)
        let item = try #require(try await store.item(result.id))
        #expect(item.kind == .text)
        #expect(item.preview == "first line second line")
        #expect(item.sourceBundleID == "com.example.editor")
        #expect(item.sourceName == "Editor")
        #expect(item.usedAt == epoch)
        #expect(!item.isFavourite)
        #expect(try await store.content(result.id) == text("first line\n   second line"))
        #expect(try await store.count() == 1)
    }

    @Test("copying the same content again moves it to the top instead of adding a row")
    func deduplication() async throws {
        let store = try await makeStore()
        let first = try await store.insert(text("alpha"), at: epoch)
        _ = try await store.insert(text("beta"), at: epoch.addingTimeInterval(1))
        let again = try await store.insert(text("alpha"), at: epoch.addingTimeInterval(2))

        #expect(!again.isNew)
        #expect(again.id == first.id)
        #expect(try await store.count() == 2)
        #expect(try await store.page().map(\.preview) == ["alpha", "beta"])
    }

    @Test("rich text, files and images round-trip")
    func contentKinds() async throws {
        let store = try await makeStore()
        let rich = ClipboardContent(kind: .text, body: .text("bold"), rtf: Data("{\\rtf1 bold}".utf8), html: Data("<b>bold</b>".utf8))
        let richID = try await store.insert(rich).id
        #expect(try await store.content(richID) == rich)

        let files = ClipboardContent(kind: .file, body: .files(["/Users/example/Notes/todo.md", "/Users/example/Notes/Archive/"]))
        let filesID = try await store.insert(files).id
        #expect(try await store.content(filesID) == files)
        let fileItem = try #require(try await store.item(filesID))
        #expect(fileItem.preview == "todo.md, Archive/")
        #expect(fileItem.detail == "/Users/example/Notes")
        #expect(fileItem.fileCount == 2)

        let png = TestImage.data(width: 400, height: 300)
        let imageID = try await store.insert(ClipboardContent(kind: .image, body: .image(png, typeIdentifier: PasteboardTypeName.png))).id
        let imageItem = try #require(try await store.item(imageID))
        #expect(imageItem.pixelWidth == 400)
        #expect(imageItem.pixelHeight == 300)
        #expect(imageItem.byteCount == png.count)
        let blobName = try #require(imageItem.blobName)
        #expect(Set(directory.fileNames(in: "Clipboard/blobs")) == [blobName, ClipboardStore.thumbnailName(for: blobName)])
        #expect(await store.thumbnailData(forBlob: blobName) != nil)
        #expect(try await store.content(imageID) == ClipboardContent(kind: .image, body: .image(png, typeIdentifier: PasteboardTypeName.png)))
    }

    @Test("an uncompressed TIFF is stored as PNG; an oversized image is refused and leaves no file")
    func imageEncodingAndLimit() async throws {
        let store = try await makeStore()
        let tiff = TestImage.data(width: 200, height: 100, type: .tiff)
        let id = try await store.insert(ClipboardContent(kind: .image, body: .image(tiff, typeIdentifier: PasteboardTypeName.tiff))).id
        guard case .image(let stored, let type)? = try await store.content(id)?.body else {
            Issue.record("expected an image")
            return
        }
        #expect(type == PasteboardTypeName.png)
        #expect(stored.count < tiff.count)

        let big = TestImage.data(width: 300, height: 300, seed: 7)
        await #expect(throws: ClipboardStoreError.imageTooLarge) {
            try await store.insert(ClipboardContent(kind: .image, body: .image(big, typeIdentifier: PasteboardTypeName.png)), maxImageBytes: 64)
        }
        await #expect(throws: ClipboardStoreError.unreadableImage) {
            try await store.insert(ClipboardContent(kind: .image, body: .image(Data([1, 2, 3]), typeIdentifier: PasteboardTypeName.png)))
        }
        #expect(directory.fileNames(in: "Clipboard/blobs").count == 2)
        #expect(try await store.count() == 1)
    }

    @Test("pages follow one another without overlap or gap")
    func paging() async throws {
        let store = try await makeStore()
        for index in 0..<125 {
            // Several items share a timestamp: the cursor must still be exact.
            _ = try await store.insert(text("item \(index)"), at: epoch.addingTimeInterval(Double(index / 3)))
        }
        var seen: [Int64] = []
        var cursor: ClipboardCursor?
        var pages = 0
        while true {
            let page = try await store.page(after: cursor, limit: 50)
            if page.isEmpty { break }
            seen += page.map(\.id)
            cursor = page.last?.cursor
            pages += 1
        }
        #expect(pages == 3)
        #expect(seen.count == 125)
        #expect(Set(seen).count == 125)
        #expect(seen == seen.sorted(by: >))
    }

    @Test("search: prefix, several words, accents, kinds and favourites")
    func search() async throws {
        let store = try await makeStore()
        let invoice = try await store.insert(text("Facture n° 2026-118 — Société Générale, à régler"), at: epoch).id
        _ = try await store.insert(text("Reminder: general assembly on Friday"), at: epoch.addingTimeInterval(1))
        _ = try await store.insert(
            ClipboardContent(kind: .link, body: .text("https://docs.example.com/general/setup"), detail: "docs.example.com"),
            at: epoch.addingTimeInterval(2)
        )
        _ = try await store.insert(
            ClipboardContent(kind: .file, body: .files(["/Users/example/Invoices/general-ledger.xlsx"])),
            source: ClipboardSourceApp(bundleID: "com.apple.finder", name: "Finder"),
            at: epoch.addingTimeInterval(3)
        )
        _ = try await store.insert(ClipboardContent(kind: .color, body: .text("#FF8800"), detail: "#FF8800"), at: epoch.addingTimeInterval(4))

        func previews(_ query: ClipboardQuery) async throws -> [String] {
            try await store.page(query).map(\.preview)
        }

        // Prefix, case-insensitive, newest first.
        #expect(try await previews(ClipboardQuery(text: "gener")) == [
            "general-ledger.xlsx",
            "https://docs.example.com/general/setup",
            "Reminder: general assembly on Friday",
            "Facture n° 2026-118 — Société Générale, à régler",
        ])
        // Every word must match.
        #expect(try await previews(ClipboardQuery(text: "general frid")) == ["Reminder: general assembly on Friday"])
        #expect(try await previews(ClipboardQuery(text: "general zebra")).isEmpty)
        // Accents are ignored both ways.
        #expect(try await previews(ClipboardQuery(text: "societe regler")).count == 1)
        #expect(try await previews(ClipboardQuery(text: "Réminder")).count == 1)
        // Not a substring search: "eral" is inside "general" but starts no word.
        #expect(try await previews(ClipboardQuery(text: "eral")).isEmpty)
        // Kinds.
        #expect(try await previews(ClipboardQuery(text: "general", kinds: [.link])) == ["https://docs.example.com/general/setup"])
        #expect(try await previews(ClipboardQuery(kinds: [.color, .file])) == ["#FF8800", "general-ledger.xlsx"])
        #expect(try await previews(ClipboardQuery(kinds: [])).isEmpty)
        // The source application is searchable.
        #expect(try await previews(ClipboardQuery(text: "finder")) == ["general-ledger.xlsx"])
        // Punctuation-only queries fall back to the visible excerpt.
        #expect(try await previews(ClipboardQuery(text: "#")) == ["#FF8800"])
        // Quotes and operators in the query are data, not syntax.
        #expect(try await previews(ClipboardQuery(text: "\"general\" OR NOT (")).isEmpty)
        #expect(try await previews(ClipboardQuery(text: "general*")).count == 4)

        // Favourites.
        try await store.setFavourite(invoice, true)
        #expect(try await previews(ClipboardQuery(favouritesOnly: true)) == ["Facture n° 2026-118 — Société Générale, à régler"])
        #expect(try await previews(ClipboardQuery(text: "general", favouritesOnly: true)).count == 1)
        try await store.setFavourite(invoice, false)
        #expect(try await previews(ClipboardQuery(favouritesOnly: true)).isEmpty)
    }

    @Test("retention by count keeps the newest and every favourite")
    func retentionByCount() async throws {
        let store = try await makeStore()
        var ids: [Int64] = []
        for index in 0..<10 {
            ids.append(try await store.insert(text("item \(index)"), at: epoch.addingTimeInterval(Double(index))).id)
        }
        try await store.setFavourite(ids[0], true)
        let removed = try await store.prune(ClipboardRetentionPolicy(maxItems: 3, maxAge: nil), now: epoch.addingTimeInterval(20))
        #expect(removed == 6)
        #expect(try await store.page().map(\.preview) == ["item 9", "item 8", "item 7", "item 0"])
    }

    @Test("retention by age removes old items and keeps old favourites")
    func retentionByAge() async throws {
        let store = try await makeStore()
        let oldFavourite = try await store.insert(text("old favourite"), at: epoch).id
        _ = try await store.insert(text("old"), at: epoch.addingTimeInterval(60))
        _ = try await store.insert(text("recent"), at: epoch.addingTimeInterval(9 * day))
        try await store.setFavourite(oldFavourite, true)

        let policy = ClipboardRetentionPolicy(maxItems: 100, maxAge: 7 * day)
        #expect(try await store.prune(policy, now: epoch.addingTimeInterval(10 * day)) == 1)
        #expect(try await store.page().map(\.preview) == ["recent", "old favourite"])
        // Nothing left to do.
        #expect(try await store.prune(policy, now: epoch.addingTimeInterval(10 * day)) == 0)
    }

    @Test("retention by total size drops the oldest first and keeps favourites")
    func retentionBySize() async throws {
        let store = try await makeStore()
        let block = String(repeating: "x", count: 1000)
        var ids: [Int64] = []
        for index in 0..<6 {
            ids.append(try await store.insert(text("\(index)" + block), at: epoch.addingTimeInterval(Double(index))).id)
        }
        try await store.setFavourite(ids[0], true)
        let removed = try await store.prune(
            ClipboardRetentionPolicy(maxItems: 100, maxAge: nil, maxTotalBytes: 2500), now: epoch.addingTimeInterval(10)
        )
        #expect(removed == 3)
        #expect(try await store.page().map { String($0.preview.prefix(1)) } == ["5", "4", "0"])
    }

    @Test("retention removes the image files of pruned items")
    func retentionRemovesBlobs() async throws {
        let store = try await makeStore()
        for seed in 1...3 {
            let png = TestImage.data(seed: UInt8(seed))
            _ = try await store.insert(
                ClipboardContent(kind: .image, body: .image(png, typeIdentifier: PasteboardTypeName.png)),
                at: epoch.addingTimeInterval(Double(seed))
            )
        }
        #expect(directory.fileNames(in: "Clipboard/blobs").count == 6)
        try await store.prune(ClipboardRetentionPolicy(maxItems: 1, maxAge: nil), now: epoch.addingTimeInterval(10))
        #expect(directory.fileNames(in: "Clipboard/blobs").count == 2)
    }

    @Test("deleting one item leaves none of its bytes in the database, the log, the index or the blob folder")
    func deleteIsVerifiable() async throws {
        let store = try await makeStore()
        // Distinct markers for the text, the rich data, the path and the source.
        let doomed = ClipboardContent(
            kind: .text,
            body: .text("prelude ZQXTEXTMARKER41 " + String(repeating: "filler words to span several pages ", count: 400) + " ZQXTAILMARKER42"),
            rtf: Data("{\\rtf1 ZQXRTFMARKER43}".utf8),
            html: Data("<p>ZQXHTMLMARKER44</p>".utf8)
        )
        let doomedID = try await store.insert(doomed, source: ClipboardSourceApp(bundleID: "com.example.zqxbundle45", name: "ZQXSOURCE46")).id
        let fileID = try await store.insert(ClipboardContent(kind: .file, body: .files(["/Users/example/ZQXPATHMARKER47/secret.txt"]))).id
        let png = TestImage.data(seed: 9)
        let imageID = try await store.insert(ClipboardContent(kind: .image, body: .image(png, typeIdentifier: PasteboardTypeName.png))).id
        let keptID = try await store.insert(text("KEEPMARKER99 stays")).id
        // Enough other rows for the index to hold several segments.
        for index in 0..<200 { _ = try await store.insert(text("neighbour \(index) lorem ipsum dolor")) }

        let markers = ["ZQXTEXTMARKER41", "ZQXTAILMARKER42", "ZQXRTFMARKER43", "ZQXHTMLMARKER44", "zqxbundle45", "ZQXSOURCE46", "ZQXPATHMARKER47"]
        // The full-text index stores lower-cased tokens and may strip a prefix
        // shared with the previous token, so the scan also looks for the
        // unique tail of each indexed marker.
        let indexedTails = ["marker41", "marker42", "source46", "marker47"]
        // The scan can see all of them before deletion.
        for marker in markers { #expect(directory.containsBytes(marker), "\(marker) should be on disk before deletion") }
        for tail in indexedTails { #expect(directory.containsBytes(tail), "\(tail) should be in the index before deletion") }
        #expect(directory.fileNames(in: "Clipboard/blobs").count == 2)

        try await store.delete(doomedID)
        try await store.delete(fileID)
        try await store.delete(imageID)

        #expect(try await store.item(doomedID) == nil)
        #expect(try await store.content(doomedID) == nil)
        #expect(try await store.page(ClipboardQuery(text: "zqxtextmarker41")).isEmpty)
        #expect(try await store.page(ClipboardQuery(text: "zqxsource46")).isEmpty)
        #expect(directory.fileNames(in: "Clipboard/blobs").isEmpty)
        for marker in markers {
            #expect(!directory.containsBytes(marker), "\(marker) survived deletion")
            #expect(!directory.containsBytes(marker.lowercased()), "\(marker) survived in the index")
        }
        for tail in indexedTails { #expect(!directory.containsBytes(tail), "\(tail) survived in the index") }
        // The neighbour is intact and still searchable.
        #expect(try await store.page(ClipboardQuery(text: "keepmarker99")).map(\.id) == [keptID])
        #expect(directory.containsBytes("KEEPMARKER99"))
    }

    @Test("clearing leaves no row, no index entry, no blob and no recoverable byte")
    func clearIsVerifiable() async throws {
        let store = try await makeStore()
        for index in 0..<300 {
            _ = try await store.insert(
                ClipboardContent(kind: .text, body: .text("WIPEMARKER\(index) body text number \(index)"), html: Data("<i>WIPEHTML\(index)</i>".utf8)),
                source: ClipboardSourceApp(bundleID: "com.example.app", name: "WIPESOURCE")
            )
        }
        let favourite = try await store.insert(text("WIPEFAVOURITE keep me")).id
        try await store.setFavourite(favourite, true)
        _ = try await store.insert(ClipboardContent(kind: .image, body: .image(TestImage.data(seed: 3), typeIdentifier: PasteboardTypeName.png)))
        #expect(directory.containsBytes("WIPEMARKER150"))

        try await store.clear()

        #expect(try await store.count() == 0)
        #expect(try await store.page().isEmpty)
        #expect(try await store.page(ClipboardQuery(text: "wipemarker150")).isEmpty)
        #expect(directory.fileNames(in: "Clipboard/blobs").isEmpty)
        for needle in ["WIPEMARKER", "wipemarker", "WIPEHTML", "WIPESOURCE", "wipesource", "WIPEFAVOURITE", "wipefavourite"] {
            #expect(!directory.containsBytes(needle), "\(needle) survived the clear")
        }
        // Compacted: the log is empty and the database is back to its empty size.
        let folder = directory.url.appendingPathComponent("Clipboard")
        let logSize = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent("clipboard.sqlite-wal").path)[.size] as? Int
        #expect(logSize == 0)
        #expect(ClipboardStore.diskUsage(of: folder) < 200 * 1024)

        // The store still works, and identifiers are not reused.
        let next = try await store.insert(text("after the clear")).id
        #expect(next > favourite)
        #expect(try await store.page(ClipboardQuery(text: "after")).count == 1)
    }

    @Test("the history survives closing and reopening")
    func reopen() async throws {
        let store = try await makeStore()
        _ = try await store.insert(text("persisted"), at: epoch)
        await store.close()
        let reopened = try await makeStore()
        #expect(try await reopened.page().map(\.preview) == ["persisted"])
        #expect(try await reopened.page(ClipboardQuery(text: "persis")).count == 1)
    }

    @Test("the folder is private to the user and excluded from backups")
    func folderAttributes() async throws {
        _ = try await makeStore()
        let folder = directory.url.appendingPathComponent("Clipboard")
        let attributes = try FileManager.default.attributesOfItem(atPath: folder.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700)
        let database = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent("clipboard.sqlite").path)
        #expect((database[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test("a database that cannot be opened is an error, not a crash")
    func unopenableDatabase() async throws {
        // A folder where the database file should be.
        let blocked = directory.url.appendingPathComponent("Blocked")
        try FileManager.default.createDirectory(
            at: blocked.appendingPathComponent("clipboard.sqlite"), withIntermediateDirectories: true
        )
        await #expect(throws: (any Error).self) { try await ClipboardStore(directory: blocked) }

        // A file that is not a database.
        let corrupt = directory.url.appendingPathComponent("Corrupt")
        try FileManager.default.createDirectory(at: corrupt, withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 8192).write(to: corrupt.appendingPathComponent("clipboard.sqlite"))
        await #expect(throws: (any Error).self) { try await ClipboardStore(directory: corrupt) }

        // A file where the folder should be.
        let notAFolder = directory.url.appendingPathComponent("NotAFolder")
        try Data([1]).write(to: notAFolder)
        await #expect(throws: (any Error).self) { try await ClipboardStore(directory: notAFolder) }
    }

    @Test("erasing without opening removes only what the store created")
    func eraseDirectory() async throws {
        let folder = directory.url.appendingPathComponent("Clipboard")
        let store = try await makeStore()
        _ = try await store.insert(text("to be erased"))
        _ = try await store.insert(ClipboardContent(kind: .image, body: .image(TestImage.data(), typeIdentifier: PasteboardTypeName.png)))
        await store.close()
        let foreign = folder.appendingPathComponent("notes-from-someone-else.txt")
        try Data("not MONO's".utf8).write(to: foreign)

        try ClipboardStore.eraseDirectory(folder)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["notes-from-someone-else.txt"])

        try FileManager.default.removeItem(at: foreign)
        try ClipboardStore.eraseDirectory(folder)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        // Erasing a folder that does not exist is not an error.
        try ClipboardStore.eraseDirectory(folder)
    }

    @Test("the search expression quotes every word")
    func matchExpression() {
        #expect(ClipboardStore.matchExpression(for: "hello wor") == "\"hello\"* \"wor\"*")
        #expect(ClipboardStore.matchExpression(for: "say \"hi\"") == "\"say\"* \"\"\"hi\"\"\"*")
        #expect(ClipboardStore.matchExpression(for: "# - /") == nil)
        #expect(ClipboardStore.preview(of: "  a\n\n b\tc  ") == "a b c")
        let long = ClipboardStore.preview(of: String(repeating: "word ", count: 500))
        #expect((236...240).contains(long.count))
        #expect(!long.hasSuffix(" "))
    }
}

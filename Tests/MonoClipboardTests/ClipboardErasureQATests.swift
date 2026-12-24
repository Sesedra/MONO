// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import MonoStorage
import Testing
@testable import MonoClipboard

// QA, iteration 03. What "delete", "clear", turning the module off and
// erasing the folder leave in MONO's own files, file by file. These tests
// read the bytes of the folder. They say nothing about what the file system,
// the SSD, snapshots or backups keep: no test can, and docs/clipboard.md
// ("What deleting guarantees, and what it does not") says so.

@Suite("QA · Clipboard erasure, file by file")
struct ClipboardErasureQATests {
    let directory = TemporaryDirectory()

    private var folder: URL { directory.url.appendingPathComponent("Clipboard", isDirectory: true) }

    private func size(_ name: String) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path)[.size] as? NSNumber)?.intValue
    }

    private func bytes(of name: String) -> Data {
        (try? Data(contentsOf: folder.appendingPathComponent(name))) ?? Data()
    }

    private func text(_ string: String) -> ClipboardContent {
        ClipboardContent(kind: .text, body: .text(string))
    }

    @Test("delete one item: its pages are zeroed in place (the file does not shrink), the log is cut to nothing, its image files are unlinked")
    func deleteOne() async throws {
        let store = try await ClipboardStore(directory: folder)
        for index in 0..<50 { _ = try await store.insert(text("neighbour \(index) lorem ipsum")) }
        let long = "QADELMARKER " + String(repeating: "words that fill several database pages ", count: 600)
        let doomed = try await store.insert(ClipboardContent(
            kind: .text, body: .text(long), rtf: Data("{\\rtf1 QADELRTF}".utf8), html: Data("<p>QADELHTML</p>".utf8)
        )).id
        let image = try await store.insert(ClipboardContent(
            kind: .image, body: .image(TestImage.data(seed: 5), typeIdentifier: PasteboardTypeName.png)
        )).id
        let sizeBefore = try #require(size("clipboard.sqlite"))
        // Before deletion the content is in the log or the database file.
        #expect(directory.containsBytes("QADELMARKER"))
        #expect(directory.fileNames(in: "Clipboard/blobs").count == 2)

        try await store.delete(doomed)
        try await store.delete(image)

        // The write-ahead log exists and is empty: older page images are not in it.
        #expect(size("clipboard.sqlite-wal") == 0)
        // The shared-memory file never holds content: it is an index of the log.
        #expect(bytes(of: "clipboard.sqlite-shm").range(of: Data("QADEL".utf8)) == nil)
        // The database did not get smaller: freed pages stay in the file, overwritten with zeros.
        let sizeAfter = try #require(size("clipboard.sqlite"))
        #expect(sizeAfter >= sizeBefore - 4_096, "before \(sizeBefore), after \(sizeAfter)")
        for marker in ["QADELMARKER", "qadelmarker", "QADELRTF", "QADELHTML", "fill several database pages"] {
            #expect(!directory.containsBytes(marker), "\(marker) is still in the folder")
        }
        // A good part of the file is now zeros: the freed pages.
        let database = bytes(of: "clipboard.sqlite")
        let zeroPages = stride(from: 0, to: database.count - 4_095, by: 4_096).filter { offset in
            database[offset..<(offset + 4_096)].allSatisfy { $0 == 0 }
        }.count
        #expect(zeroPages >= 4, "expected freed pages overwritten with zeros, found \(zeroPages)")
        // Image and thumbnail: gone from the folder (unlinked, not overwritten).
        #expect(directory.fileNames(in: "Clipboard/blobs").isEmpty)
        // No other file appeared.
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
            == ["clipboard.sqlite", "clipboard.sqlite-wal", "clipboard.sqlite-shm", "blobs"])
        await store.close()
    }

    @Test("clear: the database is rebuilt at its empty size, the log is empty, the image folder is empty, no stray file")
    func clear() async throws {
        let store = try await ClipboardStore(directory: folder)
        for index in 0..<400 {
            _ = try await store.insert(text("QACLRMARKER \(index) " + String(repeating: "padding ", count: 40)))
        }
        _ = try await store.insert(ClipboardContent(
            kind: .image, body: .image(TestImage.data(seed: 6), typeIdentifier: PasteboardTypeName.png)
        ))
        // A file no row knows, as a crash would leave.
        try Data("QACLRORPHAN".utf8).write(to: folder.appendingPathComponent("blobs/left-by-a-crash.png"))
        let sizeBefore = try #require(size("clipboard.sqlite"))

        try await store.clear()

        let sizeAfter = try #require(size("clipboard.sqlite"))
        #expect(sizeAfter < sizeBefore / 2, "the file was not compacted: \(sizeBefore) then \(sizeAfter)")
        #expect(sizeAfter <= 96 * 1_024)
        #expect(size("clipboard.sqlite-wal") == 0)
        #expect(directory.fileNames(in: "Clipboard/blobs").isEmpty)
        for marker in ["QACLRMARKER", "qaclrmarker", "QACLRORPHAN"] {
            #expect(!directory.containsBytes(marker), "\(marker) survived the clear")
        }
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
            == ["clipboard.sqlite", "clipboard.sqlite-wal", "clipboard.sqlite-shm", "blobs"])
        await store.close()
    }

    @Test("turning the module off keeps the whole history on disk: the log is folded back into the database and left empty")
    func closeKeepsEverything() async throws {
        let store = try await ClipboardStore(directory: folder)
        _ = try await store.insert(text("QAKEPTMARKER stays on disk when Clipboard is off"))
        _ = try await store.insert(ClipboardContent(
            kind: .image, body: .image(TestImage.data(seed: 7), typeIdentifier: PasteboardTypeName.png)
        ))
        await store.close()

        #expect(directory.containsBytes("QAKEPTMARKER"), "closing the store erased the history")
        #expect(bytes(of: "clipboard.sqlite").range(of: Data("QAKEPTMARKER".utf8)) != nil)
        #expect(directory.fileNames(in: "Clipboard/blobs").count == 2)
        // The log was folded back into the database before closing. Apple's
        // SQLite keeps the log and its index as files after the last
        // connection closes; what matters is that the log is empty.
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
        #expect(names.isSubset(of: ["clipboard.sqlite", "clipboard.sqlite-wal", "clipboard.sqlite-shm", "blobs"]), "\(names.sorted())")
        #expect((size("clipboard.sqlite-wal") ?? 0) == 0, "content was left in the log")
        #expect(bytes(of: "clipboard.sqlite-shm").range(of: Data("QAKEPTMARKER".utf8)) == nil)
    }

    @Test("clearing while the module is off removes every file the store can have created, the rollback journal and crash leftovers included")
    func eraseWhileOff() async throws {
        let store = try await ClipboardStore(directory: folder)
        _ = try await store.insert(text("QAOFFMARKER"))
        _ = try await store.insert(ClipboardContent(
            kind: .image, body: .image(TestImage.data(seed: 8), typeIdentifier: PasteboardTypeName.png)
        ))
        await store.close()
        // What an unclean stop can leave next to the database.
        for name in ["clipboard.sqlite-wal", "clipboard.sqlite-shm", "clipboard.sqlite-journal"] {
            try Data("QAOFFMARKER in \(name)".utf8).write(to: folder.appendingPathComponent(name))
        }
        try Data("QAOFFMARKER".utf8).write(to: folder.appendingPathComponent("blobs/.dat.nosync0a1b.tmp"))

        try ClipboardStore.eraseDirectory(folder)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(!directory.containsBytes("QAOFFMARKER"))
    }

    @Test("the whole data folder removed (Erase all local data): nothing of the history is left under it")
    func eraseAllLocalData() async throws {
        let support = directory.url.appendingPathComponent("Application Support/MONO", isDirectory: true)
        let store = try await ClipboardStore(directory: support.appendingPathComponent("Clipboard", isDirectory: true))
        _ = try await store.insert(text("QAERASEALLMARKER"))
        await store.close()
        #expect(directory.containsBytes("QAERASEALLMARKER"))
        // What `LocalDataLocations.removeApplicationData()` does to its folder.
        try FileManager.default.removeItem(at: support)
        #expect(!directory.containsBytes("QAERASEALLMARKER"))
        #expect(!FileManager.default.fileExists(atPath: support.path))
    }
}

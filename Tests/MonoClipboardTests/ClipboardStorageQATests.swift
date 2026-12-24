// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import MonoStorage
import Testing
@testable import MonoClipboard

// QA, iteration 03. The store's storage format and its behaviour when the
// storage fails: file lists (QA-C7), a store that cannot be written (QA-C8),
// image files without a row (QA-C11).

@Suite("QA · Clipboard storage format and failures")
struct ClipboardStorageQATests {
    let directory = TemporaryDirectory()

    private var folder: URL { directory.url.appendingPathComponent("Clipboard", isDirectory: true) }
    private var databaseURL: URL { folder.appendingPathComponent("clipboard.sqlite") }

    private func makeStore() async throws -> ClipboardStore {
        try await ClipboardStore(directory: folder)
    }

    private func files(_ paths: [String]) -> ClipboardContent {
        ClipboardContent(kind: .file, body: .files(paths))
    }

    private func image(seed: UInt8) -> ClipboardContent {
        ClipboardContent(kind: .image, body: .image(TestImage.data(seed: seed), typeIdentifier: PasteboardTypeName.png))
    }

    /// A history as schema 1 (iteration 02, version 0.2.0) wrote it: the first
    /// migration only, and file rows whose paths are joined with a line break
    /// in the `text` column.
    private func makeSchemaOneDatabase(fileRows: [[String]]) async throws {
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("blobs"), withIntermediateDirectories: true
        )
        let db = try SQLiteDatabase(url: databaseURL)
        try await db.migrate([ClipboardStore.migrations[0]])
        #expect(try await db.schemaVersion() == 1)
        for (offset, paths) in fileRows.enumerated() {
            let joined = paths.joined(separator: "\n")
            try await db.query(
                """
                INSERT INTO items (kind, hash, text, preview, detail, byte_count, file_count, source_name, created_at, used_at)
                VALUES ('file', ?, ?, ?, ?, ?, ?, 'Finder', ?, ?)
                """,
                [
                    .text(ClipboardStore.hash(prefix: "f", Data(joined.utf8))), .text(joined),
                    .text(paths.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")),
                    .text((paths[0] as NSString).deletingLastPathComponent), .integer(Int64(joined.utf8.count)),
                    .integer(Int64(paths.count)), .real(1_700_000_000 + Double(offset)), .real(1_700_000_000 + Double(offset)),
                ]
            )
        }
        try await db.query(
            "INSERT INTO items (kind, hash, text, preview, source_name, created_at, used_at) VALUES ('text', 'h-text', ?, ?, '', 1, 1)",
            [.text("an ordinary text\nwith two lines"), .text("an ordinary text with two lines")]
        )
        await db.close()
    }

    // MARK: QA-C7, file lists

    @Test("a file whose name contains a line break is one path when it comes back, whatever else the name contains", arguments: [
        ["/tmp/first line\nsecond line.txt"],
        ["/tmp/a\nb", "/tmp/c"],
        ["/tmp/trailing\n", "/Users/example/Documents/"],
        ["/tmp/\n\n\n"],
        ["/tmp/quote\"and\\backslash", "/tmp/tab\there", "/tmp/carriage\rreturn", "/tmp/été 🎉/naïve.txt"],
        ["/tmp/[\"looks\",\"like\",\"json\"]"],
        ["/tmp/unit\u{1F}separator", "/tmp/line\u{2028}separator", "/tmp/bell\u{7}"],
    ])
    func fileListRoundTrip(paths: [String]) async throws {
        let store = try await makeStore()
        let id = try await store.insert(files(paths)).id
        #expect(try await store.content(id) == files(paths))
        #expect(try await store.item(id)?.fileCount == paths.count)
        // Through a close and a reopen as well.
        await store.close()
        let reopened = try await makeStore()
        #expect(try await reopened.content(id) == files(paths))
        await reopened.close()
    }

    @Test("one file named with a line break and two files with the halves of that name are two different items")
    func lineBreakDoesNotMergeItems() async throws {
        let store = try await makeStore()
        let one = try await store.insert(files(["/tmp/a\n/tmp/b"]))
        let two = try await store.insert(files(["/tmp/a", "/tmp/b"]))
        #expect(one.isNew && two.isNew)
        #expect(one.id != two.id, "the two contents were stored as one row")
        #expect(try await store.content(one.id) == files(["/tmp/a\n/tmp/b"]))
        #expect(try await store.content(two.id) == files(["/tmp/a", "/tmp/b"]))
        // Copying either again moves its own row, not the other.
        #expect(try await store.insert(files(["/tmp/a\n/tmp/b"])).id == one.id)
        #expect(try await store.insert(files(["/tmp/a", "/tmp/b"])).id == two.id)
        #expect(try await store.count() == 2)
        await store.close()
    }

    @Test("a history written by schema 1 is migrated: every file row gives back exactly the paths it gave before")
    func schemaOneRowsStillRead() async throws {
        let rows = [
            ["/Users/example/Notes/todo.md"],
            ["/Users/example/Notes/todo.md", "/Users/example/Notes/Archive/"],
            (0..<300).map { "/Volumes/Archive/folder-\($0 / 10)/document \($0) \"final\".pdf" },
            ["/Users/example/Désktop/ünïcode ✓.txt", "/tmp/back\\slash"],
        ]
        try await makeSchemaOneDatabase(fileRows: rows)

        let store = try await makeStore()
        let items = try await store.page(ClipboardQuery(kinds: [.file]), limit: 10)
        #expect(items.count == rows.count)
        // Most recently used first: the rows in reverse order of insertion.
        for (item, paths) in zip(items, rows.reversed()) {
            #expect(try await store.content(item.id) == files(paths))
            #expect(item.fileCount == paths.count)
        }
        // The text row was not touched by the migration.
        let text = try #require(try await store.page(ClipboardQuery(kinds: [.text])).first)
        #expect(try await store.content(text.id)?.body == .text("an ordinary text\nwith two lines"))
        // Search over file names still works on migrated rows.
        #expect(try await store.page(ClipboardQuery(text: "todo")).count == 2)
        // Copying a file that was already there moves the migrated row to the
        // top instead of adding a second one.
        let again = try await store.insert(files(rows[0]))
        #expect(!again.isNew)
        #expect(try await store.count() == rows.count + 1)
        await store.close()

        // On disk: schema 2, and every file row has its list.
        let db = try SQLiteDatabase(url: databaseURL)
        #expect(try await db.schemaVersion() == 2)
        let missing = try await db.query("SELECT COUNT(*) AS n FROM items WHERE kind = 'file' AND file_list IS NULL")
        #expect(missing.first?["n"] == .integer(0))
        let lists = try await db.query("SELECT file_list FROM items WHERE kind = 'file' ORDER BY id")
        for (row, paths) in zip(lists, rows) {
            guard case .text(let json)? = row["file_list"] else {
                Issue.record("a migrated row has no list")
                continue
            }
            #expect(ClipboardStore.decodeFileList(json) == paths)
        }
        await db.close()
    }

    @Test("migrating twice changes nothing, and a row the migration could not convert is read as schema 1 read it")
    func migrationIsIdempotentAndHasAFallback() async throws {
        try await makeSchemaOneDatabase(fileRows: [["/tmp/one.txt", "/tmp/two.txt"]])
        let first = try await makeStore()
        let id = try #require(try await first.page(ClipboardQuery(kinds: [.file])).first?.id)
        await first.close()

        // A list that is missing, empty or not JSON: the `text` column is the fallback.
        for damaged in ["NULL", "''", "'not json'", "'[]'", "'{\"a\":1}'", "'[1,2]'"] {
            let db = try SQLiteDatabase(url: databaseURL)
            try await db.execute("UPDATE items SET file_list = \(damaged) WHERE id = \(id)")
            await db.close()
            let store = try await makeStore()
            #expect(try await store.content(id) == files(["/tmp/one.txt", "/tmp/two.txt"]), "list stored as \(damaged)")
            await store.close()
        }
        let db = try SQLiteDatabase(url: databaseURL)
        #expect(try await db.schemaVersion() == 2)
        await db.close()
    }

    @Test("the list format: any array of strings survives, and what is not one is refused")
    func fileListCoding() {
        var random = QARandom(seed: 31)
        let alphabet = "ab/ .\n\r\t\"\\[],:{}é日👍\u{0}\u{1}\u{7F}\u{2028}'"
        for _ in 0..<2_000 {
            let paths = (0..<(1 + Int(random.next() % 5))).map { _ in "/" + random.string(1 + Int(random.next() % 24), from: alphabet) }
            #expect(ClipboardStore.decodeFileList(ClipboardStore.encodeFileList(paths)) == paths)
        }
        #expect(ClipboardStore.encodeFileList(["/a/b"]) == "[\"/a/b\"]", "slashes are stored as they are")
        for junk in ["", "[]", "null", "{}", "[1]", "[\"a\", 2]", "\"a\"", "[\"a\"", "/a\n/b"] {
            #expect(ClipboardStore.decodeFileList(junk) == nil, "\(junk) was read as a list")
        }
    }

    // MARK: Written by a newer version

    @Test("a history of a newer schema is refused and left exactly as it is, images no known column names included")
    func newerSchema() async throws {
        let store = try await makeStore()
        try await store.insert(image(seed: 1))
        await store.close()
        let db = try SQLiteDatabase(url: databaseURL)
        try await db.execute("ALTER TABLE items ADD COLUMN second_blob TEXT; UPDATE items SET second_blob = 'later.png'; PRAGMA user_version = 3;")
        try await db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        await db.close()
        let later = folder.appendingPathComponent("blobs/later.png")
        try Data("only a newer version knows this file".utf8).write(to: later)
        let before = try Data(contentsOf: databaseURL)

        await #expect(throws: ClipboardStoreError.newerVersion) { try await makeStore() }
        #expect(FileManager.default.fileExists(atPath: later.path))
        #expect(try Data(contentsOf: databaseURL) == before)
        #expect(ClipboardStoreError.newerVersion.errorDescription?.contains("newer version") == true)
    }

    @Test("an item of a kind this version does not know can be copied again: it becomes what the content is here")
    func unknownKind() async throws {
        let store = try await makeStore()
        let text = ClipboardContent(kind: .text, body: .text("let answer = 42"))
        let first = try await store.insert(text)
        let db = try SQLiteDatabase(url: databaseURL)
        try await db.execute("UPDATE items SET kind = 'code'")
        await db.close()
        #expect(try await store.page().isEmpty)
        let again = try await store.insert(text)
        #expect(again.id == first.id && again.kind == .text && !again.isNew)
        #expect(await store.health == .healthy)
        #expect(try await store.page().map(\.id) == [first.id])
        await store.close()
    }

    // MARK: QA-C11, images without a row

    /// Makes every insert fail inside its transaction, from a second
    /// connection, the way a damaged or full database would.
    private func breakInserts() async throws {
        let db = try SQLiteDatabase(url: databaseURL)
        try await db.execute("CREATE TRIGGER qa_refuse BEFORE INSERT ON items BEGIN SELECT RAISE(ABORT, 'refused for the test'); END;")
        await db.close()
    }

    private func repairInserts() async throws {
        let db = try SQLiteDatabase(url: databaseURL)
        try await db.execute("DROP TRIGGER qa_refuse")
        await db.close()
    }

    @Test("an image whose row could not be committed leaves no file behind, and the images already stored are untouched")
    func failedInsertLeavesNoBlob() async throws {
        let store = try await makeStore()
        let kept = try await store.insert(image(seed: 1))
        let keptFiles = Set(directory.fileNames(in: "Clipboard/blobs"))
        #expect(keptFiles.count == 2)

        try await breakInserts()
        for seed in UInt8(2)...UInt8(6) {
            await #expect(throws: ClipboardStoreError.writeFailed) { try await store.insert(image(seed: seed)) }
        }
        #expect(Set(directory.fileNames(in: "Clipboard/blobs")) == keptFiles, "image files were left without a row")
        #expect(try await store.count() == 1)
        // The image that was already there still opens.
        #expect(try await store.content(kept.id) == image(seed: 1))
        // The same image again is not an insert: it moves its row, and its files stay.
        #expect(try await store.insert(image(seed: 1)).id == kept.id)
        #expect(Set(directory.fileNames(in: "Clipboard/blobs")) == keptFiles)

        try await repairInserts()
        let later = try await store.insert(image(seed: 2))
        #expect(later.isNew)
        #expect(directory.fileNames(in: "Clipboard/blobs").count == 4)
        await store.close()
    }

    @Test("files in the image folder that no row points at are removed when the store opens; the others stay")
    func orphansAreRemovedAtOpen() async throws {
        let store = try await makeStore()
        let kept = try await store.insert(image(seed: 1))
        await store.close()
        let blobs = folder.appendingPathComponent("blobs")
        let keptFiles = Set(directory.fileNames(in: "Clipboard/blobs"))
        // What a crash between "image written" and "row committed" leaves,
        // and what an interrupted atomic write leaves.
        for name in ["0123456789abcdef0123456789abcdef.png", "0123456789abcdef0123456789abcdef.thumb.png",
                     ".dat.nosync1a2b.XyZ123", "QAORPHANMARKER.bin"] {
            try Data("QAORPHANMARKER bytes of an image nobody owns".utf8).write(to: blobs.appendingPathComponent(name))
        }
        #expect(directory.containsBytes("QAORPHANMARKER"))

        let reopened = try await makeStore()
        #expect(Set(directory.fileNames(in: "Clipboard/blobs")) == keptFiles)
        #expect(!directory.containsBytes("QAORPHANMARKER"))
        #expect(try await reopened.content(kept.id) == image(seed: 1))
        #expect(await reopened.thumbnailData(forBlob: try #require(try await reopened.item(kept.id)?.blobName)) != nil)
        // Nothing more to remove on a second pass.
        #expect(await reopened.removeOrphanedBlobs() == 0)
        await reopened.close()
    }

    @Test("an image file whose removal failed at deletion is removed at the next opening")
    func deletionLeftoversAreRemovedAtOpen() async throws {
        let store = try await makeStore()
        let doomed = try await store.insert(image(seed: 3))
        let name = try #require(try await store.item(doomed.id)?.blobName)
        let blobs = folder.appendingPathComponent("blobs")
        // The folder refuses the removal: the row goes, the files stay.
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: blobs.path)
        try await store.delete(doomed.id)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: blobs.path)
        #expect(try await store.count() == 0)
        #expect(directory.fileNames(in: "Clipboard/blobs").contains(name), "the test did not create the leftover it is about")
        await store.close()

        let reopened = try await makeStore()
        #expect(directory.fileNames(in: "Clipboard/blobs").isEmpty)
        await reopened.close()
    }

    // MARK: QA-C8, a store that cannot be written

    @Test("a history that cannot be written refuses to open, with an error that says so and names no path")
    func readOnlyHistoryDoesNotOpen() async throws {
        let store = try await makeStore()
        _ = try await store.insert(ClipboardContent(kind: .text, body: .text("stored before the lock")))
        await store.close()

        let fileManager = FileManager.default
        for name in try fileManager.contentsOfDirectory(atPath: folder.path) where name.hasPrefix("clipboard.sqlite") {
            try fileManager.setAttributes([.posixPermissions: 0o400], ofItemAtPath: folder.appendingPathComponent(name).path)
        }
        try fileManager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer { try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }

        do {
            let opened = try await makeStore()
            await opened.close()
            Issue.record("a read-only history opened as if it could record")
        } catch let error as ClipboardStoreError {
            #expect(error == .readOnly)
            let message = try #require(error.errorDescription)
            #expect(!message.contains(folder.path) && !message.contains("/"), "the message quotes a path")
        }
    }

    @Test("a read-only database file in a writable folder refuses to open too")
    func readOnlyFileDoesNotOpen() async throws {
        let store = try await makeStore()
        await store.close()
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: databaseURL.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: databaseURL.path) }
        await #expect(throws: ClipboardStoreError.readOnly) { _ = try await makeStore() }
    }

    @Test("folders whose permissions were loosened or tightened are put back to owner-only when the store opens")
    func folderPermissionsAreRestored() async throws {
        let store = try await makeStore()
        await store.close()
        let blobs = folder.appendingPathComponent("blobs")
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: blobs.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)

        let reopened = try await makeStore()
        func mode(_ url: URL) throws -> Int? {
            (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue
        }
        #expect(try mode(blobs) == 0o700)
        #expect(try mode(folder) == 0o700)
        // And an image can be stored: the folder really is writable again.
        #expect(try await reopened.insert(image(seed: 4)).isNew)
        await reopened.close()
    }

    @Test("a file that is not a history, and a folder that cannot be created, fail with messages that name no path")
    func openFailuresNameNoPath() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: 8_192).write(to: databaseURL)
        await #expect(throws: ClipboardStoreError.damaged) { _ = try await makeStore() }

        let notAFolder = directory.url.appendingPathComponent("QAPATHMARKER-file")
        try Data([1]).write(to: notAFolder)
        do {
            _ = try await ClipboardStore(directory: notAFolder)
            Issue.record("opened a history inside a file")
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            #expect(!message.contains("QAPATHMARKER"), "the message quotes the path: \(message)")
            #expect(error is ClipboardStoreError)
        }
    }

    /// Collects what the health observer is told, from the store's executor.
    private final class HealthLog: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [ClipboardStoreHealth] = []

        func append(_ value: ClipboardStoreHealth) {
            lock.lock()
            values.append(value)
            lock.unlock()
        }

        var all: [ClipboardStoreHealth] {
            lock.lock()
            defer { lock.unlock() }
            return values
        }
    }

    @Test("writes that start failing change the store's health, tell the observer once, and a write that works brings it back")
    func healthFollowsWrites() async throws {
        let store = try await makeStore()
        let log = HealthLog()
        await store.setHealthObserver { log.append($0) }
        #expect(await store.health == .healthy)
        _ = try await store.insert(ClipboardContent(kind: .text, body: .text("before")))
        #expect(log.all.isEmpty, "the observer is told about changes only")

        try await breakInserts()
        for index in 0..<3 {
            await #expect(throws: ClipboardStoreError.writeFailed) {
                try await store.insert(ClipboardContent(kind: .text, body: .text("lost \(index)")))
            }
        }
        #expect(await store.health == .failing)
        #expect(await !store.health.canStore)
        #expect(await store.failedWriteCount == 3)
        #expect(log.all == [.failing], "one notification per change, not per failed copy")

        // Reading still works while writes fail.
        #expect(try await store.page().map(\.preview) == ["before"])

        try await repairInserts()
        _ = try await store.insert(ClipboardContent(kind: .text, body: .text("after")))
        #expect(await store.health == .healthy)
        #expect(log.all == [.failing, .healthy])
        await store.close()
    }

    @Test("a copy refused for what it is (too large, not an image, empty) says nothing about the storage")
    func contentRefusalsAreNotStorageFailures() async throws {
        let store = try await makeStore()
        await #expect(throws: ClipboardStoreError.emptyContent) {
            try await store.insert(ClipboardContent(kind: .text, body: .text("")))
        }
        await #expect(throws: ClipboardStoreError.unreadableImage) {
            try await store.insert(ClipboardContent(kind: .image, body: .image(Data([1, 2, 3]), typeIdentifier: PasteboardTypeName.png)))
        }
        await #expect(throws: ClipboardStoreError.imageTooLarge) {
            try await store.insert(image(seed: 9), maxImageBytes: 16)
        }
        #expect(await store.health == .healthy)
        #expect(await store.failedWriteCount == 0)
        #expect(directory.fileNames(in: "Clipboard/blobs").isEmpty)
        await store.close()
    }

    @Test("a write lock held elsewhere past the timeout is a failed write, and the check afterwards finds the store healthy again")
    func lockedDatabase() async throws {
        let store = try await makeStore()
        let other = try SQLiteDatabase(url: databaseURL)
        try await other.execute("BEGIN IMMEDIATE")
        await #expect(throws: ClipboardStoreError.writeFailed) {
            try await store.insert(ClipboardContent(kind: .text, body: .text("while locked")))
        }
        #expect(await store.health == .failing)
        #expect(await store.recheckHealth() == .failing)
        try await other.execute("ROLLBACK")
        await other.close()
        #expect(await store.recheckHealth() == .healthy)
        await store.close()
    }

    @Test("each kind of failure is named for what the user can do about it")
    func classification() {
        #expect(ClipboardStore.classify(SQLiteError(code: 8, message: "attempt to write a readonly database")) == .readOnly)
        #expect(ClipboardStore.classify(SQLiteError(code: 8 | (4 << 8), message: "readonly (extended code)")) == .readOnly)
        #expect(ClipboardStore.classify(SQLiteError(code: 14, message: "unable to open database file")) == .readOnly)
        #expect(ClipboardStore.classify(SQLiteError(code: 13, message: "database or disk is full")) == .diskFull)
        #expect(ClipboardStore.classify(SQLiteError(code: 10, message: "disk I/O error")) == .writeFailed)
        #expect(ClipboardStore.classify(SQLiteError(code: 5, message: "database is locked")) == .writeFailed)
        #expect(ClipboardStore.classify(CocoaError(.fileWriteOutOfSpace)) == .diskFull)
        #expect(ClipboardStore.classify(CocoaError(.fileWriteNoPermission)) == .readOnly)
        #expect(ClipboardStore.classify(CocoaError(.fileWriteVolumeReadOnly)) == .readOnly)
        #expect(ClipboardStore.classify(POSIXError(.ENOSPC)) == .diskFull)
        #expect(ClipboardStore.classify(POSIXError(.EROFS)) == .readOnly)
        #expect(ClipboardStore.classify(CocoaError(.fileWriteUnknown)) == .writeFailed)
        #expect(ClipboardStore.classify(ClipboardStoreError.imageTooLarge) == .imageTooLarge)
        // No message of the store quotes a path or a value.
        for error in [ClipboardStoreError.readOnly, .diskFull, .damaged, .storageUnavailable, .writeFailed] {
            #expect(error.errorDescription?.contains("/") == false)
        }
    }
}

// MARK: - The SQLite wrapper

@Suite("QA · SQLite wrapper: write access and migrations with a transform")
struct SQLiteWriteAccessQATests {
    let directory = TemporaryDirectory()

    @Test("a write-protected file opens without an error, reports itself read-only, and fails the write check")
    func readOnlyFileIsDetected() async throws {
        let url = directory.url.appendingPathComponent("probe.sqlite")
        let db = try SQLiteDatabase(url: url)
        try await db.execute("CREATE TABLE t (v TEXT); INSERT INTO t VALUES ('x');")
        #expect(try await db.isReadOnly() == false)
        try await db.verifyWritable()
        try await db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        await db.close()

        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
        let locked = try SQLiteDatabase(url: url)
        do {
            try await locked.verifyWritable()
            Issue.record("a write-protected database passed the write check")
        } catch let error as SQLiteError {
            #expect(error.isWriteProtected, "code \(error.code)")
        }
        await locked.close()
    }

    @Test("a migration's transform runs once, in the migration's transaction: if it throws, the schema change is undone")
    func transformIsTransactional() async throws {
        struct Refused: Error {}
        let db = try SQLiteDatabase(url: nil)
        try await db.migrate([SQLiteMigration(version: 1, sql: "CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT); INSERT INTO t (v) VALUES ('a'), ('b');")])

        let failing = SQLiteMigration(version: 2, sql: "ALTER TABLE t ADD COLUMN w TEXT;", transform: { db in
            try db.query("UPDATE t SET w = 'half done'")
            throw Refused()
        })
        await #expect(throws: Refused.self) { try await db.migrate([failing]) }
        #expect(try await db.schemaVersion() == 1)
        let columns = try await db.query("PRAGMA table_info(t)").count
        #expect(columns == 2, "the column added before the transform failed is still there")

        let working = SQLiteMigration(version: 2, sql: "ALTER TABLE t ADD COLUMN w TEXT;", transform: { db in
            for row in try db.query("SELECT id, v FROM t") {
                guard case .integer(let id)? = row["id"], case .text(let value)? = row["v"] else { continue }
                try db.query("UPDATE t SET w = ? WHERE id = ?", [.text(value.uppercased()), .integer(id)])
            }
        })
        #expect(try await db.migrate([working]) == 2)
        #expect(try await db.query("SELECT w FROM t ORDER BY id").map { $0["w"] } == [.text("A"), .text("B")])
        // Applied once: a second call does not run it again.
        try await db.query("UPDATE t SET w = 'kept'")
        #expect(try await db.migrate([working]) == 2)
        #expect(try await db.query("SELECT DISTINCT w FROM t").map { $0["w"] } == [.text("kept")])
    }
}

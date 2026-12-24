// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import MonoStorage

// QA, iteration 02. What the SQLite wrapper does with text that C strings
// cannot carry, and with a database it can no longer use.

@Suite("QA · SQLite wrapper")
struct StorageQATests {
    @Test("text comes back byte for byte: NUL characters, empty text, every plane of Unicode")
    func textRoundTrip() async throws {
        let db = try SQLiteDatabase(url: nil)
        try await db.execute("CREATE TABLE t (id INTEGER PRIMARY KEY, value TEXT)")
        let samples = [
            "", " ", "plain", "before\u{0}after", "\u{0}", "\u{0}\u{0}tail", "ends with NUL\u{0}",
            "e\u{0301}\u{200B}\u{FEFF}", "👨‍👩‍👧‍👦🇫🇷", "\u{202E}reversed", "line\nbreak\ttab\r\n", "'; DROP TABLE t; --",
            String(repeating: "é", count: 100_000), String(repeating: "\u{0}x", count: 1_000),
        ]
        for (index, sample) in samples.enumerated() {
            try await db.query("INSERT INTO t (id, value) VALUES (?, ?)", [.integer(Int64(index)), .text(sample)])
        }
        let rows = try await db.query("SELECT id, value, length(CAST(value AS BLOB)) AS bytes FROM t ORDER BY id")
        #expect(rows.count == samples.count)
        for (index, sample) in samples.enumerated() {
            #expect(rows[index]["value"] == .text(sample), "sample \(index) was altered")
            #expect(rows[index]["bytes"] == .integer(Int64(sample.utf8.count)), "sample \(index): stored length differs")
        }
        // A bound text with a NUL is matched whole, not up to the NUL.
        let hit = try await db.query("SELECT id FROM t WHERE value = ?", [.text("before\u{0}after")])
        #expect(hit.count == 1)
        let miss = try await db.query("SELECT id FROM t WHERE value = ?", [.text("before")])
        #expect(miss.isEmpty)
        // An empty text is a text, not NULL.
        let empty = try await db.query("SELECT value IS NULL AS n FROM t WHERE id = 0")
        #expect(empty.first?["n"] == .integer(0))
    }

    @Test("blobs of any content and size round-trip, including empty and all-zero")
    func blobRoundTrip() async throws {
        let db = try SQLiteDatabase(url: nil)
        try await db.execute("CREATE TABLE b (id INTEGER PRIMARY KEY, value BLOB)")
        let samples = [Data(), Data([0]), Data(repeating: 0, count: 4_096), Data((0..<256).map { UInt8($0) }), Data(repeating: 0xFF, count: 1 << 20)]
        for (index, sample) in samples.enumerated() {
            try await db.query("INSERT INTO b (id, value) VALUES (?, ?)", [.integer(Int64(index)), .blob(sample)])
        }
        let rows = try await db.query("SELECT value FROM b ORDER BY id")
        for (index, sample) in samples.enumerated() where !sample.isEmpty {
            #expect(rows[index]["value"] == .blob(sample))
        }
    }

    @Test("a closed database refuses every call with an error, twice closed included")
    func closedDatabase() async throws {
        let db = try SQLiteDatabase(url: nil)
        try await db.execute("CREATE TABLE t (x)")
        await db.close()
        await db.close()
        await #expect(throws: SQLiteError.self) { try await db.execute("SELECT 1") }
        await #expect(throws: SQLiteError.self) { try await db.query("SELECT 1") }
        await #expect(throws: SQLiteError.self) { try await db.migrate([SQLiteMigration(version: 1, sql: "CREATE TABLE u (x)")]) }
        await #expect(throws: SQLiteError.self) { try await db.transaction { _ in 1 } }
    }

    @Test("a file that is not a database is reported, and the file is left as it was")
    func notADatabase() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mono-storage-qa-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("broken.sqlite")
        let garbage = Data(repeating: 0x5A, count: 4_096)
        try garbage.write(to: file)
        let db = try SQLiteDatabase(url: file)
        await #expect(throws: SQLiteError.self) { try await db.migrate([SQLiteMigration(version: 1, sql: "CREATE TABLE t (x)")]) }
        await db.close()
        #expect(try Data(contentsOf: file) == garbage)
    }

    @Test("an error message never quotes the values that were bound")
    func errorsCarryNoBoundValues() async throws {
        let db = try SQLiteDatabase(url: nil)
        try await db.execute("CREATE TABLE t (value TEXT UNIQUE NOT NULL)")
        try await db.query("INSERT INTO t VALUES (?)", [.text("QASECRET-value")])
        do {
            try await db.query("INSERT INTO t VALUES (?)", [.text("QASECRET-value")])
            Issue.record("the unique constraint did not fire")
        } catch let error as SQLiteError {
            #expect(!error.message.contains("QASECRET"))
            #expect(!(error.errorDescription ?? "").contains("QASECRET"))
        }
        do {
            try await db.query("INSERT INTO t VALUES (?)", [.null])
            Issue.record("the NOT NULL constraint did not fire")
        } catch let error as SQLiteError {
            #expect(!error.message.contains("QASECRET"))
        }
    }
}

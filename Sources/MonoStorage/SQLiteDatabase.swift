// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import SQLite3

public struct SQLiteError: Error, LocalizedError, Equatable {
    public let code: Int32
    public let message: String

    public init(code: Int32, message: String) {
        self.code = code
        self.message = message
    }

    public var errorDescription: String? { "SQLite error \(code): \(message)" }

    /// The primary result code, without the extended bits.
    public var primaryCode: Int32 { code & 0xFF }

    /// The file, its folder or its volume refuses writes (`SQLITE_READONLY`,
    /// `SQLITE_PERM`), or SQLite cannot create the files it needs next to
    /// the database (`SQLITE_CANTOPEN`).
    public var isWriteProtected: Bool {
        [SQLITE_READONLY, SQLITE_PERM, SQLITE_CANTOPEN].contains(primaryCode)
    }

    /// The volume has no room left (`SQLITE_FULL`).
    public var isDiskFull: Bool { primaryCode == SQLITE_FULL }
}

/// The file was written by a version of MONO that knows more than this one.
/// Nothing was changed in it.
public struct SQLiteNewerSchemaError: Error, Equatable {
    public let found: Int
    public let known: Int
}

public enum SQLiteValue: Equatable, Sendable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)
}

/// One schema change. Migrations run once, in ascending `version` order,
/// each inside its own transaction.
public struct SQLiteMigration: Sendable {
    public let version: Int
    public let sql: String
    /// Work SQL alone cannot express (rewriting existing rows in a new
    /// format). Runs after `sql`, in the same transaction: if it throws, the
    /// schema change is rolled back with it and the version stays untouched.
    public let transform: (@Sendable (isolated SQLiteDatabase) throws -> Void)?

    public init(
        version: Int,
        sql: String,
        transform: (@Sendable (isolated SQLiteDatabase) throws -> Void)? = nil
    ) {
        self.version = version
        self.sql = sql
        self.transform = transform
    }
}

/// A thin, serialised wrapper over the system SQLite library.
///
/// It is an actor: all statements run off the main thread, one at a time.
/// No feature writes to a database in iteration 01; the wrapper is here so
/// the first module that needs durable records (clipboard history) does not
/// have to invent its own storage. See docs/architecture.md.
public actor SQLiteDatabase {
    // Touched only from the actor and from deinit (which has exclusive access).
    private nonisolated(unsafe) var handle: OpaquePointer?
    public nonisolated let path: String

    /// Opens (creating if needed) the database at `url`, or an in-memory
    /// database when `url` is `nil`.
    public init(url: URL?) throws {
        let path = url?.path ?? ":memory:"
        self.path = path
        if let url {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
        }
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(path, &db, flags, nil)
        guard result == SQLITE_OK, let db else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open database"
            sqlite3_close(db)
            throw SQLiteError(code: result, message: message)
        }
        handle = db
        sqlite3_busy_timeout(db, 2_000)
        // WAL keeps readers and the writer from blocking each other and
        // survives a crash mid-write; foreign keys are off by default in SQLite.
        sqlite3_exec(db, "PRAGMA journal_mode = WAL; PRAGMA foreign_keys = ON;", nil, nil, nil)
    }

    deinit {
        sqlite3_close_v2(handle)
    }

    public func close() {
        sqlite3_close_v2(handle)
        handle = nil
    }

    /// Runs one or more statements that return no rows.
    public func execute(_ sql: String) throws {
        let db = try requireHandle()
        var errorMessage: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(db, sql, nil, nil, &errorMessage)
        if result != SQLITE_OK {
            let message = errorMessage.map { String(cString: $0) } ?? "unknown error"
            sqlite3_free(errorMessage)
            throw SQLiteError(code: result, message: message)
        }
    }

    /// Runs a single statement with bound parameters and returns its rows.
    @discardableResult
    public func query(_ sql: String, _ parameters: [SQLiteValue] = []) throws -> [[String: SQLiteValue]] {
        let db = try requireHandle()
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw lastError(db)
        }
        defer { sqlite3_finalize(statement) }

        // SQLITE_TRANSIENT: SQLite copies the bytes before the call returns.
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, parameter) in parameters.enumerated() {
            let index = Int32(offset + 1)
            let result: Int32
            switch parameter {
            case .null: result = sqlite3_bind_null(statement, index)
            case .integer(let value): result = sqlite3_bind_int64(statement, index, value)
            case .real(let value): result = sqlite3_bind_double(statement, index, value)
            case .text(let value):
                // The byte count is given: with -1 SQLite stops at the first
                // NUL character, and a text that contains one is cut there.
                var text = value
                result = text.withUTF8 { bytes in
                    bytes.withMemoryRebound(to: CChar.self) { characters in
                        // An empty buffer may have no address; "" is still a text, not NULL.
                        guard let base = characters.baseAddress else {
                            return sqlite3_bind_text(statement, index, "", 0, transient)
                        }
                        return sqlite3_bind_text(statement, index, base, Int32(characters.count), transient)
                    }
                }
            case .blob(let value):
                result = value.withUnsafeBytes { bytes in
                    sqlite3_bind_blob(statement, index, bytes.baseAddress, Int32(bytes.count), transient)
                }
            }
            guard result == SQLITE_OK else { throw lastError(db) }
        }

        var rows: [[String: SQLiteValue]] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else { throw lastError(db) }
            var row: [String: SQLiteValue] = [:]
            for column in 0..<sqlite3_column_count(statement) {
                let name = String(cString: sqlite3_column_name(statement, column))
                switch sqlite3_column_type(statement, column) {
                case SQLITE_INTEGER: row[name] = .integer(sqlite3_column_int64(statement, column))
                case SQLITE_FLOAT: row[name] = .real(sqlite3_column_double(statement, column))
                case SQLITE_TEXT:
                    // Read by length, for the same reason texts are bound by length.
                    if let bytes = sqlite3_column_text(statement, column) {
                        let count = Int(sqlite3_column_bytes(statement, column))
                        row[name] = .text(String(decoding: UnsafeBufferPointer(start: bytes, count: count), as: UTF8.self))
                    } else {
                        row[name] = .text("")
                    }
                case SQLITE_BLOB:
                    let count = Int(sqlite3_column_bytes(statement, column))
                    if let bytes = sqlite3_column_blob(statement, column), count > 0 {
                        row[name] = .blob(Data(bytes: bytes, count: count))
                    } else {
                        row[name] = .blob(Data())
                    }
                default: row[name] = .null
                }
            }
            rows.append(row)
        }
        return rows
    }

    /// Runs `body` in a transaction; rolls back if it throws.
    public func transaction<T: Sendable>(_ body: @Sendable (isolated SQLiteDatabase) throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let value = try body(self)
            try execute("COMMIT")
            return value
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    /// True when SQLite opened the file without write access. It does so
    /// silently: `sqlite3_open_v2` with `SQLITE_OPEN_READWRITE` falls back to
    /// a read-only connection when the file is write-protected, and the
    /// first sign is then a failing `INSERT`.
    public func isReadOnly() throws -> Bool {
        sqlite3_db_readonly(try requireHandle(), "main") == 1
    }

    /// Takes and releases the write lock without changing anything. Throws
    /// when the database cannot be written right now: read-only file or
    /// folder, no room for the log, a lock held elsewhere past the timeout.
    public func verifyWritable() throws {
        if try isReadOnly() {
            throw SQLiteError(code: SQLITE_READONLY, message: "attempt to write a readonly database")
        }
        try execute("BEGIN IMMEDIATE")
        try execute("ROLLBACK")
    }

    /// The schema version recorded in the file (`PRAGMA user_version`).
    public func schemaVersion() throws -> Int {
        guard case .integer(let version)? = try query("PRAGMA user_version").first?["user_version"] else { return 0 }
        return Int(version)
    }

    /// Applies every migration newer than the recorded schema version.
    /// A failing migration is rolled back and leaves the version untouched.
    /// A schema newer than every migration is refused, untouched: writing by
    /// the old rules in a file of the new ones loses what they added.
    /// Returns the resulting schema version.
    @discardableResult
    public func migrate(_ migrations: [SQLiteMigration]) throws -> Int {
        var current = try schemaVersion()
        let known = migrations.map(\.version).max() ?? 0
        guard current <= known else { throw SQLiteNewerSchemaError(found: current, known: known) }
        for migration in migrations.sorted(by: { $0.version < $1.version }) where migration.version > current {
            try transaction { db in
                try db.execute(migration.sql)
                try migration.transform?(db)
                try db.execute("PRAGMA user_version = \(migration.version)")
            }
            current = migration.version
            MonoLog.storage.info("database migrated to schema \(current)")
        }
        return current
    }

    private func requireHandle() throws -> OpaquePointer {
        guard let handle else { throw SQLiteError(code: SQLITE_MISUSE, message: "database is closed") }
        return handle
    }

    private func lastError(_ db: OpaquePointer) -> SQLiteError {
        SQLiteError(code: sqlite3_errcode(db), message: String(cString: sqlite3_errmsg(db)))
    }
}

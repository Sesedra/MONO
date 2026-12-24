// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CryptoKit
import Foundation
import ImageIO
import MonoCore
import MonoStorage
import UniformTypeIdentifiers

/// Automatic pruning rules. Favourites are never pruned.
public struct ClipboardRetentionPolicy: Equatable, Sendable {
    /// Most items kept, favourites not counted.
    public var maxItems: Int
    /// Items not used for longer than this are removed. `nil` keeps them forever.
    public var maxAge: TimeInterval?
    /// Most bytes of content kept, favourites not counted.
    public var maxTotalBytes: Int

    public init(maxItems: Int = 500, maxAge: TimeInterval? = 30 * 86_400, maxTotalBytes: Int = 250 * 1024 * 1024) {
        self.maxItems = maxItems
        self.maxAge = maxAge
        self.maxTotalBytes = maxTotalBytes
    }
}

public struct ClipboardInsertResult: Equatable, Sendable {
    public let id: Int64
    public let kind: ClipboardContentKind
    /// `false` when the content was already in the history and moved to the top.
    public let isNew: Bool
}

public enum ClipboardStoreError: Error, LocalizedError, Equatable {
    case imageTooLarge
    case unreadableImage
    case emptyContent
    case writeFailed
    /// The database, its folder or its volume refuses writes.
    case readOnly
    /// The volume has no room left.
    case diskFull
    /// The file is there but is not a readable history.
    case damaged
    /// Written by a newer version of MONO. Left exactly as it is.
    case newerVersion
    /// The folder or the database could not be created or opened.
    case storageUnavailable

    // No message quotes a path: the module manager logs a start failure as
    // public text, and the folder's path contains the account name.
    public var errorDescription: String? {
        switch self {
        case .imageTooLarge: "The image is larger than the limit."
        case .unreadableImage: "The image could not be decoded."
        case .emptyContent: "There is nothing to store."
        case .writeFailed: "The item could not be written to the history."
        case .readOnly: "The clipboard history is read-only: nothing new can be recorded. Check the permissions of MONO's data folder."
        case .diskFull: "The disk is full: nothing new can be recorded in the clipboard history."
        case .damaged: "The clipboard history file is damaged. Clear the history to start again."
        case .newerVersion: "The clipboard history was written by a newer version of MONO. Update MONO to use it: nothing in it was changed."
        case .storageUnavailable: "The clipboard history could not be opened."
        }
    }

    /// True for the refusals that say something about the content, not about
    /// the storage: the history is as healthy after them as before.
    var concernsContentOnly: Bool {
        switch self {
        case .imageTooLarge, .unreadableImage, .emptyContent: true
        case .writeFailed, .readOnly, .diskFull, .damaged, .newerVersion, .storageUnavailable: false
        }
    }
}

/// Whether the history can be written, as of the last write that was tried.
///
/// The module reports "running" as soon as the store opens. This is what
/// lets it say the truth afterwards: a folder that turned read-only or a
/// full disk makes every capture fail, and without this state the only
/// trace was one log line per copy.
public enum ClipboardStoreHealth: String, Equatable, Sendable {
    case healthy
    /// Writes are refused: the file, the folder or the volume is read-only.
    case readOnly
    case diskFull
    /// Writes fail for another reason (I/O error, damaged file).
    case failing

    public var canStore: Bool { self == .healthy }
}

/// The clipboard history on disk: one SQLite database and one folder of
/// image files, both inside the directory given at creation.
///
/// It is an actor, so every statement and every file operation runs off the
/// main thread. Deleting can be checked in the store's own files:
/// `secure_delete` zeroes freed pages, the full-text index removes tokens
/// instead of marking them, and the write-ahead log is truncated after every
/// deletion. That is all it is. It is not a secure erase: the blocks that
/// held the content before, snapshots and backups are out of reach. See
/// docs/clipboard.md, "What deleting guarantees, and what it does not".
public actor ClipboardStore {
    public nonisolated let directory: URL
    public nonisolated let databaseURL: URL
    public nonisolated let blobDirectory: URL
    private let db: SQLiteDatabase

    /// Outcome of the last write that was tried. Starts healthy: opening
    /// already proved the database takes the write lock.
    public private(set) var health = ClipboardStoreHealth.healthy
    /// Writes that failed since the store was opened, for diagnostics.
    public private(set) var failedWriteCount = 0
    /// Called (off the main thread) each time `health` changes.
    private var healthObserver: (@Sendable (ClipboardStoreHealth) -> Void)?
    /// Called (off the main thread) after an item removed itself at its deadline.
    private var expiryObserver: (@Sendable () -> Void)?
    /// One sleeping task per item that has a deadline, cancelled on close.
    private var expiryTasks: [Int64: Task<Void, Never>] = [:]
    /// Blob files written by an insert whose row is not committed yet.
    private var pendingBlobNames = Set<String>()

    static let databaseFileName = "clipboard.sqlite"
    static let blobFolderName = "blobs"
    static let thumbnailPixelSize = 256

    private static let deleteTrigger = """
    CREATE TRIGGER items_ad AFTER DELETE ON items BEGIN
        INSERT INTO items_fts(items_fts, rowid, text, source_name) VALUES ('delete', old.id, old.text, old.source_name);
    END;
    """

    static let migrations: [SQLiteMigration] = [
        SQLiteMigration(version: 1, sql: """
        CREATE TABLE items (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            kind TEXT NOT NULL,
            hash TEXT NOT NULL UNIQUE,
            text TEXT NOT NULL DEFAULT '',
            preview TEXT NOT NULL DEFAULT '',
            detail TEXT,
            byte_count INTEGER NOT NULL DEFAULT 0,
            blob_name TEXT,
            blob_type TEXT,
            width INTEGER,
            height INTEGER,
            file_count INTEGER NOT NULL DEFAULT 0,
            source_bundle_id TEXT,
            source_name TEXT NOT NULL DEFAULT '',
            created_at REAL NOT NULL,
            used_at REAL NOT NULL,
            favourite INTEGER NOT NULL DEFAULT 0,
            use_count INTEGER NOT NULL DEFAULT 1
        );
        CREATE INDEX items_recent ON items(used_at DESC, id DESC);
        CREATE INDEX items_kind_recent ON items(kind, used_at DESC, id DESC);
        CREATE INDEX items_favourite_recent ON items(favourite, used_at DESC, id DESC);
        CREATE TABLE rich (
            item_id INTEGER PRIMARY KEY REFERENCES items(id) ON DELETE CASCADE,
            rtf BLOB,
            html BLOB
        );
        CREATE VIRTUAL TABLE items_fts USING fts5(
            text, source_name,
            content='items', content_rowid='id',
            tokenize='unicode61 remove_diacritics 2',
            prefix='2 3 4'
        );
        INSERT INTO items_fts(items_fts, rank) VALUES ('secure-delete', 1);
        CREATE TRIGGER items_ai AFTER INSERT ON items BEGIN
            INSERT INTO items_fts(rowid, text, source_name) VALUES (new.id, new.text, new.source_name);
        END;
        \(deleteTrigger)
        """),
        // 2: file lists get their own column, one JSON array per row, because
        //    a path may contain a line break and the `text` column joins paths
        //    with one (QA-C7). `text` stays as it was: it is what the index
        //    and the previews read. `expires_at` is the deadline of an item
        //    that removes itself (one-time codes).
        SQLiteMigration(version: 2, sql: """
        ALTER TABLE items ADD COLUMN file_list TEXT;
        ALTER TABLE items ADD COLUMN expires_at REAL;
        CREATE INDEX items_expiry ON items(expires_at) WHERE expires_at IS NOT NULL;
        """, transform: { db in
            // Rows written by schema 1 are converted with the rule that read
            // them until now, so each keeps exactly the paths it gave back
            // before. A path with a line break stored by schema 1 was already
            // split in two when it was written; that cannot be undone.
            let rows = try db.query("SELECT id, text FROM items WHERE kind = 'file' AND file_list IS NULL")
            for row in rows {
                guard let id = row.int64("id"), let text = row.string("text") else { continue }
                try db.query(
                    "UPDATE items SET file_list = ? WHERE id = ?",
                    [.text(ClipboardStore.encodeFileList(ClipboardStore.legacyFileList(text))), .integer(id)]
                )
            }
        }),
    ]

    /// Opens the history in `directory`, creating it if needed. Throws when
    /// the database cannot be opened or is not a database.
    public init(directory: URL) async throws {
        self.directory = directory
        databaseURL = directory.appendingPathComponent(Self.databaseFileName)
        blobDirectory = directory.appendingPathComponent(Self.blobFolderName, isDirectory: true)

        let fileManager = FileManager.default
        // Readable by the user only; other accounts on this Mac see nothing.
        let ownerOnly: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        do {
            try fileManager.createDirectory(at: blobDirectory, withIntermediateDirectories: true, attributes: ownerOnly)
        } catch {
            // Foundation's message quotes the path; ours does not.
            let failure = Self.classify(error)
            throw failure == .writeFailed ? ClipboardStoreError.storageUnavailable : failure
        }
        try? fileManager.setAttributes(ownerOnly, ofItemAtPath: directory.path)
        try? fileManager.setAttributes(ownerOnly, ofItemAtPath: blobDirectory.path)
        // Keep the history out of Time Machine and other backups that honour the flag.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folder = directory
        try? folder.setResourceValues(values)

        do {
            db = try SQLiteDatabase(url: databaseURL)
        } catch {
            throw Self.openFailure(error)
        }
        do {
            // `secure_delete`, `synchronous` and `temp_store` are per
            // connection. NORMAL is safe with the write-ahead log: a power cut
            // can lose the last copy, never corrupt the file. MEMORY keeps
            // SQLite's temporary structures (sorts, the copy `VACUUM` builds)
            // out of temporary files, which nothing would zero.
            try await db.execute("""
            PRAGMA secure_delete = ON; PRAGMA synchronous = NORMAL; PRAGMA foreign_keys = ON; PRAGMA temp_store = MEMORY;
            """)
            try await db.migrate(Self.migrations)
            // SQLite opens a write-protected file read-only without a word,
            // and the module would then report "running" while every capture
            // fails (QA-C8). Taking the write lock once says so now.
            try await db.verifyWritable()
        } catch {
            await db.close()
            throw Self.openFailure(error)
        }
        guard fileManager.isWritableFile(atPath: blobDirectory.path) else {
            await db.close()
            throw ClipboardStoreError.readOnly
        }
        for name in [Self.databaseFileName, Self.databaseFileName + "-wal", Self.databaseFileName + "-shm"] {
            try? fileManager.setAttributes(
                [.posixPermissions: 0o600], ofItemAtPath: directory.appendingPathComponent(name).path
            )
        }
        // Left by a crash between writing an image and committing its row.
        await removeOrphanedBlobs()
        // Deadlines that passed while MONO was not running, then a timer for
        // each one still ahead.
        _ = try? await purgeExpired(now: Date())
        await scheduleStoredExpiries()
    }

    deinit {
        for task in expiryTasks.values { task.cancel() }
    }

    public func close() async {
        for task in expiryTasks.values { task.cancel() }
        expiryTasks.removeAll()
        try? await db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        await db.close()
    }

    // MARK: Health

    /// Tells `observer` each time `health` changes, from the store's own
    /// executor. Pass `nil` to stop.
    public func setHealthObserver(_ observer: (@Sendable (ClipboardStoreHealth) -> Void)?) {
        healthObserver = observer
    }

    /// Tells `observer` after an item removed itself at its deadline, so that
    /// summaries held elsewhere can be refreshed. Pass `nil` to stop.
    public func setExpiryObserver(_ observer: (@Sendable () -> Void)?) {
        expiryObserver = observer
    }

    /// Tries the write lock again and updates `health`: the way back to
    /// `healthy` after the user repaired the folder, without waiting for the
    /// next copy.
    @discardableResult
    public func recheckHealth() async -> ClipboardStoreHealth {
        do {
            try await db.verifyWritable()
            guard FileManager.default.isWritableFile(atPath: blobDirectory.path) else {
                throw ClipboardStoreError.readOnly
            }
            setHealth(.healthy)
        } catch {
            _ = noteFailure(error)
        }
        return health
    }

    private func setHealth(_ value: ClipboardStoreHealth) {
        guard health != value else { return }
        health = value
        // The state only: never a path, never content.
        ClipboardLog.logger.notice("history storage is now \(value.rawValue, privacy: .public)")
        healthObserver?(value)
    }

    /// Records a failed write and returns the error to throw: one of
    /// `ClipboardStoreError`'s cases, whatever the layer that failed.
    private func noteFailure(_ error: any Error) -> ClipboardStoreError {
        let failure = Self.classify(error)
        guard !failure.concernsContentOnly else { return failure }
        failedWriteCount += 1
        switch failure {
        case .readOnly: setHealth(.readOnly)
        case .diskFull: setHealth(.diskFull)
        default: setHealth(.failing)
        }
        return failure
    }

    /// Runs one write and keeps `health` in step with its outcome.
    @discardableResult
    private func tracked<T: Sendable>(_ write: () async throws -> T) async throws -> T {
        do {
            let value = try await write()
            setHealth(.healthy)
            return value
        } catch {
            throw noteFailure(error)
        }
    }

    static func classify(_ error: any Error) -> ClipboardStoreError {
        if let failure = error as? ClipboardStoreError { return failure }
        if let failure = error as? SQLiteError {
            if failure.isWriteProtected { return .readOnly }
            if failure.isDiskFull { return .diskFull }
            return .writeFailed
        }
        let cocoa = error as NSError
        if cocoa.domain == NSCocoaErrorDomain {
            switch cocoa.code {
            case NSFileWriteNoPermissionError, NSFileWriteVolumeReadOnlyError: return .readOnly
            case NSFileWriteOutOfSpaceError: return .diskFull
            default: break
            }
        }
        let posix = (cocoa.domain == NSPOSIXErrorDomain ? cocoa : cocoa.userInfo[NSUnderlyingErrorKey] as? NSError)
        if let posix, posix.domain == NSPOSIXErrorDomain {
            switch Int32(posix.code) {
            case EACCES, EPERM, EROFS: return .readOnly
            case ENOSPC, EDQUOT: return .diskFull
            default: break
            }
        }
        return .writeFailed
    }

    /// What a failure to open means for the user. A file that is not a
    /// database keeps SQLite's own error, which names no path.
    private static func openFailure(_ error: any Error) -> any Error {
        if error is SQLiteNewerSchemaError { return ClipboardStoreError.newerVersion }
        if let failure = error as? SQLiteError {
            if failure.isWriteProtected { return ClipboardStoreError.readOnly }
            if failure.isDiskFull { return ClipboardStoreError.diskFull }
            if [11, 26].contains(failure.primaryCode) { return ClipboardStoreError.damaged } // SQLITE_CORRUPT, SQLITE_NOTADB
            return failure
        }
        let failure = classify(error)
        return failure == .writeFailed ? ClipboardStoreError.storageUnavailable : failure
    }

    // MARK: Writing

    /// Stores `content`, or moves the identical item to the top when it is
    /// already there. Images larger than `maxImageBytes` once encoded are refused.
    public func insert(
        _ content: ClipboardContent,
        source: ClipboardSourceApp? = nil,
        at date: Date = Date(),
        maxImageBytes: Int? = nil
    ) async throws -> ClipboardInsertResult {
        let now = date.timeIntervalSince1970
        let lifetime = content.expiresAfter.flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
        let deadline = lifetime.map { now + $0 }
        let result = try await tracked {
            try await self.write(content, source: source, now: now, deadline: deadline, maxImageBytes: maxImageBytes)
        }
        if let lifetime, let stamp = try? await storedDeadline(of: result.id) {
            scheduleExpiry(of: result.id, stamp: stamp, after: lifetime)
        } else {
            // Copied again as an ordinary item: its deadline, if it had one, is gone.
            expiryTasks.removeValue(forKey: result.id)?.cancel()
        }
        return result
    }

    private func write(
        _ content: ClipboardContent,
        source: ClipboardSourceApp?,
        now: Double,
        deadline: Double?,
        maxImageBytes: Int?
    ) async throws -> ClipboardInsertResult {
        var row = try Row(content)
        // Image files this call put on disk. They are written before the row
        // (a row must never point at a missing file), so every way out of
        // this function that does not commit the row must take them back:
        // otherwise they stay, unknown to the database, and "delete" never
        // reaches them (QA-C11).
        var written: [String] = []

        if case .image(let data, let typeIdentifier) = content.body {
            if let existing = try await touchExisting(hash: row.hash, kind: content.kind, now: now, deadline: deadline) { return existing }
            let prepared = try Self.prepareImage(data, typeIdentifier: typeIdentifier)
            if let maxImageBytes, prepared.data.count > maxImageBytes { throw ClipboardStoreError.imageTooLarge }
            let name = String(row.hash.prefix(32)) + "." + prepared.fileExtension
            let thumbnailName = Self.thumbnailName(for: name)
            pendingBlobNames.formUnion([name, thumbnailName])
            do {
                try writeBlob(prepared.data, name: name)
                written.append(name)
                if let thumbnail = prepared.thumbnail {
                    try writeBlob(thumbnail, name: thumbnailName)
                    written.append(thumbnailName)
                }
            } catch {
                await discardUncommittedBlobs(written, blobName: name)
                throw error
            }
            row.blobName = name
            row.blobType = prepared.typeIdentifier
            row.width = prepared.width
            row.height = prepared.height
            row.byteCount = prepared.data.count
        }

        let values = row
        let kind = content.kind
        let sourceID = source?.bundleID
        let sourceName = source?.name ?? ""
        let rtf = content.rtf
        let html = content.html
        do {
            let result = try await db.transaction { db -> ClipboardInsertResult in
                if let existing = try Self.touch(db, hash: values.hash, kind: kind, now: now, deadline: deadline) { return existing }
                let inserted = try db.query(
                    """
                    INSERT INTO items (kind, hash, text, preview, detail, byte_count, blob_name, blob_type, width, height,
                                       file_count, source_bundle_id, source_name, created_at, used_at, file_list, expires_at)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) RETURNING id
                    """,
                    [
                        .text(kind.rawValue), .text(values.hash), .text(values.text), .text(values.preview),
                        values.detail.map(SQLiteValue.text) ?? .null, .integer(Int64(values.byteCount)),
                        values.blobName.map(SQLiteValue.text) ?? .null, values.blobType.map(SQLiteValue.text) ?? .null,
                        values.width.map { .integer(Int64($0)) } ?? .null, values.height.map { .integer(Int64($0)) } ?? .null,
                        .integer(Int64(values.fileCount)), sourceID.map(SQLiteValue.text) ?? .null, .text(sourceName),
                        .real(now), .real(now),
                        values.fileList.map(SQLiteValue.text) ?? .null, deadline.map(SQLiteValue.real) ?? .null,
                    ]
                )
                guard case .integer(let id)? = inserted.first?["id"] else {
                    throw ClipboardStoreError.writeFailed
                }
                if rtf != nil || html != nil {
                    try db.query(
                        "INSERT INTO rich (item_id, rtf, html) VALUES (?, ?, ?)",
                        [.integer(id), rtf.map(SQLiteValue.blob) ?? .null, html.map(SQLiteValue.blob) ?? .null]
                    )
                }
                return ClipboardInsertResult(id: id, kind: kind, isNew: true)
            }
            pendingBlobNames.subtract(written)
            return result
        } catch {
            await discardUncommittedBlobs(written, blobName: values.blobName)
            throw error
        }
    }

    /// Removes image files whose row was not committed, unless a committed
    /// row turns out to use them. When the database cannot even answer that,
    /// the files are left for `removeOrphanedBlobs()` at the next opening
    /// rather than risk deleting an image a row still points at.
    private func discardUncommittedBlobs(_ names: [String], blobName: String?) async {
        defer { pendingBlobNames.subtract(names) }
        guard !names.isEmpty else { return }
        if let blobName {
            guard let rows = try? await db.query("SELECT 1 AS used FROM items WHERE blob_name = ? LIMIT 1", [.text(blobName)]),
                  rows.isEmpty
            else { return }
        }
        for name in names {
            try? FileManager.default.removeItem(at: blobDirectory.appendingPathComponent(name))
        }
    }

    /// Removes every file of the image folder that no row points at: what a
    /// crash, a power cut or a failed deletion left behind. Returns how many
    /// files went. Runs when the store opens.
    @discardableResult
    func removeOrphanedBlobs() async -> Int {
        // No answer from the database, no deletion.
        guard let rows = try? await db.query("SELECT blob_name FROM items WHERE blob_name IS NOT NULL") else { return 0 }
        var known = pendingBlobNames
        for name in rows.compactMap({ $0.string("blob_name") }) {
            known.insert(name)
            known.insert(Self.thumbnailName(for: name))
        }
        let fileManager = FileManager.default
        var removed = 0
        for name in (try? fileManager.contentsOfDirectory(atPath: blobDirectory.path)) ?? [] where !known.contains(name) {
            if (try? fileManager.removeItem(at: blobDirectory.appendingPathComponent(name))) != nil { removed += 1 }
        }
        if removed > 0 { ClipboardLog.logger.info("removed \(removed) image file(s) no item pointed at") }
        return removed
    }

    /// Moves an item to the top because the user copied it again from MONO.
    public func markUsed(_ id: Int64, at date: Date = Date()) async throws {
        try await tracked {
            try await self.db.query(
                "UPDATE items SET used_at = ?, use_count = use_count + 1 WHERE id = ?",
                [.real(date.timeIntervalSince1970), .integer(id)]
            )
        }
    }

    /// A favourite is kept until the user removes it: making an item a
    /// favourite also cancels its deadline, for good.
    public func setFavourite(_ id: Int64, _ isFavourite: Bool) async throws {
        try await tracked {
            if isFavourite {
                try await self.db.query("UPDATE items SET favourite = 1, expires_at = NULL WHERE id = ?", [.integer(id)])
            } else {
                try await self.db.query("UPDATE items SET favourite = 0 WHERE id = ?", [.integer(id)])
            }
        }
        if isFavourite {
            expiryTasks.removeValue(forKey: id)?.cancel()
        }
    }

    // MARK: Reading

    /// One page of the history, most recently used first. Pass the `cursor`
    /// of the last item of the previous page to get the next one.
    public func page(
        _ query: ClipboardQuery = ClipboardQuery(),
        after cursor: ClipboardCursor? = nil,
        limit: Int = 50,
        now: Date = Date()
    ) async throws -> [ClipboardItem] {
        if let kinds = query.kinds, kinds.isEmpty { return [] }
        // An item past its deadline is never listed, even in the instants
        // before its timer removes it.
        var conditions: [String] = ["(expires_at IS NULL OR expires_at > ?)"]
        var parameters: [SQLiteValue] = [.real(now.timeIntervalSince1970)]

        let needle = query.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !needle.isEmpty {
            if let match = Self.matchExpression(for: needle) {
                conditions.append("id IN (SELECT rowid FROM items_fts WHERE items_fts MATCH ?)")
                parameters.append(.text(match))
            } else {
                // Punctuation only ("#", "://"): the index has no token for it.
                conditions.append("preview LIKE ? ESCAPE '\\'")
                let escaped = needle
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "%", with: "\\%")
                    .replacingOccurrences(of: "_", with: "\\_")
                parameters.append(.text("%\(escaped)%"))
            }
        }
        if let kinds = query.kinds {
            conditions.append("kind IN (\(kinds.map { _ in "?" }.joined(separator: ", ")))")
            parameters += kinds.map { .text($0.rawValue) }
        }
        if query.favouritesOnly { conditions.append("favourite = 1") }
        if let cursor {
            conditions.append("(used_at < ? OR (used_at = ? AND id < ?))")
            parameters += [.real(cursor.usedAt), .real(cursor.usedAt), .integer(cursor.id)]
        }
        parameters.append(.integer(Int64(max(1, limit))))

        let filter = conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND ")
        let rows = try await db.query(
            "SELECT \(Self.itemColumns) FROM items \(filter) ORDER BY used_at DESC, id DESC LIMIT ?", parameters
        )
        return rows.compactMap(Self.item)
    }

    public func item(_ id: Int64, now: Date = Date()) async throws -> ClipboardItem? {
        try await db.query(
            "SELECT \(Self.itemColumns) FROM items WHERE id = ? AND (expires_at IS NULL OR expires_at > ?)",
            [.integer(id), .real(now.timeIntervalSince1970)]
        ).first.flatMap(Self.item)
    }

    /// The full content of an item, to write it back to the pasteboard.
    /// `nil` for an item past its deadline.
    public func content(_ id: Int64, now: Date = Date()) async throws -> ClipboardContent? {
        let rows = try await db.query(
            """
            SELECT kind, text, detail, blob_name, blob_type, file_list FROM items
            WHERE id = ? AND (expires_at IS NULL OR expires_at > ?)
            """,
            [.integer(id), .real(now.timeIntervalSince1970)]
        )
        guard let row = rows.first,
              let kind = row.string("kind").flatMap(ClipboardContentKind.init(rawValue:))
        else { return nil }
        let text = row.string("text") ?? ""
        switch kind {
        case .image:
            guard let name = row.string("blob_name"), let type = row.string("blob_type"),
                  let data = try? Data(contentsOf: blobDirectory.appendingPathComponent(name))
            else { return nil }
            return ClipboardContent(kind: kind, body: .image(data, typeIdentifier: type))
        case .file:
            // The list has its own column since schema 2. The fallback reads
            // a row the migration could not convert, as schema 1 did.
            let paths = row.string("file_list").flatMap(Self.decodeFileList) ?? Self.legacyFileList(text)
            return ClipboardContent(kind: kind, body: .files(paths))
        case .text, .link, .color:
            var content = ClipboardContent(kind: kind, body: .text(text), detail: row.string("detail"))
            if let rich = try await db.query("SELECT rtf, html FROM rich WHERE item_id = ?", [.integer(id)]).first {
                content.rtf = rich.data("rtf")
                content.html = rich.data("html")
            }
            return content
        }
    }

    /// Encoded thumbnail of an image item, if one was generated.
    public func thumbnailData(forBlob name: String) -> Data? {
        try? Data(contentsOf: blobDirectory.appendingPathComponent(Self.thumbnailName(for: name)))
    }

    public func count(now: Date = Date()) async throws -> Int {
        try await db.query(
            "SELECT COUNT(*) AS n FROM items WHERE expires_at IS NULL OR expires_at > ?",
            [.real(now.timeIntervalSince1970)]
        ).first?.int("n") ?? 0
    }

    // MARK: Deleting

    /// Removes one item: its row, its rich data, its index entries and its files.
    public func delete(_ id: Int64) async throws {
        try await delete(ids: [id])
    }

    /// Removes everything, favourites included, and compacts the file so that
    /// no freed page is left behind.
    public func clear() async throws {
        for task in expiryTasks.values { task.cancel() }
        expiryTasks.removeAll()
        let trigger = Self.deleteTrigger
        try await tracked {
            try await self.db.transaction { db in
                try db.execute("DELETE FROM rich")
                // Without the trigger SQLite truncates the table instead of
                // visiting each row; the index is then emptied in one command.
                try db.execute("DROP TRIGGER IF EXISTS items_ad")
                try db.execute("DELETE FROM items")
                try db.execute("INSERT INTO items_fts(items_fts) VALUES ('delete-all')")
                try db.execute(trigger)
            }
            try await self.db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
            try await self.db.execute("VACUUM")
            try await self.db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        }

        // Everything in the image folder goes, files no row knew included.
        let fileManager = FileManager.default
        for file in (try? fileManager.contentsOfDirectory(at: blobDirectory, includingPropertiesForKeys: nil)) ?? [] {
            try? fileManager.removeItem(at: file)
        }
        ClipboardLog.logger.info("history cleared")
    }

    // MARK: Items with a deadline

    /// Removes the items whose deadline has passed. Returns how many went.
    @discardableResult
    public func purgeExpired(now: Date = Date()) async throws -> Int {
        let rows = try await db.query(
            "SELECT id FROM items WHERE expires_at IS NOT NULL AND expires_at <= ?", [.real(now.timeIntervalSince1970)]
        )
        let ids = rows.compactMap { $0.int64("id") }
        guard !ids.isEmpty else { return 0 }
        try await delete(ids: ids)
        // The count only: what expired was by definition sensitive.
        ClipboardLog.logger.info("removed \(ids.count) item(s) past their deadline")
        return ids.count
    }

    /// The earliest deadline still ahead, for whoever wants to refresh a
    /// summary at that moment. `nil` when no item has one.
    public func nextExpiry() async throws -> Date? {
        let row = try await db.query("SELECT MIN(expires_at) AS next FROM items WHERE expires_at IS NOT NULL").first
        return row?.double("next").map(Date.init(timeIntervalSince1970:))
    }

    private func storedDeadline(of id: Int64) async throws -> Double? {
        try await db.query("SELECT expires_at FROM items WHERE id = ?", [.integer(id)]).first?.double("expires_at")
    }

    /// One-shot: sleeps until the deadline, then removes the item if it
    /// still carries that same deadline (copying the content again moves it;
    /// making the item a favourite cancels it). The continuous clock keeps
    /// counting while the Mac sleeps, so a deadline that passed during sleep
    /// is honoured at wake.
    private func scheduleExpiry(of id: Int64, stamp: Double, after seconds: TimeInterval) {
        expiryTasks[id]?.cancel()
        expiryTasks[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, seconds)))
            guard !Task.isCancelled else { return }
            await self?.expire(id, stamp: stamp)
        }
    }

    private func expire(_ id: Int64, stamp: Double) async {
        expiryTasks[id] = nil
        guard let rows = try? await db.query(
            "SELECT id FROM items WHERE id = ? AND expires_at = ? AND favourite = 0", [.integer(id), .real(stamp)]
        ), !rows.isEmpty else { return }
        guard (try? await delete(ids: [id])) != nil else { return }
        ClipboardLog.logger.info("removed 1 item at its deadline")
        expiryObserver?()
    }

    /// After opening: a timer for each deadline stored by an earlier run.
    private func scheduleStoredExpiries() async {
        guard let rows = try? await db.query("SELECT id, expires_at FROM items WHERE expires_at IS NOT NULL") else { return }
        let now = Date().timeIntervalSince1970
        for row in rows {
            guard let id = row.int64("id"), let stamp = row.double("expires_at") else { continue }
            scheduleExpiry(of: id, stamp: stamp, after: stamp - now)
        }
    }

    /// Applies the retention rules. Returns how many items were removed.
    @discardableResult
    public func prune(_ policy: ClipboardRetentionPolicy, now: Date = Date()) async throws -> Int {
        var doomed = Set<Int64>()
        // Deadlines first: they apply whatever the retention settings say.
        let expired = try await db.query(
            "SELECT id FROM items WHERE expires_at IS NOT NULL AND expires_at <= ?", [.real(now.timeIntervalSince1970)]
        )
        doomed.formUnion(expired.compactMap { $0.int64("id") })
        if let maxAge = policy.maxAge {
            let cutoff = now.timeIntervalSince1970 - maxAge
            let rows = try await db.query("SELECT id FROM items WHERE favourite = 0 AND used_at < ?", [.real(cutoff)])
            doomed.formUnion(rows.compactMap { $0.int64("id") })
        }
        let overflow = try await db.query(
            "SELECT id FROM items WHERE favourite = 0 ORDER BY used_at DESC, id DESC LIMIT -1 OFFSET ?",
            [.integer(Int64(max(0, policy.maxItems)))]
        )
        doomed.formUnion(overflow.compactMap { $0.int64("id") })

        let total = try await db.query("SELECT COALESCE(SUM(byte_count), 0) AS n FROM items WHERE favourite = 0").first?.int("n") ?? 0
        if total > policy.maxTotalBytes {
            // Newest first: keep while the budget lasts, drop the rest.
            var kept = 0
            let rows = try await db.query("SELECT id, byte_count FROM items WHERE favourite = 0 ORDER BY used_at DESC, id DESC")
            for row in rows {
                guard let id = row.int64("id"), !doomed.contains(id) else { continue }
                kept += row.int("byte_count") ?? 0
                if kept > policy.maxTotalBytes { doomed.insert(id) }
            }
        }
        guard !doomed.isEmpty else { return 0 }
        try await delete(ids: Array(doomed))
        ClipboardLog.logger.info("retention removed \(doomed.count) item(s)")
        return doomed.count
    }

    // MARK: Measuring

    /// Bytes used on disk by the history folder (database, log and images).
    public nonisolated static func diskUsage(of directory: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(keys)) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: keys)
            if values?.isRegularFile == true { total += Int64(values?.fileSize ?? 0) }
        }
        return total
    }

    /// Removes the history folder without opening the database. Used when the
    /// module is not running.
    ///
    /// Only what the store itself creates is deleted (the database, its log
    /// files and the blob folder); the folder goes too when nothing else is
    /// in it. A wrong path can therefore not take unrelated files with it.
    public nonisolated static func eraseDirectory(_ directory: URL) throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: directory.path) else { return }
        // "-journal" exists only if the file was ever used outside the
        // write-ahead mode this store sets; it would hold page images too.
        let owned = [
            databaseFileName, databaseFileName + "-wal", databaseFileName + "-shm", databaseFileName + "-journal",
            blobFolderName,
        ]
        for name in owned {
            let url = directory.appendingPathComponent(name)
            if fileManager.fileExists(atPath: url.path) { try fileManager.removeItem(at: url) }
        }
        let remaining = try fileManager.contentsOfDirectory(atPath: directory.path).filter { $0 != ".DS_Store" }
        if remaining.isEmpty { try fileManager.removeItem(at: directory) }
    }

    // MARK: Search expression

    /// Builds an FTS5 expression where every word must match as a prefix.
    /// Returns `nil` when the text holds nothing the tokenizer would index.
    static func matchExpression(for text: String) -> String? {
        // Control characters separate words too. A NUL in particular would
        // end the expression where SQLite reads it, inside a quoted term.
        let terms = text.split(whereSeparator: { character in
            character.isWhitespace || character.unicodeScalars.contains { $0.properties.generalCategory == .control }
        })
            .filter { $0.contains(where: { $0.isLetter || $0.isNumber }) }
            .map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"*" }
        return terms.isEmpty ? nil : terms.joined(separator: " ")
    }

    // MARK: Internals

    private static let itemColumns = """
    id, kind, preview, detail, byte_count, blob_name, width, height, file_count,
    source_bundle_id, source_name, created_at, used_at, favourite, expires_at
    """

    private static func item(_ row: [String: SQLiteValue]) -> ClipboardItem? {
        guard let id = row.int64("id"),
              let kind = row.string("kind").flatMap(ClipboardContentKind.init(rawValue:))
        else { return nil }
        let sourceName = row.string("source_name") ?? ""
        return ClipboardItem(
            id: id,
            kind: kind,
            preview: row.string("preview") ?? "",
            detail: row.string("detail"),
            byteCount: row.int("byte_count") ?? 0,
            pixelWidth: row.int("width"),
            pixelHeight: row.int("height"),
            fileCount: row.int("file_count") ?? 0,
            blobName: row.string("blob_name"),
            sourceBundleID: row.string("source_bundle_id"),
            sourceName: sourceName.isEmpty ? nil : sourceName,
            createdAt: Date(timeIntervalSince1970: row.double("created_at") ?? 0),
            usedAt: Date(timeIntervalSince1970: row.double("used_at") ?? 0),
            isFavourite: (row.int("favourite") ?? 0) != 0,
            expiresAt: row.double("expires_at").map(Date.init(timeIntervalSince1970:))
        )
    }

    private func touchExisting(hash: String, kind: ClipboardContentKind, now: Double, deadline: Double?) async throws -> ClipboardInsertResult? {
        try await db.transaction { db in try Self.touch(db, hash: hash, kind: kind, now: now, deadline: deadline) }
    }

    /// Moves the row with this content to the top. A row that had a deadline
    /// takes the one of the new copy (none, if the rule is now off); a row
    /// that had none stays without: copying an ordinary item again never
    /// puts it on a timer.
    ///
    /// A kind this version does not know (another version's) becomes `copied`,
    /// what the same content is here: the row could not be shown, and a second
    /// one with the same hash is refused by the database at every copy.
    private static func touch(
        _ db: isolated SQLiteDatabase, hash: String, kind copied: ClipboardContentKind, now: Double, deadline: Double?
    ) throws -> ClipboardInsertResult? {
        guard let row = try db.query("SELECT id, kind FROM items WHERE hash = ?", [.text(hash)]).first,
              let id = row.int64("id")
        else { return nil }
        let known = row.string("kind").flatMap(ClipboardContentKind.init(rawValue:))
        if known == nil { try db.query("UPDATE items SET kind = ? WHERE id = ?", [.text(copied.rawValue), .integer(id)]) }
        let kind = known ?? copied
        try db.query(
            """
            UPDATE items SET used_at = ?, use_count = use_count + 1,
                             expires_at = CASE WHEN expires_at IS NULL THEN NULL ELSE ? END
            WHERE id = ?
            """,
            [.real(now), deadline.map(SQLiteValue.real) ?? .null, .integer(id)]
        )
        return ClipboardInsertResult(id: id, kind: kind, isNew: false)
    }

    private func delete(ids: [Int64]) async throws {
        guard !ids.isEmpty else { return }
        for id in ids { expiryTasks.removeValue(forKey: id)?.cancel() }
        var blobNames: [String] = []
        for chunk in stride(from: 0, to: ids.count, by: 500).map({ Array(ids[$0..<min($0 + 500, ids.count)]) }) {
            // Integers only: safe to inline.
            let list = chunk.map(String.init).joined(separator: ",")
            let rows = try await db.query("SELECT blob_name FROM items WHERE id IN (\(list)) AND blob_name IS NOT NULL")
            blobNames += rows.compactMap { $0.string("blob_name") }
            // One statement, on its own: it is its own transaction, and the
            // rich data goes with its item through the foreign key (ON DELETE
            // CASCADE). Inside a wider transaction SQLite would keep a
            // statement journal of the pages being deleted, and spill it to
            // a temporary file past 64 KB: a copy of what is being erased
            // that nothing would zero. See docs/clipboard.md.
            try await tracked {
                try await self.db.execute("DELETE FROM items WHERE id IN (\(list))")
            }
        }
        let fileManager = FileManager.default
        for name in blobNames {
            try? fileManager.removeItem(at: blobDirectory.appendingPathComponent(name))
            try? fileManager.removeItem(at: blobDirectory.appendingPathComponent(Self.thumbnailName(for: name)))
        }
        // Deleted pages still sit in the write-ahead log until it is folded
        // back into the database and truncated.
        try await db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    private func writeBlob(_ data: Data, name: String) throws {
        let url = blobDirectory.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func thumbnailName(for blobName: String) -> String {
        (blobName as NSString).deletingPathExtension + ".thumb.png"
    }

    /// Column values derived from a content, before anything touches the disk.
    private struct Row: Sendable {
        var hash: String
        var text = ""
        var preview = ""
        /// The exact list of paths, as JSON. File items only.
        var fileList: String?
        var detail: String?
        var byteCount = 0
        var fileCount = 0
        var blobName: String?
        var blobType: String?
        var width: Int?
        var height: Int?

        init(_ content: ClipboardContent) throws {
            detail = content.detail
            switch content.body {
            case .text(let string):
                guard !string.isEmpty else { throw ClipboardStoreError.emptyContent }
                hash = ClipboardStore.hash(prefix: "t", Data(string.utf8))
                text = string
                preview = ClipboardStore.preview(of: string)
                byteCount = string.utf8.count + (content.rtf?.count ?? 0) + (content.html?.count ?? 0)
            case .files(let paths):
                guard !paths.isEmpty else { throw ClipboardStoreError.emptyContent }
                // What the index and the previews read. It is not what is
                // written back: a path may itself contain a line break.
                let joined = paths.joined(separator: "\n")
                if paths.contains(where: { $0.contains("\n") }) {
                    // Joined with a line break, ["a\nb"] and ["a", "b"] would
                    // be one content. NUL cannot occur in a path.
                    hash = ClipboardStore.hash(prefix: "F", Data(paths.joined(separator: "\u{0}").utf8))
                } else {
                    // Unchanged from schema 1, so that copying a file already
                    // in the history still moves its row to the top.
                    hash = ClipboardStore.hash(prefix: "f", Data(joined.utf8))
                }
                text = joined
                fileList = ClipboardStore.encodeFileList(paths)
                // A trailing "/" keeps folders recognisable in the list.
                let names = paths.map { ($0 as NSString).lastPathComponent + ($0.hasSuffix("/") ? "/" : "") }
                preview = ClipboardStore.preview(of: names.joined(separator: ", "))
                detail = ((paths[0].hasSuffix("/") ? String(paths[0].dropLast()) : paths[0]) as NSString).deletingLastPathComponent
                byteCount = joined.utf8.count
                fileCount = paths.count
            case .image(let data, _):
                guard !data.isEmpty else { throw ClipboardStoreError.emptyContent }
                hash = ClipboardStore.hash(prefix: "i", data)
                byteCount = data.count
            }
        }
    }

    // MARK: File lists

    /// A list of paths as one JSON array of strings: the only separator-free
    /// way to keep paths that may hold any character, line breaks included.
    static func encodeFileList(_ paths: [String]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        // Encoding an array of strings cannot fail.
        return (try? encoder.encode(paths)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }

    /// `nil` when the text is not a JSON array of strings, or is an empty one.
    static func decodeFileList(_ json: String) -> [String]? {
        guard let paths = try? JSONDecoder().decode([String].self, from: Data(json.utf8)), !paths.isEmpty else { return nil }
        return paths
    }

    /// How schema 1 read a file item: the `text` column, split on line breaks.
    static func legacyFileList(_ text: String) -> [String] {
        text.split(separator: "\n").map(String.init)
    }

    static func hash(prefix: String, _ data: Data) -> String {
        var hasher = SHA256()
        hasher.update(data: Data(prefix.utf8))
        hasher.update(data: data)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// First characters of a text on one line.
    static func preview(of text: String, limit: Int = 240) -> String {
        var result = ""
        var pendingSpace = false
        for character in text.prefix(limit * 4) {
            if character.isWhitespace || character.isNewline {
                pendingSpace = !result.isEmpty
                continue
            }
            if pendingSpace {
                if result.count + 2 > limit { break }
                result.append(" ")
                pendingSpace = false
            }
            result.append(character)
            if result.count >= limit { break }
        }
        return result
    }

    private struct PreparedImage {
        let data: Data
        let typeIdentifier: String
        let fileExtension: String
        let width: Int
        let height: Int
        let thumbnail: Data?
    }

    /// Reads the dimensions, makes a small thumbnail and re-encodes
    /// uncompressed TIFF as PNG. Other encodings are stored untouched.
    private static func prepareImage(_ data: Data, typeIdentifier: String) throws -> PreparedImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            throw ClipboardStoreError.unreadableImage
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        var width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        var height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0

        var stored = data
        var storedType = typeIdentifier
        if typeIdentifier == PasteboardTypeName.tiff {
            guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let png = encodePNG(image)
            else { throw ClipboardStoreError.unreadableImage }
            stored = png
            storedType = PasteboardTypeName.png
            width = image.width
            height = image.height
        }
        guard width > 0, height > 0 else { throw ClipboardStoreError.unreadableImage }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnailPixelSize,
        ]
        let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).flatMap(encodePNG)
        let fileExtension = UTType(storedType)?.preferredFilenameExtension ?? "img"
        return PreparedImage(
            data: stored, typeIdentifier: storedType, fileExtension: fileExtension,
            width: width, height: height, thumbnail: thumbnail
        )
    }

    private static func encodePNG(_ image: CGImage) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}

private extension Dictionary where Key == String, Value == SQLiteValue {
    func string(_ key: String) -> String? {
        if case .text(let value)? = self[key] { return value }
        return nil
    }

    func int64(_ key: String) -> Int64? {
        if case .integer(let value)? = self[key] { return value }
        return nil
    }

    func int(_ key: String) -> Int? { int64(key).map(Int.init) }

    func double(_ key: String) -> Double? {
        switch self[key] {
        case .real(let value)?: value
        case .integer(let value)?: Double(value)
        default: nil
        }
    }

    func data(_ key: String) -> Data? {
        if case .blob(let value)? = self[key], !value.isEmpty { return value }
        return nil
    }
}

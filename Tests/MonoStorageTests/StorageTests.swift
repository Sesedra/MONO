// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Testing
@testable import MonoStorage

@MainActor
@Suite("Preference persistence")
struct UserDefaultsPreferencesTests {
    let suiteName = "studio.sedra.mono.tests.\(UUID().uuidString)"

    @Test("values written by one instance are read by the next (relaunch)")
    func persistsAcrossInstances() throws {
        defer { UserDefaults().removePersistentDomain(forName: suiteName) }
        let first = try #require(UserDefaultsPreferences(suiteName: suiteName))
        first.set(true, forKey: "flag")
        first.set(7, forKey: "count")
        first.set(1.5, forKey: "ratio")
        first.set("dark", forKey: "appearance")
        first.set(Data([1, 2, 3]), forKey: "blob")

        let second = try #require(UserDefaultsPreferences(suiteName: suiteName))
        #expect(second.bool(forKey: "flag") == true)
        #expect(second.int(forKey: "count") == 7)
        #expect(second.double(forKey: "ratio") == 1.5)
        #expect(second.string(forKey: "appearance") == "dark")
        #expect(second.data(forKey: "blob") == Data([1, 2, 3]))
    }

    @Test("a missing key reads as nil, not as false or zero")
    func missingKey() throws {
        defer { UserDefaults().removePersistentDomain(forName: suiteName) }
        let store = try #require(UserDefaultsPreferences(suiteName: suiteName))
        #expect(store.bool(forKey: "nope") == nil)
        #expect(store.int(forKey: "nope") == nil)
        #expect(store.string(forKey: "nope") == nil)
    }

    @Test("removeAll deletes MONO's keys and leaves foreign keys alone")
    func removeAllIsScoped() throws {
        defer { UserDefaults().removePersistentDomain(forName: suiteName) }
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.set(["fr"], forKey: "AppleLanguages")
        let store = UserDefaultsPreferences(defaults: defaults)
        store.set(true, forKey: "a")
        store.set("x", forKey: "b")
        #expect(Set(store.allKeys()) == ["a", "b"])

        store.removeAll()

        #expect(store.allKeys().isEmpty)
        #expect(defaults.stringArray(forKey: "AppleLanguages") == ["fr"])
    }

    @Test("typed keys round-trip through UserDefaults")
    func typedKeys() throws {
        defer { UserDefaults().removePersistentDomain(forName: suiteName) }
        let store = try #require(UserDefaultsPreferences(suiteName: suiteName))
        let key = PreferenceKey("module.island.enabled", default: true)
        #expect(store[key] == true)
        store[key] = false
        let reopened = try #require(UserDefaultsPreferences(suiteName: suiteName))
        #expect(reopened[key] == false)
    }
}

@Suite("SQLite")
struct SQLiteDatabaseTests {
    static let schema = [
        SQLiteMigration(version: 1, sql: "CREATE TABLE item (id INTEGER PRIMARY KEY, name TEXT NOT NULL, weight REAL, payload BLOB)"),
        SQLiteMigration(version: 2, sql: "ALTER TABLE item ADD COLUMN note TEXT"),
    ]

    @Test("migrations run once, in order, and record the schema version")
    func migrations() async throws {
        let db = try SQLiteDatabase(url: nil)
        #expect(try await db.schemaVersion() == 0)
        #expect(try await db.migrate(Self.schema) == 2)
        #expect(try await db.migrate(Self.schema) == 2)
        #expect(try await db.schemaVersion() == 2)
    }

    @Test("values of every type round-trip through bound parameters")
    func roundTrip() async throws {
        let db = try SQLiteDatabase(url: nil)
        try await db.migrate(Self.schema)
        try await db.query(
            "INSERT INTO item (name, weight, payload, note) VALUES (?, ?, ?, ?)",
            [.text("café ☕️"), .real(2.5), .blob(Data([0, 255])), .null]
        )
        let rows = try await db.query("SELECT * FROM item")
        #expect(rows.count == 1)
        #expect(rows[0]["id"] == .integer(1))
        #expect(rows[0]["name"] == .text("café ☕️"))
        #expect(rows[0]["weight"] == .real(2.5))
        #expect(rows[0]["payload"] == .blob(Data([0, 255])))
        #expect(rows[0]["note"] == .null)
    }

    @Test("bound parameters are data, never SQL")
    func injectionSafe() async throws {
        let db = try SQLiteDatabase(url: nil)
        try await db.migrate(Self.schema)
        try await db.query("INSERT INTO item (name) VALUES (?)", [.text("x'); DROP TABLE item; --")])
        let rows = try await db.query("SELECT name FROM item")
        #expect(rows.first?["name"] == .text("x'); DROP TABLE item; --"))
    }

    @Test("a failing transaction rolls back")
    func rollback() async throws {
        let db = try SQLiteDatabase(url: nil)
        try await db.migrate(Self.schema)
        await #expect(throws: SQLiteError.self) {
            try await db.transaction { db in
                try db.query("INSERT INTO item (name) VALUES (?)", [.text("kept?")])
                try db.execute("INSERT INTO missing_table VALUES (1)")
            }
        }
        #expect(try await db.query("SELECT * FROM item").isEmpty)
    }

    @Test("a failing migration leaves the schema version untouched")
    func failedMigration() async throws {
        let db = try SQLiteDatabase(url: nil)
        let broken = Self.schema + [SQLiteMigration(version: 3, sql: "THIS IS NOT SQL")]
        await #expect(throws: SQLiteError.self) { try await db.migrate(broken) }
        #expect(try await db.schemaVersion() == 2)
    }

    @Test("using a closed database is an error, not a crash")
    func closed() async throws {
        let db = try SQLiteDatabase(url: nil)
        await db.close()
        await #expect(throws: SQLiteError.self) { try await db.execute("SELECT 1") }
    }

    @Test("data written to a file is there when the file is reopened")
    func persistsOnDisk() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("mono-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("nested/mono.sqlite")

        let first = try SQLiteDatabase(url: url)
        try await first.migrate(Self.schema)
        try await first.query("INSERT INTO item (name) VALUES (?)", [.text("durable")])
        await first.close()

        let second = try SQLiteDatabase(url: url)
        #expect(try await second.schemaVersion() == 2)
        #expect(try await second.query("SELECT name FROM item").first?["name"] == .text("durable"))
    }
}

@Suite("Local data")
struct LocalDataTests {
    @Test("locations are derived from the bundle identifier and stay in the user's Library")
    func locations() {
        let locations = LocalDataLocations(bundleIdentifier: "studio.sedra.mono")
        #expect(locations.preferencesFile.path.hasSuffix("/Library/Preferences/studio.sedra.mono.plist"))
        #expect(locations.applicationSupport.path.hasSuffix("/Library/Application Support/MONO"))
        // A copy with another identifier never shares the user's data folder.
        let bench = LocalDataLocations(bundleIdentifier: "studio.sedra.mono.bench")
        #expect(bench.applicationSupport.path.hasSuffix("/Library/Application Support/studio.sedra.mono.bench"))
        #expect(bench.applicationSupport != locations.applicationSupport)
        #expect(locations.databaseFile.lastPathComponent == "mono.sqlite")
    }

    @Test("sizes are measured, and a missing item reports nil")
    func sizes() throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent("mono-tests-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: directory) }
        #expect(LocalDataLocations.size(of: directory, fm) == nil)

        try fm.createDirectory(at: directory.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try Data(count: 1000).write(to: directory.appendingPathComponent("a.bin"))
        try Data(count: 500).write(to: directory.appendingPathComponent("sub/b.bin"))
        #expect(LocalDataLocations.size(of: directory, fm) == 1500)
        #expect(LocalDataLocations.size(of: directory.appendingPathComponent("a.bin"), fm) == 1000)
    }
}

@Suite("The identifier of 0.4.0 and before")
struct LegacyIdentityTests {
    private let old = "studio.sedra.mono.tests.old.\(UUID().uuidString)"
    private let new = "studio.sedra.mono.tests.new.\(UUID().uuidString)"
    private let primary = LocalDataLocations.primaryBundleIdentifier

    private func with(_ values: [String: Any], current: [String: Any] = [:], _ body: (UserDefaults) throws -> Void) rethrows {
        let defaults = UserDefaults()
        defaults.setPersistentDomain(values, forName: old)
        defaults.setPersistentDomain(current, forName: new)
        defer { for domain in [old, new] { defaults.removePersistentDomain(forName: domain) } }
        try body(defaults)
    }

    @Test("settings come over once, whole, and the originals stay")
    func once() throws {
        try with(["mono.module.clipboard.enabled": true, "mono.island.widgetOrder": Data([1, 2]), "AppleLanguages": ["fr"], "NSOther": 1]) { defaults in
            #expect(LegacyIdentity.importPreferences(for: primary, from: old, to: new, defaults: defaults) == 3)
            let taken = try #require(defaults.persistentDomain(forName: new))
            #expect(taken["mono.module.clipboard.enabled"] as? Bool == true && taken["mono.island.widgetOrder"] as? Data == Data([1, 2]))
            #expect(taken["AppleLanguages"] as? [String] == ["fr"] && taken["NSOther"] == nil)
            #expect(defaults.persistentDomain(forName: old)?.count == 4)
            // Reset later: it does not come back.
            defaults.setPersistentDomain(taken.filter { $0.key != "mono.module.clipboard.enabled" }, forName: new)
            #expect(LegacyIdentity.importPreferences(for: primary, from: old, to: new, defaults: defaults) == 0)
            #expect(defaults.persistentDomain(forName: new)?["mono.module.clipboard.enabled"] == nil)
        }
    }

    @Test("what the user already chose in the new copy wins")
    func newerWins() {
        with(["mono.app.motion": "full"], current: ["mono.app.motion": "reduced"]) { defaults in
            #expect(LegacyIdentity.importPreferences(for: primary, from: old, to: new, defaults: defaults) == 0)
            #expect(defaults.persistentDomain(forName: new)?["mono.app.motion"] as? String == "reduced")
        }
    }

    @Test("a measurement copy takes and erases nothing")
    func otherCopies() {
        with(["mono.app.motion": "full"]) { defaults in
            #expect(LegacyIdentity.importPreferences(for: primary + ".bench", from: old, to: new, defaults: defaults) == 0)
            LegacyIdentity.erase(for: primary + ".bench", from: old, to: new, defaults: defaults)
            #expect(defaults.persistentDomain(forName: new)?.isEmpty ?? true)
            #expect(defaults.persistentDomain(forName: old)?.count == 1)
        }
    }

    @Test("erased data does not come back at the next launch")
    func erased() {
        with(["mono.app.motion": "full"]) { defaults in
            LegacyIdentity.erase(for: primary, from: old, to: new, defaults: defaults)
            #expect(defaults.persistentDomain(forName: old)?.isEmpty ?? true)
            #expect(LegacyIdentity.importPreferences(for: primary, from: old, to: new, defaults: defaults) == 0)
        }
    }
}

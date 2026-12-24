// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Testing
@testable import MonoCommand

@MainActor
@Suite("Favourites and recents")
struct CommandUsageStoreTests {
    let preferences = InMemoryPreferences()
    let now = Fixtures.now

    @Test("uses are counted and dated; the most recent comes first")
    func records() {
        let store = CommandUsageStore(preferences: preferences)
        store.recordUse(of: "app:a", at: now.addingTimeInterval(-20))
        store.recordUse(of: "action:b", at: now.addingTimeInterval(-10))
        store.recordUse(of: "app:a", at: now)
        #expect(store.recents() == ["app:a", "action:b"])
        #expect(store.record(for: "app:a") == CommandUsageRecord(count: 2, lastUsed: now))
        #expect(store.record(for: "app:unknown") == nil)
        #expect(store.recents(limit: 1) == ["app:a"])
        #expect(store.recents(limit: -1).isEmpty)
    }

    @Test("only applications and actions can be remembered: never a file, a query or a result")
    func identifiersOnly() {
        let store = CommandUsageStore(preferences: preferences)
        for rejected in [
            "file:/Users/someone/Documents/secret.pdf", "/Users/someone/secret.pdf", "calculation", "2+2",
            "what I typed", "", "app:", "action:", "app:" + String(repeating: "x", count: 400),
        ] {
            store.recordUse(of: rejected, at: now)
            #expect(!store.setFavourite(rejected, true))
        }
        #expect(store.recentCount == 0)
        #expect(store.favourites.isEmpty)
        #expect(preferences.data(forKey: "command.usage") == nil)
    }

    @Test("recents are bounded: the least recently used go first")
    func recentsBound() {
        let store = CommandUsageStore(preferences: preferences)
        for index in 0..<(CommandUsageStore.maximumRecents + 25) {
            store.recordUse(of: "app:\(index)", at: now.addingTimeInterval(TimeInterval(index)))
        }
        #expect(store.recentCount == CommandUsageStore.maximumRecents)
        #expect(store.record(for: "app:0") == nil)
        #expect(store.record(for: "app:24") == nil)
        #expect(store.record(for: "app:25") != nil)
        #expect(store.recents().first == "app:\(CommandUsageStore.maximumRecents + 24)")
    }

    @Test("favourites keep their order, are unique and bounded")
    func favourites() {
        let store = CommandUsageStore(preferences: preferences)
        #expect(store.setFavourite("app:b", true))
        #expect(store.setFavourite("app:a", true))
        #expect(store.setFavourite("app:b", true))
        #expect(store.favourites == ["app:b", "app:a"])
        #expect(store.record(for: "app:a") == CommandUsageRecord(isFavourite: true))
        #expect(store.setFavourite("app:b", false))
        #expect(store.setFavourite("app:b", false))
        #expect(store.favourites == ["app:a"])
        for index in 0..<100 { store.setFavourite("action:\(index)", true) }
        #expect(store.favourites.count == CommandUsageStore.maximumFavourites)
        #expect(!store.setFavourite("action:one-too-many", true))
        // Removing still works when full.
        #expect(store.setFavourite("app:a", false))
        #expect(store.setFavourite("action:one-too-many", true))
    }

    @Test("everything survives a restart, and nothing but identifiers, counts and dates is written")
    func persistence() throws {
        let store = CommandUsageStore(preferences: preferences)
        store.recordUse(of: "app:com.apple.Safari", at: now)
        store.recordUse(of: "app:com.apple.Safari", at: now)
        store.setFavourite("action:island.toggle", true)
        #expect(preferences.allKeys() == ["command.usage"])

        let data = try #require(preferences.data(forKey: "command.usage"))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["version", "favourites", "recents"])
        let recents = try #require(object["recents"] as? [[String: Any]])
        #expect(recents.count == 1)
        #expect(Set(recents[0].keys) == ["id", "count", "lastUsed"])

        let reloaded = CommandUsageStore(preferences: preferences)
        #expect(reloaded.favourites == ["action:island.toggle"])
        #expect(reloaded.record(for: "app:com.apple.Safari") == CommandUsageRecord(count: 2, lastUsed: now))
    }

    @Test("clearing recents keeps the pins; clearing everything removes the stored value")
    func clearing() {
        let store = CommandUsageStore(preferences: preferences)
        store.recordUse(of: "app:a", at: now)
        store.setFavourite("app:a", true)
        let revision = store.revision
        store.clearRecents()
        #expect(store.recentCount == 0)
        #expect(store.favourites == ["app:a"])
        #expect(store.record(for: "app:a") == CommandUsageRecord(isFavourite: true))
        #expect(store.revision > revision)
        store.clear()
        #expect(store.favourites.isEmpty)
        #expect(preferences.allKeys().isEmpty)
        #expect(CommandUsageStore(preferences: preferences).favourites.isEmpty)
    }

    @Test("a list of a newer version is kept aside, and forgotten when the user forgets")
    func newer() {
        let newer = Data(#"{"version":2,"favourites":["app:a"],"recents":[],"folders":[1]}"#.utf8)
        preferences.set(newer, forKey: "command.usage")
        let store = CommandUsageStore(preferences: preferences)
        #expect(store.favourites == ["app:a"])
        store.setFavourite("app:b", true)
        #expect(preferences.data(forKey: "aside.command.usage") == newer)
        store.clearRecents()
        #expect(preferences.data(forKey: "aside.command.usage") == nil)
    }

    @Test("a damaged or hand-edited value cannot break the bounds or smuggle a path in")
    func damaged() throws {
        preferences.set(Data("not json".utf8), forKey: "command.usage")
        #expect(CommandUsageStore(preferences: preferences).recentCount == 0)

        var recents: [[String: Any]] = (0..<500).map {
            ["id": "app:\($0)", "count": 1, "lastUsed": now.timeIntervalSince1970 + Double($0)]
        }
        recents.append(["id": "file:/Users/someone/secret.pdf", "count": 3, "lastUsed": now.timeIntervalSince1970])
        recents.append(["id": "app:negative", "count": -4, "lastUsed": now.timeIntervalSince1970])
        let favourites = (0..<200).map { "action:\($0)" } + ["action:0", "file:/etc/passwd", ""]
        let data = try JSONSerialization.data(withJSONObject: ["version": 1, "favourites": favourites, "recents": recents])
        preferences.set(data, forKey: "command.usage")

        let store = CommandUsageStore(preferences: preferences)
        #expect(store.recentCount == CommandUsageStore.maximumRecents)
        #expect(store.favourites.count == CommandUsageStore.maximumFavourites)
        #expect(Set(store.favourites).count == store.favourites.count)
        #expect(store.record(for: "file:/Users/someone/secret.pdf") == nil)
        #expect(store.record(for: "app:negative") == nil)
        #expect(!store.favourites.contains { $0.hasPrefix("file:") })
        #expect(store.recents().first == "app:499")
    }
}

@MainActor
@Suite("Settings")
struct CommandSettingsTests {
    @Test("defaults")
    func defaults() {
        let settings = CommandSettings(store: InMemoryPreferences())
        #expect(settings.searchesApplications)
        #expect(settings.searchesCommands)
        #expect(settings.searchesFiles)
        #expect(settings.calculates)
        #expect(settings.fileScope == .home)
        #expect(settings.maxFileResults == 8)
        #expect(settings.keepsRecents)
    }

    @Test("every setting persists at once and is read back")
    func persistence() {
        let preferences = InMemoryPreferences()
        let settings = CommandSettings(store: preferences)
        settings.searchesApplications = false
        settings.searchesCommands = false
        settings.searchesFiles = false
        settings.calculates = false
        settings.fileScope = .commonFolders
        settings.maxFileResults = 15
        settings.keepsRecents = false
        #expect(preferences.allKeys().allSatisfy { $0.hasPrefix("command.") })
        #expect(preferences.allKeys().count == 7)

        let reloaded = CommandSettings(store: preferences)
        #expect(!reloaded.searchesApplications)
        #expect(!reloaded.searchesCommands)
        #expect(!reloaded.searchesFiles)
        #expect(!reloaded.calculates)
        #expect(reloaded.fileScope == .commonFolders)
        #expect(reloaded.maxFileResults == 15)
        #expect(!reloaded.keepsRecents)
    }

    @Test("an unknown scope or an absurd limit falls back to something safe")
    func damaged() {
        let preferences = InMemoryPreferences()
        preferences.set("everything-on-earth", forKey: "command.fileScope")
        preferences.set(Int.max, forKey: "command.maxFileResults")
        let settings = CommandSettings(store: preferences)
        #expect(settings.fileScope == .home)
        #expect(settings.effectiveMaxFileResults == 50)
        settings.maxFileResults = 0
        #expect(settings.effectiveMaxFileResults == 1)
    }
}

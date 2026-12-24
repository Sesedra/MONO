// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Observation

/// Favourites and recently used results.
///
/// Kept in MONO's preferences, as one small JSON value, rather than in a
/// database: the list is bounded to a few dozen identifiers, it is read on
/// the main actor every time the palette opens (a database would make that
/// asynchronous), and "Reset preferences" must erase it.
///
/// It holds identifiers only: `app:<bundle identifier>` and
/// `action:<action identifier>`, with a count and a date. A file is never
/// remembered, neither its name nor its path, and nothing typed in the
/// palette is ever stored.
@MainActor
@Observable
public final class CommandUsageStore {
    public static let maximumRecents = 40
    public static let maximumFavourites = 24
    public static let maximumIdentifierLength = 200
    /// The most uses counted for one entry. Ranking stops caring at ten.
    public static let maximumCount = 1_000_000
    static let preferenceKey = "command.usage"
    /// What may be remembered.
    static let allowedPrefixes = ["app:", "action:"]

    private struct Snapshot: Codable {
        static let currentVersion = 1
        var version = Snapshot.currentVersion
        var favourites: [String] = []
        var recents: [Entry] = []
    }

    private struct Entry: Codable {
        var id: String
        var count: Int
        var lastUsed: Date
    }

    @ObservationIgnored private let preferences: any PreferencesStoring
    /// In the order they were added.
    public private(set) var favourites: [String] = []
    @ObservationIgnored private var entries: [String: Entry] = [:]
    /// Increases with every change. Observe it to refresh a view.
    public private(set) var revision = 0

    public init(preferences: any PreferencesStoring) {
        self.preferences = preferences
        load()
    }

    // MARK: Reading

    public var recentCount: Int { entries.count }

    public func isFavourite(_ id: String) -> Bool { favourites.contains(id) }

    public func record(for id: String) -> CommandUsageRecord? {
        let entry = entries[id]
        let favourite = favourites.contains(id)
        guard entry != nil || favourite else { return nil }
        return CommandUsageRecord(count: entry?.count ?? 0, lastUsed: entry?.lastUsed, isFavourite: favourite)
    }

    /// Most recently used first; ties broken by identifier, so the order is
    /// always the same for the same history.
    public func recents(limit: Int = CommandUsageStore.maximumRecents) -> [String] {
        entries.values
            .sorted { $0.lastUsed != $1.lastUsed ? $0.lastUsed > $1.lastUsed : $0.id < $1.id }
            .prefix(max(limit, 0))
            .map(\.id)
    }

    // MARK: Writing

    /// Whether `id` is something the store accepts to remember: the
    /// identifier of an application or of an action, never a path. An
    /// application bundle without a bundle identifier is known to the
    /// palette by its path (`CommandApplication.id`), which holds the
    /// account's name: it is opened like any other and never remembered
    /// (registry, QA3-54). No bundle or action identifier contains a slash.
    public static func canRemember(_ id: String) -> Bool {
        id.count <= maximumIdentifierLength && !id.contains("/")
            && allowedPrefixes.contains { id.hasPrefix($0) && id.count > $0.count }
    }

    /// Notes that `id` was used. Ignored for anything but an application or
    /// an action.
    public func recordUse(of id: String, at date: Date) {
        guard Self.canRemember(id) else { return }
        var entry = entries[id] ?? Entry(id: id, count: 0, lastUsed: date)
        // Bounded before adding: a count read from a damaged file must not overflow (QA3-55).
        entry.count = min(entry.count, Self.maximumCount - 1) + 1
        entry.lastUsed = date
        entries[id] = entry
        if entries.count > Self.maximumRecents {
            // The least recently used go first.
            for stale in recents(limit: entries.count).dropFirst(Self.maximumRecents) { entries[stale] = nil }
        }
        save()
    }

    /// Returns `false` when the favourite could not be added (the list is
    /// full, or `id` is not something that can be remembered).
    @discardableResult
    public func setFavourite(_ id: String, _ isFavourite: Bool) -> Bool {
        if isFavourite {
            guard Self.canRemember(id) else { return false }
            guard !favourites.contains(id) else { return true }
            guard favourites.count < Self.maximumFavourites else { return false }
            favourites.append(id)
        } else {
            guard favourites.contains(id) else { return true }
            favourites.removeAll { $0 == id }
        }
        save()
        return true
    }

    /// Forgets what was used and when. Favourites stay.
    public func clearRecents() {
        preferences.forgetAside(Self.preferenceKey)
        guard !entries.isEmpty else { return }
        entries = [:]
        save()
    }

    /// Forgets everything.
    public func clear() {
        entries = [:]
        favourites = []
        preferences.removeValue(forKey: Self.preferenceKey)
        preferences.forgetAside(Self.preferenceKey)
        revision += 1
    }

    // MARK: Persistence

    private func load() {
        guard let data = preferences.data(forKey: Self.preferenceKey) else { return }
        let read = try? Self.decoder.decode(Snapshot.self, from: data)
        // The version alone decides: what the identifier rule leaves out must
        // not come back by another door.
        if read.map({ $0.version > Snapshot.currentVersion }) ?? true { preferences.keepAside(Self.preferenceKey) }
        guard let snapshot = read else { return }
        // Whatever the file says, the bounds and the identifier rule hold.
        var seen = Set<String>()
        favourites = snapshot.favourites
            .filter { Self.canRemember($0) && seen.insert($0).inserted }
            .prefix(Self.maximumFavourites)
            .map { $0 }
        for var entry in snapshot.recents where Self.canRemember(entry.id) && entry.count > 0 {
            entry.count = min(entry.count, Self.maximumCount)
            entries[entry.id] = entry
        }
        for stale in recents(limit: entries.count).dropFirst(Self.maximumRecents) { entries[stale] = nil }
    }

    private func save() {
        let snapshot = Snapshot(
            favourites: favourites,
            recents: entries.values.sorted { $0.id < $1.id }
        )
        if let data = try? Self.encoder.encode(snapshot) {
            preferences.set(data, forKey: Self.preferenceKey)
        }
        revision += 1
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }()
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore

/// Preferences persisted in the app's `UserDefaults` domain
/// (`~/Library/Preferences/<bundle id>.plist`).
///
/// Every key is prefixed so "reset preferences" removes exactly what MONO
/// wrote and leaves system-managed keys (window frames, `AppleLanguages`…) alone.
@MainActor
public final class UserDefaultsPreferences: PreferencesStoring {
    public nonisolated static let keyPrefix = "mono."

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// A store bound to a named suite. Used by tests to verify persistence
    /// across instances without touching the real preferences.
    public convenience init?(suiteName: String) {
        guard let defaults = UserDefaults(suiteName: suiteName) else { return nil }
        self.init(defaults: defaults)
    }

    private func k(_ key: String) -> String { Self.keyPrefix + key }

    public func bool(forKey key: String) -> Bool? { defaults.object(forKey: k(key)) as? Bool }
    public func int(forKey key: String) -> Int? { defaults.object(forKey: k(key)) as? Int }
    public func double(forKey key: String) -> Double? { defaults.object(forKey: k(key)) as? Double }
    public func string(forKey key: String) -> String? { defaults.string(forKey: k(key)) }
    public func data(forKey key: String) -> Data? { defaults.data(forKey: k(key)) }

    public func set(_ value: Bool, forKey key: String) { defaults.set(value, forKey: k(key)) }
    public func set(_ value: Int, forKey key: String) { defaults.set(value, forKey: k(key)) }
    public func set(_ value: Double, forKey key: String) { defaults.set(value, forKey: k(key)) }
    public func set(_ value: String, forKey key: String) { defaults.set(value, forKey: k(key)) }
    public func set(_ value: Data, forKey key: String) { defaults.set(value, forKey: k(key)) }

    public func removeValue(forKey key: String) { defaults.removeObject(forKey: k(key)) }

    public func allKeys() -> [String] {
        defaults.dictionaryRepresentation().keys
            .filter { $0.hasPrefix(Self.keyPrefix) }
            .map { String($0.dropFirst(Self.keyPrefix.count)) }
    }
}

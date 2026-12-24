// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Up to 0.4.0 MONO was `app.mono.MONO`, the reverse of a domain that belongs
/// to somebody else. The data folder never held the identifier; the
/// preferences did. They are copied once, and the originals stay where they are.
public enum LegacyIdentity {
    public static let bundleIdentifier = "app.mono.MONO"
    /// Written after the copy, so that a setting the user resets later does not come back.
    static let marker = UserDefaultsPreferences.keyPrefix + "app.importedLegacyPreferences"

    /// Copies what the new domain does not hold yet. Only for MONO itself: a
    /// measurement or demo copy never reads the user's settings.
    /// - Returns: how many settings were copied.
    @discardableResult
    public static func importPreferences(
        for identifier: String, from old: String = bundleIdentifier, to domain: String? = nil,
        defaults: UserDefaults = .standard
    ) -> Int {
        guard identifier == LocalDataLocations.primaryBundleIdentifier else { return 0 }
        let domain = domain ?? identifier
        var current = defaults.persistentDomain(forName: domain) ?? [:]
        guard current[marker] == nil else { return 0 }
        var copied = 0
        for (key, value) in defaults.persistentDomain(forName: old) ?? [:] where current[key] == nil {
            guard key.hasPrefix(UserDefaultsPreferences.keyPrefix) || key == "AppleLanguages"
                || key == "NSWindow Frame MONOControlWindow"
            else { continue }
            current[key] = value
            copied += 1
        }
        current[marker] = true
        defaults.setPersistentDomain(current, forName: domain)
        return copied
    }

    /// "Erase all local data" covers the old domain too, and nothing comes
    /// back from it at the next launch.
    public static func erase(
        for identifier: String, from old: String = bundleIdentifier, to domain: String? = nil,
        defaults: UserDefaults = .standard
    ) {
        guard identifier == LocalDataLocations.primaryBundleIdentifier else { return }
        defaults.removePersistentDomain(forName: old)
        let domain = domain ?? identifier
        var current = defaults.persistentDomain(forName: domain) ?? [:]
        current[marker] = true
        defaults.setPersistentDomain(current, forName: domain)
    }
}

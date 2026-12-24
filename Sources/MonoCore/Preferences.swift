// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Minimal key-value persistence used for user preferences.
///
/// The production implementation is `UserDefaultsPreferences` (MonoStorage).
/// `InMemoryPreferences` backs tests. All access happens on the main actor:
/// preferences drive UI and module lifecycle, never background work.
@MainActor
public protocol PreferencesStoring: AnyObject {
    func bool(forKey key: String) -> Bool?
    func int(forKey key: String) -> Int?
    func double(forKey key: String) -> Double?
    func string(forKey key: String) -> String?
    func data(forKey key: String) -> Data?

    func set(_ value: Bool, forKey key: String)
    func set(_ value: Int, forKey key: String)
    func set(_ value: Double, forKey key: String)
    func set(_ value: String, forKey key: String)
    func set(_ value: Data, forKey key: String)

    func removeValue(forKey key: String)
    /// Every key MONO has written. Used by Privacy ▸ "Reset preferences".
    func allKeys() -> [String]
}

public extension PreferencesStoring {
    func removeAll() {
        for key in allKeys() { removeValue(forKey: key) }
    }
}

/// A value that knows how to read and write itself in a `PreferencesStoring`.
/// Only the two requirements are main-actor bound; the conforming types
/// themselves stay usable from any context.
public protocol PreferenceValue: Sendable {
    @MainActor static func read(from store: any PreferencesStoring, key: String) -> Self?
    @MainActor func write(to store: any PreferencesStoring, key: String)
}

extension Bool: PreferenceValue {
    @MainActor public static func read(from store: any PreferencesStoring, key: String) -> Bool? { store.bool(forKey: key) }
    @MainActor public func write(to store: any PreferencesStoring, key: String) { store.set(self, forKey: key) }
}

extension Int: PreferenceValue {
    @MainActor public static func read(from store: any PreferencesStoring, key: String) -> Int? { store.int(forKey: key) }
    @MainActor public func write(to store: any PreferencesStoring, key: String) { store.set(self, forKey: key) }
}

extension Double: PreferenceValue {
    @MainActor public static func read(from store: any PreferencesStoring, key: String) -> Double? { store.double(forKey: key) }
    @MainActor public func write(to store: any PreferencesStoring, key: String) { store.set(self, forKey: key) }
}

extension String: PreferenceValue {
    @MainActor public static func read(from store: any PreferencesStoring, key: String) -> String? { store.string(forKey: key) }
    @MainActor public func write(to store: any PreferencesStoring, key: String) { store.set(self, forKey: key) }
}

/// String-backed enums persist as their raw value; an unknown raw value
/// (for example written by a newer build) reads as `nil` and falls back to the default.
public extension PreferenceValue where Self: RawRepresentable, RawValue == String {
    @MainActor static func read(from store: any PreferencesStoring, key: String) -> Self? {
        store.string(forKey: key).flatMap(Self.init(rawValue:))
    }

    @MainActor func write(to store: any PreferencesStoring, key: String) {
        store.set(rawValue, forKey: key)
    }
}

/// A typed preference: a stable key name and the value used when nothing is stored.
public struct PreferenceKey<Value: PreferenceValue>: Sendable {
    public let name: String
    public let defaultValue: Value

    public init(_ name: String, default defaultValue: Value) {
        self.name = name
        self.defaultValue = defaultValue
    }
}

@MainActor
public extension PreferencesStoring {
    subscript<Value: PreferenceValue>(key: PreferenceKey<Value>) -> Value {
        get { Value.read(from: self, key: key.name) ?? key.defaultValue }
        set { newValue.write(to: self, key: key.name) }
    }
}

/// What this version could not read whole, kept beside the value it writes.
///
/// A list written by a newer MONO, or damaged, is read as far as possible,
/// and the next change writes it again without the rest. The original is
/// copied first, once, under a key of its own: going back to an older version
/// and forward again never costs the user the only copy. It goes with
/// "Reset preferences" like every other key.
public enum PreferenceAside {
    public static let prefix = "aside."

    /// Whether two JSON values say the same thing, whatever the order of
    /// their keys. False when either is not JSON.
    public static func isSameJSON(_ left: Data, _ right: Data) -> Bool {
        guard let left = try? JSONSerialization.jsonObject(with: left, options: .fragmentsAllowed) as? NSObject,
              let right = try? JSONSerialization.jsonObject(with: right, options: .fragmentsAllowed) as? NSObject
        else { return false }
        return left == right
    }
}

@MainActor
public extension PreferencesStoring {
    /// Copies the value of `key` aside, unless `rewritten`, what this version
    /// would store in its place, says the same thing.
    func keepAside(_ key: String, unlessSameAs rewritten: Data? = nil) {
        guard let stored = data(forKey: key), !stored.isEmpty else { return }
        if let rewritten, PreferenceAside.isSameJSON(stored, rewritten) { return }
        let aside = PreferenceAside.prefix + key
        if data(forKey: aside) != stored { set(stored, forKey: aside) }
    }

    /// The user erased this list: the copy goes too.
    func forgetAside(_ key: String) { removeValue(forKey: PreferenceAside.prefix + key) }
}

/// Volatile store for tests and previews. Never used by the shipping app.
@MainActor
public final class InMemoryPreferences: PreferencesStoring {
    private var storage: [String: Any] = [:]

    public init() {}

    public func bool(forKey key: String) -> Bool? { storage[key] as? Bool }
    public func int(forKey key: String) -> Int? { storage[key] as? Int }
    public func double(forKey key: String) -> Double? { storage[key] as? Double }
    public func string(forKey key: String) -> String? { storage[key] as? String }
    public func data(forKey key: String) -> Data? { storage[key] as? Data }

    public func set(_ value: Bool, forKey key: String) { storage[key] = value }
    public func set(_ value: Int, forKey key: String) { storage[key] = value }
    public func set(_ value: Double, forKey key: String) { storage[key] = value }
    public func set(_ value: String, forKey key: String) { storage[key] = value }
    public func set(_ value: Data, forKey key: String) { storage[key] = value }

    public func removeValue(forKey key: String) { storage[key] = nil }
    public func allKeys() -> [String] { Array(storage.keys) }
}

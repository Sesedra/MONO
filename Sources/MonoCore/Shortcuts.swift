// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// A key plus modifiers, independent of AppKit and Carbon.
/// `keyCode` is a virtual key code (the `kVK_*` values).
public struct KeyCombo: Hashable, Sendable, Codable {
    public struct Modifiers: OptionSet, Hashable, Sendable, Codable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let control = Modifiers(rawValue: 1 << 0)
        public static let option = Modifiers(rawValue: 1 << 1)
        public static let shift = Modifiers(rawValue: 1 << 2)
        public static let command = Modifiers(rawValue: 1 << 3)
    }

    public var keyCode: UInt32
    public var modifiers: Modifiers

    public init(keyCode: UInt32, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// A global shortcut must carry Control, Option or Command. Shift alone
    /// (or nothing) would swallow ordinary typing system-wide.
    public var isValidGlobalShortcut: Bool {
        !modifiers.isDisjoint(with: [.control, .option, .command])
    }
}

public struct ShortcutID: RawRepresentable, Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public var description: String { rawValue }
}

/// A named action that can be bound to a global shortcut.
public struct ShortcutDefinition: Sendable, Equatable, Identifiable {
    public let id: ShortcutID
    public let title: String
    /// Module that owns the action; `nil` for the application shell.
    public let owner: ModuleID?
    public let defaultCombo: KeyCombo?
    /// Decides who keeps a combination when two actions want the same one:
    /// the higher priority wins, then the earlier registration.
    public let priority: Int

    public init(id: ShortcutID, title: String, owner: ModuleID?, defaultCombo: KeyCombo?, priority: Int = 0) {
        self.id = id
        self.title = title
        self.owner = owner
        self.defaultCombo = defaultCombo
        self.priority = priority
    }
}

/// What modules see of the shortcut system. Implemented by `ShortcutCenter`
/// (MonoShortcuts). Registration never throws: a binding that cannot be
/// activated (conflict, refused by the system) is reported through the
/// centre's observable state and the action simply stays unbound.
@MainActor
public protocol ShortcutRegistering: AnyObject {
    func register(_ definition: ShortcutDefinition, handler: @escaping @MainActor () -> Void)
    func unregister(_ id: ShortcutID)
    /// Removes every shortcut owned by `owner`. The module manager calls this
    /// when a module stops, so a module cannot leak a live global hot key.
    func unregisterAll(ownedBy owner: ModuleID)
}

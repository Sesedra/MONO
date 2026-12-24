// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Observation

public enum ShortcutBindingStatus: Equatable, Sendable {
    /// Registered with the system and live.
    case active
    /// No key combination assigned.
    case unassigned
    /// Another MONO action already holds this combination.
    case conflict(with: ShortcutID)
    /// The system refused the combination (usually taken by another app).
    case rejectedBySystem
}

public struct ShortcutBinding: Identifiable, Equatable, Sendable {
    public let definition: ShortcutDefinition
    public let combo: KeyCombo?
    public let status: ShortcutBindingStatus
    /// True when the user changed the combination from its default.
    public let isCustomised: Bool

    public var id: ShortcutID { definition.id }
}

/// Owns every global shortcut in MONO.
///
/// Actions are registered by the app shell and by modules; the user's custom
/// combinations are persisted and reapplied. Two actions can never share a
/// combination: the one registered first keeps it and the other is reported
/// as a conflict instead of silently failing.
@MainActor
@Observable
public final class ShortcutCenter: ShortcutRegistering {
    private struct Record {
        let definition: ShortcutDefinition
        let handler: @MainActor () -> Void
        var token: HotKeyToken?
    }

    /// Current bindings in registration order. Observable.
    public private(set) var bindings: [ShortcutBinding] = []

    @ObservationIgnored private var records: [ShortcutID: Record] = [:]
    @ObservationIgnored private var order: [ShortcutID] = []
    @ObservationIgnored private let backend: any HotKeyBackend
    @ObservationIgnored private let preferences: any PreferencesStoring
    /// While true, no hot key is registered (used by the shortcut recorder so
    /// pressing an existing shortcut records it instead of triggering it).
    @ObservationIgnored public private(set) var isSuspended = false

    public init(backend: any HotKeyBackend, preferences: any PreferencesStoring) {
        self.backend = backend
        self.preferences = preferences
    }

    // MARK: ShortcutRegistering

    public func register(_ definition: ShortcutDefinition, handler: @escaping @MainActor () -> Void) {
        if records[definition.id] != nil { unregister(definition.id) }
        records[definition.id] = Record(definition: definition, handler: handler, token: nil)
        order.append(definition.id)
        rebind()
    }

    public func unregister(_ id: ShortcutID) {
        guard let record = records.removeValue(forKey: id) else { return }
        if let token = record.token { backend.unregister(token) }
        order.removeAll { $0 == id }
        rebind()
    }

    public func unregisterAll(ownedBy owner: ModuleID) {
        let owned = order.filter { records[$0]?.definition.owner == owner }
        guard !owned.isEmpty else { return }
        for id in owned {
            if let token = records[id]?.token { backend.unregister(token) }
            records[id] = nil
        }
        order.removeAll { owned.contains($0) }
        rebind()
    }

    // MARK: Customisation

    /// The combination in effect for `id`: the user's choice if any, else the default.
    public func effectiveCombo(for id: ShortcutID) -> KeyCombo? {
        guard let definition = records[id]?.definition else { return nil }
        switch storedOverride(for: id) {
        case .some(.some(let combo)): return combo
        case .some(.none): return nil
        case .none: return definition.defaultCombo
        }
    }

    /// The combination `definition` has, or will have once it is registered:
    /// the user's stored choice if any, else its default. For a settings
    /// pane that lists the shortcuts of a module that is switched off: its
    /// shortcuts are not registered then, and "not assigned" would be false.
    public func combo(for definition: ShortcutDefinition) -> KeyCombo? {
        switch storedOverride(for: definition.id) {
        case .some(.some(let combo)): return combo
        case .some(.none): return nil
        case .none: return definition.defaultCombo
        }
    }

    /// Assigns a combination (`nil` clears it). Returns `false` and changes
    /// nothing when the combination is not usable as a global shortcut.
    @discardableResult
    public func setCombo(_ combo: KeyCombo?, for id: ShortcutID) -> Bool {
        guard records[id] != nil else { return false }
        if let combo {
            guard combo.isValidGlobalShortcut else { return false }
            preferences.set("\(combo.keyCode):\(combo.modifiers.rawValue)", forKey: Self.key(id))
        } else {
            preferences.set(Self.clearedMarker, forKey: Self.key(id))
        }
        rebind()
        return true
    }

    public func resetToDefault(_ id: ShortcutID) {
        preferences.removeValue(forKey: Self.key(id))
        rebind()
    }

    /// The action that already uses `combo`, ignoring `id` itself.
    public func owner(of combo: KeyCombo, excluding id: ShortcutID) -> ShortcutID? {
        order.first { $0 != id && effectiveCombo(for: $0) == combo }
    }

    /// Temporarily releases every hot key (and restores them).
    public func setSuspended(_ suspended: Bool) {
        guard suspended != isSuspended else { return }
        isSuspended = suspended
        rebind()
    }

    // MARK: Internals

    private static let clearedMarker = "none"
    private static func key(_ id: ShortcutID) -> String { "shortcut.\(id.rawValue)" }

    /// `nil`: nothing stored. `.some(nil)`: explicitly cleared. `.some(combo)`: custom.
    private func storedOverride(for id: ShortcutID) -> KeyCombo?? {
        guard let raw = preferences.string(forKey: Self.key(id)) else { return nil }
        if raw == Self.clearedMarker { return .some(nil) }
        let parts = raw.split(separator: ":")
        guard parts.count == 2, let keyCode = UInt32(parts[0]), let modifiers = Int(parts[1]) else { return nil }
        return .some(KeyCombo(keyCode: keyCode, modifiers: .init(rawValue: modifiers)))
    }

    /// Recomputes every binding. The set of shortcuts is tiny, so a full
    /// rebind keeps the conflict rules obvious: first registered wins.
    private func rebind() {
        for id in order {
            if let token = records[id]?.token {
                backend.unregister(token)
                records[id]?.token = nil
            }
        }

        // Arbitration: higher priority claims first, then registration order.
        let claimOrder = order.enumerated()
            .sorted {
                let left = records[$0.element]?.definition.priority ?? 0
                let right = records[$1.element]?.definition.priority ?? 0
                return left != right ? left > right : $0.offset < $1.offset
            }
            .map(\.element)

        var claimed: [KeyCombo: ShortcutID] = [:]
        var statuses: [ShortcutID: ShortcutBindingStatus] = [:]
        for id in claimOrder {
            guard let record = records[id] else { continue }
            let combo = effectiveCombo(for: id)
            let status: ShortcutBindingStatus
            if let combo {
                if let holder = claimed[combo] {
                    status = .conflict(with: holder)
                } else if isSuspended {
                    claimed[combo] = id
                    status = .active
                } else if let token = backend.register(combo, handler: record.handler) {
                    records[id]?.token = token
                    claimed[combo] = id
                    status = .active
                } else {
                    status = .rejectedBySystem
                }
            } else {
                status = .unassigned
            }
            statuses[id] = status
        }

        // Displayed in registration order, whatever the claim order was.
        bindings = order.compactMap { id in
            guard let record = records[id] else { return nil }
            return ShortcutBinding(
                definition: record.definition,
                combo: effectiveCombo(for: id),
                status: statuses[id] ?? .unassigned,
                isCustomised: storedOverride(for: id) != nil
            )
        }
    }
}

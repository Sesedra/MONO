// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Observation

/// A MONO surface that can hold the keyboard: the Command palette, the
/// Clipboard history, the layout picker, the Island when the user is driving
/// it from the keyboard.
public struct FocusSurfaceID: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public var description: String { rawValue }

    public static let command = FocusSurfaceID(rawValue: "command")
    public static let clipboard = FocusSurfaceID(rawValue: "clipboard")
    public static let windowsPicker = FocusSurfaceID(rawValue: "windows.picker")
    public static let island = FocusSurfaceID(rawValue: "island")
}

/// Guarantees that at most one MONO surface captures the keyboard at a time.
///
/// A surface calls `acquire` when it starts taking keys (a panel becoming
/// key, the Island engaging Escape) and `release` when it stops. Acquiring
/// while another surface holds the keyboard first tells that one to yield:
/// it closes or disengages, and only then does the newcomer hold it. So two
/// palettes can never be open on top of each other, and a transient hot key
/// (Escape) can never outlive the surface it belongs to.
///
/// The arbiter knows nothing about windows or events. It is a small state
/// machine, which is what makes the rule testable.
@MainActor
@Observable
public final class KeyboardFocusArbiter {
    private struct Holder {
        let id: FocusSurfaceID
        let owner: ModuleID?
        let yield: @MainActor () -> Void
    }

    @ObservationIgnored private var current: Holder?
    /// The surface holding the keyboard, if any. Observable.
    public private(set) var holder: FocusSurfaceID?

    public init() {}

    public func holds(_ id: FocusSurfaceID) -> Bool { holder == id }

    /// Takes the keyboard for `id`. The previous holder, if it is another
    /// surface, is asked to yield first (its `onYield` runs synchronously and
    /// must close or disengage it). Acquiring what you already hold only
    /// replaces the yield handler.
    public func acquire(_ id: FocusSurfaceID, owner: ModuleID? = nil, onYield: @escaping @MainActor () -> Void) {
        if let previous = current, previous.id != id {
            // Cleared before the callback: a surface that calls `release`
            // while yielding must not disturb the newcomer.
            current = nil
            holder = nil
            previous.yield()
        }
        current = Holder(id: id, owner: owner, yield: onYield)
        holder = id
    }

    /// Gives the keyboard back. Ignored if `id` is not the holder (it already
    /// yielded, or never acquired).
    public func release(_ id: FocusSurfaceID) {
        guard current?.id == id else { return }
        current = nil
        holder = nil
    }

    /// Asks the current holder to yield, whoever it is. Used when the user
    /// turns to another application.
    public func yieldCurrent() {
        guard let previous = current else { return }
        current = nil
        holder = nil
        previous.yield()
    }

    /// A stopping module gives up whatever it holds, without a callback into
    /// a module that is being torn down.
    public func releaseAll(ownedBy owner: ModuleID) {
        guard current?.owner == owner else { return }
        current = nil
        holder = nil
    }
}

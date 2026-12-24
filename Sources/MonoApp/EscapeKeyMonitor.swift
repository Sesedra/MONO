// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Carbon.HIToolbox
import MonoCore
import MonoIsland
import MonoShortcuts

/// Gives the Island the Escape key through a transient hot key: registered
/// when the Island asks (`activate`), unregistered when it lets go.
///
/// The Island's panel never takes keyboard focus and MONO uses no global key
/// monitor (that would need a privacy permission), so this is the only way
/// for Escape to reach it. A hot key takes the key from every application
/// while it is registered, which is why the Island asks for it only while
/// the user is driving it (opened from the keyboard, or clicked inside, and
/// not turned away since: decision D21), and never because it is merely
/// open. With the Island closed, or open and left alone, nothing is
/// registered and Escape reaches the application in front.
@MainActor
final class EscapeKeyMonitor: IslandEscapeKeyMonitoring {
    private let backend: any HotKeyBackend
    private var token: HotKeyToken?

    init(backend: any HotKeyBackend) {
        self.backend = backend
    }

    var isActive: Bool { token != nil }

    func activate(handler: @escaping @MainActor () -> Void) {
        deactivate()
        token = backend.register(KeyCombo(keyCode: UInt32(kVK_Escape), modifiers: []), handler: handler)
    }

    func deactivate() {
        if let token { backend.unregister(token) }
        token = nil
    }
}

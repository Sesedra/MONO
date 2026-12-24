// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoCore
import MonoPermissions

/// What MONO says about each permission, in one place, so that no text
/// outlives the feature it describes. Every text is an English key. The welcome
/// tour says beside each module what it will ask for (`OnboardingCopy.needs`).
///
/// The truth it encodes, for this version:
/// - **Accessibility** is asked for by Windows alone, when the user places a
///   window, never to start the module (D19). Once granted, the resting
///   Island also reads the position of the menus (D55). Clipboard does
///   not use it: pasting into other applications is not implemented.
/// - **Calendar** is used by the Island's Calendar widget, and asked from it.
/// - **Screen Recording** and **Input Monitoring** are used by nothing.
enum PermissionCopy {
    /// The modules of this version that use `kind`. Not the same thing as
    /// `PermissionInfo.usedBy`, which also names modules that are planned.
    static func users(of kind: PermissionKind) -> [ModuleID] {
        switch kind {
        case .accessibility: [.windows, .island]
        case .calendar: [.island]
        case .screenRecording: [.creative]
        case .inputMonitoring: []
        }
    }

    /// The paragraph under a permission in MONO Control ▸ Permissions.
    static func rationale(for kind: PermissionKind) -> String {
        switch kind {
        case .accessibility:
            "Lets MONO move and resize the windows of other applications. Asked for by Windows only, when you place a window, not before. If you granted it, the Island also reads where the menus are, never their names, so as not to hide them. MONO does not read what is in your windows."
        case .calendar:
            PermissionInfo.info(for: kind).rationale
        case .screenRecording:
            "Lets MONO take a still image of what you choose on screen. Used by Creative only, and asked for when you capture, not before."
        case .inputMonitoring:
            "Would let MONO see keys that ordinary global shortcuts cannot capture. No feature of this version uses it, and MONO does not ask for it."
        }
    }
}

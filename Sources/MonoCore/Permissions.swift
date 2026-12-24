// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// System authorisations a MONO module may depend on.
///
/// Iteration 01 needs none of them: the list exists so the Permissions pane can
/// report the real system state and so future modules can declare requirements.
public enum PermissionKind: String, CaseIterable, Sendable, Codable, Identifiable {
    case accessibility
    case screenRecording
    case inputMonitoring
    case calendar

    public var id: String { rawValue }
}

public enum PermissionStatus: String, Sendable, Equatable {
    case granted
    case denied
    /// The system has never asked the user.
    case notDetermined
    /// The system offers no way to tell "denied" from "never asked" for this
    /// permission without prompting. MONO does not prompt just to find out.
    case notGranted

    public var isGranted: Bool { self == .granted }
}

/// Read-only view of permission state. Implemented by `PermissionCenter`
/// (MonoPermissions); faked in tests.
@MainActor
public protocol PermissionProviding: AnyObject {
    func status(of kind: PermissionKind) -> PermissionStatus
    /// Asks the user for a permission, at the moment a feature needs it, and
    /// returns the resulting status. Providers that cannot ask return the
    /// current status without prompting (the default).
    func request(_ kind: PermissionKind) async -> PermissionStatus
    /// Reads `kind` from the system now and returns it. `status(of:)` may be
    /// a cached value; a feature about to act on a permission that the user
    /// can revoke at any time (Accessibility) asks this instead.
    func currentStatus(of kind: PermissionKind) -> PermissionStatus
}

public extension PermissionProviding {
    func missing(from kinds: [PermissionKind]) -> [PermissionKind] {
        kinds.filter { !status(of: $0).isGranted }
    }

    func request(_ kind: PermissionKind) async -> PermissionStatus {
        status(of: kind)
    }

    func currentStatus(of kind: PermissionKind) -> PermissionStatus {
        status(of: kind)
    }
}

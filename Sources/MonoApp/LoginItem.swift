// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Observation
import ServiceManagement

public enum LoginItemStatus: Equatable, Sendable {
    case enabled
    case disabled
    /// Registered, but the user must allow it in System Settings ▸ General ▸ Login Items.
    case requiresApproval
    /// The system cannot register this build (for example, not running from an app bundle).
    case unavailable
}

/// Launch at login. Abstracted so the settings logic can be tested.
@MainActor
public protocol LoginItemControlling: AnyObject {
    var status: LoginItemStatus { get }
    func setEnabled(_ enabled: Bool) throws
}

/// Launch at login through `SMAppService.mainApp`, the public API since
/// macOS 13. No helper app, no launch agent file, nothing privileged; the
/// user can see and revoke it in System Settings ▸ General ▸ Login Items.
@MainActor
public final class SystemLoginItem: LoginItemControlling {
    private let isBundled: Bool

    public init(isBundled: Bool) {
        self.isBundled = isBundled
    }

    public var status: LoginItemStatus {
        guard isBundled else { return .unavailable }
        switch SMAppService.mainApp.status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        case .notRegistered: return .disabled
        case .notFound: return .disabled
        @unknown default: return .unavailable
        }
    }

    public func setEnabled(_ enabled: Bool) throws {
        guard isBundled else { throw LoginItemError.notBundled }
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

public enum LoginItemError: LocalizedError {
    case notBundled

    public var errorDescription: String? {
        "Launch at login needs MONO to run from MONO.app."
    }
}

/// Observable façade over the login item for the settings UI. The system is
/// the source of truth: the toggle always reflects `SMAppService`, never a
/// stored copy that could drift.
@MainActor
@Observable
public final class LoginItemModel {
    public private(set) var status: LoginItemStatus
    public private(set) var lastError: String?
    @ObservationIgnored private let controller: any LoginItemControlling

    public init(controller: any LoginItemControlling) {
        self.controller = controller
        status = controller.status
    }

    public var isOn: Bool { status == .enabled || status == .requiresApproval }

    public func refresh() {
        status = controller.status
    }

    public func setEnabled(_ enabled: Bool) {
        do {
            try controller.setEnabled(enabled)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
        status = controller.status
    }
}

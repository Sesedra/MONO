// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import SystemConfiguration

/// What macOS calls an interface, and what it is.
public struct NetworkInterfaceInfo: Equatable, Sendable {
    public enum Kind: Sendable { case wifi, wired, other }

    /// As System Settings shows it ("Wi-Fi"), in the user's language.
    public var displayName: String?
    public var kind: Kind

    public init(displayName: String?, kind: Kind) {
        self.displayName = displayName
        self.kind = kind
    }
}

/// The names of the interfaces, and the one connections go through now.
public struct NetworkLinks: Equatable, Sendable {
    /// By BSD name (`en0`).
    public var interfaces: [String: NetworkInterfaceInfo]
    /// BSD name. `nil` when the Mac has no route to a network. With a VPN
    /// it may be a tunnel, which has no name of its own.
    public var primary: String?

    public init(interfaces: [String: NetworkInterfaceInfo] = [:], primary: String? = nil) {
        self.interfaces = interfaces
        self.primary = primary
    }
}

/// Reads the names and the primary interface from SystemConfiguration, on
/// this Mac: no request leaves it. No network name (SSID) is read, that
/// would need the location permission.
@MainActor
final class NetworkLinkReader {
    private lazy var store = SCDynamicStoreCreate(nil, "MONO" as CFString, nil, nil)

    func interfaces() -> [String: NetworkInterfaceInfo] {
        let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
        return all.reduce(into: [:]) { found, interface in
            guard let name = SCNetworkInterfaceGetBSDName(interface) as String? else { return }
            let kind: NetworkInterfaceInfo.Kind = switch SCNetworkInterfaceGetInterfaceType(interface) {
            case kSCNetworkInterfaceTypeIEEE80211?: .wifi
            case kSCNetworkInterfaceTypeEthernet?: .wired
            default: .other
            }
            found[name] = NetworkInterfaceInfo(
                displayName: SCNetworkInterfaceGetLocalizedDisplayName(interface) as String?, kind: kind
            )
        }
    }

    func primary() -> String? {
        guard let store else { return nil }
        for key in ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6"] {
            if let state = SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any],
               let name = state["PrimaryInterface"] as? String { return name }
        }
        return nil
    }
}

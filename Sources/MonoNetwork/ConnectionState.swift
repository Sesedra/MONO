// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Network

/// What macOS says of the current connection. Sends nothing.
///
/// For the one exchange that `NetworkService` does not carry: Sparkle cannot
/// be told to respect Low Data Mode when it reads its list of versions, so
/// MONO looks before letting it start.
public enum ConnectionState: Sendable {
    case usable, offline, lowData

    public static func current() async -> ConnectionState {
        let monitor = NWPathMonitor()
        defer { monitor.cancel() }
        let paths = AsyncStream<NWPath> { stream in
            monitor.pathUpdateHandler = { stream.yield($0) }
            monitor.start(queue: DispatchQueue(label: "MonoNetwork.ConnectionState"))
        }
        for await path in paths {
            guard path.status == .satisfied else { return .offline }
            return path.isConstrained ? .lowData : .usable
        }
        return .offline
    }
}

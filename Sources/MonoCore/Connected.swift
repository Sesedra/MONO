// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Observation

// Connected features: what MONO may ask of the network, declared in full.
//
// A module never opens a connection. It puts a question to `ConnectedServing`,
// and the one service that answers checks the user's agreement, the server,
// the path and the name of every parameter against the declarations below.
// What is not declared here cannot be sent. See docs/network.md.

/// One feature that needs the network, off until the user turns it on.
public struct ConnectedFeature: Identifiable, Hashable, Sendable {
    /// A place the feature may ask, and the only parameters it may send there.
    public struct Endpoint: Hashable, Sendable {
        public let host: String
        public let path: String
        public let parameters: Set<String>
        /// Numbers rounded before they leave, by parameter: a position good
        /// to a kilometre is enough for the weather.
        public let decimals: [String: Int]

        public init(host: String, path: String, parameters: Set<String>, decimals: [String: Int] = [:]) {
            self.host = host
            self.path = path
            self.parameters = parameters
            self.decimals = decimals
        }
    }

    public let id: String
    /// English keys: what it is for, what leaves the Mac, who receives it.
    public let title: String
    public let purpose: String
    public let sends: String
    public let service: String
    /// What the service says of its own rules and of what it keeps.
    public let terms: URL?
    public let endpoints: [Endpoint]
    /// Raised when `sends` or the service changes: an older agreement no
    /// longer counts and the user is asked again.
    public let disclosureVersion: Int
    /// An answer is not asked again before this, whatever the server says.
    public let minimumFreshness: TimeInterval
    public let hourlyLimit: Int
    public let maximumBytes: Int
    /// False when the answers would say something about the user's habits:
    /// they then live in memory only.
    public let keepsOnDisk: Bool
    /// Not in the public version (see `ConnectedCatalog.lyrics`).
    public let isExperimental: Bool

    public init(
        id: String, title: String, purpose: String, sends: String, service: String, terms: URL? = nil,
        endpoints: [Endpoint],
        disclosureVersion: Int = 1, minimumFreshness: TimeInterval, hourlyLimit: Int, maximumBytes: Int = 1_000_000,
        keepsOnDisk: Bool, isExperimental: Bool = false
    ) {
        self.id = id
        self.title = title
        self.purpose = purpose
        self.sends = sends
        self.service = service
        self.terms = terms
        self.endpoints = endpoints
        self.disclosureVersion = disclosureVersion
        self.minimumFreshness = minimumFreshness
        self.hourlyLimit = hourlyLimit
        self.maximumBytes = maximumBytes
        self.keepsOnDisk = keepsOnDisk
        self.isExperimental = isExperimental
    }
}

/// Every feature that may use the network, and all it may say.
public enum ConnectedCatalog {
    public static let weather = ConnectedFeature(
        id: "weather", title: "Weather", purpose: "The weather of a town you choose, on the Island.",
        sends: "The town you type and MONO's language, then the position of the town to about one kilometre.",
        service: "Open-Meteo", terms: URL(string: "https://open-meteo.com/en/terms"),
        endpoints: [
            .init(
                host: "api.open-meteo.com", path: "/v1/forecast",
                parameters: ["latitude", "longitude", "current", "hourly", "daily", "timezone", "timeformat", "forecast_days"],
                decimals: ["latitude": 2, "longitude": 2]
            ),
            .init(host: "geocoding-api.open-meteo.com", path: "/v1/search", parameters: ["name", "count", "language", "format"]),
        ],
        minimumFreshness: 30 * 60, hourlyLimit: 20, keepsOnDisk: true
    )


    /// Says that a version exists and, when the user asks, installs it.
    ///
    /// The one feature that `NetworkService` does not carry: Sparkle opens its
    /// own connections, from `MonoUpdates` alone (docs/secure-updates.md). The
    /// list of versions comes from MONO's site; the file from GitHub, which
    /// hands the download over to its own file servers. The limits below are
    /// those of `NetworkService` and do not apply to it.
    public static let updates = ConnectedFeature(
        id: "updates", title: "Updates", purpose: "Says when a new version of MONO exists, once a day at most, and installs it when you ask.",
        sends: "The request itself, with the version of MONO. If you press Download, also which version you want.",
        service: "MONO's site for the list of versions, then GitHub and its file servers for the file",
        terms: URL(string: "https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement"),
        endpoints: [
            .init(host: MonoProject.siteHost, path: MonoProject.feedPath, parameters: []),
            .init(host: "github.com", path: MonoProject.archivesPath, parameters: []),
        ],
        disclosureVersion: 2, minimumFreshness: 3600, hourlyLimit: 4, keepsOnDisk: true
    )

    public static let all = [weather, updates]
}

/// A question. Always a read (GET); there is no way to send a body.
public struct ConnectedRequest: Hashable, Sendable {
    public let feature: ConnectedFeature
    public let host: String
    public let path: String
    public let query: [String: String]

    public init(_ feature: ConnectedFeature, host: String, path: String, query: [String: String]) {
        self.feature = feature
        self.host = host
        self.path = path
        self.query = query
    }
}

public enum ConnectedAnswer: Equatable, Sendable {
    /// What the server said, and when. `isStale`: shown because nothing newer
    /// can be had now (no connection, a server in trouble).
    case data(Data, at: Date, isStale: Bool)
    /// The server knows nothing about it (404). Not a failure.
    case notFound
    /// The user has not agreed, or withdrew. Nothing was sent.
    case notAllowed
    /// Not something this feature declared. Nothing was sent.
    case refused
    case offline
    /// The connection works and the user asked macOS to spare it (Low Data
    /// Mode). MONO sends nothing, and says why.
    case lowData
    /// Asked enough for now, by MONO's limit or the server's.
    case limited(until: Date)
    case failed
}

@MainActor
public protocol ConnectedServing: AnyObject {
    func answer(to request: ConnectedRequest) async -> ConnectedAnswer
}

/// Used when no network service is there: every feature must live with it.
@MainActor
public final class NoConnectedService: ConnectedServing {
    public init() {}
    public func answer(to request: ConnectedRequest) async -> ConnectedAnswer { .notAllowed }
}

/// What the user agreed to, feature by feature. Off by default, and withdrawn
/// in one gesture.
@MainActor
@Observable
public final class ConnectedConsent {
    @ObservationIgnored private let store: any PreferencesStoring
    private var agreed: [String: Int]
    @ObservationIgnored private var withdrawals: [@MainActor (ConnectedFeature) -> Void] = []

    public init(store: any PreferencesStoring, features: [ConnectedFeature] = ConnectedCatalog.all) {
        self.store = store
        agreed = Dictionary(uniqueKeysWithValues: features.compactMap { feature in
            store.int(forKey: Self.key(feature)).map { (feature.id, $0) }
        })
    }

    public func isAllowed(_ feature: ConnectedFeature) -> Bool {
        agreed[feature.id].map { $0 >= feature.disclosureVersion } ?? false
    }

    /// Called from a control that shows `sends` and `service`, never by code.
    public func allow(_ feature: ConnectedFeature) {
        agreed[feature.id] = feature.disclosureVersion
        store.set(feature.disclosureVersion, forKey: Self.key(feature))
    }

    public func withdraw(_ feature: ConnectedFeature) {
        agreed[feature.id] = nil
        store.removeValue(forKey: Self.key(feature))
        for handler in withdrawals { handler(feature) }
    }

    /// Everything stops and what was kept is erased, whoever withdraws. For
    /// the services of the application, which live as long as it does.
    public func onWithdraw(_ handler: @escaping @MainActor (ConnectedFeature) -> Void) { withdrawals.append(handler) }

    private static func key(_ feature: ConnectedFeature) -> String { "connected.\(feature.id).agreed" }
}

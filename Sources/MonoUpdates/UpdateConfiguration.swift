// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// What the application's own Info.plist says of its updates. It is sealed by
/// the code signature, unlike the preferences: neither the address nor the
/// key can be changed by writing a preference.
public struct UpdateConfiguration: Equatable, Sendable {
    /// The signed list of versions.
    public let feed: URL
    /// The only place a file may be downloaded from.
    public let archives: URL

    public static let feedKey = "SUFeedURL"
    public static let publicKeyKey = "SUPublicEDKey"
    public static let archivesKey = "MonoUpdateArchives"

    /// `nil` when this copy cannot recognise its updates: no key, or not an
    /// Ed25519 one. MONO then says so and never starts Sparkle.
    public init?(info: [String: Any]) {
        guard let key = info[Self.publicKeyKey] as? String, Data(base64Encoded: key)?.count == 32,
              let feed = Self.place(info[Self.feedKey]), let archives = Self.place(info[Self.archivesKey]),
              archives.absoluteString.hasSuffix("/")
        else { return nil }
        self.feed = feed
        self.archives = archives
    }

    /// The feed is on this Mac (a test): no connection is used to reach it.
    public var staysOnThisMac: Bool { Self.isLoopback(feed) }

    /// The feed is signed, and what it says is still held to what MONO
    /// declares to the user: the file comes from the announced place.
    func allows(_ file: URL?) -> Bool {
        guard let file, let parts = URLComponents(url: file, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              !parts.percentEncodedPath.contains(".."), !parts.percentEncodedPath.contains("%")
        else { return false }
        return file.absoluteString.hasPrefix(archives.absoluteString)
    }

    /// HTTPS, or this very Mac.
    private static func place(_ value: Any?) -> URL? {
        guard let text = value as? String, let url = URL(string: text), url.host != nil,
              url.scheme == "https" || (url.scheme == "http" && isLoopback(url))
        else { return nil }
        return url
    }

    private static func isLoopback(_ url: URL) -> Bool { url.host == "127.0.0.1" }
}

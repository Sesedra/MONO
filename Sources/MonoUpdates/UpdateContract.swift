// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

// What the application knows of an update. The engine (Sparkle, behind
// `SparkleUpdater`) publishes it; the settings pane and the Island draw it.

/// A version that can be installed.
public struct UpdateOffer: Equatable, Codable, Sendable {
    /// "0.5.0-beta.2", as shown.
    public let version: String
    /// What decides which one is newer.
    public let build: String
    public let publishedAt: Date?
    /// Plain text or simple Markdown. Never HTML: MONO has no web view.
    public let notes: String?
    public let bytes: Int64?
    public let isBeta: Bool

    public init(version: String, build: String, publishedAt: Date? = nil, notes: String? = nil, bytes: Int64? = nil, isBeta: Bool = false) {
        self.version = version
        self.build = build
        self.publishedAt = publishedAt
        self.notes = notes
        self.bytes = bytes
        self.isBeta = isBeta
    }
}

/// Why an update did not happen. Each has its own sentence and its own way out.
public enum UpdateProblem: String, CaseIterable, Sendable, Error {
    case offline, lowData
    /// The list of versions could not be read or is not signed as it should.
    case feedUnreadable
    case downloadFailed
    /// The file is not the one that was signed. Nothing was installed.
    case badSignature
    case diskFull
    /// MONO runs from the disk image, a read-only folder or a folder it may not write to.
    case notInstallable
    case installationFailed
}

public enum UpdatePhase: Equatable, Sendable {
    case idle
    case checking
    case upToDate
    case available(UpdateOffer)
    /// 0 to 1; `nil` while the size is unknown.
    case downloading(UpdateOffer, progress: Double?)
    case preparing(UpdateOffer, progress: Double?)
    /// Verified and waiting for the user: MONO relaunches only when told to.
    case ready(UpdateOffer)
    case installing(UpdateOffer)
    /// The offer, if one was known: "Try Again" goes back to it.
    case failed(UpdateProblem, UpdateOffer?)
}

/// A newer version exists and this Mac cannot run it.
public struct UpdateRequirement: Equatable, Sendable {
    public let version: String
    /// "15.0": the macOS it needs.
    public let system: String

    public init(version: String, system: String) {
        self.version = version
        self.system = system
    }
}

public enum UpdateChannel: String, CaseIterable, Sendable {
    case stable, beta
}

/// Nothing here acts without the user's agreement to the "updates" connected feature.
@MainActor
public protocol UpdateServing: AnyObject {
    // Observable facts: read inside view bodies.
    var phase: UpdatePhase { get }
    var lastCheck: Date? { get }
    var isAllowed: Bool { get }
    var checksAutomatically: Bool { get set }
    var channel: UpdateChannel { get set }

    func check()
    /// From `.available`: downloads and verifies, then waits in `.ready`.
    func download()
    /// Stops a check or a download; back to what was known.
    func cancel()
    /// From `.ready`, after the user pressed the button.
    func installAndRelaunch()
    /// Do not speak of this version again.
    func skip()

    /// False when this copy holds no key to recognise its updates (a build
    /// made from the sources). Nothing is asked then, and the pane says so.
    var isConfigured: Bool { get }
    /// With `.upToDate`: the newer version that needs a newer macOS, if any.
    var requirement: UpdateRequirement? { get }
}

public extension UpdateServing {
    var isConfigured: Bool { true }
    var requirement: UpdateRequirement? { nil }
}

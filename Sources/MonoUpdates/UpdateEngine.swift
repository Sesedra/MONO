// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// What does the work: Sparkle in the application, a fake in the tests.
/// It runs one session at a time, only after `begin`, and decides nothing.
@MainActor
public protocol UpdateEngine: AnyObject {
    var onEvent: @MainActor (UpdateEngineEvent) -> Void { get set }
    /// Reads the list of versions. Ends with `.ended`, whatever happened.
    func begin(channel: UpdateChannel)
    /// After `.found`: download, verify and prepare.
    func accept()
    /// After `.ready`: replaces the application and opens it again.
    func install()
    /// Stops at whatever point the session is. Nothing more is reported but `.ended`.
    func abandon()
    /// Erases what the engine keeps on its own.
    func forget()
}

public enum UpdateEngineEvent: Equatable, Sendable {
    /// Newer, for this Mac and this channel. Waits for `accept` or `abandon`.
    case found(UpdateOffer)
    case nothingNewer(UpdateRequirement?)
    case downloading(Double?)
    case preparing(Double?)
    /// Verified. Waits for `install` or `abandon`.
    case ready
    case failed(UpdateProblem)
    case ended
}

/// One exchange with a server, for the journal of MONO Control ▸ Connections.
public struct UpdateExchange: Equatable, Sendable {
    public enum Outcome: Sendable { case answered, offline, lowData, failed }
    public let host: String
    /// `nil`: Sparkle does not say.
    public let bytes: Int?
    public let outcome: Outcome
}

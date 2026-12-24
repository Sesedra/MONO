// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public struct TransportRequest: Equatable, Sendable {
    public let url: URL
    /// Only what `NetworkService` sets: identification and revalidation.
    public let headers: [String: String]
    public let maximumBytes: Int
}

public struct TransportResponse: Equatable, Sendable {
    public let status: Int
    /// Names in lower case.
    public let headers: [String: String]
    public let body: Data

    public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }
}

public enum TransportError: Error, Equatable { case offline, lowData, tooLarge, redirected, failed }

/// Reaches nobody: every question ends "offline". What the application uses
/// unless it is told otherwise, so that no test and no render ever connects.
public struct NoTransport: NetworkTransport {
    public init() {}
    public func send(_ request: TransportRequest) async throws(TransportError) -> TransportResponse { throw .offline }
}

/// Carries one request. Decides nothing: the rules are in `NetworkService`.
public protocol NetworkTransport: Sendable {
    func send(_ request: TransportRequest) async throws(TransportError) -> TransportResponse
}

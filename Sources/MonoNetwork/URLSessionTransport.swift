// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// The only file of MONO's own that opens a connection (`SourceRulesQATests.oneWayOut`).
/// Sparkle opens its own, from `MonoUpdates`.
///
/// The session keeps nothing and says nothing about the user: no cookie, no
/// credential, no cache of its own, no language. It follows no redirection to
/// another server, and respects Low Data Mode.
public final class URLSessionTransport: NSObject, NetworkTransport, URLSessionTaskDelegate {
    private let session: URLSession

    /// - Parameter protocols: for tests, which never reach a server.
    public init(protocols: [AnyClass] = []) {
        session = URLSession(configuration: Self.configuration(protocols: protocols))
    }

    deinit { session.invalidateAndCancel() }

    static func configuration(protocols: [AnyClass] = []) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.waitsForConnectivity = false
        configuration.allowsConstrainedNetworkAccess = false
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 20
        configuration.httpMaximumConnectionsPerHost = 2
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        if !protocols.isEmpty { configuration.protocolClasses = protocols }
        return configuration
    }

    public func send(_ request: TransportRequest) async throws(TransportError) -> TransportResponse {
        var query = URLRequest(url: request.url)
        query.httpShouldHandleCookies = false
        // The system would otherwise add the user's languages.
        query.setValue("*", forHTTPHeaderField: "Accept-Language")
        for (name, value) in request.headers { query.setValue(value, forHTTPHeaderField: name) }
        do {
            let (bytes, response) = try await session.bytes(for: query, delegate: self)
            guard let response = response as? HTTPURLResponse else { throw TransportError.failed }
            if (300..<400).contains(response.statusCode), response.statusCode != 304 { throw TransportError.redirected }
            guard response.expectedContentLength <= Int64(request.maximumBytes) else {
                bytes.task.cancel()
                throw TransportError.tooLarge
            }
            var body = Data()
            for try await byte in bytes {
                body.append(byte)
                if body.count > request.maximumBytes {
                    bytes.task.cancel()
                    throw TransportError.tooLarge
                }
            }
            var headers: [String: String] = [:]
            for (name, value) in response.allHeaderFields {
                if let name = name as? String, let value = value as? String { headers[name.lowercased()] = value }
            }
            return TransportResponse(status: response.statusCode, headers: headers, body: body)
        } catch let error as TransportError {
            throw error
        } catch let error as URLError {
            if error.networkUnavailableReason == .constrained { throw .lowData }
            throw Self.offlineCodes.contains(error.code) ? .offline : .failed
        } catch {
            throw .failed
        }
    }

    private static let offlineCodes: Set<URLError.Code> = [
        .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
        .timedOut, .dataNotAllowed, .internationalRoamingOff, .callIsActive,
    ]

    /// To the same server only, and never down to an unencrypted one.
    static func allows(from origin: URL?, to target: URL?) -> Bool {
        guard let origin, let target else { return false }
        return target.scheme == "https" && target.host != nil && target.host == origin.host
    }

    public func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        Self.allows(from: task.originalRequest?.url, to: request.url) ? request : nil
    }
}

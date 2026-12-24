// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Observation

/// The one way out of MONO to the network. It answers questions from the
/// modules, in this order: did the user agree, is it declared, is the answer
/// already here, may we ask again now. Only then does it send anything.
///
/// It never asks by itself: no timer, no retry, no refresh in the background.
@MainActor
@Observable
public final class NetworkService: ConnectedServing {
    /// For the user's eyes in MONO Control: that something was asked, not what.
    public struct JournalEntry: Identifiable, Equatable, Sendable {
        public enum Outcome: String, Sendable { case answered, unchanged, notFound, offline, lowData, limited, failed }

        public let id: Int
        public let feature: String
        public let host: String
        public let date: Date
        public let bytes: Int
        /// False when the exchange was not carried here and its size is not told.
        public let isSizeKnown: Bool
        public let outcome: Outcome
    }

    public static let journalCapacity = 50
    /// An answer is never called fresh for longer, whatever the server says.
    static let maximumFreshness: TimeInterval = 7 * 24 * 3600

    public private(set) var journal: [JournalEntry] = []

    @ObservationIgnored private let consent: ConnectedConsent
    @ObservationIgnored private let makeTransport: @MainActor () -> any NetworkTransport
    /// Made at the first question: nothing agreed to, nothing loaded.
    @ObservationIgnored private lazy var transport = makeTransport()
    @ObservationIgnored private let cache: NetworkCache
    @ObservationIgnored private let identification: String
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private var running: [String: (id: Int, feature: String, task: Task<ConnectedAnswer, Never>)] = [:]
    @ObservationIgnored private var questionCount = 0
    /// When each feature asked, over the last hour.
    @ObservationIgnored private var asked: [String: [Date]] = [:]
    /// Until when a server asked to be left alone.
    @ObservationIgnored private var quiet: [String: Date] = [:]
    @ObservationIgnored private var journalCount = 0

    /// - Parameters:
    ///   - identification: the User-Agent: the application, its version and a
    ///     public link. Never anything about the user.
    ///   - cacheFolder: `nil` keeps everything in memory.
    public init(
        consent: ConnectedConsent, transport: @autoclosure @escaping @MainActor () -> any NetworkTransport, cacheFolder: URL?, identification: String,
        now: @escaping @MainActor () -> Date = { .now }
    ) {
        self.consent = consent
        makeTransport = transport
        self.identification = identification
        self.now = now
        cache = NetworkCache(folder: cacheFolder)
        consent.onWithdraw { [weak self] feature in self?.forget(feature) }
    }

    public var runningCount: Int { running.count }

    /// An exchange carried by something else than this service: the updates,
    /// by Sparkle. The user finds every exchange of MONO in one place.
    public func record(_ feature: ConnectedFeature, host: String, bytes: Int?, outcome: JournalEntry.Outcome) {
        // Withdrawn meanwhile: its lines were erased, and none comes back.
        guard consent.isAllowed(feature) else { return }
        note(feature, host, bytes, outcome)
    }

    // MARK: Questions

    public func answer(to request: ConnectedRequest) async -> ConnectedAnswer {
        guard consent.isAllowed(request.feature) else { return .notAllowed }
        guard let url = Self.url(for: request) else { return .refused }
        let key = NetworkCache.key(for: url)
        // The same question, asked twice at once, is sent once.
        if let same = running[key] { return await same.task.value }
        let task = Task { await self.ask(url, key: key, for: request.feature) }
        questionCount += 1
        let id = questionCount
        running[key] = (id, request.feature.id, task)
        let answer = await task.value
        // Not a newer question with the same address, asked after the user
        // withdrew and agreed again.
        if running[key]?.id == id { running[key] = nil }
        return answer
    }

    private func ask(_ url: URL, key: String, for feature: ConnectedFeature) async -> ConnectedAnswer {
        let known = await cache.answer(key, feature: feature.id, onDisk: feature.keepsOnDisk)
        if let known, known.freshUntil > now() { return Self.answer(known, isStale: false) }
        if let until = pause(of: feature, host: url.host ?? "") {
            return known.map { Self.answer($0, isStale: true) } ?? .limited(until: until)
        }
        // Withdrawn while the cache was read: nothing leaves.
        guard consent.isAllowed(feature), !Task.isCancelled else { return .notAllowed }
        asked[feature.id, default: []].append(now())

        var headers = ["User-Agent": identification, "Accept": "application/json"]
        headers["If-None-Match"] = known?.etag
        headers["If-Modified-Since"] = known?.lastModified
        let result: Result<TransportResponse, TransportError>
        do {
            result = .success(try await transport.send(
                TransportRequest(url: url, headers: headers, maximumBytes: feature.maximumBytes)
            ))
        } catch { result = .failure(error) }
        // Withdrawn meanwhile: the answer is neither shown nor kept.
        guard consent.isAllowed(feature), !Task.isCancelled else { return .notAllowed }
        return await receive(result, known: known, key: key, host: url.host ?? "", feature: feature)
    }

    private func receive(
        _ result: Result<TransportResponse, TransportError>, known: CachedAnswer?, key: String, host: String,
        feature: ConnectedFeature
    ) async -> ConnectedAnswer {
        let fallback = known.map { Self.answer($0, isStale: true) }
        let response: TransportResponse
        switch result {
        case .failure(let error):
            switch error {
            case .offline, .lowData:
                // It reached nobody: it does not count against the limit.
                _ = asked[feature.id]?.popLast()
                note(feature, host, 0, error == .offline ? .offline : .lowData)
                return fallback ?? (error == .offline ? .offline : .lowData)
            case .tooLarge, .redirected, .failed:
                note(feature, host, 0, .failed)
                return fallback ?? .failed
            }
        case .success(let answered): response = answered
        }
        let fresh = Self.freshness(of: response, minimum: feature.minimumFreshness, now: now())
        switch response.status {
        case 200:
            note(feature, host, response.body.count, .answered)
            let kept = CachedAnswer(
                storedAt: now(), freshUntil: fresh, etag: response.headers["etag"],
                lastModified: response.headers["last-modified"], isMissing: false, body: response.body
            )
            await keep(kept, key, feature)
            return Self.answer(kept, isStale: false)
        case 304:
            guard var kept = known else { return .failed }
            note(feature, host, 0, .unchanged)
            kept.freshUntil = fresh
            await keep(kept, key, feature)
            return Self.answer(kept, isStale: false)
        case 404:
            note(feature, host, 0, .notFound)
            let kept = CachedAnswer(storedAt: now(), freshUntil: fresh, etag: nil, lastModified: nil, isMissing: true, body: Data())
            await keep(kept, key, feature)
            return .notFound
        case 429, 503:
            note(feature, host, 0, .limited)
            let until = Self.retryDate(response.headers["retry-after"], now: now())
            quiet[host] = until
            return fallback ?? .limited(until: until)
        default:
            note(feature, host, 0, .failed)
            return fallback ?? .failed
        }
    }

    private func keep(_ answer: CachedAnswer, _ key: String, _ feature: ConnectedFeature) async {
        await cache.store(answer, key, feature: feature.id, onDisk: feature.keepsOnDisk)
        // Withdrawn while it was being written.
        if !consent.isAllowed(feature) { await cache.erase(feature: feature.id) }
    }

    /// Consent withdrawn: what runs stops, what was kept is erased.
    private func forget(_ feature: ConnectedFeature) {
        for (key, entry) in running where entry.feature == feature.id {
            entry.task.cancel()
            running[key] = nil
        }
        asked[feature.id] = nil
        journal.removeAll { $0.feature == feature.id }
        Task { [cache] in await cache.erase(feature: feature.id) }
    }

    // MARK: Rules

    /// Until when the feature must wait, `nil` when it may ask now.
    private func pause(of feature: ConnectedFeature, host: String) -> Date? {
        let time = now()
        if let until = quiet[host] {
            if until > time { return until }
            quiet[host] = nil
        }
        let recent = (asked[feature.id] ?? []).filter { time.timeIntervalSince($0) < 3600 }
        asked[feature.id] = recent
        guard recent.count >= feature.hourlyLimit, let first = recent.first else { return nil }
        return first.addingTimeInterval(3600)
    }

    /// The address, or `nil` when the feature did not declare that place or
    /// one of the parameters. Always HTTPS. Parameters in a fixed order, so
    /// that one question has one address.
    static func url(for request: ConnectedRequest) -> URL? {
        guard let endpoint = request.feature.endpoints.first(where: { $0.host == request.host && $0.path == request.path }),
              Set(request.query.keys).isSubset(of: endpoint.parameters)
        else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = endpoint.host
        components.path = endpoint.path
        var items: [URLQueryItem] = []
        for (name, value) in request.query.sorted(by: { $0.key < $1.key }) {
            guard let places = endpoint.decimals[name] else {
                items.append(URLQueryItem(name: name, value: value))
                continue
            }
            // A position that cannot be read as a number is not sent as it is.
            guard let number = Double(value), number.isFinite else { return nil }
            items.append(URLQueryItem(name: name, value: String(format: "%.\(places)f", locale: Locale(identifier: "en_US_POSIX"), number)))
        }
        components.queryItems = items.isEmpty ? nil : items
        // `+` is a space for many servers: a title may hold one.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }

    static func freshness(of response: TransportResponse, minimum: TimeInterval, now: Date) -> Date {
        var seconds: TimeInterval = 0
        if let control = response.headers["cache-control"]?.lowercased(),
           let part = control.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { $0.hasPrefix("max-age=") }) {
            seconds = TimeInterval(part.dropFirst(8)) ?? 0
        } else if let expires = response.headers["expires"].flatMap(httpDate) {
            seconds = expires.timeIntervalSince(now)
        }
        guard seconds.isFinite else { return now.addingTimeInterval(minimum) }
        return now.addingTimeInterval(min(max(seconds, minimum), maximumFreshness))
    }

    /// "120" or a date; a minute when the server does not say, a day at most.
    static func retryDate(_ header: String?, now: Date) -> Date {
        let asked = header.flatMap { TimeInterval($0) } ?? header.flatMap(httpDate)?.timeIntervalSince(now) ?? 60
        return now.addingTimeInterval(min(max(asked.isFinite ? asked : 60, 1), 24 * 3600))
    }

    static func httpDate(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: text)
    }

    private static func answer(_ kept: CachedAnswer, isStale: Bool) -> ConnectedAnswer {
        kept.isMissing ? .notFound : .data(kept.body, at: kept.storedAt, isStale: isStale)
    }

    private func note(_ feature: ConnectedFeature, _ host: String, _ bytes: Int?, _ outcome: JournalEntry.Outcome) {
        journalCount += 1
        journal.append(JournalEntry(
            id: journalCount, feature: feature.id, host: host, date: now(), bytes: bytes ?? 0, isSizeKnown: bytes != nil, outcome: outcome
        ))
        if journal.count > Self.journalCapacity { journal.removeFirst(journal.count - Self.journalCapacity) }
    }
}

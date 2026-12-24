// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Testing
@testable import MonoNetwork

/// Answers without a network, and remembers what it was asked.
private final class FakeTransport: NetworkTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _sent: [TransportRequest] = []
    private var _answer: Result<TransportResponse, TransportError> = .success(.init(status: 200, body: Data("one".utf8)))
    private var gate: CheckedContinuation<Void, Never>?
    private var _holds = false

    var sent: [TransportRequest] { lock.withLock { _sent } }
    func answers(_ answer: Result<TransportResponse, TransportError>) { lock.withLock { _answer = answer } }
    func hold() { lock.withLock { _holds = true } }
    func release() {
        lock.withLock { () -> CheckedContinuation<Void, Never>? in
            defer { gate = nil; _holds = false }
            return gate
        }?.resume()
    }
    var isHolding: Bool { lock.withLock { gate != nil } }

    func send(_ request: TransportRequest) async throws(TransportError) -> TransportResponse {
        let holds = lock.withLock { _sent.append(request); return _holds }
        if holds { await withCheckedContinuation { waiter in lock.withLock { gate = waiter } } }
        return try lock.withLock { _answer }.get()
    }
}

private let feature = ConnectedFeature(
    id: "test", title: "Test", purpose: "", sends: "", service: "",
    endpoints: [.init(host: "api.example.com", path: "/v1/thing", parameters: ["q", "latitude"], decimals: ["latitude": 2])],
    minimumFreshness: 600, hourlyLimit: 3, keepsOnDisk: true
)

@MainActor
private final class Rig {
    let preferences = InMemoryPreferences()
    let transport = FakeTransport()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mono-network-\(UUID().uuidString)")
    var clock = Date(timeIntervalSince1970: 1_000_000)
    lazy var consent = ConnectedConsent(store: preferences, features: [feature])
    lazy var service = makeService()

    init(allowed: Bool = true) { if allowed { consent.allow(feature) } }
    deinit { try? FileManager.default.removeItem(at: folder) }

    func makeService() -> NetworkService {
        NetworkService(
            consent: consent, transport: self.transport, cacheFolder: folder, identification: "MONO/test",
            now: { [unowned self] in clock }
        )
    }

    func ask(_ query: [String: String] = ["q": "a"], host: String = "api.example.com", path: String = "/v1/thing") async -> ConnectedAnswer {
        await service.answer(to: ConnectedRequest(feature, host: host, path: path, query: query))
    }

    func until(_ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    var files: [String] {
        (FileManager.default.enumerator(atPath: folder.path)?.allObjects as? [String] ?? []).filter { $0.contains("/") }
    }
}

@MainActor
@Suite struct NetworkConsentTests {
    @Test func nothingLeavesWithoutAgreement() async {
        let rig = Rig(allowed: false)
        #expect(await rig.ask() == .notAllowed)
        #expect(rig.transport.sent.isEmpty && rig.service.journal.isEmpty)
    }

    @Test func everyFeatureIsOffAtFirst() {
        let consent = ConnectedConsent(store: InMemoryPreferences())
        #expect(ConnectedCatalog.all.allSatisfy { !consent.isAllowed($0) })
    }

    @Test func anAgreementLastsUntilTheDisclosureChanges() {
        let store = InMemoryPreferences()
        ConnectedConsent(store: store, features: [feature]).allow(feature)
        #expect(ConnectedConsent(store: store, features: [feature]).isAllowed(feature))
        let changed = ConnectedFeature(
            id: "test", title: "", purpose: "", sends: "more", service: "", endpoints: [], disclosureVersion: 2,
            minimumFreshness: 0, hourlyLimit: 1, keepsOnDisk: false
        )
        #expect(!ConnectedConsent(store: store, features: [changed]).isAllowed(changed))
    }

    @Test func withdrawingErasesWhatWasKept() async {
        let rig = Rig()
        _ = await rig.ask()
        #expect(rig.files.count == 1 && rig.service.journal.count == 1)
        rig.consent.withdraw(feature)
        await rig.until { rig.files.isEmpty }
        #expect(rig.files.isEmpty && rig.service.journal.isEmpty && rig.preferences.allKeys().isEmpty)
        #expect(await rig.ask() == .notAllowed && rig.transport.sent.count == 1)
    }

    @Test func withdrawingDuringAQuestionDropsItsAnswer() async {
        let rig = Rig()
        rig.transport.hold()
        let question = Task { await rig.ask() }
        await rig.until { rig.transport.isHolding }
        rig.consent.withdraw(feature)
        rig.transport.release()
        #expect(await question.value == .notAllowed)
        #expect(rig.files.isEmpty && rig.service.runningCount == 0)
    }
}

@MainActor
@Suite struct NetworkDeclarationTests {
    @Test func onlyWhatIsDeclaredCanBeSent() async {
        let rig = Rig()
        #expect(await rig.ask(host: "evil.example.com") == .refused)
        #expect(await rig.ask(path: "/v1/other") == .refused)
        #expect(await rig.ask(["q": "a", "clipboard": "secret"]) == .refused)
        #expect(await rig.ask(["latitude": "nowhere"]) == .refused)
        #expect(rig.transport.sent.isEmpty)
    }

    @Test func aPositionLeavesRounded() async {
        let rig = Rig()
        _ = await rig.ask(["latitude": "48.858370012"])
        #expect(rig.transport.sent.map(\.url.absoluteString) == ["https://api.example.com/v1/thing?latitude=48.86"])
    }

    @Test func aTitleIsDataWhateverItHolds() async {
        let rig = Rig()
        _ = await rig.ask(["q": "a&latitude=1#x + é/../"])
        let url = rig.transport.sent[0].url
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        #expect(items == [URLQueryItem(name: "q", value: "a&latitude=1#x + é/../")])
        #expect(!url.absoluteString.contains("+") && url.path == "/v1/thing" && url.fragment == nil)
    }

    @Test func theHeadersSayNothingOfTheUser() async {
        let rig = Rig()
        _ = await rig.ask()
        #expect(rig.transport.sent[0].headers == ["User-Agent": "MONO/test", "Accept": "application/json"])
    }

    /// Sparkle's exchanges are listed with the others, and erased with them.
    @Test func anExchangeCarriedElsewhereIsListedOnlyWhileAllowed() {
        let store = InMemoryPreferences()
        let consent = ConnectedConsent(store: store)
        let service = NetworkService(consent: consent, transport: NoTransport(), cacheFolder: nil, identification: "MONO/test")
        service.record(ConnectedCatalog.updates, host: "a.example", bytes: 5, outcome: .answered)
        #expect(service.journal.isEmpty)
        consent.allow(ConnectedCatalog.updates)
        service.record(ConnectedCatalog.updates, host: "a.example", bytes: 5, outcome: .answered)
        service.record(ConnectedCatalog.updates, host: "b.example", bytes: nil, outcome: .failed)
        #expect(service.journal.map(\.isSizeKnown) == [true, false] && service.journal.map(\.bytes) == [5, 0])
        consent.withdraw(ConnectedCatalog.updates)
        service.record(ConnectedCatalog.updates, host: "a.example", bytes: 5, outcome: .answered)
        #expect(service.journal.isEmpty)
    }

    /// The catalogue as it will be shown to the user.
    @Test func theCatalogueIsComplete() {
        for feature in ConnectedCatalog.all {
            #expect(!feature.title.isEmpty && !feature.purpose.isEmpty && !feature.sends.isEmpty && !feature.service.isEmpty)
            #expect(feature.hourlyLimit <= 60 && feature.minimumFreshness >= 1800)
        }
        #expect(ConnectedCatalog.updates.endpoints.allSatisfy { $0.parameters.isEmpty }, "nothing but the request")
        #expect(ConnectedCatalog.weather.endpoints[0].decimals == ["latitude": 2, "longitude": 2])
    }
}

@MainActor
@Suite struct NetworkCacheAndLimitTests {
    @Test func aFreshAnswerIsNotAskedAgain() async {
        let rig = Rig()
        let first = await rig.ask()
        rig.clock += 599
        #expect(await rig.ask() == first && rig.transport.sent.count == 1)
        // From the disk too, after a restart.
        rig.service = rig.makeService()
        #expect(await rig.ask() == first && rig.transport.sent.count == 1)
        rig.clock += 2
        _ = await rig.ask()
        #expect(rig.transport.sent.count == 2)
    }

    @Test func anOldAnswerIsRevalidated() async {
        let rig = Rig()
        rig.transport.answers(.success(.init(status: 200, headers: ["etag": "\"v1\""], body: Data("one".utf8))))
        _ = await rig.ask()
        rig.clock += 700
        rig.transport.answers(.success(.init(status: 304)))
        let asked = rig.clock.addingTimeInterval(-700)
        #expect(await rig.ask() == .data(Data("one".utf8), at: asked, isStale: false))
        #expect(rig.transport.sent[1].headers["If-None-Match"] == "\"v1\"")
        #expect(rig.service.journal.map(\.outcome) == [.answered, .unchanged])
    }

    @Test func withoutAConnectionTheLastAnswerStays() async {
        let rig = Rig()
        rig.transport.answers(.failure(.offline))
        #expect(await rig.ask() == .offline)
        rig.transport.answers(.success(.init(status: 200, body: Data("one".utf8))))
        _ = await rig.ask()
        let known = rig.clock
        rig.clock += 700
        rig.transport.answers(.failure(.offline))
        #expect(await rig.ask() == .data(Data("one".utf8), at: known, isStale: true))
    }

    @Test func theHourlyLimitHoldsAndEnds() async {
        let rig = Rig()
        for word in ["a", "b", "c"] { _ = await rig.ask(["q": word]) }
        #expect(await rig.ask(["q": "d"]) == .limited(until: rig.clock.addingTimeInterval(3600)))
        #expect(rig.transport.sent.count == 3)
        rig.clock += 3601
        _ = await rig.ask(["q": "d"])
        #expect(rig.transport.sent.count == 4)
    }

    /// Found on a Mac sharing a phone's connection: MONO said "no connection".
    @Test func lowDataModeIsNamedAndCostsNothing() async {
        let rig = Rig()
        rig.transport.answers(.failure(.lowData))
        for _ in 0..<5 { #expect(await rig.ask() == .lowData) }
        #expect(rig.service.journal.last?.outcome == .lowData)
        rig.transport.answers(.success(.init(status: 200, body: Data("one".utf8))))
        guard case .data = await rig.ask() else { return #expect(Bool(false), "what never left was counted") }
    }

    @Test func aServerThatAsksForQuietGetsIt() async {
        let rig = Rig()
        rig.transport.answers(.success(.init(status: 429, headers: ["retry-after": "120"])))
        #expect(await rig.ask() == .limited(until: rig.clock.addingTimeInterval(120)))
        rig.clock += 119
        #expect(await rig.ask(["q": "b"]) == .limited(until: rig.clock.addingTimeInterval(1)))
        #expect(rig.transport.sent.count == 1)
        rig.clock += 2
        rig.transport.answers(.success(.init(status: 200)))
        _ = await rig.ask()
        #expect(rig.transport.sent.count == 2)
    }

    @Test func nothingThereIsRemembered() async {
        let rig = Rig()
        rig.transport.answers(.success(.init(status: 404)))
        #expect(await rig.ask() == .notFound)
        #expect(await rig.ask() == .notFound && rig.transport.sent.count == 1)
    }

    @Test func theSameQuestionAskedAtOnceIsSentOnce() async {
        let rig = Rig()
        rig.transport.hold()
        let questions = (0..<10).map { _ in Task { await rig.ask() } }
        await rig.until { rig.transport.isHolding }
        try? await Task.sleep(for: .milliseconds(50))
        rig.transport.release()
        for question in questions {
            #expect(await question.value == .data(Data("one".utf8), at: rig.clock, isStale: false))
        }
        #expect(rig.transport.sent.count == 1 && rig.service.runningCount == 0)
    }

    @Test func fileNamesDoNotSayWhatWasAsked() async {
        let rig = Rig()
        _ = await rig.ask(["q": "private-title"])
        #expect(rig.files.allSatisfy { !$0.contains("private") && !$0.contains("example") })
    }

    @Test func theJournalIsBoundedAndNamesNoParameter() async {
        let rig = Rig()
        for index in 0..<80 {
            rig.clock += 3601
            _ = await rig.ask(["q": "word\(index)"])
        }
        #expect(rig.service.journal.count == NetworkService.journalCapacity)
        #expect(!String(describing: rig.service.journal).contains("word"))
    }

    @Test func headersOfTheServerAreReadWithinBounds() {
        let now = Date(timeIntervalSince1970: 0)
        func freshness(_ headers: [String: String]) -> TimeInterval {
            NetworkService.freshness(of: .init(status: 200, headers: headers), minimum: 600, now: now).timeIntervalSince1970
        }
        #expect(freshness([:]) == 600)
        #expect(freshness(["cache-control": "public, max-age=3600"]) == 3600)
        #expect(freshness(["cache-control": "max-age=1"]) == 600)
        #expect(freshness(["cache-control": "max-age=999999999999"]) == NetworkService.maximumFreshness)
        #expect(freshness(["cache-control": "max-age=nan"]) == 600)
        #expect(freshness(["expires": "Thu, 01 Jan 1970 02:00:00 GMT"]) == 7200)
        #expect(NetworkService.retryDate("Thu, 01 Jan 1970 00:05:00 GMT", now: now).timeIntervalSince1970 == 300)
        #expect(NetworkService.retryDate("1e300", now: now).timeIntervalSince1970 == 86_400)
        #expect(NetworkService.retryDate(nil, now: now).timeIntervalSince1970 == 60)
    }
}

/// Stands in for a server inside the real session.
private final class StubServer: URLProtocol {
    nonisolated(unsafe) static var respond: (URLRequest) -> (Int, [String: String], Data) = { _ in (200, [:], Data()) }
    nonisolated(unsafe) static var seen: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.seen.append(request)
        let (status, headers, body) = Self.respond(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized) struct URLSessionTransportTests {
    private let request = TransportRequest(url: URL(string: "https://api.example.com/v1")!, headers: ["User-Agent": "MONO/test"], maximumBytes: 100)

    @Test func itSendsWhatItIsGivenAndNoLanguage() async throws {
        StubServer.seen = []
        StubServer.respond = { _ in (200, ["ETag": "x"], Data("ok".utf8)) }
        let answer = try await URLSessionTransport(protocols: [StubServer.self]).send(request)
        #expect(answer == TransportResponse(status: 200, headers: ["etag": "x"], body: Data("ok".utf8)))
        let sent = try #require(StubServer.seen.first)
        #expect(sent.httpMethod == "GET" && sent.value(forHTTPHeaderField: "User-Agent") == "MONO/test")
        #expect(sent.value(forHTTPHeaderField: "Accept-Language") == "*" && sent.value(forHTTPHeaderField: "Cookie") == nil)
    }

    @Test func anAnswerTooLongIsCut() async {
        StubServer.respond = { _ in (200, [:], Data(count: 5000)) }
        await #expect(throws: TransportError.tooLarge) {
            try await URLSessionTransport(protocols: [StubServer.self]).send(request)
        }
    }

    @Test func theSessionKeepsNothing() {
        let configuration = URLSessionTransport.configuration()
        #expect(configuration.httpCookieStorage == nil && configuration.urlCache == nil && configuration.urlCredentialStorage == nil)
        #expect(!configuration.allowsConstrainedNetworkAccess && !configuration.waitsForConnectivity)
    }

    @Test func redirectionsStayOnTheSameServerAndEncrypted() {
        let origin = URL(string: "https://api.example.com/a")
        #expect(URLSessionTransport.allows(from: origin, to: URL(string: "https://api.example.com/b")))
        #expect(!URLSessionTransport.allows(from: origin, to: URL(string: "http://api.example.com/b")))
        #expect(!URLSessionTransport.allows(from: origin, to: URL(string: "https://other.example.com/b")))
        #expect(!URLSessionTransport.allows(from: origin, to: nil))
    }
}

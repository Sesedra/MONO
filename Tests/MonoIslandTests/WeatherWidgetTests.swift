// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import MonoDesignSystem
import Testing
@testable import MonoIsland

/// Answers without a network and remembers the questions.
@MainActor
private final class FakeService: ConnectedServing {
    var next: ConnectedAnswer
    private(set) var asked: [ConnectedRequest] = []
    init(_ next: ConnectedAnswer) { self.next = next }
    func answer(to request: ConnectedRequest) async -> ConnectedAnswer {
        asked.append(request)
        return next
    }
}

private let noon = Date(timeIntervalSince1970: 1_798_110_000)

/// An answer in the form the service gives (observed on 2026-12-23).
private func answer(
    code: Int = 2, temperature: Double = 14, isDay: Int = 1, hours: [(code: Int, chance: Int)] = [], from start: Date = noon
) -> Data {
    let times = hours.indices.map { Int(start.timeIntervalSince1970) + 3600 * ($0 + 1) }
    let midnight = Int(start.timeIntervalSince1970) - 12 * 3600
    return Data("""
    {"utc_offset_seconds":3600,"timezone":"Europe/Paris","current":{"time":\(Int(start.timeIntervalSince1970)),"interval":900,
    "temperature_2m":\(temperature),"weather_code":\(code),"is_day":\(isDay)},
    "hourly":{"time":\(times),"temperature_2m":\(hours.map { _ in 10.0 }),"precipitation_probability":\(hours.map(\.chance)),"weather_code":\(hours.map(\.code))},
    "daily":{"time":[\(midnight),\(midnight + 86400)],"temperature_2m_max":[16.4,9],"temperature_2m_min":[7.6,2]}}
    """.utf8)
}

@MainActor
private final class WeatherRig {
    let store = InMemoryPreferences()
    lazy var settings = WeatherSettings(store: store)
    lazy var consent = ConnectedConsent(store: store)
    let service: FakeService
    var clock = noon
    private(set) var opened = 0
    private(set) lazy var widget = makeWidget()

    private func makeWidget() -> WeatherWidget {
        WeatherWidget(
            settings: settings, consent: consent, service: service, openSettings: { [unowned self] in opened += 1 },
            now: { [unowned self] in clock }, sleep: { if $0 > .seconds(1) { try await Task.sleep(for: .seconds(600)) } }
        )
    }

    init(_ next: ConnectedAnswer? = nil, allowed: Bool = true, town: Bool = true) {
        service = FakeService(next ?? .data(answer(), at: noon, isStale: false))
        if allowed { consent.allow(ConnectedCatalog.weather) }
        if town { settings.place = WeatherPlace(name: "Lyon", region: "France", latitude: 45.74906, longitude: 4.84789) }
    }
}

@MainActor
@Suite struct WeatherWidgetTests {
    @Test func nothingIsAskedWithoutAgreementOrTown() async {
        for (allowed, town) in [(false, true), (true, false), (false, false)] {
            let rig = WeatherRig(allowed: allowed, town: town)
            rig.widget.start()
            rig.widget.setVisible(true)
            await rig.widget.refresh()
            #expect(rig.service.asked.isEmpty)
            guard case .locked = rig.widget.availability else { Issue.record("not locked"); continue }
            rig.widget.unlockAction?.perform()
            #expect(rig.opened == 1)
            rig.widget.stop()
        }
    }

    @Test func itAsksWhenShownAndNotBefore() async throws {
        let rig = WeatherRig()
        #expect(rig.widget.isOffByDefault)
        rig.widget.setVisible(true)
        rig.widget.start()
        #expect(rig.widget.availability == .loading)
        try await Task.sleep(for: .milliseconds(30))
        #expect(rig.service.asked.isEmpty)
        rig.widget.setVisible(true)
        #expect(await eventually { rig.widget.availability == .available })
        #expect(rig.service.asked.count == 1)
        #expect(rig.widget.moment?.day?.high == 16.4)
        #expect(rig.widget.unlockAction == nil)
        rig.widget.stop()
        #expect(rig.widget.moment == nil && !rig.widget.isStarted)
    }

    @Test func everythingAskedIsDeclared() async {
        let place = WeatherPlace(name: "Lyon", region: "", latitude: 45.74906, longitude: 4.84789)!
        let service = FakeService(.failed)
        _ = await WeatherQuestions.towns(named: " Lyon ", language: "fr", from: service)
        for request in service.asked + [WeatherQuestions.forecast(place)] {
            let endpoint = request.feature.endpoints.first { $0.host == request.host && $0.path == request.path }
            #expect(endpoint != nil && Set(request.query.keys).isSubset(of: endpoint?.parameters ?? []))
        }
        #expect(service.asked.first?.query["name"] == "Lyon")
        #expect(place.latitude == 45.75 && place.longitude == 4.85, "about a kilometre, on disk too")
    }

    @Test(arguments: [
        (ConnectedAnswer.offline, IslandWidgetAvailability.unavailable(message: "No connection")),
        (.lowData, .unavailable(message: "Low Data Mode")),
        (.limited(until: noon), .unavailable(message: "Asked enough for now")),
        (.failed, .error(message: "The weather could not be read")),
        (.data(Data("{}".utf8), at: noon, isStale: false), .error(message: "The weather could not be read")),
    ])
    func trouble(_ next: ConnectedAnswer, _ expected: IslandWidgetAvailability) async {
        let rig = WeatherRig(next)
        rig.widget.start()
        await rig.widget.refresh()
        #expect(rig.widget.availability == expected)
        rig.widget.stop()
    }

    @Test func anOldAnswerSaysItsHourThenLeaves() async {
        let rig = WeatherRig(.data(answer(), at: noon, isStale: true))
        rig.widget.start()
        rig.clock = noon + 2 * 3600
        await rig.widget.refresh()
        #expect(rig.widget.moment?.asOf == noon)
        rig.clock = noon + 4 * 3600
        await rig.widget.refresh()
        #expect(rig.widget.availability == .unavailable(message: "No connection"))
        rig.widget.stop()
    }

    /// Found by the review: the temperature of the morning, shown as the evening's.
    @Test func reopeningLaterDoesNotShowOldWeatherAsNew() async {
        let rig = WeatherRig()
        rig.widget.start()
        rig.widget.setVisible(true)
        #expect(await eventually { rig.widget.moment != nil })
        rig.widget.setVisible(false)
        rig.clock = noon + 2 * 3600
        rig.widget.setVisible(true)
        #expect(rig.widget.moment?.asOf == noon)
        rig.widget.setVisible(false)
        rig.clock = noon + 8 * 3600
        rig.widget.setVisible(true)
        #expect(rig.widget.moment == nil && rig.widget.availability == .loading)
        rig.widget.stop()
    }

    @Test func anotherTownOrAWithdrawalForgetsTheReport() async {
        let rig = WeatherRig()
        rig.widget.start()
        rig.widget.setVisible(true)
        #expect(await eventually { rig.widget.moment != nil })
        rig.settings.place = WeatherPlace(name: "Quito", region: "", latitude: -0.23, longitude: -78.52)
        #expect(await eventually { rig.service.asked.last?.query["latitude"] == "-0.23" && rig.widget.moment != nil })
        rig.consent.withdraw(ConnectedCatalog.weather)
        #expect(await eventually { rig.widget.moment == nil })
        guard case .locked = rig.widget.availability else { return #expect(Bool(false)) }
        rig.widget.stop()
    }
}

@Suite struct WeatherModelTests {
    private func moment(_ data: Data, after hours: Double = 0) throws -> WeatherMoment {
        let report = try #require(WeatherReport(data, receivedAt: noon))
        return try #require(WeatherMoment(report, at: noon + hours * 3600))
    }

    @Test func rainIsSaidOnlyWhenItIsLikely() throws {
        #expect(try moment(answer(hours: [(2, 10), (61, 30), (63, 70)])).outlook == .expected(.rain, at: noon + 3 * 3600))
        #expect(try moment(answer(hours: [(2, 10), (61, 49)])).outlook == .now)
        // Likely, yet beyond what MONO looks at.
        #expect(try moment(answer(hours: Array(repeating: (2, 0), count: 12) + [(63, 90)])).outlook == .now)
    }

    @Test func aRainSaysWhenItEnds() throws {
        #expect(try moment(answer(code: 63, hours: [(63, 90), (3, 5)])).outlook == .ends(at: noon + 2 * 3600))
        #expect(try moment(answer(code: 63, hours: [(63, 90), (80, 90)])).outlook == .now)
    }

    @Test func theDayIsTheOneOfThatMoment() throws {
        #expect(try moment(answer()).day?.high == 16.4)
        let late = try #require(WeatherReport(answer(), receivedAt: noon + 12.5 * 3600))
        #expect(WeatherMoment(late, at: noon + 13 * 3600)?.day?.high == 9)
    }

    @Test func everyDocumentedCodeHasASky() {
        for code in [0, 1, 2, 3, 45, 48, 51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 71, 73, 75, 77, 80, 81, 82, 85, 86, 95, 96, 99] {
            #expect(WeatherCondition(code: code) != nil, "\(code)")
        }
        #expect(WeatherCondition(code: 42) == nil && WeatherCondition(code: -1) == nil)
    }

    @Test func aStrangeAnswerIsRefused() {
        for text in ["", "[]", "{}", #"{"error":true,"reason":"x"}"#] { #expect(WeatherReport(Data(text.utf8), receivedAt: noon) == nil) }
        #expect(WeatherReport(answer(code: 42), receivedAt: noon) == nil)
        #expect(WeatherReport(answer(temperature: 900), receivedAt: noon) == nil)
    }

    @Test func degreesFollowTheRegionOrTheUser() {
        let us = Locale(identifier: "en_US"), france = Locale(identifier: "fr_FR")
        #expect(WeatherUnit.automatic.text(14, locale: france) == "14°")
        #expect(WeatherUnit.automatic.text(14, locale: us) == "57°")
        #expect(WeatherUnit.celsius.text(-0.4, locale: us) == "0°")
        #expect(WeatherUnit.fahrenheit.text(0, locale: france) == "32°")
    }

    @Test @MainActor func townsAreRead() throws {
        let found = try #require(WeatherQuestions.towns(in: Data("""
        {"results":[{"id":1,"name":"Lyon","latitude":45.74906,"longitude":4.84789,"admin1":"Auvergne-Rhône-Alpes","country":"France"},
        {"id":2,"name":"Lyon","latitude":45.7491,"longitude":4.8479},{"id":3,"name":"Nowhere","latitude":120,"longitude":0}]}
        """.utf8)))
        #expect(found.map(\.region) == ["Auvergne-Rhône-Alpes, France"])
        #expect(WeatherQuestions.towns(in: Data(#"{"generationtime_ms":0.5}"#.utf8)) == [])
        #expect(WeatherQuestions.towns(in: Data("no".utf8)) == nil)
    }

    @Test @MainActor func theTownAndTheUnitLast() {
        let store = InMemoryPreferences()
        let settings = WeatherSettings(store: store)
        #expect(settings.place == nil && settings.unit == .automatic)
        settings.place = WeatherPlace(name: "Quito", region: "Ecuador", latitude: -0.22985, longitude: -78.52495)
        settings.unit = .fahrenheit
        let again = WeatherSettings(store: store)
        #expect(again.place == settings.place && again.unit == .fahrenheit)
        again.place = nil
        #expect(WeatherSettings(store: store).place == nil)
    }

    /// Small text on every sky, WCAG AA.
    @Test func theWordsAreReadableOnEverySky() {
        func luminance(_ hex: UInt32) -> Double {
            let parts = [16, 8, 0].map { shift -> Double in
                let value = Double((hex >> UInt32(shift)) & 0xFF) / 255
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
        }
        for condition in WeatherCondition.allCases {
            for isNight in [false, true] {
                let sky = WeatherSky(condition: condition, isNight: isNight)
                let pair = [luminance(sky.canvas.hex), luminance(sky.ink.hex)].sorted()
                #expect((pair[1] + 0.05) / (pair[0] + 0.05) >= 4.5, "\(condition) \(isNight)")
            }
        }
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Observation

// The weather of a town the user typed, from Open-Meteo, through the one
// service that connects (docs/network.md). No location permission, no
// position of the Mac: a town, rounded to a kilometre.

/// A town, as chosen in MONO Control.
public struct WeatherPlace: Codable, Hashable, Identifiable, Sendable {
    public let name: String
    /// "Auvergne-Rhône-Alpes, France": tells two towns of one name apart.
    public let region: String
    public let latitude: Double
    public let longitude: Double
    public var id: String { "\(latitude),\(longitude)" }

    /// `nil` for a position that is not on Earth. Two decimals are all MONO
    /// keeps: about a kilometre.
    public init?(name: String, region: String, latitude: Double, longitude: Double) {
        guard !name.isEmpty, (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        self.name = String(name.prefix(80))
        self.region = String(region.prefix(120))
        self.latitude = (latitude * 100).rounded() / 100
        self.longitude = (longitude * 100).rounded() / 100
    }
}

public enum WeatherUnit: String, CaseIterable, Sendable, PreferenceValue {
    /// What the region of the Mac uses.
    case automatic, celsius, fahrenheit

    func usesFahrenheit(_ locale: Locale) -> Bool {
        switch self {
        case .automatic: UnitTemperature(forLocale: locale) == .fahrenheit
        case .celsius: false
        case .fahrenheit: true
        }
    }

    /// "14°", from degrees Celsius.
    func text(_ celsius: Double, locale: Locale = .current) -> String {
        let value = usesFahrenheit(locale) ? celsius * 9 / 5 + 32 : celsius
        let rounded = Int(min(max(value, -200), 200).rounded())
        return rounded.formatted(.number.locale(locale)) + "°"
    }
}

@MainActor
@Observable
public final class WeatherSettings {
    enum Keys {
        static let place = "weather.place"
        static let unit = "weather.unit"
    }

    @ObservationIgnored private let store: any PreferencesStoring

    public var place: WeatherPlace? {
        didSet {
            if let data = place.flatMap({ try? JSONEncoder().encode($0) }) {
                store.set(data, forKey: Keys.place)
            } else {
                store.removeValue(forKey: Keys.place)
            }
        }
    }
    public var unit: WeatherUnit { didSet { unit.write(to: store, key: Keys.unit) } }

    public init(store: any PreferencesStoring) {
        self.store = store
        place = store.data(forKey: Keys.place).flatMap { try? JSONDecoder().decode(WeatherPlace.self, from: $0) }
        unit = WeatherUnit.read(from: store, key: Keys.unit) ?? .automatic
        if place == nil { store.keepAside(Keys.place) }
    }
}

/// The sky in seven words, from the codes of the World Meteorological Organization.
public enum WeatherCondition: String, CaseIterable, Sendable {
    case clear, cloudy, overcast, fog, rain, snow, storm

    init?(code: Int) {
        switch code {
        case 0, 1: self = .clear
        case 2: self = .cloudy
        case 3: self = .overcast
        case 45, 48: self = .fog
        case 51...67, 80...82: self = .rain
        case 71...77, 85, 86: self = .snow
        case 95...99: self = .storm
        default: return nil
        }
    }

    var isWet: Bool { self == .rain || self == .snow || self == .storm }
}

/// One answer, as it was received.
public struct WeatherReport: Equatable, Sendable {
    struct Hour: Equatable, Sendable {
        var start: Date
        var temperature: Double
        /// 0 to 100.
        var chance: Int
        var condition: WeatherCondition?
    }

    struct Day: Equatable, Sendable {
        var start: Date
        var low: Double
        var high: Double
    }

    var receivedAt: Date
    var temperature: Double
    var condition: WeatherCondition
    var isDay: Bool
    var hours: [Hour]
    var days: [Day]
    var timeZone: TimeZone

    init(receivedAt: Date, temperature: Double, condition: WeatherCondition, isDay: Bool, hours: [Hour], days: [Day], timeZone: TimeZone) {
        self.receivedAt = receivedAt
        self.temperature = temperature
        self.condition = condition
        self.isDay = isDay
        self.hours = hours
        self.days = days
        self.timeZone = timeZone
    }

    private struct Answer: Decodable {
        struct Current: Decodable { var temperature_2m: Double; var weather_code: Int; var is_day: Int }
        struct Hourly: Decodable {
            var time: [Double]
            var temperature_2m: [Double?]
            var precipitation_probability: [Double?]?
            var weather_code: [Int?]
        }
        struct Daily: Decodable { var time: [Double]; var temperature_2m_max: [Double?]; var temperature_2m_min: [Double?] }
        var utc_offset_seconds: Int
        var timezone: String?
        var current: Current
        var hourly: Hourly
        var daily: Daily
    }

    /// `nil` when the answer is not what the service documents: nothing is
    /// guessed from half an answer.
    init?(_ data: Data, receivedAt: Date) {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data),
              let condition = WeatherCondition(code: answer.current.weather_code),
              (-100...70).contains(answer.current.temperature_2m),
              let zone = answer.timezone.flatMap(TimeZone.init(identifier:)) ?? TimeZone(secondsFromGMT: answer.utc_offset_seconds)
        else { return nil }
        let hourly = answer.hourly, daily = answer.daily
        let hours = zip(hourly.time, zip(hourly.temperature_2m, hourly.weather_code)).enumerated().compactMap { index, item -> Hour? in
            guard let temperature = item.1.0 else { return nil }
            let chances = hourly.precipitation_probability ?? []
            let chance = index < chances.count ? chances[index] ?? 0 : 0
            return Hour(
                start: Date(timeIntervalSince1970: item.0), temperature: temperature,
                chance: Int(min(max(chance, 0), 100)), condition: item.1.1.flatMap(WeatherCondition.init(code:))
            )
        }
        let days = zip(daily.time, zip(daily.temperature_2m_min, daily.temperature_2m_max)).compactMap { time, range -> Day? in
            guard let low = range.0, let high = range.1 else { return nil }
            return Day(start: Date(timeIntervalSince1970: time), low: low, high: high)
        }
        self.init(
            receivedAt: receivedAt, temperature: answer.current.temperature_2m, condition: condition,
            isDay: answer.current.is_day != 0, hours: hours, days: days, timeZone: zone
        )
    }
}

/// What a report says at one moment.
struct WeatherMoment: Equatable, Sendable {
    enum Outlook: Equatable, Sendable {
        case now
        /// Dry now, and wet at that hour.
        case expected(WeatherCondition, at: Date)
        /// Wet now, and dry from that hour.
        case ends(at: Date)
    }

    var temperature: Double
    var condition: WeatherCondition
    var isDay: Bool
    var outlook: Outlook
    var day: WeatherReport.Day?
    var timeZone: TimeZone
    /// When the report was received, if it is too old to pass for the present.
    var asOf: Date?

    /// Below this, a forecast is a possibility and MONO says nothing of it.
    static let chance = 50
    /// How far ahead MONO looks.
    static let horizon: TimeInterval = 12 * 3600
    static let recent: TimeInterval = 3600
    /// Older than this, a report is no longer shown.
    static let limit: TimeInterval = 3 * 3600

    /// `nil` when the report is too old to be shown at all.
    init?(_ report: WeatherReport, at now: Date) {
        let age = now.timeIntervalSince(report.receivedAt)
        guard age < Self.limit else { return nil }
        temperature = report.temperature
        condition = report.condition
        isDay = report.isDay
        timeZone = report.timeZone
        asOf = age > Self.recent ? report.receivedAt : nil
        day = report.days.last { $0.start <= now }
        outlook = .now
        let ahead = report.hours.filter { $0.start > now && $0.start.timeIntervalSince(now) <= Self.horizon }
        if condition.isWet {
            if let dry = ahead.first(where: { $0.condition?.isWet == false }) { outlook = .ends(at: dry.start) }
        } else if let wet = ahead.first(where: { $0.chance >= Self.chance && $0.condition?.isWet == true }), let kind = wet.condition {
            outlook = .expected(kind, at: wet.start)
        }
    }
}

/// The two questions MONO puts to Open-Meteo.
@MainActor
public enum WeatherQuestions {
    /// Shown beside the data, as the terms of the service ask.
    public static let attribution = URL(string: "https://open-meteo.com/")!

    static func forecast(_ place: WeatherPlace) -> ConnectedRequest {
        ConnectedRequest(ConnectedCatalog.weather, host: "api.open-meteo.com", path: "/v1/forecast", query: [
            "latitude": String(place.latitude), "longitude": String(place.longitude),
            "current": "temperature_2m,weather_code,is_day",
            "hourly": "temperature_2m,precipitation_probability,weather_code",
            "daily": "temperature_2m_max,temperature_2m_min",
            "timezone": "auto", "timeformat": "unixtime", "forecast_days": "2",
        ])
    }

    public enum Search: Equatable, Sendable {
        case found([WeatherPlace])
        case nothing, offline, lowData, limited, failed
    }

    /// Asked when the user presses Return, not at each letter.
    public static func towns(named text: String, language: String, from service: any ConnectedServing) async -> Search {
        let name = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        guard name.count >= 2 else { return .nothing }
        let answer = await service.answer(to: ConnectedRequest(
            ConnectedCatalog.weather, host: "geocoding-api.open-meteo.com", path: "/v1/search",
            query: ["name": name, "count": "6", "language": language, "format": "json"]
        ))
        switch answer {
        case .data(let data, _, _):
            guard let towns = towns(in: data) else { return .failed }
            return towns.isEmpty ? .nothing : .found(towns)
        case .notFound: return .nothing
        case .offline: return .offline
        case .lowData: return .lowData
        case .limited: return .limited
        case .notAllowed, .refused, .failed: return .failed
        }
    }

    static func towns(in data: Data) -> [WeatherPlace]? {
        struct Answer: Decodable {
            struct Town: Decodable { var name: String; var latitude: Double; var longitude: Double; var admin1: String?; var country: String? }
            /// Absent when nothing was found.
            var results: [Town]?
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
        var seen: Set<String> = []
        return (answer.results ?? []).compactMap {
            WeatherPlace(
                name: $0.name, region: [$0.admin1, $0.country].compactMap { $0 }.joined(separator: ", "),
                latitude: $0.latitude, longitude: $0.longitude
            )
        }.filter { seen.insert($0.id).inserted }
    }
}

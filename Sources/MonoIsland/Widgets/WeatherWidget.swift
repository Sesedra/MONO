// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import Observation
import SwiftUI

/// The weather of the chosen town. It asks when the Island opens, at most
/// every half hour, and never while nothing shows it. Without a connection it
/// says so, and the Island goes on.
@MainActor
@Observable
public final class WeatherWidget: IslandWidget {
    public let id = IslandWidgetID.weather
    public let title = "Weather"
    public let symbolName = "cloud.sun"
    public let priority = 8
    public let drawsOwnTile = true
    public let isOffByDefault = true

    enum Trouble: Equatable { case offline, lowData, limited, unreadable }

    private(set) var moment: WeatherMoment?
    private(set) var trouble: Trouble?
    /// Grows at each click: what the character hops to.
    private(set) var hops = 0

    @ObservationIgnored let settings: WeatherSettings
    @ObservationIgnored private let consent: ConnectedConsent
    @ObservationIgnored private let service: any ConnectedServing
    @ObservationIgnored private let openSettings: @MainActor () -> Void
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let sleep: @MainActor (Duration) async throws -> Void

    @ObservationIgnored private var report: WeatherReport?
    @ObservationIgnored private var reportPlace: WeatherPlace?
    @ObservationIgnored private var observation: ObservationToken?
    @ObservationIgnored private var visit: Task<Void, Never>?
    @ObservationIgnored private var isVisible = false
    @ObservationIgnored private(set) var isStarted = false

    static let pace: Duration = .seconds(30 * 60)

    public init(
        settings: WeatherSettings, consent: ConnectedConsent, service: any ConnectedServing,
        openSettings: @escaping @MainActor () -> Void,
        now: @escaping @MainActor () -> Date = { .now },
        sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.settings = settings
        self.consent = consent
        self.service = service
        self.openSettings = openSettings
        self.now = now
        self.sleep = sleep
    }

    // MARK: Contract

    private var isAllowed: Bool { consent.isAllowed(ConnectedCatalog.weather) }

    public var availability: IslandWidgetAvailability {
        guard isAllowed else { return .locked(message: "Off until you allow it") }
        guard settings.place != nil else { return .locked(message: "Which town?") }
        if moment != nil { return .available }
        return switch trouble {
        case nil: .loading
        case .offline: .unavailable(message: "No connection")
        case .lowData: .unavailable(message: "Low Data Mode")
        case .limited: .unavailable(message: "Asked enough for now")
        case .unreadable: .error(message: "The weather could not be read")
        }
    }

    public var unlockAction: IslandWidgetAction? {
        guard !isAllowed || settings.place == nil else { return nil }
        return IslandWidgetAction(
            id: "weather.setUp", title: isAllowed ? "Choose a Town…" : "Set Up…", symbolName: "slider.horizontal.3"
        ) { [openSettings] in openSettings() }
    }

    public func expandedHeight(for density: IslandDensity) -> CGFloat { IslandExpressiveTile.height(for: density) }
    public func makeCompactView(context: IslandWidgetContext) -> AnyView { AnyView(EmptyView()) }
    public func makeExpandedView(context: IslandWidgetContext) -> AnyView {
        AnyView(WeatherTileView(widget: self, density: context.density))
    }

    // MARK: Lifetime

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        // Another town, or an agreement given or withdrawn, while running.
        observation = observeContinuously({ [settings, consent] in
            _ = settings.place
            _ = consent.isAllowed(ConnectedCatalog.weather)
        }, onChange: { [weak self] in self?.settingsChanged() })
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false
        setVisible(false)
        observation?.cancel()
        observation = nil
        forget()
    }

    public func setVisible(_ visible: Bool) {
        let visible = visible && isStarted
        guard visible != isVisible else { return }
        isVisible = visible
        visit?.cancel()
        // What was true at the last opening may not be now: said before asking.
        if visible, let report {
            let shown = WeatherMoment(report, at: now())
            if shown != moment { moment = shown }
        }
        visit = visible ? Task { [weak self] in await self?.stay() } : nil
    }

    func hop() { hops += 1 }

    // MARK: Behaviour

    private func settingsChanged() {
        guard !isAllowed || settings.place != reportPlace else { return }
        forget()
        guard isVisible else { return }
        visit?.cancel()
        visit = Task { [weak self] in await self?.stay() }
    }

    private func forget() {
        report = nil
        reportPlace = nil
        if moment != nil { moment = nil }
        if trouble != nil { trouble = nil }
    }

    /// While the Island is open: once after its first frame, then every half
    /// hour if it stays open that long.
    private func stay() async {
        do {
            try await sleep(IslandOpening.dataDelay)
            while !Task.isCancelled {
                await refresh()
                try await sleep(Self.pace)
            }
        } catch {}
    }

    func refresh() async {
        guard isAllowed, let place = settings.place else { return }
        let answer = await service.answer(to: WeatherQuestions.forecast(place))
        // Closed, another town, or withdrawn meanwhile.
        guard isStarted, isAllowed, settings.place == place else { return }
        var new = trouble
        switch answer {
        case .data(let data, let date, _):
            if let read = WeatherReport(data, receivedAt: date) {
                report = read
                reportPlace = place
                new = nil
            } else { new = .unreadable }
        case .offline: new = .offline
        case .lowData: new = .lowData
        case .limited: new = .limited
        case .notFound, .refused, .failed: new = .unreadable
        case .notAllowed: new = nil
        }
        let shown = report.flatMap { WeatherMoment($0, at: now()) }
        // An old answer too old to be shown came because nothing newer could.
        if report != nil, shown == nil, new == nil { new = .offline }
        if shown != moment { moment = shown }
        if new != trouble { trouble = new }
    }
}

// MARK: - Words

enum WeatherCopy {
    static func title(_ condition: WeatherCondition, isDay: Bool = true) -> LocalizedStringKey {
        switch condition {
        case .clear: isDay ? "Clear sky" : "Clear night"
        case .cloudy: "A few clouds"
        case .overcast: "Overcast"
        case .fog: "Fog"
        case .rain: "Rain"
        case .snow: "Snow"
        case .storm: "Thunderstorm"
        }
    }

    /// The hour where the town is, not where the Mac is.
    static func hour(_ date: Date, in zone: TimeZone, locale: Locale = .current) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale)
        style.timeZone = zone
        return date.formatted(style)
    }

    static func sentence(_ moment: WeatherMoment) -> LocalizedStringKey {
        switch moment.outlook {
        case .now: title(moment.condition, isDay: moment.isDay)
        case .ends(let date):
            switch moment.condition {
            case .snow: "Snow until \(hour(date, in: moment.timeZone))"
            case .storm: "Storm until \(hour(date, in: moment.timeZone))"
            default: "Rain until \(hour(date, in: moment.timeZone))"
            }
        case .expected(let kind, let date):
            switch kind {
            case .snow: "Snow at \(hour(date, in: moment.timeZone))"
            case .storm: "Storm at \(hour(date, in: moment.timeZone))"
            default: "Rain at \(hour(date, in: moment.timeZone))"
            }
        }
    }
}

// MARK: - Tile

private struct WeatherTileView: View {
    let widget: WeatherWidget
    let density: IslandDensity
    @Environment(\.islandIsLive) private var isLive
    @Environment(\.monoReduceMotion) private var reduceMotion

    var body: some View {
        if let moment = widget.moment {
            let sky = WeatherSky(moment)
            PlayfulTile(sky.canvas, radius: IslandExpressiveTile.radius) {
                HStack(alignment: .bottom, spacing: MonoSpacing.xs) {
                    words(moment, sky)
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
                .background(alignment: .trailing) { character(moment, sky) }
            }
        }
    }

    private func character(_ moment: WeatherMoment, _ sky: WeatherSky) -> some View {
        Button { widget.hop() } label: {
            WeatherCharacter(condition: sky.condition, isNight: sky.isNight)
                .keyframeAnimator(initialValue: CGFloat(0), trigger: reduceMotion ? 0 : widget.hops) { view, height in
                    view.offset(y: height)
                } keyframes: { _ in
                    SpringKeyframe(-9, duration: 0.16)
                    SpringKeyframe(0, duration: 0.34, spring: .bouncy)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: density == .compact ? 58 : 76)
        .frame(maxHeight: .infinity)
        .background {
            if let mark = sky.falling {
                MonoFalling(mark, color: sky.fallingColor.color, isMoving: isLive).padding(.vertical, -MonoSpacing.md)
            }
        }
        .accessibilityHidden(true)
    }

    private func words(_ moment: WeatherMoment, _ sky: WeatherSky) -> some View {
        let unit = widget.settings.unit
        return VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: unit.text(moment.temperature)).playfulTitle(density == .compact ? 22 : 27, sky.ink)
            Spacer(minLength: 0)
            Text(WeatherCopy.sentence(moment)).playfulCaption(sky.ink).lineLimit(1).minimumScaleFactor(0.8)
            if density != .compact { place(moment, unit).foregroundStyle(sky.ink.color) }
            credit(moment, sky)
        }
        .frame(width: 100, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Weather"))
    }

    private func place(_ moment: WeatherMoment, _ unit: WeatherUnit) -> some View {
        HStack(spacing: MonoSpacing.xs) {
            Text(verbatim: widget.settings.place?.name ?? "").lineLimit(1).truncationMode(.tail)
            if let day = moment.day {
                Text(verbatim: "\(unit.text(day.low)) / \(unit.text(day.high))").lineLimit(1).fixedSize()
                    .accessibilityLabel(Text("Between \(unit.text(day.low)) and \(unit.text(day.high)) today"))
            }
        }
        .monoTextStyle(.caption)
    }

    /// The link the service asks for, beside its data.
    private func credit(_ moment: WeatherMoment, _ sky: WeatherSky) -> some View {
        Button { NSWorkspace.shared.open(WeatherQuestions.attribution) } label: {
            Group {
                if let date = moment.asOf {
                    Text("Open-Meteo, at \(WeatherCopy.hour(date, in: .current))")
                } else {
                    Text(verbatim: "Open-Meteo")
                }
            }
            .underline()
            .font(.system(size: 9, weight: .medium))
            .foregroundStyle(sky.ink.color)
            .lineLimit(1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Weather data by Open-Meteo"))
        .accessibilityAddTraits(.isLink)
    }
}

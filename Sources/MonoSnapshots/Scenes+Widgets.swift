// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import MonoApp
import MonoClipboard
import MonoCore
import MonoDesignSystem
import MonoIsland
import SwiftUI

// Scenes for: widgets (Now Playing, Calendar).
//
// Synthetic data only: no player is contacted, no calendar is read, no
// permission is asked. The widgets are real; their sources are stand-ins
// defined at the bottom of this file. The Island is always black, so every
// scene is rendered once, on black.
extension SnapshotScenes {
    static var widgets: [SnapshotScene] {
        nowPlayingScenes + calendarScenes + batteryScenes + clipboardScenes + livelyScenes + playfulScenes + weatherScenes
    }

    // MARK: Lyrics, timer, companion

    private static var livelyScenes: [SnapshotScene] {
        let words = """
        [01:10.00]The window hums a quiet tune
        [01:17.00]Paper lanterns cross the bay
        [01:22.00]Hold the light a little longer
        [01:29.00]Morning will not run away
        [01:36.00]
        """
        func player(_ lyrics: String?) -> NowPlayingWidget {
            let state = NowPlayingState(
                player: .music, status: .playing, track: WidgetSamples.song,
                position: PlaybackPosition(seconds: 84, measuredAt: .now),
                artwork: WidgetSamples.artwork(for: WidgetSamples.song), controlAccess: .granted
            )
            let widget = NowPlayingWidget(source: FixedNowPlayingSource(state: state, words: lyrics), openAutomationSettings: {})
            widget.start()
            widget.toggleLyrics()
            return widget
        }
        func companion(_ battery: BatteryState, music: Bool = false, thermal: ProcessInfo.ThermalState = .nominal) -> CompanionWidget {
            let feed = IslandPowerFeed(previewing: battery)
            let widget = CompanionWidget(power: feed, isMusicPlaying: { music }, readThermal: { thermal })
            widget.start()
            return widget
        }
        func battery(_ level: Int, charging: Bool = false) -> BatteryState {
            BatteryState(hasBattery: true, level: level, isCharging: charging, isCharged: false, isPluggedIn: charging)
        }
        func timer(_ prepare: (FocusTimerWidget) -> Void) -> FocusTimerWidget {
            let widget = FocusTimerWidget()
            widget.start()
            prepare(widget)
            return widget
        }
        return [
            SnapshotScene("widget-lively", schemes: [.dark], backdrop: .black) {
                VStack(spacing: 0) {
                    WidgetTilePreview(widget: player(words), width: 394)
                    WidgetTilePreview(widget: player(nil), width: 394)
                    HStack(spacing: 0) {
                        WidgetTilePreview(widget: companion(battery(80)), width: 193)
                        WidgetTilePreview(widget: companion(battery(80), music: true), width: 193)
                    }
                    HStack(spacing: 0) {
                        WidgetTilePreview(widget: companion(battery(12)), width: 193)
                        WidgetTilePreview(widget: companion(battery(50, charging: true), thermal: .serious), width: 193)
                    }
                    HStack(spacing: 0) {
                        WidgetTilePreview(widget: timer { _ in }, width: 193)
                        WidgetTilePreview(widget: timer { $0.toggle() }, width: 193)
                    }
                }
                .padding(MonoSpacing.sm)
            },
        ]
    }

    // MARK: Playful

    /// One scene per widget, one tile per state: the widths of the open
    /// Island (half and alone), then the other two densities.
    private static var playfulScenes: [SnapshotScene] {
        func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 10, _ minute: Int = 8) -> Date {
            Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)) ?? .now
        }
        func scene(_ name: String, settle: TimeInterval = 1.4, _ widgets: @escaping @MainActor () -> [any IslandWidget]) -> SnapshotScene {
            SnapshotScene("widget-playful-\(name)", schemes: [.dark], backdrop: .black, settle: settle) {
                PlayfulStates(widgets: widgets())
            }
        }
        func year(_ month: Int, _ day: Int) -> YearWidget { YearWidget(now: { date(2026, month, day) }) }
        func clock(_ hour: Int, _ minute: Int) -> ClockWidget { ClockWidget(now: { date(2026, 9, 17, hour, minute) }) }
        func calendar(_ day: Int) -> FlipCalendarWidget { FlipCalendarWidget(now: { date(2026, 9, day) }) }
        func coin(_ side: Bool?) -> CoinWidget {
            let widget = CoinWidget(draw: { side ?? true }, announce: { _ in })
            if side != nil { widget.toss() }
            return widget
        }
        return [
            scene("year") { [year(9, 17), year(1, 3), year(12, 31)] },
            scene("clock") { [clock(10, 8), clock(23, 41), clock(15, 30)] },
            scene("calendar") { [calendar(17), calendar(1), calendar(28)] },
            scene("calendar-falling", settle: 0.16) { [calendar(18)] },
            scene("coin") { [coin(nil), coin(true), coin(false)] },
            scene("lookaway") {
                let on = LookAwayWidget(sleep: { _ in try await Task.sleep(for: .seconds(600)) })
                on.start()
                on.toggle()
                let resting = LookAwayWidget(idleTime: { 0 }, sleep: { seconds in
                    if seconds > LookAwayWidget.rest { return }
                    try await Task.sleep(for: .seconds(600))
                })
                resting.start()
                resting.toggle()
                return [LookAwayWidget(), on, resting]
            },
            // The ring is an animation, which an image does not hold: with
            // Reduce Motion it stands full.
            SnapshotScene("widget-playful-reduced", schemes: [.dark], backdrop: .black, settle: 1) {
                let resting = LookAwayWidget(idleTime: { 0 }, sleep: { seconds in
                    if seconds > LookAwayWidget.rest { return }
                    try await Task.sleep(for: .seconds(600))
                })
                resting.start()
                resting.toggle()
                return HStack(spacing: 0) {
                    WidgetTilePreview(widget: resting, width: 193)
                    WidgetTilePreview(widget: calendar(18), width: 193)
                    IslandWidgetPreview(widget: resting, part: .compact(height: 32), width: 80)
                }
                .padding(MonoSpacing.sm)
                .environment(\.monoReduceMotion, true)
            },
        ]
    }

    // MARK: Weather

    /// Answers one sky, the way the service words it.
    private final class FixedWeather: ConnectedServing {
        let code: Int, celsius: Double, isDay: Bool, rainAt: Int?, age: TimeInterval
        init(_ code: Int, _ celsius: Double, isDay: Bool = true, rainAt: Int? = nil, age: TimeInterval = 0) {
            (self.code, self.celsius, self.isDay, self.rainAt, self.age) = (code, celsius, isDay, rainAt, age)
        }

        func answer(to request: ConnectedRequest) async -> ConnectedAnswer {
            let now = Int(Date.now.timeIntervalSince1970) / 3600 * 3600
            let times = (1...6).map { now + $0 * 3600 }
            let codes = (1...6).map { $0 == rainAt ? 63 : code }
            return .data(Data("""
            {"utc_offset_seconds":0,"timezone":"Europe/Lisbon","current":{"temperature_2m":\(celsius),"weather_code":\(code),"is_day":\(isDay ? 1 : 0)},
            "hourly":{"time":\(times),"temperature_2m":\(times.map { _ in celsius }),"precipitation_probability":\(codes.map { $0 == 63 ? 80 : 0 }),"weather_code":\(codes)},
            "daily":{"time":[\(now - 36000)],"temperature_2m_max":[\(celsius + 3)],"temperature_2m_min":[\(celsius - 6)]}}
            """.utf8), at: .now.addingTimeInterval(-age), isStale: age > 0)
        }
    }

    private static func weather(_ service: any ConnectedServing, allowed: Bool = true, town: String? = "Lisbon") -> WeatherWidget {
        let store = InMemoryPreferences()
        let consent = ConnectedConsent(store: store)
        if allowed { consent.allow(ConnectedCatalog.weather) }
        let settings = WeatherSettings(store: store)
        settings.unit = .celsius
        settings.place = town.flatMap { WeatherPlace(name: $0, region: "Portugal", latitude: 38.72, longitude: -9.13) }
        let widget = WeatherWidget(settings: settings, consent: consent, service: service, openSettings: {})
        widget.start()
        widget.setVisible(true)
        return widget
    }

    private static var weatherScenes: [SnapshotScene] {
        [
            SnapshotScene("widget-weather", schemes: [.dark], backdrop: .black, settle: 1.2) {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        WidgetTilePreview(widget: weather(FixedWeather(0, 24)), width: 193)
                        WidgetTilePreview(widget: weather(FixedWeather(2, 14, rainAt: 3)), width: 193)
                        WidgetTilePreview(widget: weather(FixedWeather(63, 11)), width: 193)
                    }
                    HStack(spacing: 0) {
                        WidgetTilePreview(widget: weather(FixedWeather(3, 12)), width: 193)
                        WidgetTilePreview(widget: weather(FixedWeather(75, -4), town: "San Carlos de Bariloche"), width: 193)
                        WidgetTilePreview(widget: weather(FixedWeather(45, 6)), width: 193)
                    }
                    HStack(spacing: 0) {
                        WidgetTilePreview(widget: weather(FixedWeather(95, 19)), width: 193)
                        WidgetTilePreview(widget: weather(FixedWeather(0, 9, isDay: false)), width: 193)
                        WidgetTilePreview(widget: weather(FixedWeather(2, 14, isDay: false, age: 5400)), width: 193)
                    }
                    HStack(alignment: .top, spacing: 0) {
                        WidgetTilePreview(widget: weather(FixedWeather(63, 11)), width: 193, density: .compact)
                        WidgetTilePreview(widget: weather(FixedWeather(63, 11)), width: 193, density: .comfortable)
                        WidgetTilePreview(widget: weather(NoConnectedService(), allowed: false), width: 193)
                    }
                    WidgetTilePreview(widget: weather(FixedWeather(2, 14, rainAt: 3)), width: 394)
                }
            },
        ]
    }

    // MARK: Battery

    /// The battery tile in every condition its colour encodes, at both widths.
    private static var batteryScenes: [SnapshotScene] {
        func battery(_ level: Int?, charging: Bool = false, charged: Bool = false, plugged: Bool = false, lowPower: Bool = false) -> BatteryState {
            BatteryState(
                hasBattery: level != nil, level: level, isCharging: charging, isCharged: charged,
                isPluggedIn: plugged || charging || level == nil,
                minutesRemaining: plugged || charging || level == nil ? nil : (level ?? 0) * 5,
                minutesToFull: charging ? 48 : nil, adapterWatts: plugged || charging ? 67 : nil,
                isLowPowerMode: lowPower
            )
        }
        let states: [(String, BatteryState)] = [
            ("normal", battery(61)),
            ("low", battery(18, lowPower: true)),
            ("critical", battery(6)),
            ("charging", battery(42, charging: true)),
            ("full", battery(100, charged: true, plugged: true)),
            ("plugged, not charging", battery(80, plugged: true)),
            ("no battery", battery(nil)),
        ]
        return [
            SnapshotScene("widget-battery-states", schemes: [.dark], backdrop: .black) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(states, id: \.0) { name, state in
                        let widget = WidgetSamples.battery(state)
                        HStack(spacing: MonoSpacing.sm) {
                            WidgetTilePreview(widget: widget, width: 189)
                            WidgetTilePreview(widget: widget, width: 386)
                            IslandWidgetPreview(widget: widget, part: .compact(height: 32), width: 74)
                                .background(MonoColor.islandFill, in: MonoRadius.shape(MonoRadius.sm))
                            Text(verbatim: name).font(MonoFont.caption).foregroundStyle(MonoColor.islandTextSecondary)
                                .frame(width: 130, alignment: .leading)
                        }
                    }
                }
                .padding(MonoSpacing.sm)
            },
        ]
    }

    // MARK: Clipboard

    private static var clipboardScenes: [SnapshotScene] {
        let cases: [(String, ClipboardIslandPreviewWidget)] = [
            ("kinds only (default)", ClipboardIslandPreviewWidget(items: WidgetSamples.clipboardItems, itemCount: 48)),
            ("previews allowed", ClipboardIslandPreviewWidget(items: WidgetSamples.clipboardItems, itemCount: 48, showsPreview: true)),
            ("paused", ClipboardIslandPreviewWidget(items: WidgetSamples.clipboardItems, itemCount: 48, isPaused: true)),
            ("nothing copied yet", ClipboardIslandPreviewWidget(items: [])),
            ("paused, empty", ClipboardIslandPreviewWidget(items: [], isPaused: true)),
        ]
        return [
            SnapshotScene("widget-clipboard-states", schemes: [.dark], backdrop: .black) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(cases, id: \.0) { name, widget in
                        HStack(spacing: MonoSpacing.sm) {
                            WidgetTilePreview(widget: widget, width: 189)
                            WidgetTilePreview(widget: widget, width: 386)
                            Text(verbatim: name).font(MonoFont.caption).foregroundStyle(MonoColor.islandTextSecondary)
                                .frame(width: 130, alignment: .leading)
                        }
                    }
                }
                .padding(MonoSpacing.sm)
            },
        ]
    }

    // MARK: Now Playing

    private static var nowPlayingScenes: [SnapshotScene] {
        let now = Date()
        func state(
            _ status: PlaybackStatus, access: MediaControlAccess, player: MediaPlayerID = .music,
            track: NowPlayingTrack = WidgetSamples.song, position: TimeInterval? = 84, artwork: Bool = true
        ) -> NowPlayingState {
            NowPlayingState(
                player: player, status: status, track: track,
                position: position.map { PlaybackPosition(seconds: $0, measuredAt: now) },
                artwork: artwork ? WidgetSamples.artwork(for: track) : nil,
                controlAccess: access
            )
        }

        let expanded: [(String, NowPlayingState)] = [
            ("playing", state(.playing, access: .granted)),
            ("paused", state(.paused, access: .granted)),
            // Music before Automation is allowed: no artwork, no position.
            ("controls-locked", state(.playing, access: .notDetermined, position: nil, artwork: false)),
            ("controls-refused", state(.paused, access: .denied, position: nil, artwork: false)),
            // Spotify gives its position with the notification, and no artwork without the network.
            ("spotify-locked", state(.playing, access: .notDetermined, player: .spotify, track: WidgetSamples.spotifySong, position: 41, artwork: false)),
            ("stream", state(.playing, access: .granted, track: WidgetSamples.stream, position: 312, artwork: false)),
            ("long-text", state(.playing, access: .granted, track: WidgetSamples.longSong, position: 3_700, artwork: false)),
            ("untitled", state(.playing, access: .unknown, track: NowPlayingTrack(identity: "x"), position: nil, artwork: false)),
            ("nothing-playing", .nothing),
        ]

        var scenes = expanded.map { name, state in
            SnapshotScene("widget-nowplaying-expanded-\(name)", schemes: [.dark], backdrop: .black) {
                WidgetTilePreview(widget: WidgetSamples.nowPlaying(state), width: 386)
            }
        }
        scenes.append(SnapshotScene("widget-nowplaying-expanded-densities", schemes: [.dark], backdrop: .black) {
            VStack(spacing: MonoSpacing.sm) {
                ForEach(IslandDensity.allCases, id: \.self) { density in
                    WidgetTilePreview(
                        widget: WidgetSamples.nowPlaying(state(.playing, access: .granted)), width: 386, density: density
                    )
                }
            }
        })
        scenes.append(SnapshotScene("widget-nowplaying-compact", schemes: [.dark], backdrop: .black) {
            VStack(alignment: .leading, spacing: MonoSpacing.md) {
                WidgetCompactPreview(label: "playing, wide", widget: WidgetSamples.nowPlaying(state(.playing, access: .granted)), width: 150)
                WidgetCompactPreview(label: "playing, notch wing", widget: WidgetSamples.nowPlaying(state(.playing, access: .granted)), width: 62)
                WidgetCompactPreview(label: "paused", widget: WidgetSamples.nowPlaying(state(.paused, access: .granted)), width: 150)
                WidgetCompactPreview(label: "nothing playing", widget: WidgetSamples.nowPlaying(.nothing), width: 62)
            }
            .padding(MonoSpacing.lg)
        })
        return scenes
    }

    // MARK: Calendar

    private static var calendarScenes: [SnapshotScene] {
        let calendar = Calendar.current
        // Real events start on a whole minute; so do these.
        let now = calendar.dateInterval(of: .minute, for: Date())?.start ?? Date()
        let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        func event(
            _ title: String, in minutes: Double, lasting: Double = 45, accent: CalendarAccent = WidgetSamples.blue
        ) -> CalendarEventSummary {
            let start = now.addingTimeInterval(minutes * 60)
            return CalendarEventSummary(
                id: title, title: title, start: start, end: start.addingTimeInterval(lasting * 60), accent: accent
            )
        }
        let allDay = CalendarEventSummary(
            id: "allday", title: "Team offsite", start: calendar.startOfDay(for: now),
            end: startOfTomorrow.addingTimeInterval(-1), isAllDay: true, accent: WidgetSamples.green
        )
        let tomorrow = CalendarEventSummary(
            id: "tomorrow", title: "Project kickoff", start: startOfTomorrow.addingTimeInterval(9.5 * 3600),
            end: startOfTomorrow.addingTimeInterval(10.5 * 3600), accent: WidgetSamples.orange
        )

        let states: [(String, PermissionStatus, [CalendarEventSummary])] = [
            ("locked", .notDetermined, []),
            ("refused", .denied, []),
            ("empty", .granted, []),
            ("upcoming", .granted, [event("Design review", in: 130)]),
            ("imminent", .granted, [event("Design review", in: 12)]),
            ("ongoing", .granted, [event("Weekly sync", in: -20, accent: WidgetSamples.purple)]),
            ("all-day", .granted, [allDay]),
            ("tomorrow", .granted, [tomorrow]),
            ("long-title", .granted, [event("Quarterly planning with the whole distributed product organisation", in: 42)]),
            ("untitled", .granted, [event("", in: 95, accent: WidgetSamples.orange)]),
        ]

        var scenes = states.map { name, access, events in
            SnapshotScene("widget-calendar-expanded-\(name)", schemes: [.dark], backdrop: .black) {
                WidgetTilePreview(widget: WidgetSamples.calendar(access, events), width: 189)
            }
        }
        scenes.append(SnapshotScene("widget-calendar-expanded-densities", schemes: [.dark], backdrop: .black) {
            VStack(spacing: MonoSpacing.sm) {
                ForEach(IslandDensity.allCases, id: \.self) { density in
                    WidgetTilePreview(
                        widget: WidgetSamples.calendar(.granted, [event("Design review", in: 12)]), width: 189, density: density
                    )
                }
            }
        })
        scenes.append(SnapshotScene("widget-calendar-compact", schemes: [.dark], backdrop: .black) {
            VStack(alignment: .leading, spacing: MonoSpacing.md) {
                WidgetCompactPreview(label: "clock (locked)", widget: WidgetSamples.calendar(.notDetermined, []), width: 62)
                WidgetCompactPreview(label: "clock (event later)", widget: WidgetSamples.calendar(.granted, [event("Design review", in: 130)]), width: 62)
                WidgetCompactPreview(label: "imminent", widget: WidgetSamples.calendar(.granted, [event("Design review", in: 12)]), width: 62)
                WidgetCompactPreview(label: "next minute", widget: WidgetSamples.calendar(.granted, [event("Design review", in: 1)]), width: 62)
            }
            .padding(MonoSpacing.lg)
        })
        // Both widgets as they would sit in the expanded Island: music on a
        // full row, calendar on half of the next.
        scenes.append(SnapshotScene("widget-row-music-and-calendar", schemes: [.dark], backdrop: .black) {
            VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                WidgetTilePreview(
                    widget: WidgetSamples.nowPlaying(NowPlayingState(
                        player: .music, status: .playing, track: WidgetSamples.song,
                        position: PlaybackPosition(seconds: 84, measuredAt: now),
                        artwork: WidgetSamples.artwork(for: WidgetSamples.song), controlAccess: .granted
                    )),
                    width: 386
                )
                WidgetTilePreview(widget: WidgetSamples.calendar(.granted, [event("Design review", in: 12)]), width: 189)
            }
        })
        return scenes
    }
}

// MARK: - Preview frames

/// The Island's real tile around the widget, in whatever state the widget
/// reports, on black.
private struct WidgetTilePreview: View {
    let widget: any IslandWidget
    let width: CGFloat
    var density: IslandDensity = .regular

    var body: some View {
        IslandWidgetPreview(widget: widget, part: .tile, width: width, density: density)
            .padding(MonoSpacing.sm)
    }
}

/// Every state at half width, then the first one alone in its row and in the
/// two other densities.
private struct PlayfulStates: View {
    let widgets: [any IslandWidget]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(widgets.enumerated()), id: \.offset) { _, widget in
                    WidgetTilePreview(widget: widget, width: 193)
                }
            }
            if let first = widgets.first, let last = widgets.last {
                HStack(alignment: .top, spacing: 0) {
                    WidgetTilePreview(widget: first, width: 193, density: .compact)
                    WidgetTilePreview(widget: last, width: 193, density: .compact)
                    WidgetTilePreview(widget: last, width: 193, density: .comfortable)
                }
                WidgetTilePreview(widget: last, width: 394)
            }
        }
        .padding(MonoSpacing.sm)
    }
}

/// One side of the resting Island, at a given width, with a caption beside it.
private struct WidgetCompactPreview: View {
    let label: String
    let widget: any IslandWidget
    let width: CGFloat

    var body: some View {
        HStack(spacing: MonoSpacing.md) {
            IslandWidgetPreview(widget: widget, part: .compact(height: 32), width: width)
                .background(MonoColor.islandFill, in: MonoRadius.shape(MonoRadius.sm))
            Text(verbatim: "\(label) · presence \(widget.compactPresence)")
                .font(MonoFont.caption)
                .foregroundStyle(MonoColor.islandTextSecondary)
        }
    }
}

// MARK: - Synthetic data

@MainActor
enum WidgetSamples {
    static let song = NowPlayingTrack(
        identity: "sample-1", title: "Northern Lights", artist: "The Example Band", album: "Field Notes", duration: 241
    )
    static let spotifySong = NowPlayingTrack(
        identity: "sample-2", title: "Paper Boats", artist: "Sample Quartet", album: "Harbour", duration: 200
    )
    static let stream = NowPlayingTrack(identity: "sample-3", title: "Late Night Set", artist: "Radio Example")
    static let longSong = NowPlayingTrack(
        identity: "sample-4",
        title: "Symphony No. 9 in D minor, Op. 125: IV. Presto – Allegro assai (Ode to Joy)",
        artist: "An Orchestra With A Rather Long Name", album: "The Complete Recordings, Volume Seventeen",
        duration: 5_025
    )

    /// Music playing, controls allowed, a little way into the track.
    static func playing() -> NowPlayingState {
        NowPlayingState(
            player: .music, status: .playing, track: song,
            position: PlaybackPosition(seconds: 84, measuredAt: Date()),
            artwork: artwork(for: song), controlAccess: .granted
        )
    }

    /// An event `minutes` from now, on a whole minute as real events are.
    static func event(
        _ title: String, in minutes: Double, lasting: Double = 45, accent: CalendarAccent = WidgetSamples.blue
    ) -> CalendarEventSummary {
        let now = Calendar.current.dateInterval(of: .minute, for: Date())?.start ?? Date()
        let start = now.addingTimeInterval(minutes * 60)
        return CalendarEventSummary(
            id: title, title: title, start: start, end: start.addingTimeInterval(lasting * 60), accent: accent
        )
    }

    /// Invented clipboard items, most recent first.
    static var clipboardItems: [ClipboardItem] {
        let now = Date()
        func item(_ id: Int64, _ kind: ClipboardContentKind, _ preview: String, age: TimeInterval, favourite: Bool = false) -> ClipboardItem {
            ClipboardItem(
                id: id, kind: kind, preview: preview,
                createdAt: now.addingTimeInterval(-age), usedAt: now.addingTimeInterval(-age), isFavourite: favourite
            )
        }
        return [
            item(5, .link, "https://developer.apple.com/design", age: 130),
            item(4, .text, "Réunion déplacée à jeudi 14 h, salle Lumière", age: 560, favourite: true),
            item(3, .color, "#FF8A3D", age: 2_400),
            item(2, .image, "", age: 5_400),
            item(1, .file, "Facture-2026-118.pdf", age: 9_000),
        ]
    }

    static let blue = CalendarAccent(red: 0.25, green: 0.56, blue: 0.96)
    static let green = CalendarAccent(red: 0.30, green: 0.78, blue: 0.45)
    static let orange = CalendarAccent(red: 0.98, green: 0.62, blue: 0.20)
    static let purple = CalendarAccent(red: 0.69, green: 0.42, blue: 0.93)

    /// The battery widget on a fixed power state.
    /// The widget is taken from a running Island, which is what binds the
    /// power feed to its source.
    static func battery(_ state: BatteryState) -> any IslandWidget {
        let island = SnapshotIsland(display: .notchless, battery: state, extraWidgets: [], configure: { _ in })
        return island.controller.model.widgets.first { $0.id == .battery } ?? BatteryWidget(feed: IslandPowerFeed())
    }

    static func nowPlaying(_ state: NowPlayingState) -> NowPlayingWidget {
        let widget = NowPlayingWidget(source: FixedNowPlayingSource(state: state), openAutomationSettings: {})
        widget.start()
        return widget
    }

    static func calendar(_ access: PermissionStatus, _ events: [CalendarEventSummary]) -> CalendarWidget {
        let widget = CalendarWidget(
            permissions: FixedPermissions(calendar: access),
            makeStore: { FixedCalendarStore(events: events) },
            openCalendarApp: {},
            openPrivacySettings: {}
        )
        widget.start()
        return widget
    }

    /// A drawn cover: two colour bands and a disc. Not a real album.
    static func artwork(for track: NowPlayingTrack) -> NowPlayingArtwork? {
        let side = 256
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(red: 0.10, green: 0.16, blue: 0.32, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.setFillColor(CGColor(red: 0.16, green: 0.62, blue: 0.66, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side / 3))
        context.setFillColor(CGColor(red: 0.96, green: 0.78, blue: 0.36, alpha: 1))
        context.fillEllipse(in: CGRect(x: 96, y: 88, width: 112, height: 112))
        return context.makeImage().map { NowPlayingArtwork(trackIdentity: track.identity, image: $0) }
    }
}

/// A source frozen in one state. It observes nothing and sends nothing.
@MainActor
private final class FixedNowPlayingSource: NowPlayingSource {
    let state: NowPlayingState
    let words: String?
    init(state: NowPlayingState, words: String? = nil) {
        self.state = state
        self.words = words
    }
    func lyrics() async -> String? { words }
    func start(onChange: @escaping @MainActor (NowPlayingState, NowPlayingChange) -> Void) {}
    func stop() {}
    func setVisible(_ visible: Bool) {}
    func send(_ command: MediaCommand) {}
    func requestControlAccess() {}
}

@MainActor
private final class FixedPermissions: PermissionProviding {
    let calendar: PermissionStatus
    init(calendar: PermissionStatus) { self.calendar = calendar }
    func status(of kind: PermissionKind) -> PermissionStatus { kind == .calendar ? calendar : .notGranted }
}

@MainActor
private final class FixedCalendarStore: CalendarEventStoring {
    let events: [CalendarEventSummary]
    init(events: [CalendarEventSummary]) { self.events = events }
    func events(in interval: DateInterval) -> [CalendarEventSummary] { events }
    func startObserving(onChange: @escaping @MainActor () -> Void) {}
    func stopObserving() {}
}

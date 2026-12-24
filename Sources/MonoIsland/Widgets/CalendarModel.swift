// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

// Calendar: value types and pure rules. No EventKit in this file.

/// A calendar's colour, in sRGB, as a small accent next to its events.
public struct CalendarAccent: Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

/// The few facts MONO keeps about an event. Copied out of EventKit so no
/// `EKEvent` is retained, and nothing beyond these fields is read.
public struct CalendarEventSummary: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var accent: CalendarAccent?
    /// The user declined the invitation.
    public var isDeclined: Bool
    public var isCancelled: Bool

    public init(
        id: String, title: String, start: Date, end: Date, isAllDay: Bool = false,
        accent: CalendarAccent? = nil, isDeclined: Bool = false, isCancelled: Bool = false
    ) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.accent = accent
        self.isDeclined = isDeclined
        self.isCancelled = isCancelled
    }
}

/// The event the Island shows, and where it stands relative to now.
public struct CalendarNextEvent: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// Starts within `CalendarPlanner.imminentLead`.
        case imminent
        /// Started, not finished.
        case ongoing
        case laterToday
        case allDayToday
        case tomorrow
        case allDayTomorrow
    }

    public var event: CalendarEventSummary
    public var phase: Phase

    public init(event: CalendarEventSummary, phase: Phase) {
        self.event = event
        self.phase = phase
    }
}

/// Chooses the next relevant event.
///
/// Relevant means: not declined, not cancelled, and ongoing or starting
/// before the end of tomorrow. Among those, in this order:
/// 1. a timed event starting within 15 minutes (the earliest),
/// 2. a timed event in progress (the one ending first),
/// 3. the next timed event today,
/// 4. an all-day event today,
/// 5. the first timed event tomorrow,
/// 6. an all-day event tomorrow.
///
/// So an all-day event never hides a meeting, and the meeting about to start
/// replaces the one that is ending. A timed event lasting a day or more is
/// treated as all-day for the same reason.
public enum CalendarPlanner {
    /// From this long before its start, an event is "imminent".
    public static let imminentLead: TimeInterval = 15 * 60

    /// The span of time worth reading from the store: today and tomorrow.
    public static func window(now: Date, calendar: Calendar) -> DateInterval {
        let startOfToday = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 2, to: startOfToday) ?? now.addingTimeInterval(2 * 86_400)
        return DateInterval(start: startOfToday, end: max(end, now))
    }

    public static func relevant(_ events: [CalendarEventSummary], now: Date) -> [CalendarEventSummary] {
        events.filter { !$0.isDeclined && !$0.isCancelled && $0.end > now }
    }

    static func behavesAsAllDay(_ event: CalendarEventSummary) -> Bool {
        event.isAllDay || event.end.timeIntervalSince(event.start) >= 86_400
    }

    public static func nextEvent(
        in events: [CalendarEventSummary], now: Date, calendar: Calendar
    ) -> CalendarNextEvent? {
        let startOfToday = calendar.startOfDay(for: now)
        guard let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday),
              let endOfTomorrow = calendar.date(byAdding: .day, value: 2, to: startOfToday)
        else { return nil }

        let candidates = relevant(events, now: now).filter { $0.start < endOfTomorrow }
        let timed = candidates.filter { !behavesAsAllDay($0) }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        let allDay = candidates.filter(behavesAsAllDay).sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        let upcoming = timed.filter { $0.start > now }

        if let event = upcoming.first(where: { $0.start.timeIntervalSince(now) <= imminentLead }) {
            return CalendarNextEvent(event: event, phase: .imminent)
        }
        if let event = timed.filter({ $0.start <= now }).min(by: { ($0.end, $0.id) < ($1.end, $1.id) }) {
            return CalendarNextEvent(event: event, phase: .ongoing)
        }
        if let event = upcoming.first(where: { $0.start < startOfTomorrow }) {
            return CalendarNextEvent(event: event, phase: .laterToday)
        }
        if let event = allDay.first(where: { $0.start < startOfTomorrow }) {
            return CalendarNextEvent(event: event, phase: .allDayToday)
        }
        if let event = upcoming.first {
            return CalendarNextEvent(event: event, phase: .tomorrow)
        }
        if let event = allDay.first {
            return CalendarNextEvent(event: event, phase: .allDayTomorrow)
        }
        return nil
    }

    /// The next moment at which the choice above can change by itself: an
    /// event starting, becoming imminent, ending, or being due for its
    /// announcement. `nil` when nothing is coming.
    public static func nextTransition(
        in events: [CalendarEventSummary], after now: Date, announcementLead: TimeInterval?
    ) -> Date? {
        var dates: [Date] = []
        for event in relevant(events, now: now) {
            dates.append(event.end)
            guard !behavesAsAllDay(event) else { continue }
            dates.append(event.start)
            dates.append(event.start.addingTimeInterval(-imminentLead))
            if let announcementLead { dates.append(event.start.addingTimeInterval(-announcementLead)) }
        }
        return dates.filter { $0 > now }.min()
    }

    /// The event to announce now, if any: timed, not started, and within
    /// `lead` of its start.
    public static func eventToAnnounce(
        in events: [CalendarEventSummary], now: Date, lead: TimeInterval
    ) -> CalendarEventSummary? {
        relevant(events, now: now)
            .filter { !behavesAsAllDay($0) && $0.start > now && $0.start.timeIntervalSince(now) <= lead }
            .min { ($0.start, $0.id) < ($1.start, $1.id) }
    }
}

/// How far away an event is, in words a person would use.
public enum CalendarCountdown: Equatable, Sendable {
    /// In progress, or starting within the minute.
    case now
    /// 1…59.
    case inMinutes(Int)
    /// Later today, an hour or more away.
    case inHours(Int, minutes: Int)
    case tomorrow(at: Date)
    case allDay
    case tomorrowAllDay

    public static func make(for next: CalendarNextEvent, now: Date) -> CalendarCountdown {
        switch next.phase {
        case .allDayToday: return .allDay
        case .allDayTomorrow: return .tomorrowAllDay
        case .ongoing: return .now
        case .imminent, .laterToday, .tomorrow:
            let seconds = next.event.start.timeIntervalSince(now)
            // Round up: 30 seconds away is "in 1 min", never "in 0 min".
            let minutes = Int((seconds / 60).rounded(.up))
            if seconds < 1 || minutes <= 0 { return .now }
            if minutes < 60 { return .inMinutes(minutes) }
            if next.phase == .tomorrow { return .tomorrow(at: next.event.start) }
            return .inHours(minutes / 60, minutes: minutes % 60)
        }
    }

    /// "in 12 min", "now", "tomorrow 09:30". Lower case: it follows other text.
    public func text(locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        switch self {
        case .now:
            return String(localized: "now")
        case .inMinutes(let minutes):
            return String(localized: "in \(minutes) min")
        case .inHours(let hours, let minutes):
            return minutes == 0
                ? String(localized: "in \(hours) h")
                : String(localized: "in \(hours) h \(minutes) min")
        case .tomorrow(let date):
            return String(localized: "tomorrow \(CalendarFormat.time(date, locale: locale, timeZone: timeZone))")
        case .allDay:
            return String(localized: "all day")
        case .tomorrowAllDay:
            return String(localized: "tomorrow, all day")
        }
    }

    /// For the resting Island, where there is room for a few characters:
    /// "12 min", "now".
    public func shortText() -> String? {
        switch self {
        case .now: String(localized: "now")
        case .inMinutes(let minutes): String(localized: "\(minutes) min")
        case .inHours, .tomorrow, .allDay, .tomorrowAllDay: nil
        }
    }
}

enum CalendarFormat {
    /// The time of day in the user's format ("09:30", "9:30 AM").
    static func time(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        // Same fields as the Island's clock, so both read alike.
        date.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).hour().minute())
    }

    /// First letter upper case, for text that starts a line.
    static func sentenceCased(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }
}

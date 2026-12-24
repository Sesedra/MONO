// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Observation
@testable import MonoIsland

/// A calendar database that counts how often it is read.
@MainActor
final class FakeCalendarStore: CalendarEventStoring {
    var events: [CalendarEventSummary]
    private(set) var queries: [DateInterval] = []
    private(set) var isObserving = false
    private(set) var stopObservingCount = 0
    private var onChange: (@MainActor () -> Void)?

    init(events: [CalendarEventSummary] = []) {
        self.events = events
    }

    func events(in interval: DateInterval) -> [CalendarEventSummary] {
        queries.append(interval)
        return events.filter { $0.end > interval.start && $0.start < interval.end }
    }

    func startObserving(onChange: @escaping @MainActor () -> Void) {
        isObserving = true
        self.onChange = onChange
    }

    func stopObserving() {
        isObserving = false
        stopObservingCount += 1
        onChange = nil
    }

    /// Simulates `EKEventStoreChanged`.
    func change(_ events: [CalendarEventSummary]) {
        self.events = events
        onChange?()
    }
}

/// Permission state the tests set by hand. Observable, like `PermissionCenter`.
@MainActor
@Observable
final class FakePermissions: PermissionProviding {
    var calendar: PermissionStatus
    /// What the user answers when asked.
    @ObservationIgnored var answer: PermissionStatus = .granted
    @ObservationIgnored private(set) var requests: [PermissionKind] = []

    init(calendar: PermissionStatus) {
        self.calendar = calendar
    }

    func status(of kind: PermissionKind) -> PermissionStatus {
        kind == .calendar ? calendar : .notGranted
    }

    func request(_ kind: PermissionKind) async -> PermissionStatus {
        requests.append(kind)
        if kind == .calendar, calendar == .notDetermined { calendar = answer }
        return status(of: kind)
    }
}

/// Dates for the calendar suites: a fixed Tuesday, in UTC, so nothing depends
/// on the machine's clock or time zone.
enum Day {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    static let utc = TimeZone(identifier: "UTC")!
    static let french = Locale(identifier: "fr_FR")

    /// 10 March 2026, plus `day` days, at `hour:minute:second`.
    static func at(_ hour: Int, _ minute: Int = 0, _ second: Int = 0, day: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: 10 + day, hour: hour, minute: minute, second: second))!
    }

    static func event(
        _ title: String, from start: Date, to end: Date, allDay: Bool = false,
        declined: Bool = false, cancelled: Bool = false, accent: CalendarAccent? = nil
    ) -> CalendarEventSummary {
        CalendarEventSummary(
            id: "\(title)@\(Int(start.timeIntervalSince1970))", title: title, start: start, end: end,
            isAllDay: allDay, accent: accent, isDeclined: declined, isCancelled: cancelled
        )
    }

    /// An all-day event the way EventKit reports it: midnight to 23:59:59.
    static func allDay(_ title: String, day: Int = 0, days: Int = 1) -> CalendarEventSummary {
        event(title, from: at(0, day: day), to: at(23, 59, 59, day: day + days - 1), allDay: true)
    }
}

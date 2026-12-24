// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import EventKit
import Foundation

/// Where calendar events come from. The real one is EventKit; tests use a fake.
///
/// A store is created only once Calendar access is granted, and released if
/// access goes away.
@MainActor
public protocol CalendarEventStoring: AnyObject {
    /// Events overlapping the interval, in any order.
    func events(in interval: DateInterval) -> [CalendarEventSummary]
    /// Calls back whenever the calendar database changes.
    func startObserving(onChange: @escaping @MainActor () -> Void)
    func stopObserving()
}

/// EventKit, read-only. Everything stays on this Mac.
@MainActor
public final class EventKitCalendarStore: CalendarEventStoring {
    private let store = EKEventStore()
    private var observer: (any NSObjectProtocol)?

    public init() {}

    public func events(in interval: DateInterval) -> [CalendarEventSummary] {
        // Checked again here, so that this class can never be the reason an
        // event is read without full access.
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        let predicate = store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: nil)
        return store.events(matching: predicate).map(Self.summary)
    }

    public func startObserving(onChange: @escaping @MainActor () -> Void) {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: store, queue: .main
        ) { _ in
            MainActor.assumeIsolated { onChange() }
        }
    }

    public func stopObserving() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    /// Copies the fields MONO shows and nothing else: no notes, no location,
    /// no URL, no attendee names.
    private static func summary(_ event: EKEvent) -> CalendarEventSummary {
        let start: Date = event.startDate
        let identifier = event.eventIdentifier ?? event.calendarItemIdentifier
        let declined = event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } ?? false
        return CalendarEventSummary(
            // A recurring event has one identifier for all its occurrences.
            id: "\(identifier)@\(Int(start.timeIntervalSince1970))",
            title: event.title ?? "",
            start: start,
            end: event.endDate,
            isAllDay: event.isAllDay,
            accent: accent(of: event.calendar?.cgColor),
            isDeclined: declined,
            isCancelled: event.status == .canceled
        )
    }

    private static func accent(of color: CGColor?) -> CalendarAccent? {
        guard let color,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = color.converted(to: space, intent: .defaultIntent, options: nil),
              let components = converted.components, components.count >= 3
        else { return nil }
        return CalendarAccent(red: components[0], green: components[1], blue: components[2])
    }
}

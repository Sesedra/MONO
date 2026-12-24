// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Testing
@testable import MonoIsland

@MainActor
final class CalendarCounters {
    var storesCreated = 0
    var calendarOpened = 0
    var settingsOpened = 0
}

/// The real widget, with a fake permission provider, store, clock and
/// notification centre.
@MainActor
struct CalendarHarness {
    let permissions: FakePermissions
    let store: FakeCalendarStore
    let scheduler: FakeScheduler
    let center = NotificationCenter()
    let arbiter = ActivityArbiter()
    let counters = CalendarCounters()
    let widget: CalendarWidget

    init(
        access: PermissionStatus, events: [CalendarEventSummary] = [],
        now: Date = Day.at(10), announces: Bool = false
    ) {
        permissions = FakePermissions(calendar: access)
        store = FakeCalendarStore(events: events)
        scheduler = FakeScheduler(now: now)
        arbiter.attachPresenter()
        let store = store
        let counters = counters
        widget = CalendarWidget(
            permissions: permissions,
            arbiter: arbiter,
            announcesUpcomingEvents: announces,
            makeStore: {
                counters.storesCreated += 1
                return store
            },
            scheduler: scheduler,
            notifications: center,
            calendar: { Day.calendar },
            openCalendarApp: { counters.calendarOpened += 1 },
            openPrivacySettings: { counters.settingsOpened += 1 }
        )
    }

    /// True when no store was ever created and nothing was ever read.
    var readNothing: Bool { counters.storesCreated == 0 && store.queries.isEmpty && !store.isObserving }
}

/// Waits for work that hops through the main queue (notifications, observation).
@MainActor
func eventually(_ condition: @MainActor () -> Bool) async -> Bool {
    for _ in 0..<400 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

@MainActor
@Suite("Calendar: widget")
struct CalendarWidgetTests {
    let meeting = Day.event("Design review", from: Day.at(10, 30), to: Day.at(11), accent: CalendarAccent(red: 0.2, green: 0.5, blue: 0.9))
    let context = IslandWidgetContext(density: .regular, width: 180)

    // MARK: Permission states

    @Test("access never asked: locked, offers to ask, and reads nothing")
    func notDetermined() {
        let harness = CalendarHarness(access: .notDetermined, events: [meeting])
        harness.widget.start()
        harness.widget.setVisible(true)
        _ = harness.widget.makeCompactView(context: context)

        #expect(harness.widget.availability == .locked(message: "Calendar access needed"))
        #expect(harness.widget.unlockAction?.title == "Allow Calendar Access")
        #expect(harness.widget.next == nil)
        #expect(harness.readNothing)
        #expect(harness.permissions.requests.isEmpty)
        #expect(harness.scheduler.activeCount == 0)
        // The clock needs no permission.
        #expect(harness.widget.compactPresence == .standard)
    }

    @Test("pressing Allow Calendar Access asks once; when granted, the store is created and read")
    func requestGranted() async {
        let harness = CalendarHarness(access: .notDetermined, events: [meeting])
        harness.widget.start()
        harness.widget.unlockAction?.perform()
        harness.widget.unlockAction?.perform() // a second press while the prompt is up
        await harness.widget.waitForRequest()

        #expect(harness.permissions.requests == [.calendar])
        #expect(harness.counters.storesCreated == 1)
        #expect(harness.store.queries.count == 1)
        #expect(harness.widget.availability == .available)
        #expect(harness.widget.next?.event == meeting)
        #expect(harness.widget.unlockAction == nil)
        #expect(!harness.widget.hasPendingRequest)
    }

    @Test("when the user refuses the prompt, the widget stays locked and still reads nothing")
    func requestRefused() async {
        let harness = CalendarHarness(access: .notDetermined, events: [meeting])
        harness.permissions.answer = .denied
        harness.widget.start()
        harness.widget.unlockAction?.perform()
        await harness.widget.waitForRequest()

        #expect(harness.permissions.requests == [.calendar])
        #expect(harness.widget.availability == .locked(message: "Calendar access is off"))
        #expect(harness.widget.unlockAction?.title == "Open System Settings")
        #expect(harness.readNothing)
        #expect(harness.widget.next == nil)
    }

    @Test("access denied, restricted or write-only: locked, opens System Settings, never asks, reads nothing")
    func denied() {
        // `PermissionCenter` reports write-only and restricted access as denied
        // (see the MonoPermissions tests); `.notGranted` is covered too.
        for status in [PermissionStatus.denied, .notGranted] {
            let harness = CalendarHarness(access: status, events: [meeting])
            harness.widget.start()
            harness.widget.setVisible(true)

            #expect(harness.widget.availability == .locked(message: "Calendar access is off"))
            let unlock = harness.widget.unlockAction
            #expect(unlock?.title == "Open System Settings")
            unlock?.perform()
            #expect(harness.counters.settingsOpened == 1)
            #expect(harness.permissions.requests.isEmpty)
            #expect(!harness.widget.hasPendingRequest)
            #expect(harness.widget.next == nil)
            #expect(harness.readNothing)
            #expect(harness.scheduler.activeCount == 0)
        }
    }

    @Test("without access, no store change, clock change or timer can cause a read")
    func lockedStaysBlind() async {
        let harness = CalendarHarness(access: .denied, events: [meeting])
        harness.widget.start()
        harness.center.post(name: .NSCalendarDayChanged, object: nil)
        harness.center.post(name: .NSSystemClockDidChange, object: nil)
        harness.store.change([meeting])
        harness.scheduler.advance(by: 86_400)
        try? await Task.sleep(for: .milliseconds(30))

        #expect(harness.readNothing)
        #expect(harness.widget.next == nil)
        #expect(harness.arbiter.current == nil)
    }

    @Test("access granted and nothing coming: empty")
    func grantedEmpty() {
        let harness = CalendarHarness(access: .granted)
        harness.widget.start()
        #expect(harness.widget.availability == .empty(message: "No upcoming events"))
        #expect(harness.widget.unlockAction == nil)
        #expect(harness.widget.compactPresence == .standard)
        #expect(harness.counters.storesCreated == 1)
        #expect(harness.store.queries == [DateInterval(start: Day.at(0), end: Day.at(0, day: 2))])
        #expect(harness.scheduler.activeCount == 0)
    }

    @Test("access granted with an event later today: available, standard presence")
    func grantedUpcoming() {
        let harness = CalendarHarness(access: .granted, events: [meeting], now: Day.at(9))
        harness.widget.start()
        #expect(harness.widget.availability == .available)
        #expect(harness.widget.next == CalendarNextEvent(event: meeting, phase: .laterToday))
        #expect(harness.widget.compactPresence == .standard)
        #expect(harness.widget.span == .half)
    }

    @Test("an event starting within fifteen minutes makes the widget prominent at rest")
    func imminent() {
        let harness = CalendarHarness(access: .granted, events: [meeting], now: Day.at(10, 18))
        harness.widget.start()
        #expect(harness.widget.next?.phase == .imminent)
        #expect(harness.widget.compactPresence == .prominent)
    }

    @Test("declined and cancelled events are not shown")
    func skipsDeclined() {
        let declined = Day.event("Declined", from: Day.at(10, 30), to: Day.at(11), declined: true)
        let cancelled = Day.event("Cancelled", from: Day.at(11), to: Day.at(12), cancelled: true)
        let harness = CalendarHarness(access: .granted, events: [declined, cancelled])
        harness.widget.start()
        #expect(harness.widget.availability == .empty(message: "No upcoming events"))
    }

    // MARK: Refreshing

    @Test("one-shot timers move the event through imminent, ongoing and over, without reading the store again")
    func transitions() {
        let harness = CalendarHarness(access: .granted, events: [meeting], now: Day.at(10))
        harness.widget.start()
        #expect(harness.widget.next?.phase == .laterToday)
        #expect(harness.scheduler.onceDates == [Day.at(10, 15)])
        #expect(harness.scheduler.repeatingCount == 0)

        harness.scheduler.advance(to: Day.at(10, 15))
        #expect(harness.widget.next?.phase == .imminent)
        #expect(harness.widget.compactPresence == .prominent)
        #expect(harness.scheduler.onceDates == [Day.at(10, 30)])

        harness.scheduler.advance(to: Day.at(10, 30))
        #expect(harness.widget.next?.phase == .ongoing)
        #expect(harness.widget.compactPresence == .standard)
        #expect(harness.scheduler.onceDates == [Day.at(11)])

        harness.scheduler.advance(to: Day.at(11))
        #expect(harness.widget.next == nil)
        #expect(harness.widget.availability == .empty(message: "No upcoming events"))
        #expect(harness.scheduler.activeCount == 0)

        #expect(harness.store.queries.count == 1)
        #expect(harness.scheduler.repeatingCount == 0)
    }

    @Test("a change in the calendar database is read once it settles, however many notifications arrive")
    func storeChange() {
        let harness = CalendarHarness(access: .granted, now: Day.at(9))
        harness.widget.start()
        #expect(harness.widget.next == nil)

        harness.store.change([meeting])
        harness.store.change([meeting])
        harness.store.change([meeting])
        #expect(harness.store.queries.count == 1) // not yet
        #expect(harness.scheduler.onceCount == 1)

        harness.scheduler.advance(by: 1)
        #expect(harness.store.queries.count == 2)
        #expect(harness.widget.next?.event == meeting)

        // The event is deleted.
        harness.store.change([])
        harness.scheduler.advance(by: 1)
        #expect(harness.widget.next == nil)
        #expect(harness.scheduler.activeCount == 0)
    }

    @Test("at midnight the new day's events are read")
    func midnight() async {
        let tomorrowsLater = Day.event("Offsite", from: Day.at(9, day: 2), to: Day.at(17, day: 2))
        let harness = CalendarHarness(access: .granted, events: [tomorrowsLater], now: Day.at(23, 59))
        harness.widget.start()
        #expect(harness.widget.next == nil) // the day after tomorrow is out of scope

        harness.scheduler.now = Day.at(0, 0, 1, day: 1)
        harness.center.post(name: .NSCalendarDayChanged, object: nil)
        #expect(await eventually { harness.store.queries.count == 2 })
        #expect(harness.store.queries.last == DateInterval(start: Day.at(0, day: 1), end: Day.at(0, day: 3)))
        #expect(harness.widget.next == CalendarNextEvent(event: tomorrowsLater, phase: .tomorrow))
    }

    @Test("setting the clock or changing time zone re-reads the events")
    func clockChange() async {
        let harness = CalendarHarness(access: .granted, events: [meeting], now: Day.at(9))
        harness.widget.start()
        harness.center.post(name: .NSSystemClockDidChange, object: nil)
        #expect(await eventually { harness.store.queries.count == 2 })
        harness.center.post(name: .NSSystemTimeZoneDidChange, object: nil)
        #expect(await eventually { harness.store.queries.count == 3 })
    }

    @Test("access granted later in System Settings is noticed without a restart")
    func grantedLater() async {
        let harness = CalendarHarness(access: .denied, events: [meeting])
        harness.widget.start()
        #expect(harness.readNothing)

        // The permission centre re-reads the system when MONO becomes active.
        harness.permissions.calendar = .granted
        #expect(await eventually { harness.widget.access == .granted })
        #expect(harness.widget.availability == .available)
        #expect(harness.counters.storesCreated == 1)
    }

    @Test("access revoked: the store is released and every event forgotten")
    func revoked() async {
        let harness = CalendarHarness(access: .granted, events: [meeting])
        harness.widget.start()
        #expect(harness.widget.hasStore)
        #expect(harness.store.isObserving)
        #expect(harness.scheduler.activeCount == 1)

        harness.permissions.calendar = .denied
        harness.widget.setVisible(true)
        #expect(await eventually(timeout: .seconds(20)) { harness.widget.next == nil })
        #expect(harness.widget.availability == .locked(message: "Calendar access is off"))
        #expect(!harness.widget.hasStore)
        #expect(!harness.store.isObserving)
        #expect(harness.scheduler.activeCount == 0)
        let queries = harness.store.queries.count
        harness.store.change([meeting])
        harness.scheduler.advance(by: 3600)
        #expect(harness.store.queries.count == queries)
    }

    // MARK: Activity

    @Test("with the option on, an event is announced once, five minutes before, at high priority")
    func announcement() throws {
        let harness = CalendarHarness(access: .granted, events: [meeting], now: Day.at(10), announces: true)
        harness.widget.start()
        #expect(harness.arbiter.current == nil)

        harness.scheduler.advance(to: Day.at(10, 24))
        #expect(harness.arbiter.current == nil)

        harness.scheduler.advance(to: Day.at(10, 25))
        let activity = try #require(harness.arbiter.current)
        #expect(activity.kind == .calendar)
        #expect(activity.priority == .high)
        #expect(activity.source == .island)
        #expect(activity.title == "Design review")
        #expect(activity.isTitleVerbatim)
        #expect(activity.value == "in 5 min")
        #expect(activity.coalescingKey == "calendar.upcoming")

        // Not announced again at the start, nor after a database change.
        harness.store.change([meeting])
        harness.scheduler.advance(to: Day.at(10, 31))
        #expect(harness.arbiter.current?.id == activity.id)
        #expect(harness.arbiter.pending.isEmpty)
    }

    @Test("an event already inside the five minutes when the widget starts is announced with the time left")
    func announcementAtStart() throws {
        let harness = CalendarHarness(access: .granted, events: [meeting], now: Day.at(10, 27), announces: true)
        harness.widget.start()
        let activity = try #require(harness.arbiter.current)
        #expect(activity.value == "in 3 min")
    }

    @Test("with the option off, or without access, nothing is announced")
    func noAnnouncement() {
        let quiet = CalendarHarness(access: .granted, events: [meeting], now: Day.at(10))
        quiet.widget.start()
        quiet.scheduler.advance(to: Day.at(10, 40))
        #expect(quiet.arbiter.current == nil)

        let locked = CalendarHarness(access: .notDetermined, events: [meeting], now: Day.at(10, 27), announces: true)
        locked.widget.start()
        locked.scheduler.advance(to: Day.at(10, 40))
        #expect(locked.arbiter.current == nil)
        #expect(locked.readNothing)
    }

    // MARK: Actions and lifetime

    @Test("Open Calendar is always offered and calls the opener")
    func openCalendar() {
        for access in [PermissionStatus.granted, .denied, .notDetermined] {
            let harness = CalendarHarness(access: access)
            harness.widget.start()
            #expect(harness.widget.actions.map(\.id) == ["calendar.open"])
            harness.widget.actions.first?.perform()
            #expect(harness.counters.calendarOpened == 1)
            #expect(harness.permissions.requests.isEmpty)
        }
        #expect(CalendarWidget.calendarBundleIdentifier == "com.apple.iCal")
        #expect(CalendarWidget.privacySettingsURL.absoluteString.hasSuffix("Privacy_Calendars"))
    }

    @Test("after stop there is no observer, no timer, no store and no event; nothing wakes it")
    func lifetime() async {
        let harness = CalendarHarness(access: .granted, events: [meeting], now: Day.at(10), announces: true)
        harness.widget.start()
        harness.widget.start()
        harness.store.change([meeting]) // a debounce timer is pending too
        #expect(harness.widget.observerCount == 4)
        #expect(harness.scheduler.activeCount == 2)
        #expect(harness.counters.storesCreated == 1)

        harness.widget.stop()
        #expect(harness.widget.observerCount == 0)
        #expect(harness.scheduler.activeCount == 0)
        #expect(!harness.widget.hasStore)
        #expect(!harness.store.isObserving)
        #expect(harness.store.stopObservingCount == 1)
        #expect(harness.widget.next == nil)
        #expect(!harness.widget.hasPendingRequest)

        let queries = harness.store.queries.count
        harness.center.post(name: .NSCalendarDayChanged, object: nil)
        harness.store.change([meeting])
        harness.scheduler.advance(by: 60)
        harness.widget.setVisible(true)
        harness.widget.requestAccess()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(harness.store.queries.count == queries)
        #expect(harness.arbiter.current == nil)
        #expect(harness.scheduler.activeCount == 0)
        #expect(!harness.widget.hasPendingRequest)

        // And it starts again cleanly.
        harness.widget.start()
        #expect(harness.widget.next?.event == meeting)
        #expect(harness.counters.storesCreated == 2)
        harness.widget.stop()
    }

    @Test("views can be built in every state")
    func views() {
        for (access, events) in [
            (PermissionStatus.notDetermined, [meeting]), (.denied, [meeting]), (.granted, []), (.granted, [meeting]),
            (.granted, [Day.allDay("Holiday")]), (.granted, [Day.event("", from: Day.at(10, 5), to: Day.at(11))]),
        ] {
            let harness = CalendarHarness(access: access, events: events)
            harness.widget.start()
            _ = harness.widget.makeCompactView(context: context)
            _ = harness.widget.makeExpandedView(context: context)
            #expect(harness.widget.makeDetailView(context: context) == nil)
            harness.widget.stop()
        }
    }

    @Test("identity: the calendar slot of the widget contract")
    func identity() {
        let harness = CalendarHarness(access: .granted)
        #expect(harness.widget.id == .calendar)
        #expect(harness.widget.title == "Calendar")
        #expect(harness.widget.symbolName == "calendar")
        // The status is known before start, from a read that never prompts.
        #expect(harness.widget.access == .granted)
        #expect(harness.counters.storesCreated == 0)
    }
}

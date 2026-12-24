// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import MonoIsland

@Suite("Calendar: choosing the next event")
struct CalendarPlannerTests {
    let now = Day.at(10)

    func next(_ events: [CalendarEventSummary], at date: Date? = nil) -> CalendarNextEvent? {
        CalendarPlanner.nextEvent(in: events, now: date ?? now, calendar: Day.calendar)
    }

    @Test("nothing today or tomorrow: no event")
    func nothing() {
        #expect(next([]) == nil)
        // The day after tomorrow is out of scope.
        #expect(next([Day.event("Far", from: Day.at(9, day: 2), to: Day.at(10, day: 2))]) == nil)
        // Already over.
        #expect(next([Day.event("Done", from: Day.at(8), to: Day.at(9))]) == nil)
    }

    @Test("an event in progress is shown as ongoing, until its end exactly")
    func ongoing() {
        let standup = Day.event("Standup", from: Day.at(9, 45), to: Day.at(10, 15))
        #expect(next([standup]) == CalendarNextEvent(event: standup, phase: .ongoing))
        #expect(next([standup], at: Day.at(9, 45))?.phase == .ongoing)
        #expect(next([standup], at: Day.at(10, 14, 59))?.phase == .ongoing)
        #expect(next([standup], at: Day.at(10, 15)) == nil)
    }

    @Test("between two events in progress, the one ending first is shown")
    func twoOngoing() {
        let long = Day.event("Workshop", from: Day.at(9), to: Day.at(12))
        let short = Day.event("Call", from: Day.at(9, 50), to: Day.at(10, 20))
        #expect(next([long, short])?.event == short)
    }

    @Test("an event starting within fifteen minutes is imminent and replaces the one in progress")
    func imminentBeatsOngoing() {
        let current = Day.event("Review", from: Day.at(9, 30), to: Day.at(10, 30))
        let soon = Day.event("Interview", from: Day.at(10, 10), to: Day.at(11))
        #expect(next([current, soon]) == CalendarNextEvent(event: soon, phase: .imminent))
        // Exactly fifteen minutes away counts; one second more does not.
        #expect(next([soon], at: Day.at(9, 55))?.phase == .imminent)
        #expect(next([soon], at: Day.at(9, 54, 59))?.phase == .laterToday)
    }

    @Test("an event in progress wins over one later today that is not yet imminent")
    func ongoingBeatsLater() {
        let current = Day.event("Review", from: Day.at(9, 30), to: Day.at(10, 30))
        let later = Day.event("Lunch", from: Day.at(12, 30), to: Day.at(13, 30))
        #expect(next([later, current])?.event == current)
    }

    @Test("otherwise the earliest event later today")
    func laterToday() {
        let lunch = Day.event("Lunch", from: Day.at(12, 30), to: Day.at(13, 30))
        let dentist = Day.event("Dentist", from: Day.at(16), to: Day.at(17))
        #expect(next([dentist, lunch]) == CalendarNextEvent(event: lunch, phase: .laterToday))
    }

    @Test("an all-day event never hides a meeting today, and is shown when the day has no other event")
    func allDayToday() {
        let birthday = Day.allDay("Birthday")
        let lunch = Day.event("Lunch", from: Day.at(12, 30), to: Day.at(13, 30))
        let tomorrow = Day.event("Kickoff", from: Day.at(9, 30, day: 1), to: Day.at(10, 30, day: 1))
        #expect(next([birthday, lunch, tomorrow])?.event == lunch)
        #expect(next([birthday, tomorrow]) == CalendarNextEvent(event: birthday, phase: .allDayToday))
        // After the last meeting of the day, the all-day event is what is left of today.
        #expect(next([birthday, lunch, tomorrow], at: Day.at(14))?.phase == .allDayToday)
    }

    @Test("an all-day event spanning several days counts for each of them")
    func multiDayAllDay() {
        let trip = Day.allDay("Trip", day: -1, days: 3)
        #expect(next([trip])?.phase == .allDayToday)
        #expect(next([trip], at: Day.at(10, day: 1))?.phase == .allDayToday)
        #expect(next([trip], at: Day.at(10, day: 2)) == nil)
    }

    @Test("a timed event lasting a day or more behaves like an all-day event")
    func longTimedEvent() {
        let conference = Day.event("Conference", from: Day.at(8, day: -1), to: Day.at(18, day: 1))
        let lunch = Day.event("Lunch", from: Day.at(12, 30), to: Day.at(13, 30))
        #expect(next([conference, lunch])?.event == lunch)
        #expect(next([conference]) == CalendarNextEvent(event: conference, phase: .allDayToday))
    }

    @Test("with nothing left today: tomorrow's first meeting, then tomorrow's all-day event")
    func tomorrow() {
        let kickoff = Day.event("Kickoff", from: Day.at(9, 30, day: 1), to: Day.at(10, 30, day: 1))
        let later = Day.event("Retro", from: Day.at(15, day: 1), to: Day.at(16, day: 1))
        let holiday = Day.allDay("Holiday", day: 1)
        #expect(next([later, holiday, kickoff]) == CalendarNextEvent(event: kickoff, phase: .tomorrow))
        #expect(next([holiday]) == CalendarNextEvent(event: holiday, phase: .allDayTomorrow))
    }

    @Test("just before midnight, tomorrow's first event can already be imminent")
    func acrossMidnight() {
        let early = Day.event("Night deploy", from: Day.at(0, 5, day: 1), to: Day.at(1, day: 1))
        let result = next([early], at: Day.at(23, 50))
        #expect(result?.phase == .imminent)
        #expect(result.map { CalendarCountdown.make(for: $0, now: Day.at(23, 50)) } == .inMinutes(15))
        // Further away it is simply tomorrow's first event.
        #expect(next([early], at: Day.at(22))?.phase == .tomorrow)
    }

    @Test("declined invitations and cancelled events are skipped")
    func skipped() {
        let declined = Day.event("Declined", from: Day.at(10, 5), to: Day.at(11), declined: true)
        let cancelled = Day.event("Cancelled", from: Day.at(10, 10), to: Day.at(11), cancelled: true)
        let kept = Day.event("Kept", from: Day.at(15), to: Day.at(16))
        #expect(next([declined, cancelled, kept])?.event == kept)
        #expect(next([declined, cancelled]) == nil)
        #expect(next([Day.event("Declined all day", from: Day.at(0), to: Day.at(23, 59, 59), allDay: true, declined: true)]) == nil)
    }

    @Test("the window read from the store is today and tomorrow, whole days")
    func window() {
        let window = CalendarPlanner.window(now: Day.at(10, 42), calendar: Day.calendar)
        #expect(window.start == Day.at(0))
        #expect(window.end == Day.at(0, day: 2))
    }

    @Test("the next transition is the next start, fifteen-minute mark, announcement or end")
    func transitions() {
        let meeting = Day.event("Meeting", from: Day.at(10, 30), to: Day.at(11))
        func transition(_ date: Date, lead: TimeInterval? = nil) -> Date? {
            CalendarPlanner.nextTransition(in: [meeting], after: date, announcementLead: lead)
        }
        #expect(transition(Day.at(10)) == Day.at(10, 15))
        #expect(transition(Day.at(10, 15)) == Day.at(10, 30))
        #expect(transition(Day.at(10, 20), lead: 300) == Day.at(10, 25))
        #expect(transition(Day.at(10, 30)) == Day.at(11))
        #expect(transition(Day.at(11)) == nil)

        // All-day events only matter when they end; skipped events never.
        let allDay = Day.allDay("Birthday")
        #expect(CalendarPlanner.nextTransition(in: [allDay], after: Day.at(10), announcementLead: 300) == Day.at(23, 59, 59))
        let declined = Day.event("No", from: Day.at(12), to: Day.at(13), declined: true)
        #expect(CalendarPlanner.nextTransition(in: [declined], after: Day.at(10), announcementLead: nil) == nil)
    }

    @Test("the event to announce is the next timed one within the lead, never one that started or was declined")
    func announcement() {
        let meeting = Day.event("Meeting", from: Day.at(10, 30), to: Day.at(11))
        func announced(_ date: Date, _ events: [CalendarEventSummary]) -> CalendarEventSummary? {
            CalendarPlanner.eventToAnnounce(in: events, now: date, lead: 300)
        }
        #expect(announced(Day.at(10, 24, 59), [meeting]) == nil)
        #expect(announced(Day.at(10, 25), [meeting]) == meeting)
        #expect(announced(Day.at(10, 30), [meeting]) == nil)
        #expect(announced(Day.at(10, 26), [Day.event("No", from: Day.at(10, 30), to: Day.at(11), declined: true)]) == nil)
        #expect(announced(Day.at(23, 58), [Day.allDay("Holiday", day: 1)]) == nil)
    }
}

@Suite("Calendar: countdown wording")
struct CalendarCountdownTests {
    func countdown(start: Date, phase: CalendarNextEvent.Phase, now: Date) -> CalendarCountdown {
        let event = Day.event("Event", from: start, to: start.addingTimeInterval(3600))
        return CalendarCountdown.make(for: CalendarNextEvent(event: event, phase: phase), now: now)
    }

    func text(_ countdown: CalendarCountdown) -> String {
        countdown.text(locale: Day.french, timeZone: Day.utc)
    }

    @Test("an event in progress reads \"now\"")
    func now() {
        let value = countdown(start: Day.at(9, 30), phase: .ongoing, now: Day.at(10))
        #expect(value == .now)
        #expect(text(value) == "now")
        #expect(value.shortText() == "now")
    }

    @Test("minutes round up: thirty seconds away is \"in 1 min\", never \"in 0 min\"")
    func minutes() {
        #expect(countdown(start: Day.at(10, 0, 30), phase: .imminent, now: Day.at(10)) == .inMinutes(1))
        #expect(countdown(start: Day.at(10, 12), phase: .imminent, now: Day.at(10)) == .inMinutes(12))
        #expect(countdown(start: Day.at(10, 12), phase: .imminent, now: Day.at(10, 0, 1)) == .inMinutes(12))
        #expect(countdown(start: Day.at(10, 59), phase: .laterToday, now: Day.at(10)) == .inMinutes(59))
        #expect(text(.inMinutes(12)) == "in 12 min")
        #expect(CalendarCountdown.inMinutes(12).shortText() == "12 min")
        // The start has just passed but the phase has not been re-evaluated yet.
        #expect(countdown(start: Day.at(10), phase: .imminent, now: Day.at(10)) == .now)
        #expect(countdown(start: Day.at(10), phase: .imminent, now: Day.at(10, 0, 20)) == .now)
    }

    @Test("an hour or more away today reads in hours and minutes")
    func hours() {
        #expect(countdown(start: Day.at(11), phase: .laterToday, now: Day.at(10)) == .inHours(1, minutes: 0))
        #expect(countdown(start: Day.at(12, 10), phase: .laterToday, now: Day.at(10)) == .inHours(2, minutes: 10))
        #expect(text(.inHours(1, minutes: 0)) == "in 1 h")
        #expect(text(.inHours(2, minutes: 10)) == "in 2 h 10 min")
        #expect(CalendarCountdown.inHours(2, minutes: 10).shortText() == nil)
    }

    @Test("tomorrow reads \"tomorrow 09:30\", unless it is less than an hour away")
    func tomorrow() {
        let value = countdown(start: Day.at(9, 30, day: 1), phase: .tomorrow, now: Day.at(10))
        #expect(value == .tomorrow(at: Day.at(9, 30, day: 1)))
        #expect(text(value) == "tomorrow 09:30")
        #expect(value.shortText() == nil)
        #expect(countdown(start: Day.at(0, 30, day: 1), phase: .tomorrow, now: Day.at(23, 45)) == .inMinutes(45))
    }

    @Test("all-day events read \"all day\" and \"tomorrow, all day\"")
    func allDay() {
        let today = CalendarCountdown.make(for: CalendarNextEvent(event: Day.allDay("A"), phase: .allDayToday), now: Day.at(10))
        let tomorrow = CalendarCountdown.make(for: CalendarNextEvent(event: Day.allDay("B", day: 1), phase: .allDayTomorrow), now: Day.at(10))
        #expect(text(today) == "all day")
        #expect(text(tomorrow) == "tomorrow, all day")
        #expect(today.shortText() == nil)
    }

    @Test("text that starts a line gets a capital; times follow the given locale and zone")
    func formatting() {
        #expect(CalendarFormat.sentenceCased("tomorrow 09:30") == "Tomorrow 09:30")
        #expect(CalendarFormat.sentenceCased("") == "")
        #expect(CalendarFormat.time(Day.at(14, 5), locale: Day.french, timeZone: Day.utc) == "14:05")
    }
}

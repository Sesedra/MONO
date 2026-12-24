// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import MonoDesignSystem
import SwiftUI
import Testing
@testable import MonoIsland

private func calendar(_ zone: String = "Europe/Paris", _ identifier: Calendar.Identifier = .gregorian) -> Calendar {
    var calendar = Calendar(identifier: identifier)
    calendar.timeZone = TimeZone(identifier: zone)!
    return calendar
}

private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

/// A clock the test moves, and alarms it rings one at a time.
private final class Bench: @unchecked Sendable {
    var now: Date
    var idle: TimeInterval = 0
    private(set) var waits: [TimeInterval] = []
    /// The sleepers, oldest first: a cancelled one may leave after a new one lies down.
    private var ringing: [(id: Int, bell: CheckedContinuation<Void, any Error>)] = []

    init(_ now: Date) { self.now = now }

    @MainActor
    func sleep(_ seconds: TimeInterval) async throws {
        try Task.checkCancellation()
        waits.append(seconds)
        let id = waits.count
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { ringing.append((id, $0)) }
        } onCancel: {
            Task { @MainActor in self.end(id, throwing: CancellationError()) }
        }
    }

    @MainActor
    private func end(_ id: Int, throwing error: (any Error)? = nil) {
        guard let index = ringing.firstIndex(where: { $0.id == id }) else { return }
        let sleeper = ringing.remove(at: index)
        if let error { sleeper.bell.resume(throwing: error) } else { sleeper.bell.resume() }
    }

    /// Lets the time asked for pass, plus `late`, and rings.
    @MainActor
    func ring(late: TimeInterval = 0) async {
        _ = await eventually { !self.ringing.isEmpty }
        now += (waits.last ?? 0) + late
        if let last = ringing.last { end(last.id) }
    }

    @MainActor
    func isAsleep(after count: Int) async -> Bool { await eventually { self.waits.count == count && self.ringing.last?.id == count } }
}

@Suite struct YearProgressTests {
    @Test(arguments: [
        ("2026-09-17T12:00:00Z", 260, 365, 71, 105), ("2026-01-01T12:00:00Z", 1, 365, 0, 364),
        ("2026-12-30T12:00:00Z", 364, 365, 99, 1), ("2026-12-31T12:00:00Z", 365, 365, 100, 0),
        ("2028-02-29T12:00:00Z", 60, 366, 16, 306), ("2028-12-31T12:00:00Z", 366, 366, 100, 0),
        ("2100-12-31T12:00:00Z", 365, 365, 100, 0),
    ]) func aDayInItsYear(_ text: String, day: Int, count: Int, percent: Int, left: Int) {
        let progress = YearProgress(date: date(text), calendar: calendar())
        #expect(progress.day == day && progress.dayCount == count)
        #expect(progress.percent == percent && progress.daysLeft == left)
    }

    @Test func theTimeZoneDecidesTheDay() {
        let instant = date("2026-12-31T23:30:00Z")
        #expect(YearProgress(date: instant, calendar: calendar("UTC")) == YearProgress(year: 2026, day: 365, dayCount: 365))
        #expect(YearProgress(date: instant, calendar: calendar("Asia/Tokyo")) == YearProgress(year: 2027, day: 1, dayCount: 365))
        #expect(YearProgress(date: instant, calendar: calendar("America/Los_Angeles")).year == 2026)
    }

    /// Every day of a year counts for one, changes of clock included. In
    /// Santiago some days have no midnight.
    @Test(arguments: ["Europe/Paris", "America/Santiago", "Australia/Lord_Howe"]) func everyDayCountsForOne(_ zone: String) {
        let calendar = calendar(zone)
        var day = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 12))!
        for expected in 1...365 {
            #expect(YearProgress(date: day, calendar: calendar).day == expected)
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        #expect(YearProgress(date: day, calendar: calendar).day == 1)
    }

    @Test func otherCalendarsHaveTheirOwnYears() {
        let islamic = YearProgress(date: date("2026-09-17T12:00:00Z"), calendar: calendar("UTC", .islamicUmmAlQura))
        #expect((354...355).contains(islamic.dayCount) && islamic.year == 1448)
        #expect(YearProgress(date: date("2026-09-17T12:00:00Z"), calendar: calendar("UTC", .buddhist)).year == 2569)
    }
}

@MainActor
@Suite struct DayWidgetsTests {
    @Test func theYearFollowsTheDayWhileItRunsOnly() {
        let bench = Bench(date("2026-12-31T12:00:00Z"))
        let center = NotificationCenter()
        let widget = YearWidget(now: { bench.now }, calendar: { calendar() }, days: DayChangeObserver(center: center))
        widget.start()
        widget.start()
        #expect(widget.progress.percent == 100 && widget.isObserving)
        bench.now += 86_400
        #expect(widget.progress.percent == 100)
        center.post(name: .NSCalendarDayChanged, object: nil)
        #expect(widget.progress == YearProgress(year: 2027, day: 1, dayCount: 365))
        widget.stop()
        #expect(!widget.isObserving)
        bench.now += 86_400
        center.post(name: .NSCalendarDayChanged, object: nil)
        #expect(widget.progress.day == 1)
        // What was missed is caught up at the next start.
        widget.start()
        #expect(widget.progress.day == 2)
        widget.stop()
    }

    @Test func theLeafFallsOnceADay() {
        let bench = Bench(date("2026-03-01T09:00:00Z"))
        let center = NotificationCenter()
        let widget = FlipCalendarWidget(now: { bench.now }, calendar: { calendar() }, days: DayChangeObserver(center: center))
        widget.start()
        #expect(widget.leaf.day == 1 && widget.leaf.previousDay == 28)
        widget.setVisible(true)
        #expect(widget.takeFirstFall())
        #expect(!widget.takeFirstFall(), "a second opening of the same day")
        widget.setVisible(false)

        // Midnight with the Island closed: the leaf waits for the opening.
        bench.now += 86_400
        center.post(name: .NSCalendarDayChanged, object: nil)
        #expect(widget.leaf.day == 2 && widget.falls == 0)
        widget.setVisible(true)
        #expect(widget.takeFirstFall())

        // Midnight in front of the user: it falls at once.
        bench.now += 86_400
        center.post(name: .NSCalendarDayChanged, object: nil)
        #expect(widget.leaf.day == 3 && widget.falls == 1 && !widget.takeFirstFall())

        widget.flip()
        #expect(widget.falls == 2 && widget.leaf.day == 3, "a click changes no date")
        widget.stop()
        #expect(!widget.isObserving)
    }
}

@MainActor
@Suite struct FallingLeafTests {
    @Test func theLeafTurnsAroundTheFoldAndComesNearer() {
        let half = Path(CGRect(x: 7, y: 0, width: 124, height: 56))
        #expect(FallingLeaf.tilted(half, by: 0) == half)
        let turned = FallingLeaf.tilted(half, by: 50).boundingRect
        #expect(turned.width > 124 && turned.height < 56)
        #expect(abs(turned.midX - 69) < 0.01 && turned.maxY <= 56.5)
        #expect(FallingLeaf.tilted(half, by: 90).boundingRect.height < 0.1)
    }
}

@MainActor
@Suite struct ClockWidgetTests {
    @Test(arguments: [("22:59", false), ("23:00", true), ("00:00", true), ("06:59", true), ("07:00", false), ("12:00", false)])
    func itSleepsAtNight(_ time: String, isAsleep: Bool) {
        let reading = ClockReading(date: date("2026-09-17T\(time):30Z"), timeZone: TimeZone(identifier: "UTC")!)
        #expect(reading.isAsleep == isAsleep)
    }

    @Test func theHandsShowTheTimeAndNeverTurnBack() {
        let utc = TimeZone(identifier: "UTC")!
        func hands(_ text: String) -> (minute: Double, hour: Double) {
            let reading = ClockReading(date: date(text), timeZone: utc)
            return (reading.minuteHand.degrees, reading.hourHand.degrees)
        }
        let morning = hands("2026-09-17T10:08:00Z")
        #expect(morning.minute.truncatingRemainder(dividingBy: 360) == 48)
        #expect(morning.hour.truncatingRemainder(dividingBy: 360) == 304)
        let before = hands("2026-09-17T23:59:00Z"), after = hands("2026-09-18T00:00:00Z")
        #expect(after.minute - before.minute == 6 && after.hour - before.hour == 0.5)
        // A zone half an hour off the others.
        #expect(ClockReading(date: date("2026-09-17T10:08:00Z"), timeZone: TimeZone(identifier: "Asia/Kolkata")!).hour == 15)
    }

    @Test func itIsReadOnceAMinuteAndOnlyWhileVisible() async {
        let bench = Bench(date("2026-09-17T10:08:40Z"))
        let widget = ClockWidget(now: { bench.now }, timeZone: { TimeZone(identifier: "UTC")! }, sleep: { try await bench.sleep($0) })
        widget.setVisible(true)
        #expect(!widget.isTicking, "a widget that is not started does nothing")
        widget.start()
        #expect(!widget.isTicking)
        widget.setVisible(true)
        widget.setVisible(true)
        #expect(await bench.isAsleep(after: 1))
        #expect(abs(bench.waits[0] - 20) < 0.1)
        let first = widget.reading.minute
        await bench.ring()
        #expect(await bench.isAsleep(after: 2))
        #expect(widget.reading.minute == first + 1)
        #expect(abs(bench.waits[1] - 60) < 0.1)

        widget.setVisible(false)
        #expect(!widget.isTicking)
        bench.now += 3600
        #expect(widget.reading.minute == first + 1)
        widget.setVisible(true)
        #expect(widget.reading.minute == first + 61, "right from the first frame")
        widget.stop()
        #expect(!widget.isTicking)
    }
}

@MainActor
@Suite struct CoinWidgetTests {
    @Test func theAnswerIsSaidAndForgotten() {
        var answers = [true, false, false]
        var spoken: [String] = []
        let widget = CoinWidget(draw: { answers.removeFirst() }, announce: { spoken.append($0) })
        widget.start()
        widget.setVisible(true)
        #expect(widget.side == nil, "no answer before a toss")
        widget.toss()
        #expect(widget.side == .now)
        widget.toss()
        widget.toss()
        #expect(widget.side == .never && widget.tosses == 3)
        #expect(spoken == ["Now", "Never", "Never"])
        widget.setVisible(false)
        #expect(widget.side == nil)
    }

    /// 4,000 draws of a fair coin fall outside 1,800…2,200 less than once in
    /// a hundred million runs.
    @Test func theDrawIsFair() {
        let widget = CoinWidget(announce: { _ in })
        var now = 0
        for _ in 0..<4000 {
            widget.toss()
            if widget.side == .now { now += 1 }
        }
        #expect((1800...2200).contains(now))
    }

    @Test(arguments: [CoinWidget.Side.now, .never]) func threeTurnsAndTheRightSideUp(_ landing: CoinWidget.Side) {
        func flight(_ progress: Double) -> CoinFlight { CoinFlight(progress: progress, departure: nil, landing: landing) }
        #expect(flight(0).side == nil && flight(0).height == 1)
        #expect(flight(1).side == landing && flight(1).height == 1)
        // The spring goes past the end and comes back: the answer holds.
        #expect(flight(1.07).side == landing && flight(0.93).side == landing)
        // Each change of face happens while the coin is on its edge.
        var changes = 0
        var previous = flight(0)
        for step in 1...6000 {
            let next = flight(Double(step) / 6000)
            if next.side != previous.side {
                changes += 1
                #expect(next.height < 0.1)
            }
            previous = next
        }
        #expect(changes == 6)
    }
}

@MainActor
@Suite struct LookAwayWidgetTests {
    private func make(_ bench: Bench) -> (LookAwayWidget, () -> [ActivityRequest]) {
        final class Box { var requests: [ActivityRequest] = [] }
        let box = Box()
        let widget = LookAwayWidget(
            present: { box.requests.append($0) }, idleTime: { bench.idle }, now: { bench.now },
            sleep: { try await bench.sleep($0) }
        )
        return (widget, { box.requests })
    }

    @Test func offUntilTheUserStartsIt() {
        let (widget, _) = make(Bench(date("2026-09-17T10:00:00Z")))
        widget.toggle()
        #expect(widget.phase == .off && !widget.hasPendingTask, "a stopped widget starts nothing")
        widget.start()
        widget.setVisible(true)
        #expect(widget.phase == .off && !widget.hasPendingTask)
        widget.toggle()
        #expect(widget.isOn && widget.hasPendingTask && widget.compactPresence == .none)
        widget.toggle()
        #expect(widget.phase == .off && !widget.hasPendingTask)
        widget.toggle()
        widget.stop()
        #expect(widget.phase == .off && !widget.hasPendingTask)
    }

    @Test func aBreakThenTheNextOne() async {
        let bench = Bench(date("2026-09-17T10:00:00Z"))
        let (widget, requests) = make(bench)
        widget.start()
        widget.toggle()
        await bench.ring()
        #expect(await bench.isAsleep(after: 2))
        #expect(bench.waits == [1200, 20])
        #expect(widget.restEnd == bench.now + 20 && widget.compactPresence == .prominent)
        #expect(requests().map(\.title) == ["Look away"] && requests()[0].value == "20 s")
        await bench.ring()
        #expect(await bench.isAsleep(after: 3))
        #expect(widget.phase == .watching(next: bench.now + 1200) && widget.rests == 1)
        #expect(bench.waits == [1200, 20, 1200] && requests().count == 1)
        widget.stop()
    }

    @Test func nobodyThereNothingSaid() async {
        let bench = Bench(date("2026-09-17T10:00:00Z"))
        let (widget, requests) = make(bench)
        widget.start()
        widget.toggle()
        bench.idle = 121
        await bench.ring()
        #expect(await bench.isAsleep(after: 2))
        #expect(requests().isEmpty && widget.phase == .watching(next: bench.now + 1200))
        // The Mac slept: the alarm rings at wake, hours late, under a hand on the keyboard.
        bench.idle = 0
        await bench.ring(late: 7200)
        #expect(await bench.isAsleep(after: 3))
        #expect(requests().isEmpty && bench.waits == [1200, 1200, 1200])
        widget.stop()
    }

    @Test func theIntervalChangesAndStartsOver() async {
        let bench = Bench(date("2026-09-17T10:00:00Z"))
        let (widget, _) = make(bench)
        widget.start()
        widget.chooseNextInterval()
        #expect(widget.minutes == 30 && !widget.hasPendingTask)
        widget.toggle()
        #expect(widget.phase == .watching(next: bench.now + 1800))
        widget.chooseNextInterval()
        #expect(widget.minutes == 45 && widget.phase == .watching(next: bench.now + 2700))
        widget.chooseNextInterval()
        #expect(widget.minutes == 20)
        widget.stop()
        #expect(!widget.hasPendingTask)
    }

    @Test func theIdleCounterAnswersWithoutPermission() {
        #expect(LookAwayWidget.secondsSinceInput() >= 0)
    }
}

@MainActor
@Suite struct OffByDefaultTests {
    private static let playful: [IslandWidgetID] = [.year, .clock, .flipCalendar, .coin, .lookAway]

    private func shown(_ handle: IslandHandle, _ settings: IslandSettings) -> [IslandWidgetID] {
        handle.widgets.resolved(
            order: settings.widgetOrder, disabled: settings.disabledWidgets, optedIn: settings.optedInWidgets
        ).map(\.id)
    }

    @Test func theyAreListedAndOff() throws {
        let handle = IslandHandle()
        let settings = IslandSettings(store: InMemoryPreferences())
        #expect(shown(handle, settings) == [.battery, .companion, .system])
        // MONO Control lists them all.
        #expect(handle.widgets.resolved(order: [], disabled: []).map(\.id).suffix(5) == Self.playful[...])
        for id in Self.playful {
            let widget = try #require(handle.widgets.widget(id))
            #expect(widget.isOffByDefault && !settings.isWidgetEnabled(widget))
            #expect(widget.drawsOwnTile && widget.span == .half && widget.compactPresence == .none)
            for density in IslandDensity.allCases {
                #expect(widget.expandedHeight(for: density) == IslandExpressiveTile.height(for: density))
            }
        }
    }

    @Test func theSwitchWorksBothWaysAndIsRemembered() throws {
        let store = InMemoryPreferences()
        let handle = IslandHandle()
        let settings = IslandSettings(store: store)
        let clock = try #require(handle.widgets.widget(.clock))
        settings.setWidget(.clock, enabled: true)
        #expect(settings.isWidgetEnabled(clock))
        #expect(shown(handle, IslandSettings(store: store)) == [.battery, .companion, .system, .clock])
        settings.setWidget(.clock, enabled: false)
        #expect(!settings.isWidgetEnabled(clock))
        #expect(shown(handle, IslandSettings(store: store)) == [.battery, .companion, .system])
        settings.setWidget(.clock, enabled: true)
        #expect(settings.isWidgetEnabled(clock) && settings.disabledWidgets.isEmpty)
    }

    /// Someone who had chosen their widgets before these existed.
    @Test func whatTheUserHadChosenStays() throws {
        let store = InMemoryPreferences()
        let order = try JSONEncoder().encode(["system", "battery"]), off = try JSONEncoder().encode(["companion"])
        store.set(order, forKey: "island.widgetOrder")
        store.set(off, forKey: "island.disabledWidgets")
        let settings = IslandSettings(store: store)
        #expect(shown(IslandHandle(), settings) == [.system, .battery])
        #expect(store.data(forKey: "island.widgetOrder") == order && store.data(forKey: "island.disabledWidgets") == off)
        #expect(store.data(forKey: "island.optedInWidgets") == nil, "reading writes nothing")
    }

    @Test func aRunningIslandStartsAndStopsThem() async {
        let rig = IslandRig(builtIns: false)
        let widget = ClockWidget()
        rig.registry.register(widget)
        rig.controller.start()
        #expect(rig.controller.startedWidgetIDs.isEmpty)
        rig.settings.setWidget(.clock, enabled: true)
        #expect(await eventually { rig.controller.startedWidgetIDs == [.clock] })
        rig.settings.setWidget(.clock, enabled: false)
        #expect(await eventually { rig.controller.startedWidgetIDs.isEmpty })
        rig.controller.stop()
    }
}

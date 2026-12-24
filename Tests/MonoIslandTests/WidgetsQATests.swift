// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Observation
import Testing
@testable import MonoIsland

// QA, iteration 02. Now Playing and Calendar against hostile input, and
// against permissions that change behind the application's back.

/// A provider that caches, like `PermissionCenter`: it answers from what it
/// read last, until it is asked to read the system again.
@MainActor
@Observable
final class CachingPermissions: PermissionProviding {
    /// What System Settings says right now.
    @ObservationIgnored var system: PermissionStatus
    private(set) var cached: PermissionStatus
    @ObservationIgnored private(set) var refreshCount = 0

    init(_ status: PermissionStatus) {
        system = status
        cached = status
    }

    func status(of kind: PermissionKind) -> PermissionStatus { kind == .calendar ? cached : .notGranted }

    func refresh() {
        refreshCount += 1
        if cached != system { cached = system }
    }
}

@MainActor
@Suite("QA · Widgets: hostile input and changing permissions")
struct WidgetsQATests {
    // MARK: Now Playing

    @Test("a duration of any size formats without trapping", arguments: [
        0.0, -1, 59.9, 3_599, 3_600, 1e9, 1e18, 9.3e18, 1e19, 1e300, .greatestFiniteMagnitude, .infinity, -.infinity, .nan,
    ])
    func timeFormatIsTotal(seconds: Double) {
        let text = NowPlayingFormat.time(seconds)
        #expect(!text.isEmpty)
        #expect(text.count <= 10, "\(text)")
        #expect(text.allSatisfy { $0.isNumber || $0 == ":" })
    }

    @Test("notification payloads of the wrong shape never crash the parser or the widget (4 000 generated)")
    func hostileNotifications() async {
        var state: UInt64 = 42
        func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        let keys = ["Player State", "Name", "Artist", "Album", "Total Time", "Duration", "Playback Position",
                    "PersistentID", "Track ID", "Stream Title"]
        let values: [Any] = [
            "Playing", "Paused", "Stopped", "playing", "", "   ", String(repeating: "x", count: 100_000),
            "\u{0}\u{202E}", NSNumber(value: 0), NSNumber(value: -1), NSNumber(value: 1e300), NSNumber(value: -1e300),
            NSNumber(value: Double.nan), NSNumber(value: Double.infinity), NSNumber(value: Int64.min), NSNumber(value: UInt64.max),
            NSNumber(value: true), NSNull(), Date(), Data([1, 2, 3]), ["nested": "dictionary"], [1, 2, 3], URL(fileURLWithPath: "/"),
            180_000, 215.5, "180000",
        ]
        let harness = SourceHarness(access: .granted)
        let widget = NowPlayingWidget(source: harness.source, arbiter: ActivityArbiter(), showsTrackChanges: true)
        widget.start()
        widget.setVisible(true)
        let now = Date()
        for _ in 0..<4_000 {
            var info: [AnyHashable: Any] = [:]
            for key in keys where next() % 3 != 0 { info[key] = values[Int(next() % UInt64(values.count))] }
            if next() % 4 != 0 { info["Player State"] = ["Playing", "Paused"][Int(next() % 2)] }
            for player in MediaPlayerID.allCases {
                guard let update = PlayerNotificationParser.parse(player: player, userInfo: info) else { continue }
                if let duration = update.track?.duration { #expect(duration.isFinite && duration > 0) }
                if let position = update.position { #expect(position.isFinite && position >= 0) }
                harness.events.post(update)
                // What the views compute from the state.
                let shown = widget.state
                if let duration = shown.track?.duration { _ = NowPlayingFormat.time(duration) }
                if let elapsed = shown.elapsed(at: now) {
                    #expect(elapsed.isFinite && elapsed >= 0)
                    _ = NowPlayingFormat.time(elapsed)
                }
                if let progress = shown.progress(at: now) { #expect((0...1).contains(progress)) }
                _ = widget.availability
                _ = widget.actions.count
                _ = widget.expandedHeight(for: .regular)
                widget.perform(.seek(to: 1e300))
                widget.perform(.seek(to: -.infinity))
            }
        }
        await harness.source.waitUntilIdle()
        #expect(PlayerNotificationParser.parse(player: .music, userInfo: nil) == nil)
        #expect(PlayerNotificationParser.parse(player: .spotify, userInfo: [:]) == nil)
        widget.stop()
        #expect(widget.state == .nothing)
        #expect(harness.source.pendingTaskCount == 0)
        #expect(!harness.events.isObserving)
        #expect(harness.scheduler.activeCount == 0)
    }

    @Test("without consent no Apple event is ever sent, whatever the widget is asked to do")
    func noAppleEventWithoutConsent() async {
        for access in [MediaControlAccess.notDetermined, .denied, .unknown] {
            let harness = SourceHarness(access: access)
            let widget = NowPlayingWidget(source: harness.source)
            widget.start()
            await harness.source.waitUntilIdle()
            await harness.post(PlayerUpdate(
                player: .music, status: .playing,
                track: NowPlayingTrack(identity: "1", title: "Title", artist: "Artist", duration: 200)
            ))
            widget.setVisible(true)
            await harness.source.waitUntilIdle()
            for command in [MediaCommand.playPause, .next, .previous, .seek(to: 10)] {
                widget.perform(command)
                harness.source.send(command)
            }
            for action in widget.actions { action.perform() }
            harness.scheduler.advance(by: 30)
            await harness.source.waitUntilIdle()
            widget.setVisible(false)
            widget.setVisible(true)
            await harness.source.waitUntilIdle()
            #expect(harness.automation.appleEvents.isEmpty, "\(access): \(harness.automation.appleEvents)")
            #expect(harness.automation.prompts.isEmpty, "\(access): a consent prompt appeared without the user asking")
            #expect(harness.scheduler.repeatingCount == 0, "\(access): a timer runs for a position MONO may not read")
            widget.stop()
        }
    }

    @Test("a player that is not running is never addressed, so it can never be launched")
    func neverAddressesAPlayerThatIsNotRunning() async {
        let harness = SourceHarness(access: .granted, running: [:])
        let widget = NowPlayingWidget(source: harness.source)
        widget.start()
        widget.setVisible(true)
        await harness.source.waitUntilIdle()
        // A notification attributed to a player whose process cannot be found.
        await harness.post(PlayerUpdate(
            player: .spotify, status: .playing, track: NowPlayingTrack(identity: "x", title: "T", duration: 100), position: 3
        ))
        harness.source.requestControlAccess()
        harness.source.send(.playPause)
        harness.scheduler.advance(by: 10)
        await harness.source.waitUntilIdle()
        #expect(harness.automation.calls.isEmpty, "\(harness.automation.calls)")
        #expect(harness.automation.targets.isEmpty)
        widget.stop()
    }

    @Test("stopped with Apple events in flight: their answers are dropped and nothing is left")
    func stopWithEventsInFlight() async {
        let harness = SourceHarness(access: .granted)
        await harness.start()
        await harness.post(PlayerUpdate(
            player: .music, status: .playing, track: NowPlayingTrack(identity: "1", title: "T", duration: 100)
        ))
        harness.automation.holdsNextCall = true
        harness.source.setVisible(true)
        #expect(harness.source.pendingTaskCount > 0)
        harness.source.stop()
        #expect(harness.source.pendingTaskCount == 0)
        #expect(harness.scheduler.activeCount == 0)
        #expect(!harness.events.isObserving)
        let changes = harness.log.changes.count
        harness.automation.release()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(harness.log.changes.count == changes, "an answer for a stopped source was published")
        #expect(harness.source.state == .nothing)
        // A player posting after stop is not heard.
        harness.events.post(PlayerUpdate(player: .music, status: .playing, track: NowPlayingTrack(identity: "2", title: "Late")))
        #expect(harness.source.state == .nothing)
    }

    // MARK: Calendar

    private func calendar(
        _ permissions: CachingPermissions, store: FakeCalendarStore, scheduler: FakeScheduler,
        refreshes: Bool, created: @escaping @MainActor () -> Void = {}
    ) -> CalendarWidget {
        var hook: (@MainActor () -> Void)?
        if refreshes { hook = { permissions.refresh() } }
        let makeStore: @MainActor () -> any CalendarEventStoring = {
            created()
            return store
        }
        return CalendarWidget(
            permissions: permissions, arbiter: nil, makeStore: makeStore,
            scheduler: scheduler, notifications: NotificationCenter(), calendar: { Day.calendar },
            openCalendarApp: {}, openPrivacySettings: {},
            refreshPermissions: hook
        )
    }

    @Test("access granted in System Settings is seen when the Island opens, although the provider caches")
    func grantSeenOnOpen() async {
        let permissions = CachingPermissions(.denied)
        let store = FakeCalendarStore(events: [Day.event("Review", from: Day.at(11), to: Day.at(12))])
        let widget = calendar(permissions, store: store, scheduler: FakeScheduler(now: Day.at(10)), refreshes: true)
        widget.start()
        #expect(widget.availability == .locked(message: "Calendar access is off"))
        #expect(store.queries.isEmpty)

        permissions.system = .granted // the user flips the switch; MONO is not told
        #expect(widget.availability == .locked(message: "Calendar access is off"))
        widget.setVisible(true)
        // Right after the first frame, not before it.
        #expect(await eventually(timeout: .seconds(20)) { widget.availability == .available }, "the Island opened and still shows the stale refusal")
        #expect(widget.next?.event.title == "Review")
        widget.stop()
    }

    @Test("access withdrawn while running: on the next open, or the next event, everything read is dropped")
    func revocationDropsEverything() async {
        for trigger in ["open", "database change", "timer"] {
            let permissions = CachingPermissions(.granted)
            let scheduler = FakeScheduler(now: Day.at(10))
            let store = FakeCalendarStore(events: [Day.event("QASECRET board meeting", from: Day.at(10, 30), to: Day.at(11))])
            let widget = calendar(permissions, store: store, scheduler: scheduler, refreshes: true)
            widget.start()
            #expect(widget.next?.event.title == "QASECRET board meeting")
            #expect(widget.hasStore)
            let queries = store.queries.count

            permissions.system = .denied
            switch trigger {
            case "open":
                widget.setVisible(true)
                _ = await eventually(timeout: .seconds(20)) { widget.next == nil }
            case "database change":
                // EventKit posts a change when access changes.
                store.change(store.events)
                scheduler.advance(by: 1)
            default:
                scheduler.advance(to: Day.at(10, 30, 1))
                // A transition re-evaluates what was read; the next reload asks the system.
                store.change(store.events)
                scheduler.advance(by: 1)
            }
            #expect(widget.next == nil, "\(trigger): an event title outlived the permission")
            #expect(!widget.hasStore, "\(trigger): the event store was kept")
            #expect(!store.isObserving, "\(trigger)")
            #expect(widget.availability == .locked(message: "Calendar access is off"), "\(trigger)")
            #expect(widget.unlockAction?.id == "calendar.openPrivacySettings")
            #expect(store.queries.count == queries, "\(trigger): events were read after access was withdrawn")
            #expect(scheduler.activeCount == 0, "\(trigger): a timer survived")
            #expect(String(describing: widget.availability).contains("QASECRET") == false)
            widget.stop()
        }
    }

    @Test("without the refresh hook a caching provider hides the change (why the hook exists)")
    func withoutRefreshTheChangeIsMissed() {
        let permissions = CachingPermissions(.denied)
        let store = FakeCalendarStore(events: [Day.event("Review", from: Day.at(11), to: Day.at(12))])
        let widget = calendar(permissions, store: store, scheduler: FakeScheduler(now: Day.at(10)), refreshes: false)
        widget.start()
        permissions.system = .granted
        widget.setVisible(true)
        #expect(widget.availability == .locked(message: "Calendar access is off"))
        widget.stop()
    }

    @Test("in every state other than granted, no store is created and nothing is read, whatever happens", arguments: [
        PermissionStatus.notDetermined, .denied, .notGranted,
    ])
    func nothingReadWithoutAccess(status: PermissionStatus) async {
        let permissions = CachingPermissions(status)
        var created = 0
        let scheduler = FakeScheduler(now: Day.at(10))
        let store = FakeCalendarStore(events: [Day.event("Private", from: Day.at(10, 5), to: Day.at(11))])
        let widget = calendar(permissions, store: store, scheduler: scheduler, refreshes: true) { created += 1 }
        widget.start()
        widget.setVisible(true)
        widget.announcesUpcomingEvents = true
        scheduler.advance(by: 3_600)
        widget.setVisible(false)
        widget.setVisible(true)
        for action in widget.actions where action.id != "calendar.open" { action.perform() }
        #expect(created == 0 && store.queries.isEmpty && !store.isObserving)
        #expect(widget.next == nil)
        #expect(!widget.availability.isAvailable)
        #expect(scheduler.activeCount == 0)
        #expect(widget.compactPresence == .standard, "the clock needs no permission")
        widget.stop()
        #expect(widget.observerCount == 0)
    }

    @Test("stopped while the permission prompt is up: the answer is ignored and nothing is read")
    func stopDuringPermissionRequest() async {
        let permissions = FakePermissions(calendar: .notDetermined)
        var created = 0
        let store = FakeCalendarStore(events: [Day.event("Private", from: Day.at(11), to: Day.at(12))])
        let makeStore: @MainActor () -> any CalendarEventStoring = {
            created += 1
            return store
        }
        let widget = CalendarWidget(
            permissions: permissions, makeStore: makeStore,
            scheduler: FakeScheduler(now: Day.at(10)), notifications: NotificationCenter(), calendar: { Day.calendar },
            openCalendarApp: {}, openPrivacySettings: {}
        )
        widget.start()
        widget.unlockAction?.perform()
        #expect(widget.hasPendingRequest)
        widget.stop()
        #expect(!widget.hasPendingRequest)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(permissions.calendar == .granted, "the user did answer")
        #expect(created == 0 && store.queries.isEmpty, "a stopped widget read the calendar")
        #expect(widget.next == nil)
        #expect(widget.observerCount == 0)
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCore
import MonoDesignSystem
import os
import SwiftUI
import Testing
@testable import MonoIsland

@Suite struct LyricsDocumentTests {
    @Test func plainTextIsNotFollowed() throws {
        let document = try #require(LyricsDocument("\n\nFirst line\r\n\r\nSecond line\n\n"))
        #expect(!document.isTimed)
        #expect(document.lines.map(\.text) == ["First line", "", "Second line"])
        #expect(document.index(at: 10) == nil)
    }

    @Test func timesAreReadAndOrdered() throws {
        let document = try #require(LyricsDocument("[ti:Song]\n[00:12.50]Two\n[00:01.00][01:00]One\n[00:20]\n"))
        #expect(document.isTimed)
        #expect(document.lines.map(\.text) == ["One", "Two", "", "One"])
        #expect(document.lines.map(\.time) == [1, 12.5, 20, 60])
        #expect(document.index(at: 0.5) == nil)
        #expect(document.index(at: 1) == 0)
        #expect(document.index(at: 19.9) == 1)
        #expect(document.index(at: 500) == 3)
    }

    @Test func offsetMovesTheWords() throws {
        #expect(try #require(LyricsDocument("[offset:+500]\n[00:02.00]A")).lines[0].time == 1.5)
    }

    @Test func sectionNamesAreWords() throws {
        #expect(try #require(LyricsDocument("[Chorus]\nLa la")).lines.map(\.text) == ["[Chorus]", "La la"])
    }

    @Test(arguments: ["", "  \n ", "[ti:Nothing else]", "[00:01.00]"]) func nothingToShow(_ text: String) {
        #expect(LyricsDocument(text) == nil)
    }

    @Test(arguments: ["[", "[]", "[::]", "[1:2:3:4]x", "[99999999999:00]x", "[nan:inf]x", "[-1:00]x"])
    func malformedTagsNeverTrap(_ text: String) { _ = LyricsDocument(text) }

    @Test func aHugeAnswerIsCut() throws {
        let document = try #require(LyricsDocument(String(repeating: "a", count: 200_000)))
        #expect(document.lines[0].text.count == LyricsDocument.maximumCharacters)
    }
}

/// Answers lyrics like Music does.
@MainActor
private final class LyricalSource: NowPlayingSource {
    var state = NowPlayingState.nothing
    var words: String?
    private(set) var questions = 0
    private var onChange: (@MainActor (NowPlayingState, NowPlayingChange) -> Void)?

    func start(onChange: @escaping @MainActor (NowPlayingState, NowPlayingChange) -> Void) { self.onChange = onChange }
    func stop() { onChange = nil }
    func setVisible(_ visible: Bool) {}
    func send(_ command: MediaCommand) {}
    func requestControlAccess() {}
    func lyrics() async -> String? { questions += 1; return words }

    func play(_ identity: String, access: MediaControlAccess = .granted) {
        state = NowPlayingState(
            player: .music, status: .playing, track: NowPlayingTrack(identity: identity, title: identity, duration: 200),
            position: PlaybackPosition(seconds: 0, measuredAt: .now), controlAccess: access
        )
        onChange?(state, .trackStarted)
    }
}

@MainActor
@Suite struct NowPlayingLyricsTests {
    @Test func thePlayerIsAskedOnlyWhenTheUserOpensThem() async {
        let source = LyricalSource()
        source.words = "[00:01.00]Hello"
        let widget = NowPlayingWidget(source: source)
        widget.start()
        source.play("a")
        #expect(source.questions == 0 && widget.lyrics == .none)
        let closed = widget.expandedHeight(for: .regular)

        widget.toggleLyrics()
        #expect(widget.expandedHeight(for: .regular) > closed)
        #expect(await eventually { if case .ready = widget.lyrics { true } else { false } })
        #expect(source.questions == 1)
        // Room for the words once there are some, not for the line that says there are none.
        let words = widget.unfoldedHeight
        #expect(widget.expandedHeight(for: .regular) == closed + words)

        // Position updates of the same song ask nothing.
        source.play("a")
        #expect(source.questions == 1)
        source.words = nil
        source.play("b")
        #expect(widget.lyrics == .loading)
        #expect(await eventually { widget.lyrics == .none })
        #expect(source.questions == 2)
        #expect(widget.unfoldedHeight > 0 && widget.unfoldedHeight < words)

        widget.stop()
        #expect(!widget.showsLyrics && widget.lyrics == .none)
    }

    @Test func withoutConsentNothingIsAsked() {
        let source = LyricalSource()
        let widget = NowPlayingWidget(source: source)
        widget.start()
        source.play("a", access: .notDetermined)
        widget.toggleLyrics()
        #expect(!widget.showsLyrics && source.questions == 0)
    }
}

@MainActor
@Suite struct FocusTimerTests {
    /// A clock the test moves, and an alarm it rings.
    private final class Clock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1000)
        let ring = AsyncStream<Void>.makeStream()
    }

    private func makeWidget(_ clock: Clock, arbiter: ActivityArbiter? = nil) -> FocusTimerWidget {
        let widget = FocusTimerWidget(arbiter: arbiter, now: { clock.now }, sleep: { _ in
            for await _ in clock.ring.stream { return }
            throw CancellationError()
        })
        widget.start()
        return widget
    }

    @Test func pauseKeepsWhatIsLeft() {
        let clock = Clock()
        let widget = makeWidget(clock)
        widget.toggle()
        #expect(widget.isRunning && widget.hasPendingAlarm && widget.compactPresence == .prominent)
        clock.now += 60
        widget.toggle()
        #expect(widget.phase == .paused(remaining: 24 * 60))
        #expect(!widget.hasPendingAlarm && widget.compactPresence == .none)
        clock.now += 600
        #expect(widget.remaining == 24 * 60)
        widget.toggle()
        #expect(widget.phase == .running(end: clock.now.addingTimeInterval(24 * 60)))
        widget.stop()
        #expect(widget.phase == .ready && !widget.hasPendingAlarm)
    }

    @Test func theEndIsAnnouncedOnce() async {
        let clock = Clock()
        let arbiter = ActivityArbiter()
        arbiter.attachPresenter()
        let widget = makeWidget(clock, arbiter: arbiter)
        widget.toggle()
        clock.ring.continuation.yield()
        #expect(await eventually { widget.phase == .finished })
        #expect(widget.completed == 1 && widget.remaining == 0 && !widget.hasPendingAlarm)
        #expect(arbiter.current?.kind == .timer)
        widget.stop()
    }

    @Test func theDurationChangesOnlyBetweenSessions() {
        let widget = makeWidget(Clock())
        widget.chooseNextDuration()
        #expect(widget.minutes == 45)
        widget.chooseNextDuration()
        #expect(widget.minutes == 5)
        widget.toggle()
        widget.chooseNextDuration()
        #expect(widget.minutes == 5)
        widget.stop()
        widget.toggle()
        #expect(widget.phase == .ready, "a stopped widget starts nothing")
    }
}

@MainActor
@Suite struct CompanionTests {
    private func battery(_ level: Int, plugged: Bool = false, charging: Bool = false) -> BatteryState {
        BatteryState(hasBattery: true, level: level, isCharging: charging, isCharged: false, isPluggedIn: plugged)
    }

    @Test func theMoodFollowsTheMac() {
        #expect(CompanionMood.mood(battery: battery(80), thermal: .nominal, isMusicPlaying: false) == .calm)
        #expect(CompanionMood.mood(battery: battery(80), thermal: .nominal, isMusicPlaying: true) == .dancing)
        #expect(CompanionMood.mood(battery: battery(12), thermal: .nominal, isMusicPlaying: true) == .sleepy)
        #expect(CompanionMood.mood(battery: battery(12, plugged: true, charging: true), thermal: .nominal, isMusicPlaying: false) == .charging)
        #expect(CompanionMood.mood(battery: battery(80), thermal: .serious, isMusicPlaying: true) == .hot)
        #expect(CompanionMood.mood(battery: nil, thermal: .nominal, isMusicPlaying: false) == .calm)
    }

    @Test(arguments: CompanionMood.allCases) func everyFrameIsTheSameSizeAndPaintable(_ mood: CompanionMood) {
        let frames = CompanionSprites.frames(for: mood)
        #expect(frames.count > 1 && frames.allSatisfy { $0.duration > 0 })
        for frame in frames {
            #expect(frame.height == 14, "\(mood)")
            #expect(frame.rows.allSatisfy { $0.count == 18 }, "\(mood) \(frame.rows.map(\.count))")
            #expect(frame.rows.joined().allSatisfy { $0 == "." || CompanionSprites.palette[$0] != nil })
        }
    }

    @Test func itHoldsNothingOnceStopped() {
        let power = IslandPowerFeed()
        var thermal = ProcessInfo.ThermalState.nominal
        let widget = CompanionWidget(power: power, readThermal: { thermal })
        widget.start()
        thermal = .serious
        NotificationCenter.default.post(name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
        #expect(widget.thermal == .serious)
        widget.stop()
        thermal = .nominal
        NotificationCenter.default.post(name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
        #expect(widget.thermal == .serious && !widget.isStarted)
    }
}

@MainActor
@Suite struct ActivityHueTests {
    private func request(_ kind: ActivityKind, _ tone: ActivityTone) -> ActivityRequest {
        ActivityRequest(source: .island, kind: kind, symbolName: "circle", title: "x", tone: tone)
    }

    /// A warning is never dressed in the colour of its domain.
    @Test func theHueGivesWayToATone() {
        #expect(IslandActivityView.hue(for: request(.power, .positive)) == .energy)
        #expect(IslandActivityView.hue(for: request(.power, .critical)) == nil)
        #expect(IslandActivityView.hue(for: request(.timer, .positive)) == .focus)
        #expect(IslandActivityView.hue(for: request(.transfer, .warning)) == nil)
        #expect(IslandActivityView.hue(for: request(.clipboard, .neutral)) == nil)
    }
}

@MainActor
@Suite struct IslandOverlayTests {
    private func overlay() -> IslandOverlay { IslandOverlay(height: 132) { EmptyView() } }

    @Test func itOpensTheIslandAndLeavesWithIt() async {
        let rig = IslandRig()
        rig.controller.start()
        rig.controller.present(overlay())
        #expect(rig.controller.state.isOpen && rig.controller.model.overlay != nil)
        let open = rig.controller.model.surfaceSize
        rig.controller.present(nil)
        // Closing: still the size of the overlay, not of the widgets.
        #expect(rig.controller.state == .dismissing && rig.controller.model.surfaceSize == open)
        #expect(await eventually { !rig.controller.state.showsOpenSurface })
        #expect(rig.controller.model.overlay == nil)
        rig.controller.stop()
    }

    @Test func overAnIslandAlreadyOpenItOnlyTakesItsPlace() {
        let rig = IslandRig()
        rig.controller.start()
        rig.controller.open()
        rig.controller.present(overlay())
        rig.controller.present(nil)
        #expect(rig.controller.state.isOpen && rig.controller.model.overlay == nil)
        rig.controller.stop()
    }

    /// The display goes away during a drag, and the system's last word comes
    /// when there is no display left.
    @Test func itDoesNotOutliveItsDisplay() async {
        let rig = IslandRig(screens: [Screens.notched]) { $0.displayMode = .notch }
        rig.controller.start()
        rig.controller.present(overlay())
        rig.display.screens = [Screens.external(primary: true)]
        rig.controller.refreshPlacement()
        rig.controller.present(nil)
        rig.display.screens = [Screens.notched]
        rig.controller.refreshPlacement()
        rig.controller.open()
        #expect(rig.controller.state.isOpen && rig.controller.model.overlay == nil)
        rig.controller.stop()
    }
}

@MainActor
@Suite struct ReviewedWidgetTests {
    /// Lyrics open with one player, then another that may not be asked.
    @Test func lyricsCloseWithTheRightToAskForThem() {
        let source = LyricalSource()
        let widget = NowPlayingWidget(source: source)
        widget.start()
        source.play("a")
        let closed = widget.expandedHeight(for: .regular)
        widget.toggleLyrics()
        source.play("b", access: .notDetermined)
        #expect(!widget.isShowingLyrics && widget.expandedHeight(for: .regular) == closed)
        widget.stop()
    }

    @Test func aTimerNobodyCanShowRings() async {
        var rings = 0
        for hasIsland in [false, true] {
            let arbiter = ActivityArbiter()
            if hasIsland { arbiter.attachPresenter() }
            let widget = FocusTimerWidget(arbiter: arbiter, sleep: { _ in }, ring: { rings += 1 })
            widget.start()
            widget.toggle()
            #expect(await eventually { widget.phase == .finished })
            #expect(rings == 1, "only without an Island")
            widget.stop()
        }
    }
}

@Suite struct PlayerConsentQuestionsTests {
    /// Sixty-four copies of this question once took every worker thread of the
    /// process, and a file search waited for ever behind them.
    @Test func aSilentPlayerCostsOneThreadAndNobodyWaitsForLong() async {
        let questions = PlayerConsentQuestions()
        let key = PlayerConsentQuestions.Key(process: 1, prompts: false)
        let silence = DispatchSemaphore(value: 0)
        let asked = OSAllocatedUnfairLock(initialState: 0)
        let start = ContinuousClock.now
        await withTaskGroup(of: MediaControlAccess.self) { group in
            for _ in 0..<200 {
                group.addTask {
                    await questions.ask(key, timeout: 0.2) {
                        asked.withLock { $0 += 1 }
                        silence.wait()
                        return .granted
                    }
                }
            }
            for await answer in group { #expect(answer == .unknown) }
        }
        #expect(asked.withLock { $0 } == 1 && questions.pendingCount == 1)
        #expect(ContinuousClock.now - start < .seconds(5))

        // It answers at last: whoever is waiting then hears it.
        async let late = questions.ask(key, timeout: 5) { .denied }
        try? await Task.sleep(for: .milliseconds(100))
        silence.signal()
        #expect(await late == .granted)
        #expect(questions.pendingCount == 0)
    }
}

@MainActor
@Suite struct IslandPointerThrottleTests {
    @Test func swiftUIHearsAThirtiethOfASecondAtATimeAndTheLastMove() async throws {
        let view = IslandHostingView(rootView: IslandRootView(model: IslandModel()))
        var heard = 0
        view.onPointerMove = { _, _ in heard += 1 }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 40), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        // A quarter of a second at 120 moves a second.
        for step in 0..<30 {
            let event = try #require(NSEvent.mouseEvent(
                with: .mouseMoved, location: CGPoint(x: step, y: 5), modifierFlags: [], timestamp: 10 + Double(step) / 120,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
            ))
            view.mouseMoved(with: event)
        }
        #expect(view.forwardedMoves <= 9 && view.forwardedMoves >= 6)
        let before = view.forwardedMoves
        #expect(await eventually { view.forwardedMoves == before + 1 }, "the last move arrives")
        #expect(heard == 30, "the Island's own reading of the movement is not thinned")
    }
}

@MainActor
@Observable
private final class Agreement { var isGiven = true }

@MainActor
@Suite struct OnlineLyricsTests {
    private func rig(_ words: String?) -> (NowPlayingWidget, LyricalSource, Agreement, () -> Int) {
        let source = LyricalSource(), agreement = Agreement()
        final class Count { var value = 0 }
        let count = Count()
        let widget = NowPlayingWidget(source: source, online: OnlineLyrics(
            credit: "Elsewhere", isAllowed: { agreement.isGiven }, find: { _ in count.value += 1; return words }
        ))
        widget.start()
        return (widget, source, agreement, { count.value })
    }

    @Test func thePlayerComesFirst() async {
        let (widget, source, _, asked) = rig("[00:01.00]Online")
        source.words = "[00:01.00]Own"
        source.play("a")
        widget.toggleLyrics()
        #expect(await eventually { if case .ready = widget.lyrics { true } else { false } })
        #expect(asked() == 0 && widget.shownLyrics.origin == .player)
        widget.stop()
    }

    @Test func thenTheOtherSourceNamedUnderTheWords() async {
        let (widget, source, agreement, asked) = rig("[00:01.00]Online")
        source.play("a", access: .notDetermined)
        #expect(asked() == 0, "closed: nothing leaves")
        widget.toggleLyrics()
        #expect(await eventually { widget.shownLyrics.origin == .online("Elsewhere") })
        #expect(asked() == 1)
        agreement.isGiven = false
        #expect(widget.shownLyrics.state == .none && widget.shownLyrics.origin == .player && !widget.isShowingLyrics)
        widget.stop()
    }

    @Test func withoutAgreementNothingLeaves() async {
        let (widget, source, agreement, asked) = rig("words")
        agreement.isGiven = false
        source.play("a")
        widget.toggleLyrics()
        #expect(await eventually { widget.lyrics == .none })
        #expect(asked() == 0)
        widget.stop()
    }

}

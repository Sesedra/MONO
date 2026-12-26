// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import MonoIsland

/// The real source, with every system dependency replaced: no notification
/// centre, no Apple event, no clock.
@MainActor
struct SourceHarness {
    let events: FakePlayerEvents
    let automation: FakeAutomation
    let scheduler = FakeScheduler()
    let source: SystemNowPlayingSource
    let log = ChangeLog()

    @MainActor
    final class ChangeLog {
        var changes: [(state: NowPlayingState, change: NowPlayingChange)] = []
        var trackStarts: Int { changes.filter { $0.change == .trackStarted }.count }
    }

    init(access: MediaControlAccess = .notDetermined, running: [MediaPlayerID: pid_t] = [.music: 501, .spotify: 502]) {
        events = FakePlayerEvents(running: running)
        automation = FakeAutomation(access: access)
        source = SystemNowPlayingSource(events: events, automation: automation, scheduler: scheduler)
    }

    func start() async {
        let log = log
        source.start { state, change in log.changes.append((state, change)) }
        await source.waitUntilIdle()
    }

    func post(_ update: PlayerUpdate) async {
        events.post(update)
        await source.waitUntilIdle()
    }

    func setVisible(_ visible: Bool) async {
        source.setVisible(visible)
        await source.waitUntilIdle()
    }
}

@MainActor
@Suite("Now playing: source")
struct NowPlayingSourceTests {
    @Test("metadata arrives from the notification alone: no consent, no Apple event, no prompt")
    func metadataWithoutConsent() async {
        let harness = SourceHarness(access: .notDetermined)
        await harness.start()
        await harness.post(Tracks.playing())

        let state = harness.source.state
        #expect(state.player == .music)
        #expect(state.track == Tracks.song)
        #expect(state.isPlaying)
        #expect(state.controlAccess == .notDetermined)
        #expect(!state.canControl)
        #expect(state.artwork == nil)
        #expect(harness.automation.appleEvents.isEmpty)
        #expect(harness.automation.prompts.isEmpty)
    }

    @Test("without consent nothing sends an Apple event: not a command, not opening the Island, not time passing")
    func noAppleEventWithoutConsent() async {
        for access in [MediaControlAccess.notDetermined, .denied, .unknown] {
            let harness = SourceHarness(access: access)
            await harness.start()
            await harness.post(Tracks.playing(Tracks.spotifySong, on: .spotify, position: 5))
            harness.source.send(.playPause)
            harness.source.send(.next)
            harness.source.send(.previous)
            harness.source.send(.seek(to: 30))
            await harness.setVisible(true)
            harness.scheduler.tick()
            await harness.source.waitUntilIdle()
            await harness.setVisible(false)

            #expect(harness.automation.appleEvents.isEmpty, "access: \(access)")
            #expect(harness.automation.prompts.isEmpty, "access: \(access)")
            #expect(harness.scheduler.activeCount == 0)
        }
    }

    @Test("a player that is not running is never addressed, even with consent on record")
    func neverAddressesAPlayerThatIsNotRunning() async {
        let harness = SourceHarness(access: .granted, running: [:])
        await harness.start()
        // A stale notification could still be delivered after the player quit.
        await harness.post(Tracks.playing())
        harness.source.send(.playPause)
        harness.source.requestControlAccess()
        await harness.setVisible(true)
        harness.scheduler.tick()
        await harness.source.waitUntilIdle()

        #expect(harness.automation.calls.isEmpty)
        #expect(!harness.source.state.canControl)
    }

    @Test("with consent, controls are enabled and commands reach the player on screen, by process identifier")
    func controlsWithConsent() async {
        let harness = SourceHarness(access: .granted, running: [.music: 501])
        await harness.start()
        await harness.post(Tracks.playing())
        #expect(harness.source.state.canControl)

        harness.source.send(.playPause)
        harness.source.send(.next)
        harness.source.send(.previous)
        await harness.source.waitUntilIdle()

        #expect(harness.automation.count(.send(.playPause, .music)) == 1)
        #expect(harness.automation.count(.send(.next, .music)) == 1)
        #expect(harness.automation.count(.send(.previous, .music)) == 1)
        #expect(harness.automation.targets.allSatisfy { $0.processIdentifier == 501 })
        #expect(harness.automation.prompts.isEmpty)
    }

    @Test("the consent prompt appears only when the user asks for controls")
    func promptOnlyOnRequest() async {
        let harness = SourceHarness(access: .notDetermined)
        await harness.start()
        await harness.post(Tracks.playing())
        await harness.setVisible(true)
        #expect(harness.automation.prompts.isEmpty)

        harness.source.requestControlAccess()
        await harness.source.waitUntilIdle()
        #expect(harness.automation.prompts == [.access(.music, askingUser: true)])
        #expect(harness.source.state.controlAccess == .granted)
        #expect(harness.source.state.canControl)

        // Already granted: asking again shows nothing.
        harness.source.requestControlAccess()
        await harness.source.waitUntilIdle()
        #expect(harness.automation.prompts.count == 1)
    }

    @Test("a refusal is shown as a refusal, and no event follows it")
    func refusal() async {
        let harness = SourceHarness(access: .notDetermined)
        harness.automation.answerToPrompt = .denied
        await harness.start()
        await harness.post(Tracks.playing())
        harness.source.requestControlAccess()
        await harness.source.waitUntilIdle()

        #expect(harness.source.state.controlAccess == .denied)
        harness.source.send(.playPause)
        await harness.source.waitUntilIdle()
        #expect(harness.automation.appleEvents.isEmpty)
    }

    @Test("with no track on screen there is nothing to ask consent for")
    func noPromptWithoutTrack() async {
        let harness = SourceHarness(access: .notDetermined)
        await harness.start()
        harness.source.requestControlAccess()
        await harness.source.waitUntilIdle()
        #expect(harness.automation.prompts.isEmpty)
    }

    @Test("the position is read only while the Island is open, and re-read periodically only while playing")
    func positionOnlyWhileVisibleAndPlaying() async {
        let harness = SourceHarness(access: .granted)
        harness.automation.positions[.music] = 12
        await harness.start()
        await harness.post(Tracks.playing())

        // Closed: nothing reads the position, nothing is scheduled.
        #expect(harness.automation.count(.position(.music)) == 0)
        #expect(harness.scheduler.activeCount == 0)

        await harness.setVisible(true)
        #expect(harness.automation.count(.position(.music)) == 1)
        #expect(harness.scheduler.repeatingCount == 1)
        #expect(harness.source.state.elapsed(at: harness.scheduler.now) == 12)

        harness.automation.positions[.music] = 95 // the user scrubbed in Music
        harness.scheduler.now += 2
        harness.scheduler.tick()
        await harness.source.waitUntilIdle()
        #expect(harness.automation.count(.position(.music)) == 2)
        #expect(harness.source.state.elapsed(at: harness.scheduler.now) == 95)

        // Paused: one reading to show where, then no timer.
        await harness.post(Tracks.paused())
        #expect(harness.scheduler.repeatingCount == 0)
        let readsWhenPaused = harness.automation.count(.position(.music))
        harness.scheduler.tick()
        await harness.source.waitUntilIdle()
        #expect(harness.automation.count(.position(.music)) == readsWhenPaused)

        // Playing again, then the Island closes.
        await harness.post(Tracks.playing())
        #expect(harness.scheduler.repeatingCount == 1)
        await harness.setVisible(false)
        #expect(harness.scheduler.activeCount == 0)
        let readsWhenClosed = harness.automation.count(.position(.music))
        await harness.post(Tracks.playing(Tracks.other))
        #expect(harness.automation.count(.position(.music)) == readsWhenClosed)
    }

    @Test("a reading that agrees with what is shown does not churn the state")
    func steadyPositionIsQuiet() async {
        let harness = SourceHarness(access: .granted)
        harness.automation.positions[.music] = 10
        await harness.start()
        await harness.post(Tracks.playing())
        await harness.setVisible(true)
        let changes = harness.log.changes.count

        harness.scheduler.now += 2
        harness.automation.positions[.music] = 12.1
        harness.scheduler.tick()
        await harness.source.waitUntilIdle()
        #expect(harness.log.changes.count == changes)
    }

    @Test("Spotify's position comes with its notification and advances without any consent")
    func spotifyPositionWithoutConsent() async {
        let harness = SourceHarness(access: .notDetermined)
        await harness.start()
        await harness.post(Tracks.playing(Tracks.spotifySong, on: .spotify, position: 20))
        let now = harness.scheduler.now
        #expect(harness.source.state.elapsed(at: now.addingTimeInterval(30)) == 50)
        #expect(harness.source.state.progress(at: now.addingTimeInterval(30)) == 0.25)
        #expect(!harness.source.state.canSeek)
        #expect(harness.automation.appleEvents.isEmpty)
    }

    @Test("artwork is fetched once per track, only with consent and only while the Island is open")
    func artwork() async {
        let harness = SourceHarness(access: .granted)
        harness.automation.artwork[.music] = Tracks.pngData()
        await harness.start()
        await harness.post(Tracks.playing())
        #expect(harness.automation.count(.artwork(.music)) == 0)

        await harness.setVisible(true)
        #expect(harness.automation.count(.artwork(.music)) == 1)
        #expect(harness.source.state.artwork?.trackIdentity == Tracks.song.identity)

        // Same track, more events: no new request.
        await harness.post(Tracks.paused())
        await harness.post(Tracks.playing())
        harness.scheduler.tick()
        await harness.source.waitUntilIdle()
        #expect(harness.automation.count(.artwork(.music)) == 1)

        // A new track drops the old cover at once and asks for the new one.
        harness.automation.artwork[.music] = nil
        await harness.post(Tracks.playing(Tracks.other))
        #expect(harness.source.state.artwork == nil)
        #expect(harness.automation.count(.artwork(.music)) == 2)

        // The player had none: it is not asked again for that track.
        await harness.post(Tracks.paused(Tracks.other))
        await harness.setVisible(false)
        await harness.setVisible(true)
        #expect(harness.automation.count(.artwork(.music)) == 2)
    }

    @Test("with consent already given, a track that was playing before MONO started is read once at start")
    func initialSnapshot() async {
        let harness = SourceHarness(access: .granted, running: [.music: 501])
        harness.automation.snapshots[.music] = Tracks.playing(Tracks.song, position: 33)
        await harness.start()

        #expect(harness.source.state.track == Tracks.song)
        #expect(harness.source.state.isPlaying)
        #expect(harness.automation.count(.snapshot(.music)) == 1)
        // Reading what is already playing is not a track change.
        #expect(harness.log.trackStarts == 0)
    }

    @Test("without consent, a track that was already playing stays unknown until the player says something")
    func noSnapshotWithoutConsent() async {
        let harness = SourceHarness(access: .notDetermined, running: [.music: 501])
        harness.automation.snapshots[.music] = Tracks.playing()
        await harness.start()
        #expect(harness.source.state == .nothing)
        #expect(harness.automation.appleEvents.isEmpty)
    }

    @Test("a player that quits disappears, and a paused one behind it takes its place")
    func playerQuits() async {
        let harness = SourceHarness()
        await harness.start()
        await harness.post(Tracks.paused(Tracks.song, on: .music))
        await harness.post(Tracks.playing(Tracks.spotifySong, on: .spotify))
        #expect(harness.source.state.player == .spotify)

        harness.events.quit(.spotify)
        #expect(harness.source.state.player == .music)
        #expect(harness.source.state.status == .paused)

        harness.events.quit(.music)
        #expect(harness.source.state == .nothing)
    }

    @Test("stopping playback leaves nothing to show")
    func stopped() async {
        let harness = SourceHarness()
        await harness.start()
        await harness.post(Tracks.playing())
        await harness.post(PlayerUpdate(player: .music, status: .stopped))
        #expect(harness.source.state == .nothing)
    }

    @Test("two players: the one playing is shown; consent is tracked per player")
    func twoPlayers() async {
        let harness = SourceHarness(access: .notDetermined)
        harness.automation.access[.spotify] = .granted
        await harness.start()

        await harness.post(Tracks.playing(Tracks.song, on: .music))
        #expect(harness.source.state.player == .music)
        #expect(!harness.source.state.canControl)

        await harness.post(Tracks.playing(Tracks.spotifySong, on: .spotify, position: 0))
        #expect(harness.source.state.player == .spotify)
        #expect(harness.source.state.canControl)

        // Spotify pauses: Music, still playing, comes back, without controls.
        await harness.post(Tracks.paused(Tracks.spotifySong, on: .spotify, position: 9))
        #expect(harness.source.state.player == .music)
        #expect(!harness.source.state.canControl)

        // A command goes to the player on screen only, and only if allowed.
        harness.source.send(.playPause)
        await harness.source.waitUntilIdle()
        #expect(harness.automation.sends.isEmpty)
    }

    @Test("a track change is announced only when a different track starts playing on the player shown")
    func trackStarted() async {
        let harness = SourceHarness()
        await harness.start()

        await harness.post(Tracks.playing(Tracks.song))
        #expect(harness.log.trackStarts == 1)

        await harness.post(Tracks.paused(Tracks.song))
        await harness.post(Tracks.playing(Tracks.song)) // resuming is not a new track
        #expect(harness.log.trackStarts == 1)

        await harness.post(Tracks.playing(Tracks.other))
        #expect(harness.log.trackStarts == 2)

        await harness.post(Tracks.paused(Tracks.other))
        await harness.post(Tracks.paused(Tracks.song)) // changing track while paused
        #expect(harness.log.trackStarts == 2)

        await harness.post(Tracks.playing(Tracks.song)) // playing what was already on screen
        #expect(harness.log.trackStarts == 2)

        // Another player, paused, in the background: nothing on screen changes.
        await harness.post(Tracks.paused(Tracks.spotifySong, on: .spotify))
        #expect(harness.log.trackStarts == 2)
        // It starts playing and takes the screen.
        await harness.post(Tracks.playing(Tracks.spotifySong, on: .spotify))
        #expect(harness.log.trackStarts == 3)
        // It pauses: the first player, which never stopped, is shown again. Not a start.
        await harness.post(Tracks.paused(Tracks.spotifySong, on: .spotify))
        #expect(harness.source.state.player == .music)
        #expect(harness.log.trackStarts == 3)
    }

    @Test("seeking needs consent, a duration and a known position; it is clamped and shown at once")
    func seeking() async {
        let harness = SourceHarness(access: .granted)
        await harness.start()

        // A stream: no duration, so no seeking.
        await harness.post(Tracks.playing(Tracks.stream))
        harness.source.send(.seek(to: 10))
        await harness.source.waitUntilIdle()
        #expect(harness.automation.sends.isEmpty)

        // Position unknown (Music, Island closed): no seeking either.
        await harness.post(Tracks.playing(Tracks.song))
        #expect(!harness.source.state.canSeek)
        harness.source.send(.seek(to: 10))
        await harness.source.waitUntilIdle()
        #expect(harness.automation.sends.isEmpty)

        harness.automation.positions[.music] = 5
        await harness.setVisible(true)
        #expect(harness.source.state.canSeek)

        harness.automation.positions[.music] = 240
        harness.source.send(.seek(to: 9_999))
        #expect(harness.source.state.elapsed(at: harness.scheduler.now) == 240) // before the player answered
        await harness.source.waitUntilIdle()
        #expect(harness.automation.count(.send(.seek(to: 240), .music)) == 1)
    }

    // MARK: The lyrics follow this position

    @Test("an answer read before a seek does not bring the song back to where it was", arguments: MediaPlayerID.allCases)
    func seekDuringAReading(_ player: MediaPlayerID) async {
        let harness = SourceHarness(access: .granted)
        let song = player == .music ? Tracks.song : Tracks.spotifySong
        harness.automation.positions[player] = 10
        await harness.start()
        await harness.post(Tracks.playing(song, on: player, position: 10))
        await harness.setVisible(true)

        harness.scheduler.now += 2
        harness.automation.positions[player] = 12
        harness.automation.whileReading = {
            // The user lets go of the bar while the player answers "12".
            harness.source.send(.seek(to: 90))
            harness.automation.positions[player] = 90
        }
        var shown: [TimeInterval] = []
        let before = harness.log.changes.count
        harness.scheduler.tick()
        await harness.source.waitUntilIdle()
        shown = harness.log.changes[before...].compactMap { $0.state.elapsed(at: harness.scheduler.now) }
        #expect(shown.allSatisfy { $0 == 90 }, "\(shown)")
        #expect(harness.source.state.elapsed(at: harness.scheduler.now) == 90)
    }

    @Test("a player slow to move does not throw the song back; if it never moved, the next reading says so", arguments: MediaPlayerID.allCases)
    func slowToMove(_ player: MediaPlayerID) async {
        let harness = SourceHarness(access: .granted)
        let song = player == .music ? Tracks.song : Tracks.spotifySong
        harness.automation.positions[player] = 10
        await harness.start()
        await harness.post(Tracks.playing(song, on: player, position: 10))
        await harness.setVisible(true)
        harness.source.send(.seek(to: 90))
        await harness.source.waitUntilIdle()
        #expect(harness.source.state.elapsed(at: harness.scheduler.now) == 90, "it still answers 10")
        harness.scheduler.now += 2
        harness.automation.positions[player] = 12
        harness.scheduler.tick()
        await harness.source.waitUntilIdle()
        #expect(harness.source.state.elapsed(at: harness.scheduler.now) == 12)
    }

    @Test("a song that begins while the old one was being read is read at once, not two seconds later")
    func trackChangesDuringAReading() async {
        let harness = SourceHarness(access: .granted)
        harness.automation.positions[.music] = 200
        await harness.start()
        await harness.post(Tracks.playing())
        harness.automation.whileReading = {
            harness.automation.positions[.music] = 0.4
            harness.events.post(Tracks.playing(Tracks.other))
        }
        await harness.setVisible(true)
        #expect(harness.source.state.track == Tracks.other)
        #expect(harness.source.state.elapsed(at: harness.scheduler.now) == 0.4)
    }

    @Test("a slow answer is dated from the middle of the wait; one too slow to be dated is not believed")
    func slowAnswers() async throws {
        let harness = SourceHarness(access: .granted)
        harness.automation.positions[.music] = 30
        await harness.start()
        await harness.post(Tracks.playing())
        harness.automation.whileReading = { harness.scheduler.now += 0.8 }
        await harness.setVisible(true)
        #expect(abs(try #require(harness.source.state.elapsed(at: harness.scheduler.now)) - 30.4) < 0.001)

        harness.automation.whileReading = { harness.scheduler.now += 1.8 }
        harness.automation.positions[.music] = 32.4
        harness.scheduler.now += 2
        harness.scheduler.tick()
        await harness.source.waitUntilIdle()
        #expect(abs(try #require(harness.source.state.elapsed(at: harness.scheduler.now)) - 34.2) < 0.001)
    }

    @Test("a small gap is corrected when a second reading says the same; one odd reading moves nothing")
    func smallGaps() async throws {
        let harness = SourceHarness(access: .granted)
        harness.automation.positions[.music] = 10
        await harness.start()
        await harness.post(Tracks.playing())
        await harness.setVisible(true)
        func read(_ gap: TimeInterval) async throws -> TimeInterval {
            harness.scheduler.now += 2
            let expected = try #require(harness.source.state.elapsed(at: harness.scheduler.now))
            harness.automation.positions[.music] = expected + gap
            harness.scheduler.tick()
            await harness.source.waitUntilIdle()
            return try #require(harness.source.state.elapsed(at: harness.scheduler.now)) - expected
        }
        #expect(try await read(-0.5) == 0)
        #expect(try await read(0.5) == 0)
        #expect(abs(try await read(0.5) - 0.5) < 0.001)
        #expect(try await read(0.1) == 0)
    }

    @Test("consent withdrawn in System Settings: the next command fails, and the controls lock again")
    func consentWithdrawn() async {
        let harness = SourceHarness(access: .granted)
        await harness.start()
        await harness.post(Tracks.playing())
        #expect(harness.source.state.canControl)

        harness.automation.access[.music] = .denied
        harness.automation.sendResult = .notPermitted
        harness.source.send(.next)
        await harness.source.waitUntilIdle()
        #expect(harness.source.state.controlAccess == .denied)
        #expect(!harness.source.state.canControl)
    }

    @Test("consent granted in System Settings is noticed the next time the Island opens")
    func consentGrantedLater() async {
        let harness = SourceHarness(access: .denied)
        await harness.start()
        await harness.post(Tracks.playing())
        #expect(harness.source.state.controlAccess == .denied)

        harness.automation.access[.music] = .granted
        await harness.setVisible(true)
        #expect(harness.source.state.canControl)
        #expect(harness.automation.prompts.isEmpty)
    }

    @Test("after stop there is no observer, no timer, no task and no state")
    func lifetime() async {
        let harness = SourceHarness(access: .granted)
        harness.automation.positions[.music] = 3
        await harness.start()
        #expect(harness.events.isObserving)
        await harness.post(Tracks.playing())
        await harness.setVisible(true)
        #expect(harness.scheduler.repeatingCount == 1)

        harness.source.stop()
        #expect(!harness.events.isObserving)
        #expect(harness.scheduler.activeCount == 0)
        #expect(harness.source.pendingTaskCount == 0)
        #expect(harness.source.state == .nothing)

        // Nothing reaches a stopped source.
        let calls = harness.automation.calls.count
        let changes = harness.log.changes.count
        harness.source.send(.playPause)
        harness.source.requestControlAccess()
        harness.source.setVisible(true)
        harness.scheduler.tick()
        await harness.source.waitUntilIdle()
        #expect(harness.automation.calls.count == calls)
        #expect(harness.log.changes.count == changes)
        #expect(harness.scheduler.activeCount == 0)
    }

    @Test("an answer that arrives after stop is dropped")
    func lateAnswer() async {
        let harness = SourceHarness(access: .granted, running: [.music: 501])
        harness.automation.snapshots[.music] = Tracks.playing()
        harness.automation.holdsNextCall = true
        let log = harness.log
        harness.source.start { state, change in log.changes.append((state, change)) }
        // Let the consent check reach the player and wait there.
        for _ in 0..<20 where harness.automation.calls.isEmpty { await Task.yield() }
        #expect(harness.automation.calls.count == 1)

        harness.source.stop()
        harness.automation.release()
        for _ in 0..<20 { await Task.yield() }

        #expect(harness.source.state == .nothing)
        #expect(harness.source.pendingTaskCount == 0)
        #expect(harness.log.changes.isEmpty)
        #expect(harness.automation.appleEvents.isEmpty)
    }

    @Test("it can be started again after a stop")
    func restart() async {
        let harness = SourceHarness()
        await harness.start()
        await harness.post(Tracks.playing())
        harness.source.stop()
        await harness.start()
        #expect(harness.source.state == .nothing)
        await harness.post(Tracks.playing(Tracks.other))
        #expect(harness.source.state.track == Tracks.other)
    }
}

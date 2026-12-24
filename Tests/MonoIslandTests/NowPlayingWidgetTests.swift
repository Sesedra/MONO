// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Testing
@testable import MonoIsland

@MainActor
@Suite("Now playing: widget")
struct NowPlayingWidgetTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func playing(_ access: MediaControlAccess = .granted, track: NowPlayingTrack = Tracks.song) -> NowPlayingState {
        NowPlayingState(
            player: .music, status: .playing, track: track,
            position: PlaybackPosition(seconds: 30, measuredAt: now), controlAccess: access
        )
    }

    func paused(_ access: MediaControlAccess = .granted) -> NowPlayingState {
        var state = playing(access)
        state.status = .paused
        return state
    }

    func makeWidget(
        showsTrackChanges: Bool = true
    ) -> (widget: NowPlayingWidget, source: FakeNowPlayingSource, arbiter: ActivityArbiter, settings: SettingsOpener) {
        let source = FakeNowPlayingSource()
        let arbiter = ActivityArbiter()
        arbiter.attachPresenter()
        let settings = SettingsOpener()
        let widget = NowPlayingWidget(
            source: source, arbiter: arbiter, showsTrackChanges: showsTrackChanges,
            openAutomationSettings: { settings.count += 1 }
        )
        return (widget, source, arbiter, settings)
    }

    @MainActor
    final class SettingsOpener {
        var count = 0
    }

    @Test("identity: the now-playing slot of the widget contract")
    func identity() {
        let (widget, _, _, _) = makeWidget()
        #expect(widget.id == .nowPlaying)
        #expect(!widget.title.isEmpty)
        #expect(!widget.symbolName.isEmpty)
        #expect(widget.makeDetailView(context: IslandWidgetContext(density: .regular, width: 380)) == nil)
    }

    @Test("nothing playing: empty, half width, absent from the resting Island")
    func nothingPlaying() {
        let (widget, source, _, _) = makeWidget()
        widget.start()
        #expect(source.isStarted)
        #expect(widget.availability == .empty(message: "Nothing playing"))
        #expect(widget.span == .half)
        #expect(widget.compactPresence == .none)
        #expect(widget.actions.isEmpty)
        #expect(widget.unlockAction == nil)
    }

    @Test("playing: available, full width, prominent at rest")
    func whilePlaying() {
        let (widget, source, _, _) = makeWidget()
        widget.start()
        source.emit(playing())
        #expect(widget.availability == .available)
        #expect(widget.span == .full)
        #expect(widget.compactPresence == .prominent)
    }

    @Test("paused: still available and full width, but no longer in the resting Island")
    func whilePaused() {
        let (widget, source, _, _) = makeWidget()
        widget.start()
        source.emit(paused())
        #expect(widget.availability == .available)
        #expect(widget.span == .full)
        #expect(widget.compactPresence == .none)
    }

    @Test("the track's metadata needs no consent: the widget is available whatever the Automation state")
    func availableWithoutConsent() {
        let (widget, source, _, _) = makeWidget()
        widget.start()
        for access in [MediaControlAccess.unknown, .notDetermined, .denied, .granted] {
            source.emit(playing(access))
            #expect(widget.availability == .available)
            #expect(widget.compactPresence == .prominent)
        }
    }

    @Test("the tile is taller with a track than without, and grows with density")
    func heights() {
        let (widget, source, _, _) = makeWidget()
        widget.start()
        let empty = IslandDensity.allCases.map { widget.expandedHeight(for: $0) }
        source.emit(playing())
        let full = IslandDensity.allCases.map { widget.expandedHeight(for: $0) }
        #expect(empty == empty.sorted() && full == full.sorted())
        #expect(zip(empty, full).allSatisfy { $0 < $1 })
    }

    @Test("without consent the transport actions are disabled and the unlock action is offered instead")
    func controlsLocked() {
        let (widget, source, _, settings) = makeWidget()
        widget.start()
        source.emit(playing(.notDetermined))

        #expect(widget.actions.count == 3)
        #expect(widget.actions.allSatisfy { !$0.isEnabled })
        let unlock = widget.unlockAction
        #expect(unlock?.title == "Enable Controls")
        #expect(source.accessRequests == 0)
        unlock?.perform()
        #expect(source.accessRequests == 1)
        #expect(settings.count == 0)

        // Even called directly, a locked control sends nothing.
        for action in widget.actions { action.perform() }
        widget.perform(.playPause)
        widget.perform(.seek(to: 10))
        #expect(source.commands.isEmpty)
    }

    @Test("after a refusal the unlock action opens System Settings instead of asking again")
    func controlsRefused() {
        let (widget, source, _, settings) = makeWidget()
        widget.start()
        source.emit(playing(.denied))

        #expect(widget.actions.allSatisfy { !$0.isEnabled })
        let unlock = widget.unlockAction
        #expect(unlock?.title == "Open System Settings")
        unlock?.perform()
        #expect(settings.count == 1)
        #expect(source.accessRequests == 0)
        #expect(source.commands.isEmpty)
    }

    @Test("while the consent is still being read, controls are disabled and nothing is offered")
    func controlsUnknown() {
        let (widget, source, _, _) = makeWidget()
        widget.start()
        source.emit(playing(.unknown))
        #expect(widget.actions.allSatisfy { !$0.isEnabled })
        #expect(widget.unlockAction == nil)
    }

    @Test("with consent the actions are enabled, send their command, and there is nothing to unlock")
    func controlsEnabled() {
        let (widget, source, _, _) = makeWidget()
        widget.start()
        source.emit(playing(.granted))

        #expect(widget.unlockAction == nil)
        #expect(widget.actions.map(\.id) == ["nowPlaying.previous", "nowPlaying.playPause", "nowPlaying.next"])
        #expect(widget.actions.allSatisfy { $0.isEnabled })
        #expect(widget.actions[1].title == "Pause")
        for action in widget.actions { action.perform() }
        #expect(source.commands == [.previous, .playPause, .next])

        source.emit(paused(.granted))
        #expect(widget.actions[1].title == "Play")
        #expect(widget.actions[1].symbolName == "play.fill")
    }

    @Test("seeking is passed on only when the state says it is possible")
    func seeking() {
        let (widget, source, _, _) = makeWidget()
        widget.start()
        source.emit(playing(.granted))
        widget.perform(.seek(to: 42))
        #expect(source.commands == [.seek(to: 42)])

        source.emit(playing(.granted, track: Tracks.stream)) // no duration
        widget.perform(.seek(to: 10))
        #expect(source.commands == [.seek(to: 42)])
    }

    @Test("a track that starts while playing raises one normal-priority media activity")
    func trackChangeActivity() throws {
        let (widget, source, arbiter, _) = makeWidget()
        widget.start()
        source.emit(playing(), .trackStarted)

        let activity = try #require(arbiter.current)
        #expect(activity.kind == .media)
        #expect(activity.priority == .normal)
        #expect(activity.coalescingKey == "media.track")
        #expect(activity.source == .island)
        #expect(activity.title == "Northern Lights")
        #expect(activity.isTitleVerbatim)
        #expect(activity.value == "The Example Band")

        // The next track replaces it instead of queueing behind it.
        source.emit(playing(track: Tracks.other), .trackStarted)
        #expect(arbiter.current?.title == "Second Song")
        #expect(arbiter.pending.isEmpty)
    }

    @Test("no activity for an ordinary update, for a paused track, or when the option is off")
    func noActivity() {
        let (widget, source, arbiter, _) = makeWidget()
        widget.start()
        source.emit(playing(), .updated)
        #expect(arbiter.current == nil)
        source.emit(paused(), .trackStarted)
        #expect(arbiter.current == nil)

        let (quiet, quietSource, quietArbiter, _) = makeWidget(showsTrackChanges: false)
        quiet.start()
        quietSource.emit(playing(), .trackStarted)
        #expect(quietArbiter.current == nil)

        quiet.showsTrackChanges = true
        quietSource.emit(playing(track: Tracks.other), .trackStarted)
        #expect(quietArbiter.current != nil)
    }

    @Test("a track without a title is announced by the player's name, as a localisable key")
    func untitledActivity() throws {
        let (widget, source, arbiter, _) = makeWidget()
        widget.start()
        source.emit(playing(track: NowPlayingTrack(identity: "x", artist: "Someone")), .trackStarted)
        let activity = try #require(arbiter.current)
        #expect(activity.title == "Music")
        #expect(!activity.isTitleVerbatim)
    }

    @Test("lifetime: start, visibility and stop are passed to the source; a stopped widget shows and does nothing")
    func lifetime() {
        let (widget, source, arbiter, _) = makeWidget()

        // Before start nothing is forwarded.
        widget.setVisible(true)
        #expect(source.visibility.isEmpty)
        #expect(!source.isStarted)

        widget.start()
        widget.start()
        widget.setVisible(true)
        widget.setVisible(false)
        #expect(source.visibility == [true, false])

        source.emit(playing(), .trackStarted)
        let late = source.retainedCallback
        widget.stop()
        #expect(source.stopCount == 1)
        #expect(!source.isStarted)
        #expect(widget.state == .nothing)
        #expect(widget.availability == .empty(message: "Nothing playing"))
        #expect(widget.compactPresence == .none)

        // A callback that fires after stop changes nothing and raises nothing.
        let shown = arbiter.current?.id
        late?(playing(track: Tracks.other), .trackStarted)
        #expect(widget.state == .nothing)
        #expect(arbiter.current?.id == shown)
        widget.perform(.playPause)
        widget.setVisible(true)
        #expect(source.commands.isEmpty)
        #expect(source.visibility == [true, false])

        widget.stop()
        #expect(source.stopCount == 1)
    }

    @Test("a widget started on a source that already knows a track shows it at once")
    func startsWithCurrentState() {
        let (widget, source, arbiter, _) = makeWidget()
        source.state = playing()
        widget.start()
        #expect(widget.state.track == Tracks.song)
        // Finding a track already playing is not a change.
        #expect(arbiter.current == nil)
    }

    @Test("views can be built in every state without touching the source")
    func views() {
        let (widget, source, _, _) = makeWidget()
        widget.start()
        let context = IslandWidgetContext(density: .regular, width: 380)
        for state in [NowPlayingState.nothing, playing(.granted), paused(.notDetermined), playing(.denied, track: Tracks.stream)] {
            source.emit(state)
            _ = widget.makeCompactView(context: context)
            _ = widget.makeExpandedView(context: context)
        }
        #expect(source.commands.isEmpty)
        #expect(source.accessRequests == 0)
    }
}

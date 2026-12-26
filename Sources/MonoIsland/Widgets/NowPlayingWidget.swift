// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import Observation
import SwiftUI

/// What is playing in Music or Spotify, with transport controls once the
/// user has allowed them.
///
/// Metadata needs no permission. Controls, progress (for Music) and artwork
/// need the system's Automation consent, which is asked for only when the
/// user presses "Enable Controls". Until then the controls are replaced by
/// that button: nothing on the tile pretends to work.
@MainActor
@Observable
public final class NowPlayingWidget: IslandWidget {
    public let id = IslandWidgetID.nowPlaying
    public let title = "Now Playing"
    public let symbolName = "music.note"
    public let priority = 80

    public private(set) var state = NowPlayingState.nothing
    /// The two facts the Island's composition depends on (tile or empty
    /// state, full or half row, a place at rest), kept apart from `state`:
    /// while a track plays with controls allowed, `state` changes every two
    /// seconds with the position, and nothing in the composition does.
    /// Whoever reads `availability`, `span`, `compactPresence` or a height
    /// is told only when one of these two changes.
    private(set) var hasTrack = false
    private(set) var isPlaying = false
    /// `state.canControl`, written only when it changes.
    private(set) var mayAskPlayer = false
    /// The user opened the lyrics. Lasts until they close them.
    public private(set) var showsLyrics = false
    /// Of the track on screen only; dropped with it.
    public private(set) var lyrics = LyricsState.none
    private var lyricsOrigin = LyricsOrigin.player
    /// How much later than written the words of this song are sung, in seconds.
    private(set) var lyricsShift: TimeInterval = 0
    /// Why the last file was not taken, until the next try or the next song.
    private(set) var importProblem: LyricsLibrary.Problem?
    @ObservationIgnored private var lyricsTask: Task<Void, Never>?
    @ObservationIgnored private var lyricsTrack: String?

    /// Raise an Island activity when the track changes during playback.
    @ObservationIgnored public var showsTrackChanges: Bool

    @ObservationIgnored private let source: any NowPlayingSource
    @ObservationIgnored private let arbiter: ActivityArbiter?
    @ObservationIgnored private let openAutomationSettings: @MainActor () -> Void
    @ObservationIgnored private let online: OnlineLyrics?
    @ObservationIgnored private let files: LyricsImport?
    @ObservationIgnored private let openApplication: @MainActor (String) -> Void
    @ObservationIgnored private var isStarted = false

    /// System Settings ▸ Privacy & Security ▸ Automation.
    public static let automationSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
    )!

    /// - Parameters:
    ///   - source: `nil` uses the real one (`SystemNowPlayingSource`).
    ///   - arbiter: where track-change activities go. `nil`: none are raised.
    public init(
        source: (any NowPlayingSource)? = nil,
        arbiter: ActivityArbiter? = nil,
        showsTrackChanges: Bool = true,
        openAutomationSettings: (@MainActor () -> Void)? = nil,
        online: OnlineLyrics? = nil,
        files: LyricsImport? = nil,
        openApplication: (@MainActor (String) -> Void)? = nil
    ) {
        self.source = source ?? SystemNowPlayingSource()
        self.arbiter = arbiter
        self.showsTrackChanges = showsTrackChanges
        self.online = online
        self.files = files
        self.openApplication = openApplication ?? { identifier in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) else { return }
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
        self.openAutomationSettings = openAutomationSettings ?? {
            NSWorkspace.shared.open(NowPlayingWidget.automationSettingsURL)
        }
    }

    // MARK: Contract

    public var availability: IslandWidgetAvailability {
        hasTrack ? .available : .empty(message: "Nothing playing")
    }

    public var span: IslandWidgetSpan { hasTrack ? .full : .half }

    public var compactPresence: IslandCompactPresence { isPlaying ? .prominent : .none }

    public var idleMark: IslandIdleMark? {
        IslandIdleMark(symbolName: symbolName, hue: .media, label: "Music is playing")
    }

    public var hue: MonoHue? { .media }

    public var unfoldedHeight: CGFloat { isShowingLyrics ? LyricsView.height(for: shownLyrics.state) : 0 }

    public func expandedHeight(for density: IslandDensity) -> CGFloat {
        let words = unfoldedHeight
        return switch (density, hasTrack) {
        case (.compact, true): 76 + words
        case (.regular, true): 88 + words
        case (.comfortable, true): 104 + words
        case (.compact, false): 44
        case (.regular, false): 54
        case (.comfortable, false): 64
        }
    }

    public func makeExpandedView(context: IslandWidgetContext) -> AnyView {
        AnyView(NowPlayingExpandedView(widget: self, context: context))
    }

    public var actions: [IslandWidgetAction] {
        guard state.hasTrack else { return [] }
        let enabled = state.canControl
        return [
            IslandWidgetAction(
                id: "nowPlaying.previous", title: "Previous track", symbolName: "backward.fill", isEnabled: enabled
            ) { [weak self] in self?.perform(.previous) },
            IslandWidgetAction(
                id: "nowPlaying.playPause", title: state.isPlaying ? "Pause" : "Play",
                symbolName: state.isPlaying ? "pause.fill" : "play.fill", isEnabled: enabled
            ) { [weak self] in self?.perform(.playPause) },
            IslandWidgetAction(
                id: "nowPlaying.next", title: "Next track", symbolName: "forward.fill", isEnabled: enabled
            ) { [weak self] in self?.perform(.next) },
        ]
    }

    /// Offered while controls are not allowed. The widget itself stays
    /// available: what is playing is not behind any permission.
    public var unlockAction: IslandWidgetAction? {
        guard state.hasTrack else { return nil }
        switch state.controlAccess {
        case .notDetermined:
            return IslandWidgetAction(
                id: "nowPlaying.enableControls", title: "Enable Controls", symbolName: "playpause.fill"
            ) { [weak self] in self?.source.requestControlAccess() }
        case .denied:
            // The system does not ask twice: only System Settings can change it now.
            return IslandWidgetAction(
                id: "nowPlaying.openAutomationSettings", title: "Open System Settings", symbolName: "gearshape"
            ) { [weak self] in self?.openAutomationSettings() }
        case .granted, .unknown:
            return nil
        }
    }

    // MARK: Lifetime

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        source.start { [weak self] state, change in self?.sourceDidChange(state, change) }
        publish(source.state)
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false
        source.stop()
        publish(.nothing)
        showsLyrics = false
        syncLyrics()
    }

    public func setVisible(_ visible: Bool) {
        guard isStarted else { return }
        source.setVisible(visible)
    }

    // MARK: Behaviour

    /// Stores a state. The composition's two facts are written only when
    /// they differ: writing an equal value would still wake their observers.
    private func publish(_ newState: NowPlayingState) {
        if state != newState { state = newState }
        if hasTrack != newState.hasTrack { hasTrack = newState.hasTrack }
        if isPlaying != newState.isPlaying { isPlaying = newState.isPlaying }
        if mayAskPlayer != newState.canControl {
            mayAskPlayer = newState.canControl
            // The player may be asked at last, or no longer.
            if lyricsOrigin == .player { lyricsTrack = nil }
        }
        syncLyrics()
    }

    /// Open, and with a player that may be asked: the button that closes them
    /// is there exactly when they are.
    var isShowingLyrics: Bool { hasTrack && showsLyrics && canShowLyrics }

    /// Lyrics are asked for by the user. The player's need the same consent as
    /// its controls; those found online need their own.
    /// A file needs none: it is the user's.
    var canShowLyrics: Bool { mayAskPlayer || looksOnline || files != nil }

    var canImportLyrics: Bool { files != nil && state.track?.title != nil }

    var looksOnline: Bool { online?.isAllowed() ?? false }

    /// Words leave the screen with the agreement they came under.
    var shownLyrics: (state: LyricsState, origin: LyricsOrigin) {
        let isAllowed = switch lyricsOrigin {
        case .player: mayAskPlayer || lyrics == .loading
        case .file: true
        case .online: looksOnline
        }
        return isAllowed ? (lyrics, lyricsOrigin) : (.none, .player)
    }

    /// The panel takes a while, and the song may change meanwhile: the file is
    /// for the one that was on screen.
    func importLyrics() {
        guard let files, let track = state.track else { return }
        importProblem = nil
        Task { [weak self] in
            guard let url = await files.choose() else { return }
            var problem: LyricsLibrary.Problem?
            do throws(LyricsLibrary.Problem) { try files.library.keep(contentsOf: url, for: track) } catch { problem = error }
            guard let self, self.state.track?.identity == track.identity else { return }
            self.importProblem = problem
            if problem == nil { self.reloadLyrics() }
        }
    }

    func removeImportedLyrics() {
        guard let files, let track = state.track else { return }
        files.library.forget(track)
        reloadLyrics()
    }

    static let lyricsShiftStep: TimeInterval = 0.25

    /// Words with times, that this Mac can remember a shift for.
    var canShiftLyrics: Bool {
        guard canImportLyrics, case .ready(let document) = shownLyrics.state else { return false }
        return document.isTimed && state.elapsed(at: .now) != nil
    }

    /// The words of this song come later (or earlier, below zero) by this much more.
    func shiftLyrics(by seconds: TimeInterval) {
        setLyricsShift(lyricsShift + seconds)
    }

    func resetLyricsShift() { setLyricsShift(0) }

    private func setLyricsShift(_ seconds: TimeInterval) {
        guard let files, let track = state.track, canShiftLyrics else { return }
        let limit = LyricsLibrary.largestShift
        let shift = min(max((seconds / Self.lyricsShiftStep).rounded() * Self.lyricsShiftStep, -limit), limit)
        guard shift != lyricsShift else { return }
        lyricsShift = shift
        files.library.setShift(shift, for: track)
    }

    func openPlayer() {
        if let player = state.player { openApplication(player.bundleIdentifier) }
    }

    private func reloadLyrics() {
        lyricsTrack = nil
        syncLyrics()
    }

    public func toggleLyrics() {
        guard showsLyrics || canShowLyrics else { return }
        showsLyrics.toggle()
        syncLyrics()
    }

    /// The user's file, else the player's words, asked once per track, else
    /// the online source; and only while the lyrics are open.
    private func syncLyrics() {
        let wanted = showsLyrics && canShowLyrics ? state.track?.identity : nil
        // Without a track, words still held (the player quit) leave too.
        guard wanted != lyricsTrack || (wanted == nil && lyrics != .none) else { return }
        lyricsTrack = wanted
        lyricsTask?.cancel()
        lyricsTask = nil
        if lyricsOrigin != .player { lyricsOrigin = .player }
        if importProblem != nil { importProblem = nil }
        let shift = wanted == nil ? 0 : state.track.flatMap { files?.library.shift(for: $0) } ?? 0
        if lyricsShift != shift { lyricsShift = shift }
        guard let wanted, let track = state.track else {
            if lyrics != .none { lyrics = .none }
            return
        }
        if let document = files?.library.words(for: track).flatMap(LyricsDocument.init) {
            lyricsOrigin = .file
            lyrics = .ready(document)
            return
        }
        lyrics = .loading
        lyricsTask = Task { [weak self] in
            let text = await self?.source.lyrics()
            guard !Task.isCancelled, let self, self.lyricsTrack == wanted else { return }
            var found = text.flatMap(LyricsDocument.init)
            if found == nil, let online = self.online, online.isAllowed() {
                found = await online.find(track).flatMap(LyricsDocument.init)
                guard !Task.isCancelled, self.lyricsTrack == wanted else { return }
                if found != nil { self.lyricsOrigin = .online(online.credit) }
            }
            self.lyrics = found.map(LyricsState.ready) ?? .none
            self.lyricsTask = nil
        }
    }

    /// Sends a transport command. Does nothing unless controls are allowed;
    /// the views do not offer it in that case.
    func perform(_ command: MediaCommand) {
        guard isStarted, state.canControl else { return }
        if case .seek = command, !state.canSeek { return }
        source.send(command)
    }

    private func sourceDidChange(_ newState: NowPlayingState, _ change: NowPlayingChange) {
        guard isStarted else { return }
        publish(newState)
        guard change == .trackStarted, showsTrackChanges, newState.isPlaying,
              let arbiter, let track = newState.track
        else { return }
        let title = track.title ?? newState.player?.displayName ?? title
        arbiter.submit(ActivityRequest(
            source: .island,
            kind: .media,
            priority: .normal,
            symbolName: "music.note",
            title: title,
            isTitleVerbatim: track.title != nil,
            value: track.artist,
            coalescingKey: "media.track"
        ))
    }
}

/// `m:ss`, or `h:mm:ss` from one hour.
enum NowPlayingFormat {
    /// 999:59:59. Nothing a player reports is longer.
    static let maximumSeconds: TimeInterval = 3_599_999

    static func time(_ seconds: TimeInterval) -> String {
        // Bounded before the conversion: a duration comes from a distributed
        // notification any process can post, and `Int` traps on a value it
        // cannot represent.
        let bounded = min(max(0, seconds.isFinite ? seconds : 0), maximumSeconds)
        let total = Int(bounded.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let rest = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%d:%02d", minutes, rest)
    }
}

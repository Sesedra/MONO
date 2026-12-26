// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation

/// A live source of `NowPlayingState`. The system implementation is event
/// driven; tests substitute a fake.
@MainActor
public protocol NowPlayingSource: AnyObject {
    var state: NowPlayingState { get }
    /// Begins event-driven observation. Nothing polls.
    func start(onChange: @escaping @MainActor (NowPlayingState, NowPlayingChange) -> Void)
    /// After this the source holds no observer, timer or task.
    func stop()
    /// Position and artwork are only kept fresh while something shows them.
    func setVisible(_ visible: Bool)
    /// Ignored unless `state.canControl` (and `state.canSeek` for a seek).
    func send(_ command: MediaCommand)
    /// The user asked for controls: lets the system show its Automation
    /// consent prompt for the player on screen. Never called implicitly.
    func requestControlAccess()
    /// The lyrics the player holds for the track on screen. Needs the same
    /// consent as the controls; `nil` without it, or when there are none.
    func lyrics() async -> String?
}

public extension NowPlayingSource {
    func lyrics() async -> String? { nil }
}

/// What the players push, and which of them are running.
@MainActor
public protocol PlayerEventObserving: AnyObject {
    func start(
        onUpdate: @escaping @MainActor (PlayerUpdate) -> Void,
        onQuit: @escaping @MainActor (MediaPlayerID) -> Void
    )
    func stop()
    /// `nil` when the player is not running. MONO never launches one.
    func processIdentifier(of player: MediaPlayerID) -> pid_t?
}

// MARK: - System events

/// Distributed notifications from Music and Spotify, and app terminations.
/// Receiving them needs no permission for a non-sandboxed app.
@MainActor
public final class SystemPlayerEvents: PlayerEventObserving {
    private var receiver: Receiver?
    private var terminationObserver: (any NSObjectProtocol)?
    private let notificationSuffix: String

    /// - Parameter notificationSuffix: appended to each player's notification
    ///   name. Empty in the app. A measurement copy is given one, so that the
    ///   synthetic notifications of `scripts/perf.sh` reach that copy alone
    ///   and never the owner's MONO; such a copy no longer hears real players.
    public init(notificationSuffix: String = "") {
        self.notificationSuffix = notificationSuffix
    }

    /// The player a received notification belongs to: the inverse of
    /// `notificationName(for:suffix:)`. The first measurement with a suffix
    /// observed the suffixed name and then looked the plain one up, so no
    /// track was ever seen: both directions go through these two functions.
    public nonisolated static func player(forNotificationNamed name: String, suffix: String) -> MediaPlayerID? {
        MediaPlayerID.allCases.first { notificationName(for: $0, suffix: suffix) == name }
    }

    /// The name observed for `player`.
    public nonisolated static func notificationName(for player: MediaPlayerID, suffix: String) -> String {
        player.notificationName + suffix
    }

    public func start(
        onUpdate: @escaping @MainActor (PlayerUpdate) -> Void,
        onQuit: @escaping @MainActor (MediaPlayerID) -> Void
    ) {
        guard receiver == nil else { return }
        let receiver = Receiver(suffix: notificationSuffix, onUpdate: onUpdate)
        for player in MediaPlayerID.allCases {
            // The selector form is used for `.deliverImmediately`: AppKit
            // suspends distributed notifications for apps that are not
            // active, and MONO, a menu bar app, is almost never active.
            DistributedNotificationCenter.default().addObserver(
                receiver, selector: #selector(Receiver.playerDidPost(_:)),
                name: Notification.Name(Self.notificationName(for: player, suffix: notificationSuffix)), object: nil,
                suspensionBehavior: .deliverImmediately
            )
        }
        self.receiver = receiver

        terminationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { note in
            let application = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let player = MediaPlayerID(bundleIdentifier: application?.bundleIdentifier) else { return }
            MainActor.assumeIsolated { onQuit(player) }
        }
    }

    public func stop() {
        if let receiver { DistributedNotificationCenter.default().removeObserver(receiver) }
        receiver = nil
        if let terminationObserver { NSWorkspace.shared.notificationCenter.removeObserver(terminationObserver) }
        terminationObserver = nil
    }

    public func processIdentifier(of player: MediaPlayerID) -> pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: player.bundleIdentifier)
            .first { !$0.isTerminated }?
            .processIdentifier
    }

    private final class Receiver: NSObject {
        private let suffix: String
        private let onUpdate: @MainActor (PlayerUpdate) -> Void

        init(suffix: String, onUpdate: @escaping @MainActor (PlayerUpdate) -> Void) {
            self.suffix = suffix
            self.onUpdate = onUpdate
        }

        @objc func playerDidPost(_ note: Notification) {
            guard let player = SystemPlayerEvents.player(forNotificationNamed: note.name.rawValue, suffix: suffix),
                  let update = PlayerNotificationParser.parse(player: player, userInfo: note.userInfo)
            else { return }
            let onUpdate = onUpdate
            // The distributed centre delivers on the run loop that registered
            // the observer: the main one.
            MainActor.assumeIsolated { onUpdate(update) }
        }
    }
}

// MARK: - The source

/// Now playing from public mechanisms only.
///
/// - Metadata comes from the players' notifications: pushed, no permission.
/// - Controls, live position and artwork go through Apple events, and only
///   once the user has given Automation consent for that player.
/// - At rest it does nothing between notifications. While the Island is open
///   and a track is playing it re-reads the position every few seconds.
@MainActor
public final class SystemNowPlayingSource: NowPlayingSource {
    public private(set) var state = NowPlayingState.nothing

    private let events: any PlayerEventObserving
    private let automation: any PlayerAutomating
    private let scheduler: any WidgetScheduling
    private let positionInterval: TimeInterval

    private var onChange: (@MainActor (NowPlayingState, NowPlayingChange) -> Void)?
    private var merger = NowPlayingMerger()
    private var access: [MediaPlayerID: MediaControlAccess] = [:]
    private var artwork: (player: MediaPlayerID, artwork: NowPlayingArtwork)?
    /// The last track a player had no artwork for, so it is not asked again.
    private var artworkMiss: String?

    private var isStarted = false
    private var isVisible = false
    /// Bumped by `stop()`: answers that arrive for an older run are dropped.
    private var generation = 0
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var positionTimer: WidgetScheduledWork?

    private var accessChecks: Set<MediaPlayerID> = []
    private var snapshotReads: Set<MediaPlayerID> = []
    private var isReadingPosition = false
    /// Asked for while an answer was awaited.
    private var wantsPosition = false
    /// Grows each time the position changes for another reason than a
    /// reading: an answer asked for before is then out of date.
    private var positionMoves = 0
    /// When the user last moved the song from here.
    private var soughtAt: Date?
    /// How far the last reading was, when it was not believed yet.
    private var lastGap: TimeInterval?
    private var artworkRequest: String?
    private var isPrompting = false

    public init(
        events: any PlayerEventObserving,
        automation: any PlayerAutomating,
        scheduler: any WidgetScheduling,
        positionInterval: TimeInterval = 2
    ) {
        self.events = events
        self.automation = automation
        self.scheduler = scheduler
        self.positionInterval = positionInterval
    }

    /// The source MONO runs with.
    public convenience init(notificationSuffix: String = "") {
        self.init(
            events: SystemPlayerEvents(notificationSuffix: notificationSuffix),
            automation: AppleEventPlayerAutomation(), scheduler: TaskWidgetScheduler()
        )
    }

    // MARK: Lifetime

    public func start(onChange: @escaping @MainActor (NowPlayingState, NowPlayingChange) -> Void) {
        guard !isStarted else { return }
        isStarted = true
        self.onChange = onChange
        events.start(
            onUpdate: { [weak self] update in self?.receive(update) },
            onQuit: { [weak self] player in self?.playerDidQuit(player) }
        )
        // A player may have been playing before MONO started, and its last
        // notification is gone. If the user already allowed controls, ask it;
        // otherwise wait for its next notification.
        refreshAccessOfRunningPlayers()
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false
        isVisible = false
        generation += 1
        events.stop()
        positionTimer?.cancel()
        positionTimer = nil
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
        accessChecks.removeAll()
        snapshotReads.removeAll()
        isReadingPosition = false
        wantsPosition = false
        lastGap = nil
        artworkRequest = nil
        isPrompting = false
        merger.removeAll()
        access.removeAll()
        artwork = nil
        artworkMiss = nil
        state = .nothing
        onChange = nil
    }

    public func setVisible(_ visible: Bool) {
        guard isStarted, visible != isVisible else { return }
        isVisible = visible
        if visible {
            // The user may have changed the consent in System Settings.
            refreshAccessOfRunningPlayers()
            refreshPosition()
            refreshArtwork()
        }
        updatePositionTimer()
    }

    // MARK: Commands

    public func send(_ command: MediaCommand) {
        guard isStarted, state.canControl, let player = state.player, let target = target(for: player) else { return }
        var command = command
        if case .seek(let seconds) = command {
            guard state.canSeek, let duration = state.track?.duration else { return }
            let clamped = min(max(0, seconds), duration)
            command = .seek(to: clamped)
            // Show the new position at once; the next reading confirms it.
            merger.setPosition(clamped, for: player, at: scheduler.now)
            positionMoves += 1
            soughtAt = scheduler.now
            publish()
        }
        launch { source, isCurrent in
            let result = await source.automation.send(command, to: target)
            guard isCurrent() else { return }
            switch result {
            case .sent: source.refreshPosition()
            case .notPermitted: source.refreshAccess(for: player) // consent was withdrawn
            case .failed: break
            }
        }
    }

    public func requestControlAccess() {
        guard isStarted, !isPrompting, let player = state.player, access[player] != .granted,
              let target = target(for: player)
        else { return }
        isPrompting = true
        launch { source, isCurrent in
            let result = await source.automation.access(to: target, askingUser: true)
            guard isCurrent() else { return }
            source.isPrompting = false
            source.setAccess(result, for: player)
        }
    }

    public func lyrics() async -> String? {
        guard isStarted, state.canControl, let player = state.player, let target = target(for: player) else { return nil }
        let run = generation
        let text = await automation.lyrics(of: target)
        return run == generation ? text : nil
    }

    // MARK: Events

    private func receive(_ update: PlayerUpdate) {
        guard isStarted else { return }
        let shownBefore = state
        merger.apply(update, at: scheduler.now)
        positionMoves += 1
        lastGap = nil
        soughtAt = nil
        // A track "starts" when this player's notification puts a different
        // track on screen and it is playing. Falling back to another player
        // because this one paused is not a start.
        var startedTrack = false
        if let shown = merger.selected, shown.player == update.player, shown.entry.status == .playing {
            startedTrack = shownBefore.player != shown.player
                || shownBefore.track?.identity != shown.entry.track.identity
        }
        publish(startedTrack ? .trackStarted : .updated)
        // The player is running, since it just posted.
        refreshAccess(for: update.player)
        refreshPosition()
        refreshArtwork()
    }

    private func playerDidQuit(_ player: MediaPlayerID) {
        guard isStarted else { return }
        merger.remove(player)
        access[player] = nil
        if artwork?.player == player { artwork = nil }
        publish()
    }

    private func publish(_ change: NowPlayingChange = .updated) {
        var next = NowPlayingState.nothing
        if let (player, entry) = merger.selected {
            if let held = artwork, held.player != player || held.artwork.trackIdentity != entry.track.identity {
                artwork = nil
            }
            next = NowPlayingState(
                player: player, status: entry.status, track: entry.track, position: entry.position,
                artwork: artwork?.artwork, controlAccess: access[player] ?? .unknown
            )
        } else {
            artwork = nil
        }
        guard next != state else { return }
        state = next
        updatePositionTimer()
        onChange?(next, change)
    }

    // MARK: Consent

    private func target(for player: MediaPlayerID) -> PlayerTarget? {
        events.processIdentifier(of: player).map { PlayerTarget(player: player, processIdentifier: $0) }
    }

    private func refreshAccessOfRunningPlayers() {
        for player in MediaPlayerID.allCases { refreshAccess(for: player) }
    }

    /// Reads the consent without prompting.
    private func refreshAccess(for player: MediaPlayerID) {
        guard isStarted, !accessChecks.contains(player), let target = target(for: player) else { return }
        accessChecks.insert(player)
        launch { source, isCurrent in
            let result = await source.automation.access(to: target, askingUser: false)
            guard isCurrent() else { return }
            source.accessChecks.remove(player)
            source.setAccess(result, for: player)
        }
    }

    private func setAccess(_ result: MediaControlAccess, for player: MediaPlayerID) {
        let changed = access[player] != result
        access[player] = result
        if changed { publish() }
        guard result == .granted else { return }
        if merger.entries[player] == nil {
            readSnapshot(of: player)
        } else if changed {
            refreshPosition()
            refreshArtwork()
        }
    }

    // MARK: Apple events (consent required)

    private func readSnapshot(of player: MediaPlayerID) {
        guard isStarted, access[player] == .granted, !snapshotReads.contains(player),
              let target = target(for: player)
        else { return }
        snapshotReads.insert(player)
        launch { source, isCurrent in
            let update = await source.automation.snapshot(of: target)
            guard isCurrent() else { return }
            source.snapshotReads.remove(player)
            // A notification that arrived meanwhile is fresher: keep it.
            guard let update, source.merger.entries[player] == nil else { return }
            source.merger.apply(update, at: source.scheduler.now)
            source.publish()
            source.refreshArtwork()
        }
    }

    private func refreshPosition() {
        guard isStarted, isVisible, state.canControl,
              let player = state.player, let identity = state.track?.identity,
              let target = target(for: player)
        else { return }
        // One question at a time; the answer to come may already be out of date.
        guard !isReadingPosition else { return wantsPosition = true }
        isReadingPosition = true
        wantsPosition = false
        let moves = positionMoves, asked = scheduler.now
        launch { source, isCurrent in
            let seconds = await source.automation.position(of: target)
            guard isCurrent() else { return }
            source.isReadingPosition = false
            // Moved, paused or another song since the question: ask again.
            if source.positionMoves == moves, let seconds {
                source.positionWasRead(seconds, from: asked, of: player, identity: identity)
            }
            if source.wantsPosition || source.positionMoves != moves { source.refreshPosition() }
        }
    }

    /// Lyrics follow this position: a third of a second is seen.
    private func positionWasRead(_ seconds: TimeInterval, from asked: Date, of player: MediaPlayerID, identity: String) {
        guard let entry = merger.entries[player], entry.track.identity == identity else { return }
        let now = scheduler.now
        // The player looked at its clock somewhere between the question and
        // the answer: the middle is the best guess, unless the wait was long.
        let wait = max(0, now.timeIntervalSince(asked))
        let measuredAt = now.addingTimeInterval(-wait / 2)
        if let known = entry.position {
            guard wait < 1 else { return }
            let expected = known.seconds(at: measuredAt, isPlaying: entry.status == .playing, duration: entry.track.duration)
            let gap = seconds - expected
            // A reading that agrees with what is already shown changes nothing.
            guard abs(gap) >= 0.3 else { return lastGap = nil }
            // A player that is still getting there answers where it was. The
            // next reading, two seconds later, has the last word.
            if let soughtAt, now.timeIntervalSince(soughtAt) < 1.5, entry.status == .playing { return }
            // Under a second, one odd answer moves nothing: two alike do.
            if abs(gap) < 0.75, entry.status == .playing {
                guard let lastGap, abs(lastGap - gap) < 0.2 else { return lastGap = gap }
            }
        }
        lastGap = nil
        merger.setPosition(seconds, for: player, at: measuredAt)
        publish()
    }

    private func refreshArtwork() {
        guard isStarted, isVisible, state.canControl, state.artwork == nil,
              let player = state.player, let identity = state.track?.identity
        else { return }
        let key = player.rawValue + "|" + identity
        guard artworkRequest != key, artworkMiss != key, let target = target(for: player) else { return }
        artworkRequest = key
        launch { source, isCurrent in
            let data = await source.automation.artworkData(of: target)
            let decoded: NowPlayingArtwork? = if let data {
                // Decoding a large cover is too slow for the main thread.
                await Task.detached { NowPlayingArtwork.decode(data, trackIdentity: identity) }.value
            } else {
                nil
            }
            guard isCurrent() else { return }
            if source.artworkRequest == key { source.artworkRequest = nil }
            guard source.state.player == player, source.state.track?.identity == identity else { return }
            if let decoded {
                source.artwork = (player, decoded)
                source.publish()
            } else {
                source.artworkMiss = key
            }
        }
    }

    /// The only periodic work: re-reading the position, while the Island is
    /// open, a track is playing and controls are allowed.
    private func updatePositionTimer() {
        let wanted = isStarted && isVisible && state.isPlaying && state.canControl
        if wanted {
            guard positionTimer == nil else { return }
            positionTimer = scheduler.scheduleRepeating(every: positionInterval) { [weak self] in
                self?.refreshPosition()
            }
        } else {
            positionTimer?.cancel()
            positionTimer = nil
        }
    }

    // MARK: Tasks

    private func launch(
        _ operation: @escaping @MainActor (SystemNowPlayingSource, _ isCurrent: @MainActor () -> Bool) async -> Void
    ) {
        let id = UUID()
        let generation = generation
        tasks[id] = Task { @MainActor [weak self] in
            guard let self else { return }
            await operation(self) { [weak self] in self?.generation == generation }
            if self.generation == generation { self.tasks[id] = nil }
        }
    }

    /// Number of Apple-event conversations still in flight.
    var pendingTaskCount: Int { tasks.count }

    /// Waits until every task has finished, including the ones they started.
    func waitUntilIdle() async {
        while let task = tasks.values.first { await task.value }
    }
}

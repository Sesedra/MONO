// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import ImageIO
import MonoCore
@testable import MonoIsland

/// Time driven by hand. Shared by the Now Playing and Calendar suites.
@MainActor
final class FakeScheduler: WidgetScheduling {
    private struct Item {
        let id: Int
        let date: Date?
        let action: @MainActor () -> Void
    }

    var now: Date
    private var items: [Item] = []
    private var nextID = 0

    init(now: Date = Date(timeIntervalSince1970: 1_800_000_000)) {
        self.now = now
    }

    var onceCount: Int { items.filter { $0.date != nil }.count }
    var repeatingCount: Int { items.filter { $0.date == nil }.count }
    var activeCount: Int { items.count }
    var onceDates: [Date] { items.compactMap(\.date).sorted() }

    private func add(date: Date?, _ action: @escaping @MainActor () -> Void) -> WidgetScheduledWork {
        nextID += 1
        let id = nextID
        items.append(Item(id: id, date: date, action: action))
        return WidgetScheduledWork { [weak self] in self?.items.removeAll { $0.id == id } }
    }

    func scheduleOnce(at date: Date, _ action: @escaping @MainActor () -> Void) -> WidgetScheduledWork {
        add(date: date, action)
    }

    func scheduleRepeating(every interval: TimeInterval, _ action: @escaping @MainActor () -> Void) -> WidgetScheduledWork {
        add(date: nil, action)
    }

    /// Fires every repeating timer once.
    func tick() {
        for item in items where item.date == nil { item.action() }
    }

    /// Moves the clock to `date`, firing the one-shot timers that come due, in order.
    func advance(to date: Date) {
        while let due = items.filter({ ($0.date ?? .distantFuture) <= date }).min(by: { $0.date! < $1.date! }) {
            items.removeAll { $0.id == due.id }
            now = max(now, due.date!)
            due.action()
        }
        now = max(now, date)
    }

    func advance(by seconds: TimeInterval) {
        advance(to: now.addingTimeInterval(seconds))
    }
}

@MainActor
final class FakePlayerEvents: PlayerEventObserving {
    /// Players that are "running", with their process identifiers.
    var running: [MediaPlayerID: pid_t] = [:]
    private(set) var isObserving = false
    private var onUpdate: (@MainActor (PlayerUpdate) -> Void)?
    private var onQuit: (@MainActor (MediaPlayerID) -> Void)?

    init(running: [MediaPlayerID: pid_t] = [.music: 501, .spotify: 502]) {
        self.running = running
    }

    func start(
        onUpdate: @escaping @MainActor (PlayerUpdate) -> Void,
        onQuit: @escaping @MainActor (MediaPlayerID) -> Void
    ) {
        isObserving = true
        self.onUpdate = onUpdate
        self.onQuit = onQuit
    }

    func stop() {
        isObserving = false
        onUpdate = nil
        onQuit = nil
    }

    func processIdentifier(of player: MediaPlayerID) -> pid_t? { running[player] }

    /// Simulates a player posting its notification.
    func post(_ update: PlayerUpdate) { onUpdate?(update) }

    func quit(_ player: MediaPlayerID) {
        running[player] = nil
        onQuit?(player)
    }
}

/// Records every call that would reach a player. Sends nothing.
@MainActor
final class FakeAutomation: PlayerAutomating {
    enum Call: Equatable {
        case access(MediaPlayerID, askingUser: Bool)
        case send(MediaCommand, MediaPlayerID)
        case position(MediaPlayerID)
        case snapshot(MediaPlayerID)
        case artwork(MediaPlayerID)
    }

    private(set) var calls: [Call] = []
    private(set) var targets: [PlayerTarget] = []
    var access: [MediaPlayerID: MediaControlAccess] = [:]
    /// What the user answers to the consent prompt.
    var answerToPrompt: MediaControlAccess = .granted
    var positions: [MediaPlayerID: TimeInterval] = [:]
    var snapshots: [MediaPlayerID: PlayerUpdate] = [:]
    var artwork: [MediaPlayerID: Data] = [:]
    var sendResult = PlayerCommandResult.sent
    /// When set, the next call waits here until `release()`.
    var holdsNextCall = false
    private var gate: CheckedContinuation<Void, Never>?

    init(access: MediaControlAccess = .notDetermined) {
        self.access = [.music: access, .spotify: access]
    }

    /// Calls that send an Apple event to a player. Reading the consent
    /// without prompting sends none.
    var appleEvents: [Call] {
        calls.filter {
            if case .access = $0 { return false }
            return true
        }
    }

    var prompts: [Call] {
        calls.filter {
            if case .access(_, askingUser: true) = $0 { return true }
            return false
        }
    }

    /// Transport commands that reached a player.
    var sends: [Call] {
        calls.filter {
            if case .send = $0 { return true }
            return false
        }
    }

    func count(_ call: Call) -> Int { calls.filter { $0 == call }.count }

    func release() {
        gate?.resume()
        gate = nil
    }

    private func record(_ call: Call, _ target: PlayerTarget) async {
        calls.append(call)
        targets.append(target)
        if holdsNextCall {
            holdsNextCall = false
            await withCheckedContinuation { gate = $0 }
        }
    }

    func access(to target: PlayerTarget, askingUser: Bool) async -> MediaControlAccess {
        await record(.access(target.player, askingUser: askingUser), target)
        if askingUser, access[target.player] == .notDetermined { access[target.player] = answerToPrompt }
        return access[target.player] ?? .unknown
    }

    func send(_ command: MediaCommand, to target: PlayerTarget) async -> PlayerCommandResult {
        await record(.send(command, target.player), target)
        return sendResult
    }

    /// What happens while the player is thinking of its answer.
    var whileReading: (() -> Void)?
    func position(of target: PlayerTarget) async -> TimeInterval? {
        await record(.position(target.player), target)
        let answer = positions[target.player]
        let meanwhile = whileReading
        whileReading = nil
        meanwhile?()
        return answer
    }

    func snapshot(of target: PlayerTarget) async -> PlayerUpdate? {
        await record(.snapshot(target.player), target)
        return snapshots[target.player]
    }

    func artworkData(of target: PlayerTarget) async -> Data? {
        await record(.artwork(target.player), target)
        return artwork[target.player]
    }
}

/// A source the widget tests drive directly.
@MainActor
final class FakeNowPlayingSource: NowPlayingSource {
    var state = NowPlayingState.nothing
    private(set) var isStarted = false
    private(set) var stopCount = 0
    private(set) var visibility: [Bool] = []
    private(set) var commands: [MediaCommand] = []
    private(set) var accessRequests = 0
    private var onChange: (@MainActor (NowPlayingState, NowPlayingChange) -> Void)?

    func start(onChange: @escaping @MainActor (NowPlayingState, NowPlayingChange) -> Void) {
        isStarted = true
        self.onChange = onChange
    }

    func stop() {
        isStarted = false
        stopCount += 1
        onChange = nil
    }

    func setVisible(_ visible: Bool) { visibility.append(visible) }
    func send(_ command: MediaCommand) { commands.append(command) }
    func requestControlAccess() { accessRequests += 1 }

    func emit(_ state: NowPlayingState, _ change: NowPlayingChange = .updated) {
        self.state = state
        onChange?(state, change)
    }

    /// A late callback, as if the source answered after being stopped.
    var retainedCallback: (@MainActor (NowPlayingState, NowPlayingChange) -> Void)? { onChange }
}

enum Tracks {
    static let song = NowPlayingTrack(
        identity: "1001", title: "Northern Lights", artist: "The Example Band", album: "Field Notes", duration: 240
    )
    static let other = NowPlayingTrack(
        identity: "1002", title: "Second Song", artist: "Another Artist", album: "Elsewhere", duration: 180
    )
    static let spotifySong = NowPlayingTrack(
        identity: "spotify:track:0000000000000000000001", title: "Paper Boats", artist: "Sample Quartet",
        album: "Harbour", duration: 200
    )
    static let stream = NowPlayingTrack(identity: "stream|Live Set", title: "Live Set", artist: "Radio Example")

    static func playing(_ track: NowPlayingTrack = song, on player: MediaPlayerID = .music, position: TimeInterval? = nil) -> PlayerUpdate {
        PlayerUpdate(player: player, status: .playing, track: track, position: position)
    }

    static func paused(_ track: NowPlayingTrack = song, on player: MediaPlayerID = .music, position: TimeInterval? = nil) -> PlayerUpdate {
        PlayerUpdate(player: player, status: .paused, track: track, position: position)
    }

    /// A small PNG, as a player would return for its artwork.
    static func pngData(side: Int = 64) -> Data {
        let space = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let image = context.makeImage()!
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }
}

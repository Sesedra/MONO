// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import ImageIO

// Now playing: value types and pure rules. No system access in this file.
// See docs/integrations.md for what public macOS APIs allow and why only
// Music and Spotify are supported.

/// The players MONO can follow: the two that both post a distributed
/// notification and publish a scripting dictionary.
public enum MediaPlayerID: String, CaseIterable, Sendable, Codable {
    case music
    case spotify

    public var bundleIdentifier: String {
        switch self {
        case .music: "com.apple.Music"
        case .spotify: "com.spotify.client"
        }
    }

    /// Name of the distributed notification the player posts when its state changes.
    public var notificationName: String {
        switch self {
        case .music: "com.apple.Music.playerInfo"
        case .spotify: "com.spotify.client.PlaybackStateChanged"
        }
    }

    /// Localisation key of the app's name ("Music" is translated, "Spotify" is not).
    public var displayName: String {
        switch self {
        case .music: "Music"
        case .spotify: "Spotify"
        }
    }

    public init?(bundleIdentifier: String?) {
        guard let match = Self.allCases.first(where: { $0.bundleIdentifier == bundleIdentifier }) else { return nil }
        self = match
    }
}

public enum PlaybackStatus: String, Sendable {
    case playing
    case paused
    case stopped
}

public struct NowPlayingTrack: Equatable, Sendable {
    /// Stable for one track of one player; changes when the track changes.
    public var identity: String
    public var title: String?
    public var artist: String?
    public var album: String?
    /// Seconds. `nil` for a stream or when the player does not say.
    public var duration: TimeInterval?

    public init(
        identity: String, title: String? = nil, artist: String? = nil,
        album: String? = nil, duration: TimeInterval? = nil
    ) {
        self.identity = identity
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
    }
}

/// One player's state at one moment, from a notification or from a query.
public struct PlayerUpdate: Equatable, Sendable {
    public var player: MediaPlayerID
    public var status: PlaybackStatus
    public var track: NowPlayingTrack?
    /// Seconds into the track, when the player says. Music's notification does not.
    public var position: TimeInterval?

    public init(
        player: MediaPlayerID, status: PlaybackStatus,
        track: NowPlayingTrack? = nil, position: TimeInterval? = nil
    ) {
        self.player = player
        self.status = status
        self.track = track
        self.position = position
    }
}

/// A position measured at a known time. While playing, the current position
/// is the measurement plus the time elapsed since.
public struct PlaybackPosition: Equatable, Sendable {
    public var seconds: TimeInterval
    public var measuredAt: Date

    public init(seconds: TimeInterval, measuredAt: Date) {
        self.seconds = max(0, seconds)
        self.measuredAt = measuredAt
    }

    public func seconds(at date: Date, isPlaying: Bool, duration: TimeInterval?) -> TimeInterval {
        let elapsed = isPlaying ? max(0, date.timeIntervalSince(measuredAt)) : 0
        let value = seconds + elapsed
        guard let duration else { return value }
        return min(value, duration)
    }
}

/// Whether MONO may send Apple events to the player on screen (macOS
/// "Automation" consent, one per target app).
public enum MediaControlAccess: Sendable, Equatable {
    /// Not read yet, or the player is not running.
    case unknown
    /// The system has never asked. Sending an event would prompt, so MONO
    /// sends none until the user asks for controls.
    case notDetermined
    case granted
    case denied
}

/// Album art for the current track, already reduced to display size.
public struct NowPlayingArtwork: Equatable, @unchecked Sendable {
    // `CGImage` is immutable once created, which is what makes sharing it safe.
    public let trackIdentity: String
    public let image: CGImage

    public init(trackIdentity: String, image: CGImage) {
        self.trackIdentity = trackIdentity
        self.image = image
    }

    public static func == (lhs: NowPlayingArtwork, rhs: NowPlayingArtwork) -> Bool {
        lhs.trackIdentity == rhs.trackIdentity && lhs.image === rhs.image
    }

    /// Largest artwork payload MONO will decode.
    public static let maximumByteCount = 24 * 1024 * 1024

    /// Decodes image bytes (JPEG, PNG, TIFF…) straight to a thumbnail, so a
    /// 3000-pixel cover never sits in memory at full size.
    public static func decode(_ data: Data, trackIdentity: String, maxPixelSize: Int = 256) -> NowPlayingArtwork? {
        guard !data.isEmpty, data.count <= maximumByteCount,
              let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NowPlayingArtwork(trackIdentity: trackIdentity, image: image)
    }
}

/// What the widget shows: the chosen player, its track, and what MONO is
/// allowed to do with it.
public struct NowPlayingState: Equatable, Sendable {
    public var player: MediaPlayerID?
    public var status: PlaybackStatus
    public var track: NowPlayingTrack?
    public var position: PlaybackPosition?
    public var artwork: NowPlayingArtwork?
    public var controlAccess: MediaControlAccess

    public init(
        player: MediaPlayerID? = nil,
        status: PlaybackStatus = .stopped,
        track: NowPlayingTrack? = nil,
        position: PlaybackPosition? = nil,
        artwork: NowPlayingArtwork? = nil,
        controlAccess: MediaControlAccess = .unknown
    ) {
        self.player = player
        self.status = status
        self.track = track
        self.position = position
        self.artwork = artwork
        self.controlAccess = controlAccess
    }

    public static let nothing = NowPlayingState()

    public var hasTrack: Bool { player != nil && track != nil }
    public var isPlaying: Bool { hasTrack && status == .playing }
    /// Transport controls work only with Automation consent.
    public var canControl: Bool { hasTrack && controlAccess == .granted }
    /// Seeking needs consent, a known duration and a known position.
    public var canSeek: Bool { canControl && (track?.duration ?? 0) > 0 && position != nil }

    /// Seconds into the track at `date`. `nil` when the position is unknown.
    public func elapsed(at date: Date) -> TimeInterval? {
        position?.seconds(at: date, isPlaying: isPlaying, duration: track?.duration)
    }

    /// 0…1. `nil` when the position or the duration is unknown (streams).
    public func progress(at date: Date) -> Double? {
        guard let duration = track?.duration, duration > 0, let elapsed = elapsed(at: date) else { return nil }
        return min(1, max(0, elapsed / duration))
    }
}

public enum MediaCommand: Equatable, Sendable {
    case playPause
    case next
    case previous
    /// Seconds from the start of the track.
    case seek(to: TimeInterval)
}

/// Why the state changed, for whoever raises activities.
public enum NowPlayingChange: Equatable, Sendable {
    /// A player announced a different track, and it is playing.
    case trackStarted
    case updated
}

// MARK: - Notification payloads

/// Reads the `userInfo` of the players' distributed notifications.
///
/// These payloads are a convention of each player, not a documented API, so
/// every field is optional and a notification that makes no sense is ignored.
public enum PlayerNotificationParser {
    public static func parse(player: MediaPlayerID, userInfo: [AnyHashable: Any]?) -> PlayerUpdate? {
        guard let userInfo, let status = status(userInfo["Player State"]) else { return nil }
        switch player {
        case .music: return music(userInfo, status: status)
        case .spotify: return spotify(userInfo, status: status)
        }
    }

    private static func music(_ info: [AnyHashable: Any], status: PlaybackStatus) -> PlayerUpdate {
        let name = text(info["Name"])
        // A radio stream announces the song in "Stream Title"; "Name" is then the station.
        let streamTitle = text(info["Stream Title"])
        let title = streamTitle ?? name
        let artist = streamTitle == nil ? text(info["Artist"]) : (text(info["Artist"]) ?? name)
        let album = text(info["Album"])
        // Milliseconds. Zero or absent for a stream.
        let duration = number(info["Total Time"]).flatMap { $0 > 0 ? $0 / 1000 : nil }

        // A 64-bit number: keep its exact digits rather than going through Double.
        var identity = number(info["PersistentID"]) != nil
            ? (info["PersistentID"] as? NSNumber)?.stringValue
            : text(info["PersistentID"])
        if let streamTitle { identity = (identity ?? "stream") + "|" + streamTitle }

        return PlayerUpdate(
            player: .music, status: status,
            track: track(identity: identity, title: title, artist: artist, album: album, duration: duration),
            position: nil
        )
    }

    private static func spotify(_ info: [AnyHashable: Any], status: PlaybackStatus) -> PlayerUpdate {
        let duration = number(info["Duration"]).flatMap { $0 > 0 ? $0 / 1000 : nil }
        // Seconds, at the time the notification was posted.
        let position = number(info["Playback Position"]).flatMap { $0 >= 0 ? $0 : nil }
        return PlayerUpdate(
            player: .spotify, status: status,
            track: track(
                identity: text(info["Track ID"]),
                title: text(info["Name"]), artist: text(info["Artist"]), album: text(info["Album"]),
                duration: duration
            ),
            position: position
        )
    }

    private static func track(
        identity: String?, title: String?, artist: String?, album: String?, duration: TimeInterval?
    ) -> NowPlayingTrack? {
        guard identity != nil || title != nil || artist != nil else { return nil }
        let fallback = [title, artist, album].map { $0 ?? "" }.joined(separator: "|")
        return NowPlayingTrack(
            identity: identity ?? fallback, title: title, artist: artist, album: album, duration: duration
        )
    }

    private static func status(_ value: Any?) -> PlaybackStatus? {
        switch (value as? String)?.lowercased() {
        case "playing": .playing
        case "paused": .paused
        case "stopped": .stopped
        default: nil
        }
    }

    private static func text(_ value: Any?) -> String? {
        guard let string = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !string.isEmpty
        else { return nil }
        return string
    }

    private static func number(_ value: Any?) -> Double? {
        // A Swift `Bool` or a string must not pass for a number.
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        return double.isFinite ? double : nil
    }
}

// MARK: - Several players

/// Keeps the last known state of each player and chooses which one to show:
/// a player that is playing wins; between equals, the one heard from last.
public struct NowPlayingMerger: Sendable {
    public struct Entry: Equatable, Sendable {
        public var status: PlaybackStatus
        public var track: NowPlayingTrack
        public var position: PlaybackPosition?
        /// Grows with every update: the higher, the more recent.
        public var order: Int
    }

    public private(set) var entries: [MediaPlayerID: Entry] = [:]
    private var counter = 0

    public init() {}

    /// Records what a player said at `date`. A stopped player, or one with no
    /// track, has nothing to show and is forgotten.
    public mutating func apply(_ update: PlayerUpdate, at date: Date) {
        guard update.status != .stopped, let track = update.track else {
            entries[update.player] = nil
            return
        }
        counter += 1
        let previous = entries[update.player]
        var position: PlaybackPosition?
        if let seconds = update.position {
            position = PlaybackPosition(seconds: seconds, measuredAt: date)
        } else if let previous, previous.track.identity == track.identity, let known = previous.position {
            // Same track, no new measurement: carry the old one to now, so a
            // pause freezes the position where playback had reached.
            let reached = known.seconds(at: date, isPlaying: previous.status == .playing, duration: track.duration)
            position = PlaybackPosition(seconds: reached, measuredAt: date)
        }
        entries[update.player] = Entry(status: update.status, track: track, position: position, order: counter)
    }

    public mutating func remove(_ player: MediaPlayerID) {
        entries[player] = nil
    }

    public mutating func removeAll() {
        entries.removeAll()
    }

    /// Replaces the position of a player's current track (a fresh reading, or a seek).
    public mutating func setPosition(_ seconds: TimeInterval, for player: MediaPlayerID, at date: Date) {
        guard var entry = entries[player] else { return }
        entry.position = PlaybackPosition(seconds: seconds, measuredAt: date)
        entries[player] = entry
    }

    public var selected: (player: MediaPlayerID, entry: Entry)? {
        let ranked = entries.sorted { lhs, rhs in
            let lhsPlaying = lhs.value.status == .playing
            let rhsPlaying = rhs.value.status == .playing
            if lhsPlaying != rhsPlaying { return lhsPlaying }
            return lhs.value.order > rhs.value.order
        }
        return ranked.first.map { ($0.key, $0.value) }
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import MonoIsland

// Example payloads of the players' distributed notifications.
//
// UNVERIFIED: none of these could be captured live on the build Mac (Spotify
// is not installed; Music posted nothing while a passive listener ran). They
// reproduce the key names and value types these players are known to send.
// docs/integrations.md says how to capture real ones.
enum RecordedPayloads {
    /// `com.apple.Music.playerInfo`, a library track playing. UNVERIFIED.
    static var musicPlaying: [AnyHashable: Any] { [
        "Player State": "Playing",
        "Name": "Northern Lights",
        "Artist": "The Example Band",
        "Album": "Field Notes",
        "Album Artist": "The Example Band",
        "Genre": "Alternative",
        "Total Time": NSNumber(value: 241_506),
        "PersistentID": NSNumber(value: -3_958_271_640_113_208_771 as Int64),
        "Track Number": NSNumber(value: 3),
        "Track Count": NSNumber(value: 11),
        "Disc Number": NSNumber(value: 1),
        "Year": NSNumber(value: 2021),
        "Play Count": NSNumber(value: 12),
        "Library PersistentID": NSNumber(value: 6_102_441_090_114_502_331 as Int64),
        "Store URL": "itms://itunes.com/album?p=1&i=2",
        "Back Button State": "Prev",
    ] }

    /// `com.apple.Music.playerInfo` after pause: same track, new state. UNVERIFIED.
    static var musicPaused: [AnyHashable: Any] {
        var payload = musicPlaying
        payload["Player State"] = "Paused"
        return payload
    }

    /// `com.apple.Music.playerInfo` when playback stops: no track left. UNVERIFIED.
    static var musicStopped: [AnyHashable: Any] { ["Player State": "Stopped"] }

    /// `com.apple.Music.playerInfo` for an internet radio stream. UNVERIFIED.
    static var musicStream: [AnyHashable: Any] { [
        "Player State": "Playing",
        "Name": "Radio Example",
        "Stream Title": "Some Artist - Live Set",
        "Total Time": NSNumber(value: 0),
        "PersistentID": NSNumber(value: 77 as Int64),
    ] }

    /// `com.spotify.client.PlaybackStateChanged`, a track playing. UNVERIFIED.
    static var spotifyPlaying: [AnyHashable: Any] { [
        "Player State": "Playing",
        "Name": "Paper Boats",
        "Artist": "Sample Quartet",
        "Album": "Harbour",
        "Album Artist": "Sample Quartet",
        "Duration": NSNumber(value: 200_040),
        "Playback Position": NSNumber(value: 12.345),
        "Track ID": "spotify:track:0000000000000000000001",
        "Track Number": NSNumber(value: 4),
        "Disc Number": NSNumber(value: 1),
        "Popularity": NSNumber(value: 48),
        "Has Artwork": NSNumber(value: true),
        "Location": "https://example.invalid/not-fetched",
    ] }

    /// `com.spotify.client.PlaybackStateChanged` after pause. UNVERIFIED.
    static var spotifyPaused: [AnyHashable: Any] {
        var payload = spotifyPlaying
        payload["Player State"] = "Paused"
        payload["Playback Position"] = NSNumber(value: 61.0)
        return payload
    }
}

@Suite("Now playing: notification payloads")
struct NowPlayingParserTests {
    @Test("Music: a playing library track gives title, artist, album, seconds and a stable identity")
    func musicPlaying() throws {
        let update = try #require(PlayerNotificationParser.parse(player: .music, userInfo: RecordedPayloads.musicPlaying))
        #expect(update.player == .music)
        #expect(update.status == .playing)
        #expect(update.track?.title == "Northern Lights")
        #expect(update.track?.artist == "The Example Band")
        #expect(update.track?.album == "Field Notes")
        #expect(update.track?.duration == 241.506)
        // The 64-bit identifier keeps every digit.
        #expect(update.track?.identity == "-3958271640113208771")
        // Music's notification carries no position.
        #expect(update.position == nil)
    }

    @Test("Music: pausing keeps the same track identity")
    func musicPaused() throws {
        let playing = try #require(PlayerNotificationParser.parse(player: .music, userInfo: RecordedPayloads.musicPlaying))
        let paused = try #require(PlayerNotificationParser.parse(player: .music, userInfo: RecordedPayloads.musicPaused))
        #expect(paused.status == .paused)
        #expect(paused.track == playing.track)
    }

    @Test("Music: a stopped player has no track")
    func musicStopped() throws {
        let update = try #require(PlayerNotificationParser.parse(player: .music, userInfo: RecordedPayloads.musicStopped))
        #expect(update.status == .stopped)
        #expect(update.track == nil)
    }

    @Test("Music: a stream has no duration, and its announced title becomes the title")
    func musicStream() throws {
        let update = try #require(PlayerNotificationParser.parse(player: .music, userInfo: RecordedPayloads.musicStream))
        #expect(update.track?.title == "Some Artist - Live Set")
        #expect(update.track?.artist == "Radio Example")
        #expect(update.track?.duration == nil)
        // A new song on the same station is a new track.
        var next = RecordedPayloads.musicStream
        next["Stream Title"] = "Other Artist - Other Song"
        let later = try #require(PlayerNotificationParser.parse(player: .music, userInfo: next))
        #expect(later.track?.identity != update.track?.identity)
    }

    @Test("Music: missing fields stay missing instead of being invented")
    func musicMissingFields() throws {
        let update = try #require(PlayerNotificationParser.parse(
            player: .music, userInfo: ["Player State": "Playing", "Name": "  Untagged file  "]
        ))
        #expect(update.track?.title == "Untagged file")
        #expect(update.track?.artist == nil)
        #expect(update.track?.album == nil)
        #expect(update.track?.duration == nil)
        #expect(update.track?.identity == "Untagged file||")

        let empty = try #require(PlayerNotificationParser.parse(
            player: .music, userInfo: ["Player State": "Playing", "Name": "", "Artist": "   "]
        ))
        #expect(empty.track == nil)
    }

    @Test("Spotify: milliseconds become seconds, and the position comes with the notification")
    func spotifyPlaying() throws {
        let update = try #require(PlayerNotificationParser.parse(player: .spotify, userInfo: RecordedPayloads.spotifyPlaying))
        #expect(update.player == .spotify)
        #expect(update.status == .playing)
        #expect(update.track?.title == "Paper Boats")
        #expect(update.track?.artist == "Sample Quartet")
        #expect(update.track?.album == "Harbour")
        #expect(update.track?.duration == 200.04)
        #expect(update.track?.identity == "spotify:track:0000000000000000000001")
        #expect(update.position == 12.345)
    }

    @Test("Spotify: pausing reports where playback stopped")
    func spotifyPaused() throws {
        let update = try #require(PlayerNotificationParser.parse(player: .spotify, userInfo: RecordedPayloads.spotifyPaused))
        #expect(update.status == .paused)
        #expect(update.position == 61)
    }

    @Test("values of the wrong type or out of range are ignored, not trusted")
    func hostileValues() throws {
        let update = try #require(PlayerNotificationParser.parse(player: .spotify, userInfo: [
            "Player State": "playing",
            "Name": NSNumber(value: 42),
            "Artist": "Someone",
            "Duration": "200000",
            "Playback Position": NSNumber(value: -5),
            "Track ID": NSNumber(value: true),
        ]))
        #expect(update.status == .playing)
        #expect(update.track?.title == nil)
        #expect(update.track?.artist == "Someone")
        #expect(update.track?.duration == nil)
        #expect(update.position == nil)

        let zero = try #require(PlayerNotificationParser.parse(player: .spotify, userInfo: [
            "Player State": "Playing", "Name": "X", "Duration": NSNumber(value: 0), "Playback Position": NSNumber(value: Double.nan),
        ]))
        #expect(zero.track?.duration == nil)
        #expect(zero.position == nil)
    }

    @Test("a notification without a recognisable state is ignored")
    func unusable() {
        #expect(PlayerNotificationParser.parse(player: .music, userInfo: nil) == nil)
        #expect(PlayerNotificationParser.parse(player: .music, userInfo: [:]) == nil)
        #expect(PlayerNotificationParser.parse(player: .music, userInfo: ["Name": "No state"]) == nil)
        #expect(PlayerNotificationParser.parse(player: .spotify, userInfo: ["Player State": "Buffering"]) == nil)
        #expect(PlayerNotificationParser.parse(player: .spotify, userInfo: ["Player State": NSNumber(value: 1)]) == nil)
    }

    @Test("each player is known by its bundle identifier and notification name")
    func identifiers() {
        #expect(MediaPlayerID.music.bundleIdentifier == "com.apple.Music")
        #expect(MediaPlayerID.spotify.bundleIdentifier == "com.spotify.client")
        #expect(MediaPlayerID.music.notificationName == "com.apple.Music.playerInfo")
        #expect(MediaPlayerID.spotify.notificationName == "com.spotify.client.PlaybackStateChanged")
        #expect(MediaPlayerID(bundleIdentifier: "com.spotify.client") == .spotify)
        #expect(MediaPlayerID(bundleIdentifier: "com.apple.Safari") == nil)
        #expect(MediaPlayerID(bundleIdentifier: nil) == nil)
    }
}

@Suite("Now playing: several players")
struct NowPlayingMergerTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("the player that is playing wins over one that is paused, whatever the order")
    func playingWins() {
        var merger = NowPlayingMerger()
        merger.apply(Tracks.playing(Tracks.song, on: .music), at: start)
        merger.apply(Tracks.paused(Tracks.spotifySong, on: .spotify), at: start.addingTimeInterval(5))
        #expect(merger.selected?.player == .music)

        merger.apply(Tracks.paused(Tracks.song, on: .music), at: start.addingTimeInterval(6))
        merger.apply(Tracks.playing(Tracks.spotifySong, on: .spotify), at: start.addingTimeInterval(7))
        #expect(merger.selected?.player == .spotify)
    }

    @Test("when both play, or both are paused, the one heard from last wins")
    func mostRecentWins() {
        var merger = NowPlayingMerger()
        merger.apply(Tracks.playing(Tracks.song, on: .music), at: start)
        merger.apply(Tracks.playing(Tracks.spotifySong, on: .spotify), at: start.addingTimeInterval(1))
        #expect(merger.selected?.player == .spotify)
        merger.apply(Tracks.playing(Tracks.other, on: .music), at: start.addingTimeInterval(2))
        #expect(merger.selected?.player == .music)

        merger.apply(Tracks.paused(Tracks.other, on: .music), at: start.addingTimeInterval(3))
        merger.apply(Tracks.paused(Tracks.spotifySong, on: .spotify), at: start.addingTimeInterval(4))
        #expect(merger.selected?.player == .spotify)
    }

    @Test("a stopped player, a player without a track and a player that quit are forgotten")
    func forgotten() {
        var merger = NowPlayingMerger()
        merger.apply(Tracks.playing(Tracks.song, on: .music), at: start)
        merger.apply(Tracks.paused(Tracks.spotifySong, on: .spotify), at: start)
        merger.apply(PlayerUpdate(player: .music, status: .stopped), at: start.addingTimeInterval(1))
        #expect(merger.selected?.player == .spotify)

        merger.apply(PlayerUpdate(player: .spotify, status: .playing, track: nil), at: start.addingTimeInterval(2))
        #expect(merger.selected == nil)

        merger.apply(Tracks.playing(Tracks.song, on: .music), at: start.addingTimeInterval(3))
        merger.remove(.music)
        #expect(merger.selected == nil)
        #expect(merger.entries.isEmpty)
    }

    @Test("pausing freezes the position where playback had reached, and resuming continues from there")
    func positionAcrossPause() throws {
        var merger = NowPlayingMerger()
        merger.apply(Tracks.playing(Tracks.spotifySong, on: .spotify, position: 10), at: start)
        // Music-style update: no position in the payload.
        merger.apply(Tracks.paused(Tracks.spotifySong, on: .spotify), at: start.addingTimeInterval(30))
        let paused = try #require(merger.entries[.spotify])
        #expect(paused.position?.seconds == 40)
        // Time passing while paused moves nothing.
        #expect(paused.position?.seconds(at: start.addingTimeInterval(500), isPlaying: false, duration: 200) == 40)

        merger.apply(Tracks.playing(Tracks.spotifySong, on: .spotify), at: start.addingTimeInterval(100))
        let resumed = try #require(merger.entries[.spotify])
        #expect(resumed.position?.seconds(at: start.addingTimeInterval(110), isPlaying: true, duration: 200) == 50)
    }

    @Test("a new track without a position has an unknown position, not the old one")
    func positionResetsOnNewTrack() {
        var merger = NowPlayingMerger()
        merger.apply(Tracks.playing(Tracks.song, on: .music, position: 90), at: start)
        merger.apply(Tracks.playing(Tracks.other, on: .music), at: start.addingTimeInterval(1))
        #expect(merger.entries[.music]?.position == nil)
    }

    @Test("an extrapolated position never runs past the end of the track")
    func positionClamped() {
        let position = PlaybackPosition(seconds: 170, measuredAt: start)
        #expect(position.seconds(at: start.addingTimeInterval(60), isPlaying: true, duration: 180) == 180)
        #expect(position.seconds(at: start.addingTimeInterval(60), isPlaying: true, duration: nil) == 230)
        #expect(PlaybackPosition(seconds: -4, measuredAt: start).seconds == 0)
    }
}

@Suite("Now playing: state")
struct NowPlayingStateTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("controls need consent; seeking also needs a duration and a known position")
    func capabilities() {
        var state = NowPlayingState(player: .music, status: .playing, track: Tracks.song, controlAccess: .notDetermined)
        #expect(state.isPlaying)
        #expect(!state.canControl)
        #expect(!state.canSeek)

        state.controlAccess = .granted
        #expect(state.canControl)
        #expect(!state.canSeek) // position unknown

        state.position = PlaybackPosition(seconds: 60, measuredAt: now)
        #expect(state.canSeek)
        #expect(state.progress(at: now) == 0.25)
        #expect(state.progress(at: now.addingTimeInterval(60)) == 0.5)

        state.track = Tracks.stream // no duration
        #expect(!state.canSeek)
        #expect(state.progress(at: now) == nil)

        for access in [MediaControlAccess.unknown, .denied, .notDetermined] {
            state.controlAccess = access
            #expect(!state.canControl)
        }
    }

    @Test("nothing playing: no track, no controls, no progress")
    func nothing() {
        let state = NowPlayingState.nothing
        #expect(!state.hasTrack && !state.isPlaying && !state.canControl && !state.canSeek)
        #expect(state.progress(at: now) == nil)
        // Consent alone, with no track, enables nothing.
        #expect(!NowPlayingState(player: .music, controlAccess: .granted).canControl)
    }

    @Test("a paused track does not advance")
    func paused() {
        let state = NowPlayingState(
            player: .spotify, status: .paused, track: Tracks.spotifySong,
            position: PlaybackPosition(seconds: 50, measuredAt: now), controlAccess: .granted
        )
        #expect(!state.isPlaying)
        #expect(state.elapsed(at: now.addingTimeInterval(600)) == 50)
    }

    @Test("times read m:ss, and h:mm:ss from one hour")
    func timeFormat() {
        #expect(NowPlayingFormat.time(0) == "0:00")
        #expect(NowPlayingFormat.time(59.9) == "0:59")
        #expect(NowPlayingFormat.time(61) == "1:01")
        #expect(NowPlayingFormat.time(3599) == "59:59")
        #expect(NowPlayingFormat.time(3661) == "1:01:01")
        #expect(NowPlayingFormat.time(-3) == "0:00")
        #expect(NowPlayingFormat.time(.nan) == "0:00")
    }

    @Test("artwork bytes decode to a thumbnail; garbage and oversized data are refused")
    func artworkDecoding() throws {
        let artwork = try #require(NowPlayingArtwork.decode(Tracks.pngData(side: 600), trackIdentity: "1001", maxPixelSize: 128))
        #expect(artwork.trackIdentity == "1001")
        #expect(max(artwork.image.width, artwork.image.height) == 128)
        #expect(NowPlayingArtwork.decode(Data(), trackIdentity: "x") == nil)
        #expect(NowPlayingArtwork.decode(Data("not an image".utf8), trackIdentity: "x") == nil)
    }
}

// Building an Apple event sends nothing: these tests only inspect descriptors.
@Suite("Now playing: Apple event construction")
struct PlayerAppleEventTests {
    let music = PlayerTarget(player: .music, processIdentifier: ProcessInfo.processInfo.processIdentifier)
    let spotify = PlayerTarget(player: .spotify, processIdentifier: ProcessInfo.processInfo.processIdentifier)

    @Test("four-character codes pack big-endian")
    func codes() {
        #expect(PlayerAppleEvents.code("hook") == 0x686F_6F6B)
        #expect(PlayerAppleEvents.code("----") == 0x2D2D_2D2D)
        #expect(PlayerAppleEvents.code("ID  ") == 0x4944_2020)
    }

    @Test("Music's commands use the codes of its scripting definition")
    func musicCommands() throws {
        let playPause = try #require(PlayerAppleEvents.command(.playPause, to: music))
        #expect(playPause.eventClass == PlayerAppleEvents.code("hook"))
        #expect(playPause.eventID == PlayerAppleEvents.code("PlPs"))
        #expect(PlayerAppleEvents.command(.next, to: music)?.eventID == PlayerAppleEvents.code("Next"))
        #expect(PlayerAppleEvents.command(.previous, to: music)?.eventID == PlayerAppleEvents.code("Back"))
    }

    @Test("Spotify's commands use its own suite")
    func spotifyCommands() throws {
        let playPause = try #require(PlayerAppleEvents.command(.playPause, to: spotify))
        #expect(playPause.eventClass == PlayerAppleEvents.code("spfy"))
        #expect(playPause.eventID == PlayerAppleEvents.code("PlPs"))
        #expect(PlayerAppleEvents.command(.next, to: spotify)?.eventID == PlayerAppleEvents.code("Next"))
        #expect(PlayerAppleEvents.command(.previous, to: spotify)?.eventID == PlayerAppleEvents.code("Prev"))
    }

    @Test("seeking writes the player position property, in seconds, never below zero")
    func seek() throws {
        let event = try #require(PlayerAppleEvents.command(.seek(to: 42.5), to: music))
        #expect(event.eventClass == PlayerAppleEvents.code("core"))
        #expect(event.eventID == PlayerAppleEvents.code("setd"))
        #expect(event.paramDescriptor(forKeyword: PlayerAppleEvents.dataKeyword)?.doubleValue == 42.5)
        #expect(event.paramDescriptor(forKeyword: PlayerAppleEvents.directObject)?.descriptorType == PlayerAppleEvents.code("obj "))

        let negative = try #require(PlayerAppleEvents.command(.seek(to: -10), to: spotify))
        #expect(negative.paramDescriptor(forKeyword: PlayerAppleEvents.dataKeyword)?.doubleValue == 0)
    }

    @Test("events address a process identifier, so they can only reach a running app")
    func addressing() throws {
        let event = try #require(PlayerAppleEvents.command(.playPause, to: music))
        let address = try #require(event.attributeDescriptor(forKeyword: PlayerAppleEvents.code("addr")))
        #expect(address.descriptorType == PlayerAppleEvents.code("kpid"))
    }

    @Test("property and element specifiers nest: raw data of artwork 1 of current track")
    func specifiers() throws {
        let track = try #require(PlayerAppleEvents.property(PlayerAppleEvents.currentTrack))
        let artwork = try #require(PlayerAppleEvents.element(PlayerAppleEvents.artworkClass, index: 1, of: track))
        let rawData = try #require(PlayerAppleEvents.property(PlayerAppleEvents.rawData, of: artwork))
        #expect(rawData.descriptorType == PlayerAppleEvents.code("obj "))
        let get = try #require(PlayerAppleEvents.get(rawData, from: music))
        #expect(get.eventClass == PlayerAppleEvents.code("core"))
        #expect(get.eventID == PlayerAppleEvents.code("getd"))
    }

    @Test("Music's hexadecimal persistent ID maps to the signed number its notification sends")
    func persistentID() {
        #expect(PlayerAppleEvents.musicPersistentID(fromHex: "000000000000004D")?.int64Value == 77)
        #expect(PlayerAppleEvents.musicPersistentID(fromHex: "FFFFFFFFFFFFFFFF")?.int64Value == -1)
        #expect(PlayerAppleEvents.musicPersistentID(fromHex: "not hex") == nil)
    }
}

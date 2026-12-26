// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

// Posts ONE synthetic "player info" distributed notification in Music's
// format, so the Now Playing widget can be measured without a player.
//
//   playerinfo playing     a synthetic track, playing
//   playerinfo paused      the same track, paused
//   playerinfo stopped     nothing playing any more
//
//   playerinfo playing .bench   the same, under the name a measurement copy
//                               launched with
//                               `-mono.nowPlaying.notificationSuffix .bench`
//                               listens to: nobody else hears it
//
//   playerinfo playing .bench spotify 12   the same in Spotify's format, 12 s in
//
// Without a suffix the notification carries Music's own name: every listener
// on this Mac hears it, including the owner's own MONO if it runs. Use the
// suffix. The track is named so that nobody mistakes it for music. Always
// follow `playing` with `stopped`.
import Foundation

let states = ["playing": "Playing", "paused": "Paused", "stopped": "Stopped"]
guard let argument = CommandLine.arguments.dropFirst().first, let state = states[argument] else {
    FileHandle.standardError.write(Data("usage: playerinfo <playing|paused|stopped>\n".utf8))
    exit(2)
}

let suffix = CommandLine.arguments.dropFirst(2).first ?? ""
// `spotify <seconds>`: in Spotify's format, which gives the position.
let isSpotify = CommandLine.arguments.dropFirst(3).first == "spotify"
let position = CommandLine.arguments.dropFirst(4).first.flatMap(Double.init) ?? 0

var info: [String: Any] = ["Player State": state]
if state != "Stopped" {
    info["Name"] = "MONO measurement"
    info["Artist"] = "Synthetic track"
    info["Album"] = "scripts/perf.sh"
    info["Total Time"] = 240_000        // milliseconds, as Music reports it
    info["PersistentID"] = 4_242_424_242
}
if isSpotify, state != "Stopped" {
    info["Total Time"] = nil
    info["PersistentID"] = nil
    info["Duration"] = 240_000          // milliseconds
    info["Playback Position"] = position
    info["Track ID"] = "spotify:track:mono-measurement"
}
DistributedNotificationCenter.default().postNotificationName(
    Notification.Name((isSpotify ? "com.spotify.client.PlaybackStateChanged" : "com.apple.Music.playerInfo") + suffix),
    object: isSpotify ? "com.spotify.client" : "com.apple.Music.player",
    userInfo: info, deliverImmediately: true
)
// Give the notification server the time to take it before the process ends.
RunLoop.current.run(until: Date().addingTimeInterval(0.3))

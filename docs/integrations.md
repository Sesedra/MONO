# Integrations: now playing and calendar

What public macOS APIs allow for music and calendar, what MONO builds on them, and where the limits are. Written before the code (audit), then completed with what was built.

Evidence labels used below:

- **[SDK]** read in the macOS 27.2 SDK headers on the build Mac (`/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk`).
- **[disk]** read from a file installed on the build Mac (macOS 27.2.1).
- **[live]** observed on the build Mac while writing this document.
- **[memory]** known from Apple documentation or long-standing behaviour, **not verified on this Mac**.

Nothing in this audit sent an Apple event, asked for a permission or controlled another app.

## Part 1 — Audit

### 1.1 Learning what another app is playing

There are four mechanisms. Only two are usable.

| Mechanism | Public | Covers | Permission | Verdict |
| --- | --- | --- | --- | --- |
| Distributed notifications posted by the player | Yes (`DistributedNotificationCenter`), but the payload is each player's undocumented convention | Only players that post one: Music, Spotify | None for a non-sandboxed app | **Used** for metadata |
| Apple events to a scriptable player | Yes (`NSAppleEventDescriptor`, `NSAppleScript`) | Only scriptable players: Music, Spotify, TV, VLC… | Automation consent, per target app | **Used** for controls, position, artwork |
| `MPNowPlayingInfoCenter` / `MPRemoteCommandCenter` | Yes | **The calling app's own playback only** | None | Not applicable |
| MediaRemote (`MRMediaRemoteGetNowPlayingInfo`…) | **No** (`PrivateFrameworks/MediaRemote.framework`) | Every app that publishes now-playing info | Restricted to entitled processes on recent macOS [memory] | **Forbidden** (decision D7) |

#### Distributed notifications

A player that wants to tell the world posts a notification on the distributed centre whenever its state changes. Any non-sandboxed process can observe it by name; there is no consent, no entitlement and no usage description. MONO is not sandboxed (see [security.md](security.md)).

**Music** posts `com.apple.Music.playerInfo` on play, pause, stop and track change (it replaced `com.apple.iTunes.playerInfo` in macOS 10.15). Keys MONO reads:

| Key | Type | Meaning | Evidence |
| --- | --- | --- | --- |
| `Player State` | String | `Playing`, `Paused`, `Stopped` | [memory] |
| `Name` | String | Track title | [memory] |
| `Artist` | String | Artist | [memory] |
| `Album` | String | Album | [memory] |
| `Total Time` | Number | Duration in **milliseconds**; `0` or absent for a stream | [memory] |
| `PersistentID` | Number | Stable identifier of the track | [memory] |
| `Stream Title` | String | Current title announced by a radio stream | [memory] |

The payload carries **no playback position and no artwork**.

**Spotify** posts `com.spotify.client.PlaybackStateChanged`. Keys MONO reads, all **[memory]** because Spotify is not installed on the build Mac:

| Key | Type | Meaning |
| --- | --- | --- |
| `Player State` | String | `Playing`, `Paused`, `Stopped` |
| `Name`, `Artist`, `Album` | String | Track metadata |
| `Duration` | Number | Duration in **milliseconds** |
| `Playback Position` | Number | Position in **seconds** at the time of the notification |
| `Track ID` | String | `spotify:track:…` |

Limits of this mechanism, whatever the player:

- It is push only. MONO learns nothing until the player posts. A track that was already playing when MONO started is unknown until the next change, unless Automation is allowed (then MONO asks once).
- It is a convention, not an API. Apple and Spotify can change or remove it in any release. The parser therefore treats every field as optional.
- A player that quits does not always post `Stopped`. MONO watches `NSWorkspace.didTerminateApplicationNotification` (public, no permission) to forget a player that is gone.

#### Apple events

Scriptable apps publish a dictionary. Music's was read from disk: `/System/Applications/Music.app/Contents/Resources/com.apple.Music.sdef`, Music 1.7.2 **[disk]**. (`sdef` itself needs Xcode on this Mac; the file was read directly.)

| Need | Music term | Code | Access |
| --- | --- | --- | --- |
| Toggle play/pause | `playpause` | `hook` / `PlPs` | command |
| Next | `next track` | `hook` / `Next` | command |
| Previous | `previous track` | `hook` / `Prev` | command |
| Restart or previous | `back track` | `hook` / `Back` | command |
| State | `player state` | `pPlS` → `kPSS` stopped, `kPSP` playing, `kPSp` paused, `kPSF`, `kPSR` | read |
| Position | `player position` | `pPos`, real, seconds | **read and write** (seeking) |
| Current track | `current track` | `pTrk` | read |
| Title, artist, album | `name`, `artist`, `album` | `pnam`, `pArt`, `pAlb` | read |
| Duration | `duration` | `pDur`, real, seconds | read |
| Stable id | `persistent ID` | `pPIS`, text | read |
| Artwork | `raw data` of `artwork 1` of `current track` | `pRaw` of `cArt` | read; the artwork bytes are in the reply, so **no network** |
| Stream title | `current stream title` | `pStT` | read |

Spotify's dictionary, **[memory]** (not installed here): `playpause` (`spfy`/`PlPs`), `next track` (`spfy`/`Next`), `previous track` (`spfy`/`Prev`), `player state` (`pPlS`, same enumerators), `player position` (`pPos`, seconds, read and write), `current track` (`pTrk`) with `name`, `artist`, `album`, `duration` (`pDur`, **milliseconds**), `id`. Artwork is exposed as **`artwork url`**, an `https` address: showing it would need a network request, which MONO does not make.

Facts that shape the design:

- An Apple event can be sent with `NSAppleEventDescriptor.sendEvent(options:timeout:)` (macOS 10.11+) **[SDK]** from a background thread: "In general the Apple Event APIs are thread safe" (`AEMach.h`) **[SDK]**. `NSAppleScript`, by contrast, is main-thread only and would freeze the Island while the consent prompt is up.
- Addressing the target **by process identifier** (`NSAppleEventDescriptor(processIdentifier:)`) **[SDK]** can only reach an app that is already running. MONO never addresses a player by bundle identifier or by name, so it can never launch one.
- The send mode `kAEDoNotPromptForUserConsent` (`0x00020000`, macOS 10.14+) **[SDK]** makes a send fail with `errAEEventWouldRequireUserConsent` (-1744) instead of prompting. MONO sets it on every event, so no prompt can appear as a side effect.

#### `MPNowPlayingInfoCenter` and `MPRemoteCommandCenter`

`MPNowPlayingInfoCenter.default()` "holds now playing info about the current application" (`MPNowPlayingInfoCenter.h`) **[SDK]**. It is how an app *publishes* what it plays to Control Centre and the media keys. It cannot read another app's info. `MPRemoteCommandCenter` likewise delivers commands *to* the calling app. Neither helps MONO, which plays nothing.

#### MediaRemote

`MediaRemote.framework` sits in `System/Library/PrivateFrameworks` **[SDK]**. It is what Control Centre uses and it is the only system-wide source. It is private, and on recent macOS direct access is limited to entitled processes; the benchmarked apps reach it through an adapter run by `/usr/bin/perl` ([research/api-compatibility.md](research/api-compatibility.md) §6). MONO does not use it, does not `dlopen` it and has no code path for it. See "Proposals needing a private API" at the end.

#### Simulated media keys

Posting the system-defined media-key events (`NX_KEYTYPE_PLAY`…) would control whichever app owns the now-playing session, but posting events needs the Accessibility permission **[memory]**, and it gives no metadata. Not used.

### 1.2 Which players are supportable

| Player | Posts a notification | Scriptable | Result |
| --- | --- | --- | --- |
| **Music** | Yes | Yes **[disk]** | Supported |
| **Spotify** (desktop app) | Yes **[memory]** | Yes **[memory]** | Supported, **not verified on this Mac** |
| TV | Not known to **[memory]** | Yes, same shape as Music (`com.apple.TV.sdef`) **[disk]** | Not supported: without a notification MONO would have to poll with Apple events, at rest, which the project forbids |
| Podcasts | Not known to | **No**: no scripting definition in its bundle **[disk]** | Not possible publicly |
| VLC | Not known to | Yes: `vlc.scriptSuite` (`play`, `next`, `previous`, `nameOfCurrentItem`, `currentTime`…), VLC 3.0.24 **[disk]** | Not supported: same polling problem as TV |
| Safari, Chrome, Firefox, Arc (YouTube, SoundCloud, web players) | No | Tabs are scriptable, the media element is not; reaching it needs "Allow JavaScript from Apple Events", a developer setting the user must dig out **[memory]** | Not possible publicly |
| QuickTime Player, IINA, Tidal, Deezer, Apple Music in a browser, AirPlay received on the Mac, any other app | No | Varies | Not possible publicly |

**Why there is no universal public solution.** macOS has one place where every app's now-playing state meets: the `mediaremoted` daemon, fed by `MPNowPlayingInfoCenter`. Apple exposes the *write* side publicly and keeps the *read* side (MediaRemote) private. Everything public is therefore per app: a notification if the app chooses to post one, and Apple events if the app chooses to be scriptable. MONO supports the two players that offer both, and says plainly that it sees nothing else.

### 1.3 Permissions per capability

| Capability | Mechanism | Permission | Prompt |
| --- | --- | --- | --- |
| Title, artist, album, duration, play state | Distributed notification | **None** | None |
| Spotify position at each change | Distributed notification | **None** | None |
| Play/pause, next, previous, seek | Apple event | **Automation**, one consent per target app (Music and Spotify are separate) | System prompt on first use, showing `NSAppleEventsUsageDescription` |
| Live position, artwork (Music) | Apple event | Automation, same consent | Same |
| Knowing a player is running or has quit | `NSRunningApplication`, `NSWorkspace` notifications | None | None |
| Reading Automation consent | `AEDeterminePermissionToAutomateTarget(…, askUserIfNeeded: false)` | None | **None** |

`AEDeterminePermissionToAutomateTarget` (macOS 10.14+) **[SDK]** answers, "without sending an AppleEvent to a target application", `noErr` (allowed), `errAEEventNotPermitted` -1743 (refused), `errAEEventWouldRequireUserConsent` -1744 (never asked) or `procNotFound` -600 (target not running). With `askUserIfNeeded: true` it shows the consent prompt itself. Its header says not to call it on the main thread, because it can wait for the user. This gives MONO three things: the real consent state with no prompt, a prompt that appears **only** when the user presses "Enable Controls", and no frozen interface while the prompt is up.

Without `NSAppleEventsUsageDescription` in `Info.plist`, the system refuses the event instead of prompting **[memory]**. The key is added by this work.

The user revokes or grants later in System Settings ▸ Privacy & Security ▸ Automation. `tccutil reset AppleEvents <bundle id>` resets it (not run here).

### 1.4 Calendar: EventKit on macOS 14 and later

- **Authorisation states** (`EKAuthorizationStatus`, `EKTypes.h`) **[SDK]**: `notDetermined`, `restricted`, `denied`, `fullAccess` (14.0+), `writeOnly` (14.0+). `authorized` is deprecated and aliases `fullAccess`.
- **Reading the state** with `EKEventStore.authorizationStatus(for: .event)` never prompts **[SDK]**.
- **Asking**: `requestFullAccessToEvents` (14.0+) **[SDK]**. `requestAccess(to:)` is deprecated since 14.0. The system prompts once; later calls return the stored answer without a prompt.
- **Usage description**: `NSCalendarsFullAccessUsageDescription` is required for the full-access request; without it the request fails **[memory]**. MONO's minimum is macOS 14, so the pre-14 key `NSCalendarsUsageDescription` is not needed.
- **Write-only** access lets an app add events and read nothing. MONO only reads, so write-only is treated exactly like denied: locked, nothing read.
- **Changes**: `EKEventStoreChanged` (`EKEventStoreChangedNotification`) **[SDK]** is posted on the store's notification centre whenever the database changes, including after access is granted. Fetched `EKEvent` objects must then be dropped and fetched again; MONO copies what it needs into value types and keeps no `EKEvent`.
- **Reading**: `predicateForEvents(withStart:end:calendars:)` and `events(matching:)` **[SDK]** are synchronous and local. Events never leave the Mac.
- **Fields MONO reads**: title, start, end, all-day flag, status (to skip cancelled events), the current user's participant status (to skip declined invitations), the calendar's colour. Nothing else (no notes, no attendees' names, no location, no URL).
- **Day changes and clock changes**: `NSCalendarDayChanged` and `NSSystemClockDidChange` **[SDK]** are pushed by the system, so midnight needs no timer.

**What an ad-hoc signed app can expect from the privacy system** **[memory, not verified on this Mac]**: TCC stores each consent against the app's code-signing identity. A Developer ID build has a stable identity (team and bundle identifier). An ad-hoc signature has none: its requirement is the hash of that exact binary. So:

- The first request works normally: the system prompt appears, with MONO's name and usage description.
- After a **rebuild**, the binary's hash changes. The system may treat it as a new app: the Calendar status can read `notDetermined` again or the stale entry can be refused, and Automation consent is asked again. Entries from old builds can pile up in System Settings.
- The fix is distribution-level, not code-level: sign with a stable identity. Until then MONO must behave correctly in every state at every launch, which is why both widgets re-read the state instead of remembering it.

### 1.5 Compatibility table

Status values: **implemented** (code written, logic tested with fakes; see "Not verified" for what a human still has to confirm), **not possible publicly**, **not built** (possible, deliberately left out).

| Player | Capability | Mechanism | Permission | Status in MONO |
| --- | --- | --- | --- | --- |
| Music | Metadata (title, artist, album, duration, state) | Notification | None | Implemented |
| Music | Artwork | Apple event (`raw data of artwork 1`) | Automation | Implemented, not verified on this Mac |
| Music | Progress | Apple event (`player position`) | Automation | Implemented, not verified on this Mac. Without consent: duration only, no progress |
| Music | Play/pause | Apple event | Automation | Implemented, not verified on this Mac |
| Music | Next/previous | Apple event | Automation | Implemented, not verified on this Mac |
| Music | Seek | Apple event (`set player position`) | Automation | Implemented, not verified on this Mac |
| Spotify | Metadata | Notification | None | Implemented, not verified on this Mac (Spotify not installed) |
| Spotify | Artwork | Only as an `https` URL | — | **Not possible** without network; placeholder shown |
| Spotify | Progress | Notification (`Playback Position`), re-synchronised by Apple event when allowed | None / Automation | Implemented, not verified on this Mac |
| Spotify | Play/pause, next/previous, seek | Apple event | Automation | Implemented, not verified on this Mac |
| TV, VLC | Anything | Apple events only, no push | Automation | Not built: would need polling at rest |
| Podcasts | Anything | None | — | Not possible publicly |
| Browsers and every other app | Anything | None | — | Not possible publicly |
| Any app | Everything, system-wide | MediaRemote | — | Not possible publicly (private) |

### 1.6 Live observation on the build Mac

A passive listener (a 40-line command-line tool, no permission, nothing sent) observed `com.apple.Music.playerInfo`, `com.apple.iTunes.playerInfo`, `com.spotify.client.PlaybackStateChanged` and two guessed names for TV and Podcasts for 37 minutes while this work was done. It was written to record key names and value types only, never titles or artists. Music was running but idle, and Spotify is not installed: **no notification was received**. So every payload in this document and in the tests is **[memory]**, and the first thing to verify on a Mac that is playing music is the payload itself (steps below).

## Part 2 — What MONO builds

Code: `Sources/MonoIsland/Widgets/`. Tests: `Tests/MonoIslandTests/NowPlaying*Tests.swift`, `Calendar*Tests.swift`, `Tests/MonoPermissionsTests/PermissionRequestTests.swift`.

### Now Playing widget (`IslandWidgetID.nowPlaying`)

```
NowPlayingWidget ── NowPlayingSource (protocol)
                        └ SystemNowPlayingSource
                              ├ PlayerEventObserving  → SystemPlayerEvents         distributed notifications, app terminations
                              ├ PlayerAutomating      → AppleEventPlayerAutomation Apple events, consent
                              └ WidgetScheduling      → TaskWidgetScheduler        the position re-read while open
```

| Situation | What happens |
| --- | --- |
| MONO starts, nothing known | Observes the two notifications. For each player already running, reads the Automation consent **without prompting**. If it is already granted, asks the player once for its state; otherwise waits for its next notification. |
| A player posts | Metadata updates at once. No Apple event unless consent is granted and the Island is open. |
| Island closed | No Apple event at all, no timer. |
| Island opens | Consent re-read (the user may have changed it in System Settings). With consent: one position read, one artwork read per track (Music), then the position every 2 s **while playing**. |
| Paused | The position timer stops. One read shows where playback stopped. |
| Player quits | Forgotten on `didTerminateApplication`. A paused player behind it takes its place. |
| Two players | The one playing wins; between equals, the one heard from last. Consent is tracked per player. |
| Stream | No duration: no progress bar, no seeking. Music's `Stream Title` becomes the title. |
| Missing fields | Shown as missing. No title: the player's name stands in. |

**Controls and consent.** The tile always shows what is playing. Its right-hand side depends on the consent for the player on screen:

| Consent | Tile shows | Widget reports |
| --- | --- | --- |
| Granted | Previous, play/pause, next; a draggable progress bar when duration and position are known | `actions` enabled, `unlockAction` nil |
| Never asked | One button, **Enable Controls** | `actions` disabled, `unlockAction` = Enable Controls |
| Refused | One button, **Open System Settings** (Automation pane): the system does not ask twice | `actions` disabled, `unlockAction` = Open System Settings |
| Being read | The three buttons, dimmed and disabled | `actions` disabled, `unlockAction` nil |

The widget stays `.available` in all four: metadata is not behind a permission, so `.locked` would hide information MONO is allowed to show. "Enable Controls" calls `AEDeterminePermissionToAutomateTarget(…, askUserIfNeeded: true)` on a background queue, which is what shows the system prompt. It is the only call site with `true`.

**Position.** Spotify sends its position with each notification, so progress shows without any permission and advances by extrapolation; a seek made inside Spotify is only noticed at its next notification unless consent allows the re-read. Music sends none: without consent the tile shows no progress bar rather than a guess.

**Activity.** When a notification puts a different track on screen and it is playing, and `showsTrackChanges` is on, the widget submits `ActivityRequest(kind: .media, priority: .normal, coalescingKey: "media.track")` with the title and artist. Resuming the same track, changing track while paused, reading the state at launch and falling back to another player are not track changes.

**The position, since lyrics follow it (2026-12-25).** Re-read every two seconds while on screen. A reading is dated from the middle of the wait for the answer, and one that took a second or more is not believed. An answer asked for before a seek, a pause or a new song is thrown away and asked again. After a seek made in MONO, readings are not believed for 1.5 s: a player still getting there answers where it was. A gap of 0.3 to 0.75 s is corrected when two readings in a row agree on it, a larger one at once. Without consent, a move made inside Spotify is only noticed at its next notification. All of it was tested with a simulated player; with Spotify itself, **nothing was**: it is not on the build Mac.

**Not built:** a detail view; volume, shuffle, repeat, like; Spotify artwork (network); any player other than Music and Spotify.

### Calendar widget (`IslandWidgetID.calendar`)

| Calendar access | Availability | Unlock action | Reads |
| --- | --- | --- | --- |
| Not determined | `.locked("Calendar access needed")` | **Allow Calendar Access** → `permissions.request(.calendar)` | Nothing. No `EKEventStore` exists. |
| Denied, restricted, write-only | `.locked("Calendar access is off")` | **Open System Settings** (Calendars pane) | Nothing. No `EKEventStore` exists. |
| Full access, nothing coming | `.empty("No upcoming events")` | — | Today and tomorrow |
| Full access, an event | `.available` | — | Today and tomorrow |

The compact view is the clock in every state (`compactPresence .standard`); it needs no permission.

**Next relevant event.** Not declined, not cancelled, ongoing or starting before the end of tomorrow. In order: a timed event starting within 15 minutes; a timed event in progress (the one ending first); the next timed event today; an all-day event today; tomorrow's first timed event; tomorrow's all-day event. An all-day event therefore never hides a meeting, and a timed event lasting 24 hours or more is treated as all-day.

**Countdown.** `now` (in progress or under a minute), `in 12 min` (rounded up), `in 2 h 10 min`, `tomorrow 09:30`, `all day`, `tomorrow, all day`. The resting Island shows `12 min` beside a dot in the calendar's colour, and the widget becomes `.prominent`, from 15 minutes before the start until the start.

**Refresh, without polling.**

| Trigger | Action |
| --- | --- |
| `EKEventStoreChanged` | Re-read, 0.5 s after the first notification of a burst |
| `NSCalendarDayChanged`, `NSSystemClockDidChange`, `NSSystemTimeZoneDidChange` | Re-read |
| One one-shot timer at the next of: an event's start, its 15-minute mark, its end, its announcement time | Re-evaluate from what was last read |
| Permission changes (`PermissionCenter` is observable; also checked when the Island opens) | Re-read, or drop the store and every event |
| Each minute, only while a view is on screen | `TimelineView` redraws the countdown; the widget does nothing |

**Activity (optional, off by default).** With `announcesUpcomingEvents`, one `ActivityRequest(kind: .calendar, priority: .high, coalescingKey: "calendar.upcoming")` five minutes before a timed event, once per event.

**Asking for access.** `PermissionCenter.request(.calendar)` calls `EKEventStore().requestFullAccessToEvents()` only while the status is "not determined", shares one prompt between concurrent callers, re-reads the system and returns the result. For every other permission it returns the current status and prompts for nothing.

### Wiring

```swift
let nowPlaying = NowPlayingWidget(arbiter: activityArbiter, showsTrackChanges: true)
let calendar = CalendarWidget(permissions: permissionCenter, arbiter: activityArbiter, announcesUpcomingEvents: false)
widgetRegistry.register(nowPlaying)
widgetRegistry.register(calendar)
```

Both flags are settable properties, so a setting can change them while the widget runs. `Info.plist` gains `NSAppleEventsUsageDescription` and `NSCalendarsFullAccessUsageDescription`, with French in `Resources/fr.lproj/InfoPlist.strings`. `scripts/build.sh` does not copy `InfoPlist.strings` into the bundle yet; until it does, the prompts show the English text from `Info.plist`.

## Not verified, and how to verify it

Everything above the system boundary is tested with fakes (source, automation, notifications, clock, calendar store, permission provider). What follows touches the real system and could not be exercised on the build Mac without sending Apple events or showing prompts, which this work was not allowed to do.

**1. Notification payloads (no permission involved).** In Terminal, run this, then play, pause and skip a track in Music, and in Spotify:

```sh
swift - <<'EOF'
import Foundation
for name in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"] {
    DistributedNotificationCenter.default().addObserver(forName: .init(name), object: nil, queue: .main) {
        print($0.name.rawValue, $0.userInfo ?? [:])
    }
}
RunLoop.main.run()
EOF
```

Expected: one dictionary per change, with the keys listed in 1.1 (`Player State`, `Name`, `Artist`, `Album`, `Total Time` in milliseconds for Music; `Duration` in milliseconds, `Playback Position` in seconds and `Track ID` for Spotify). If a key differs, correct `PlayerNotificationParser` and the recorded payloads in `NowPlayingModelTests.swift`. Then check the widget: with MONO running, start a track. Title, artist and album appear with no prompt, and the resting Island shows the level glyph while playing.

**2. Automation consent and controls (Music).** With a track playing, open the Island: the tile shows **Enable Controls** and no progress bar. Click it. Expected: the system prompt "MONO wants access to control Music", with MONO's usage description. Allow. Expected: previous, play/pause, next; a progress bar that moves; the album artwork for a library track. Click each control. Drag the progress bar. Seek inside Music: the bar follows within 2 s.

**3. Refusal.** Reset with `tccutil reset AppleEvents studio.sedra.mono`, repeat step 2 and choose Don't Allow. Expected: **Open System Settings**, which opens Privacy & Security ▸ Automation. Turn Music on there, reopen the Island: controls appear with no restart.

**4. Spotify.** Same as steps 2 and 3. Expected differences: progress shows *before* consent; the artwork stays a placeholder. If controls do nothing after consent, Spotify's event codes in `PlayerAppleEvents` (`spfy`/`PlPs`, `Next`, `Prev`, `pPos`, `pPlS`, `ID  `) differ from its dictionary: read `Spotify.app/Contents/Resources/Spotify.sdef`.

**5. No player launch.** Quit Music and Spotify. Open and close the Island several times. Expected: neither app starts.

**6. Calendar.** First launch: the Island's calendar tile is locked with **Allow Calendar Access**; the resting Island shows no mark for it. Click it. Expected: the system prompt with MONO's usage description. Allow: the next event of today or tomorrow appears with its calendar colour. Create an event starting in 10 minutes in Calendar: within a second the tile shows it and the resting Island shows the blue calendar mark. Decline an invitation: it disappears. Then `tccutil reset Calendar studio.sedra.mono`, choose Don't Allow: the tile shows **Open System Settings**. In System Settings, choose "Add Events Only": still locked.

**7. Ad-hoc signature.** Rebuild MONO and launch it again. Note whether Calendar and Automation consent survive the rebuild. Expected (unverified): they may not, see 1.4.

**8. Distributed notifications while MONO is in the background.** MONO is never the active app. The observer is registered with `.deliverImmediately` for that reason; step 1 confirms it if the tile updates while another app is frontmost.

Also not verified: hover and drag on the Island's panel, VoiceOver on the tile, and the look of the animated level glyph (the off-screen render freezes one frame of it).

## Proposals needing a private API (not implemented)

| Proposal | What it would add | What it needs | Why it is not done |
| --- | --- | --- | --- |
| System-wide now playing | Every app: browsers, Podcasts, TV, VLC, AirPlay; artwork and position for all, with no Automation prompt | MediaRemote (private), on recent macOS through an adapter process run by a system-signed interpreter | Private, and already being closed by Apple. Decision D7. If it is ever wanted: an optional target behind `NowPlayingSource`, off by default, with the public source as fallback. `NowPlayingSource` is the seam; nothing else would change. |
| Media-key control of any app | Play/pause/next for players MONO cannot script | Posting system-defined key events: Accessibility permission, undocumented event subtype | A broad permission for three buttons, and no metadata |

Public options that were left out and could be added without a private API: TV and VLC through Apple events (needs polling, or a refresh only while the Island is open: metadata would then be stale at rest); Spotify artwork (needs one network request per track).

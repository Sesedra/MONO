# Changelog

Notable changes to MONO. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

Versions 0.1.0 to 0.4.0 were never published: they are listed so that the history of the software is known. Their detailed history is in a private archive.

## [0.5.0-beta.2] - 2026-12-26

The first public version. (0.5.0-beta.1 was used on one Mac and never published.)

### Added

- Weather of a town you choose, on the Island, from Open-Meteo. Off until you turn it on. MONO does not ask for your location.
- Updates from inside the application: a check once a day at most, then download and installation when you decide. Every update must carry MONO's signature. Off until you turn it on.
- Island: with many widgets, pages that you swipe sideways with two fingers, instead of one long column. A switch in MONO Control ▸ Island goes back to the column.
- Lyrics: import an LRC or TXT file for the song that is playing. It stays on your Mac. With an LRC file the words follow the music, and a click on a line goes there. A file that is early or late can be shifted, for that song alone.
- MONO Control ▸ About ▸ Report a Problem: opens the public form in your browser, with the versions and the kind of processor filled in.
- MONO Control ▸ Connections: for each connected feature, what is sent, to whom, and a switch; "Turn Everything Off"; the last exchanges.

### Changed

- MONO can now use the network, only for the features you turn on. Earlier versions made no connection.
- [Sparkle](https://sparkle-project.org) 2.11.1 is the first third-party component.
- The Island at rest shows one small mark for what is under way (charging, music, a timer, an event, the Shelf) instead of the time and percentages. It is much narrower, and never goes beside the camera unless the menus are known to leave room. For that, it reads their position if you already granted Accessibility for Windows; it never asks.

### Fixed

- Moving the pointer over the open Island costs at least five times less processor time for each control, and turning a page four times less.
- Closing a widget's detail no longer holds the Island for an instant.
- Opening the lyrics keeps the player on its page. It used to move to another one and leave a hole.
- Without lyrics, MONO says that Music does not pass them on, instead of saying that there are none. Music gives other applications the text stored with a song, not the words Apple Music streams.
- The menu bar panel could open with its top above the display. It now opens whole, and scrolls on a display too short for it.

## [0.4.0] - 2026-12-23

### Added

- Monitor: processor, memory, network, storage and battery, in a panel and in the menu bar.
- Shelf: a temporary place for files, by reference. Removing an item never deletes the original.
- Creative: colour picker and palettes, screen captures, text read in images.
- Island: a behaviour for each kind of display; the lyrics Music holds; a focus timer, a companion and five small widgets, off at first.
- A universal build for Apple Silicon and Intel.

### Changed

- The Island and its widgets have a more colourful design.
- The Island opens faster (median 30 ms against 39 ms for 0.3.0, on the same Mac).

### Fixed

- The Island did not notice full-screen applications on macOS 26.
- The layout picker of Windows could open one point wide.
- A music player that did not answer blocked every later command.

## [0.3.0] - 2026-12-23

### Added

- Command: a keyboard palette for applications, files, MONO's commands and calculations.
- Windows: halves, thirds, quarters, centre, maximise, other display, restore and undo; a layout picker; work profiles.
- One-time codes copied to the clipboard are removed after five minutes.

### Changed

- The open Island uses much less processor time.

### Fixed

- Escape reaches the application in front while the Island is merely open.
- The welcome tour resumes where it stopped.
- A copied file whose name holds a line break is no longer split in two.

### Security

- More kinds of secrets are kept out of the clipboard history.
- A `mono://` address can no longer raise a panel that takes the keyboard.

## [0.2.0] - 2026-12-23

### Added

- Clipboard: local history with search, favourites, previews, privacy rules and limits. Off at first.
- Island: pinned state, five display modes, choice of the screen, calendar, music (Music and Spotify) and clipboard widgets.

### Changed

- New design system for every surface.

## [0.1.0] - 2026-12-22

### Added

- The application: menu bar icon, quick panel, MONO Control, welcome tour, global shortcuts, English and French.
- The Island, with battery, time and system figures.

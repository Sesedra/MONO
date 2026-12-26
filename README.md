# MONO Suite

**Less apps. More possibilities.**

MONO Suite, MONO for short, is a menu bar application for the Mac. It gathers small tools that people usually install one by one: a panel around the notch, a clipboard history, a launcher, window placement, a system monitor, a shelf for files, colours and screenshots. You turn on what you want; what is off does not run.

It is an independent, free and open source project, created by **Sedra Rabe** in Madagascar. It is written in Swift with SwiftUI and AppKit. No web view, no account, no telemetry, no advertising, no subscription.

> **Status: public beta (0.5.0-beta.2).** It is not a stable version. It has been tried by hand on one Mac and is tested automatically; several things have not been checked by enough people on enough machines: see [KNOWN_ISSUES.md](KNOWN_ISSUES.md).

<!-- IMAGE-SLOT: the Island open on a real Mac. A real capture only. Leave this comment until one exists. -->

## The seven modules

| Module | What it does | At first |
| --- | --- | --- |
| **Island** | Battery, music, next event, system figures and small widgets, around the notch or as a tab at the top of any screen. With many of them, pages you swipe. Weather of a town you type, if you turn it on. Lyrics from your own LRC or TXT files, with the timing adjusted for each song | On |
| **Command** | A keyboard palette (⌃⇧Space): open applications, find files by name, run MONO's commands, calculate | On |
| **Clipboard** | A searchable history of what you copy, with rules that leave out passwords and an expiry for one-time codes. It never pastes for you | Off |
| **Windows** | Halves, thirds, quarters, other display, undo, a layout picker, and work profiles that place several applications at once | Off |
| **Monitor** | Processor, memory, network, storage and battery, in a panel or in the menu bar | Off |
| **Shelf** | A temporary place for files between two windows. Removing an item never deletes your file | Off |
| **Creative** | Pick a colour and keep palettes, capture an area, a window or the screen, read the text of an image, all on your Mac | Off |

<!-- IMAGE-SLOT: one real capture per module. -->

The interface is in English and French.

## Requirements

- macOS 14 (Sonoma) or later. A Mac that cannot run macOS 14 cannot run MONO.
- Apple Silicon or Intel. **On Intel it has only been started by automatic tests; nobody has used it by hand.**

## Install

MONO is made without a budget. **It is not notarised by Apple**: that takes a paid membership, so Apple has not checked this application, and macOS says so the first time you open it. Nothing here asks you to turn a protection off.

1. Download `MONO-<version>.dmg` from the [Releases](https://github.com/Sesedra/MONO/releases) page. (No version there yet? The first beta is not out: [build MONO from source](#build-from-source).)
2. Open the disk image, drag MONO into Applications, then eject the image. Open the copy in Applications: one opened from the image cannot update itself.
3. macOS answers that it cannot verify MONO. That is expected. Click **Done**, not "Move to Trash". (The words change a little with the version of macOS.)
4. Open System Settings ▸ Privacy & Security, scroll down to Security, and click **Open Anyway** beside MONO, then confirm with your password. The button stays about an hour. ([Apple's own page](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac))

It is asked once for each copy you download. A Mac managed by a company or a school may refuse: do not insist.

If macOS says that MONO **is damaged**, stop: that is another message. The file is not whole or not ours. Throw it away, and do not look for a way around the message. If the download was cut, download it again from the Releases page and compare its SHA-256 as below. If it is the right file and macOS still says so, [tell us](https://github.com/Sesedra/MONO/issues/new/choose).

**Check what you downloaded**, before step 3 if you like. The answer must be the line for that file in `SHA256SUMS`, on the release page:

```sh
shasum -a 256 ~/Downloads/MONO-*.dmg
```

This says that the file arrived whole, the same as on the page. MONO's own signature is another matter: [SECURITY.md](SECURITY.md#is-my-copy-genuine).

**With Homebrew**: once the tap is public, the command is on [mono.sedra.studio](https://mono.sedra.studio/#get). Steps 3 and 4 stay the same.

**If you would rather trust only what you can read**, [build it from source](#build-from-source): a copy built on your Mac opens without any of this.

## Open it for the first time

A short tour shows the Island, lets you choose the modules and says what MONO keeps. After that:

- the icon in the menu bar opens the quick panel, and from there **MONO Control**, where every setting is;
- ⌃⇧Space opens the Command palette;
- the Island opens under the pointer, at the notch or at the top edge of the screen.

## Updates

**From inside MONO**: MONO Control ▸ Updates. Turn on "Look for new versions", then press "Check Now". Nothing is downloaded, then nothing is installed, until you press the button. An update is accepted only if it carries MONO's own signature, which is separate from GitHub. This needs the list of versions on MONO's site: while it is not published, MONO says that the list could not be read, and you update by hand. How it works: [docs/secure-updates.md](docs/secure-updates.md).

When an update does not go through, the version you have stays in place and works:

- **The download stopped**: nothing was installed. Try again.
- **"This file is not the one that was signed"**: MONO threw it away. Try again once. If it happens twice, stay on your version and [report it](https://github.com/Sesedra/MONO/issues/new/choose); do not install that file by hand.
- **"MONO cannot replace itself here"**: it runs from the disk image or from a folder it may not write to. Copy it to Applications and open that copy.

**By hand**: quit MONO, download the new disk image from the Releases page, drag MONO into Applications and choose Replace. Your settings and your history stay, since they are not inside the application. macOS asks its question again, as for a first download.

## Permissions

macOS asks you, at the moment you first use what needs one. Refuse, and the rest of MONO keeps working. You can withdraw each in System Settings ▸ Privacy & Security.

| Permission | Why | When macOS asks |
| --- | --- | --- |
| Calendars | Show your next event on the Island | When you press "Allow Calendar Access" on that widget |
| Automation (Music, Spotify) | Play, pause, next, position, artwork, and the lyrics stored in Music | When you press "Enable Controls" on the music widget |
| Accessibility | Move and resize windows, in Windows. If you granted it, the Island also reads where the menus are, so as not to hide them | When you first place a window |
| Screen Recording | Take one still image. No video, no sound | When you ask for a capture |

MONO uses no other permission. It does not ask for your location, your contacts or your microphone.

## Privacy in five lines

- MONO makes no network connection until you turn on a feature that needs one (the weather, the updates).
- It collects nothing about you: no telemetry, no crash report, no account.
- Your clipboard history and the lyrics you import stay in a folder of your account. MONO does not encrypt them: turn on FileVault.
- What looks like a password is kept out of the history. It is a net, not a guarantee.
- MONO Control ▸ Privacy erases everything it stored.

The whole of it: [PRIVACY.md](PRIVACY.md).

## Build from source

You need macOS 14 or later and Apple's Command Line Tools with Swift 6 or later (`xcode-select --install`). Full Xcode is not required.

```sh
git clone https://github.com/Sesedra/MONO.git && cd MONO
scripts/bootstrap.sh     # checks what is needed, installs nothing
scripts/run.sh           # builds a debug copy, quits a running MONO, opens the new one
scripts/test.sh          # the test suite
scripts/install.sh       # builds a release copy into /Applications
```

The first build downloads [Sparkle](https://sparkle-project.org), the one third-party dependency. A copy you build yourself uses the same settings and data as an installed MONO. It is signed for your Mac only, so macOS may ask for its permissions again after each build.

## Known limits

The main ones. The whole list, with what to do meanwhile: [KNOWN_ISSUES.md](KNOWN_ISSUES.md).

- This version has been tried by hand on one Mac, a MacBook Pro M1 Pro with a notch, on macOS 26.7. An earlier one (0.3.0) also ran on a MacBook Air M1. macOS 14 and 15, Intel, several displays at once, Spotify and VoiceOver have not been tried by a person.
- Music on the Island works with Music and Spotify only: macOS offers no public way to read other players. Music does not pass on the lyrics that Apple Music streams: import a file for those.
- No temperature, fan or power figure: macOS offers no public way to read them.
- The rules that keep passwords out of the clipboard history are a net, not a guarantee.
- Window placement, dragging files and screen captures depend on macOS permissions and on the other applications. If one behaves differently on your Mac, please [report it](#ask-or-report-a-problem).

## Ask, or report a problem

In MONO: MONO Control ▸ About ▸ **Report a Problem**. Your browser opens the [form](https://github.com/Sesedra/MONO/issues/new/choose) with the versions and the kind of processor filled in; you read it, complete it and send it. It takes a GitHub account, and the page is public. A security problem goes through [SECURITY.md](SECURITY.md) instead.

The easiest way to help is to say what you saw on your Mac: the form "It works (or not) on my Mac" takes two minutes.

## Documentation

[Architecture](docs/architecture.md) · [Security](docs/security.md) · [Network](docs/network.md) · [Testing](docs/testing.md) · [Performance](docs/performance.md) · [Design system](docs/design-system.md) · [Motion](docs/motion.md) · [Distribution](docs/distribution.md)

Modules: [Island](docs/island.md) · [Clipboard](docs/clipboard.md) · [Command](docs/command.md) · [Windows](docs/windows.md) · [Monitor](docs/monitor.md) · [Shelf](docs/shelf.md) · [Creative](docs/creative.md) · [Music and calendar](docs/integrations.md)

Changes: [CHANGELOG.md](CHANGELOG.md). To take part: [CONTRIBUTING.md](CONTRIBUTING.md). A security problem: [SECURITY.md](SECURITY.md).

## Remove MONO

If MONO opens at login, turn that off in MONO Control ▸ General. Quit it, then delete `MONO.app`. To keep nothing, delete also `~/Library/Application Support/MONO` (your clipboard history and the Shelf's own files), `~/Library/Caches/studio.sedra.mono`, `~/Library/HTTPStorages/studio.sedra.mono` and `~/Library/Preferences/studio.sedra.mono.plist` (with `app.mono.MONO.plist` beside it, if you used a version before 0.5). If you gave it permissions, macOS keeps their entries in System Settings ▸ Privacy & Security until you remove them.

Installed with Homebrew: `brew uninstall --cask mono-suite`, with `--zap` to remove the data too.

## Licence

MONO is free software under the GNU General Public License, version 3 or (at your option) any later version: [LICENSE](LICENSE). Third-party components: [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

MONO is not affiliated with the Mono project (.NET), nor with Apple, Spotify or any product named here. Names belong to their owners.

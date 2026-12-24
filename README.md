# MONO

**Less apps. More possibilities.**

MONO is a menu bar application for the Mac. It gathers small tools that people usually install one by one: a panel around the notch, a clipboard history, a launcher, window placement, a system monitor, a shelf for files, colours and screenshots. You turn on what you want; what is off does not run.

It is written in Swift with SwiftUI and AppKit. No web view, no account, no telemetry, no advertising, no subscription.

> **Status: public beta (0.5.0-beta.1).** It works on its developer's Macs and is tested automatically. Several things have not been checked by enough people on enough machines: see [Known limits](#known-limits).

<!-- IMAGE-SLOT: the Island open on a real Mac. A real capture only. Leave this comment until one exists. -->

## The seven modules

| Module | What it does | At first |
| --- | --- | --- |
| **Island** | Battery, music, next event, system figures and small widgets, around the notch or as a tab at the top of any screen | On |
| **Command** | A keyboard palette: open applications, find files by name, run MONO's commands, calculate | On |
| **Clipboard** | A searchable history of what you copy, with rules that leave out passwords and an expiry for one-time codes. It never pastes for you | Off |
| **Windows** | Halves, thirds, quarters, other display, undo, and layouts for several applications | Off |
| **Monitor** | Processor, memory, network, storage and battery, in a panel or in the menu bar | Off |
| **Shelf** | A temporary place for files between two windows. Removing an item never deletes your file | Off |
| **Creative** | Pick a colour, capture the screen, read the text of an image, all on your Mac | Off |

<!-- IMAGE-SLOT: one real capture per module. -->

The interface is in English and French.

## Requirements

- macOS 14 (Sonoma) or later. A Mac that cannot run macOS 14 cannot run MONO.
- Apple Silicon or Intel. **The Intel half is built and has not been run on an Intel Mac.**

## Install

MONO is made without a budget. **It is not notarised by Apple**: that takes a paid membership, so Apple has not checked this application, and macOS says so the first time you open it. Nothing here asks you to turn a protection off.

<!-- RELEASE-PLACEHOLDER: remove the next paragraph on the day of the first release. -->

**Nothing to download yet.** The first beta is being tried. Until it is on the Releases page, [build MONO from source](#build-from-source). This is how the installation will go:

1. Download `MONO-<version>.dmg` from the [Releases](https://github.com/Sesedra/MONO/releases) page, open it and drag MONO into Applications.
2. Open MONO. macOS answers that it cannot verify it. Click **Done**, not "Move to Trash".
3. Open System Settings ▸ Privacy & Security, scroll down to Security, and click **Open Anyway** beside MONO, then confirm with your password. The button stays about an hour. ([Apple's own page](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac))

It is asked once. A Mac managed by a company or a school may refuse: do not insist.

If macOS says that MONO **is damaged**, stop: that is another message. The file is not whole or not ours. Throw it away and [tell us](https://github.com/Sesedra/MONO/issues).

**Check what you downloaded**, before step 2 if you like:

```sh
shasum -a 256 ~/Downloads/MONO-*.dmg                       # compare with SHA256SUMS on the release page
gh attestation verify ~/Downloads/MONO-*.dmg --repo Sesedra/MONO   # built by this repository, from which commit
```

**With Homebrew** (from the first release): `brew install --cask sesedra/tap/mono-suite`. Steps 2 and 3 are the same.

**If you would rather trust only what you can read**, [build it from source](#build-from-source): a copy built on your Mac opens without any of this.

## Updates

MONO can check for a new version, download it and install it when you press the button. The check is off until you turn it on. An update is accepted only if it carries MONO's own signature, which is separate from GitHub. How it works: [docs/secure-updates.md](docs/secure-updates.md).

## Privacy in five lines

- MONO makes no network connection until you turn on a feature that needs one (the weather, the updates).
- It collects nothing about you: no telemetry, no crash report, no account.
- Your clipboard history stays in a folder of your account. MONO does not encrypt it: turn on FileVault.
- It asks for a macOS permission only when you use the feature that needs it, and works without.
- MONO Control ▸ Privacy erases everything it stored.

The whole of it: [PRIVACY.md](PRIVACY.md).

## Build from source

You need the Xcode Command Line Tools with Swift 6 or later. Full Xcode is not required.

```sh
scripts/bootstrap.sh     # checks what is needed, installs nothing
scripts/run.sh           # builds and launches a debug copy
scripts/test.sh          # the test suite
scripts/install.sh       # builds a release copy into /Applications
```

The first build downloads [Sparkle](https://sparkle-project.org), the one third-party dependency. A copy you build yourself is signed for your Mac only, so macOS may ask for its permissions again after each build.

## Known limits

- Tested on two Macs, both Apple Silicon: a MacBook Air M1 without a notch and a MacBook Pro M1 Pro with one, on macOS 26 and 27. macOS 14 and 15, Intel, and several displays at once have not been verified on real machines.
- Music on the Island works with Music and Spotify only: macOS offers no public way to read other players.
- No temperature, fan or power figure: macOS offers no public way to read them.
- The rules that keep passwords out of the clipboard history are a net, not a guarantee.
- Window placement, dragging files and screen captures depend on macOS permissions and on the other applications. If one behaves differently on your Mac, please [report it](https://github.com/Sesedra/MONO/issues).

## Documentation

[Architecture](docs/architecture.md) · [Security](docs/security.md) · [Network](docs/network.md) · [Testing](docs/testing.md) · [Performance](docs/performance.md) · [Design system](docs/design-system.md) · [Motion](docs/motion.md) · [Distribution](docs/distribution.md)

Modules: [Island](docs/island.md) · [Clipboard](docs/clipboard.md) · [Command](docs/command.md) · [Windows](docs/windows.md) · [Monitor](docs/monitor.md) · [Shelf](docs/shelf.md) · [Creative](docs/creative.md) · [Music and calendar](docs/integrations.md)

Changes: [CHANGELOG.md](CHANGELOG.md). To take part: [CONTRIBUTING.md](CONTRIBUTING.md). A security problem: [SECURITY.md](SECURITY.md).

## Remove MONO

Quit it, then delete `MONO.app`, `~/Library/Application Support/MONO`, `~/Library/Caches/studio.sedra.mono` and `~/Library/Preferences/studio.sedra.mono.plist` (with `app.mono.MONO.plist` beside it, if you used a version before 0.5). If you gave it permissions, macOS keeps their entries in System Settings ▸ Privacy & Security until you remove them.

## Licence

MONO is free software under the GNU General Public License, version 3 or (at your option) any later version: [LICENSE](LICENSE). Third-party components: [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

MONO is not affiliated with the Mono project (.NET), nor with Apple, Spotify or any product named here. Names belong to their owners.

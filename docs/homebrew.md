# Homebrew

MONO Suite (the application is named MONO) will have its own tap, a small public repository that Homebrew reads. It is prepared in [`packaging/homebrew-tap`](../packaging/homebrew-tap) and not published. Facts below were read in the documentation and the source of Homebrew 7.0.22 on 2026-12-24.

## For users (once published)

```sh
brew install --cask sesedra/tap/mono-suite     # install
brew upgrade --cask mono-suite                 # update, if MONO has not done it itself
brew uninstall --cask mono-suite               # remove MONO, keep your data
brew uninstall --cask --zap mono-suite         # remove MONO and move its data to the Trash
```

Write the long name the first time. Since version 6, Homebrew loads nothing from an unofficial tap without your agreement, and the long name gives it for this one application only. There is no reason to trust the whole tap.

macOS checks MONO at its first opening exactly as if you had downloaded it: Homebrew marks what it installs as coming from the Internet.

**Which one updates MONO?** Either, never both at once. MONO updates itself if you allowed it to look for updates. Homebrew looks at the version really installed: if MONO is already up to date, `brew upgrade` leaves it alone and only corrects its own record. It never puts an older version back. If you prefer Homebrew alone, leave the updates off in MONO's settings.

During an upgrade or a removal, Homebrew asks MONO to quit, and opens it again after an upgrade. Two questions from macOS are normal: letting your terminal control MONO or System Events (to quit it, to remove it from the login items), and letting it modify applications.

If MONO was first installed from the disk image, quit it, move `MONO.app` to the Trash and install with Homebrew. Your data stays.

## Token: `mono-suite`

- It is the public name, MONO Suite, written as Homebrew writes tokens. The application itself is `MONO.app`.
- `mono` is taken by a formula (the .NET runtime) and `mono-mdk` by its cask. A short name that means two things would install the wrong one.
- `mono-suite` was free as a formula and as a cask on 2026-12-24.

## Living with Sparkle

`auto_updates true` tells Homebrew that the application replaces itself. In this version it no longer means "skipped by `brew upgrade`": Homebrew compares the version inside the installed application with the cask, upgrades when the application is older, does nothing otherwise. `--greedy` is not needed.

The version of the cask is `0.5.0-beta.1,500`, the version and the build number, so that both are compared.

**The one way to have two installers at once**, and how it is closed. When Sparkle has prepared an update, its `Autoupdate` program waits for MONO to quit and then replaces it, even if the user never pressed the button. Homebrew also starts by quitting MONO. The two would write to the same place. So the cask stops `Autoupdate` for this application *before* quitting it (`uninstall_preflight_steps`, which Homebrew runs first). The prepared update is dropped, Homebrew installs its own; if that one is older than the dropped one, MONO offers it again.

`livecheck` is absent: it serves to discover new versions, and here the release script writes them. It can be added with the `:sparkle` strategy when the feed has a public address.

## What `zap` removes

| | |
| --- | --- |
| `~/Library/Application Support/MONO` | Clipboard history, shelf, captures, favourites |
| `~/Library/Preferences/studio.sedra.mono.plist` | Preferences |
| `~/Library/Caches/studio.sedra.mono` | Answers from the network, downloaded updates |
| `~/Library/HTTPStorages/studio.sedra.mono` | Kept by macOS for applications that connect |

Files you saved elsewhere are yours and stay. The permissions given in System Settings stay listed there until you remove them.

## What was tested

`scripts/release/brew-rehearsal.sh <MONO.app>` runs the real Homebrew on this cask, with another token, name and identifier, a local file and a temporary folder instead of `/Applications`, then puts Homebrew back. On 2026-12-24, with Homebrew 7.0.22, all of it passed:

- installation from the tap by its long name, copy quarantined, signature intact;
- `brew upgrade` from beta.1 to beta.2, stopping a stand-in for Sparkle's waiting installer;
- an application that updated itself past the cask: no older version put back, even when the cask is named; the record follows when the cask catches up;
- from a beta to 0.5.0;
- removal, with the data kept.

Not tested, because each asks for a permission or needs a published file: quitting MONO while it runs, removing the login item, a download from GitHub, a real Sparkle update followed by `brew upgrade`, and what `zap` moves to the Trash.

## Publishing the tap (owner)

1. Release first: the cask points to the disk image of a public release.
2. `scripts/release/cask.sh dist/release/<version>-<build>` writes the version and the checksum. It refuses a rehearsal.
3. Create a public repository named `homebrew-tap` and copy the contents of `packaging/homebrew-tap` into it.
4. *Check:* `brew audit --cask --online sesedra/tap/mono-suite`, then an installation on the second Mac.

Every release repeats steps 2 and 4. The official Homebrew repository is another matter: it has its own acceptance rules, and nothing here submits to it.

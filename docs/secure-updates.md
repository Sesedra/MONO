# Updating MONO safely

MONO updates itself with [Sparkle](https://sparkle-project.org) 2.11.1, through its own interface and only after the user agreed. This page says what is built, what it protects against, how the key is kept, and what has not been proven.

## What the user decides

1. **To be told.** The switch "Updates" is off at first. While it is off Sparkle is not started and nothing connects.
2. **To download.** A check says that a version exists. It downloads nothing.
3. **To install.** A verified update waits. MONO closes and opens again only when the button is pressed.

MONO decides when to look: at launch, on wake and when MONO Control opens, once a day at most, plus the button. Sparkle's own schedule, its windows, its web view, its silent installation and its system profile are not used. A skipped version is not mentioned again unless the user asks for a check.

Quitting MONO while an update waits gives the update up. Left to itself Sparkle would install it at that moment.

## When an update does not go through

The version in place is replaced only at the very end, by a file already verified. Until then it stays and works.

| MONO says | What happened | What to do |
| --- | --- | --- |
| No connection; Low Data Mode is on | Nothing was asked | Try again on another connection |
| The list of versions could not be read | It did not arrive whole, or is not signed by us. Ignored | Try again later, or look at the Releases page |
| The download stopped | The part received was thrown away | Try again, or download by hand |
| This file is not the one that was signed | Thrown away, never opened | Try again once. If it happens twice, stay on this version and report it. Do not install that file by hand |
| Not enough free space | Nothing was downloaded | Free some space |
| MONO cannot replace itself here | It runs from the disk image, or from a folder this account may not write to | Copy MONO to Applications and open that copy. If the account is not an administrator, ask for one |
| The installation did not finish | The previous version is still there | Open MONO again, then try again, or download by hand |

**By hand** means: quit MONO, download the disk image from the Releases page, drag MONO into Applications, choose Replace. Settings and history are outside the application and stay. macOS then asks the question of a first opening again, since this copy comes from a browser. The answer is the same: Open Anyway, in System Settings. No protection is turned off.

## How it is made

| Part | Role |
| --- | --- |
| `UpdateContract.swift` | What the interface sees: `UpdateServing`, `UpdatePhase`, `UpdateProblem` |
| `SparkleUpdater` | Decides: agreement, pace, channel, what to announce, what each press does |
| `SparkleEngine` | The only file that drives Sparkle: its user driver and its delegate |
| `UpdateConfiguration` | Reads the key and the addresses from Info.plist |
| `UpdateSite` | Says before a download whether MONO can be replaced where it is, and whether there is room |

One module imports Sparkle, and `SourceRulesQATests` checks it.

**One list, two channels.** The list of versions (appcast) is one file. An entry marked `beta` is seen only by copies on the beta channel. A test version starts on the beta channel, a final version on the stable one, and the user can change it.

**Addresses.** The list is at `https://mono.sedra.studio/appcast.xml`. It answers 404 until the owner signs and publishes the first list, which can come after the first release. MONO then says "The list of versions could not be read" to whoever turned the check on, and offers the Releases page. Nothing else happens. The files are under `https://github.com/Sesedra/MONO/releases/download/`; GitHub hands the download over to its own file servers. Both are in `MonoProject` and in `Resources/Info.plist`, and a test compares them.

## What is locked

| Setting in Info.plist | Effect |
| --- | --- |
| `SUPublicEDKey` | The public key. Without a valid one, updates are unavailable and MONO says so |
| `SURequireSignedFeed` | The list itself is signed. An altered or unsigned list is refused whole, notes included |
| `SURequireFeedBundleIdentifier` | The list must name MONO's identifier: a list signed for another product is refused |
| `SUVerifyUpdateBeforeExtraction` | The file is verified before it is opened |
| `SUSignedFeedFailureExpirationInterval` = 0 | No fallback. By default Sparkle tolerates a badly signed list after 20 days |
| `SUAllowsKeyRotationBeforeExtraction` = no | The key cannot be replaced by an update. See "If the key is lost" |
| `SUAllowsPackageUpdates` = no | No installer package, so nothing runs as an administrator |
| `SUEnableAutomaticChecks`, `SUAllowsAutomaticUpdates`, `SUAutomaticallyUpdate`, `SUEnableSystemProfiling`, `SUEnableJavaScript` = no | Nothing by itself, nothing about the Mac |

These settings are covered by the code signature. Where Sparkle would let a preference override one of them, the engine answers instead.

MONO adds its own checks: the file must come from the declared address; the build and the version must both go up; the notes are text inside the signed list, and HTML is not shown.

## What it withstands

| Threat | Answer |
| --- | --- |
| The file is changed on the way or on the server | EdDSA signature of the file, verified before it is opened |
| The list is changed, or replaced by an older text | EdDSA signature of the list; never an older or equal build |
| The site or the GitHub account is taken over | The key is on neither of them |
| A real update is hidden | Not prevented: an old signed list served again says nothing new. The date of the last check is shown, and a failure is never shown as "up to date" |
| The signing key leaks | **Not withstood by the application alone.** See below |

An earlier version of this page said that a new version must carry the same Developer ID team as the installed one. **Sparkle does not check that** once the EdDSA signature is right: it only checks that the new application's own code signature is intact. The EdDSA key is therefore the one secret that matters. Sparkle also removes the quarantine mark of the version it installs, after verifying it, so Gatekeeper does not examine it as a first download.

## The key

The private key signs the list and every file. It is made once, by the owner, on their own Mac. That was done on 2026-12-24: the public half is `packaging/sparkle-public-key.txt`. The commands, for the record or for a new key:

```sh
swift package resolve
TOOLS=.build/artifacts/sparkle/Sparkle/bin
$TOOLS/generate_keys                 # makes the key in the login keychain, prints the public half
$TOOLS/generate_keys -x mono-update-key.txt    # the private key, in a file, for the backup
```

1. Put the public half, one line, in `packaging/sparkle-public-key.txt` and commit it. It is not a secret.
2. Copy `mono-update-key.txt` to two offline places (for example an encrypted USB key and a password manager), then delete it from the Mac.
3. Check a backup: on another account or Mac, `generate_keys -f <file>` then `generate_keys -p` must print the same public key.

The private key is never in the repository, in GitHub Actions, on the site's host or in a message. Whoever holds it can install any program on the Mac of every user of MONO.

`scripts/build.sh` takes the public key from that file or from `MONO_UPDATE_PUBLIC_KEY`. A build signed with a Developer ID, or made with `MONO_REQUIRE_UPDATE_KEY=1`, fails without it. A local build goes on, warns, and says in MONO Control that it cannot update itself.

### If the key leaks

An attacker also needs to publish a list at MONO's address, or to stand in for it. So:

1. Close the way first: take the list down and secure the site's host and the GitHub account.
2. Make a new key pair, and publish a version that holds the new public key.
3. Copies already installed trust the old key and cannot be moved safely to the new one. Do not send them an update signed with the leaked key, since users could not tell it from the attacker's. Ask them, on the site and in the release, to download the new version by hand. Preferences and data stay.
4. Say publicly what happened and since when.

### If the key is lost

Nobody is in danger, and nobody can be updated. Restore a backup. Without one: a new key, a new version, and every user installs it once by hand.

Sparkle can also accept a new EdDSA key when the update is a disk image (not a zip) notarised with the same Developer ID. MONO turns this off, because it would make the Developer ID enough on its own to replace the key. **The owner may decide otherwise** once a Developer ID exists: allowing it changes two lines of Info.plist and the kind of archive, and saves the users a manual installation if the key is lost.

## Publishing a version

1. Raise `VERSION` and `BUILD_NUMBER`. The build must be above every published one.
2. Run `scripts/release/release.sh` ([distribution.md](distribution.md)). The zip is the file Sparkle installs. From here on it must not change by one byte.
3. Add it to the list, starting from the published one:

   ```sh
   scripts/release/appcast.sh --archive dist/release/<version>-<build>/MONO-<version>.zip \
       --notes packaging/update-notes.md --channel beta --feed site/public/appcast.xml
   ```

   `packaging/update-notes.md` is the text MONO shows: short, no HTML. macOS asks whether `sign_update` may use the key; that question is for the owner.

   The script opens the archive and reads the application in it: identifier, version, build, macOS 14.0, code signature. It refuses a build or a version that does not go up, and a test version on the stable channel. It then signs the file and the list, and verifies both with the public key found in the application, without Sparkle's tools. It publishes nothing.
4. Publish the file on GitHub first, download it and compare its SHA-256. Publish the list last: that is the moment users see the version.

To take a version back, publish a list without it. Copies that already installed it need a higher build.

## Proven, and not proven

`scripts/dev/update-e2e.sh` makes three versions with their own identifier, a server on 127.0.0.1 and keys for one run, and lets the real application and the real Sparkle work. Run on 2026-12-24, macOS 26.7, Apple silicon, Debug build, zip archive as the release makes it: every check passed. Run again the same day after the Smart Idle work: ad hoc to ad hoc 40 of 40, our certificate to the same 41 of 41, ad hoc to a certificate 40 of 40, one certificate to another 40 of 40.

| Seen | Result |
| --- | --- |
| Without agreement | The server saw no request |
| Server absent; list altered, unsigned, signed for another product, or naming a file elsewhere | Refused, and said |
| Older version in the list | Not offered |
| File with one bit changed; file signed with another key | Refused as "not the one that was signed"; version A intact |
| Download cut halfway | Said; the next try succeeds |
| Folder that cannot be written to | Said before downloading |
| Quitting while an update waits | Nothing installed, no installer left |
| Cancel and withdrawal during a download | Stopped; after a withdrawal nothing is left in the preferences |
| No list at the address (404) | Said; nothing installed |
| File without a signature, in a list that is signed | Refused as "not the one that was signed" |
| Install | B replaces A, is identical to the file that was signed, and opens by itself; A's preferences are intact, the agreement included |

**From one real version to the next, 2026-12-26** (macOS 26.7.5, Apple silicon, Release builds, hardened runtime, one throwaway certificate): `update-e2e.sh --pair`, with A built from the commit of 0.5.0-beta.1 (build 500) and B from 0.5.0-beta.2 (build 501). 53 checks of 53. The test copy had an invented history of 60 items, a Shelf and lyrics: every row, every file and every preference was the same after the update. Then the way back: A put by hand over B opened the same data, with a preference changed under B, and was offered B again.

The same day the trial copy, signed with MONO's real certificate, was asked to check over the Internet from a Mac in Low Data Mode: it said so and sent nothing. The update over the Internet was therefore not seen.

Not proven:

- **Signatures of the community edition: proven** (`MONO_E2E_FROM`, `MONO_E2E_TO`). From our own certificate to the same one: macOS takes B for the same application, so permissions are kept. From ad hoc to a certificate, and from one certificate to another (the day of a Developer ID): the update works, and macOS sees a new application, so it asks for the permissions once. Whether a permission really survives was not seen: it takes a person to grant one.
- **Anything of Apple's.** There is no Developer ID: a notarised update and Gatekeeper on a second Mac remain to be tried. The hardened runtime loads Sparkle with the exception of the community edition (library validation off), as the copies with a certificate show.
- The real addresses: no version is published, so neither the list nor a file is there yet.
- A full disk, in the application: unit tests only.
- Another user's MONO in `/Applications`, and a Mac with an Intel processor.
- The pressing of the buttons by a person: the script presses them with `mono://diagnostics/update`, which only a copy launched with `-mono.automation.trusted YES` obeys.

## Limits

- Sparkle reads the list with its own connection, which cannot be told to respect Low Data Mode. MONO asks macOS about the connection just before and does not start; a change in the following instant is not caught. The download itself carries the restriction.
- While a file is being unpacked nothing can stop it. "Cancel" then takes effect when it is ready, a moment later.
- If MONO crashes or is killed by force while an update waits for the button, Sparkle installs it, without opening it. It is the verified version the user downloaded, but they did not press the last button. MONO cannot prevent this: it is no longer there.

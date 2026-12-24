# Security

What MONO does on the Mac, stated as the code is. What it stores and sends, from the user's point of view, is in [PRIVACY.md](../PRIVACY.md). To report a problem: [SECURITY.md](../SECURITY.md).

"Source test" below means a test that reads every file under `Sources/` and fails when a forbidden call appears (`Tests/MonoAppTests/SourceRulesQATests.swift`). These tests show that the rule holds in this source. They do not prove how macOS behaves.

## What MONO does and does not do

| | |
| --- | --- |
| Network | None until the user turns on a connected feature. MONO's own questions leave through one file; servers, paths and parameters are declared and anything else is refused ([network.md](network.md)). The updater, Sparkle, makes its own connections and only when updates are allowed ([secure-updates.md](secure-updates.md)) |
| Telemetry, accounts, crash reports | None |
| Privileged code | None. No root helper, no daemon, no launch agent, no system extension |
| Private APIs | None (source test). One accessibility attribute without a constant in the SDK, `AXFullScreen`, is read through the public call |
| Scripts | Nothing typed is ever evaluated. The calculator is a hand-written parser. MONO starts one subprocess: the relaunch after erasing its data or changing language, a fixed script |
| Synthetic input | None. No key press or click is ever posted (source test) |
| Sandbox | Not sandboxed: placing other applications' windows cannot work inside it |
| System protections | MONO never asks to weaken Gatekeeper, SIP or the privacy settings |

## Permissions

Each is asked when the user uses the feature that needs it, after an explanation. The rest keeps working if the answer is no.

| Permission | Used by | Asked |
| --- | --- | --- |
| Calendar | The next event on the Island | "Allow Calendar Access" on the tile |
| Automation, for Music or Spotify | Controls, position, artwork, lyrics held by Music | "Enable Controls", one consent per player |
| Accessibility | Windows, in one file: it writes a position and a size, and never reads a title or a content (source test). A second file reads the position of the menu titles for the resting Island, never their names, writes nothing and cannot ask (source test). Clipboard may not use it to paste (source test) | When the user places a window, after MONO's own explanation |
| Screen Recording | Creative only: one still image, on the user's command. The file that captures cannot record video or sound (source test) | When the user asks for a capture |

Global shortcuts need no permission: MONO receives only the combinations it registered. While the user drives the Island from the keyboard, and only then, Escape is registered too.

macOS ties a permission to the signature of the application. A copy built from source is a new application at every build and may be asked again.

## Data at rest

| Data | Where | Protection |
| --- | --- | --- |
| Clipboard history | `~/Library/Application Support/MONO/Clipboard` | Folder and files readable by the account only. **Not encrypted by MONO** |
| Shelf | `~/Library/Application Support/MONO` | Same |
| Preferences | `~/Library/Preferences/studio.sedra.mono.plist` | Standard |
| Weather answers | `~/Library/Caches/studio.sedra.mono/Connected` | Standard. File names are hashes |

FileVault is the only protection of the disk. While the user is logged in, any program running under the same account can read these files, as it can read the clipboard itself. It can also change MONO's preferences.

Deleting an item of the history overwrites its bytes in the database and removes its images. It is not a secure erase: SSD blocks, disk snapshots and backups may keep a copy. Details in [clipboard.md](clipboard.md).

The Shelf keeps references. Only files MONO wrote in its own folder can be deleted, and the check is made on the resolved path ([shelf.md](shelf.md)).

## `mono://` addresses

Any application and any web page can open such an address, so **an address is never the user**. What an action declares about itself decides:

| Address | Effect |
| --- | --- |
| `mono://settings`, `mono://settings/<section>`, `mono://onboarding` | Opens MONO Control or the welcome tour |
| `mono://island/toggle`, `/hide`, `/show` | Obeyed. The Island does not take the keyboard |
| `mono://module/<id>/off`, `mono://action/clipboard.pause` | Obeyed: a page can turn something off |
| `mono://module/<id>/on`, for a module that is off at first | Not obeyed: opens its settings |
| An action that records personal data, deletes, takes the keyboard, or belongs to Windows | Not obeyed: opens the settings |
| `mono://diagnostics/latency` | Writes two durations to the system log |
| `mono://diagnostics/…` (others), `mono://debug/…` | Ignored, unless the copy was started with `-mono.automation.trusted YES`, which an address cannot do. `debug` does not exist in release builds |

No address turns a connection on.

## Logs

MONO writes states, counts, durations and error codes to the system log. Never a search, a window title, a file name or clipboard content.

## Building and distribution

- Scripts need no `sudo` and change no global setting. `scripts/install.sh` replaces the MONO in your Applications folder.
- One third-party component, Sparkle, pinned to an exact version and revision ([THIRD-PARTY-NOTICES.md](../THIRD-PARTY-NOTICES.md)).
- A build made on your Mac is signed for that Mac only. How releases are signed: [distribution.md](distribution.md).

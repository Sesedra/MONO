# Privacy

MONO collects nothing about you. It has no account, no telemetry, no advertising, no crash report, and no server of its own that receives your data. Its author never sees what you do with it.

This page describes version 0.5.0-beta.2. The details are in [docs/security.md](docs/security.md) and [docs/network.md](docs/network.md), and the source is public.

## What leaves your Mac

MONO sends nothing until you turn on a connected feature in MONO Control ▸ Connections. Each is off at first and can be turned off again there.

| Feature | Who receives it | What is sent | When |
| --- | --- | --- | --- |
| Weather | [Open-Meteo](https://open-meteo.com/en/terms) | The town you type and MONO's language; then the position of that town, rounded to about one kilometre. Never your own location: MONO does not ask for it | When you search for a town; then when the Island opens with the weather on it, and every half hour while it stays open |
| Updates | `mono.sedra.studio`, for the list of versions; GitHub and its file servers, for the file | The request itself, with the version of MONO. The file is downloaded only if you ask for it | Once a day at most by itself, when you press the button, and again when you download |

As with any connection, the service sees your IP address. Open-Meteo says it erases its logs after 90 days. The site is hosted by [Vercel](https://vercel.com/legal/privacy-policy), which keeps technical logs like any host. GitHub follows its [privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement).

MONO names itself and its version ("MONO/0.5.0-beta.2") in what it asks. It sends no identifier of you or of your Mac.

If you follow a link from MONO, your browser opens it and the site's own rules apply. One link carries something: **Report a Problem**, in MONO Control ▸ About, opens a form on GitHub whose address holds the version and build of MONO, the version of macOS, and "Apple Silicon" or "Intel". GitHub receives these when the page opens; they become public only if you submit the form. MONO adds nothing else and sends nothing itself.

"Technical details ▸ Copy", beside it, puts a text on your clipboard and nowhere else: versions, sizes and places of your displays, places of MONO's own windows, state of the Island. Read it before you paste it anywhere.

## What stays on your Mac

| What | Where | Until |
| --- | --- | --- |
| Settings, shortcuts, favourites and recently used commands, layouts of windows, saved colours, the town of the weather | MONO's preferences | You erase them |
| Clipboard history, only if you turn Clipboard on: what you copy, the application it came from, the time | `~/Library/Application Support/MONO/Clipboard` | The limits you choose, or until you clear it. Favourites stay |
| Lyrics files you import: their text, and the shift you chose, under a name that does not say the song | `~/Library/Application Support/MONO/Lyrics` | You remove them from the player's tile |
| Shelf: references to your files, and files MONO had to write itself | `~/Library/Application Support/MONO` | You remove them |
| The last answers about the weather | `~/Library/Caches`, in MONO's folder | You turn the weather off, or newer ones replace them |

These files can be read by your account only. **MONO does not encrypt them.** FileVault does, when it is on. Any program running under your account can read them.

Kept in memory only, and forgotten: calendar events, the title of the music, system figures, captures you did not save, the text read in an image, the list of the last connections.

## The clipboard

Clipboard is off until you turn it on. It leaves out what applications mark as confidential, what comes from the password managers it knows, and what looks like a password, a key or a card number. A one-time code is removed after five minutes. These rules are a net, not a guarantee: a password copied from a note looks like any other text. You can pause the recording, exclude an application, or clear the history at any time.

MONO never pastes into another application.

## Permissions

macOS asks you, at the moment you use the feature, and MONO works without.

| Permission | Used for | Not used for |
| --- | --- | --- |
| Calendar | Your next event on the Island | Anything that leaves the Mac |
| Automation (Music, Spotify) | Play, pause, next, position, artwork, lyrics Music holds | Any other application |
| Accessibility | Moving and resizing windows, in Windows. If you granted it, the Island also reads where the menus are, so as not to hide them | Reading titles, menu names or content, typing, pasting |
| Screen Recording | One still image, when you ask for a capture | Video, sound, anything you did not ask for |

## Erasing

MONO Control ▸ Privacy ▸ "Erase all local data" removes the settings, the history, the lyrics you imported, the Shelf's own files and the answers kept. Your original files are not touched. It is not a secure erase: copies may remain in backups, in snapshots of the disk and in blocks the system has not reused.

## Changes

If a feature sends something new or to someone else, MONO asks for your agreement again. Changes to this page are in the history of the repository.

Questions: open an [issue](https://github.com/Sesedra/MONO/issues), without personal information in it.

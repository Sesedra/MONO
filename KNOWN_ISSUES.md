# Known issues

**MONO is a beta. It is not a stable version.** It is not notarised by Apple. One person uses it by hand, on one Mac: a MacBook Pro M1 Pro with a notch, on macOS 26.7. Everywhere else, expect surprises, and keep what matters to you in another place too.

This page lists what we know. For each: what happens, who it concerns, what to do meanwhile. If yours is not here, use MONO Control ▸ About ▸ **Report a Problem**, or [the form](https://github.com/Sesedra/MONO/issues/new/choose).

## Who has tried what

"Automatically" means that a program did it, on a computer nobody was looking at. It finds crashes and wrong results, not what a person would notice.

| | |
| --- | --- |
| **By a person** | One MacBook Pro M1 Pro, its own display, macOS 26.7 |
| **Automatically only** | Macs with an Intel processor, and macOS 15: MONO starts on GitHub's machines. The tests also pass on GitHub's machines with macOS 26, both processors |
| **Never** | macOS 14: MONO is built for it and has never been started on it |

### Not tried by a person yet

| Where | What we know | What helps |
| --- | --- | --- |
| Macs with an Intel processor | MONO starts and its tests pass on GitHub's machines, except one that is skipped there. Nobody has used it by hand; the question asked by "Clear History" has not been seen | Tell us, with the form "It works (or not) on my Mac" |
| macOS 15 | MONO starts on GitHub's machines (15.8, both processors), no more | Same |
| macOS 14 | Never started | Same |
| Several displays, an external display, the lid closed | Simulated only | Choose the display in MONO Control ▸ Island. If the Island goes to the wrong place, attach the technical details to your report |
| Macs without a notch | An earlier version was opened on one of them: the Island was missing and MONO's window opened under the menu bar. Corrected, not confirmed on that Mac | Same |
| Spotify | Never tried with the real application: tested with imitations of its messages | Tell us what works and what does not: title, position, play and pause |
| Lyrics files (LRC, TXT) and their timing | Tested automatically. Nobody has told us yet how well the words follow the voice | Shift them with the small clock, and tell us if that is not enough |
| Sleep and wake, launch at login | Simulated, and one real sleep that nobody watched | Quit MONO and open it again |
| VoiceOver | Labels and announcements are written. Nobody has listened to them | Tell us what you hear |

## Installation and updates

**This version has been installed by hand on one Mac only**, the maintainer's. Downloading it, answering macOS and opening it on a second Mac has not been tried yet. If something stops you, tell us at which step, with the words macOS used.

**Updates from inside MONO are not open yet.** They worked in a rehearsal on one Mac, not yet over the Internet on a second one. Until then MONO answers that the list of versions could not be read: that is expected. Install a new version by hand from the Releases page; your settings and data stay.

**macOS says that it cannot verify MONO.** Everyone who downloads it, once per download. MONO is not notarised, so this is expected: [how to open it](README.md#install). If macOS says that MONO *is damaged*, that is not expected: do not open it.

**MONO opened from the disk image cannot update itself.** The same goes for a folder you may not write to, or an account that is not an administrator. Copy MONO to Applications and open that copy.

**If MONO is killed by force while a downloaded update waits**, the update is installed without the last press of the button. It is the version you downloaded, with its signature checked. If you do not want it, quit MONO normally: the update is then dropped.

## Island

**The small mark at rest often stays under the notch.** Without the Accessibility permission MONO cannot know where the menus end, so it does not go beside the notch. With it (you give it for Windows), the mark goes there when there is room. If an application changes its menus while it stays in front, MONO sees it only when you next switch application.

**Without a notch, the thin line at the top can be over a menu** when an application has menus as far as the middle of the display: resting the pointer there opens the Island. With the Accessibility permission, MONO sees it and takes the line away. Without it, choose *On click* or *On demand* in MONO Control ▸ Island.

**Music: only Music and Spotify appear.** macOS offers no public way to read browsers, Podcasts, TV or other players. Nothing to do.

**Apple Music shows the lyrics of a song, and MONO does not.** Music gives other applications only the text stored with a song, not the words Apple Music streams. Import an LRC or TXT file for that song; it stays on your Mac.

**No lyrics with Spotify.** Spotify gives none to other applications. A file you import works there too.

**If you move inside a song in Spotify itself, the Island and the lyrics can stay at the old place** until you pause, play or change song. Allow the controls of Spotify on the Island (macOS asks for the Automation permission): MONO then reads the position every two seconds while you look at it.

**The memory MONO uses rises very slowly** when the Island is used a great deal: about 4 MB after a thousand long uses, measured by a program over 600 of them. We have not found why yet. Quitting MONO frees it.

**With several displays, full screen is not always noticed** on the display you are not typing on. Choose another display for the Island, or hide it from the menu bar panel.

**One Escape can be taken.** You open the Island with its shortcut, then go on typing in the application in front without clicking: the first Escape closes the Island. Press it again.

**Pin, settings and music controls need the pointer.** The Island cannot be driven entirely from the keyboard.

**"Menu bar only" with the menu bar icon hidden leaves nothing on screen.** Open MONO again from Applications: MONO Control appears, and you can bring the icon back in General.

## Clipboard

**A copy that MONO refuses disappears without a word.** A password, a card number or an excluded application: nothing says why the copy is not in the history. The rules are in MONO Control ▸ Clipboard.

**The rules that recognise secrets are a net, not a guarantee.** A password copied from a note, a page or a terminal can be recorded. The list of excluded password managers has not been checked against each of them. Pause the recording, or add your application to the list.

**An old item can outlive the age you chose.** Old items are removed at the next copy, when you open the history, on wake or at launch, not at the exact hour. Open the history to apply the limit.

**On macOS 15.4 and later, macOS may ask about reading the clipboard**, or refuse. Choose Allow for MONO in System Settings ▸ Privacy & Security ▸ Paste from Other Apps.

**The history is not encrypted by MONO**, and deleting it is not a secure erase. Turn on FileVault.

## Windows

**Some windows do not take the exact size.** Applications with a minimum size, terminals and fixed windows are placed as near as they allow, and MONO says so. An application that resizes slowly can be reported as limited although it ends in the right place.

**Nothing happens, and nothing says why**, when you use a shortcut with no window in front, or with one in full screen or minimised. From the Command palette the reason is shown.

**No Spaces, no snapping by dragging.** MONO cannot move a window to another Space. Stage Manager and the tiling of macOS can move a window after MONO.

## Shortcuts

**MONO's shortcuts take the place of the same ones in your applications**: ⌃⌥ with I, O and V, and more when Windows, Shelf, Monitor or Creative are on. ⌃⌥ with the arrows is also used by other window managers. Change them in MONO Control ▸ Shortcuts.

## Command, Shelf, Monitor

- **File search says "No results"** when Spotlight is off or still indexing. Let Spotlight finish.
- **The calculator refuses numbers written with an apostrophe or by lakh** (`1’234`, `1,00,000`). Type them without separators.
- **Some applications refuse a file dragged from the Shelf.** MONO only offers a copy, so that your original never moves. Drag to a folder first.
- **Free space differs from the Finder.** MONO does not count what macOS could purge.
- **No temperature, fan or power figure.** macOS offers no public way to read them.

---

A security problem is not reported here: see [SECURITY.md](SECURITY.md).

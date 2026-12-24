# Testing

```sh
scripts/test.sh                 # everything
scripts/test.sh --filter Shelf  # one area
```

Use the script and not a bare `swift test`: it passes the plugin path that Swift Testing needs with the Command Line Tools.

## Three kinds of evidence

MONO's documents use these words, and never one for another.

- **Simulated**: an automated test against a stand-in (a fake pasteboard, a fake window system). It shows that MONO asks for the right thing, not that macOS does it.
- **Real**: something that ran in a separate copy of the application and was observed through its log, its windows or the kernel's accounting.
- **Needs a person**: what must be seen, heard, pressed or allowed.

Some tests read the source itself and fail when a forbidden call appears: a key press posted, a connection opened outside its one file, a private symbol. Change such a list only on purpose, and say why.

## Trying a copy without touching yours

- `scripts/demo.sh` guides a tour on a demo copy, with its own settings and a temporary clipboard folder. `--check` runs the checks that need nobody.
- `scripts/dev/bench.sh` builds a measurement copy, and `scripts/dev/panels.sh` opens each panel and checks its size. They take the keyboard for a moment.
- `swift run MonoSnapshots <folder> [filter]` draws the views to images, without opening a window. Materials and shadows are not drawn, and all the data in them is invented.

## What only a person can check

Tell us what you see, on which Mac and which macOS, with the "It works (or not) on my Mac" form.

1. **Island**: hover, click, Escape; on a notch, on an external display, with the lid closed, over a full-screen application.
2. **Command**: open the palette over another application, type, Return. The keyboard goes back to that application.
3. **Clipboard**: turn it on, copy a text, an image and a file, find them again. Copy from a password manager: nothing must appear.
4. **Windows**: allow Accessibility, place a window on the left half, undo. Try an application with a minimum size.
5. **Shelf**: drop a file from Finder, drag it to a mail, remove it. The original must still be there.
6. **Creative**: allow Screen Recording, capture an area, read its text, pick a colour.
7. **Weather and connections**: choose a town, turn the connection off and on again, turn the weather off.
8. **Sleep and wake, launch at login, a charger plugged in.**
9. **VoiceOver** on each panel, Reduce Motion, Reduce Transparency, both appearances.

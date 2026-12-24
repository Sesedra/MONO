# Compatibility

What was really run, what was only simulated, and what nobody has tried. A green suite of tests is a simulation, not a trial. State of 2026-12-24, version 0.5.0-beta.1 in preparation.

**MONO needs macOS 14 or later.** Macs that cannot run macOS 14 cannot run MONO: "all MacBooks" is not a promise it makes.

| Configuration | State | Evidence |
| --- | --- | --- |
| MacBook Pro M1 Pro, notch, macOS 26.7 | **Run** | Built, launched, measured by script; then every module used by hand by the owner on 2026-12-24 (0.5.0-beta.1). VoiceOver not tried |
| MacBook Air M1, no notch, macOS 27.2 | **Run up to 0.3.0** | Never with 0.4.0 or later |
| Other Macs with Apple Silicon (M2 and later, Mac mini, iMac, Mac Studio) | Not tried | The same program |
| Macs with an Intel processor | **Starts** on GitHub's machines, macOS 15.8 and 26.7, and passes the tests on 26.7 but one, skipped there (2026-12-24) | The welcome window and the Island are on the screen (pictures kept by the workflow). Nobody has used it by hand |
| macOS 15 | **Starts** on GitHub's machines, 15.8, Apple Silicon and Intel | Same |
| macOS 14 | Not tried | No free machine. The program declares macOS 14.0 and uses nothing newer without a check at compile time |
| Display without a notch | **Starts** on the same machines, 1024 and 1920 points wide. A defect was found on a second Mac (Island absent, window under the menu bar) and corrected; that Mac has not confirmed yet | Recognised by its geometry, never by a Mac model |
| External display | Simulated | Unit tests with invented screens |
| Several displays, a display unplugged | Simulated | Same. Every panel and window on eight invented displays, from 1024 by 541 usable points up (`DisplayPlacementTests`, 2026-12-24): opened whole, brought back whole, tall ones scroll on short displays. No cable was pulled |
| Lid closed with an external display | Simulated | Same |
| Full screen, several Spaces | Partly run | Full screen seen on the MacBook Pro by script (0.4.0) |
| Sleep and wake | Simulated | A person must check |
| English, French | Run | Other languages show English |
| VoiceOver, Reduce Motion, Reduce Transparency | Simulated and rendered | Nobody has listened |

"Built" is not "works". A line becomes **Run** only with the name of the Mac, the version of macOS and the date.

## What would change this table

1. A complete manual checklist on the MacBook Pro.
2. The same on a second Mac, ideally the MacBook Air with macOS 27.
3. The tests on macOS 15: continuous integration only starts MONO there.
4. One Intel Mac with macOS 14 or 15, borrowed for ten minutes.

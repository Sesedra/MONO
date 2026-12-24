# Compatibility

What was really run, what was only simulated, and what nobody has tried. A green suite of tests is a simulation, not a trial. State of 2026-12-24, version 0.5.0-beta.1 in preparation.

**MONO needs macOS 14 or later.** Macs that cannot run macOS 14 cannot run MONO: "all MacBooks" is not a promise it makes.

| Configuration | State | Evidence |
| --- | --- | --- |
| MacBook Pro M1 Pro, notch, macOS 26.7 | **Run** | Built, launched, measured by script; then every module used by hand by the owner on 2026-12-24 (0.5.0-beta.1). VoiceOver not tried |
| MacBook Air M1, no notch, macOS 27.2 | **Run up to 0.3.0** | Never with 0.4.0 or later |
| Other Macs with Apple Silicon (M2 and later, Mac mini, iMac, Mac Studio) | Not tried | The same program |
| Macs with an Intel processor | **Not tried** | The x86_64 half is built and complete in every component; it has never been run. No Intel Mac and no Rosetta here |
| macOS 14 and 15 | Not tried | The program declares macOS 14.0 and uses nothing newer without a check at compile time |
| Display without a notch | Run on the MacBook Air (0.3.0); simulated since | Recognised by its geometry, never by a Mac model |
| External display | Simulated | Unit tests with invented screens |
| Several displays, a display unplugged | Simulated | Same |
| Lid closed with an external display | Simulated | Same |
| Full screen, several Spaces | Partly run | Full screen seen on the MacBook Pro by script (0.4.0) |
| Sleep and wake | Simulated | A person must check |
| English, French | Run | Other languages show English |
| VoiceOver, Reduce Motion, Reduce Transparency | Simulated and rendered | Nobody has listened |

"Built" is not "works". A line becomes **Run** only with the name of the Mac, the version of macOS and the date.

## What would change this table

1. A complete manual checklist on the MacBook Pro.
2. The same on a second Mac, ideally the MacBook Air with macOS 27.
3. The continuous integration, once it runs: macOS 15 on Apple Silicon and on Intel, for the tests and the launch, not for the interface.
4. One Intel Mac with macOS 14 or 15, borrowed for ten minutes.

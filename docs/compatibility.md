# Compatibility

What was really run, what was only simulated, and what nobody has tried. A green suite of tests is a simulation, not a trial. State of 2026-12-26, version 0.5.0-beta.2.

**MONO needs macOS 14 or later.** Macs that cannot run macOS 14 cannot run MONO: "all MacBooks" is not a promise it makes.

| By a person | Automatically only | Never |
| --- | --- | --- |
| One Mac: MacBook Pro M1 Pro, its own display, macOS 26.7 | Intel (macOS 15.8 and 26.7) and macOS 15.8, on GitHub's machines. External displays and Spotify's messages: imitated in tests | macOS 14. By a person: an external display, Spotify itself, VoiceOver |

| Configuration | State | Evidence |
| --- | --- | --- |
| MacBook Pro M1 Pro, notch, macOS 26.7 | **Run** | Built, launched, measured by script; every module used by hand by the owner on 2026-12-24 (0.5.0-beta.1), and the code of beta.2 in daily use since 2026-12-26 (journal). VoiceOver, and the lyrics files on a real voice: nothing reported |
| MacBook Air M1, no notch, macOS 27.2 | **Run up to 0.3.0** | Never with 0.4.0 or later |
| Other Macs with Apple Silicon (M2 and later, Mac mini, iMac, Mac Studio) | Not tried | The same program |
| Macs with an Intel processor | **Starts** on GitHub's machines, macOS 15.8 and 26.7, and passes the tests on 26.7 but one, skipped there (2026-12-24). On 2026-12-26 one more failed there, for a gradient drawn one level of 255 apart: the test was corrected (MONO was not at fault) and the run after it passes | The welcome window and the Island are on the screen (pictures kept by the workflow). Nobody has used it by hand |
| macOS 15 | **Starts** on GitHub's machines, 15.8, Apple Silicon and Intel | Same |
| macOS 14 | Not tried | No free machine. Both halves of the program, arm64 and x86_64, declare macOS 14.0 and use nothing newer without a check at compile time |
| Display without a notch | **Starts** on the same machines, 1024 and 1920 points wide. A defect was found on a second Mac (Island absent, window under the menu bar) and corrected; that Mac has not confirmed yet | Recognised by its geometry, never by a Mac model |
| External display | Simulated | Unit tests with invented screens |
| Several displays, a display unplugged | Simulated | Same. Every panel and window on eight invented displays, from 1024 by 541 usable points up (`DisplayPlacementTests`, 2026-12-24): opened whole, brought back whole, tall ones scroll on short displays. No cable was pulled |
| Lid closed with an external display | Simulated | Same |
| Full screen, several Spaces | Partly run | Full screen seen on the MacBook Pro by script (0.4.0) |
| Sleep and wake | Simulated, and one real sleep | 6 h 30 of hibernation in the middle of an endurance run (2026-12-26): the measurement copy went on. Nobody watched, no music was playing: a person must check |
| Spotify | Simulated | Its known messages, replayed. The application is not on the build Mac |
| English, French | Run | Other languages show English |
| VoiceOver, Reduce Motion, Reduce Transparency | Simulated and rendered | Nobody has listened |

"Built" is not "works". A line becomes **Run** only with the name of the Mac, the version of macOS and the date.

## Display and motion: who has seen what

Three kinds of evidence, never mixed. **Simulated**: a test with invented displays, or Core Animation's own renderer (`CARenderer`) without a window. **GitHub's machines**: the suite ran there or MONO started there. **A person**: somebody looked. "No" is not a defect: it is what is left to do.

| What | Simulated | GitHub's machines | Tried by a person |
| --- | --- | --- | --- |
| Rate asked for by a movement, displays at 60 and 120 Hz, 1x and 2x | Yes, `FrameRateTests`, macOS 26.7, Apple Silicon | Not yet: written 2026-12-25 | No |
| Rate the display really has while MONO moves something | No | No | No. Tried by script on the MacBook Pro on 2026-12-25 and **inconclusive**: other windows kept the display at 120 Hz with or without our layer |
| Window moved from a ProMotion display to a 60 Hz one and back | The request stays valid on both; the move itself is not simulated | No | No |
| Low Power Mode | No. The system lowers the rate; no request of MONO's is above 60 a second | No | No |
| Reduce Motion | Yes, loops are not created | No | No |
| Layers from 2x to 1x and back | Yes, `LayerScaleTests`: eleven views | Not yet: written 2026-12-25 | No |
| Marks on whole pixels at 1x | Yes for the countdown bars. The level bars are **blurred** at 1x: every other bar starts on half a pixel | No | No |
| Display with a housing | Geometry, unit tests | No machine has one | Yes, MacBook Pro M1 Pro, macOS 26.7 |
| Display without a housing | Same | Yes, MONO starts | Up to 0.3.0, MacBook Air M1 |
| Symbols, macOS 14 | By reading: the 182 symbols found in the code all exist in macOS 14.0, by the system's own list (read again on 2026-12-26: 205 names) | No machine with macOS 14 | No |
| Program, macOS 14 | By reading: see below | No machine with macOS 14 | No |

### Frame rate

`MonoFrameRate` (MonoDesignSystem) turns a kind of movement into a request: `animation.monoFrameRate(.loop)`.

| Kind | For | Asks for | Why |
| --- | --- | --- | --- |
| `answer` | A press, a selection that glides, a burst | Nothing: the display's own rate | Short, and under the hand. An animation that asks for nothing already runs at the full rate |
| `glide` | Rain, a light that sweeps, a gauge going to its value | 60 (30 to 60) | At 110 points a second, 30 frames would jump 3.7 points; 60 jump 1.8 |
| `loop` | Level bars, waves, a breathing light, a hop | 30 (24 to 40) | Up to 60 points a second: 2 points a frame at most, on soft or small shapes |
| `countdown(points:over:)` | The time left, a song's progress | The lowest of 5, 10, 15, 20, 30, 60 at which the end moves by a pixel of a Retina display or less | 300 points in 25 minutes: 5. In 20 seconds: 30 |

- Every rate divides 60 and 120, so frames are even on both. The request does not depend on the display: an animation keeps it when its window moves.
- Measured with `CARenderer` on macOS 26.7: no request, 120 frames a second on a 120 Hz clock; `loop`, 30; a range of 8 to 15 without a preferred rate, as in Apple's examples for iOS, 40; with one, that rate. A group's own request counts, not its children's. One moving animation without a request brings the renderer back to 120.
- The property exists since macOS 12, so it needs no check. Apple documents its effect for iPhone and iPad; for a Mac's display server nobody at MONO has measured it. It is a hint: at worst nothing changes.
- SwiftUI animations take no such request. MONO uses no `CADisplayLink`; on macOS 14 and later the one to use is made by the view, which follows its window from display to display.
- Whether 30 frames look as good as 120 for a wave is for a person to judge.

### Pixels

A layer of a path, a plain colour, a gradient or a stretched picture looks the same whatever its `contentsScale` (the design system's layers, compared pixel by pixel at 1x and 2x; those of Shelf and Creative are of the same kinds, by reading). MONO makes no other kind, so none has to follow the display. The particles of `MonoBurst` keep a scale of 2 on purpose: there it sets their size. A layer that draws text or uses `draw(in:)` would need `viewDidChangeBackingProperties`.

### macOS 14, 15 and 26: what was read

- The compiler refuses an API newer than macOS 14.0 without a check. Two checks exist: `NSPasteboard` access (15.4) and Liquid Glass (26.0), which falls back to a material.
- The program names some newer symbols weakly. All are Apple's own fallbacks (`task`, continuations) but two: `glassEffect`, behind its check, and an initialiser of `NSHostingView` from 15.4 that `IslandHostingView` never calls. The Swift runtime is expected to skip it where it is missing. GitHub's macOS 15 is 15.8, which has it: **15.0 to 15.3 and 14 have not shown it**.
- Replacing one symbol by another draws its shared parts in place from macOS 15 (Magic Replace), and fades or scales on 14: one place, the copy button of Creative. This is known of the system, not checked here.
- Controls take the look of macOS 26 only there.
- No processor-specific code: no assembly, no page size, no `Float16`. `hw.optional.arm64` is read for the problem report alone. Intel graphics have never drawn MONO under a person's eyes.

Read again on 2026-12-26 for what changed since `0d421f7`: no new check was needed. `buttonRepeatBehavior` is of macOS 14.0 (the display link made by a view too; only a development tool uses it); the symbols the program names weakly are the same as before.

## Limits that come from elsewhere

- **Music** gives other applications the text stored with a song, not the words Apple Music streams. Whether a song has any depends on the user's library.
- **Spotify** has no lyrics in its scripting dictionary. Without the Automation permission, a move made inside Spotify is noticed only at its next message: a pause, a play or another song. With it, within two seconds while the Island is on screen.
- **Memory** rises very slowly in long, intensive use: a few kilobytes for each opening at most, given back when MONO quits. Part of it was traced to records AppKit keeps on the views of a panel, and reduced; the cause of what is left is not established ([performance.md](performance.md)).

## What would change this table

1. A complete manual checklist on the MacBook Pro.
2. The same on a second Mac, ideally the MacBook Air with macOS 27.
3. The tests on macOS 15: continuous integration only starts MONO there.
4. One Intel Mac with macOS 14 or 15, borrowed for ten minutes.
5. The same animations watched on an ordinary 60 Hz display, at 1x, next to a ProMotion one, with the window moved from one to the other.
6. One start on macOS 14, or 15.0 to 15.3.

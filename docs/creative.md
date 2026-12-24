# Creative

Three acts: pick a colour, capture the screen, read the text of an image. Target `MonoCreative`; depends on `MonoCore`, `MonoDesignSystem` and `MonoStorage`, on no other feature.

**What has not been verified.** No real capture, no real colour sampler, no system prompt and no save panel was exercised: this host holds no Screen Recording permission and must not ask for it. No motion was watched. The list for a person is at the end.

## Colour

- `NSColorSampler` (no permission). The colour comes in the space of the display and is converted to sRGB through *extended* sRGB, so that a colour outside sRGB is seen as such: the nearest one is kept and the studio says so.
- `CreativeColor` is four bytes. HEX, RGB and HSL each name exactly those four bytes. HSL is written with whole numbers when they are enough, with one to three decimals when they are not (`hsl(0, 0%, 0.4%)`).
- Fields are read strictly: nothing is guessed or clamped. An invalid value stays as typed, with the reason, and changes nothing.
- Editing has a way out: nothing reaches the history or a palette before Save.
- History (0, 12, 24 or 48 colours) and palettes (24 of 48 colours) live in MONO's preferences: some 12 kB at most, and "Reset preferences" already erases them. Deletions can be undone until the panel closes.
- "Import" asks the app shell for the last colour Clipboard detected, when it is pressed and not before. The design shows the value in the row beforehand; that would mean looking into the history unasked, so the row does not name it.

## Capture

1. The permission is read from macOS at each command. Missing: MONO explains, and macOS is asked only by "Continue" or ⌘↩, never by plain Return.
2. The choice: one window per display, only during the selection. Area, window or display can be changed on the way (A, W, D). Arrows move the area, with ⌥ they resize it, with ⇧ by ten points; Space held while drawing carries it; Return captures; Escape cancels. The screen is live and not frozen as in the design: freezing it would mean reading every display before anything is chosen.
3. ScreenCaptureKit takes one still image (`SCScreenshotManager`), MONO's own windows excluded. An area across displays is read once per display, at each one's resolution, and drawn together at the higher one.
4. The preview holds the image in memory. Copy, Save as PNG, Add to Shelf and Recognise Text each need an act. Closing releases it. If another surface comes up first (the palette, the studio, the explanation, a second capture that is cancelled) an image not yet kept waits and comes back.

Only `ScreenCaptureKitSource.swift` may name ScreenCaptureKit, it cannot record, and only `PermissionCenter.swift` may ask for the permission (`ScreenReadingConfinementQATests`).

**On the clipboard**, captures and recognised texts carry `org.nspasteboard.ConcealedType` and `org.nspasteboard.TransientType`, and stay on this Mac (`currentHostOnly`). Clipboard's reader refuses either marker before it reads anything (`CreativePrivacyTests` runs the two together). Other managers honour the markers if they choose to. A colour is an ordinary copy.

## Text

Vision (`VNRecognizeTextRequest`, macOS 14 and later, no network form) on its own queue. A tall image is read in bands of 3,000 pixels that overlap, so that small text is not lost and no line is cut or doubled. A file is decoded at 40 million pixels at most; a reduced image says so. Very wide images are not cut. Languages are those the system answers.

The text can be edited, copied and exported to a `.txt`. It is never stored.

## Actions and shortcuts

| Action | Default | Gate for `mono://` |
| --- | --- | --- |
| `creative.open` | ⌃⌥E | takes the keyboard |
| `creative.pickColor` | ⌃⌥P | `affectsPrivacy` |
| `creative.openColors` | none | takes the keyboard |
| `creative.captureArea` | ⌃⇧4 | `affectsPrivacy` |
| `creative.captureWindow` | ⌃⇧5 | `affectsPrivacy` |
| `creative.captureDisplay` | ⌃⇧3 | `affectsPrivacy` |
| `creative.recogniseText` | ⌃⌥R | takes the keyboard |

## Motion

Every movement answers the hand or an event, with a spring of `MonoMotion`; text only fades or travels. With Reduce Motion each becomes a short fade.

| Event | Answer |
| --- | --- |
| A colour arrives | It floods the surface from the click, or from the eyedropper when there was none. Under a slider there is no flood |
| Pointer on a swatch | It swells, its neighbours a little; in a palette it takes more room |
| Copy | The glyph turns into a check where the copy was made |
| Drag in a palette | The others make room as it passes |
| Return on a value that cannot be read | The field shakes once |
| Capture taken | One flash and four corners closing over what was taken, once the image is in hand |
| Preview | The image drops into place |
| Reading | A band of light over the image: the only loop, a Core Animation layer that exists only meanwhile |
| Text read | Lines fade in one after the other, in step with their marks, within about a second |

## Log

One call, for a failed capture: its error number. Never a colour, a path, a text or an application.

## For a person to check

- The sampler: a colour on a P3 display, Escape, the panel that comes back.
- The first request for Screen Recording, a refusal, a grant (does macOS want MONO reopened?), a withdrawal while MONO runs.
- Area, window and display captures: sharpness, colours, two displays with different scales, full screen, the menu bar and the notch, MONO's windows absent, the shutter not in the image.
- The selection: crosshair, keys on each display, a drag across displays.
- No field of the studio takes the caret by itself when it opens; ⌘C, ⌘V and ⌘Z in fields.
- Save and open panels above the Creative panel; dropping a file and an image; dragging a swatch without moving the panel.
- VoiceOver, and every movement above, with and without Reduce Motion.

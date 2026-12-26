# Motion

How MONO moves, and why. The values live in `Sources/MonoDesignSystem/Motion.swift`; the press, hover and focus behaviour built on them lives in `Interaction.swift`. The gallery page `design-11-motion` draws the curve of every token.

**What has and has not been verified.** The values below were chosen by reasoning and by reading the curves of the springs; they were reviewed as static renders only. Nobody has watched them run: there is no Screen Recording permission and no Xcode on the build host. This is true of the Island's choreography too: every step of it was written from the tokens and checked as still images of its end states; **no motion was observed**. **Frame rate was not measured**, neither on a 60 Hz nor on a ProMotion display. MONO does not force a refresh rate; the system decides. Feel, timing and smoothness are for a human to judge on the real app, and the values are expected to be tuned then.

## Principles

1. **Motion explains a change.** If nothing changed, nothing moves. Motion says where something came from, where it went, or that the control heard the hand.
2. **Springs, always.** Every token is a spring. A spring is interruptible and keeps its velocity when its target changes, so reversing a hover or a gesture midway bends the movement instead of restarting it.
3. **No excessive bounce.** Damping never goes below 0.74. Feedback and values do not overshoot at all. Overshoot is spent only where something arrives and is worth a glance.
4. **Short.** Feedback is felt rather than watched; transitions finish before the user's next action; nothing takes a second.
5. **Spatial continuity.** A surface grows from where it is. Content fades while its surface moves. Things enter from the direction they logically come from and travel a few points, not their own size.
6. **Text never changes size.** Shapes may scale; text and symbols fade and travel. Text that is scaled is drawn again at every size on the way, and every size stays in memory (measured on the running app: several megabytes per opening of the Island before this rule).
7. **Nothing animates at rest.** See "No idle animation".
8. **Reduce Motion is a first-class mode**, not a fallback. See below.

## Tokens

`MonoMotion` cases, grouped by intent. "Response" is the spring's perceptual duration: the time in which most of the change happens. A spring keeps settling a little longer; `settlingTime` gives a nominal figure for code that must wait.

### Feedback: the control answers the hand

| Token | Response | Damping | Use | Why |
| --- | --- | --- | --- | --- |
| `feedback` | 100 ms | 1.00 | Press and release | Inside the 80–120 ms window in which a response feels caused by the finger. No overshoot: a pressed control must not wobble |
| `hover` | 150 ms | 1.00 | Pointer entering and leaving | Slightly slower than a press so that a pointer crossing several controls does not make them flicker |
| `selection` | 200 ms | 0.92 | Selection moving, a chip or toggle changing | A state change deserves to be seen; a trace of spring makes it feel placed rather than switched |
| `snappy` | 220 ms | 0.90 | General control feedback (iteration 01) | Kept for existing code. New code picks one of the three above |
| `scrub` | 120 ms | 1.00 | A value following the pointer during a drag | Fast enough to stay under the pointer, damped so it never runs ahead of it |

### Transitions: one thing becomes another

| Token | Response | Damping | Use | Why |
| --- | --- | --- | --- | --- |
| `content` | 280 ms | 0.95 | Content swapping inside a surface already on screen | The surface is stable, so the change can be quick and almost without spring |
| `transition` | 320 ms | 0.86 | The main change of view or state of a surface | The middle of the 220–380 ms range: long enough to follow, short enough not to wait for |
| `panel` | 340 ms | 0.82 | The Island and panels opening and closing | A larger surface travels further and may carry a little more spring |
| `dismiss` | 240 ms | 1.00 | Something leaving | An exit is not news. Shorter than the arrival and without overshoot, so attention returns to what remains |
| `layout` | 300 ms | 0.90 | Siblings making room: reorder, insert, resize | Several things move at once; low bounce keeps them reading as one movement |

### Events and values

| Token | Response | Damping | Use | Why |
| --- | --- | --- | --- | --- |
| `activity` | 400 ms | 0.74 | A live activity arriving on the Island | The most spring MONO allows, for the moment the product is designed around |
| `event` | 550 ms | 0.78 | An event announcing itself (the largest gesture MONO makes) | In the 450–700 ms range, at its short end: an announcement, not a show |
| `gauge` | 500 ms | 1.00 | A gauge or meter moving to a new value | Slow enough to read the direction of the change. Critically damped because a reading must never pass the value it reports |
| `ambient` | 300 ms | 1.00 | One step of the level indicator | A soft glide between two heights; see "No idle animation" |

### Using a token

```swift
.monoAnimation(.hover, value: isHovered)              // implicit, honours Reduce Motion
withMonoAnimation(.transition, reduceMotion: reduceMotion) { isOpen.toggle() }
motion.animation(reduceMotion: reduceMotion)           // when an Animation is needed
```

Never write `.spring(…)`, `.easeInOut(…)` or a duration in a view. If no token fits, the token is missing: add it here with its reason.

### Timing that is not animation

| `MonoTiming` | Value | Use |
| --- | --- | --- |
| `hoverIntent` | 120 ms | How long the pointer rests before a hover opens something. Ignores a pointer passing through |
| `confirmation` | 1.4 s | How long a transient confirmation ("Copied") stays |

## Interaction feedback

Built on the tokens, in `Interaction.swift`:

| Modifier | What moves | Token |
| --- | --- | --- |
| `monoPressableFill(_:_:in:pressScale:)` | The control's fill scales to 0.92 (icon buttons), 0.97 (controls), 0.985 (rows, tiles). The label does not | `feedback` |
| `monoPressFeedback(_:scale:)` | The same scale, for a plain shape of your own. Never on text | `feedback` |
| `monoHoverHighlight(in:role:)` | The fill | `hover` |
| `monoSelection(_:in:outlined:)` | Fill and outline | `selection` |
| `monoFocusRing(_:in:)` | The ring fades in | `hover` |

Larger things move less: a tile whose fill shrank by 8 % would travel further at its edges than an icon button's does.

## Transition catalogue

Four transitions cover every insertion and removal. They conform to SwiftUI's `Transition` and read `\.monoReduceMotion` themselves.

| Transition | Movement | Use |
| --- | --- | --- |
| `.monoContentSwap` | Fade | One piece of content replaces another in place |
| `.monoReveal(from: edge, distance: 8)` | Fade and 8 points of travel from an edge | A detail under its header, a banner under a toolbar |
| `.monoScaleFade(anchor:scale: 0.88)` | Fade and growth from a point | Plain shapes only: a dot, a knob, the background of a badge. Never a subtree that contains text |
| `.monoSlide(from: edge, distance: 16)` | Enters from one edge, leaves towards the other | Steps of a sequence (onboarding). Reverse the edge to go back |

Pair a transition with a token, usually `transition` on the way in and `dismiss` on the way out:

```swift
if isOpen { Detail().transition(.monoReveal(from: .top)) }
…
.monoAnimation(isOpen ? .transition : .dismiss, value: isOpen)
```

### Stagger

`monoStagger(index:isVisible:from:distance:)` and `monoStaggerOnAppear(index:)` let the children of a small group arrive one after the other: 35 ms a step, capped at 6 steps, so the last child starts at most 210 ms after the first whatever the length of the list. Use it for a handful of tiles or rows appearing together, not for long lists and not for anything that updates.

## The Island, state by state

The Island is one black shape that changes size, with content that is revealed and hidden inside it. `IslandChoreography.surfaceMotion(from:to:)` (in `IslandViews.swift`) picks the token of the shape for each transition; the content has its own.

Two rules hold throughout. **Content is laid out once**, at the size of the state it belongs to (`IslandExpandedView`, `IslandCompactView` and `IslandActivityView` have fixed frames): while the shape animates, it grows or shrinks around content that keeps its size, so no text is drawn at an intermediate size or width. **Content only fades and travels**: nothing inside the Island scales.

| Step | What the shape does | Token | What the content does | Token |
| --- | --- | --- | --- | --- |
| Rest (`idle`, `compact`) | Nothing | — | Nothing. The clock changes once a minute. The level mark is a still image | — |
| Pointer arrives (`hover`) | Grows by 10 × 3 points | `hover` | Stays where it is. The level mark may step while the pointer is there | — |
| Pointer leaves without opening | Returns | `hover` | — | — |
| Opens (`expanded`, `pinned`) | Grows to the open size; shoulders 6 → 10, bottom radius 11 → 26; shadow fades in | `panel` | Resting content fades out. Header, then each tile in reading order, fade in and travel 5 points down from the top edge, 35 ms apart, at most 210 ms after the first | `monoStagger`, which is `transition` per child |
| Pin, unpin | Nothing | `selection` | The pin becomes the inverted disc with the filled glyph | `selection` |
| A tile's detail | Changes height | `layout` | Tiles and detail cross-fade | `content` |
| Closing, first (`dismissing`, 160 ms) | Stays open | — | All of the open content fades out at once | `dismiss` |
| Reversed mid-way (`dismissing` → open) | Stays open | — | The same content fades back: it kept its identity | `content` |
| Closing, then | Shrinks to rest (or to nothing) | `panel` | Resting content fades in | `panel` |
| Activity arrives | Grows to the activity's width | `activity` | The title fades in with the shape; the mark and the value follow, fading and travelling 6 points inward | `event` |
| Activity replaced | Same size | `content` | Cross-fade | `content` |
| Activity ends | Returns to rest | `dismiss` | Fades | `dismiss` |
| Composition changes while open | Changes height | `layout` | Tiles cross-fade | `layout` |

`panel` is also the token whose settling time the controller waits for before it gives the window's extra room back, so no shape animation may outlast it when the surface shrinks: closing uses `panel`, the return from an activity uses `dismiss`, which is shorter.

**What runs, and when.** At rest the Island schedules nothing but the minute change of its clock. `\.islandIsLive` is false in the resting content and while the open content is leaving, and true under the pointer, while open, and in the menu bar popover: the level mark steps and the Now Playing position ticks (once a second) only where it is true, and only while something is playing. The open content is removed from the view tree when the Island closes, which ends its `TimelineView`s. The loading state's system spinner exists only while a widget awaits its first value in an open Island.

**Reduce Motion.** Every token above becomes a short ease-out (80, 120 or 180 ms): the shape still changes size, without spring and in 180 ms at most; content fades without travelling; the staged arrival becomes one fade; the level mark is a still image.

## Palettes and panels (iteration 03)

Written from the tokens and reviewed as still images of end states, like everything else in this document: **none of it was observed in motion, and no frame rate was measured.**

A palette is typed into from the instant it is asked for. Its motion is judged against the keyboard, not against the eye: a fast typist's keystrokes are roughly 100 to 150 ms apart.

### Four intents, no new spring

The vocabulary had no name for these, so `Components+Panels.swift` names them, each on an existing token. If tuning on the real app shows that one must differ, it becomes a case of `MonoMotion` (a change to `Motion.swift`).

| Intent | Is | Response | Why this one |
| --- | --- | --- | --- |
| `paletteOpen` | `hover` | 150 ms, no overshoot | Under the gap between two keystrokes, and without spring: a field that is being typed in must not move past its place. `panel` (340 ms, damping 0.82) stays the Island's, a shape that grows from the notch and is watched; at more than twice the time it would make a palette feel late |
| `paletteClose` | `feedback` | 100 ms, no overshoot | An exit is not news, and here it is in the way of the app the user is going back to. Shorter than `dismiss` (240 ms) |
| `cursor` | `scrub` | 120 ms, no overshoot | The highlight follows the hand like a scrubbed value follows the pointer. A held arrow key repeats every 33 ms at the system's fastest setting, faster than any token: the highlight is expected to trail the selection and, being critically damped, cannot pass it. `selection` (200 ms, damping 0.92) would trail further. Expected, not observed |
| `preview` | `selection` | 200 ms, damping 0.92 | A choice changing, long enough to see where the region went. The overshoot at this damping is under a tenth of a percent of the distance |

### What moves

| Moment | What moves | With | What does not |
| --- | --- | --- | --- |
| A palette or picker opens | The whole surface fades in and rises 6 points (`monoPanelPresence`) | `paletteOpen` | Nothing scales. The surface is laid out at its final size on the first frame, and the host gives the field the keyboard when it orders the window in, not when the fade ends: typing does not wait for it |
| It closes with Escape, or because the user clicked elsewhere | The window is ordered out at once, like every other close; its surface fades where it was for `paletteClose.settlingTime` (120 ms), in a window that never takes the keyboard (see "How a panel leaves") | `paletteClose`, as the window's opacity | No travel. The application in front does not wait for the fade |
| It closes because it launched something | Ordered out at once | — | No animation: the next thing on screen is the result |
| It is replaced by another keyboard surface | The old one is ordered out at once, the new one enters | `paletteOpen` | Two keyboard surfaces never overlap in time |
| A character is typed | The clear button and the status appear in places that were reserved | — | The field, its text and the results area keep their frames |
| Results arrive | The rows are replaced; the height of the results area changes at once | — | The height is not animated. The highlight jumps to the selection when the caller bumps `generation` |
| ↑ ↓ in the results, arrows in the picker or the actions menu | One Core Animation layer glides to the row or cell; the Return cap of the old and new rows cross-fade | `cursor`; `hover` for the cap | No row is laid out. Text does not move |
| The selection leaves the visible area | The list scrolls by the least amount, without animation | — | The highlight is in the scrolled content and travels with it |
| The actions menu opens | It fades in and rises 6 points; the results fade to 42 % | `paletteOpen` | The panel keeps its size |
| The actions menu closes | Both fade back | `paletteClose` | |
| Another layout is selected | The highlight glides to the cell and the destination region glides on the display schematic; the glyph and the title of the old and new cells change emphasis at once | `cursor`; `preview` | The region does not cross-fade, so it does not flash. Displays, insets and labels are not redrawn |
| The placement overlay appears, goes | A 90 ms fade of one layer | — | |
| The overlay's destination changes | The layer glides; it jumps to another display (`generation`) | `preview` | The host's window does not move or resize |
| A confirmation appears, leaves | It fades and travels 4 points; it clears itself after 1.4 s | `selection` | It takes no room: nothing around it moves |
| A row asks for confirmation | The confirmation takes the row's place; the highlight stays where it is | `content` for the swap | Same height: the rows under it do not move |
| A row fails | Its second line becomes the reason, its trailing slot the pill | `content` | Same height |

The highlight, the destination region and the overlay are the three things retargeted at the rate of the hand. All three are layers moved by the render server (`MonoGlideView`): the app sets a target and adds a spring that starts from the layer's position on screen at that instant, which is what makes a move interruptible. Nothing loops and nothing is scheduled: when the last spring settles, nothing runs.

### Reduce Motion

| Normally | With Reduce Motion |
| --- | --- |
| A surface fades in and rises | It fades in |
| The selection highlight glides | It jumps to the row |
| The destination region and the overlay glide | They jump |
| A dismissed panel's surface fades for 120 ms | It is gone at once |
| A step of the welcome tour slides 24 points | It fades |
| The overlay, a region or the highlight appears or goes | The same 90 ms fade |
| The actions menu rises | It fades |
| A confirmation travels 4 points | It fades |
| The knob of a scrubbable bar grows from half its size | It fades in at its size |

### Applied to Command and Windows (wave 2)

What the two modules do with the table above, and what they do not do yet.

| Moment | In the product | State |
| --- | --- | --- |
| The palette opens | `CommandPaletteWindowContent` sets `monoPanelPresence` when it appears: a fade and six points of rise on `paletteOpen`. The field has the keyboard as soon as the window is ordered in | Written; rendered settled (`command-window-entered`); not watched |
| The palette closes | The window is ordered out at once, for every reason. On Escape and on a click elsewhere its surface then fades for 120 ms (`MonoPanelExitFade`); the surface is blank while it fades, because the model empties the palette in the same turn | Written (pass B); the decision is tested (`MonoPanelExit.plan`); **never seen on screen** |
| Search to results | The rows are replaced in the same pass as the text; the results area keeps at least 176 points, so "nothing yet", "no result" and "two results" share one frame; the field's trailing slot goes from nothing to the count, to the spinner while files are still looked for | Nothing animates, on purpose: it would animate at every keystroke |
| ↑ ↓ in the results | The one highlight glides; the generation is a hash of the text, so it glides for a move in the same list and jumps when the text changed | Tested (`selectionMovement`), rendered at rest |
| ⌘K | `MonoActionMenu` rises above the footer, the results recede | Rendered open |
| A destructive command | `MonoDestructiveConfirmation` takes the place of the row under the same highlight; ↑ ↓ move the Return cap between the two answers | Rendered in both answers |
| A command did not run | The area becomes the command's row with its reason under it; announced | Rendered for the three kinds |
| The picker's cursor moves | The outlined highlight glides between cells and the destination glides on the schematic of the displays (`preview`) | Rendered at rest |
| The Windows panel opens | `WindowsPanelController` gives its surface `monoPanelPresence`: a fade and six points of rise on `paletteOpen`. The panel has the keyboard as soon as it is ordered in | Written (pass B); not watched |
| The Windows panel closes | Ordered out at once. On Escape and on a click elsewhere the whole panel then fades for 120 ms; after a placement or when another surface replaces it, nothing | Written (pass B); not watched |
| The destination on the real screen | One click-through window per display that holds a destination, drawing `MonoPlacementOverlay`: the region glides when the layout changes (`preview`) and jumps to another display. A profile's preview shows every destination | Written (pass B); the geometry is tested (`WindowsOverlayLayout`); not watched |

## How a panel leaves: `MonoPanelExitFade`

A keyboard panel holds the keyboard while it is on screen. If it stayed there for the length of a fade, the keys typed during the fade would go to a panel that is leaving instead of the application the user went back to. So the exit is built the other way round:

1. The controller orders its panel out **in the same turn**, for every reason, exactly as it did before there was a fade. The application in front has its keys back at once; nothing about focus depends on the animation.
2. When the close is a dismissal (Escape, or the panel lost the keyboard to a click elsewhere) and motion is not reduced, the panel's content view is first moved to a second window of the same frame and level. That window cannot become key or main, ignores the pointer and is not an accessibility element: for the system it is a picture.
3. The picture fades as the **window's opacity**, for `MonoMotion.paletteClose.settlingTime` (120 ms, ease-out). No view is laid out and no text is drawn again while it runs.
4. It is removed by a one-shot task at the end of the duration, whatever became of the animation, and at once if the panel is shown again (`cancel()`): the fade is interruptible.

`MonoPanelExit.plan(isDismissal:reduceMotion:)` is the decision, as a value: `.fade(duration)` for a dismissal, `.immediate` when the panel launched something, was replaced by another surface, was closed by its shortcut or by the module stopping, and always with Reduce Motion.

What fades differs between the two panels, for a reason that is not a choice of design. The Windows panel fades whole: its models do not change when it closes. The palette's model empties itself in the turn that closes it (`CommandService.hide` calls `didDismiss()` right after the panel), and a live view would show the emptied palette during the fade. So the palette's window content swaps to a blank surface of the size it had (`MonoPanelPresence.isLeaving`, `surfaceSize`), and what fades is the surface: the text goes at once. Fading the palette with its content needs the service to empty the model after the fade, which is not a view's decision.

None of this has been seen on screen. In particular: whether moving the content view between two windows shows for a frame, and whether a 120 ms fade of an empty surface reads as a fade at all.

## Layers, not frames: `MonoLayerMotion`

Three kinds of indicator in MONO are Core Animation layers moved by the render server, and must stay so:

| Indicator | Layer | Why |
| --- | --- | --- |
| `MonoLinearMeter`, `MonoRingGauge` | A fill layer whose width, or a `CAShapeLayer` whose `strokeEnd`, is animated with `MonoLayerMotion(.gauge, reduceMotion:)` | A sampled value arrives every two seconds. Animated by SwiftUI it cost 36 frames of the whole window's update cycle per meter and per sample: 62 to 72 % of the open Island's main-thread time ([performance.md](performance.md)) |
| `MonoLevelIndicator` | One repeating keyframe animation per bar | A loop driven by a timeline kept about 11 % of a core busy |
| The selection highlight, the destination region, the placement overlay | `MonoGlideView`: a spring added to a layer from where it is on screen | Retargeted at the rate of a held key |

`MonoLayerMotion` is a motion token translated for Core Animation: the same response and damping as the SwiftUI spring (unit mass, stiffness `(2π / response)²`, damping `2 · fraction · 2π / response`), cut at `max(settlingTime, 1.2 × response)`, where a critically damped spring has half a percent of its way left. With Reduce Motion it is the short ease-out the token becomes in SwiftUI, of the same duration.

**The rule.** An indicator is a layer when its value changes without the user acting: it loops, or it follows a sample, a clock or a key held down. Then the app sets a target and adds one animation; it never computes a frame. Everything else (a state changing because the user did something: a selection, a disclosure, a surface opening) is an ordinary SwiftUI animation through a token, and ends. Three corollaries:

1. No `withAnimation`, `.animation(value:)` or `TimelineView` whose trigger is a timer, a sampler or a publisher that fires on its own.
2. A layer's host view writes a new target only when it differs by something that can be seen (the meters skip a move under half a pixel); an equal value must not start an animation.
3. A view that hosts such an indicator reads only the observable value it draws. A parent that reads the sample re-renders with it, and the saving is lost.

## Inside the Island, SwiftUI changes and layers move

**The rule.** On the Island (and in any window that is one large tree), a small movement is never a SwiftUI animation. The state changes at once; Core Animation makes the movement. SwiftUI updates the whole tree of the window at each frame of an animation, whatever its size: a button that swelled by 5 % cost as much as the whole Island drawing itself some thirty times. What it costs, before and after: `MonoSnapshots --motion-cost` (one line per element) and [performance.md](performance.md).

The exceptions are the movements of the surface itself (opening, paging, making room): there the whole tree does change.

### Which tool

| What moves | Tool | How it stays the same to the eye |
| --- | --- | --- |
| The fill of a control | `MonoLayerFill` | A shape layer whose colour is faded |
| A glyph (or words) that changes colour | `MonoGlyphTint` | The colour is a layer **seen through** the glyph, which SwiftUI draws once: same symbol, weight and scale, at any display scale |
| A control that swells under the pointer | `monoSpringy` (`MonoSpringView`) | The token's own spring on `sublayerTransform`, from where it is and at the speed it has. The content is redrawn once at the size it is going to and the layer makes up the difference, so text is sharp when the spring settles, both ways |
| A position that follows the time | `MonoProgressBar(clock:)` | One linear animation to the end of the track |
| A drawing that plays once (the coin) | Keyframes sampled from its spring when it leaves (`CoinView`) | The same function of time as before, sampled 120 times a second; the display chooses its own rate |
| Anything else that changes often: a tile that gives under a press, a line of text that ticks | `MonoLeaf` | SwiftUI as before, in a tree of its own |

### What to watch

1. **`MonoLeaf` and `monoSpringy` host the content in a tree of its own.** The environment is handed down. Preferences are not handed up, and accessibility traits set outside do not reach the content: set them before.
2. **A hosted view never gives its own size.** It is told the size of its place, laid out by the tree around it (for `monoSpringy`, by an invisible copy of the control). A hosting view with an intrinsic size adds constraints to the window: 15 to 40 ms more at each opening of the Island, for one button.
3. **A hosted view is cut to whole pixels.** `MonoLeaf` lays its content out in the exact size it was offered; a drawing hosted by itself goes in an overlay on the place it takes, so that its neighbours do not move.
4. **A view that listens to the pointer does not pass the news on.** No `super.mouseExited`: up the responder chain, the Island takes it for the pointer leaving the Island, and closes (`SwellTests.newsStayInside`).
5. **Hover is heard by the view that moves**, with its own tracking area. No SwiftUI state changes when the pointer passes. `monoInteractionOverride` still holds it for galleries.

### The position of a track

`MonoProgressClock` says when the track began and how long it lasts; the bar computes where it is from the time of day and hands one animation to the render server. Nothing runs between two events. It is made again, from the time of day, at a seek, a pause, another track, when the pointer changes the thickness of the bar, when the view comes back, when the Mac wakes and when its clock is set: the clock of the layers stops while the Mac sleeps, the time of day does not. It asks the display for the few images a second it is worth (`MonoFrameRate.countdown`), as every loop asks for its own ([compatibility.md](compatibility.md)). The words beside it, and the value VoiceOver reads, still change once a second, in a leaf, and only while the Island is open on that page and its window can be seen (`MonoSeenReader`).

### What loops, only while seen

Every looping or counting layer of the design system is a `MonoLoopingView`: the liquid, the falling rain and snow, the pixel sprites, the level bars, the countdown bars and ring, the position of a track. It holds an animation only while its window can be seen (`occlusionState`) **and** `\.monoIsLive` is true (false on a page that is not shown, and in an Island on its way out). A loop (`MonoLoop`) stops on the picture it had and goes on from there; a countdown and a position are computed again from the time of day.

## Reduce Motion

`\.monoReduceMotion` is true when the system setting is on **or** the user chose reduced motion in MONO. Then:

| Normally | With Reduce Motion |
| --- | --- |
| Any token | A short ease-out fade: 80 ms for `feedback`, `hover`, `scrub`; 120 ms for the others; 180 ms for `transition`, `panel`, `activity`, `event` |
| Press scale | No scale; the control dims to 82 % while pressed |
| The four transitions | Opacity only: no scale, no offset |
| Stagger | The group fades in together: no offset, no cascade |
| Level indicator | A still image (uneven bars when playing, dots when paused) |
| `monoSpringy`, the coin | It does not swell; the answer is there at once |
| The position of a track | Still follows the time: it is a reading, not an effect |
| Play/pause cross-fade, rolling digits | Replaced at once / cross-faded |

State is never lost: everything that motion says is also said by the final frame.

Code that builds its own transition must follow the same rule: under Reduce Motion, fade and nothing else.

## Reduce Transparency

`\.monoReduceTransparency` (system setting or in-app preference) turns every material into an opaque surface: `monoSurface(.floating)` draws `surfaceOpaque` with a line instead of glass or a material. Surface levels (`monoSurfaceLevel`) are plain fills and are not affected.

What "Materials: Reduced" reaches, surface by surface (QA-D8). MONO's own surfaces: the palette, the layout picker and the history panel (their controllers pass the preference to `monoEnvironment`), the placement overlay (the line alone, no veil), the Island (always opaque). Surfaces whose material is the system's: the menu bar panel and MONO Control's sidebar cover it with the window background (`monoSolidWhenReduced()`). Out of reach, and said so in the setting's own text: window title bars, menus, and the frame and arrow of the menu bar popover, which follow the macOS setting only. Off-screen renders show no material, so none of this was seen: a person has to look at each surface with the preference on.

## No idle animation

Nothing in MONO animates forever. There is no shimmer, no pulsing dot, no breathing glow, no animated placeholder.

- Clocks use `TimelineView(.everyMinute)`. Countdown and relative-time text use the system's self-updating `Text`, shown only where the user is looking.
- A loading state shows the system's small progress indicator, which exists only while a first value is awaited.
- Transient marks (`MonoCopiedMark`) use one one-shot task and remove themselves.

**The one bounded exception** is `MonoLevelIndicator`, the "now playing" mark. It moves only when all three hold: `isPlaying` is true, the view is on screen (between `onAppear` and `onDisappear`), and motion is not reduced. In every other case it is a still image (uneven bars when playing, dots when paused) and schedules nothing. While it moves, each bar is a Core Animation layer with one repeating `CAKeyframeAnimation` on its vertical scale: a fixed loop of frames, 320 ms a step, interpolated by the render server. The app computes no frame and holds no timer; there is no `TimelineView` and no spring. The first version stepped SwiftUI frames from a timeline and kept about 11 % of a core busy while music played with the Island open, which is why it was replaced. It does not sample audio.

A window that is ordered out or covered stops it (`MonoLoopingView`). A host that hides it inside a window that stays (another page, an Island on its way out) says so with `\.monoIsLive`: `onDisappear` does not fire for a view that is merely not shown.

## What only a human can check

- Whether 100 ms press feedback and 150 ms hover feel immediate on the real hardware.
- Whether `panel` and `activity` carry the right amount of spring on the Island, especially on a notched display.
- The Island's whole choreography (the table above), in this order: rest; hover and leave; hover until it opens, watching the staged arrival; pin and unpin; open a detail and come back; leave and let it close, watching that the content goes before the shape; leave and come back within the 160 ms; an activity of each kind; an activity while open (nothing may move).
- That text stays sharp and still while the shape moves around it, and that memory does not grow from one opening to the next.
- The swell of the Lyrics button, of the round buttons and of the coin, entered and left quickly: that it turns back without a jump, that nothing flashes when it starts, and that the words are sharp once it has settled. The same on a display at 1x.
- The position of a track: a drag, a seek, a pause, another track, and after the Mac has slept while music played elsewhere.
- With full keyboard access: that Tab still reaches Lyrics, the position and the coin, each now in a tree of its own, and in the same order; and what VoiceOver says of them.
- Interruption: reversing a hover-open midway, pressing during a transition.
- Smoothness and frame rate, at 60 Hz and on ProMotion.
- That the level indicator stops when the Island collapses, and what it costs while it runs.
- Reduce Motion end to end, with the system setting and with the in-app preference.
- Whether a palette that opens in 150 ms feels immediate, and whether the first characters typed while it fades are all received.
- A dismissed palette and a dismissed layout picker: that the application in front has the keyboard at once, that the fading surface never blocks a click, that nothing flashes when the content changes window, and that the fade is seen at all.
- The Windows panel entering (a fade and six points), and the placement overlay on one display and across two: that it glides between layouts, shows on light and dark content, and lets every click through.
- The welcome tour's steps under ⌘[ and Return, and what VoiceOver says at each.
- The selection highlight under a held arrow key, at the system's fastest and slowest key repeat: that it follows without trailing too far, that it never shows on two rows, that it stays aligned with its row while the list scrolls.
- That replacing the results while typing never shifts the field or flashes the list.
- That the highlight, which is an AppKit layer inside a SwiftUI list, is composited under the text of the rows on screen as it is in the renders. It is a translucent fill, so text stays readable either way, but the order was only seen off screen.
- The destination region gliding between layouts, and the overlay on real content (a white document, a dark terminal, a photograph), on one display and across two.
- What the highlight and the overlay cost while they move, measured: the layers were chosen to cost nothing per frame, and that has not been checked.
- The material of a panel and of the popover above it: every render here is the opaque variant.
- The palette entering: that the fade is seen at all at 150 ms, and that the first frame (laid out, transparent) does not read as a delay.
- The Return cap moving between the two answers of a destructive confirmation under ↑ ↓, and whether Cancel-first is what the hand expects.
- The outlined cursor of the layout picker following the arrows and the pointer, and the destination following it on the schematic.

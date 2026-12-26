# Island 2.0

How the Island behaves, where it appears, what it guarantees, and what has not been checked on real hardware. Code lives in `Sources/MonoIsland/`; tests in `Tests/MonoIslandTests/`.

```
IslandModule ─ start/stop ─▶ IslandController ─▶ IslandPanel (NSPanel) ─ IslandHostingView ─ SwiftUI views
                                │   ▲   │
              IslandStateMachine┘   │   ├─ IslandWidgetRegistry (on IslandHandle) ─ start / setVisible / stop
              (pure)                │   ├─ ActivityArbiter (MonoCore) ─ attach, observe current, finishCurrent
                                    │   ├─ IslandPowerFeed (on IslandHandle) ─ PowerSourceProviding (IOKit)
              IslandLayout (pure) ──┘   ├─ KeyboardFocusArbiter (MonoCore) ─ acquire `.island`, release, observe holder
                                        └─ IslandEscapeKeyMonitoring, IslandAttentionMonitoring, IslandLatencyRecorder
```

`IslandHandle` outlives the module instance. It carries what must exist while the Island is off: the widget registry (`handle.widgets`), the power feed (`handle.power`) and the latency samples (`handle.latency`).

## States

| State | On screen | Meaning |
| --- | --- | --- |
| `disabled` | nothing, no window | The module is off |
| `hidden` | nothing | Hidden by the user, no display can host it, or an on-demand Island that nobody summoned |
| `idle` | the housing, or a 5-point edge | At rest, "Nothing" style |
| `compact` | one mark of what is under way (see "At rest") | At rest, "What is under way" style |
| `hover` | rest, slightly larger | The pointer is over it and it has not opened |
| `expanded` | header and widget tiles | Open because the pointer is there |
| `pinned` | the same, pin lit | Open and staying open wherever the pointer is |
| `activity(request)` | a symbol, a few words, a value | Showing the arbiter's current activity |
| `dismissing` | the open surface, content fading | Closing. Lasts one timer (160 ms). Reversible |

`IslandStateMachine` (`IslandState.swift`) is a value type with no clock, no window and no arbiter: events in, new state and effects (`startTimer`, `cancelTimer`, `finishActivity`) out. The controller runs the timers and feeds expirations back as events. Beside the state it holds one flag, `isKeyboardEngaged`, which decides whether MONO takes Escape (see "Escape and keyboard focus").

### Transitions

| From | Event | To | Notes |
| --- | --- | --- | --- |
| `idle` / `compact` | pointer enters | `hover` | Hover trigger: starts the intent timer (hover delay, 0–600 ms, default 110) |
| `hover` | intent timer, pointer inside | `expanded` | |
| `hover` | pointer travelling (> 900 pt/s) | `hover` | The intent timer restarts: a pointer crossing the Island never opens it |
| `hover` | pointer leaves | `hover` | Starts the exit grace (90 ms). The intent timer keeps running |
| `hover` | exit grace ends, pointer still out | rest | |
| `hover` | pointer back within the grace | `hover` / `expanded` | No restart; opens at once if the intent timer ran out meanwhile |
| rest / `hover` / `activity` | click | `expanded` | With either trigger. An activity on screen is finished |
| rest / `hidden` / `hover` / `activity` | toggle (shortcut, URL, menu bar) or `open` | `pinned` | The pointer is elsewhere, so it must not depend on it. Un-hides a hidden Island |
| `expanded` | pin control | `pinned` | Cancels a pending close |
| `pinned` | unpin | `expanded` | Starts the collapse grace if the pointer is not there |
| `expanded` | pointer leaves | `expanded` | Starts the collapse grace (220 ms) |
| `expanded` | collapse grace ends, pointer out | `dismissing` | Reversible by the pointer |
| `expanded` / `pinned` | Escape (heard only while keyboard-engaged), toggle, settings button | `dismissing` | Explicit: not reversed by the pointer |
| `expanded` / `pinned` | another MONO surface takes the keyboard (a palette, the history panel) | `dismissing` | So the Island does not cover it. See "Other panels" |
| rest / `hover` / `activity` | click with no pointer-entered event before it | `expanded` | The click counts as the pointer being there, so the next exit starts the collapse grace (QA-I3) |
| `dismissing` | pointer enters (after a pointer-caused close) | `expanded` | |
| `dismissing` | click | `expanded` | |
| `dismissing` | toggle, `open`, pin | `pinned` | |
| `dismissing` | dismiss timer | rest, `hover`, `hidden` or `activity` | `hover` under the pointer (it does not reopen by itself); `hidden` when on demand; a waiting activity is shown for the time it has left |
| rest / `hover` / `activity` / on-demand `hidden` | arbiter has a new current activity | `activity` | Its timer starts: the request's `duration`, else the user's setting (1.5–6 s, default 2.8) |
| `expanded` / `pinned` / `dismissing` | arbiter has a new current activity | unchanged | Never interrupted. The activity's timer runs all the same |
| `activity` | its timer | rest / `hover` / `hidden` | `finishActivity` → `arbiter.finishCurrent`; the next one, if any, replaces it directly |
| `activity` | arbiter withdrew it (cancelled, silenced, pre-empted) | rest, or the next activity | |
| any visible | hide | `hidden` | Until restore or toggle |
| any | sleep | rest | Every timer cancelled, pointer forgotten, activity finished, presenter detached |
| any | presence becomes none | `hidden` | Display unplugged, mode changed |
| rest | presence becomes on-demand | `hidden` | An open Island finishes first and lands hidden |

**Pinning: only the pin control pins, not any click.** A click on a tile is an action (open its detail, press a widget's button). If any click pinned, every interaction would leave a window that only Escape or the pin control can close, and Escape is available only while the user is driving the Island. Opening by shortcut, command, URL or menu bar pins, because the pointer is not there to hold the Island open.

**Pointer tolerance** is three pure mechanisms, all tested: the intent timer (a crossing shorter than the delay), `IslandPointerMotion` (a crossing longer than the delay but still fast, measured from mouse-moved events inside the Island's own window), and the two graces (a brief exit-and-return neither cancels a hover nor closes an open Island).

**Late timers.** Each activity has its own timer identity (`.activity(UUID)`), so a timer for a replaced activity is recognised and ignored by the state machine; `ActivityArbiter.finishCurrent` ignores stale identifiers as well.

## Escape and keyboard focus (decision D21)

The Island's window can never be key, and a global key monitor needs a privacy permission. The only way for Escape to reach the Island is a transient system-wide hot key (`EscapeKeyMonitor`, Carbon `RegisterEventHotKey`), and a hot key takes the key from **every** application while it is registered. In iteration 02 it was registered for as long as the Island was open: with the Island merely open, the first Escape pressed anywhere closed the Island instead of reaching the application in front (QA-S5).

### The rule

**MONO holds Escape exactly while the Island is open and keyboard-engaged.** `IslandStateMachine.isKeyboardEngaged` is:

| Becomes true | Becomes false |
| --- | --- |
| The Island is opened, or summoned again, **from the keyboard**: its shortcut, or one of its actions run through the registry (what a command palette does). Event `userEngaged` | The pointer leaves the Island (`pointerExited`) |
| A mouse button goes down **on the surface** of an open Island (the panel's own `sendEvent`; the transparent margin does not count). Event `userEngaged` | The user turns to something else (`userTurnedAway`): a button down in another application, a button down in another MONO window, another application coming forward, a MONO window becoming key |
| A click opens the Island, lands on it while open, or brings back a closing one (`clicked`) | Another MONO surface takes the keyboard (the arbiter tells the Island to yield) |
| | The Island stops being `expanded` or `pinned`, for any reason: Escape, toggle, the collapse grace, hide, sleep, the display gone, the mode changed, the module stopped. Enforced in one line after every transition, so no path can forget it |

It is never true for an Island that opened under the pointer, that was opened from the menu bar or by a `mono://` URL, or that was pinned and then left. Such an Island registers nothing: Escape goes to the application in front, as if MONO were not running.

While engaged, the controller holds three things together and lets go of them together (`syncKeyboardEngagement`): the Escape hot key, the `.island` entry in the `KeyboardFocusArbiter`, and the `IslandAttentionMonitoring` watch that produces `userTurnedAway`. The first Escape then closes the Island and the hot key is unregistered in the same turn.

`mono://` is not the keyboard. `mono://island/toggle` opens without engaging. `mono://action/island.open` runs the same action as a palette, which engages; the app shell calls `IslandHandle.releaseKeyboard()` right after, so a web page cannot make MONO hold Escape.

### The signals, and why none needs a permission

`SystemAttentionMonitor` (`IslandEscape.swift`) is active only while Escape is held:

| Signal | API | Permission |
| --- | --- | --- |
| A button down in another application | `NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown])` | None. The SDK header (`NSEvent.h`, macOS 27.2 SDK) restricts global monitors for *key-related* events to processes trusted for Accessibility and states no condition for mouse events. The handler gets a copy and cannot alter the event. MONO uses only the fact that it happened: not the position, not the target |
| A button down in another MONO window | `NSEvent.addLocalMonitorForEvents`, event returned untouched | None (MONO's own events) |
| Another application comes forward | `NSWorkspace.didActivateApplicationNotification` | None |
| A MONO window becomes key | `NSWindow.didBecomeKeyNotification` | None. The Island's panel cannot be key, so it is always another surface |

This is a change to an earlier guarantee: until iteration 02 MONO installed no global monitor at all. It now installs one for mouse-button-down events, and only between the moment the Island takes Escape and the moment it gives it back. Pointer *movement* is still read only inside the Island's own window.

### Trade-offs, stated plainly

- **Escape no longer closes an Island that opened by hover.** Move the pointer away (it closes by itself), click in it and press Escape, or use the shortcut. This is the price of the rule and it is deliberate.
- **A pinned Island that the pointer has left does not answer Escape.** Close it with its shortcut or the pin control, or click in it first. This is the intended case: pinned and left while working elsewhere, Escape belongs to the other application.
- **One case still costs the application in front one Escape.** The Island is opened with its shortcut and the user goes on typing in the application that was already in front, without clicking anywhere and without the pointer crossing the Island. No permission-free signal says they turned away, so the next Escape closes the Island; the one after reaches the application. A time limit on the engagement (give Escape back after some seconds without interaction) would bound this, at the cost of an Escape that sometimes closes the Island and sometimes does not. Not implemented; it would be one more timer in the state machine if it is ever preferred.
- **Coming back with the pointer does not re-engage.** It takes a click, or the shortcut.
- **Yielding does not close; another MONO surface opening does.** See below.

### Other panels: levels, order, who closes whom

| Surface | Window level | Key | Holds the keyboard as |
| --- | --- | --- | --- |
| Island | `mainMenu + 3` (it must sit over the menu bar strip) | never | `.island`, only while engaged |
| Clipboard history | `.floating` | yes, without activating MONO | `.clipboard`, from the call that shows it until it leaves the screen |
| Command palette, layout picker (other agents) | theirs | yes | `.command`, `.windowsPicker` |

At most one of them holds the keyboard (`KeyboardFocusArbiter`). Acquiring makes the previous holder yield first, synchronously:

- **The Clipboard panel yields by closing** (`ClipboardService.showPanel` registers `panel.hide` as its yield handler). It releases when it is hidden, when it closes by itself (resigning key) and when the module stops.
- **The Island yields by giving Escape back, and nothing else.** A yield also happens when the user merely turns to another application, and that must not close an Island they pinned.
- **An open Island closes when another MONO surface becomes the holder** (`IslandController.keyboardHolderDidChange`, an observation of `arbiter.holder`, so it applies to an Island that is open without holding anything as well). Reason: the Island is above every panel in window level and both are centred at the top: the open Island is 430 pt wide with a body of 142 pt at least, more with each row of widgets; the history panel is 440 pt wide and its top edge, where the search field is, sits 16 % of the visible height below the menu bar (140 pt on a 900 pt display). By those numbers an open Island with more than its minimum content reaches the field the user is about to type in, and would be drawn over it. This is computed from the two layouts, not observed. At rest the Island covers nothing and still shows activities. The close happens on the next turn of the main actor; Escape is given back in the same turn as the acquisition.
- Opening the Island from the keyboard, or clicking in it, while a panel is open makes the panel yield, so the panel closes. A palette is dismissed by a click elsewhere in any case.
- Not handled: the Island opening **by hover** while a panel is up. It opens over the panel and closes when the pointer leaves; it holds nothing, so Escape still reaches the panel.

A new panel takes part with two calls: `context.focus.acquire(<its id>, owner: <its module>) { close it }` just before it becomes key, and `context.focus.release(<its id>)` wherever it leaves the screen. It must be a non-activating panel: if showing it activates MONO, closing it re-activates the previous application, which the Island reads as the user turning away.

## Activities

The Island is the presenter of MonoCore's `ActivityArbiter`. The controller attaches on start (when it has a placement), observes `arbiter.current`, feeds it to the state machine, runs the duration timer and calls `finishCurrent`. It detaches on stop, during sleep, and whenever there is no placement (menu-bar-only mode, notch mode without a notch), so modules get `.dropped(.noPresenter)` instead of a backlog.

- Charger connect and disconnect are submitted by the Island itself (`kind: .power`, `coalescingKey: "power"`), when "Charger activity" is on. What changed during sleep is not announced on wake.
- Silent mode sets `arbiter.isSilenced`: only `.critical` requests are shown.
- Hidden by the user, the Island shows nothing but still lets each activity's time run, so the queue drains.

## Display modes

"Disabled" is the module switch, not a mode. There is never more than one Island.

| Mode | Resting surface | Where |
| --- | --- | --- |
| `auto` | yes | Around the camera housing of a notched display (built-in first); otherwise a tab on the primary display |
| `notch` | yes | Only around a housing. No housing: no panel, state `hidden` |
| `floating` | yes | A tab on the primary display, inside the menu bar strip, centred. If that display has a housing, it uses the housing |
| `onDemand` | no | Same place as `auto`. Appears for activities and when summoned, then returns to `hidden` |
| `menuBarOnly` | no panel | Widgets run. `IslandMenuBarView(handle:)` shows the composition in the menu bar popover. Not an activity presenter |

A floating tab rests only where the menu bar is. When `visibleFrame.maxY == frame.maxY` on its display (menu bar hidden automatically, or a full-screen Space), the placement becomes on-demand. This is re-evaluated on `activeSpaceDidChange` (and once more 700 ms later, in case the screen reports late) and on `didChangeScreenParameters`. Nothing polls.

### Kinds of display (iteration 04)

What a display is comes from what macOS reports about it, so a Mac that does not exist yet needs no new code:

| Kind | Recognised by | Default |
| --- | --- | --- |
| With a housing | `safeAreaInsets.top` above zero and the two auxiliary strips, whatever the size or the scaled resolution | Wraps the housing |
| Built-in, without a housing | `CGDisplayIsBuiltin`, no housing | Tab on the top edge |
| External | Neither. Also the only display when the lid is closed | Tab on the top edge |

The behaviour per kind (`IslandDisplayBehavior`) applies in `auto`. `off` removes that kind from the candidates; `quiet` keeps the housing alone, or a thin edge; `compact` keeps the mark even where the user's style is "Nothing", and on a housing also when the menu bar is hidden.

`automatic` steps back to `minimal` when the menu bar is hidden: there is no status item anywhere (`MenuBarReading`, from the positions of the status items' windows: no owner, no title, no permission). This is how full screen is seen.

It replaces a rule that did not work. Until 0.3.0 full screen was inferred from `visibleFrame` reaching the top of the display. **Measured on a MacBook Pro with a housing (macOS 26.7.5): `visibleFrame` is identical in and out of full screen** (top at 949 of 982), and so is the menu bar's own window. The status items go from 8 to 0.

The window list is read when something changed (display, Space, application in front), never on a timer: 0.6 to 10 ms per read, measured.

**Limits.**

- With several displays, status items are listed only for one of them. When they are on another display nothing is concluded, so full screen on the display that does not have the keyboard is not seen.

### Screen matrix

`IslandLayout.placement(screens:mode:preference:)`, simulated in `IslandGeometryTests` and `IslandDisplayModeTests`.

| Displays | `auto` | `notch` | `floating` | `onDemand` | `menuBarOnly` |
| --- | --- | --- | --- | --- | --- |
| Notched built-in | notch, rests | notch, rests | notch, rests | notch, on demand | none |
| Built-in without notch | tab, rests | none | tab, rests | tab, on demand | none |
| External primary + notched built-in | notch on built-in | notch on built-in | tab on external | notch on built-in, on demand | none |
| Clamshell (external only) | tab on external | none | tab on external | tab, on demand | none |
| No notch, menu bar hidden / full screen | tab, on demand | none | tab, on demand | tab, on demand | none |

Screen choice: `automatic`, or a display stored by its UUID (`CGDisplayCreateUUIDFromDisplayID`). While that display is absent the rule is `automatic`; the stored choice is kept and applies again when the display returns. In `notch` mode a chosen display without a housing means hidden.

## At rest (decision D55, Figma page 08)

The housing, and one mark for what is under way. No time, no percentage, nothing that moves. `IslandIdle.swift`.

| Form | On a housing | Without one | When |
| --- | --- | --- | --- |
| `.edge` | the housing and 9 points below it, with a line of 3 points at the bottom. (4 and 2 at first: hidden, because the glass goes down to 34 or 35 points where macOS reports 32, measured on a photograph.) As wide as the housing, with straight sides | 44 × 5 points at the very top; nothing at all if a menu or a status item is known to be there | Nothing is under way, or room is not known |
| `.beside` | an ear of 28 points on each side (84 before), 3 points taller than reported to end level with the glass, the glyph in the right one | a tab of 64 points (184 before) | Something is under way **and** room is known |

- **Which mark.** `IslandComposer.idleWidget`: the most prominent widget, the first in the user's order when two are equal. Prominent: battery nearly empty, focus timer, a rest for the eyes, an event about to start, music. Standard: charging, files on the Shelf. The colour is the widget's domain.
- **Room.** `IslandLayout.hasRoom` wants both the status items (window positions) and the menus, 8 points clear on each side. An application with many menus continues them past the housing, so every title counts. Not known is never taken for free.
- **Where the menus are.** `MenuBarMenus` (MonoWindows) reads the position and the size of the titles through the Accessibility API, **only if the user already granted it for Windows**. Never a title, never a request. Read when another application comes in front and when the Space changes, on a background thread, with a second look 0.9 s later; no timer. When another application comes in front, nothing is known until it has answered (one second at most for all its titles). Without the permission: always `.edge`.
- **Motion.** The shape leads (`.transition`), the glyph follows out of the housing. With Reduce Motion, a fade.
- **Measured** (optimised copy, MacBook Pro M1 Pro, 2026-12-24): 0.0 % at rest over 12 s, 17 MB. With music under way, 5 s of samples found every thread waiting; short bursts up to 4.7 % when the player says something.
- **Seen by the owner** on the MacBook Pro 14-inch (2026-12-24): the line, and the shape against the glass, with no step.
- **Not verified without a human**: the ears themselves on a real menu bar, because the measurement copy holds no permission; menus that change while the same application stays in front are seen at the next switch only.

## Widgets

Everything below the header is an `IslandWidget` (`IslandWidget.swift`, frozen contract). The controller:

- resolves `registry.resolved(order:disabled:optedIn:)` from the settings and starts those widgets with the Island; a widget enabled, disabled, registered, replaced or removed while the Island runs is started or stopped at once;
- calls `setVisible(true)` when the Island opens and `setVisible(false)` when it has finished closing (also while the menu bar view is on screen);
- stops everything in `stop()`.

The open Island is a header (time, date, pin, settings) and tiles laid out by `IslandComposer.rows`. Its height is computed before anything is drawn: `IslandLayout.boardHeight` + `expandedBodyHeight`. The tile draws the chrome (fill, 10 pt horizontal padding) and every state other than `available` (`loading`, `empty`, `locked` with the widget's `unlockAction`, `unavailable`, `error`), so all widgets fail the same way. A widget's view should not draw its own background.

Clicking a tile shows the widget's detail view in place of the tiles, in a fixed-height area per density, with the widget's `actions` in the bar. The detail belongs to one opening.

The resting Island shows the mark of one widget (`idleMark`, `compactPresence`): see "At rest". Only available widgets are candidates.

Built-in widgets (five more, off by default, are in [playful.md](playful.md)):

| Widget | Data | Lifetime |
| --- | --- | --- |
| `BatteryWidget` | IOKit power sources, pushed by the system | Holds the power feed between `start` and `stop`. `unavailable` on a Mac without a battery |
| `SystemGlanceWidget` | Mach host statistics, volume capacity | Samples only between `setVisible(true)` and `setVisible(false)`; storage once per opening |

The IOKit source runs only while someone needs it: the battery widget, or the charger activity.

## Pages

Past three rows of drawn tiles (`IslandLayout.pageHeightLimit`) the open Island is split into pages that slide sideways, like Control Centre on an iPhone. `IslandComposer.pages` makes as few pages as possible, then as even as possible, in the user's order. All have the height of the tallest, so turning one never resizes the Island. Every opening starts on the first.

- **Turning a page:** two fingers sideways on a trackpad, one wheel notch, a click on a dot, or VoiceOver's adjust action on the dots. The events come to the Island's own window; nothing is observed elsewhere. The keyboard has no part in it.
- **Cost:** only the widgets of the page on screen are `setVisible(true)`, plus those of the page a swipe is uncovering. A page off screen gets `islandIsLive == false`, so its looping drawings stop. The strip is a view of its own (`IslandPageStrip`) that a swipe moves directly and a page turn sends off with one Core Animation spring: no SwiftUI view is evaluated on the way.
- **Setting:** MONO Control ▸ Island ▸ Split into pages, on by default. Off gives one column.
- The menu bar panel keeps its single column.
- **Checked:** composition, swipe logic and widget lifetimes by tests; layout by off-screen renders; the running measurement copy stays under 1 % CPU on average, open with every widget of `bench.sh` on. **Not checked without a human:** the feel of a real swipe.

## No-interception guarantees

| Guarantee | How the code enforces it | Test |
| --- | --- | --- |
| The window is the surface plus a small margin, never a large transparent sheet | `IslandLayout.panelFrame`; margins 6 pt collapsed, 26 × 32 pt open (the shadow) | `panelFrame` |
| It grows before the surface grows, shrinks after it has settled | `IslandLayout.panelTransition` plans the two frames; `IslandController.syncPresentation` applies the first before the state change and the second from a one-shot task after the animation | `panelTransition` (the plan; applying it to a real window is not observable off screen) |
| No window when nothing is shown | `hidden` and `disabled` order the panel out (after the retreat animation); `menuBarOnly` never creates one | `menuBarOnly`, `stop` |
| The panel never becomes key or main, never activates MONO | `MonoFloatingPanel` with `allowsKeyStatus = false`, non-activating | `IslandWindowGuaranteeTests.neverKey` |
| Nothing interactive behind the camera housing | Open content starts below the housing (`expandedContentFrame`); the resting sides lie either side of it (`sideFrames`) | `expandedContentClearOfNotch`, `sidesClearOfNotch` |
| No control wider or taller than the display | `IslandLayout.size` clamps to the screen minus 8 pt | `clampsToScreen` |
| Retina alignment | `pixelAligned`, and `frame` rounds x to device pixels | `pixelAlignment` (1×, 2×, 3×) |
| Never resting over a full-screen app | Floating becomes on-demand when the menu bar is gone; a resting floating panel does not join full-screen Spaces at all (`IslandPanel.joinsFullScreenSpaces`) | `menuBarHidden`, `fullScreenSpaces` |
| Escape is taken from other applications only while the user drives the Island | `IslandEscapeKeyMonitoring` is active exactly while open **and** `isKeyboardEngaged` | `escapeMonitoring`, `IslandKeyboardEngagement…` suites, `escapeAlwaysReleased` (12 ways out) |
| No key is ever observed | There is no key monitor. The hot key is the only thing that hears a key, and only Escape | by construction |
| Pointer movement is read only inside the Island's window | An `NSTrackingArea` on the hosting view. The one global monitor is for button-down events and lives only while Escape is held | by construction; `passive` (never installed for a passive Island) |
| A press in the window's transparent margin is not an interaction | `IslandController.mouseDidGoDown` compares the point with the surface's frame | `mouseDown` |
| Nothing left after stop | timers, tasks, observers, observations, presenter, Escape, the attention watch, the keyboard holder, widgets, power source | `stop`, `stopInEveryState` |

The geometry tests are simulations over `ScreenDescriptor` values. They are not hardware validation.

## Actions

Registered while the module runs (`IslandModule.registerActions`), for the command palette, shortcuts and `mono://action/<id>`. All are in category `island`, none is destructive, none affects privacy. Each has an availability that a palette can show, and answers with an `ActionResult`.

| Identifier | Unavailable when | Result |
| --- | --- | --- |
| `island.toggle` | no display can host the Island in this mode | `success("Island opened")` or `success("Island closed")`. Engages the keyboard when it opens |
| `island.open` | no display; already pinned | `success("Island opened")`. Engages the keyboard |
| `island.close` | not open | `success("Island closed")` |
| `island.hide` | no display; already hidden by the user | `success("Island hidden")` |
| `island.show` | not hidden by the user | `success("Island shown")` |

## What iteration 03 checked, and how

"Tested" means a unit test fails without the behaviour. "Read" means the code was read and reasoned about; nothing exercises it. Nothing below was observed on the running application: the Integration agent does not launch MONO.

### Clicks outside the surface

| Claim | Status |
| --- | --- |
| In every state (`idle`, `compact`, `hover`, `expanded`, `pinned`, `dismissing`, `activity`), mode, density, with and without a detail view, on three displays, the window is the surface plus its margin (6 pt at rest, 26 × 32 pt open) and never extends above the screen edge | Tested: `windowIsSurfacePlusMargin` (geometry, not a real window) |
| `dismissing` keeps the open margin: the surface is still the open one while its content fades | Tested |
| Between two sizes the window is the union of the two frames, then the target | Tested: `transitions`. That the shrink really happens after the animation is a one-shot task in `syncPresentation`: read |
| Hidden or disabled: no window frame at all | Tested (`.zero`); `orderOut` is read |
| A press in the margin is not treated as an interaction with the Island | Tested: `mouseDown` |
| A click in the margin reaches the application underneath | **Needs a person.** Read: the margin is fully transparent except for the open surface's shadow (opacity 0.32, radius 14, offset 8 pt down). macOS passes clicks on fully transparent pixels of a borderless, non-opaque window to what is below, provided `ignoresMouseEvents` was never assigned; iteration 02 assigned it (`= false`), which is reported to disable that pass-through. The assignment was removed in iteration 03 (the default is already `false`). Whether pixels carrying a faint shadow pass clicks is the window server's decision. Worst case, to verify: a band of up to 26 pt beside and 32 pt below an **open** Island, and 6 pt around a resting one, absorbs a click that then does nothing |
| During the opening and closing animations the window is the union frame (up to the open size) for about the settling time of `MonoMotion.panel` plus 0.1 s | Read. Same question as above for the transparent part |

### Natural closing

| Claim | Status |
| --- | --- |
| Hover-opened, the Island closes 220 ms after the pointer leaves, then fades for 160 ms; a pointer that returns in either phase reverses it | Tested (state machine suites, `reversal`) |
| Every reachable state settles by its own timers once the pointer is away | Tested: `alwaysSettles` (exhaustive) |
| A click that arrives without an entered event no longer leaves an Island that nothing closes | Tested at state level (QA-I3, `clickWithoutEnter`). Whether AppKit sends the exit for a window that appeared under a stationary pointer: needs a person; `reconcilePointer` asks for the real position after each resize |
| The Island closes when another MONO surface takes the keyboard | Tested: `yields`, `passiveIslandMakesRoom`, `threeSurfaces` |

### No focus theft

| Claim | Status |
| --- | --- |
| The Island's panel cannot become key or main and is non-activating | Tested on a real `IslandPanel` object that is never put on screen |
| Nothing in the Island calls `NSApp.activate` | Read (the only `orderFrontRegardless` calls do not activate) |
| The Clipboard panel can be key, cannot be main, is non-activating, `.floating`, `.transient` | Tested on a real `ClipboardPanel` object, never shown |
| Showing and hiding the Clipboard panel never activates MONO | Tested by reading the controller's source for any activation call |
| Closing the Clipboard panel gives the keyboard back to the previous application | **Needs a person.** Read: MONO never became active, so the application that was active still is, and the system returns key status to its window when the panel is ordered out. There is no code of MONO's to restore anything, and none is needed if this holds |
| The erase confirmation (`clipboard.clear`) activates MONO, which iteration 02 never undid: a menu bar app left active with no window receives the keyboard and does nothing with it | Fixed: the application that was in front is re-activated after the alert (`NSApp.yieldActivation(to:)`, then `activate()`). The choice of application is tested; the re-activation itself needs a person |

### Interruption and reversal of animations

At state level only. The views animate whatever state the model holds (`IslandViews.swift`, another agent's file); how an interrupted spring looks is for a person and for the Performance agent's measurements.

| Claim | Status |
| --- | --- |
| `dismissing` interrupted by every event either reverses, re-pins, hides or ends on its timer | Tested (`IslandStateMachineQATests`, exhaustive) |
| A reversal cancels the dismiss timer instead of queueing behind it; an explicit close is not reversed by the pointer but is by the pin control or the shortcut | Tested: `reversal` |
| No timer can fire into a state it was not started for | Tested (exhaustive) |
| Engagement never survives a reversal by itself: a closing Island brought back by the pointer or the pin holds no Escape | Tested: `reversal` |
| The window frame during an interrupted animation: the pending shrink is cancelled and replanned from the frame the window has | Read (`settleTask?.cancel()` in `syncPresentation`) |

### Sleep

A menu bar popover left open across sleep no longer keeps the widgets sampling (QA-I5): widget visibility now also requires "not asleep", and is restored on wake if the popover is still open. Tested: `menuBarOnlyLifetime`, which was a known-issue test in iteration 02.

## Settings

`IslandSettings`, persisted on change and applied live: `displayMode`, `screenPreference`, `openTrigger`, `hoverDelayMilliseconds` (0–600), `restingStyle`, `density`, `widgetOrder`, `disabledWidgets`, `activityDuration` (1.5–6 s), `isSilent`, `showsPowerActivity`. Iteration 01's "Floating Island" switch, when it was off, is read as `notch` mode.

## Diagnostics

`handle.latency` records the time from the event that opens the Island to the first appearance of the open content: the last 200 samples, with `p50`, `p95` and `summary`. The cost is one clock read per event the Island handles; nothing runs between events.

## First run on a real housing (2026-12-23)

MacBook Pro 14-inch, macOS 26.7.5, the bench copy, window positions read from the window server. Housing: x 663 to 848, 32 points high; menu bar 33.

| Situation | Surface (window minus its 6-point margin) | Expected |
| --- | --- | --- |
| At rest, menu bar shown | x 579 to 932, centre 755.5 | Centred on the housing (755.5): **yes** |
| Status items | leftmost at 1116, 184 points clear of the wing | No overlap: **yes**, with eight items |
| Another application in full screen, at rest | x 663 to 848 | The housing alone: **yes** |
| Summoned in full screen | opens | **yes** |
| Back to the desktop | x 579 to 932 | As before: **yes** |

These are positions, not pictures. What the eye and the hand say (continuity of the black, transitions, hover, clicks beside the Island) is section N of [testing.md](testing.md).

## Not verified without a human or a notched Mac

- Hover, click, pin and Escape with a real pointer and keyboard. Whether `mouseMoved` reaches the tracking area of a non-key panel as expected; if it does not, the travelling filter is inert and the intent timer and graces still apply.
- Escape, end to end. With the Island open by hover, or pinned and left: press Escape in another application (a dialog, a full-screen video, Vim) and see that it gets it, at the first press. Opened with ⌃⌥I: Escape closes it. Opened with ⌃⌥I, then a click in another window: Escape goes to that window and the Island stays. A click on a tile, then Escape with the pointer still on the Island: it closes.
- That the global monitor for mouse-button-down events is delivered without any permission on this version of macOS (the SDK header says so; no run confirmed it), and that no permission prompt appears when the Island first takes Escape.
- That the panel's `sendEvent` sees the button-down of a click on a non-key, non-activating panel.
- Clicks in the transparent margin around the Island and in its shadow, at rest and open (see "Clicks outside the surface").
- The Clipboard history closing: the application that was in front has the keyboard again without a click. The same after the "Clear clipboard history?" alert.
- The Island closing when the Clipboard history opens, and whether that reads as natural.
- Any notched display: the housing geometry the system reports, the Island around it, full-screen Spaces there.
- That `NSScreen.visibleFrame` reaches the top of the screen in a full-screen Space and with an auto-hidden menu bar, and when it does so relative to the Space-change notification.
- The window growing before and shrinking after each animation, the retreat when an on-demand Island leaves, animation smoothness, frame rate.
- Sleep and wake, plugging the charger, display hot-plug, lid close, a display chosen by UUID surviving a reconnect.
- Latency figures: the recorder is tested with synthetic values; real numbers need the running app.

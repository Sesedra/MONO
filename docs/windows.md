# MONO Windows

Window placement from the keyboard: halves, thirds, quarters, centre, maximise, move to another display, a visual layout picker, undo and restore, and work profiles the user creates. Built in iteration 03. Off by default (decision D17).

> **State of verification.** The build machine has not granted the Accessibility permission to any copy of MONO, and the iteration's rules forbid granting it. Everything that touches a real window is therefore **not verified on this Mac**: `Sources/MonoWindows/AXWindowSystem.swift`, the real panel and the real preview overlay have never run against another application's window. What is verified is the engine, the geometry, the picker, the profiles, the permission flow and the module lifetime, against a fake window system (`Tests/MonoWindowsTests`). The procedure in [Manual verification](#manual-verification) is what a person with the permission granted must follow before any of the real behaviour is called working.

## What it does

| Action | Identifier | Default shortcut |
| --- | --- | --- |
| Choose a Layout… (the picker) | `windows.showPicker` | ⌃⌥W |
| Left / Right / Top / Bottom Half | `windows.leftHalf` … `windows.bottomHalf` | ⌃⌥← ⌃⌥→ ⌃⌥↑ ⌃⌥↓ |
| Maximise (in the usable area, never native full screen) | `windows.maximise` | ⌃⌥↩ |
| Centre (keeps the window's size) | `windows.centre` | ⌃⌥C |
| Left / Centre / Right Third, Left / Right Two Thirds | `windows.leftThird` … | none, assignable |
| Four quarters | `windows.topLeft` … `windows.bottomRight` | none, assignable |
| Next / Previous Display | `windows.nextDisplay`, `windows.previousDisplay` | ⌃⌥⌘→ ⌃⌥⌘← |
| Restore Previous Position | `windows.restore` | ⌃⌥⌫ |
| Undo Last Placement | `windows.undo` | none, assignable |
| Allow MONO to Move Windows… | `windows.allowAccess` | none |
| One per work profile | `windows.profile.<uuid>` | none |

The defaults do not collide with MONO's own (⌃⌥I, ⌃⌥O, ⌃⌥V, ⌃⌥Space); a test asserts it. ⌃⌥ + arrows is also Rectangle's convention: a user who runs both will see the shortcut centre report the conflict and can rebind.

Every action answers with an `ActionResult`:

| Situation | Result |
| --- | --- |
| The window is where the layout asked, within one point | `.success()` |
| The window moved and its application limited it | `.success(message:)` naming the dimension |
| Accessibility not granted, or withdrawn | `.permissionRequired(.accessibility)` |
| Nothing to act on (no window, MONO in front, full screen, minimised, no other display, nothing to undo…) | `.unavailable(reason:)` |
| The window closed or changed, the application did not answer or refused | `.failed(message:)` |
| The user dismissed a profile preview | `.cancelled` |

`WindowDidPlaceEvent(layoutTitle:outcome:)` is published on the event bus each time a request reached a window: `placed`, `constrained` or `failed`. The title is the layout's localisation key ("Left Half", "Undo Last Placement", or "Work Profile" for a whole profile). It never carries a window title, an application or a profile name.

## Architecture

```
WindowsModule ── registers actions and shortcuts, owns the service's lifetime
 └ WindowsService ── results, events, the one surface on screen, focus arbitration
    ├ WindowsEngine ── capture, verify, apply, read back, history, profiles   (pure logic over WindowSystem)
    │   └ WindowSystem (protocol) ── AXWindowSystem in production, a fake in tests
    ├ WindowsPanelPresenting ── WindowsPanelController (NSPanel) / a recorder in tests
    └ WindowsOverlayPresenting ── WindowsOverlayController (click-through windows) / a recorder in tests
WindowsHandle ── long-lived, observable, what the app shell and the settings pane hold
WindowsSettings ── gap, Island feedback switch, profiles (persisted at once)
```

- `WindowGeometry.swift`, `WindowLayout.swift`, `WorkProfile.swift`: pure values. No AppKit call, exhaustively tested.
- `WindowsPanelModels.swift`: the three view models (`WindowsPickerModel`, `WindowsProfileRunModel`, `WindowsPermissionModel`). All behaviour of the surfaces lives there; `WindowsPanelViews.swift` only draws.
- `AXWindowSystem.swift` is the only file that moves a window through the Accessibility API. `MenuBarMenus.swift` reads where the menu titles are, for the resting Island (D55); nothing else imports it.

### Geometry

- **Usable area** of a display: `NSScreen.visibleFrame` (no menu bar, no Dock, wherever the Dock is; a hidden Dock or menu bar is reported as free space by the system and used as such), intersected with the display, and never above the bottom of the camera housing (`safeAreaInsets.top`) even when the system reports the top as free.
- **Layouts** are unit rectangles of the usable area. Edges are rounded, not sizes, so neighbours meet exactly: left half + right half is the whole area on any width.
- **Coordinates** are converted in one place (`DisplayArrangement`): AppKit has its origin at the bottom-left of the primary display with y up; the Accessibility API positions a window by its top-left corner, origin at the top-left of the primary display, y down. `axY = primary.maxY − appKit.maxY`. Displays left of, above or below the primary one simply have negative coordinates in one or both systems. The scale factor never enters: everything is in points.
- **Which display** a window is on: the largest overlap; equal overlaps go to the display containing the centre; a window touching no display belongs to the nearest.
- **Next / previous display** walks the displays left to right, then top to bottom, wraps around, and keeps the window's relative position and proportion.
- **Gap** (setting, default 0, at most 32 points): the full gap against the borders of the usable area, half on each side of an inner edge, so two tiled windows are one gap apart.
- **A display disconnected** between capture and placement: nothing computed at capture time is reused. The frame is recomputed from the window's current frame and the displays attached at that moment; "next display" with one display left answers "There is no other display".

### Target capture

The window to act on is the **focused window of the frontmost application at the moment the shortcut fires or the picker is summoned** (`WindowsEngine.captureTarget()`), before any MONO surface takes the keyboard. MONO's panels are non-activating, so the frontmost application stays the user's while the picker or the Command palette is open.

Refused at capture, with the reason: MONO itself in front, a background application, no focused window, a sheet or system dialog, a minimised window, a full-screen window.

Right before anything is applied the identity is checked again (`WindowsEngine.apply(to:…)`):

1. the process is not MONO, by process identifier and by bundle identifier;
2. the process still runs and is still the same application (bundle identifier) and a regular one;
3. the window element is still valid, is a window, is not minimised, is not full screen.

If any check fails, the request ends with that reason. Nothing else is moved in its place: there is no fallback to "whatever is in front now".

### Applying a frame

Order of the requests, and why:

1. **Size**: so that a window leaving a large display for a smaller one already fits when it arrives. Skipped when the size is already right.
2. **Position**: may move the window to another display.
3. **Read the frame back.**
4. **Size again**, only if the size read is not the target: on the display it came from, the first request may have been cut to what that display could hold. Then read again.
5. **Position again**, only if the application kept another size: the window is settled against the edges of the usable area (a right half that insists on being wider ends against the right edge instead of hanging off the display). Then read again.

A window already at its destination receives nothing. A window whose size is not settable is only moved. A window whose position is not settable is left alone.

Every message is bounded by `AXUIElementSetMessagingTimeout` (0.5 s, set on each element MONO keeps, because the header says the timeout belongs to the element object). The first unanswered message ends the request: an application that hangs costs one timeout, not one per attribute. Inside one request that names the same application several times (a profile with several lines for it, the undo of one), nothing more is sent to it after its first unanswered message; the next request asks again (registry QA3-56).

### Outcome

Decided from the frame read back (`PlacementOutcome.classify`), tolerance one point:

| Outcome | Meaning |
| --- | --- |
| `placed` | The frame is the target |
| `constrained([…])` | The window moved; the set says what the application limited: `minimumWidth`, `minimumHeight` (it stayed larger), `maximumWidth`, `maximumHeight` (it stayed smaller: a maximum size or a size that moves in steps, like a terminal), `fixedSize` (not resizable), `position` |
| `failed(issue)` | Nothing useful happened. `refused` when the application answered and left the window where it was, `system(code)` with the `AXError` when it also returned one, `notResponding`, `windowClosed`, `targetChanged`, `notMovable`, `permissionMissing`… |

### History

In memory only, never persisted, dropped when the module stops.

- **Restore previous position** returns the focused window to the frame it had before MONO first moved it. If the user moved the window by hand since MONO's last placement, that hand-made position becomes the new "before".
- **Undo last placement** reverts the most recent change MONO made, whichever it was: a placement, a restore, or a whole profile (one step for all its windows). It acts on the windows MONO changed, not on whatever is in front.
- Bounds: 64 windows (least recently placed evicted), 32 undo steps.
- A window that closed is forgotten the next time it is looked at; an application that quit takes all its windows with it. No observer is kept on other applications to learn about closings.

### The picker

`MonoFloatingPanel` with `allowsKeyStatus = true`, holding `FocusSurfaceID.windowsPicker` through the `KeyboardFocusArbiter`: another MONO surface taking the keyboard closes it, and it closes whichever surface held the keyboard when it opens.

- The header names the application whose window would be placed, and each tile shows the shortcut in effect for its layout (none when it is unassigned).
- Arrow keys move in two dimensions and stop at the edges; Tab and Shift-Tab walk every layout; hovering or clicking a tile selects it, clicking applies.
- The selection is **previewed** as a translucent rectangle drawn in a separate borderless, non-activating, click-through window at the destination frame. Moving the selection sends nothing to the application.
- **Return** applies; **Escape** cancels and leaves the window untouched. Clicking elsewhere cancels too.
- If applying fails (the window was closed meanwhile), the picker stays and says why.
- A layout shortcut pressed while the picker is open acts at once and closes the picker.
- Focus: the panel never activates MONO, so the target application keeps the keyboard when the panel closes. If MONO did end up in front, the target application is activated (`NSRunningApplication.activate`).

### Work profiles

A profile is a name chosen by the user and a list of assignments: application (bundle identifier) → layout or custom rectangle → display (current, main, built-in, first external, or one display by its stable UUID) with a rule when that display is absent (stay on the current display, use the main display, or leave the window alone). MONO ships no preset; "Design" and "Development" are only examples of what a user might call theirs.

- **Capture**: "Capture Front Window" in the editor adds the application just behind MONO Control at its window's current position; "Use Current Position" does the same for a line that exists. The frame is read and stored as a named layout when it matches one, as a custom rectangle of its display's usable area otherwise. Nothing moves, and nothing but the frame is read.
- **Preview** (`windows.profile.<uuid>`, or Preview… in the settings): overlay rectangles for every window that would move, and the list of what would happen per application.
- **Apply only on explicit confirmation**: Return or the Apply button in the preview. Escape answers `.cancelled`.
- Applying never launches an application: one that is not running is a line of the report.
- The permission is read again before each assignment. Withdrawn in the middle: what was placed stays placed, the rest is reported as "Permission withdrawn".
- **Report**, one line per assignment: placed, placed with limits (and which), not placed and why (application not running, hidden, no window on the current Space, full screen, minimised, display not connected, did not answer, refused, permission withdrawn). A partial failure gives `.failed(message: "Some windows could not be placed")`; nothing is summarised away.
- Two assignments for the same application take two different windows, in the order the application lists them.
- Bounds: 32 profiles, 24 assignments each, names of 60 characters.
- Stored profiles are read one by one: a profile or a line that cannot be read is left out and the others are kept; two profiles stored with the same identifier are both kept, the second under a new one (registry QA3-53, QA3-58). Reading never rewrites what is stored; the next change to a profile does. There is no version number in the stored value: a layout this version does not know reads as Maximise (QA3-68).

## The Accessibility permission

Decision D19. The module starts, registers its actions and shortcuts, and can be configured without the permission. It reads the permission (`PermissionProviding.currentStatus(of: .accessibility)`, which is `AXIsProcessTrusted()`) at every action, because the user can withdraw it at any time.

The first time an action needs it:

1. MONO shows its own explanation (the Windows panel), with the permission's real state. Nothing has been asked of macOS yet.
2. **Continue** calls `PermissionCenter.request(.accessibility)`, which calls `AXIsProcessTrustedWithOptions` with `kAXTrustedCheckOptionPrompt`. macOS then shows its own alert and adds MONO to the Accessibility list. `PermissionCenter` does this at most once per launch.
3. **Open System Settings** opens Privacy & Security ▸ Accessibility. The explanation stays on screen while the user is there and re-reads the state when an application is activated and when it becomes key again. There is no timer. It stays registered with the keyboard arbiter meanwhile, so another MONO surface opening closes it.
4. The next action works. Nothing needs to be restarted.

Keys of the explanation:

| Key | Action |
| --- | --- |
| ⌘↩ | Continue: lets macOS ask. Plain Return never does (QA3-64) |
| ⌘O | Open System Settings (by key position) |
| esc | Close; nothing is asked |

A refusal changes nothing else: Windows keeps running, its actions answer `.permissionRequired(.accessibility)`, and no other module depends on it (`ModuleCatalog.windows` lists the permission as optional).

The `windows.allowAccess` action opens the same explanation, for a caller (a palette) that received `.permissionRequired` from an availability check and wants to offer the next step.

### What MONO does with the permission

- Reads, for the focused window of the frontmost application or for the windows of an application named by a profile: role, subrole, position, size, minimised, full-screen, and whether position and size are settable.
- Writes position and size of those windows.

### What MONO does not do with it

- It does not read window titles, window contents, text fields, documents or any other element of another application. The `WindowSystem` protocol has no method for it, and a test fails if the sources of the module name any such attribute.
- It does not post keyboard or mouse events, press buttons, or perform accessibility actions.
- It does not observe other applications (`AXObserver` is not used).
- **It does not paste for Clipboard.** Nothing in this flow is shared with another module: there is no "trusted" helper another module could call, `MonoWindows` exposes no event-posting API, and `PermissionCenter.request(.accessibility)` only shows the system's prompt. Pasting into other applications stays unimplemented.
- It does not persist or log which application or window the user was working in. Profiles store bundle identifiers the user chose; the log carries outcome tokens and `AXError` codes.

## SDK audit

Checked against the headers of the installed SDK (macOS 27.2, Command Line Tools), `ApplicationServices.framework/Frameworks/HIServices.framework/Headers`.

| Symbol | Header | Use |
| --- | --- | --- |
| `AXIsProcessTrusted()` (10.4) | `AXUIElement.h` | Read the permission, in `MonoPermissions` |
| `AXIsProcessTrustedWithOptions`, `kAXTrustedCheckOptionPrompt` (10.9) | `AXUIElement.h` | The system prompt, only in `SystemPermissionRequester`. "Prompting occurs asynchronously and does not affect the return value." |
| `AXUIElementCreateApplication` | `AXUIElement.h` | One element per application messaged |
| `AXUIElementSetMessagingTimeout` (10.4) | `AXUIElement.h` | 0.5 s on every element. "Setting the timeout on another accessibility object sets it only for that object, not for other accessibility objects that are equal to it." |
| `AXUIElementCopyAttributeValue` | `AXUIElement.h` | Focused window, main window, window list |
| `AXUIElementCopyMultipleAttributeValues` (10.4) | `AXUIElement.h` | One round trip for a window's state |
| `AXUIElementIsAttributeSettable` | `AXUIElement.h` | Movable? Resizable? |
| `AXUIElementSetAttributeValue` | `AXUIElement.h` | Position and size, nothing else |
| `AXValueCreate`, `AXValueGetValue`, `AXValueGetType`, `kAXValueTypeCGPoint`, `kAXValueTypeCGSize` | `AXValue.h` | Wrapping points and sizes |
| `kAXFocusedWindowAttribute`, `kAXMainWindowAttribute`, `kAXWindowsAttribute`, `kAXRoleAttribute`, `kAXSubroleAttribute`, `kAXPositionAttribute`, `kAXSizeAttribute`, `kAXMinimizedAttribute` | `AXAttributeConstants.h` | Read |
| `kAXWindowRole`, `kAXStandardWindowSubrole`, `kAXDialogSubrole`, `kAXFloatingWindowSubrole`, `kAXSystemDialogSubrole`, `kAXSystemFloatingWindowSubrole` | `AXRoleConstants.h` | What is a placeable window |
| `kAXErrorAPIDisabled` (−25211), `kAXErrorInvalidUIElement` (−25202), `kAXErrorCannotComplete` (−25204), `kAXErrorAttributeUnsupported` (−25205), `kAXErrorNoValue` (−25212) | `AXError.h` | Not trusted / closed / no answer / absent |

Three things to know:

- **`"AXFullScreen"` has no constant in the SDK headers** (only `kAXFullScreenButtonAttribute` is declared). Windows list it among their own attributes and it is read through the public `AXUIElementCopyAttributeValue`. MONO reads it to recognise a full-screen window and leave it alone, and never writes it. If an application does not report it, a full-screen window is not recognised as such; the placement then moves it inside its own Space or is refused by the application, and the read-back reports what really happened. This reading is a choice; without it, "full screen" cannot be told from "maximised" with public API.
- **`kAXTrustedCheckOptionTargetBundleIdentifier` and `kAXTrustedCheckTargetAllApplications`** (the per-application trust that `docs/research/api-compatibility.md` records for macOS 27.3) **are not in this SDK** (27.2). MONO does not use them. If a later macOS lets the user restrict which applications MONO may control, a restricted application will answer with an error and the placement will be reported as failed with that code; MONO has no dedicated message for it yet.
- **`CGWindowListCopyWindowInfo`** (CoreGraphics) is used for one thing: the front-to-back order of regular applications with a window on screen, to find "the application just behind MONO Control" for the profile editor's capture button. Only `kCGWindowOwnerPID` and `kCGWindowLayer` are read. It is documented as not requiring Screen Recording for these keys; not verified on this Mac.

Not used, on purpose: `_AXUIElementGetWindow` and every other private symbol (Rectangle relies on it to map an element to a `CGWindowID`; MONO never needs the window ID), `AXObserver`, `AXUIElementPerformAction`, `CGEvent`, CGS/SkyLight, Spaces, Dock internals, ScreenCaptureKit, `AXEnhancedUserInterface` (an undeclared attribute that Rectangle toggles to stop some applications animating their resize; see Limits).

## What works with which kinds of windows

Expected from the API's documented behaviour and from what the benchmarked window managers report. **None of this was observed on this Mac.**

| Window | Expected | How it is reported |
| --- | --- | --- |
| Ordinary resizable windows (Finder, Safari, TextEdit, most AppKit and Catalyst apps) | Placed exactly | `placed` |
| Windows with a minimum size (System Settings, Music, many Electron apps) | Moved, larger than small layouts, settled against the edge | `constrained` with `minimumWidth` / `minimumHeight` |
| Windows that size in steps (Terminal and other terminals, by character cell) | A few points smaller than the layout | `constrained` with `maximumWidth` / `maximumHeight` |
| Fixed-size windows (Calculator, About panels, some preferences windows) | Moved, size kept | `constrained` with `fixedSize` |
| Dialogs and floating panels | Placed like windows | `placed` or `constrained` |
| Sheets, system dialogs, popovers, menus | Not touched | `unavailable`: "This is not a window that can be placed" |
| Minimised windows | Not touched | `unavailable`: "The window is minimised" |
| Native full-screen windows, including tiled full-screen pairs | Not touched | `unavailable`: "The window is in full screen" |
| Windows on another Space | Not seen: the Accessibility API lists the windows of the current Space | Profiles: "No window on the current Space" (the same answer as an application with no window open; the public API cannot tell the two apart) |
| Hidden applications (⌘H) | Not touched | Profiles: "The application is hidden" |
| MONO's own windows (Control, the Island, the picker, the palette) | Never touched | `unavailable`: "MONO does not move its own windows" |
| Background and menu bar applications | Not touched | `unavailable` |
| Applications that do not answer | One 0.5 s timeout | `failed`: "The application did not answer" |
| Applications that ignore the request (some games, some Java and X11 windows) | Nothing moves | `failed`: "The application left the window where it was" |
| Sandboxed or hardened applications that refuse Accessibility clients | An error from the system | `failed` with the `AXError` code |

## Limits

- **Not verified against real windows** (see the top of this page).
- No Spaces management: MONO cannot move a window to another Space, see windows on other Spaces, or leave a full-screen Space. No public API exists (decision D22).
- No window thumbnails: previews are geometric (decision D22; thumbnails need Screen Recording).
- No drag-to-edge snapping: it needs an event tap. Not planned in this iteration.
- The frame is read back immediately after the last request. An application that applies a resize asynchronously or animates it could be read mid-way and reported as `constrained` or `refused` although it ends up placed. Rectangle works around this for some applications by toggling `AXEnhancedUserInterface`, which is not a declared attribute; MONO does not. To be watched in the manual verification (step 7).
- `AXIsProcessTrusted()` can stay `false` for a running process right after the permission is granted on some macOS versions; if step 3 of the manual procedure shows this, the explanation must say "quit and reopen MONO".
- Stage Manager and macOS's own window tiling (macOS 15 and later) may move windows after MONO does. Not handled.
- A profile identifies an application by bundle identifier: two instances of the same application are not distinguished, and windows are taken in the order the application lists them (front to back), not by title.
- "Capture" reads one window per application.
- ⌃⌥ + arrows are also the defaults of other window managers.

## Measuring

`WindowsHandle.diagnostics` (`WindowsDiagnostics`) accumulates, since the module started: the number of requests that reached a window, the last, longest and mean duration of a request in seconds (capture, verification, messages to the application, read-back), and the number and last duration of requests refused before reaching a window.

- **Without the permission** (measurable today, on a bench copy): call `services.windows.place(.leftHalf)` in a loop from a debug command and read `services.windows.diagnostics`. The handle goes straight to the service, as a global shortcut does; `ModuleActionRegistry.run("windows.leftHalf")` and `mono://action/…` stop at the availability check and never reach the engine. Each request is then a refusal: one `AXIsProcessTrusted()` (about 45 µs per call measured on this Mac, outside MONO, in a 1000-call loop) and no message to any application; `refusals` and `lastRefusalDuration` say so. The first refusal also opens the explanation panel: dismiss it (`services.windows.dismissSurface()`) or measure with it open, it is not rebuilt.
- **With the permission** (a person, on a Mac where it is granted): alternate `place(.leftHalf)` and `place(.rightHalf)` on a TextEdit window fifty times, the same way or with the shortcuts, and read `placements`, `meanDuration`, `longestDuration`. A shortcut placement is about ten round trips to the application: capture (focused window, one grouped read of the state, two "is it settable" questions), verification (the same three again), size, position, one grouped read of the frame; two or four more when the application keeps another size. No figure exists yet.

## Wiring into the app

Done in iteration 03, wave 2 (`Sources/MonoApp/AppServices.swift`, `ModuleAdapters.swift`, `SettingsWindow.swift`, `StatusItem.swift`); see [architecture.md](architecture.md), "Adapters between features".

- `ModuleCatalog.windows` is `.available`, off by default, Accessibility optional.
- The module, the handle and the settings pane share the app's `PermissionCenter` and `KeyboardFocusArbiter`; everything that opens System Settings goes through `AppServices.openPermissionSettings`.
- **Target from the palette**: `WindowsHandle.designatedApplication` is asked by the engine at every capture and every availability check. The app shell answers with the application the Command palette was opened over, so a layout run from the palette places the window the user came from. `nil` (the palette is closed): the application in front. A designated application that quit is not replaced by whatever is in front.
- **Island feedback**: `WindowsIslandFeedback` turns `WindowDidPlaceEvent` into a low-priority, coalesced activity when `showsIslandFeedback` is on (the default).
- **Palette**: a layout whose availability is `.permissionRequired(.accessibility)` is listed with that state; Return shows the palette's notice, whose button ("Allow Access…") opens the explanation of this module, the same as `windows.allowAccess`.
- **`mono://`**: no action of Windows runs from a URL unless the copy was launched for automation; MONO Control opens on the Windows pane instead. A profile cannot be named in a URL (the parser refuses the hyphens of its identifier).
- **Measuring**: `mono://diagnostics/windows?count=N` in a copy launched with `-mono.automation.trusted YES` runs N placements through `WindowsHandle.place`, dismisses the explanation the first refusal opened, and logs one line: whether Accessibility is granted, the outcomes by kind, and `WindowsDiagnostics`.
- `WindowReference` is the module's handle on a window; it was not called `WindowRef` because Carbon declares that name and every file importing AppKit would find it ambiguous.

## Manual verification

For a person, on a Mac where they are willing to grant Accessibility to a **separate copy** of MONO (the demo copy, bundle identifier `studio.sedra.mono.demo`), not to the installed one. Each step states what must be seen. Anything else is a defect: please open an issue.

Preparation: build the demo copy, launch it, turn **Windows** on in MONO Control ▸ Windows. Open TextEdit (a document window), Terminal, Calculator, System Settings and Safari.

1. **No permission, nothing happens by itself.** After turning Windows on, no system alert appears and System Settings ▸ Privacy & Security ▸ Accessibility does not list the copy yet.
2. **Explanation first.** Click TextEdit, press ⌃⌥←. Expected: MONO's panel "Moving windows needs your permission", state "Not granted"; the TextEdit window has not moved; no system alert yet.
3. **The system prompt.** Press Continue. Expected: the macOS alert about Accessibility. Open System Settings from it or from the panel, switch the copy on. Expected: MONO's panel, still on screen, turns to "Granted" when you click it or switch application. *If it does not, note whether quitting and reopening the copy is needed.*
4. **Halves.** Click TextEdit, press ⌃⌥←, ⌃⌥→, ⌃⌥↑, ⌃⌥↓. Expected each time: the window fills exactly that half of the area between the menu bar and the Dock, no gap, no overlap with the Dock, and the Island (if on) confirms.
5. **Maximise and centre.** ⌃⌥↩: the window fills the usable area; the menu bar and Dock stay visible; it is **not** in a full-screen Space. ⌃⌥C: the window keeps its size and is centred.
6. **Restore and undo.** ⌃⌥⌫ returns the window to where it was before step 4. In MONO Control ▸ Windows, assign a shortcut to Undo Last Placement; place twice, undo twice: each undo steps back once.
7. **Minimum size.** Click System Settings, ⌃⌥→ then assign and use "Right Third". Expected: the window is wider than a third, its right edge on the display's right edge, and the result says the application limited the width. *Note whether the report matches what you see (asynchronous resize).*
8. **Size steps.** Terminal, ⌃⌥←. Expected: nearly the left half; reported as limited, not as placed, if it is a few points short.
9. **Fixed size.** Calculator, ⌃⌥→. Expected: it moves to the top-left corner of the right half and keeps its size; reported as not resizable.
10. **Full screen.** Put Safari in full screen (green button), press ⌃⌥←. Expected: nothing moves; the result says the window is in full screen. Leave full screen.
11. **Minimised and no window.** Minimise the TextEdit window and press ⌃⌥←: nothing moves, a reason is given. Click the desktop (Finder, no window): "No window to place".
12. **MONO's own windows.** With MONO Control in front, press ⌃⌥←. Expected: MONO Control does not move.
13. **The picker.** Click TextEdit, press ⌃⌥W. Expected: the picker appears; TextEdit's title bar stays active-looking; a translucent rectangle shows the left half. Arrow keys move the selection in two dimensions and the rectangle follows; the TextEdit window does not move. Clicks pass through the rectangle. Press Escape: everything disappears, TextEdit still has the keyboard (type a letter), the window never moved. ⌃⌥W again, choose a quarter, Return: the window goes there, typing still reaches TextEdit.
14. **Picker and other MONO surfaces.** With the picker open, press ⌃⌥V (Clipboard, if on) or ⌃⌥Space (Command): the picker closes, the other opens, never both.
15. **Closed target.** ⌃⌥W on a TextEdit window, close that window with the mouse (the picker closes: you clicked elsewhere). Then: open the picker over a window, have another application close it if you can (a script is not required): the picker must say the window was closed and move nothing else.
16. **Second display** (if available). ⌃⌥⌘→ moves the window to the other display keeping its proportions; again brings it back. Arrange the displays left, above and below in System Settings and repeat: the window must land on the right display, inside its usable area. On a display with a camera housing: ⌃⌥↩ never puts the title bar under the housing. Unplug the display while the picker is open: the preview moves to the remaining display.
17. **Profile.** MONO Control ▸ Windows ▸ New Profile, name it, add TextEdit and Safari, choose layouts, use "Use Current Position" on one. Preview…: rectangles appear where the windows would go, the list says "Will move"; nothing has moved. Cancel: nothing moved. Preview… again, Apply: the windows go there, the report says "Placed" for each.
18. **Partial failure.** Add an application that is not running to the profile, quit nothing, apply: it is **not launched**; its line says it is not running; the others are placed.
19. **Withdrawal.** Switch the copy off in the Accessibility list. Press ⌃⌥←: MONO's explanation, state "Not granted", nothing moves. Clipboard, Command and the Island still work.
20. **Stop.** Turn Windows off: its shortcuts no longer do anything; no panel or rectangle remains.

Record for each step: seen / not seen, the macOS version, and for steps 4, 7, 8 and 9 whether the reported outcome matched the window.

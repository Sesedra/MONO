# Architecture

MONO is a modular monolith: one process, one Swift package, one target per module. Modules are compile-time boundaries with typed interfaces, not separate processes. There are no XPC services, helpers or daemons.

## Constraints that shaped it

- **Builds with the Xcode Command Line Tools alone.** No Xcode project, no asset catalog, no `xcodebuild`. `scripts/build.sh` compiles with SwiftPM and assembles `MONO.app` by hand (binary, `Info.plist`, icon, `.lproj` folders, ad-hoc signature).
- **macOS 14 minimum.** `@Observable`, `SMAppService`, `symbolEffect`, animation completions and `NSScreen` notch geometry are all available there. Newer APIs are gated with `#available` (the glass material on macOS 26+).
- **Swift 6 language mode**, strict concurrency. UI and lifecycle are `@MainActor`; the SQLite wrapper is an actor.
- **No third-party dependency.** SQLite is the system library; hot keys, power and screen geometry are system frameworks.

## Targets and dependency rules

```
                 ┌────────────────────────────────────────┐
                 │                MonoApp                 │  app shell: menu bar, MONO Control,
                 │ (the only target that sees everything) │  onboarding, composition root,
                 └──┬───────────────┬──────────────────┬──┘  adapters between features
        ┌───────────┘               │                  └───────────┐
        ▼                           ▼                              ▼
  feature targets              service targets
  MonoIsland  MonoClipboard    MonoStorage  MonoPermissions  MonoShortcuts
  MonoCommand MonoWindows           ▲             │               │
        │   │      └────────────────┘ (Clipboard, Command)        │
        │   └──────────────────────┬──────────────┴───────────────┘
        ▼                          ▼
  MonoDesignSystem              MonoCore
   (no dependency)           (no dependency)
```

- `MonoCore` and `MonoDesignSystem` depend on no other MONO target.
- Service targets depend on `MonoCore` only.
- Feature targets depend on `MonoCore` and `MonoDesignSystem` (Clipboard and Command also on `MonoStorage`, because they keep records). **A feature never imports another feature.** Features cooperate through contracts declared in `MonoCore`, and where two features must meet, the adapter lives in `MonoApp` (see [Adapters between features](#adapters-between-features)).
- `MonoApp` wires concrete services to modules in `AppServices` (the composition root). `MONO` is a three-line executable that calls `MonoApplication.run()`.
- Two development tools live in the package and are never part of `MONO.app`: `MonoSnapshots` (off-screen renders of views) and `MonoClipboardBench` (synthetic data and timings). `scripts/build.sh` builds the `MONO` product only.

SwiftPM enforces this: a target cannot import what it does not declare. There are no circular dependencies.

The specification suggested one package per module under `Packages/`. A single `Package.swift` with one target per module gives the same isolation with one manifest, one build graph and no cross-package version plumbing. Modules that are not implemented yet (`Monitor`, `Shelf`, `Creative`) have no target: they exist as catalog entries and as contracts in `MonoCore`.

## MonoCore

| Type | Role |
| --- | --- |
| `ModuleID`, `ModuleDescriptor`, `ModuleAvailability` | Static description of a module, including `.planned(iteration:)` |
| `MonoModule` | `start(context:)` / `stop()` |
| `ModuleContext`, `ModuleScope` | What a module receives; where it registers what must die with it |
| `ModuleManager` | Registration, lazy instantiation, enable/disable, dependencies, permissions, persistence, observation |
| `ModuleCatalog` | The seven modules MONO knows. Four are `.available`: `island` and `command` are on by default, `clipboard` and `windows` are off until the user turns them on (D17). `windows` lists Accessibility as an *optional* permission, so a refusal never blocks the module (D19) |
| `ModuleEventBus`, `ActivityArbiter`, `ModuleActionRegistry`, `KeyboardFocusArbiter`, `Contracts.swift` | Orchestration between modules (below) |
| `ModuleAction`, `ActionResult`, `ActionAvailability`, `ActionCategory` | What a module offers to the shell, the palette, shortcuts and `mono://`; what it answers; the heading it is filed under (`ActionCategory.title`) |
| `MonoLog` | One log category per area: `app`, `lifecycle`, `island`, `clipboard`, `command`, `windows`, `shortcuts`, `storage` |
| `PreferencesStoring`, `PreferenceKey` | Typed key-value preferences |
| `PermissionKind`, `PermissionProviding` | Read-only permission state |
| `KeyCombo`, `ShortcutDefinition`, `ShortcutRegistering` | Shortcut model and the registration interface |
| `observeContinuously` | Re-arming wrapper over `withObservationTracking` |

### Module lifecycle

States: `unavailable(plannedIteration)`, `disabled`, `starting`, `running`, `stopping`, `blocked(reason)`, `failed(message)`, `suspended`.

Guarantees, each covered by a test in `MonoCoreTests`:

1. **Lazy.** Registering a module stores a factory. The instance is created on first start and released on stop.
2. **Serialised.** Lifecycle operations run one after another; toggling quickly cannot interleave a start with a stop.
3. **Clean stop.** After `stop()`, the manager cancels the module's `ModuleScope` (tasks and cleanups) and unregisters every shortcut it owns, whatever the module itself did.
4. **Dependencies.** Enabling a module enables and starts its dependencies first. Disabling a dependency stops its dependents, which stay enabled and resume when it comes back.
5. **Permissions.** A module with a missing required permission is `blocked`, not running, and is re-evaluated when the app becomes active (the user may have just granted it). Other modules are unaffected.
6. **Failures are contained.** A throwing `start` yields `.failed(message)`, with everything it registered torn down.
7. **Persistence.** The user's choice is stored as `module.<id>.enabled` and restored at launch.
8. **Observable.** `ModuleManager` is `@Observable` for SwiftUI and offers `stateChanges()` as an `AsyncStream`.

### Orchestration (iteration 02)

The lifecycle manager grew into an orchestrator, without becoming a singleton or a process: `ModuleManager` owns three small services and hands them to every module through `ModuleContext`. None of them has a timer or a thread; with nothing happening they do nothing.

| Service | Role | Guarantee |
| --- | --- | --- |
| `ModuleEventBus` | Typed publish/subscribe between modules. Event types are declared in `Contracts.swift` | Synchronous, ordered delivery; an event published from a handler is delivered after the current one; a module's subscriptions end when it stops |
| `ActivityArbiter` | Decides which transient activity is shown when several modules ask at once | One at a time; higher priority pre-empts; equal priority queues in order; a coalescing key replaces instead of queueing; bounded queue; silent mode keeps only critical; nothing is kept when no presenter is attached |
| `ModuleActionRegistry` | Actions modules expose (`island.toggle`, `clipboard.showHistory`, `windows.leftHalf`…), reachable from the shell, from `mono://action/<id>` and from the Command palette | A module's actions disappear with it; an action answers with an `ActionResult`; one that cannot run now says why (`ActionAvailability`) and is not run |
| `KeyboardFocusArbiter` (iteration 03) | The one keyboard holder among MONO's surfaces: the palette, the Clipboard history, the layout picker, the Island while the user drives it | Acquiring makes the previous holder yield first, synchronously; a stopping module's hold is released |

Also part of the orchestration:

- **Suspend and resume.** `MonoModule.suspend()`/`resume()` pause periodic work. The app shell calls `suspendAll()` before system sleep and `resumeAll()` on wake; state `suspended`.
- **Shortcut arbitration.** `ShortcutDefinition.priority`: when two actions want the same combination, the higher priority keeps it, then the earlier registration; the loser is flagged, never silently dropped.
- **Effective stop.** On every stop and on a failed start the manager releases, whatever the module did: its scope (tasks, cleanups), shortcuts, event subscriptions, pending activities and actions.

Contracts for modules that do not exist yet are declared so their future integration is a matter of publishing and subscribing, not of redesign:

| Flow | Contract | State |
| --- | --- | --- |
| Clipboard → Island | `ClipboardDidCaptureEvent`, plus an `ActivityRequest` of kind `.clipboard` | Live |
| Clipboard → Creative | `ClipboardDidDetectColorEvent` | Published; no consumer yet |
| Monitor → Island | `SystemMetricsEvent` | Declared only |
| Command → modules | `ModuleActionRegistry` | Live: the palette lists and runs every registered action |
| Windows → Island | `WindowDidPlaceEvent`, turned into an `ActivityRequest` by an adapter in `MonoApp` | Live |
| Shelf → Island | `TransferActivityEvent`, `ActivityKind.transfer` | Declared only |

Events carry identifiers and coarse facts, never user content: a subscriber that needs content asks the owning module, which applies its own privacy settings.

### Actions: who confirms, who may run them

- **Confirmation.** A destructive action (`ModuleAction.isDestructive`) is confirmed by its caller: the palette asks before running one. The exception is an action that declares `confirmsItself` (today `clipboard.clear`, which shows its own dialog and answers `.cancelled` when declined): a caller must not ask a second time. The palette reads the flag; it keeps no list of identifiers.
- **`mono://`.** A URL is never the user. `MonoURLCommand.needsUserPresence` holds back, and opens MONO Control on the right pane instead: an action that starts or resumes the recording of personal data (`affectsPrivacy`), a destructive one, switching on a module that is off by default, and **every action of a module that acts on other applications** (Windows). Placing a window deletes nothing, but it reaches into another application on the say-so of whoever opened the URL, and the layout picker or the permission explanation raised over the user's work is the same intrusion. Opening the palette or the Clipboard history from a URL stays allowed: they show a surface of MONO's own and run nothing without Return. A work profile cannot be named in a URL at all (the parser accepts letters, digits and dots; a profile's identifier is a UUID).
- **A copy launched for automation** (`-mono.automation.trusted YES`, launch arguments only) obeys everything, and alone obeys the measurement commands `mono://diagnostics/command` and `mono://diagnostics/windows?count=N`.

## MonoStorage

- `UserDefaultsPreferences`: the app's defaults domain, every key prefixed `mono.` so "erase local data" removes exactly what MONO wrote.
- `SQLiteDatabase`: an actor over the system SQLite (WAL, foreign keys, bound parameters, transactions, `user_version` migrations). Used by Clipboard since iteration 02; no database exists while Clipboard is off.
- `LocalDataLocations`: where MONO's data lives, for the Privacy pane.

### What an update, or a step back, does to the data

The rule: **what this version cannot understand is never deleted, and never written over without a copy.**

| Store | A value another version wrote, or a damaged one | A write cut short |
| --- | --- | --- |
| One setting (a choice, a number, a switch) | Reads as the default; what is stored stays until the user changes that very setting | Written by the system, whole or not at all |
| Lists in the preferences: palettes, colour history, work profiles, Command's favourites, the town of the weather | Read as far as possible, element by element. The original is copied once under `mono.aside.<key>` before anything is written again | Same |
| Names in a list: the widgets' order, Monitor's figures | An unknown name keeps its place in the list, and is ignored | Same |
| Clipboard (`clipboard.sqlite`, `blobs/`) | A newer schema is refused and the files are left untouched: the module says to update MONO. An older one is migrated, each step in a transaction | A transaction happens or does not. An image without its row is removed at the next opening |
| Shelf (`index.json`, `Files/`) | Read item by item; the original is kept as `index-aside.json`. If that copy cannot be made, the list is not written. What MONO holds for an item it cannot read comes back as an item | The list is replaced in one step |
| Agreements to connect | A number; an older agreement asks again | As a setting |
| Answers from the network | A cache: asked again | One file at a time |
| The former identifier (`app.mono.MONO`) | Copied once, the original stays, what was chosen since wins | The mark is written with the settings, in one step |

One copy is kept per list, the latest. It goes with "Erase all local data" and with the list itself when the user erases that (`clear`, "until quit"). `StoredFormatTests` freezes every key, its type, the values of every choice and the shape of every list: renaming one fails there.

Quitting, by the user or by an update, stops every module and waits for the disk before the process ends.

Keychain: MONO stores no secret, so there is no Keychain code. It will be added with the first feature that holds one.

## MonoPermissions

`PermissionCenter` reads Accessibility, Screen Recording, Input Monitoring and Calendar state through query-only APIs (`AXIsProcessTrusted`, `CGPreflightScreenCaptureAccess`, `IOHIDCheckAccess`, `EKEventStore.authorizationStatus`). Reading never prompts. It refreshes when the app becomes active and on demand; no polling. Since iteration 02 it can also **request** Calendar access (`request(_:)`), and only when the user presses the Calendar widget's "Allow" action. Automation consent for a music player is requested by the system itself the first time the user enables playback controls. Since iteration 03 it can request Accessibility as well, only from Windows' own explanation, at most once per launch.

Permissions are independent of one another: Accessibility is asked for by Windows alone; once granted, the resting Island also learns where the menus are (D55). It enables nothing in Clipboard (which does not paste into other applications); Calendar is used by the Island's Calendar widget alone. `PermissionCopy` (`MonoApp`) is the one place that says who uses what, for MONO Control and the welcome tour.

## MonoShortcuts

`ShortcutCenter` owns every global shortcut. The backend is Carbon `RegisterEventHotKey`, the one public API that delivers system-wide shortcuts with no permission. The event handler is installed with the first hot key and removed with the last. Custom combinations persist; conflicts between MONO actions are detected (first registered wins, the other is flagged); a combination refused by the system is reported. Key labels are resolved through the current keyboard layout (`UCKeyTranslate`), so badges are right on AZERTY as well as QWERTY. `combo(for:)` answers for a definition that is not registered (a module that is switched off), so a settings pane lists what each shortcut will be instead of "not assigned".

## MonoIsland

Full description: [island.md](island.md) (states, transitions, display modes, screen matrix, guarantees).

```
IslandModule ── start/stop ──▶ IslandController ──▶ IslandPanel (NSPanel) ─ IslandHostingView ─ SwiftUI views
                                   │      ▲   ▲
                 IslandStateMachine┘      │   └─ IslandWidgetRegistry (battery, system, calendar, now playing, clipboard)
                                          └─ ActivityArbiter · NSScreen · NSWorkspace · escape monitor
```

- **`IslandStateMachine`** is pure: events in, new state and timer requests out. States: `disabled`, `hidden`, `idle`, `compact`, `hover`, `expanded`, `pinned`, `activity`, `dismissing`.
- **`IslandLayout`** is pure geometry over `ScreenDescriptor` values: notch detection, display modes (`auto`, `notch`, `floating`, `onDemand`, `menuBarOnly`), the user's screen choice, per-state sizes, pixel alignment, window frames.
- **Widgets.** Everything shown beyond the Island's chrome is an `IslandWidget` with availability states (`available`, `loading`, `empty`, `locked`, `unavailable`, `error`), a compact and an expanded presentation, optional detail, actions and a lifetime (`start`, `setVisible`, `stop`). `IslandComposer` arranges them. The registry lives on `IslandHandle` and outlives the module, so the app shell registers widgets that need app-level services (Calendar, Now Playing) or that adapt another feature (Clipboard).
- **Activities** come from the `ActivityArbiter`; the Island is its presenter. The charger animation is one request among others.
- **Window.** A borderless non-activating `NSPanel` above the menu bar. It can never become key or main. Its frame is the surface plus a small margin: it grows before a state grows and shrinks after the animation settles, so nothing transparent sits over other apps.
- **Escape** reaches the Island through a transient hot key held only while the Island is open (`EscapeKeyMonitor` in the app shell): the panel takes no focus and MONO uses no global key monitor.
- **Data.** Battery is pushed by IOKit. Clocks tick on the minute. CPU and memory are sampled only while the Island is open; free disk space is read once per opening with `statfs`.

Music and Calendar: [integrations.md](integrations.md) (what public APIs allow, which players are supported, which permission each capability needs, and what could not be verified on the development Mac).

### What updates what (0.5.x)

The open Island is one SwiftUI tree in one window. **An animation made by SwiftUI anywhere in it updates that tree at each frame**: 1.3 to 2 ms of the main thread per frame with every widget on, optimised build, machine B. The rules that follow from it:

- **The state changes at once in SwiftUI; a layer makes the journey.** Pages, their dots, the battery's arc, the meters, the fades under the pointer. Additive animations, so that a new journey joins the one under way.
- **The pages are a tree of their own** (`IslandPageStrip`, hosted by `IslandSubtreeHost`). A swipe talks to the view, not to SwiftUI: no body is evaluated. The host takes the pointer exactly as the Island's own view does (`IslandPointerHostingView`: tracking in a panel that is never key, first click, 30 moves a second).
- **Written only when different.** `IslandModel.widgets`, like every other property of the model. Tiles are `Equatable` by what they draw, so mounting the rows one per frame evaluates each tile once.
- A layer measures `strokeEnd` along a curve by its parameter, SwiftUI's `trim` by its length. Give a layer a path of equal steps (`MonoArcMeter.Arc.evenPath`).

| Event | Evaluated |
| --- | --- |
| A reading of the processor | One reading, its meter |
| A setting or a mark at rest that changes no widget | Nothing (before: the board and every tile) |
| A swipe event | Nothing (before: one update of the whole window) |
| A page turn | The two pages' presence and the dots, once (before: about 90 frames of the whole window) |
| Pin, detail | Header, board; the surface animates by SwiftUI |
| Opening, closing | Everything once, then the shape, the staged arrival and the playful drawings by SwiftUI, frame by frame |

### What runs, and who stops it

Read in the code on 2026-12-25; "tested" where a test holds it.

| What | Runs while | Started and stopped by |
| --- | --- | --- |
| System sampling, 2 s · Monitor's readings on the Island, 3 s (lease) · player position | The widget's page is on screen | `syncWidgetVisibility`: page, close, sleep, displays asleep, another user's session (tested) |
| Monitor's panel readings (lease) | The panel is visible: covered or on another Space, it reads nothing | `MonitorService.updateLeases`, window occlusion |
| Monitor's menu bar figures (lease) | The user asked for them | Displays asleep, sleep, another user's session |
| Clipboard change count, 0.5 s, then 3 s after a minute without input | Clipboard is on and not paused. macOS notifies nothing here | `ClipboardMonitor`; sleep, another user's session |
| Clock hand (one task to the next minute), weather (half an hour) | The widget is visible | `setVisible` |
| Focus timer, Look Away, calendar transition | One task until one date, whatever is on screen: they announce something | The widget's `stop` |
| Ticking countdowns, player clock, lyrics, pixel cat, rain and snow, level mark | The page is on screen (`\.islandIsLive`) | The view |
| Liquid level (`MonoLevelFill`) | The open Island exists, **also on the page that is not on screen**: render server only, not in MONO's own account | The view |
| Sweep of a capture, light of the Shelf's drop zone | Their view is in a window | The view |
| Row mounting (one per frame), settling of the window, second look at a Space or at the menus | Once, under a second | The controller, or the view's task |
| Notifications: displays, sleep, session, Space, application in front, day, power, thermal state, player, mounted disks | Module or widget running; panels only while open | `stop()` of each |

Low Power Mode is shown on the battery and changes nothing else: at rest there is nothing to slow down, and the open Island costs 0.2 % of a core.

**Not covered:** the screen locked with the displays still lit. macOS has no public notification for it; an Island left open goes on reading until the displays sleep.

### Opening and closing: what is left, and the design for it

About 230 to 255 ms of processor per opening and 110 to 130 ms per closing (snapshot tool, eleven widgets, optimised, machine B). With reduced motion an opening took 133 ms: that much is building the content, the rest is frames. The surface alone, with no widget, takes 80 ms to open and as much to close.

Two shortcuts were measured and rejected: a spring that ends when nothing visible is left (a third fewer frames, 8 % less time: the last frames are cheap), and the tiles' staged arrival by layers (10 %, within the spread: the drawings inside go on making frames).

What would remove the frames: an AppKit container that owns the surface. One shape layer for the black form, its `shadowPath`, and a mask on the content, all three animated with the panel's spring between two `IslandShape` paths (same elements, so they interpolate); the content hosted once at its final size inside; its departure a layer opacity. SwiftUI would then update once per state. It replaces `IslandSurfaceView`'s frame, clip, shadow and transitions, and touches hit testing, VoiceOver's frames and the interruption of an opening by a closing. To be decided with a person watching it, on a display with and without a housing.

## MonoClipboard

Full description: [clipboard.md](clipboard.md).

- `ClipboardModule` (lifecycle) and `ClipboardHandle` (a long-lived, privacy-aware facade for the rest of the app).
- `ClipboardMonitor`: `NSPasteboard` has no change notification, so the change count is watched by MONO's one justified poll: 0.5 s while the user is active, 3 s after a minute of inactivity, no timer at all when the module is off, paused or suspended.
- `PasteboardReader` and content detection: text, links, images, file references, colours; privacy markers, excluded apps and conservative secret heuristics decide what is never stored.
- `ClipboardStore`: an actor over SQLite with an FTS5 index, image blobs on disk, bounded by count, age and size; deletion is verified by scanning the files.
- The history panel is a `MonoFloatingPanel` that may take keyboard focus without activating MONO.
- MONO does not paste into other apps (that would need the Accessibility permission): choosing an item puts it back on the pasteboard.

## MonoCommand

Full description: [command.md](command.md).

- `CommandModule` (lifecycle, the ⌃⇧Space shortcut, the actions `command.show` and `command.toggle`) and `CommandHandle` (long-lived: `show`, `hide`, `toggle`, `isPaletteVisible`, `originApplication`, diagnostics, `measure(queries:)`, favourites and recents).
- `CommandPaletteModel` holds all behaviour; the window is a non-activating `MonoFloatingPanel` that takes the keyboard through the `KeyboardFocusArbiter`.
- Sources: installed applications (the standard folders), MONO's actions (`ModuleActionRegistry`, read at each key press), file names (a bounded `NSMetadataQuery`), a calculator. Typing never runs anything.
- It keeps identifiers of applications and commands (favourites, recents) in the preferences; never a query, a file name or a result. It cannot read the pasteboard and does not import Clipboard.

## MonoWindows

Full description: [windows.md](windows.md).

- `WindowsModule` (lifecycle, twenty shortcuts, one action per layout plus the picker, restore, undo, the permission explanation and one per work profile) and `WindowsHandle` (long-lived: `place`, `showPicker`, `runProfile`, the permission's state, diagnostics, `designatedApplication`).
- `WindowsEngine` is pure logic over the `WindowSystem` protocol; `AXWindowSystem` is the only file that moves windows through the Accessibility API. It reads positions and sizes and writes positions and sizes: no title, no content, no event posted.
- The module starts and can be configured without the permission; the permission is read at every request and asked for only from Windows' own explanation.
- Every request that reached a window publishes `WindowDidPlaceEvent` (the layout's localisation key and an outcome).

## Adapters between features

A feature never imports another one. What one needs from another is joined in `MonoApp`, each adapter a few lines (`ModuleAdapters.swift`, `ClipboardIslandWidget.swift`), connected in `AppServices.connectModules()`.

| Adapter | Joins | How |
| --- | --- | --- |
| `ClipboardIslandWidget` | Clipboard → Island | An `IslandWidget` over `ClipboardHandle`, registered only while Clipboard runs |
| `PaletteWindowTarget` | Command → Windows | Windows asks, at every request, whether an application is designated (`WindowsHandle.designatedApplication`); the adapter answers with the process identifier of the application the palette was opened over (`CommandHandle.originApplication`, `nil` while the palette is closed). So a layout run from the palette places the window the user came from, whatever is in front when Return is pressed; opened over MONO itself, Windows refuses as it does for all of MONO's windows; if that application quit meanwhile, nothing else is placed in its stead |
| `PermissionGuide` | Command → the module that uses a permission | A command blocked by Accessibility leads to Windows' explanation (the panel behind `windows.allowAccess`) while Windows runs, and its button says "Allow Access…"; any other case opens System Settings |
| `WindowsIslandFeedback` | Windows → Island | Subscribes to `WindowDidPlaceEvent`; when `WindowsSettings.showsIslandFeedback` is on (the default), submits a `.low`, coalesced, 1.5 s (2.5 s when limited or not placed) `ActivityRequest` whose title is the layout's key. On by default because a placement asked by shortcut has no other place to say that the application limited it or refused |

The keyboard: Island (while driven from the keyboard), Clipboard history, Command palette and Windows panel all acquire the same `KeyboardFocusArbiter` (`ModuleManager.focus`). In every pairwise order the second takes the keyboard and the first closes or gives Escape back before the second is on screen (`FocusConflictIntegrationTests`). The quick panel of the menu bar is not a holder: it closes itself before it opens the palette or the picker (`QuickPanelSurfaces`).

## MonoApp

- `AppController` (`NSApplicationDelegate`): launch, single-instance hand-off, `mono://` commands, appearance, termination (`stopAll()` before exit).
- `StatusItemController`: `NSStatusItem` plus an `NSPopover` built on demand and released when closed.
- `SettingsWindowController`, `OnboardingWindowController`: windows created on first use; their view hierarchies are dropped on close.
- `AppServices`: the composition root. It builds every settings model, handle and module once, and the adapters above. Everything that would open System Settings goes through its one `openPermissionSettings` closure, and the system's permission prompt through an injectable requester, so tests replace both.
- `MeasurementCommands`: `mono://diagnostics/command` (the palette's own `measure(queries:)` over a fixed list of harmless queries) and `mono://diagnostics/windows?count=N` (N placements through `WindowsHandle.place`). Each writes one line of counts, durations and outcome kinds to the system log (category `app`). Obeyed only by a copy launched for automation.
- `AppSettings`, `IslandSettings`, `ClipboardSettings`, `CommandSettings`, `WindowsSettings`: `@Observable` models that persist on change and are observed by the running app, so settings apply immediately.
- Activation policy is `.accessory` (`LSUIElement`): no Dock icon, no app-switcher entry.

## Compatibility decisions

| Decision | Reason |
| --- | --- |
| macOS 14.0 minimum | Lowest version with every API used; see [research/api-compatibility.md](research/api-compatibility.md) for what the benchmarked apps target |
| Universal binary: arm64 and x86_64 | The code is architecture-neutral. `MONO_UNIVERSAL=1 scripts/build.sh release` compiles each architecture and joins them (13 MB, macOS 14 in both slices, checked on 2026-12-23). **The Intel slice has never been run**: no Intel Mac, and Rosetta is not installed on the build machine |
| Glass material only on macOS 26+ | Public `glassEffect` API there; `.regularMaterial` below; opaque with Reduce Transparency |
| Carbon hot keys | Only permission-free public API for global shortcuts |
| `@ViewState` instead of `@State` | `@State` is a macro in the macOS 26+ SDK and its plugin is Xcode-only |
| Swift Testing instead of XCTest | XCTest is not shipped with the Command Line Tools |

## Private APIs

None. Iterations 01 to 03 use public APIs only. One attribute has no constant in the SDK headers and is read through the public call: `"AXFullScreen"` (see [windows.md](windows.md), SDK audit). Ideas that would need one (system-wide now playing through MediaRemote, posting media keys) are written up as proposals in [integrations.md](integrations.md) and are not implemented.

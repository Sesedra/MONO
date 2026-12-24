# MONO Command

Command is MONO's keyboard palette: one field that finds applications, MONO's own commands and files by name, and calculates. It is a `MonoModule` like the others (`Sources/MonoCommand`), on by default (D17), opened with ⌃⇧Space (D18).

Two rules shape everything below:

- **Typing never runs anything.** Text is searched, ranked and calculated. Only Return or a click launches, opens, copies or runs, and a destructive command asks first.
- **Nothing typed or found is kept.** No query, file name, path or result is logged or stored. The only memory is a bounded list of application and command identifiers (favourites and recents).

## The shortcut

The default is **⌃⇧Space**, registered through `context.shortcuts` and changeable in MONO Control ▸ Shortcuts like any other. The first choice, ⌃⌥Space, was dropped because macOS already uses it, and so does nearly every other combination with Space:

| Combination | Taken by |
| --- | --- |
| ⌘Space | Spotlight |
| ⌥⌘Space | The Finder's search window |
| ⌃⌘Space | The emoji and symbols picker |
| ⌃Space | "Select the previous input source", live as soon as two keyboard layouts are installed |
| ⌃⌥Space | "Select next source in Input menu", same condition |
| ⌥Space | Types a non-breaking space on a French keyboard |

`CommandModule.systemSpaceCombos` lists them and a test checks the default is none of them. If another MONO action or another application already holds ⌃⇧Space, the palette's shortcut is not live and MONO Control ▸ Shortcuts reports the conflict (tested with the real `ShortcutCenter`); the palette stays reachable through the `command.show` action.

## Shape of the module

| Piece | File | Role |
| --- | --- | --- |
| `CommandModule` | `CommandModule.swift` | Registers the shortcut and the actions `command.show` and `command.toggle`; creates and tears down the service |
| `CommandHandle` | `CommandModule.swift` | Long-lived, observable. `toggle()`, `show()`, `hide()`, `isRunning`, `isPaletteVisible`, `diagnostics`, `measure(queries:)`, `usage`, `clearUsage()` |
| `CommandSettings` | `CommandSettings.swift` | Preferences, persisted at once, read at every key press |
| `CommandEnvironment` | `CommandEnvironment.swift` | Everything taken from the system, behind protocols: applications, files, workspace, pasteboard, clock, locale, panel |
| `CommandService` | `CommandService.swift` | The running module: owns the model and the window, takes and releases the keyboard, remembers the application in front |
| `CommandPaletteModel` | `CommandPaletteModel.swift` | All behaviour: query, results, selection, levels, what Return does. No view, no window |
| Views | `CommandPaletteViews.swift` | Field, list, section, row, sub-levels, footer. They draw the model and forward keys |
| `CommandPanelController`, `CommandPanelLayout` | `CommandPanelController.swift` | The non-activating panel and its pure geometry |
| `CommandRanker`, `CommandMatcher` | `CommandRanker.swift` | One matcher and one ranker for every source |
| `Calculator` | `Calculator.swift` | Hand-written tokenizer and recursive descent evaluator |
| `InstalledApplicationCatalog` | `ApplicationCatalog.swift` | Lists installed applications |
| `SpotlightFileSearch` | `FileSearch.swift` | Bounded `NSMetadataQuery` |
| `CommandUsageStore` | `CommandUsageStore.swift` | Favourites and recents |

`stop()` unregisters the shortcut and the actions, closes the window, cancels searches, releases the keyboard and drops the caches. `suspend()` does the same except that the shortcut and the actions stay registered; `resume()` lists the applications again. Both are tested (`CommandModuleTests`): after either, `CommandService.isQuiet` holds (no task, no search, no visible window, no keyboard hold).

## The palette

### Keys

| Key | At the list of results | In a sub-level |
| --- | --- | --- |
| ↑ ↓ (also ⌃P ⌃N) | Move the selection. It wraps at both ends | Move among the actions, or between Cancel and Confirm |
| ← → | Move the caret in the text | The same; in a confirmation they switch the choice |
| Return | Run the selected row | Run the selected action; in a confirmation, the selected choice |
| Escape | Close the palette | Go back to the list |
| Tab, Shift-Tab | Go to the actions of the selected row | Go back to the list |
| ⌘K | The same as Tab | Go back to the list |
| ⌘D | Add the row to the favourites, or remove it | The same, then back to the list |
| ⌘1 … ⌘9 | Run the nth row | Run the nth action |

Digits are read by key position, so ⌘1 works on AZERTY. While an input method is composing (dead keys, Japanese, Chinese), no key is taken from it.

**Focus order.** The text focus never leaves the search field: every printable key edits the query, in any level. Around it there are two stops, the list of results and the actions of the selected result; Tab and Shift-Tab both go from one to the other (with two stops, forwards and backwards are the same place). Typing in a sub-level returns to the list for the new text.

**Wrapping** was chosen over stopping at the ends: the list is short (nine rows plus files), and going up from the first row is the quickest way to the last.

**VoiceOver.** Each row is a button with a label ("Safari, Application, Favourite"), the selected trait, a default action and one named action per secondary action. Because the keyboard focus stays in the field, the newly selected row is announced (`NSAccessibility` announcement) when the arrows move the selection, only while VoiceOver is running. Not verified with VoiceOver on a real session.

### Levels

1. **Results**: the list.
2. **Actions** of the selected row (⌘K or Tab): Open / Show in Finder / Copy Path / Add to Favourites for an application; Run / Add to Favourites for a command; Open / Show in Finder / Copy Path for a file; Copy Result / Copy as Plain Number for a calculation.
3. **Confirmation** before a destructive command (`ModuleAction.isDestructive`). "Cancel" is selected first, so Return pressed twice by reflex cancels. Escape cancels. ⌘-digits, ⌘K and ⌘D do nothing there. One exception: an action that shows its own confirmation when it runs (today `clipboard.clear`, which answers `.cancelled` when declined) is not asked about twice. The palette reads `ModuleAction.confirmsItself` for this; it keeps no list of identifiers.
4. **Notice**: why a command did not run or what went wrong. For a missing permission, Return does what `CommandEnvironment.openPermissionSettings` does, and the button is labelled by `CommandEnvironment.permissionActionTitle`: by default the right pane of System Settings ("Open System Settings"). In the app, a command blocked by Accessibility leads to the explanation of MONO Windows instead ("Allow Access…"), which takes the keyboard from the palette. Command never asks for a permission itself.

### States

| State | When | What is shown |
| --- | --- | --- |
| Suggestions | Nothing typed | Favourites, then Recently Used; with neither, MONO's commands |
| Hint | Nothing typed and nothing to suggest | "Search or calculate" |
| Results | Something matches | Calculator row, ranked applications and commands, then Files |
| Pending | Nothing matches yet and files are being searched | Only the field. No spinner |
| Searching | The same, for more than 350 ms | "Searching files…" |
| No results | Every source answered with nothing | "No results" |
| Files unavailable | Nothing matches and the index cannot be queried | "Files cannot be searched" |
| Notice | A command is blocked or failed | Its explanation, and "Open System Settings" for a permission |

Applications, commands and the calculator answer synchronously, so the list never flashes a spinner for them. When there are results and the file search is slow, a line under the list says so.

The palette is as tall as what it shows, up to its maximum, and scrolls beyond. Its height changes without animation and its top edge never moves.

### Keyboard focus and the application in front

The window is a `MonoFloatingPanel` with `allowsKeyStatus`, that is a non-activating panel: it becomes the key window, the search field takes the text focus, and MONO does **not** become the active application. The application the user came from stays active.

When the palette opens, `CommandService` first records `NSWorkspace.frontmostApplication`, then acquires `FocusSurfaceID.command` from the `KeyboardFocusArbiter` (D21). While the palette is open that application is readable as `CommandHandle.originApplication`: the app shell hands its process identifier to MONO Windows, so that a layout run from the palette places the window the user came from (see [architecture.md](architecture.md), "Adapters between features"). Whatever MONO surface held the keyboard yields first; if another one takes it later, the palette closes. It releases the hold when it closes.

When it closes, `CommandFocusPolicy.applicationToReactivate` decides whether anything must be done:

| Why it closed | What happens |
| --- | --- |
| Escape, the shortcut again, something copied | The application in front is still the one recorded: macOS gives its key window the keyboard back when the panel is ordered out, and Command does nothing. If MONO itself has become the active application meanwhile, the recorded application is activated again |
| An application or a file was opened, a command ran | Nothing. What was started decides where the keyboard goes |
| The user clicked elsewhere or switched application | Nothing. They chose |
| Another MONO surface took the keyboard, the module stopped | Nothing |

The policy is a pure function with a test per row. That the system returns key status as described when a non-activating panel is ordered out is documented AppKit behaviour; it has not been observed on this Mac by a person (see "Not verified").

### Where it appears

On the display that has the keyboard: `NSScreen.main`, which AppKit defines as the display of the window receiving key events. If that cannot be matched, the display under the pointer; otherwise the first. This was preferred to "the pointer's display" because the palette is opened from the keyboard, often with the pointer parked on another display.

On that display, inside `visibleFrame` (so clear of the menu bar and the Dock): 620 points wide and at most 468 high, centred horizontally, its top edge a fifth of the way down. A smaller usable area shrinks it, keeping a 16-point inset when there is room, down to the full width of a display narrower than 320 points. `CommandPanelLayout` is pure and tested on small, very wide, multiple and negatively placed displays, including 500 random usable areas.

The window is as large as the palette can become, plus a transparent margin for the shadow. The area under a short palette is empty; a click there closes the palette.

## Sources

### Applications

Three public ways to list installed applications were considered:

| Option | For | Against |
| --- | --- | --- |
| `NSMetadataQuery` on `kMDItemContentTypeTree == com.apple.application-bundle` | Finds applications anywhere; live updates | Empty or partial when Spotlight is off, excluded or re-indexing, which would leave a launcher with no applications; also returns build products and applications inside other bundles; asynchronous |
| Launch Services lookups (`NSWorkspace.urlForApplication(withBundleIdentifier:)`, `urlsForApplications(toOpen:)`) | Authoritative for one identifier or one document type | No public call lists every application. The one that does is private |
| The standard application folders, listed one level deep | Deterministic, independent of the index, about a hundred entries, no noise | An application kept elsewhere (a folder on the Desktop) is not listed |

**Chosen: the standard folders.** `InstalledApplicationCatalog` lists, one level deep and one level into plain subfolders (never into a bundle):

- `/Applications` (which also shows Safari), `~/Applications`, `/System/Applications` (with `Utilities`), as `FileManager.urls(for: .applicationDirectory, …)` reports them;
- `/System/Cryptexes/App/System/Applications` and `/System/Library/CoreServices/Applications`;
- the Finder (`/System/Library/CoreServices/Finder.app`), which lives outside all of them.

For each bundle: the Finder's display name (localised, "Calculette"), the file name and `CFBundleName` as other names to match ("Calculator"), and the bundle identifier, read from `Info.plist` as a file. The listing runs off the main thread, is bounded (48 subfolders per folder, 600 applications) and removes duplicates by identifier.

**Refresh.** Listing a folder has no change notification of its own. Rather than keep file descriptors open on the folders for the life of the app, the catalogue compares the modification dates of the folders it listed each time the palette opens (a handful of `stat` calls) and lists again only if one changed, which is what installing, removing or renaming an application does. Nothing runs between two openings: no timer, no watcher, no polling. An application replaced in place with the same name is not noticed, and does not need to be.

Icons are loaded when a row appears, off the main thread, into a cache bounded to 96 images.

Return opens the application with `NSWorkspace.openApplication(at:configuration:)`, which launches it or brings it forward. MONO itself is left out of the list.

### MONO commands

Every `ModuleAction` in `context.actions`, read at each key press, so commands appear and disappear with their module. Title, subtitle (or the category), keywords, in English and in the user's language. Command's own `command.show` and `command.toggle` are left out.

A command from a module that does not exist yet needs no change here: the test `unknownModule` registers `monitor.showProcesses` with an unknown owner and category and finds, labels and runs it.

A command whose `availability(of:)` is not `.available` stays in the list with a pill ("Permission", "Unavailable") and its reason as subtitle. Return on it shows the explanation and never runs it; availability is read again at that moment. A command that runs answers with an `ActionResult` (D20):

| Result | In the palette |
| --- | --- |
| `.success` | The palette closes; the use is remembered |
| `.cancelled` | Nothing: the palette stays as it was |
| `.unavailable(reason)` | A notice with the reason |
| `.permissionRequired(kind)` | A notice offering System Settings |
| `.failed(message)` | A notice with the message |

Clipboard: Command lists "Show Clipboard History" like any other command. It cannot search or show clipboard items: `MonoCommand` does not import `MonoClipboard`, and its pasteboard protocol can only write. Both are tested, the second by reading the module's sources.

### Files

File names, through the system's Spotlight index (`NSMetadataQuery`): every word typed must appear in the file name or the displayed name, whatever the case and the accents. The user's text is passed as a predicate argument with `*`, `?` and `\` escaped; it is never part of the format string.

- Starts at three characters, 180 ms after the last key. A new key cancels the previous search; an answer for an older text is dropped (tested with an index that answers late on purpose).
- Scope: the home folder, or only Desktop, Documents and Downloads (a setting).
- Bounds: 1.5 s, at most 200 raw results read, at most the configured number of rows (8 by default, 50 at most).
- Left out: hidden files, anything under a `Library` folder, the inside of packages, and applications.
- Return opens the file with its default application; the other actions show it in the Finder or copy its path. **A file whose opening would run it is never opened by the palette** (QA3-63): for a `.command` file, a shell script, a Unix executable, an Automator workflow or action, a Java archive, a Terminal settings file or an internet location (`CommandFileKind`, decided from the type the index reports or, failing that, the extension; the file is not read), Return shows it in the Finder, the hint says so, and "Open" is not among its actions. Running it stays a deliberate act in the Finder, under macOS's own checks. Scripts in other languages (`.py`, `.rb`…) open with their default application like any document: if that application is a launcher, opening runs them, as in the Finder. The row's icon is the system icon for the file's extension: the file itself is never touched to draw it.

MONO has no index of its own and stores nothing about files: not in recents, not in favourites, not in a log.

**What the index does not cover.** Volumes and folders excluded in System Settings ▸ Spotlight, volumes without an index, most of `~/Library`, hidden files, and anything not indexed yet. If Spotlight is off, the palette says files cannot be searched. Querying the index needs no permission and, to our knowledge, shows no prompt; MONO adds none. This could not be checked here (see "Not verified").

### Calculator

`Calculator` is a tokenizer and a recursive descent parser that computes as it parses. The user's text is data: there is no `NSExpression`, no script, no shell.

```
expression := term (('+' | '-') term)*
term       := unary (('*' | '/') unary)*
unary      := ('-' | '+') unary | power
power      := postfix ('^' unary)?
postfix    := primary '%'* ('of' unary)?
primary    := number | '(' expression ')'
```

`×`, `·`, `÷` and `−` are accepted. `^` is right-associative and binds tighter than a leading minus: `-2 ^ 2` is −4, `2 ^ 3 ^ 2` is 512. There is no implicit multiplication (`2(3)` is refused).

A query is treated as a calculation when it contains a digit and an operator (or `%`, or `of`) and nothing but expression characters. `42` alone is not one; `2 +` is one, unfinished.

**Percentages.**

| Typed | Result | Rule |
| --- | --- | --- |
| `50%` | 0.5 | A percentage is a fraction |
| `200 * 10%` | 20 | The same, multiplied |
| `200 / 10%` | 2000 | The same, divided |
| `200 + 10%` | 220 | Added to a plain number, a percentage is that share **of the left operand** |
| `200 - 10%` | 180 | The same, subtracted |
| `10% of 200` | 20 | `of` after a percentage |
| `10% + 5%` | 0.15 | Two percentages add as fractions |
| `200 + 10% * 2` | 200.2 | Once multiplied, a percentage is a plain number again |

**Decimal separators.** Both `.` and `,` are accepted:

1. Both present: the last one is the decimal separator, the other groups thousands. `1,234.56` and `1.234,56` are 1234.56.
2. One of them, several times: it groups thousands. `1,234,567`.
3. One of them, once: it is the decimal separator (`1,5` and `1.5` are 1.5), **unless** it is the grouping separator of the user's locale and is followed by exactly three digits after one to three digits. So `1,000` is 1000 in English and 1 in French; `1.000` is 1000 in German and 1 elsewhere.

Groups must be well formed or the number is refused, not guessed. Non-breaking and narrow non-breaking spaces between digits are accepted as grouping (a pasted French number) under the same rule: `1 234 567,5` is read, `1 00` is refused; with spaces as grouping, a `.` or a `,` can only be the decimal separator, once. A result shown in the user's format can be typed back in the locales that group with a comma, a full stop or a space; where digits are grouped with an apostrophe (Swiss German) or by lakh (Indian English), or written with other digits, it is refused, never read as another number (tested over every locale of the Mac; registry QA3-59). "Copy as Plain Number" is the form that reads back everywhere, except that a lone separator before exactly three digits still follows rule 3. The row's subtitle repeats what was typed, so the user sees what was calculated.

**Limits.** 200 characters; 32 levels of nesting; magnitude up to 10¹⁵, intermediate values included (every integer up to there is exact). Division by zero, overflow, a non-real result and an unfinished or malformed expression each give one calm sentence in place of the result. That row is never selected by itself, and Return does nothing on it.

**Result.** Shown with the user's grouping and decimal separator and up to ten decimals (`0.1 + 0.2` is 0.3). It is copied only when the user presses Return on it; "Copy as Plain Number" copies it with a full stop and no grouping.

## Ranking

One function ranks every source: `CommandRanker.rank`. It is pure and returns, for each result, the character ranges of the title that matched.

Texts are folded first: case, diacritics and width are ignored in both directions (`reglages` finds "Réglages", `RÉGLAGES` finds "reglages").

| Kind of match | Base | Example |
| --- | --- | --- |
| Exact | 1000 | `safari` → "Safari" |
| Prefix | 900 | `saf` → "Safari" |
| Start of a later word | 800 | `code` → "Visual Studio Code" |
| Acronym | 700 | `vsc` → "Visual Studio Code", `gb` → "GarageBand" |
| Inside a word | 600 | `fari` → "Safari" |
| Fuzzy | 500 | `sfr` → "Safari" |

Inside a kind, up to 40 points are taken off for the length of the text (shorter names first), a few for a later word or position, 12 per skipped word of an acronym, 12 per point of fuzzy cost. These stay under 100, so on text alone a stronger kind always wins.

- **Several words** match in any order (`code visual`), 30 points under the same words in order.
- **Fuzzy** costs 1 per letter skipped between two matched letters, or 1 flat for jumping to the start of a word, plus 2 if the first matched letter does not start a word. A cost above the length of the query is refused: `sfr` finds "Safari" (cost 2); `ae` does not find "Calendar" (cost 3 for two letters). It is not tried on texts longer than 64 characters or queries longer than 24.
- **A single letter** only matches the start of a word.
- **Other names** (the name in the other language, the file name of an application, the English title of a command) match like the title, 10 points lower. **Keywords** match 150 points lower.

**Frecency** adds to the text score: 60 for a favourite; 50, 35, 20 or 10 for a use today, this week, this month or earlier; 4 per use up to 40. At most 150, so usage can lift a result past the next kind of match and never past two.

**Order**: score, then the folded title, then the identifier. The result depends on the set of candidates, not on the order they arrive in: the same input always gives the same list (tested by shuffling).

Applications and commands are ranked together, nine at most. Files arrive later and are ranked by the same function in their own section below, so the list above never reshuffles under the selection.

## Favourites and recents

Kept in MONO's preferences as one JSON value (`command.usage`), not in a database:

- it is small and bounded: 24 favourites, 40 recents;
- it is read on the main actor each time the palette opens, which a database would make asynchronous;
- "Reset preferences" erases it with the rest.

It holds identifiers only, `app:<bundle identifier>` and `action:<action identifier>`, with a count and a date. `CommandUsageStore` refuses anything else, and anything that contains a slash: an application bundle without a bundle identifier is known to the palette by its path, so it opens like any other and is neither remembered nor offered as a favourite (registry QA3-54). A hand-edited value is filtered and clamped on load, counts included. Files and calculations are never remembered. Favourites that are not installed or registered at the moment are skipped in the list and kept in the store.

With "Remember recently used" off, nothing is recorded, listed or used for ranking, and switching it off forgets the recents. Favourites are explicit and stay. "Clear Favourites and Recents…" works while the module is off.

## Settings

MONO Control ▸ Command (`Sources/MonoApp/CommandPane.swift`): which sources are searched, the file scope and the number of files listed, whether recents are remembered, and the clearing of favourites and recents. Each control persists at once and acts at the next key press.

## Privacy

- **Log.** Command can only write the messages of `CommandLogEvent`: fixed sentences with a count or a duration. There is one logging call in the module; tests check both.
- **Storage.** Settings and the usage list described above. Nothing else.
- **Network.** None.
- **Pasteboard.** Written to on Return (a result, a path). Never read.
- **Permissions.** None requested. Listing applications, querying the index and opening things with `NSWorkspace` need none.

## Measuring

In a copy launched with `-mono.automation.trusted YES`, `mono://diagnostics/command` runs `measure(queries:)` with a fixed list of twelve harmless queries (`MeasurementCommands.commandQueries`) and writes one line to the system log (subsystem `studio.sedra.mono`, category `app`): the number of applications, the opening time, one search time and one row count per query, and the mean, the slowest and the last file answer since the module started. The queries themselves are not in the line. Any other copy ignores the URL.

`CommandHandle.diagnostics` holds counts and durations only:

- `lastShowMilliseconds`: from the request to show the palette to the window being in front, key, and drawn once;
- `lastSearchMilliseconds`, `slowestSearchMilliseconds`, `meanSearchMilliseconds`: the synchronous part of a search (calculator, applications and commands ranked and published);
- `lastFileSearchMilliseconds`: one answer of the index.

`await handle.measure(queries: ["s", "sa", "saf", …])` opens the palette, sets each query as if typed, waits for its results and closes. Nothing is activated. It returns the opening time, one search time per query and the row counts.

Measured here, ranker only, optimised build (`swiftc -O` on `CommandRanker.swift`, 300 applications with two names each, twelve queries): **0.4 to 0.5 ms per query**. Preparing 300 names for matching: 0.3 ms, once per change of the list. The opening time and the search time inside the real app have not been measured.

## Tests

`Tests/MonoCommandTests` (Swift Testing), plus `Tests/MonoAppTests/CommandShortcutTests.swift` for the shortcut through the real `ShortcutCenter`.

| What | How it is tested |
| --- | --- |
| Calculator, ranker, frecency, geometry, texts, usage store, settings | Pure code, directly |
| Palette behaviour: sources, keys, levels, confirmation, blocked commands, results of commands, files (debounce, cancellation, late answers) | The model with fakes for the catalogue, the index, the workspace and the pasteboard. No application is launched, no file opened, nothing copied |
| Module: start, stop, suspend, resume, the module manager, keyboard arbitration with a second surface, focus hand-back, diagnostics | The module with the same fakes and a recording window |
| Shortcut: live on ⌃⇧Space, conflict with another module reported, removed on stop | The real `ShortcutCenter` with a hot key backend that registers nothing |
| Application catalogue | Invented bundles in a temporary folder; and, read-only, the real folders of this Mac (asserting only on Finder, Safari, System Settings and Terminal) |
| File search | Predicates, escaping, scopes and filtering directly; and a real `NSMetadataQuery` restricted to an empty temporary folder, which is how the exception `NSMetadataQuery` raises for an AND of a single predicate was found |
| Privacy | Every loggable message; the module's sources are read to check there is one logging call, no `print`, no pasteboard read, no import of another feature, no `NSExpression`, subprocess, script or network API |

No test searches the user's files, and none opens the palette window on screen.

## Not verified

Only a person at the Mac can confirm:

- that the keyboard goes back to the previous application after Escape, a copy and the shortcut, including from a full-screen Space;
- typing, dead keys and input methods in the field; ⌘C, ⌘V, ⌘A in the field;
- that a click under a short palette reaches the application behind or closes the palette;
- the display chosen with two or more displays;
- VoiceOver: the field, the rows, the announcements, the sub-levels;
- that a file search shows no permission prompt, and how long the index takes on this Mac;
- materials, shadow and the look of the palette on screen (renders are off screen).

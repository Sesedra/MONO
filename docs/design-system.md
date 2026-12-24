# Design system

`MonoDesignSystem` is the only place where visual values are defined. Views use its semantic names, never literals. Motion has its own document: [motion.md](motion.md).

To see everything described here, render the gallery:

```sh
swift run MonoSnapshots <folder> design
```

It writes one page per family, in dark and light for the standard context and once on black for the Island context. Off-screen renders do not reproduce materials, vibrancy or window shadows, and system controls draw in their inactive style; the gallery shows layout, hierarchy, contrast and states, not glass.

Pages 14 to 21 are iteration 03: `design-14-palette` and `design-15-palette-parts` (the keyboard palette), `design-16-layouts` and `design-17-profiles` (window layouts), `design-18-panels` (elevation, stacking, confirmations, errors), and the compositions that are the visual target of the Command and Windows surfaces: `design-19-composition-command` (with `-empty`, `-noresult`, `-calculator`, `-actions`, `-confirm`), `design-20-composition-windows-picker`, `design-20-composition-windows-report` and `design-21-composition-history`. The compositions are drawn with Reduce Transparency on, because a material cannot be rendered off screen: they show the opaque variant of the panel, not the glass. **Nothing in the gallery moves, and none of the motion described here or in [motion.md](motion.md) was observed running; frame rate was not measured.**

## Principles

1. **Monochrome is the identity.** Void, Graphite, Slate, Silver, Snow. A surface without anything to report has no colour on it.
2. **Chroma is meaning.** Colour enters only as a *tone*: battery condition, system load, permission and error states, and an event's own calendar colour. A tone never travels alone: a glyph, a shape, a length or a word says the same thing.
3. **Two surfaces, one vocabulary.** A standard window follows the system appearance; the Island is black in every appearance. Components read the surface from the environment and look right on both.
4. **Every control answers the hand the same way.** Rest, hover, pressed, selected, focused, disabled are resolved once and shared by buttons, tiles, rows and chips.
5. **Native first.** System fonts, SF Symbols, system semantic colours, system materials, system controls where one exists (switch, segmented control, form, sidebar). Custom drawing is for what the system does not offer.
6. **Calm.** Nothing moves unless something changed. Nothing loops, with one bounded exception (the level indicator, see below).

Avoided on purpose: decorative gradients, hand-made glass, tiles inside tiles, large radii everywhere, heavy shadows, coloured icon tiles, charts with axes and legends, anything that reads as a web dashboard.

## Surface context

| Context | What it is | How to set it |
| --- | --- | --- |
| `.standard` (default) | Windows, popovers, panels. Follows light and dark. | nothing to do |
| `.island` | The Island. Always black. | `.monoSurfaceContext(.island)` on the Island's root |

`.monoSurfaceContext(.island)` also forces the dark appearance for system controls and applies the dark tint. Below it, every MONO component picks its colours from `@Environment(\.monoTheme)`. This replaces ad hoc parameters such as `onDark:` (still accepted by `ShortcutBadge`, no longer needed).

In your own views, read the theme rather than `MonoColor`:

```swift
@Environment(\.monoTheme) private var theme
…
Text(title).foregroundStyle(theme.textPrimary)
// or, in one call, role and colour:
Text(title).monoText(.body, .secondary)
```

`MonoColor.*` and `MonoColor.island*` still exist and are each fixed to one context. Use them only in code that is known to live in that context.

## Density

`.monoDensity(.compact | .regular | .comfortable)` sets `\.monoDensity`; components read `@Environment(\.monoMetrics)`.

| Metric | compact | regular | comfortable |
| --- | --- | --- | --- |
| `controlHeight` / `controlHeightLarge` | 22 / 26 | 24 / 30 | 28 / 34 |
| `controlPadding` | 10 | 12 | 14 |
| `rowHeight` / `rowHeightTwoLine` | 28 / 38 | 32 / 44 | 38 / 52 |
| `rowPadding` · `rowRadius` · `rowLeadingSize` | 8 · 6 · 24 | 10 · 8 · 28 | 12 · 10 · 34 |
| `tilePadding` · `tileRadius` | 10 · 10 | 12 · 12 | 16 · 14 |
| `itemSpacing` · `groupSpacing` · `sectionSpacing` | 6 · 8 · 16 | 8 · 12 · 24 | 10 · 16 · 32 |

Regular is the default and matches iteration 01. `MonoDensity` has the same three cases as the Island's `IslandDensity`; the Island maps one to the other by raw value. At compact density a `MonoListRow` becomes one line.

## Colour

Reference palette (`MonoPalette`, not used directly in views):

| Name | Hex |
| --- | --- |
| Void | `#0A0A0A` |
| Graphite | `#1C1C1E` |
| Slate | `#48484A` |
| Silver | `#A1A1AA` |
| Snow | `#F5F5F7` |

Roles of `MonoTheme`, per context:

| Role | Standard | Island | Use |
| --- | --- | --- | --- |
| `background` | system window background | black | The canvas |
| `textPrimary` / `textSecondary` / `textTertiary` | system label colours | Snow / Silver / Snow 50 % | Text. Tertiary is decoration and disabled text only |
| `fillSubtle` / `fillHover` / `fillPressed` | label at 7 / 11 / 16 % | white at 10 / 15 / 21 % | Controls without a surface of their own |
| `fillSelected` / `fillSelectedHover` | label at 14 / 18 % | white at 19 / 24 % | Selection |
| `surfaceRaised` (+ `Hover`, `Pressed`) | label at 5 / 8 / 12 % | white at 9 / 13 / 17 % | Tiles, grouped regions |
| `surfaceSunken` | label at 12 % | white at 17 % | Tracks and wells |
| `surfaceOpaque` | white / Graphite | Graphite | Replacement for a material |
| `surfaceLifted` | white / 27 % grey | 17 % grey | A row lifted for dragging |
| `separator` | system separator | white at 14 % | Between rows and regions |
| `hairline` | label at 9 % | white at 9 % | The edge of a surface or an image |
| `selectionStroke` | label at 62 % | Snow at 70 % | The outline of a selected surface |
| `accent` (tint) | Graphite / Silver | Silver | Switches, segmented controls |
| `prominentFill` / `onProminentFill` | Void ↔ Snow | Snow / Void | The primary button, a selected chip |
| `focusRing` | system keyboard focus colour | the same hue at 90 % opacity | Keyboard focus |
| `positive` / `caution` / `critical` | system green, orange, red | their dark variants | Tones, for glyphs and fills |
| `positiveText` / `cautionText` / `criticalText` | darker in light, system colours in dark | system colours | Tones, for text |

System dynamic colours are used wherever one exists, so light, dark and Increase Contrast follow macOS.

### Tones (`MonoTone`)

`.neutral`, `.positive`, `.caution`, `.critical`, `.custom(Color)`. Resolve with `theme.color(tone)` for glyphs and fills, `theme.textColor(tone)` for text, `theme.wash(tone)` for a quiet background. `tone.symbol` is the SF Symbol that carries the same meaning (a check in a circle, an exclamation mark in a triangle, an exclamation mark in an octagon).

What the tones encode:

| Meaning | Type | Mapping |
| --- | --- | --- |
| Battery | `MonoBatteryCondition(level:isCharging:)` | normal → neutral; low (≤ 20 %) → caution; critical (≤ 10 %) → critical; charging → positive, always with the bolt |
| System load | `MonoLoadLevel(fraction:)` | nominal → neutral; elevated (≥ 70 %) → caution; high (≥ 90 %) → critical |
| Permission | `MonoPermissionDisplayState` | granted → positive + check; denied → critical + cross; not granted, not requested → neutral |
| Errors | `MonoStateView(.error…)`, `MonoBanner(.error…)`, `ErrorStateView` | critical + octagon |
| Calendar | `.custom(eventColour)` | the event's own colour as a 3-point bar or a dot; never a fill, never text |

Thresholds are parameters of the two initialisers; the defaults are a design choice, not a measurement.

## Typography

System fonts only: SF Pro for text, SF Mono for technical values. Use `Text(…).monoText(role, colour)`; `MonoFont` holds the same fonts for code that needs a `Font`.

| Role (`MonoTextStyle`) | Size, weight | Use |
| --- | --- | --- |
| `display` | 28 semibold | One per surface at most: onboarding, a hero value |
| `title` | 17 semibold | Title of a window or a panel |
| `title2` | 15 semibold | Title of a tile or a group |
| `headline` | 13 semibold | Title of a row, a state, a banner |
| `bodyEmphasised` | 13 medium | Emphasis in body text; the main line of a tile |
| `body` | 13 regular | Default text |
| `callout` | 12 regular | Secondary lines, control labels |
| `captionEmphasised` | 11 medium | Tags, pills |
| `caption` | 11 regular | Explanations, metadata |
| `footnote` | 10 regular | Tertiary notes |
| `overline` | 10 semibold, uppercase, tracking +0.6 | Label above a value or a section |
| `mono` / `monoSmall` | 12 / 11 SF Mono | Identifiers, versions, paths, colour values |
| `metricHero` | 34 semibold, tabular | The clock of the expanded Island |
| `metricLarge` | 26 semibold, tabular | A hero value in a tile |
| `metricMedium` | 17 semibold, tabular | A value with its unit |
| `metricSmall` | 13 medium, tabular | Values in tiles and rows |
| `metricMicro` | 11 medium, tabular | The compact Island, timestamps, track positions |

Numbers that change in place always use a metric role (or `MonoFont.metric(size:weight:)`): tabular digits keep the layout still. The system tracks SF optically by size; only the overline adds tracking.

Text colours (`MonoTextColor`): `.primary`, `.secondary`, `.tertiary`, `.onProminent`, `.tone(…)`.

## Spacing, shape, lines, icons

- `MonoSpacing`: 1 (`hairline`), 2, 4, 6 (`tight`), 8, 10 (`snug`), 12, 16, 24, 32, 48. Rhythm: 2–6 inside a component, 8–12 between the components of a group, 16–24 between groups, 32–48 between sections. For gaps that follow density, use `metrics.itemSpacing`, `groupSpacing`, `sectionSpacing`.
- `MonoRadius`: 4, 6, 10, 14, 20, always the continuous curve. `MonoRadius.nested(in:inset:)` gives the radius of a shape nested in another so the curves stay concentric. `MonoShape` (`.rounded(r)`, `.capsule`, `.circle`) is one insettable type for components that choose their outline at run time.
- `MonoStroke`: `hairline(scale:)` is one device pixel (the edge of a surface); `separator` is one point; `selection` 1.5; `focusRing` 3.
- `MonoShadow`: `subtle` and `floating`. Most surfaces have none.
- Icons are SF Symbols exclusively. `MonoIcon(symbol, scale:)` fixes size, weight and box together:

| `MonoIconScale` | Size | Weight | Box | Use |
| --- | --- | --- | --- | --- |
| `micro` | 9 | bold | 12 | Markers in a row (favourite) |
| `small` | 11 | semibold | 14 | Next to caption text |
| `regular` | 13 | medium | 16 | Next to body text |
| `medium` | 15 | medium | 20 | Leading icon of a two-line row |
| `large` | 17 | regular | 22 | Next to a title |
| `xlarge` | 22 | regular | 28 | A state, a tile's main glyph |
| `hero` | 40 | light | 48 | Empty states, onboarding |

Small glyphs are heavier and large ones lighter so the stroke looks constant. The fixed box makes glyphs of different widths share one column.

## Surfaces and materials

Surface levels are fills of the label colour, not materials: `monoSurfaceLevel(.base | .raised | .sunken, radius:)`. A raised surface gets a hairline edge. They need no blur and are unaffected by Reduce Transparency.

Materials, `monoSurface(.floating | .inset, in:)`:

- Reduce Transparency (system or in-app, `\.monoReduceTransparency`): opaque `surfaceOpaque` with a line.
- macOS 26 and later: the system glass, through the public `glassEffect(_:in:)`.
- macOS 14 and 15: `.regularMaterial` with a hairline.

MONO does not imitate system materials with hand-drawn effects. `MonoFloatingPanel` is the AppKit base for borderless, non-activating panels.

## Interaction states

| State | What changes |
| --- | --- |
| Rest | The role's resting fill: none (`plain`), `fillSubtle` (`subtle`), `surfaceRaised` (`raised`), inverted (`prominent`) |
| Hover | One step up in fill; icon glyphs go from secondary to primary; a scrubber thickens and shows its knob |
| Pressed | A stronger fill, and the fill (not the label) gives a little on a short spring (`MonoPressScale`: 0.92 icon buttons, 0.97 controls, 0.985 rows and tiles). With Reduce Motion nothing scales; the control dims slightly instead |
| Selected | `fillSelected`; a 1.5-point outline on surfaces that already have a fill (tiles); the inverted fill on chips; the filled symbol variant on icon buttons |
| Focused | The keyboard focus ring: system colour, 3 points, outside the control |
| Disabled | 40 % opacity, no reaction to the pointer |

Each state differs from its neighbours by something other than hue, and selection never relies on a shade of grey alone where the control already has a fill.

Reusable pieces for custom views:

- `.buttonStyle(.monoPressable(radius:role:isSelected:pressScale:))` — any label gets the full set of states.
- `monoHoverHighlight(in:role:isSelected:)`, `monoPressFeedback(_:scale:)`, `monoSelection(_:in:outlined:)`, `monoFocusRing(_:in:)`, `monoDisabledAppearance(_:)`.
- `MonoInteractionState` and `theme.fill(role, state)` when a view needs to resolve a fill itself.

**Focus.** Buttons with a MONO style get the system's own focus ring, shaped to the control with `contentShape(.focusEffect, …)`. Views that MONO makes focusable itself (the scrubbable `MonoProgressBar`, the search field) draw `monoFocusRing`, which uses the system's colour and width. A `MonoListRow` takes `isFocused` for the keyboard cursor of a list that is driven by arrow keys while text focus stays in a search field. The scrubber is focusable as an *activation* control, like a native slider: reachable with Tab only when the user has turned on keyboard navigation, and never the default focus of a panel that opens.

**Galleries and tests.** `monoInteractionOverride([.hovered, .pressed, .focused])` draws controls as if the pointer or the keyboard were on them. Never set it in the product.

## Components

### Containers and states

| Component | When to use |
| --- | --- |
| `MonoTile(isSelected:minHeight:height:alignment:action:)` | The container of widget content on the Island, in the quick panel, in a pane. With an `action` it is a button with every state; without, a quiet surface. `height:` fixes the outer height for a host that sizes its window from its tiles (the Island): the content is then placed with the horizontal padding only. Never nest tiles |
| `MonoStateView(kind, title:message:…)` | The uniform states of a widget, inside a tile: `.empty`, `.locked` (one primary action that unlocks), `.loading`, `.unavailable`, `.error` (optional retry). `layout: .row` for wide tiles, `.stacked` for square tiles and panels. Use `detail:` for a message that is not a localisation key. With `actionSymbol:`, a row too narrow for the labelled button (half of the Island, a longer language) keeps the text and shows the action as a round prominent button with that glyph and the same label for VoiceOver and the tooltip. At compact density the message is one line, with the full sentence in the tooltip |
| `EmptyStateView` | Nothing to show for a whole pane |
| `ErrorStateView` | A failure reported inside a form row |
| `PermissionStateRow` | A permission: real state as a pill with a glyph, rationale, link to System Settings |
| `MonoBanner(.info | .warning | .error, …)` | An inline notice about this surface, with at most one action. Not a notification; it does not move |
| `MonoSection`, `MonoSectionHeader`, `MonoSeparator` | Grouped rows outside a system `Form`. Header style `.overline` for panels, `.title` for forms. `MonoSeparator(inset:)` between rows, aligned with their text |
| `FloatingPanelSurface` | Material, shape and shadow of a floating panel |

### Controls

| Component | When to use |
| --- | --- |
| `.buttonStyle(.mono(.primary | .secondary | .quiet | .destructive, large:))` | One primary per surface. Destructive is a red wash and a red edge around a label in the text colour (10:1 and more; red text on the neutral fill computed to 4.1:1 in dark); the label itself must say what is destroyed |
| `MonoIconButton(symbol:label:size:variant:isActive:)` | Symbol-only action; the label is mandatory (VoiceOver and tooltip). `variant: .filled` for a control standing alone on a surface; `.prominent` (the inverted disc) for the one action of a small surface or a filled control that is on; `isActive` for something that is on |
| `MonoChip(_:symbol:count:isSelected:)` | A filter above a list, a choice among a few |
| `MonoSearchField` | Plain field with a clear button and a focus ring |
| `MonoToggle`, `MonoSegmentedControl` | The native switch and segmented picker |
| `SettingsRow`, `SettingsValueRow` | A line of a settings form: title, optional subtitle and symbol, trailing control. For VoiceOver the texts are one element and whatever is in the trailing slot stays its own (a switch, a menu, a button: QA-U5, QA3-74); a row with nothing trailing, and `SettingsValueRow`, are one element |
| `MonoReorderableRow(_:subtitle:symbol:isOn:isLifted:) { accessory }`, `MonoDragHandle` | One entry of a list the user orders and switches on and off (the Island's widgets). The row draws the grip and the lifted state (a surface, an edge and a shadow; it does not scale); the list moves the rows. The accessory sits before the switch: the arrows that move the row for people who do not drag. `MonoReorderableRowLayout.textInset(for:)` aligns separators |
| `SidebarItem(_:symbol:isDimmed:count:)` | A sidebar destination |

### Quantities

| Component | When to use |
| --- | --- |
| `MonoMetric(label, value:unit:style:tone:)` | A labelled number: the basic reading of a tile |
| `MonoRingGauge(value:tone:size:) { label }` | One quantity that deserves a glance. 20 in a row, 36 in a tile, 56 as a hero. `value: nil` draws the track only |
| `MonoLinearMeter(value:tone:height:segments:)` | A quantity in a row or under a metric: memory, storage |
| `MonoBatteryIndicator(level:condition:height:segments:)` | Battery, drawn rather than picked from symbol variants: exact fill, same shape from 11 to 40 points. `segments:` for large sizes |
| `MonoSparkline(values, range:tone:style:)` | A short history as a shape (`.line`, `.area`, `.bars`). Put the current value next to it as text |

### Media

| Component | When to use |
| --- | --- |
| `MonoProgressBar(value:)` | Display-only progress |
| `MonoProgressBar(value: $binding, step:onEditingChanged:)` | Scrubbable: drag anywhere to seek, arrow keys with focus, adjustable for VoiceOver. `onEditingChanged` brackets a drag |
| `MonoArtwork(image:size:radius:placeholderSymbol:)` | Album artwork, a thumbnail, an app icon. The placeholder has the same size, so nothing jumps when the image arrives |
| `MonoTransportControls(isPlaying:size:…)` | Previous, play or pause, next, as one group |
| `MonoLevelIndicator(isPlaying:)` | The "now playing" mark. Dots when paused. See [motion.md](motion.md) for when it moves |

### Rows and labels

| Component | When to use |
| --- | --- |
| `MonoListRow(title:subtitle:metadata:isFavourite:isSelected:isFocused:action:) { leading } trailing: { … }` | A row of a history or result list. Titles are `Text`, so user content is passed with `Text(verbatim:)` |
| `MonoRowIcon(symbol)` | The leading mark of a row without an image. `MonoRowIcon.side(for:)` sizes a thumbnail or a swatch to the same column |
| `MonoStatusPill(_:tone:symbol:)`, `MonoStatusPill(verbatim:tone:symbol:)` | A state in one word with its tone. `verbatim:` for text that is already final (a countdown) |
| `MonoTag(_:symbol:)` | A quiet label ("In development") |
| `MonoCountBadge(_:maximum:isProminent:)` | A count next to a label. The figure is in the primary colour: it is read, and it sits on fills that hover and press darken (8:1 at the least on a pressed tile of the Island) |
| `ShortcutBadge`, `MonoKeyHint(keys, label:)` | Key caps; keys and what they do, for a panel footer. A badge is read as words ("Control Option Left Arrow", through `ShortcutBadge.spokenLabel`), not as glyphs a screen reader may not know |
| `MonoTimeText(.countdown | .elapsed | .relative | .duration)` | Time with tabular digits. `.countdown` and `.elapsed` are kept current by the system's own text and change every second: show them only where the user is looking. `.relative` ("2 min. ago") is laid out again once a minute, in a `TimelineView(.everyMinute)`. `MonoTimeText.relative(_:to:)` gives the same words as a string |
| `monoTextColor(_:)` | A text colour that follows the surface context, for text whose font the caller sets |
| `MonoColorSwatch(color:hex:size:showsValue:)` | A copied colour with its value in SF Mono. `Color(monoHex:)` parses `#RGB`, `#RRGGBB`, `#RRGGBBAA` |
| `MonoCopiedMark(isPresented:)` | A transient confirmation next to the thing acted on. It fades in and travels four points (it is text: it never scales), and clears its own binding after `MonoTiming.confirmation` (1.4 s), with one one-shot task. It announces itself to VoiceOver when it appears (`announcement:`, an English key; `nil` when the code that acts already speaks) |
| `StatusDot` | A dot with a tone; always next to text |

`MonoMarkGlyph(size:)` is the mark (a circle, half filled) in the current foreground style. It is the only SwiftUI drawing of the mark: MonoApp's `MonoMarkView` is gone (pass B), and `MonoMark` keeps the AppKit drawing for the menu bar's template image.

### Palette (`Components+Palette.swift`)

A palette is a keyboard surface: a field, results, a footer of key hints. It is built for Command and fits the Clipboard history panel (`design-21-composition-history`). What makes it MONO's and not another launcher's: the mark in front of the field, one monochrome highlight that travels between rows, matched characters set heavier instead of coloured, key caps for what the keyboard does, and a blocked result that stays in the list and says why.

| Component | When to use, and how |
| --- | --- |
| `MonoPalettePanel(selection:generation:resultsHeight:) { field } accessory: { … } content: { … } footer: { … }` | The container. `content` is a plain `VStack` of rows; the panel puts it in a scroll view sized by its content between the bounds of `resultsHeight`, scrolls the selection into view and draws the moving highlight. Give the surface with `.monoElevated(.panel)` and the width with `.frame(width:)`. `accessory` is an optional row under the field (the history panel's filters) |
| `MonoPaletteLayout` | Pure sizes for the host of the window: `width(forUsableWidth:)` (640, less on a narrow display), `maximumHeight(forUsableHeight:)` (60 % of the usable height, at most 560), `resultsHeightRange(usableHeight:chromeHeight:)` (from `stateHeight`, 176, to what the display allows), `frame(inUsableFrame:height:)` (AppKit coordinates; the top edge depends on the display only, so the field never moves when the height changes) |
| `MonoPaletteField(text:prompt:size:symbol:scope:focusRequest:onCommand:) { trailing }` | The field. `.large` (56 points, 20-point text) when the field is the surface; `.regular` (36 points, 14-point text) for a panel with a list. The mark leads unless `symbol:` names an SF Symbol. `prompt` is an English key. Bump `focusRequest` to take the keyboard. `MonoPaletteTextInput` also takes `onFocusChange`, for a host that puts the input in a box and draws `monoFocusRing` on that box (the history panel). `onCommand` receives ↑ ↓ Page Up/Down, ⌘↑/⌘↓, Return, Escape, Tab, Shift-Tab and Delete in an empty field (`MonoPaletteFieldCommand`) while the insertion point stays in the field; it is not called while an input method is composing |
| `MonoPaletteFieldChrome`, `MonoPaletteTextInput` | The two halves of the field, for a module that must supply its own input or its own frame |
| `MonoPaletteScopeChip(_:symbol:)` | One nested level, passed in `scope:` outermost first. Escape, or Delete in an empty field, leaves the level; the footer then says "esc Back" |
| `MonoPaletteStatusView(.idle | .searching | .count(n) | .mode(title:symbol:))` | The trailing slot of the field. The clear button keeps its place when hidden, so nothing shifts when the first character arrives |
| `MonoResultRow(title:matches:subtitle:isFavourite:isSelected:availability:action:) { leading } trailing: { … }` | A result. One height per density (44, 32 compact), selected or not, available or not. It does not draw its selection: the highlight does. The selected row shows the Return cap at its trailing edge, in a place every row reserves |
| `MonoResultIcon(image:)`, `MonoResultIcon(symbol:tone:)`, `MonoResultIcon.mono` | The leading slot: an application's or file's own icon as it is (a placeholder of the same size while it loads), a symbol in a quiet tile, or the mark for a command of MONO itself |
| `MonoMatchedText(_:matches:)`, `MonoMatchedText(_:offsets:)` | A title with its matched characters in semibold on regular, one colour. `ranges(in:offsets:)` converts character offsets, clamping what falls outside |
| `MonoResultAvailability` | `.available`; `.blocked(reason)`, `.needsPermission(reason)`, `.failed(reason)`: the second line becomes the reason with a glyph and the trailing slot becomes a pill ("Blocked", "Locked", "Failed"); the title keeps the primary colour and the row can still be selected. `.disabled` is the plain 40 % row that needs no explanation |
| `MonoResultKindLabel(_:)`, `ShortcutBadge` | What goes in the trailing slot: the kind in a word, or the shortcut of a command |
| `MonoResultSectionHeader(_:count:)` | "Top hit", "Applications", "Commands", "Files", "Calculator", "Recent", "Favourites". 28 points; a header for VoiceOver |
| `MonoCalculatorResult(expression:outcome:isSelected:isCopied:onCopy:)` | A calculation as a result: the expression in SF Mono, the value in `metricLarge`, a copy button, the Return cap when selected. `.invalid(reason:at:)` is shown calmly (no red: an unfinished expression is not a failure), with the reason in words and the offending range underlined, at the same 84 points as a value |
| `MonoActionMenu(subject:items:selection:onActivate:)` with `.monoPalettePopover(isPresented:)` | The secondary actions of the selection. A level inside the palette's own window: the results recede, the menu has the arrows and Return, Escape returns to the list. `MonoActionMenu.selection(from:moving:in:)` moves its cursor |
| `MonoPaletteStateView(.empty | .loading | .noResults(query:) | .error(detail:retry:) | .permissionNeeded(…))` | The states of the results area, all through `MonoStateView` at one height. Before a query, a palette lists favourites and recents as ordinary sections (`design-19-composition-command-empty`); `.empty` is for when there are none |
| `MonoPaletteFooter { hints } trailing: { … }` | `MonoKeyHint`s for what the selection offers; the trailing slot takes Escape or a transient confirmation |

Rules of a palette:

1. **Typing never shifts the layout.** The field is the first row and the window grows downwards from a fixed top. The results area never goes below 176 points, the height of every state view, so "typing", "no result" and "three results" share one frame.
2. **Results are replaced, not emptied.** While a search runs the previous results stay and the field's trailing slot shows the spinner. `.loading` is only for a first search with nothing to keep.
3. **The height jumps.** It is never animated: rows contain text, and an animated window frame would lay them out at every size.
4. **A blocked command is visible.** `ActionAvailability.unavailable` maps to `.blocked`, `.permissionRequired` to `.needsPermission`, a failed `ActionResult` to `.failed` on the row that was run.
5. **The pointer does not move the keyboard cursor.** Hover is a row's own fill; a click runs the row.

### The moving selection (`Components+Selection.swift`)

One highlight glides between rows instead of each row lighting up.

- **A Core Animation layer.** The highlight is retargeted at the rate of a held arrow key. The app sets a target; the render server moves the layer on the `cursor` spring. No SwiftUI frame is evaluated on the way.
- **Outside the layout of the rows.** `monoSelectionHighlight(_:)` goes on the *content* of the scroll view and draws in its background; rows declare where it can rest with `monoSelectionAnchor(id)` (`monoPaletteItem(id)` adds the scroll identity). Moving the selection changes which anchor is read; no row is laid out again.
- **Interruptible.** Each move starts from where the layer is on screen at that instant.
- **Reduce Motion: it jumps.** No animation is added.
- **`generation`.** A counter the caller bumps when the list is replaced (a new query): the highlight then jumps to the selected row instead of crossing unrelated rows.

`isOutlined: true` adds the selection outline (1.5 points, 4:1 and more against the fill and the surface) in every appearance, not only with Increase Contrast. It is for a cursor that is the keyboard focus itself: a grid with no text field, where there is no insertion point and no Return cap to say where the keyboard is. The layout picker sets it.

What a view that uses it must respect: a row does not draw its own selection (`drawsSelection` stays false); a row does not change size when selected; with a lazy stack, scroll to the selection first, because the highlight needs the row to exist.

`MonoSelectionHighlight(frame:radius:generation:)` is the same highlight for a list that knows its row frames. `MonoGridNavigation.index(from:moving:count:columns:isEnabled:)` is the arrow-key rule shared by the layout picker and the actions menu: the cursor stops at the edges, skips what is not enabled, and lands on the last cell when the row below is shorter.

### Layouts and profiles (`Components+Layouts.swift`)

A layout is a region of a screen, and that is all that is drawn. MONO does not capture windows: there are no thumbnails.

| Component | When to use, and how |
| --- | --- |
| `MonoLayoutShape` | One or more unit rectangles of the usable area, **origin at the top left**. Presets from `.leftHalf` to `.maximise`; `init(appKitUnitRect:)` for a rectangle whose origin is at the bottom left |
| `MonoLayoutGlyph(_:size:emphasis:)` | The outline of a screen with the destination filled. 16 next to a caption, 20 next to body text, 44 in the picker, 64 as a hero. Lines and gaps snap to device pixels. `emphasis`: `.rest`, `.hover`, `.selected`, `.onProminent`; disabled follows `\.isEnabled`. Hidden from VoiceOver: always next to its title |
| `MonoLayoutPicker(items:selection:columns:onHover:onActivate:)` | A grid of glyph, title and shortcut. The selection is the moving highlight, and the selected cell also has a darker glyph and a heavier title. `titleLines: 2` reserves two lines for every title ("Bottom Right Quarter", or a translation) so the glyphs of a row stay on one line; the row of key caps exists only when a layout has a shortcut. The host owns the keys: `MonoLayoutPicker.selection(from:moving:in:columns:)` for the arrows, `onActivate` for Return and click, `onHover` to preview what the pointer is on |
| `MonoDisplayArrangement(displays:targets:height:)` | The displays as they are arranged, from `NSScreen.frame` and `visibleFrame` (`MonoDisplayDescriptor`, AppKit coordinates). The menu bar is a band at the top and the Dock a bar on its edge; the destination (`MonoDisplayTarget`: a display and a shape) is a translucent region that glides when it changes. Displays that are not targeted step back |
| `MonoPlacementOverlay(target:generation:)`, `MonoPlacementOverlay(targets:generation:)` | The rectangle on the real screen, or several (what a work profile would do on one display). The host puts it in a borderless, click-through window covering the display and gives the destination in the view's coordinates (`MonoPlacementOverlay.rect(forScreenRect:inScreenFrame:)`); `nil` hides it. A grey veil and a doubled line, light inside and dark outside, so it shows on any content. Reduce Transparency: the line alone. Reduce Motion: it jumps |
| `MonoProfileRow(name:assignments:isSelected:action:) { trailing }` | A profile in a list: its name, the displays it targets, and a strip of application icon and layout glyph pairs (five, then "+n") |
| `MonoProfileEditor(assignments:onPickLayout:onPickDisplay:onRemove:onAdd:)`, `MonoProfileAssignmentRow` | The list of a profile being edited: application, layout, display, remove; a last row adds an application; empty, it says what a profile is for. The two value buttons call the host, which presents the choice |
| `MonoPlacementReport(profileName:entries:isGrouped:)` | What applying a profile did, application by application: `MonoPlacementOutcome` is `.placed`, `.constrained` ("Limited by the app"), `.windowNotFound`, `.notRunning`, `.incompatible` ("Cannot be placed": full screen, minimised, a display that is not connected), `.failed`, each a word and a glyph. The heading counts what was placed out of the whole and names every other outcome with its count. `isGrouped: false` inside a floating panel |
| `MonoPlacementSummary(outcomes:)` | The counts, the tone of the heading (positive only when every window was placed as asked) and the matching `MonoConfirmation` |

### Panels, confirmations, errors (`Components+Panels.swift`)

| Component | When to use, and how |
| --- | --- |
| `monoElevated(.ambient | .panel | .popover)` | The surface, edge and shadow of a level. `.panel` is the system material (glass on macOS 26), opaque with Reduce Transparency; `.popover` is opaque |
| `MonoPanelHeader(_:) { trailing }`, `MonoSubjectChip(_:icon:)` | The first row of a keyboard panel without a text field (the layout picker, a report): the mark, a title, and what the panel applies to. Same height as a large palette field |
| `monoPanelPresence(_:)`, `MonoPanelPresence` | Entrance of a keyboard surface (see [motion.md](motion.md)). The controller of the window holds a `MonoPanelPresence`, one per presentation, and the content takes it: `isPresented` starts the entrance when the content appears, `isLeaving` tells a content whose model is about to be emptied to draw a blank surface of `surfaceSize` instead |
| `MonoPanelExit.plan(isDismissal:reduceMotion:)`, `MonoPanelExitFade` | The exit, for the AppKit controller: whether a close fades, and the fade itself, in a window that never takes the keyboard. The controller orders its panel out in the same turn whatever the plan. See [motion.md](motion.md), "How a panel leaves" |
| `monoSolidWhenReduced()` | For a view on a material the system draws (a popover, a sidebar): with Reduce Transparency it covers the material with the window background |
| `MonoMotionPreference.reducesMotion` | What `\.monoReduceMotion` is, for code with no view to read it from |
| `monoReceded(_:)` | The content of a panel under its own popover |
| `MonoTransientConfirmation($confirmation)`, `MonoConfirmationMark` | "Copied", "Placed left half", "Profile applied: 3 of 4". Set the binding; it leaves after 1.4 s. `MonoConfirmation(_:outcome:)`: `.done` is the inverted capsule with a check, `.partial` a caution capsule with a triangle. Post the accessibility announcement from the code that acts |
| `MonoInlineError(_:actionTitle:action:)` | A failure next to what failed, with its reason and at most one action. 28 points, one line. Clear it with `monoExpires(_:after: MonoTiming.notice)` (6 s) or at the user's next action. In a result list use `MonoResultRow(availability: .failed(…))` instead: same words, no change of height |
| `MonoDestructiveConfirmation(_:consequence:confirmTitle:…)` | A destructive command confirmed where it was asked for. It takes the place of the row (same height, same identifier, same selection). By default Return and Escape cancel and only ⌘↩ or a click on the destructive button confirms. A host whose arrows move between the two answers (Command) passes `defaultAnswer:` and the key caps of each: the answer under the keyboard carries the Return cap, and the destructive one gains the selection outline, so it is never told by a stronger red alone. Without a `consequence` the question may take two lines (a narrow palette). The host wires the keys |

## Stacked panels

One rule decides everything else: **one keyboard surface at a time**, enforced by `KeyboardFocusArbiter` in MonoCore. `MonoPanelStacking` is the same table as code.

| Level | Surfaces | Keyboard | Surface |
| --- | --- | --- | --- |
| `ambient` | The Island, the placement overlay | Never | Black (Island); a veil and a line (overlay) |
| `panel` | The palette, the layout picker, the history panel | Always, one at a time | System material, radius 20, floating shadow |
| `popover` | The actions menu | Borrowed from its panel | Opaque, radius 12, in the panel's own window |

| Asked for | While this is on screen | What happens |
| --- | --- | --- |
| A panel | Another panel (or the same) | **Replace.** The old one is ordered out without an exit animation, in the same turn the new one enters. Two keyboard surfaces are never on screen together, not even for the length of a fade. A palette that hands over to the layout picker keeps the top edge and the height of the first row, so it reads as one surface changing content |
| A panel | The Island or the overlay | **Coexist.** The panel is above. The Island keeps what it shows and gives up the keyboard if it had it; it does not close |
| The actions menu | The palette or the history panel | **Nest.** The menu opens inside the panel, above the footer; the results recede |
| The actions menu | Anything else | Refused: it belongs to a panel with results |
| The Island, the overlay | Anything | **Coexist.** They never push a surface out |

**No scrim.** MONO never dims the screen behind a surface: the user's work stays as it is. The only thing that steps back is the content of a panel under its own popover (`monoReceded`: 42 % opacity, no pointer, out of the accessibility tree).

**Where a confirmation appears.** Where the user is looking: in the footer of the surface if it stays open; as an Island activity if the action came from a shortcut or closed its surface. MONO does not open a window to say that something worked.

**Depth stops at two.** A popover does not open another level. A destructive action asked from the actions menu closes the menu and is confirmed in the row.

## Accessibility

**Contrast.** Computed from nominal colour values, not measured on a display:

- Island: primary text (Snow on black) about 19:1; secondary (Silver) about 8:1; tertiary (Snow at 50 %) about 5:1.
- Standard: text colours are the system label colours. In light, the system's secondary label on the window background computes to roughly 3.8:1, which is the platform's own choice; MONO therefore keeps secondary for supporting text and never for the only statement of a state. Tertiary is decoration and disabled text only. Increase Contrast raises all three, because they are system colours.
- Tone text in light uses darkened variants (about 5:1 on the window background); the bright system colours are kept for glyphs and fills.
- The focus ring on the Island uses the system hue at 90 % opacity, because the system's translucent colour is hard to see on black.

Palette, layouts and panels (iteration 03), computed the same way, on the window background and on the opaque panel (white in light, Graphite in dark) that replaces the material with Reduce Transparency. On the material itself nothing can be computed: it depends on what is behind.

| Pair | Light | Dark | Island |
| --- | --- | --- | --- |
| Selection highlight against its surface | 1.3:1 | 1.4:1 to 1.5:1 | 1.6:1 |
| Title (primary) on the highlight | 10.7:1 to 12.2:1 | 6.9:1 to 9.1:1 | 12.0:1 |
| Second line (secondary) on the highlight | 3.6:1 to 3.8:1 | 4.0:1 to 4.8:1 | 5.1:1 |
| Layout glyph: outline · region at rest · region selected | 3.8:1 · 5.7:1 · 13.2:1 | 5.1:1 · 5.9:1 · 9.7:1 | — |
| Destination region's edge on a display of the arrangement | 8.2:1 | 6.8:1 | — |
| Text of a destructive button or a partial confirmation on its wash | 11.4:1 to 13.7:1 | 7.5:1 to 10.8:1 | — |
| Placement overlay, visible line against content | 3.4:1 on white (the dark line) | 13:1 on black (the light line) | — |

What follows from these figures:

- The highlight is a quiet step, far under 3:1, so **selection is never the fill alone**: the selected row carries the Return cap, the selected layout a darker glyph and a heavier title, and with Increase Contrast the highlight gains the 1.5-point selection outline (3.8:1 or more against the fill).
- The second line of a row is the system's secondary label, 3.6:1 at its lowest. It is supporting text. Whatever must be read to act (the title, the reason of a failure, the text of a button) is in the primary colour, including on a blocked row.
- Red text on a red wash, or on the selection highlight, computes to about 3:1 in dark. The destructive button is therefore a red edge and a red wash around a label in the text colour; a destructive entry of the actions menu is a red glyph next to a title in the text colour; and the reason of a failed row is in the primary colour next to a red glyph.

**Measuring: `MonoContrast`** (`Accessibility.swift`). `MonoContrast.ratio(of:on:scheme:)` gives the WCAG 2 ratio of a colour of the theme on a stack of others (first at the bottom), translucent colours composited first, each resolved to the value the system gives it in an appearance. `MonoContrast.text` is 4.5, `MonoContrast.graphic` is 3. Use it in a test whenever a text or a mark that informs gets a new surface. Its limits: it computes, it does not measure a display; it knows nothing of a material; and `windowBackgroundColor` resolves to white in the light appearance although a window draws it at about #ECECEC, so the light pairs are tested on both.

Figures of this pass (`DesignApplyTests`), light on white · dark on the window background:

| Pair | Light | Dark | Bar |
| --- | --- | --- | --- |
| Destructive button: label on its wash, at rest · pressed | 12.8 · 10.3 | 10.5 · 8.0 | 4.5 |
| What it replaced: red label on the neutral fill | 5.2 | **4.1** | 4.5 |
| Selection outline against the surface · against the fill | 4.3 · 4.1 | 5.5 · 4.5 | 3 |
| Primary text on the highlight · on a caution wash | 12.1 · 13.6 | 8.8 · 9.6 | 4.5 |
| Secondary text on the surface · on the highlight | **3.9 · 3.7** | 5.9 · 4.7 | 4.5 |
| Battery outline in a window, level known · unknown | 4.3 · 3.5 | 5.5 · 4.6 | 3 |
| Battery outline on the Island, level unknown: on black · on a tile | — | 3.4 · 3.6 | 3 |
| Count badge on a tile of the Island: rest · hovered · pressed | — | 10.5 · 9.2 · 8.0 | 4.5 |

**Where a system colour prevents AA.** The secondary label of macOS in the light appearance is black at 50 %: 3.9:1 on white, 3.7:1 on the selection highlight. MONO does not replace it (it follows Increase Contrast, which a fixed grey would not). The consequence is a rule, applied in this pass: second lines, key-cap labels, overlines and counts are secondary; a title, a reason, the text of a button, a state that is said nowhere else are primary. The status pill of a neutral state ("Blocked", "Skipped", "Not running") is still secondary text on a neutral fill (3.8:1 in light): the same state is always said in primary text next to it (the reason on the row, the sentence of the report), which is what keeps it from being the only statement.

**Announcing: `MonoAnnouncement`.** `MonoAnnouncement.post(_:priority:)` and `post(key:)` speak a change that happens away from the keyboard focus. The announcement is posted on the window that has the keyboard (the palette, the picker, the history, MONO Control), because MONO's panels do not make it the active application and an announcement posted on an inactive application may be dropped (QA3-73); on the application only when MONO has no key window (the Island). Added in pass B: a step of the welcome tour ("Step 2 of 5. Built in modules"), the shortcut recorder (a key refused, a recording interrupted), capture pausing and resuming in the history panel, copies no longer being kept, the row the palette's cursor rests on after a search, the question of a destructive confirmation. Posted by: the palette (the selection, through the model; the number of results once the list holds; a notice), the layout picker (the cursor and its destination; a placement that failed), the profile panel (the report, with every count), the history panel (the cursor; a deletion), the Island (an activity arriving), `MonoCopiedMark` and `MonoTransientConfirmation`. Nothing is built when VoiceOver is off.

**Rows and their controls.** A `SettingsRow` with trailing content keeps its texts as one element and each control as its own (since pass B this is the default: QA-U5, QA3-74); give each control a label that names the row. `.separateControls(false)` makes the row one element, for a trailing content that is only a value to read. `ErrorStateView` and `PermissionStateRow` keep their button apart from their text, and the latter names its permission in the button's label.

**Never colour alone.** A match is a weight. A blocked, locked or failed result is a glyph, a sentence and a pill. Every outcome of a placement report is a word and a glyph of its own (check, exclamation mark, question mark, dash, cross). A partial confirmation is a triangle and a different capsule. Every tone has a glyph or a word. Charging is the bolt; low and critical are also the length of the fill; permission states have a check, a cross or a question mark; selection is a fill plus an outline, an inversion or a filled glyph.

**Focus.** See "Interaction states". Do not disable the system focus ring on a button without drawing `monoFocusRing` in its place.

**VoiceOver.**

- `MonoIconButton` requires a label. `MonoTransportControls` labels its three buttons ("Previous", "Play" / "Pause", "Next").
- Gauges, meters, the battery and the progress bar expose their value as a percentage but have no label of their own: add `.accessibilityLabel("Battery")` where you use them, or combine them with the text next to them.
- `MonoSparkline`, `MonoLevelIndicator`, `MonoArtwork`, `MonoIcon` and `StatusDot` are hidden: they repeat what adjacent text says. If a sparkline carries information that no text carries, give its container a label and a value.
- `MonoListRow`, `MonoChip`, `MonoTile` and `MonoIconButton(isActive:)` add the selected trait.
- `MonoCopiedMark` is visual. Post an accessibility announcement from the code that performs the copy.

**Palette and layouts.**

- Focus order of a palette: the field has the keyboard and keeps it; the results are reached with the arrows, not with Tab. For VoiceOver the order is field, results (each section header is a heading, each row a button with the selected trait), footer. The footer's key hints are hidden: the same actions are on the rows.
- `MonoResultRow` reads as title, second line or reason, state ("Blocked", "Locked", "Failed"), "Favourite". The Return cap is hidden. Give the row's secondary actions as accessibility actions, as the history panel does.
- `MonoPaletteTextInput` takes the prompt as its label. `MonoPaletteStatusView(.searching)` is labelled "Searching"; announce the number of results from the model when a search settles.
- `MonoCalculatorResult` exposes the expression, the value (selectable text) and a "Copy result" button.
- `MonoActionMenu` is labelled "Actions", its title is a heading, its entries are buttons; while it is open the results are out of the accessibility tree.
- `MonoLayoutPicker` is labelled "Layouts"; a cell reads as its title and its shortcut, with the selected trait. The glyph is hidden.
- `MonoDisplayArrangement` is one element labelled with the names of the displays: say the destination in text next to it, as the picker composition does. `MonoPlacementOverlay` is hidden: announce the placement from the module.
- `MonoPlacementReport`: the heading is a heading with the counts; each line reads as application, detail, outcome.
- `MonoDestructiveConfirmation`: the question and its consequence are one element, then "Cancel", then the destructive button. Move VoiceOver to it when it replaces the row.
- `MonoTransientConfirmation` and `MonoInlineError` are visual or brief: post an announcement from the code that acts.

**Reduce Motion and Reduce Transparency.** Read `\.monoReduceMotion` and `\.monoReduceTransparency`, which merge the system settings with MONO's own preferences. Every shared modifier and transition already honours them; see [motion.md](motion.md).

## Environment

Install `.monoEnvironment(motion:transparency:)` once at the root of every window. It merges the system accessibility settings with the user's preferences into `\.monoReduceMotion` and `\.monoReduceTransparency`, and applies the tint. Then, where relevant, `.monoSurfaceContext(_:)` and `.monoDensity(_:)`.

## How the product uses the system

Iteration 02 rebuilt every surface from these components. The scenes named below are rendered by `swift run MonoSnapshots <folder> [filter]`.

### The Island (`island-*`, `widget-*`)

`IslandRootView`, `IslandSurface` and `IslandMenuBarView` set `.monoSurfaceContext(.island)`; the surface and the widget board set `.monoDensity(_:)` from the user's `IslandDensity` (`IslandDensity.mono`). Below them nothing reads `MonoColor.island*`: components and widgets take their colours from the theme and their sizes from the metrics.

| Part | Built from |
| --- | --- |
| Header | `metricLarge` clock, `body` date, `MonoIconButton(variant: .filled)` for the pin and the gear. Pinned is `variant: .prominent` with the filled glyph: a fill and a shape change |
| Tile | `MonoTile(height:)`, at the height the widget reports. A widget with a detail view gets `MonoTile(action:)` (hover, pressed, focus, press on the fill) and a trailing chevron; its content is told a width reduced by the chevron |
| States | `IslandWidgetStateView` maps `IslandWidgetAvailability` to `MonoStateView`: `empty` keeps the widget's glyph, `locked` carries the widget's `unlockAction`, `loading`, `unavailable`, `error`. The title is the widget's name, the message is the widget's |
| Detail | A capsule back button (`.monoPressable`), the widget's `actions` as small filled icon buttons, and the widget's view in a `MonoTile(height:)` of `IslandLayout.detailHeight(for:)` |
| Battery | `MonoBatteryIndicator` with `MonoBatteryCondition` (normal, low, critical, charging with the bolt), `metricMedium` level, status line; alone on a row it adds the estimate and a "Low Power" pill. Detail: segmented indicator and `metricLarge` level on one side, three `IslandDetailRow`s on the other |
| System | Three `MonoMetric` readings over 3-point `MonoLinearMeter`s; at compact density label and value share a line. Tones: processor from 70 % and 90 %, memory and storage from 85 % and 95 % (`SystemLoadTone`). Detail: the processor as a `MonoRingGauge`, memory and storage as meters with whole figures |
| Now Playing | `MonoArtwork`, `headline` title with a `MonoLevelIndicator`, `MonoProgressBar` (scrubbable only when seeking is possible; the seek is sent when the drag ends), `MonoTimeText(.duration)`, `MonoTransportControls`; before consent, a secondary button with the widget's unlock action |
| Calendar | The event's colour as a 3-point bar, `bodyEmphasised` title, start time and a `MonoStatusPill(verbatim:)` countdown that takes the caution tone only when the event is imminent. `ViewThatFits` drops the start time before it truncates the countdown |
| Clipboard | `MonoRowIcon` of the latest kind, kind or (if allowed) text, `MonoTimeText(.relative)`, `MonoCountBadge`. Detail: one-line `MonoListRow`s that copy an item back |
| Rest | `IslandCompactStyle` gives both sides one type size (12 medium, tabular) and one glyph height (11): drawn battery, level mark, the event's dot |
| Activity | A mark, the title, a value. By kind: media shows the level mark and the artist; calendar shows the countdown as a caution pill; clipboard a check when it has no value; a critical tone colours the value |
| Menu bar view | The same header and board on a black card. Below 340 points of width every widget takes a row of its own |

A widget's tile either opens a detail or carries controls of its own, not both (a tile that is a button should not contain buttons). Commands of a widget with a detail go in `actions`, shown in the detail's bar.

### Command (`command-*`)

`CommandPaletteView` is a `MonoPalettePanel`; `CommandPalettePresentation` decides, as plain data, what each part shows for a state of the model.

| Part | Built from | Scenes |
| --- | --- | --- |
| Field | `MonoPaletteField` (large) with `MonoPaletteStatusView`: the count, "Calculator", the spinner while files are still looked for or a command runs | `command-applications`, `command-calculator-result`, `command-results-while-searching-files`, `command-running` |
| Rows | `MonoResultRow` under the panel's one highlight; `MonoResultIcon(image:)` for an application's or a file type's own icon, `MonoResultIcon.mono` for MONO's own commands; "⌘n" where ⌘-digits reach | `command-empty-favourites-recents`, `command-files`, `command-row-states` |
| Blocked | `availability: .blocked` / `.needsPermission`: the reason on the row, a pill, "Show Why" in the footer | `command-commands-one-blocked`, `command-blocked-selected` |
| States | `MonoPaletteStateView`, all at 176 points: hint, loading, no result, files unavailable; blank while a first search is not slow yet | `command-empty-hint`, `command-searching-files`, `command-no-results`, `command-files-unavailable`, `command-pending` |
| Calculator | `MonoCalculatorResult`, with its copy button; an unfinished expression is shown calmly | `command-calculator-result`, `command-calculator-error` |
| Actions | `MonoActionMenu` in `monoPalettePopover` | `command-secondary-actions`, `command-secondary-actions-in-list` |
| Confirmation | `MonoDestructiveConfirmation` in the place of the row | `command-confirmation`, `command-confirmation-confirm-selected`, `command-narrow-confirmation` |
| What happened | The command's row, then the reason in full, then "Open System Settings" for a permission | `command-permission-needed`, `command-unavailable`, `command-failed` |
| Sizes | 620 points wide at most; under 480 the footer keeps one hint and the ⌘-digits go; the results area takes what a small display leaves | `command-narrow-display`, `command-small-display`, `command-window-entered` |

### Windows (`windows-*`)

`WindowsPresentation` turns the models' values into shapes, destinations and outcomes.

| Part | Built from | Scenes |
| --- | --- | --- |
| Picker | `MonoPanelHeader`, `MonoLayoutPicker` (two title lines, outlined cursor), then the destination: the layout's name, the display and the size in points, "Nothing moves until you press Return", and `MonoDisplayArrangement` | `windows-picker`, `windows-picker-single-display`, `windows-picker-other-display`, `windows-picker-hover`, `windows-picker-pressed` |
| Picker, when it cannot | The reason takes the place of the size, in primary text with a glyph: "Not available here" or "The window was not placed" | `windows-picker-cannot-apply`, `windows-picker-failure` |
| Profile preview | The displays with every destination, a heading that counts what would move, one line per application with its layout glyph and "Will move", "Already in place" or the reason and "Skipped"; an explicit Apply | `windows-profile-preview`, `windows-profile-preview-nothing-to-move` |
| Profile report | `MonoPlacementReport` and, in the footer, `MonoConfirmationMark`: a caution capsule unless every window was placed as asked | `windows-profile-report-partial`, `windows-profile-report-complete` |
| Accessibility | Why, two lists ("MONO uses it to", "MONO never") told apart by their heading and their glyph, what keeps working, the real state as a pill, the three buttons | `windows-permission-explanation`, `windows-permission-asked`, `windows-permission-granted` |
| Profile editor | The application's icon, name and bundle identifier (what the profile stores); the layout's glyph next to its menu; `MonoInlineError` or `MonoConfirmationMark` under the profile a capture was asked for | `windows-profile-editor`, `windows-profile-editor-problem`, `windows-profile-editor-empty` |

Application icons come from `\.windowsApplicationIcons` (the system's, by bundle identifier; drawings in the scenes).

Since pass B the picker's header shows whose window it places (`MonoSubjectChip` with the application's icon and name) and each layout shows its shortcut as key caps, **when the model carries them**: `WindowsPickerModel.subject` and `.keys` (scene `windows-picker-subject-shortcuts`). Nothing sets them in the product yet: the target is known to `WindowsService.showPicker`, and the bound combinations to the shortcut centre in the app shell, neither of which is a view's file. Until they are set the header and the cells are as before.

The explanation of the permission never asks macOS on a plain Return (QA3-64): the panel can be raised by a global shortcut while the user types. Return and Escape leave; "Continue" is a click or ⌘↩, and only while it is shown; "Open System Settings" is ⌘O. The key caps next to the three buttons say so (`windows-permission-explanation`, `windows-permission-asked`).

The destination on the real screen is `MonoPlacementOverlay` in one click-through window per display (`WindowsOverlayController`), in place of the accent-coloured AppKit rectangle of wave 1: a grey veil and a doubled line that show on light and dark content, the line alone with Reduce Transparency.

### Clipboard history panel (`clipboard-panel-*`)

A sunken search well around the AppKit field (kept: it takes focus deterministically), `MonoChip` for the kinds and a star `MonoIconButton(isActive:)` for favourites, `MonoBanner` for "paused" (with Resume) and "access refused", `MonoListRow` for items (thumbnail through `MonoArtwork`, swatch, file icon or `MonoRowIcon` in the leading column; ⌘-digit as metadata; the list's cursor as `isSelected`). Since the design pass of iteration 03: the field is `MonoPaletteTextInput` and its well draws `monoFocusRing` while the field has the keyboard (`clipboard-panel-empty`); the cursor is the selected fill plus the selection outline and a Return cap in a place every row reserves (`clipboard-panel-selected-row`); an item that removes itself carries a pill with a timer glyph and the time left, rounded up, and VoiceOver hears "Disappears in 5 min" (`clipboard-panel-expiring-item`)., `MonoStateView(layout: .stacked)` for the four empty states, `MonoKeyHint` in the footer. The context menu and the accessibility labels and actions are unchanged.

Since pass B every action on screen has a key (QA-D6): ⌘P pauses and resumes capture (the pause button and the banner's "Resume"), and Escape empties a search before it closes the panel, as in a search field. The footer says both ("⌘P Pause" or "Resume"; "esc Clear" while a search is typed) and drops its last hints before it clips one in a longer language; the pause button's tooltip carries its key (`clipboard-panel-searching-keys`, `clipboard-panel-paused`). When the history cannot be written to, a `MonoBanner(.error)` says "Copies are not being saved" with the reason, above the pause and access notices, in the words MONO Control uses (`ClipboardStorageNotice`; `clipboard-panel-storage-failing`).

The panel closes as soon as an item is copied, so it shows no "Copied" mark of its own: the confirmation is the Island's activity.

### MONO Control (`control-*`)

Panes stay system grouped forms. Shared pieces, in MonoApp:

- `ModuleSwitchRow`: the first row of a module's pane (mark, name, summary, `ModuleStatePill`, switch, and the failure with its retry).
- `ModulePaneHeader` (Command, Windows) and `ClipboardPaneHeader`: the switch row, then the module's main shortcut with what the shortcut centre says of it (in conflict, refused by macOS, unassigned: `control-command-shortcut-conflict`), and for Clipboard a history that refuses writes (`control-clipboard-storage-failing`) or a module that could not start (`control-clipboard-could-not-start`).
- `IslandModePicker`: the five display modes as a radio list; each row has a drawn picture of the top of a display (`IslandModeGlyph`), a title, one line of explanation and a check. Also used, compact, in the welcome tour.
- `IslandWidgetList`: `MonoReorderableRow`s with a one-line summary per widget. Dragging the grip and pressing the arrows make the same call (`IslandSettings.moveWidget`); the arrows name their widget ("Move Battery up").
- `SettingsSlider`: a slider with its value in tabular digits; the value and its unit are the slider's accessibility value.

Pane by pane, what pass B settled:

| Pane | What it shows | Scenes |
| --- | --- | --- |
| Windows | The permission as a `PermissionStateRow` with its real state, then one sentence in primary text for what that state means now (`WindowsPaneCopy.permissionNote`: off, will ask, granted, refused; a glyph per state), then what a refusal leaves working. The layouts by family (`WindowsPaneCopy.families`: picker, halves, thirds, quarters, whole window, displays, going back), one form row per family so the separators fall between families: glyph, name, key caps or a quiet "Not assigned". Options. Profiles, each under its name; the last report as `MonoPlacementReport`, line by line | `control-windows`, `control-windows-on`, `control-windows-granted`, `control-windows-refused`, `windows-pane` |
| Command | Header with the palette's shortcut; sources, file search, favourites and recents | `control-command`, `control-command-shortcut-conflict` |
| Clipboard | "One-time codes": keep, forget after a delay (1 to 60 minutes, 5 by default), never record; the footnote states the rule as a guess, what it misses and what each choice costs (`ClipboardPaneCopy.sensitiveFootnote`). Clearing "removes from MONO's history and from its files"; the storage footnote says snapshots still include the folder and that FileVault, if on, is the only protection at rest | `control-clipboard`, `control-clipboard-codes-never` |
| Shortcuts | Grouped by owner, MONO's own first, then the modules in the catalogue's order (`ShortcutsPaneSupport.groups`); a layout carries its glyph. The button's value for VoiceOver is its combination, "Not assigned" or "Type shortcut…". Under a row, in primary text: a conflict, a key refused, a recording that stopped because the window lost the keyboard | `control-shortcuts`, `control-shortcuts-all-modules`, `control-shortcuts-conflict` |
| Appearance | "Materials: Reduced" names what it reaches (see [motion.md](motion.md), "Reduce Transparency") | `control-appearance` |
| Privacy | "MONO sends it nowhere" in place of "never leaves this Mac"; erasing "removes"; each "Show in Finder" names its folder | `control-privacy` |

### Quick panel (`quick-panel-*`) and welcome tour (`onboarding-*`)

The quick panel lists the four modules that exist with `QuickModuleRow`: mark, name, a line of state and a switch. The line is the state in words and what the module is doing ("Running · 4 items", "Off · Records nothing", "Off · Holds no shortcut", "Running · Will ask for Accessibility" with a caution dot). A problem replaces the line and the dot becomes a glyph: "Copies are not being saved", "Could not start" with "See Why…", which leads to the pane where the reason and the retry are. For VoiceOver the name and the state are one element and the switch another. The modules in development are named on one line. In "Menu bar only" mode it embeds `IslandMenuBarView` and the Open/Hide buttons are not shown. Scenes: `quick-panel-windows-needs-permission`, `quick-panel-windows-ready`, `quick-panel-clipboard-storage-failing`, `quick-panel-clipboard-could-not-start`, `quick-panel-command-shortcut-conflict`.

The tour is one window of 600 × 500 points for every step. Its rows sit in raised groups (`monoSurfaceLevel(.raised)`). The Modules step lists the four modules that exist, each with one sentence that says whether it starts on or off (`OnboardingCopy.summary`, checked against the catalogue's defaults) and its switch; the modules in development are one line under them. The Permissions step shows real states as pills and asks for nothing. The Island step uses the mode picker. The last step lists the way into each module that is on (`OnboardingCopy.mainShortcuts`), not every shortcut (`onboarding-5-ready-all-modules`). Return continues, ⌘[ goes back; each step is announced with its place and its title, and its title is a heading.

## Text never scales

Measured on the running app: text that changes size during an animation is rasterised again at every size it passes through, and each size stays in the glyph cache. The system therefore never animates the size of anything that contains text or symbols:

- Press feedback scales the control's fill (`monoPressableFill`), not its label.
- `monoContentSwap` is a fade. `monoReveal`, `monoSlide` and `monoStagger` add a few points of travel. `monoScaleFade` is for plain shapes only.
- A lifted row changes surface, edge and shadow, not scale.
- The play/pause glyph cross-fades.
- On the Island, content is laid out once at its final size; the black shape grows and shrinks around it (see [motion.md](motion.md)).
- `minimumScaleFactor` is used only where the available width does not animate.

What still scales, all of it plain shapes: control fills under a press; the knob of a scrubbable `MonoProgressBar` when the pointer arrives; the bars of `MonoLevelIndicator`; gauge, meter and battery fills moving to a value.

## Strings

The design system contains a few user-facing strings, written as English keys like the rest of MONO: "Previous", "Play", "Pause", "Next", "Favourite", "Copied", "Clear search". French for the strings added by the design work is in `Resources/fr.lproj/Localizable+Design.strings`.

Pass B of iteration 03 added `Resources/fr.lproj/Localizable+DesignB.strings` (the panes, the tour, the quick panel, the keys of the history panel, the names of the keys for VoiceOver) and removed forty-two entries whose English key no longer exists in the code (QA3-23, QA3-51, and the sentences this pass replaced). French can be rendered off screen: put the merged table next to the tool (`<bin>/fr.lproj/Localizable.strings`, with an empty `en.lproj`) and run it with `-AppleLanguages "(fr)"`.

Iteration 03 added, in `Resources/fr.lproj/Localizable+Design3.strings`: "Searching", "1 result", "%lld results", "Blocked", "Locked", "Failed", "Copy result", "Actions", "Nothing matches “%@”.", "The search could not run", "Layouts", "Layout", "Application", "Remove from profile", "No application yet" and its message, "Add Application", "Placed", "Limited by the app", "No window", "Not running", "%lld of %lld windows placed", the four counted outcomes and "Profile applied: %lld of %lld". Titles, subtitles, reasons and layout names come from the modules: the components take them as final text or as keys. A module that needs one of these keys does not declare it again (the build refuses duplicates).

## A constraint to know

Use `@ViewState`, not `@State` (see [architecture.md](architecture.md)). It is a typealias to `SwiftUI.State`. `@Entry`, `@Animatable` and `#Preview` are unavailable for the same reason: environment keys and `animatableData` are written by hand.

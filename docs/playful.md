# Playful widgets

Five tiles of the Island with their own colours and one object each. They are **off by default**: MONO Control ▸ Island ▸ Widgets lists them, with a switch.

| Widget | Reads | Works when | Click |
| --- | --- | --- | --- |
| Year (`year`) | The Mac's calendar: day of the year over its length, rounded down, today included | `NSCalendarDayChanged` | none |
| Clock (`clock`) | The time. Asleep from 23:00 to 7:00 | One sleeping task from minute to minute, only while visible | none |
| Flip Calendar (`flipCalendar`) | The date | `NSCalendarDayChanged` | The leaf falls again |
| Now or Never (`coin`) | Nothing: `Bool.random()` | Never on its own | A toss |
| Look Away (`lookAway`) | Seconds since the last input, once per interval | One sleeping task, once the user has started it | Start, stop, 20/30/45 min |

## Rules

- **Off by default.** `IslandWidget.isOffByDefault`. The widget shows only when its identifier is in `island.optedInWidgets`, a set apart from `island.disabledWidgets`, so nobody's stored choice changes. A refusal always wins. One function decides: `IslandWidgetRegistry.isShown`.
- **No loop.** Every movement answers an event and ends. The ring of Look Away is one linear Core Animation, handed over once.
- **No text is animated.** Digits that fall and words that turn are outlines (`PlayfulLettering`, `CutPaperNumeral`): scaled text would fill the system's glyph cache.
- **No clip and no layer in space.** The number of the calendar is cut in two once, and the falling leaf is a path seen in perspective.
- **Reduce Motion**: the final state at once. The ring stays full and the seconds count.
- **Colours** are in `PlayfulPalette`, with contrast tests: 4.5:1 for text, 3:1 for figures.

## Differences with the design

- The coral of Year is `F74A30` instead of `FF5238`: the paper figures had 2.8:1 on it.
- The coin shows "?" until it is tossed: a face would be an answer nobody drew.
- Look Away has a closed eye for "off", and a start button. The design shows only the break.
- The tiles are 98 points tall and wide rather than square: words sit beside the object.

## Look Away

At the end of an interval nothing is shown if there was no input for two minutes, or if the alarm is more than thirty seconds late (the Mac slept). A new interval then starts. Input is read at that instant only, so somebody who came back a minute before the alarm is reminded early, and somebody reading without touching anything for two minutes is taken for absent. `CGEventSource.secondsSinceLastEventType` is public and needs no permission.

The reminder is not remembered: it is off again after MONO, the Island or the widget stops.

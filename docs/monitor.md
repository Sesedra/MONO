# Monitor

Processor, memory, network, storage and battery in a floating panel, with a detail per metric, and up to three figures in the menu bar. Target `MonoMonitor`; depends on `MonoCore`, `MonoDesignSystem` and `MonoMetrics`.

## When something is read

Monitor has no sampler. `MonitorService` holds leases on the one `MetricsService` of the application (D29, D30):

| What is on screen | Lease | Pace |
| --- | --- | --- |
| Nothing | none: no timer, no observer, no history | – |
| The panel, open or pinned | the metrics chosen for the panel, plus the one whose detail is open | 1, 2 (default) or 5 s |
| Figures in the menu bar | those figures; given back while the displays sleep | 5 (default), 10 or 30 s |
| The Island, open | one per widget, held by the widget and not by Monitor | 2 s |

The service reads each metric at the pace of its most demanding consumer. Storage is never read more often than every 30 s. The battery is not sampled: IOKit notifies. `suspend()` gives the leases back, `resume()` takes them again, `stop()` and the module's scope both release everything.

## What each figure is

| Metric | Source | Limits |
| --- | --- | --- |
| Processor | `host_processor_info` ticks, overall and per logical core | Which cores are performance or efficiency cores is not said: no public API maps them |
| Memory | `host_statistics64`: application, wired and compressed | macOS notifies pressure *changes*. Until one arrives the panel claims no level |
| Network | 64-bit interface counters (`NET_RT_IFLIST2`) | Physical interfaces only are added up; a tunnel is listed and marked as already counted. Names and the interface in use come from SystemConfiguration. No SSID (it needs the location permission) |
| Storage | `getfsstat`, local volumes the Finder shows | Purgeable space is not counted as free, so the Finder may announce more |
| Battery | `IOPSCopyPowerSourcesInfo` | Time is macOS's own estimate, or "working it out" |

Temperature, fans and power are absent on purpose (D31). A figure that cannot be read is a dash with a sentence, never zero.

`PowerReading` lives in `MonoMetrics`. The Island's battery widget still has its own reader (`MonoIsland/Power.swift`), older; moving it to the shared one would remove the duplicate.

## Structure

- `MonitorSettings`: preferences (`monitor.*`), no figure.
- `MonitorReader` turns the service's properties into `MonitorReading` and `MonitorDetail`, localised values with their wording for VoiceOver. The panel, the menu bar and the Island draw these values, so they agree. Each call reads one metric's properties, so a sample redraws one tile.
- `MonitorPanelModel`: detail, keyboard cursor, pin. `freeze()` keeps what was shown for the length of the exit fade, after the leases are gone.
- `MonitorService`: surfaces, keyboard focus, leases. `MonitorModule`: actions and shortcut. `MonitorHandle`: what the app shell sees.
- `MonitorIslandWidgets.swift` (MonoApp): four widgets fed by the same service. They work with Monitor off; with it on, a click opens the detail.

## Behaviour

- ⌃⌥M shows or hides the panel. Actions: `monitor.toggle`, `monitor.cpu`, `monitor.memory`, `monitor.network`, `monitor.storage`. All take the keyboard, so no `mono://` URL runs them unattended.
- Arrows and Tab move over the tiles, Return opens one, Escape goes back and then closes; Delete or ⌘[ goes back.
- A click elsewhere closes the panel. Pinned, it stays without the keyboard and can be dragged by its background.
- On a Mac without a battery the tile is absent and storage takes the row.
- Red appears for critical memory pressure, a battery at 10 % or less off the charger, and a startup volume 95 % full, always with a glyph and words.
- Nothing animates but the entrance and exit of the panel.

## Differences from the design

- "Tell me when the processor stays busy" is not built: it needs a reading every few seconds with nothing on screen, against the rule above. It is undecided.
- "Monitor is off" has no panel: the module's actions do not exist while it is off, and Command offers "Turn On Monitor".
- The menu bar figures are a status item of their own. macOS decides its first place; ⌘-drag moves it.

## Only a person can validate

The panel over other applications and in full-screen Spaces, the exit fade, dragging the pinned panel, the menu bar item in both appearances and on a full menu bar, VoiceOver, a charger plugged in while the panel is open, sleep and wake.

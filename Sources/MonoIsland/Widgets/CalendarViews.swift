// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoDesignSystem
import SwiftUI

// Views of the Calendar widget, built from the design system's components.
// Minute-level text lives in `TimelineView(.everyMinute)`, which only ticks
// while the view is on screen: the widget itself never wakes up to move a
// countdown.

extension CalendarAccent {
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }
}

// MARK: - Compact

/// The time; or, when an event starts within fifteen minutes, how soon.
struct CalendarCompactView: View {
    let widget: CalendarWidget
    let context: IslandWidgetContext
    @Environment(\.monoTheme) private var theme

    var body: some View {
        let next = widget.next
        TimelineView(.everyMinute) { timeline in
            if let next, next.phase == .imminent,
               let short = CalendarCountdown.make(for: next, now: timeline.date).shortText() {
                HStack(spacing: IslandCompactStyle.glyphSpacing) {
                    // The event's own colour, as a dot: never a fill, never text.
                    Circle()
                        .fill(next.event.accent?.color ?? theme.textSecondary)
                        .frame(width: 6, height: 6)
                    Text(verbatim: short)
                        .font(IslandCompactStyle.valueFont)
                        .monoTextColor(.primary)
                        .lineLimit(1)
                        .fixedSize()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    Text("Next event") + Text(verbatim: ": \(CalendarEventText.title(next.event)), "
                        + CalendarCountdown.make(for: next, now: timeline.date).text())
                )
            } else {
                Text(timeline.date, format: .dateTime.hour().minute())
                    .font(IslandCompactStyle.valueFont)
                    .monoTextColor(.primary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }
}

// MARK: - Expanded

/// The next event: its title, its time, and how near it is on a line that
/// covers the four hours before it. The end of the line has the colour of the
/// event's own calendar.
struct CalendarExpandedView: View {
    let widget: CalendarWidget
    let context: IslandWidgetContext

    var body: some View {
        if let next = widget.next {
            let accent = next.event.accent?.color ?? MonoPalette.snow
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: CalendarEventText.title(next.event))
                    .monoText(.title2)
                    .lineLimit(1)
                    .truncationMode(.tail)
                TimelineView(.everyMinute) { timeline in
                    VStack(alignment: .leading, spacing: 0) {
                        CalendarApproachLine(
                            fraction: CalendarApproachLine.fraction(start: next.event.start, now: timeline.date),
                            accent: accent
                        )
                        .frame(maxHeight: .infinity)
                        CalendarWhenLine(next: next, now: timeline.date)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            // Combined, without a label of its own: an explicit label would
            // replace the title and the time instead of preceding them
            // (QA-U5). "Next event" is the hint.
            .accessibilityElement(children: .combine)
            .accessibilityHint(Text("Next event"))
        }
    }
}

/// Now, moving towards the event.
struct CalendarApproachLine: View {
    /// 0: four hours away or more. 1: it has started.
    let fraction: Double
    let accent: Color

    static let window: TimeInterval = 4 * 3600

    static func fraction(start: Date, now: Date) -> Double {
        min(max(1 - start.timeIntervalSince(now) / window, 0), 1)
    }

    var body: some View {
        Canvas { context, size in
            let y = size.height / 2
            let start: CGFloat = 5
            let end = size.width - 5
            let now = start + (end - start) * fraction
            context.stroke(
                Path { $0.move(to: CGPoint(x: now, y: y)); $0.addLine(to: CGPoint(x: end, y: y)) },
                with: .color(MonoPalette.silver.opacity(0.7)),
                style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.5, 5])
            )
            if now > start {
                context.stroke(
                    Path { $0.move(to: CGPoint(x: start, y: y)); $0.addLine(to: CGPoint(x: now, y: y)) },
                    with: .color(accent), style: StrokeStyle(lineWidth: 4, lineCap: .round)
                )
            }
            func dot(_ x: CGFloat, _ radius: CGFloat, _ color: Color) {
                context.fill(
                    Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)),
                    with: .color(color)
                )
            }
            dot(end, 5, accent)
            dot(now, 5, .white)
        }
        .accessibilityHidden(true)
    }
}

/// When the event is: its time, and a pill that says how soon while it is
/// today. The pill takes the caution tone only when the event is about to
/// start: colour is for what needs attention.
private struct CalendarWhenLine: View {
    let next: CalendarNextEvent
    let now: Date

    var body: some View {
        let countdown = CalendarCountdown.make(for: next, now: now)
        switch countdown {
        case .now, .inMinutes, .inHours:
            let pill = MonoStatusPill(
                verbatim: countdown.text(),
                tone: next.phase == .imminent ? .caution : .neutral,
                symbol: next.phase == .ongoing ? "circle.fill" : "clock"
            )
            // The start time when there is room for both; otherwise the
            // countdown alone, which is what matters (a half tile, a longer
            // language).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: MonoSpacing.tight) {
                    Text(verbatim: CalendarFormat.time(next.event.start))
                        .monoText(.metricMicro, .secondary)
                        .lineLimit(1)
                        .fixedSize()
                    pill.fixedSize()
                }
                pill.fixedSize()
                pill
            }
        case .tomorrow, .allDay, .tomorrowAllDay:
            Text(verbatim: CalendarFormat.sentenceCased(countdown.text()))
                .monoText(.metricMicro, .secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(height: 20)
        }
    }
}

enum CalendarEventText {
    static func title(_ event: CalendarEventSummary) -> String {
        event.title.isEmpty ? String(localized: "Untitled event") : event.title
    }
}

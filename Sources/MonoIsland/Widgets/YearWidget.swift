// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoCore
import MonoDesignSystem
import Observation
import SwiftUI

/// Where a day stands in its year. Pure: the calendar is a parameter.
struct YearProgress: Equatable, Sendable {
    var year: Int
    /// 1 on the first day.
    var day: Int
    var dayCount: Int

    init(year: Int, day: Int, dayCount: Int) {
        self.year = year
        self.day = day
        self.dayCount = max(dayCount, 1)
    }

    /// Leap years, and calendars whose years are not 365 days long, come from
    /// the calendar itself.
    init(date: Date, calendar: Calendar) {
        let year = calendar.component(.year, from: date)
        guard let interval = calendar.dateInterval(of: .year, for: date) else {
            self.init(year: year, day: 1, dayCount: 365)
            return
        }
        let today = calendar.startOfDay(for: date)
        // Days, not seconds: a year with a change of clock is not a multiple of 86,400.
        let gone = calendar.dateComponents([.day], from: calendar.startOfDay(for: interval.start), to: today).day ?? 0
        let count = calendar.dateComponents([.day], from: interval.start, to: interval.end).day ?? 365
        self.init(year: year, day: gone + 1, dayCount: count)
    }

    /// Today counts: the last day of the year is 1.
    var share: Double { min(max(Double(day) / Double(dayCount), 0), 1) }
    /// Rounded down: 100 is said on the last day and not before.
    var percent: Int { min(max(day * 100 / dayCount, 0), 100) }
    var daysLeft: Int { max(dayCount - day, 0) }

    var caption: LocalizedStringKey {
        switch daysLeft {
        case 0: "Last day of the year"
        case 1: "1 day to go"
        default: "\(daysLeft) days to go"
        }
    }
}

/// The share of the year that is gone, in figures cut out of paper.
@MainActor
@Observable
public final class YearWidget: IslandWidget {
    public let id = IslandWidgetID.year
    public let title = "Year"
    public let symbolName = "scissors"
    public let priority = 9
    public let drawsOwnTile = true
    public let isOffByDefault = true

    private(set) var progress: YearProgress

    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let calendar: @MainActor () -> Calendar
    @ObservationIgnored private let days: DayChangeObserver

    /// - Parameter calendar: read again at each update, so that a change of
    ///   calendar or time zone in the system settings is followed.
    public convenience init(
        now: @escaping @MainActor () -> Date = { .now },
        calendar: @escaping @MainActor () -> Calendar = { .current }
    ) {
        self.init(now: now, calendar: calendar, days: DayChangeObserver())
    }

    init(now: @escaping @MainActor () -> Date, calendar: @escaping @MainActor () -> Calendar, days: DayChangeObserver) {
        self.now = now
        self.calendar = calendar
        self.days = days
        progress = YearProgress(date: now(), calendar: calendar())
    }

    var isObserving: Bool { days.isObserving }

    public var availability: IslandWidgetAvailability { .available }
    public func expandedHeight(for density: IslandDensity) -> CGFloat { IslandExpressiveTile.height(for: density) }
    public func makeCompactView(context: IslandWidgetContext) -> AnyView { AnyView(EmptyView()) }
    public func makeExpandedView(context: IslandWidgetContext) -> AnyView {
        AnyView(YearTileView(widget: self, density: context.density))
    }

    public func start() {
        refresh()
        days.start { [weak self] in self?.refresh() }
    }

    public func stop() { days.stop() }

    private func refresh() {
        let new = YearProgress(date: now(), calendar: calendar())
        if new != progress { progress = new }
    }
}

private struct YearTileView: View {
    let widget: YearWidget
    let density: IslandDensity

    var body: some View {
        let progress = widget.progress
        PlayfulTile(PlayfulPalette.coralCanvas, radius: IslandExpressiveTile.radius) {
            VStack(spacing: density == .compact ? MonoSpacing.tight : MonoSpacing.sm) {
                HStack(alignment: .top, spacing: MonoSpacing.sm) {
                    CutPaperFigure(
                        "\(progress.percent)%", paper: PlayfulPalette.paper, shade: PlayfulPalette.coralShade
                    )
                    VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                        if density != .compact {
                            Text(verbatim: String(progress.year)).playfulTitle(14, PlayfulPalette.ink)
                        }
                        Text(progress.caption)
                            .playfulCaption(PlayfulPalette.ink)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(width: 58, alignment: .leading)
                }
                CutPaperBlocks(value: progress.share, lit: PlayfulPalette.paper, track: PlayfulPalette.coralShade)
                    .frame(height: density == .compact ? 9 : 12)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Year"))
        .accessibilityValue(Text("\(progress.percent) percent of \(String(progress.year)) is gone") + Text(verbatim: ", ") + Text(progress.caption))
    }
}

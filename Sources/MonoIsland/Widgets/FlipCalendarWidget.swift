// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoCore
import MonoDesignSystem
import Observation
import SwiftUI

/// Today's date on two leaves. The upper one falls once, at the first opening
/// of the day, and again when it is clicked.
@MainActor
@Observable
public final class FlipCalendarWidget: IslandWidget {
    struct Leaf: Equatable, Sendable {
        var date: Date
        /// Of the month.
        var day: Int
        /// The day before: what falls away.
        var previousDay: Int
    }

    public let id = IslandWidgetID.flipCalendar
    public let title = "Flip Calendar"
    public let symbolName = "calendar"
    public let priority = 7
    public let drawsOwnTile = true
    public let isOffByDefault = true

    private(set) var leaf: Leaf
    /// Grows at each fall: what the drawing follows.
    private(set) var falls = 0

    /// The start of the last day whose leaf fell. In memory only.
    @ObservationIgnored private var fallenDay: Date?
    @ObservationIgnored private var isVisible = false
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let calendar: @MainActor () -> Calendar
    @ObservationIgnored private let days: DayChangeObserver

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
        leaf = Self.leaf(at: now(), calendar: calendar())
    }

    static func leaf(at date: Date, calendar: Calendar) -> Leaf {
        let today = calendar.startOfDay(for: date)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        return Leaf(
            date: today, day: calendar.component(.day, from: today), previousDay: calendar.component(.day, from: yesterday)
        )
    }

    var isObserving: Bool { days.isObserving }

    public var availability: IslandWidgetAvailability { .available }
    public func expandedHeight(for density: IslandDensity) -> CGFloat { IslandExpressiveTile.height(for: density) }
    public func makeExpandedView(context: IslandWidgetContext) -> AnyView {
        AnyView(FlipCalendarTileView(widget: self, density: context.density))
    }

    public func start() {
        isStarted = true
        refresh()
        days.start { [weak self] in
            guard let self else { return }
            self.refresh()
            // Midnight in front of the user: it falls now.
            if self.isVisible, self.takeFirstFall() { self.falls += 1 }
        }
    }

    public func stop() {
        isStarted = false
        isVisible = false
        days.stop()
    }

    public func setVisible(_ visible: Bool) {
        isVisible = visible && isStarted
        if isVisible { refresh() }
    }

    /// True once a day: the drawing that asks makes the leaf fall.
    func takeFirstFall() -> Bool {
        guard fallenDay != leaf.date else { return false }
        fallenDay = leaf.date
        return true
    }

    /// For fun.
    public func flip() { falls += 1 }

    private func refresh() {
        let new = Self.leaf(at: now(), calendar: calendar())
        if new != leaf { leaf = new }
    }
}

private struct FlipCalendarTileView: View {
    let widget: FlipCalendarWidget
    let density: IslandDensity

    // In a tree of its own: a leaf that falls does not update the Island.
    var body: some View { MonoLeaf { tile } }

    @ViewBuilder
    private var tile: some View {
        let leaf = widget.leaf
        Button { widget.flip() } label: {
            PlayfulTile(PlayfulPalette.sun, radius: IslandExpressiveTile.radius) {
                HStack(spacing: MonoSpacing.md) {
                    FlipLeaves(widget: widget, day: leaf.day, previousDay: leaf.previousDay)
                        .aspectRatio(FlipLeaves.box.width / FlipLeaves.box.height, contentMode: .fit)
                    VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                        Text(leaf.date, format: .dateTime.weekday(.abbreviated))
                            .playfulTitle(density == .compact ? 14 : 17, PlayfulPalette.ink)
                        Text(leaf.date, format: .dateTime.month(.abbreviated))
                            .playfulTitle(11, PlayfulPalette.ink)
                    }
                    .textCase(.uppercase)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .buttonStyle(PlayfulPressStyle(radius: IslandExpressiveTile.radius))
        .accessibilityLabel(Text("Flip Calendar"))
        .accessibilityValue(Text(leaf.date, format: .dateTime.weekday(.wide).day().month(.wide).year()))
        .accessibilityHint(Text("Flips the leaf"))
    }
}

struct FlipLeaves: View {
    @Environment(\.monoReduceMotion) private var reduceMotion
    /// 0: the old day stands; 1: the leaf is down.
    @ViewState private var fall: Double = 1
    let widget: FlipCalendarWidget
    let day: Int
    let previousDay: Int

    /// The two leaves with their pegs, in the design's points.
    nonisolated static let box = CGSize(width: 138, height: 113)

    var body: some View {
        FallingLeaf(fall: fall, new: Digits(day), old: Digits(previousDay))
            .onAppear { if widget.takeFirstFall() { drop() } }
            .onChange(of: widget.falls) { _, _ in drop() }
            .accessibilityHidden(true)
    }

    private func drop() {
        guard !reduceMotion else { fall = 1; return }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { fall = 0 }
        // On the next turn, once the leaf is up again.
        Task { @MainActor in
            withAnimation(.spring(response: 0.62, dampingFraction: 0.72)) { fall = 1 }
        }
    }

    /// The two halves of a number, cut once: no mask while the leaf turns.
    @MainActor
    struct Digits {
        let upper: Path
        let lower: Path

        private static var cache: [Int: Digits] = [:]

        init(_ day: Int) {
            if let known = Self.cache[day] { self = known; return }
            let outline = PlayfulLettering.outline(String(day), width: .compressed)
            let bounds = outline.boundingRect
            // 84 points tall, as in the design, centred on the fold.
            let scale = bounds.height > 0 ? min(84 / bounds.height, 104 / bounds.width) : 1
            let placed = outline.applying(
                CGAffineTransform(translationX: 69, y: 56.5).scaledBy(x: scale, y: scale)
                    .translatedBy(x: -bounds.midX, y: -bounds.midY)
            )
            upper = placed.intersection(Path(CGRect(x: 0, y: 0, width: 138, height: 56)))
            lower = placed.intersection(Path(CGRect(x: 0, y: 57, width: 138, height: 56)))
            // At most the 31 days of a month.
            Self.cache[day] = self
        }
    }
}

struct FallingLeaf: View, Animatable {
    var fall: Double
    let new: FlipLeaves.Digits
    let old: FlipLeaves.Digits

    nonisolated var animatableData: Double {
        get { fall }
        set { fall = newValue }
    }

    var body: some View {
        // Past 180° the spring bounces back up: a leaf does not go through.
        let angle = 180 - abs(180 - fall * 180)
        ZStack {
            half(new.upper, isUpper: true)
            half(fall < 0.98 ? old.lower : new.lower, isUpper: false)
            if angle < 90 {
                half(old.upper, isUpper: true, angle: angle)
            } else if angle < 179.5 {
                half(new.lower, isUpper: false, angle: 180 - angle, shade: (180 - angle) / 90)
            }
            Pegs().fill(PlayfulPalette.coral.color)
        }
        // This view is evaluated at each step of the fall already.
        .transaction { $0.animation = nil }
    }

    /// - Parameter angle: how far the leaf stands out of the wall, 0 to 90.
    private func half(_ digits: Path, isUpper: Bool, angle: Double = 0, shade: Double = 0) -> some View {
        let box = CGRect(origin: .zero, size: FlipLeaves.box)
        let leaf = PlayfulVector(Self.tilted(isUpper ? Self.upperLeaf : Self.lowerLeaf, by: angle), box: box)
        return ZStack {
            leaf.fill(isUpper ? PlayfulPalette.ink.color : PlayfulPalette.paper.color)
            if shade > 0 { leaf.fill(PlayfulPalette.paperShade.color.opacity(min(shade, 1))) }
            PlayfulVector(Self.tilted(digits, by: angle), box: box)
                .fill(isUpper ? PlayfulPalette.sun.color : PlayfulPalette.ink.color)
        }
    }

    private static let upperLeaf = UnevenRoundedRectangle(topLeadingRadius: 14, topTrailingRadius: 14, style: .continuous)
        .path(in: CGRect(x: 7, y: 0, width: 124, height: 56))
    private static let lowerLeaf = UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14, style: .continuous)
        .path(in: CGRect(x: 7, y: 57, width: 124, height: 56))

    /// A half seen in perspective, turned around the fold towards the eye.
    /// Its points are moved, rather than a layer in space: a leaf is a
    /// handful of them, and what is drawn stays flat.
    static func tilted(_ path: Path, by degrees: Double) -> Path {
        guard degrees > 0 else { return path }
        let centre = CGPoint(x: FlipLeaves.box.width / 2, y: FlipLeaves.box.height / 2)
        let radians = min(degrees, 90) * .pi / 180
        /// From the eye to the wall, in the design's points.
        let distance: CGFloat = 330
        func seen(_ point: CGPoint) -> CGPoint {
            let fromFold = point.y - centre.y
            let scale = distance / (distance - abs(fromFold) * sin(radians))
            return CGPoint(
                x: centre.x + (point.x - centre.x) * scale, y: centre.y + fromFold * cos(radians) * scale
            )
        }
        var result = Path()
        path.forEach { element in
            switch element {
            case .move(let to): result.move(to: seen(to))
            case .line(let to): result.addLine(to: seen(to))
            case .quadCurve(let to, let control): result.addQuadCurve(to: seen(to), control: seen(control))
            case .curve(let to, let first, let second):
                result.addCurve(to: seen(to), control1: seen(first), control2: seen(second))
            case .closeSubpath: result.closeSubpath()
            }
        }
        return result
    }

    private struct Pegs: Shape {
        func path(in rect: CGRect) -> Path {
            let scale = rect.height / FlipLeaves.box.height
            let side = 12 * scale
            return Path { path in
                for x in [rect.minX, rect.maxX - side] {
                    path.addRoundedRect(
                        in: CGRect(x: x, y: rect.midY - side / 2, width: side, height: side),
                        cornerSize: CGSize(width: 4 * scale, height: 4 * scale)
                    )
                }
            }
        }
    }
}

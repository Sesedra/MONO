// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoCore
import MonoDesignSystem
import Observation
import SwiftUI

/// A wall clock reading, to the minute. The angles only ever grow, so that a
/// hand never turns backwards at noon or midnight.
struct ClockReading: Equatable, Sendable {
    /// Minutes of local time since the reference date.
    let minute: Int

    init(minute: Int) { self.minute = minute }

    init(date: Date, timeZone: TimeZone) {
        let local = date.timeIntervalSinceReferenceDate + Double(timeZone.secondsFromGMT(for: date))
        minute = Int((local / 60).rounded(.down))
    }

    var hour: Int { ((minute / 60) % 24 + 24) % 24 }
    /// Asleep from 23:00 to 7:00.
    var isAsleep: Bool { hour >= 23 || hour < 7 }
    /// Clockwise from twelve o'clock.
    var minuteHand: Angle { .degrees(Double(minute) * 6) }
    var hourHand: Angle { .degrees(Double(minute) * 0.5) }
}

/// A clock with arms and a face. It is read once a minute, on the minute, and
/// only while somebody can see it.
@MainActor
@Observable
public final class ClockWidget: IslandWidget {
    public let id = IslandWidgetID.clock
    public let title = "Clock"
    public let symbolName = "clock.fill"
    public let priority = 8
    public let drawsOwnTile = true
    public let isOffByDefault = true

    private(set) var date: Date
    private(set) var reading: ClockReading

    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let timeZone: @MainActor () -> TimeZone
    @ObservationIgnored private let sleep: @Sendable (TimeInterval) async throws -> Void
    @ObservationIgnored private var hand: Task<Void, Never>?
    @ObservationIgnored private var isStarted = false

    public init(
        now: @escaping @MainActor () -> Date = { .now },
        timeZone: @escaping @MainActor () -> TimeZone = { .current },
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.now = now
        self.timeZone = timeZone
        self.sleep = sleep
        let date = now()
        self.date = date
        reading = ClockReading(date: date, timeZone: timeZone())
    }

    var isTicking: Bool { hand != nil }

    public var availability: IslandWidgetAvailability { .available }
    public func expandedHeight(for density: IslandDensity) -> CGFloat { IslandExpressiveTile.height(for: density) }
    public func makeExpandedView(context: IslandWidgetContext) -> AnyView {
        AnyView(ClockTileView(widget: self, density: context.density))
    }

    public func start() { isStarted = true }

    public func stop() {
        isStarted = false
        rest()
    }

    public func setVisible(_ visible: Bool) {
        guard visible, isStarted else { return rest() }
        refresh()
        guard hand == nil else { return }
        hand = Task { [weak self, sleep] in
            while let wait = self?.secondsToNextMinute() {
                do { try await sleep(wait) } catch { return }
                guard !Task.isCancelled else { return }
                self?.refresh()
            }
        }
    }

    private func rest() {
        hand?.cancel()
        hand = nil
    }

    /// A few hundredths late rather than early: an early tick would show the
    /// minute that is ending and wait again.
    private func secondsToNextMinute() -> TimeInterval {
        let seconds = now().timeIntervalSinceReferenceDate
        return 60 - (seconds - (seconds / 60).rounded(.down) * 60) + 0.03
    }

    private func refresh() {
        let date = now()
        let new = ClockReading(date: date, timeZone: timeZone())
        guard new != reading else { return }
        self.date = date
        reading = new
    }
}

private struct ClockTileView: View {
    let widget: ClockWidget
    let density: IslandDensity

    var body: some View {
        let isAsleep = widget.reading.isAsleep
        let text = isAsleep ? PlayfulPalette.paper : PlayfulPalette.ink
        PlayfulTile(isAsleep ? PlayfulPalette.nightSky : PlayfulPalette.daySky, radius: IslandExpressiveTile.radius) {
            HStack(spacing: MonoSpacing.snug) {
                // In a tree of its own: a minute that passes and a blink do
                // not update the Island.
                MonoLeaf { ClockFace(reading: widget.reading) }
                    .aspectRatio(1, contentMode: .fit)
                    // The dial comes closer to the edge than words do.
                    .padding(.vertical, -MonoSpacing.xs)
                    .padding(.leading, -MonoSpacing.xs)
                VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                    Text(widget.date, format: .dateTime.hour().minute())
                        .playfulTitle(density == .compact ? 14 : 17, text)
                    Text(isAsleep ? "Fast asleep" : "Wide awake")
                        .playfulCaption(text)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Clock"))
        .accessibilityValue(Text(widget.date, format: .dateTime.hour().minute()))
    }
}

/// The dial, in the coordinates of the design: 140 points across.
private struct ClockFace: View {
    @Environment(\.monoReduceMotion) private var reduceMotion
    /// What the arms show. It follows `reading`, with a spring from one
    /// minute to the next and at once otherwise.
    @ViewState private var shown: ClockReading?
    @ViewState private var blinks = 0
    let reading: ClockReading

    var body: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width, proxy.size.height) / 140
            let shown = shown ?? reading
            let isAsleep = reading.isAsleep
            let line = isAsleep ? PlayfulPalette.paper : PlayfulPalette.ink
            ZStack {
                Circle().fill(isAsleep ? PlayfulPalette.nightDial.color : PlayfulPalette.paper.color)
                Dots().fill(line.color)
                // The long arm: minutes. The short, thick one: hours.
                arm(length: 55, width: 5, hand: 12, line: line, scale: scale).rotationEffect(shown.minuteHand)
                arm(length: 45, width: 9, hand: 16, line: line, scale: scale).rotationEffect(shown.hourHand)
                Self.head.fill(PlayfulPalette.coral.color).frame(width: 54.14 * scale, height: 54 * scale)
                if isAsleep { asleep(scale: scale) } else { awake(scale: scale, looking: shown.minuteHand) }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .onAppear { blinks += 1 }
        .onChange(of: reading) { old, new in
            // From where it was, and not from the new place.
            if shown == nil { shown = old }
            blinks += 1
            if new.minute - old.minute == 1, !reduceMotion {
                withAnimation(MonoMotion.event.spring) { shown = new }
            } else {
                shown = new
            }
        }
        .accessibilityHidden(true)
    }

    private static let head = PlayfulVector(
        svg: "M 27.07 0 C 45.07 0 55.07 11 54.07 28 C 53.07 45 43.07 54 27.07 54 C 11.07 54 1.07 45 0.07 28 C -0.93 11 9.07 0 27.07 0 Z",
        box: CGRect(x: 0, y: 0, width: 54.14, height: 54)
    )
    private static let smile = PlayfulVector(svg: "M 0 0 C 6.67 6.67 13.33 6.67 20 0", box: CGRect(x: 0, y: 0, width: 20, height: 5))
    private static let lids = PlayfulVector(
        svg: "M 0 0 C 4 3.33 8 3.33 12 0 M 22 0 C 26 3.33 30 3.33 34 0", box: CGRect(x: 0, y: 0, width: 34, height: 2.5)
    )

    private func arm(length: CGFloat, width: CGFloat, hand: CGFloat, line: PlayfulColor, scale: CGFloat) -> some View {
        ZStack {
            Capsule().fill(line.color)
                .frame(width: width * scale, height: length * scale)
                .offset(y: -length / 2 * scale)
            Circle().fill(PlayfulPalette.white.color)
                .overlay { Circle().stroke(PlayfulPalette.ink.color, lineWidth: 2.5 * scale) }
                .frame(width: hand * scale, height: hand * scale)
                .offset(y: -length * scale)
        }
    }

    /// The eyes follow the minute hand.
    private func awake(scale: CGFloat, looking direction: Angle) -> some View {
        ZStack {
            HStack(spacing: 6 * scale) {
                ForEach(0..<2, id: \.self) { _ in
                    ZStack {
                        Circle().fill(PlayfulPalette.white.color)
                        Circle().fill(PlayfulPalette.ink.color)
                            .frame(width: 8 * scale, height: 8 * scale)
                            .offset(y: -3.4 * scale)
                            .rotationEffect(direction)
                    }
                    .frame(width: 16 * scale, height: 16 * scale)
                }
            }
            .modifier(PlayfulBlink(trigger: blinks))
            .offset(y: -5 * scale)
            Self.smile
                .stroke(PlayfulPalette.ink.color, style: StrokeStyle(lineWidth: 3 * scale, lineCap: .round))
                .frame(width: 20 * scale, height: 5 * scale)
                .offset(y: 13.5 * scale)
        }
    }

    private func asleep(scale: CGFloat) -> some View {
        ZStack {
            Self.lids
                .stroke(PlayfulPalette.ink.color, style: StrokeStyle(lineWidth: 3 * scale, lineCap: .round))
                .frame(width: 34 * scale, height: 2.5 * scale)
                .offset(y: -0.7 * scale)
            Ellipse().fill(PlayfulPalette.ink.color)
                .frame(width: 8 * scale, height: 10 * scale)
                .offset(y: 12 * scale)
            Text(verbatim: "z").font(.system(size: 17 * scale, weight: .black, design: .rounded))
                .offset(x: 33 * scale, y: -34 * scale)
            Text(verbatim: "z").font(.system(size: 12 * scale, weight: .black, design: .rounded))
                .offset(x: 43 * scale, y: -45 * scale)
        }
        .foregroundStyle(PlayfulPalette.paper.color)
    }

    /// Twelve marks, the four large ones at 12, 3, 6 and 9.
    private struct Dots: Shape {
        func path(in rect: CGRect) -> Path {
            let scale = min(rect.width, rect.height) / 140
            return Path { path in
                for index in 0..<12 {
                    let radius = (index.isMultiple(of: 3) ? 3.6 : 1.8) * scale
                    let angle = Double(index) * .pi / 6
                    path.addEllipse(in: CGRect(
                        x: rect.midX + sin(angle) * 60 * scale - radius, y: rect.midY - cos(angle) * 60 * scale - radius,
                        width: radius * 2, height: radius * 2
                    ))
                }
            }
        }
    }
}

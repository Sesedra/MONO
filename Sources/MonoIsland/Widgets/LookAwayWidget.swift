// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import MonoCore
import MonoDesignSystem
import Observation
import SwiftUI

/// Every twenty minutes, look at something far away for twenty seconds. Off
/// until the user starts it. One sleeping task, and nothing between two breaks.
@MainActor
@Observable
public final class LookAwayWidget: IslandWidget {
    public enum Phase: Equatable, Sendable {
        case off
        case watching(next: Date)
        case resting(end: Date)
    }

    public let id = IslandWidgetID.lookAway
    public let title = "Look Away"
    public let symbolName = "eye"
    public let priority = 5
    public let drawsOwnTile = true
    public let isOffByDefault = true

    public static let choices = [20, 30, 45]
    /// How long the eyes rest.
    public nonisolated static let rest: TimeInterval = 20
    /// Without a key, a click or a movement for this long, the user is
    /// elsewhere: their eyes rest already.
    static let idleLimit: TimeInterval = 120
    /// The alarm is later than this: the Mac slept, and so did the screen.
    static let sleepSlack: TimeInterval = 30

    public private(set) var phase = Phase.off
    public private(set) var minutes = 20
    /// Grows as each rest ends: the eye blinks.
    public private(set) var rests = 0

    @ObservationIgnored private let present: @MainActor (ActivityRequest) -> Void
    @ObservationIgnored private let idleTime: @MainActor () -> TimeInterval
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let sleep: @Sendable (TimeInterval) async throws -> Void
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var isStarted = false

    /// - Parameter idleTime: seconds since the last key, click or movement.
    public init(
        present: @escaping @MainActor (ActivityRequest) -> Void = { _ in },
        idleTime: @escaping @MainActor () -> TimeInterval = LookAwayWidget.secondsSinceInput,
        now: @escaping @MainActor () -> Date = { .now },
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.present = present
        self.idleTime = idleTime
        self.now = now
        self.sleep = sleep
    }

    /// A public CoreGraphics counter. It needs no permission and does not say
    /// what was typed.
    public static func secondsSinceInput() -> TimeInterval {
        // `kCGAnyInputEventType` is `~0` in the C headers.
        guard let anyInput = CGEventType(rawValue: ~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
    }

    public var isOn: Bool { phase != .off }
    var hasPendingTask: Bool { watch != nil }
    var restEnd: Date? { if case .resting(let end) = phase { end } else { nil } }

    // MARK: Contract

    public var availability: IslandWidgetAvailability { .available }
    /// The ring is beside the Island for the twenty seconds it lasts.
    public var compactPresence: IslandCompactPresence { restEnd == nil ? .none : .prominent }
    public func expandedHeight(for density: IslandDensity) -> CGFloat { IslandExpressiveTile.height(for: density) }
    public func makeCompactView(context: IslandWidgetContext) -> AnyView { AnyView(LookAwayCompactView(widget: self)) }
    public func makeExpandedView(context: IslandWidgetContext) -> AnyView {
        AnyView(LookAwayTileView(widget: self, density: context.density))
    }

    public func start() { isStarted = true }

    /// The Island stops, or the widget is switched off: so does the reminder.
    public func stop() {
        isStarted = false
        turnOff()
    }

    // MARK: Behaviour

    public func toggle() { isOn ? turnOff() : turnOn() }

    /// The next interval of the list. A reminder under way starts over.
    public func chooseNextInterval() {
        let index = Self.choices.firstIndex(of: minutes) ?? 0
        minutes = Self.choices[(index + 1) % Self.choices.count]
        if isOn { turnOn() }
    }

    private func turnOff() {
        watch?.cancel()
        watch = nil
        phase = .off
    }

    private func turnOn() {
        guard isStarted else { return }
        watch?.cancel()
        // Set here, so that the tile answers in the same turn.
        let interval = TimeInterval(minutes * 60)
        var due = now().addingTimeInterval(interval)
        phase = .watching(next: due)
        watch = Task { [weak self, sleep] in
            while true {
                do { try await sleep(interval) } catch { return }
                guard !Task.isCancelled, let isResting = self?.alarm(due: due) else { return }
                if isResting {
                    do { try await sleep(Self.rest) } catch { return }
                    guard !Task.isCancelled else { return }
                    self?.rests += 1
                }
                guard let next = self?.rearm(after: interval) else { return }
                due = next
            }
        }
    }

    private func rearm(after interval: TimeInterval) -> Date {
        let next = now().addingTimeInterval(interval)
        phase = .watching(next: next)
        return next
    }

    /// Whether this is a moment to look away.
    private func alarm(due: Date) -> Bool {
        let date = now()
        guard date.timeIntervalSince(due) < Self.sleepSlack, idleTime() < Self.idleLimit else { return false }
        phase = .resting(end: date.addingTimeInterval(Self.rest))
        present(ActivityRequest(
            source: .island, kind: .timer, priority: .high, symbolName: "eye",
            title: "Look away", value: "\(Int(Self.rest)) s", tone: .positive, coalescingKey: "timer.lookAway"
        ))
        return true
    }
}

/// Kept current by the system's text, not by MONO.
private struct LookAwayCountdown: View {
    let end: Date

    var body: some View {
        Group {
            if end > .now {
                Text(timerInterval: Date.now...end, countsDown: true, showsHours: false)
            } else {
                Text(verbatim: "0:00")
            }
        }
        .monospacedDigit()
        .lineLimit(1)
    }
}

private struct LookAwayCompactView: View {
    let widget: LookAwayWidget

    var body: some View {
        if let end = widget.restEnd {
            HStack(spacing: IslandCompactStyle.glyphSpacing) {
                MonoCountdownRing(end: end, total: LookAwayWidget.rest, lineWidth: 2.5, color: PlayfulPalette.leaf)
                    .frame(width: 13, height: 13)
                LookAwayCountdown(end: end).font(IslandCompactStyle.valueFont)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("Look Away"))
        }
    }
}

private struct LookAwayTileView: View {
    let widget: LookAwayWidget
    let density: IslandDensity

    var body: some View {
        PlayfulTile(PlayfulPalette.forest, radius: IslandExpressiveTile.radius) {
            HStack(spacing: MonoSpacing.tight) {
                VStack(alignment: .leading, spacing: 0) {
                    title
                    Spacer(minLength: MonoSpacing.xxs)
                    HStack(spacing: MonoSpacing.tight) {
                        power
                        caption
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                LookAwayEye(isOpen: widget.isOn, restEnd: widget.restEnd, blinks: widget.rests)
                    .aspectRatio(LookAwayEye.box.width / LookAwayEye.box.height, contentMode: .fit)
                    .frame(maxWidth: density == .comfortable ? 92 : 78)
                    .padding(.trailing, -MonoSpacing.xs)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Look Away"))
        .accessibilityValue(Text(widget.isOn ? "On" : "Off"))
    }

    private var title: some View {
        Text("Look away")
            .playfulTitle(density == .compact ? 12 : 17, PlayfulPalette.paper, lines: density == .compact ? 1 : 2)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHidden(true)
    }

    private var power: some View {
        Button { widget.toggle() } label: {
            MonoIcon(widget.isOn ? "stop.fill" : "play.fill", scale: .micro)
                .foregroundStyle(PlayfulPalette.ink.color)
                .frame(width: 24, height: 24)
                .background(PlayfulPalette.leaf.color, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .monoSpringy()
        .help(widget.isOn ? "Stop the reminder" : "Start the reminder")
        .accessibilityLabel(widget.isOn ? "Stop the reminder" : "Start the reminder")
    }

    @ViewBuilder
    private var caption: some View {
        if let end = widget.restEnd {
            LookAwayCountdown(end: end).font(MonoFont.headline).foregroundStyle(PlayfulPalette.leafText.color)
        } else {
            Button { widget.chooseNextInterval() } label: {
                Text("Every \(widget.minutes) min")
                    .playfulCaption(PlayfulPalette.paper)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Changes the interval")
            .accessibilityHint(Text("Changes the interval"))
        }
    }
}

/// The eye of the design: a landscape in the iris, a ring that empties.
private struct LookAwayEye: View {
    @Environment(\.monoReduceMotion) private var reduceMotion
    let isOpen: Bool
    let restEnd: Date?
    let blinks: Int

    static let box = CGSize(width: 196, height: 139)

    var body: some View {
        GeometryReader { proxy in
            let scale = proxy.size.width / Self.box.width
            ZStack {
                Self.rays.stroke(PlayfulPalette.leaf.color, style: StrokeStyle(lineWidth: 5 * scale, lineCap: .round))
                    .frame(width: 156 * scale, height: 40 * scale)
                    .offset(x: -6 * scale, y: -48 * scale)
                    .opacity(restEnd == nil ? 0 : 1)
                    .scaleEffect(restEnd == nil && !reduceMotion ? 0.8 : 1)
                Self.lid.stroke(PlayfulPalette.paper.color, style: StrokeStyle(lineWidth: 6 * scale, lineCap: .round))
                    .frame(width: 176 * scale, height: 76 * scale)
                    .offset(y: 38 * scale)
                    .opacity(isOpen ? 0 : 1)
                eye(scale: scale)
                    .modifier(PlayfulBlink(trigger: blinks))
                    .scaleEffect(x: 1, y: isOpen || reduceMotion ? 1 : 0.05)
                    .opacity(isOpen ? 1 : 0)
                    .offset(y: 16.5 * scale)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .monoAnimation(.event, value: isOpen)
        .monoAnimation(.event, value: restEnd)
        .accessibilityHidden(true)
    }

    private static let rays = PlayfulVector(
        svg: "M 12 40 L 0 26 M 40 22 L 32 6 M 76 14 L 75 0 M 112 16 L 118 1 M 144 32 L 156 19",
        box: CGRect(x: 0, y: 0, width: 156, height: 40)
    )
    private static let white = PlayfulVector(
        svg: "M 0 53 C 65.33 -17.67 130.67 -17.67 196 53 C 130.67 123.67 65.33 123.67 0 53 Z",
        box: CGRect(x: 0, y: 0, width: 196, height: 106)
    )
    /// A closed eye: the lower lid, and four lashes.
    private static let lid = PlayfulVector(
        svg: "M 0 0 C 58 62 118 62 176 0 M 30 26 L 18 44 M 68 43 L 63 64 M 108 43 L 113 64 M 146 26 L 158 44",
        box: CGRect(x: 0, y: 0, width: 176, height: 76)
    )
    private static let hills = PlayfulVector(
        svg: "M 0 9.53 C 10.2 -2.47 21.3 -3.14 33.3 7.53 C 49.3 16.86 65.7 17.53 82.5 9.53 C 80.66 19.12 75.54 27.78 68.01 34 C 60.48 40.22 51.02 43.63 41.25 43.63 C 31.48 43.63 22.02 40.22 14.49 34 C 6.96 27.78 1.84 19.12 0 9.53 Z",
        box: CGRect(x: 0, y: 0, width: 82.5, height: 43.63)
    )
    private static let ground = PlayfulVector(
        svg: "M 0 8.3 C 21 -2.77 44.67 -2.77 71 8.3 C 67.21 14.29 61.97 19.22 55.76 22.64 C 49.56 26.06 42.59 27.86 35.5 27.86 C 28.41 27.86 21.44 26.06 15.24 22.64 C 9.03 19.22 3.79 14.29 0 8.3 Z",
        box: CGRect(x: 0, y: 0, width: 71, height: 27.86)
    )

    /// Offsets are from the centre of the iris, where the design has 240, 86.
    private func eye(scale: CGFloat) -> some View {
        ZStack {
            Self.white.fill(PlayfulPalette.paper.color)
            Circle().fill(PlayfulPalette.daySky.color).frame(width: 84 * scale, height: 84 * scale)
            Circle().fill(PlayfulPalette.sun.color).frame(width: 18 * scale, height: 18 * scale)
                .offset(x: 17 * scale, y: -14 * scale)
            Self.hills.fill(PlayfulPalette.leaf.color).frame(width: 82.5 * scale, height: 43.63 * scale)
                .offset(y: 20.3 * scale)
            Self.ground.fill(PlayfulPalette.forest.color).frame(width: 71 * scale, height: 27.86 * scale)
                .offset(y: 28.2 * scale)
            Circle().stroke(PlayfulPalette.ink.color, lineWidth: 6 * scale).frame(width: 84 * scale, height: 84 * scale)
            Circle().fill(PlayfulPalette.paper.color).frame(width: 14 * scale, height: 14 * scale)
                .offset(x: -18 * scale, y: -20 * scale)
            if let restEnd {
                MonoCountdownRing(
                    end: restEnd, total: LookAwayWidget.rest, lineWidth: max(2, 5 * scale), color: PlayfulPalette.coral
                )
                .frame(width: 106 * scale, height: 106 * scale)
            }
        }
        .frame(width: 196 * scale, height: 106 * scale)
    }
}

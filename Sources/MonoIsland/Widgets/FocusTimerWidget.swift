// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import Observation
import SwiftUI

/// A focus timer. One sleeping task until the end; the countdown on screen is
/// the system's own text and one Core Animation layer, so a running timer
/// costs nothing between its start and its end.
@MainActor
@Observable
public final class FocusTimerWidget: IslandWidget {
    public enum Phase: Equatable, Sendable {
        case ready
        case running(end: Date)
        case paused(remaining: TimeInterval)
        case finished
    }

    public let id = IslandWidgetID.focusTimer
    public let title = "Focus Timer"
    public let symbolName = "timer"
    public let priority = 60

    public static let choices = [5, 15, 25, 45]

    public private(set) var phase = Phase.ready
    public private(set) var minutes = 25
    /// Grows by one at each completed session: what the celebration follows.
    public private(set) var completed = 0

    @ObservationIgnored private let arbiter: ActivityArbiter?
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let sleep: @Sendable (TimeInterval) async throws -> Void
    @ObservationIgnored private let ring: @MainActor () -> Void
    @ObservationIgnored private var alarm: Task<Void, Never>?
    @ObservationIgnored private var isStarted = false

    public init(
        arbiter: ActivityArbiter? = nil,
        now: @escaping @MainActor () -> Date = { .now },
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        ring: @escaping @MainActor () -> Void = { NSSound(named: "Glass")?.play() }
    ) {
        self.ring = ring
        self.arbiter = arbiter
        self.now = now
        self.sleep = sleep
    }

    public var hue: MonoHue? { .focus }
    public var total: TimeInterval { TimeInterval(minutes * 60) }
    public var hasPendingAlarm: Bool { alarm != nil }

    public var isRunning: Bool {
        if case .running = phase { true } else { false }
    }

    /// Seconds left at this instant.
    public var remaining: TimeInterval {
        switch phase {
        case .ready: total
        case .running(let end): max(0, end.timeIntervalSince(now()))
        case .paused(let remaining): remaining
        case .finished: 0
        }
    }

    // MARK: Contract

    public var availability: IslandWidgetAvailability { .available }
    public var compactPresence: IslandCompactPresence { isRunning ? .prominent : .none }
    public func expandedHeight(for density: IslandDensity) -> CGFloat { IslandExpressiveTile.height(for: density) }
    public func makeCompactView(context: IslandWidgetContext) -> AnyView { AnyView(FocusTimerCompactView(widget: self)) }
    public func makeExpandedView(context: IslandWidgetContext) -> AnyView {
        AnyView(FocusTimerTileView(widget: self, context: context))
    }

    public func start() { isStarted = true }

    /// The Island stops, or the widget is switched off: so does the timer.
    public func stop() {
        isStarted = false
        reset()
    }

    // MARK: Behaviour

    public func toggle() {
        switch phase {
        case .ready, .finished: run(for: total)
        case .paused(let remaining): run(for: remaining)
        case .running:
            let left = remaining
            alarm?.cancel()
            alarm = nil
            phase = .paused(remaining: left)
        }
    }

    public func reset() {
        alarm?.cancel()
        alarm = nil
        phase = .ready
    }

    /// The next duration of the list. Only while no session is under way.
    public func chooseNextDuration() {
        guard phase == .ready || phase == .finished else { return }
        let index = Self.choices.firstIndex(of: minutes) ?? 0
        minutes = Self.choices[(index + 1) % Self.choices.count]
        phase = .ready
    }

    private func run(for seconds: TimeInterval) {
        guard isStarted, seconds > 0 else { return }
        alarm?.cancel()
        phase = .running(end: now().addingTimeInterval(seconds))
        alarm = Task { [weak self, sleep] in
            do { try await sleep(seconds) } catch { return }
            guard !Task.isCancelled else { return }
            self?.finish()
        }
    }

    private func finish() {
        guard isRunning else { return }
        alarm = nil
        phase = .finished
        completed += 1
        let answer = arbiter?.submit(ActivityRequest(
            source: .island, kind: .timer, priority: .high, symbolName: "timer",
            title: "Time for a break", value: "\(minutes) min", tone: .positive, coalescingKey: "timer.focus"
        ))
        // No Island to say it (menu bar only): one sound. Silent mode is silent.
        if answer == .dropped(.noPresenter) { ring() }
    }
}

private struct FocusTimerCompactView: View {
    let widget: FocusTimerWidget

    var body: some View {
        HStack(spacing: IslandCompactStyle.glyphSpacing) {
            MonoIcon("timer", scale: .small).foregroundStyle(MonoHue.focus.accent)
            FocusTimerFigure(widget: widget).font(IslandCompactStyle.valueFont)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Focus Timer"))
    }
}

/// Kept current by the system's text, not by MONO.
private struct FocusTimerFigure: View {
    let widget: FocusTimerWidget

    var body: some View {
        Group {
            if case .running(let end) = widget.phase, end > .now {
                Text(timerInterval: Date.now...end, countsDown: true, showsHours: false)
            } else {
                Text(verbatim: NowPlayingFormat.time(widget.remaining.rounded(.up)))
            }
        }
        .monospacedDigit()
        .lineLimit(1)
    }
}

private struct FocusTimerTileView: View {
    let widget: FocusTimerWidget
    let context: IslandWidgetContext

    var body: some View {
        let hue = MonoHue.focus
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: MonoSpacing.tight) {
                FocusTimerFigure(widget: widget).monoHero(.medium).fixedSize()
                Spacer(minLength: 0)
                if widget.phase != .ready, widget.phase != .finished {
                    ExpressiveRoundButton(symbol: "arrow.uturn.backward", label: "Reset the timer", hue: hue, isProminent: false) {
                        widget.reset()
                    }
                }
                ExpressiveRoundButton(
                    symbol: widget.isRunning ? "pause.fill" : "play.fill",
                    label: widget.isRunning ? "Pause the timer" : "Start the timer", hue: hue, isProminent: true
                ) { widget.toggle() }
            }
            Spacer(minLength: MonoSpacing.xxs)
            MonoCountdownBars(remaining: widget.remaining, total: widget.total, isRunning: widget.isRunning, hue: hue)
                .frame(height: context.density == .compact ? 9 : 16)
            Spacer(minLength: MonoSpacing.xxs)
            Button { widget.chooseNextDuration() } label: {
                Text(caption).monoTextStyle(.captionEmphasised).foregroundStyle(hue.label).lineLimit(1)
            }
            .buttonStyle(.plain)
            // Not `disabled`: the sentence stays as readable as before.
            .allowsHitTesting(widget.phase == .ready || widget.phase == .finished)
            .accessibilityHint(Text("Changes the duration"))
        }
        .overlay { MonoBurst(trigger: widget.completed, colors: [hue.accent, MonoHue.creative.accent, MonoHue.cpu.accent, .white]) }
        .accessibilityElement(children: .contain)
    }

    private var caption: LocalizedStringKey {
        switch widget.phase {
        case .ready: "\(widget.minutes) min of focus"
        case .running: "Focusing"
        case .paused: "Paused"
        case .finished: "Well done. Take a break"
        }
    }
}

/// A round control on an expressive tile.
struct ExpressiveRoundButton: View {
    let symbol: String
    let label: LocalizedStringKey
    let hue: MonoHue
    let isProminent: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            MonoIcon(symbol, scale: .small)
                .foregroundStyle(isProminent ? MonoPalette.void : hue.accent)
                .frame(width: 28, height: 28)
                .background(isProminent ? hue.accent : hue.track, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .monoSpringy()
        .help(label)
        .accessibilityLabel(label)
    }
}

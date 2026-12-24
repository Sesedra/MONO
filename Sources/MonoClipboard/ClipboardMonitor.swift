// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import CoreGraphics
import Foundation

/// A timer the monitor can cancel.
@MainActor
public protocol ClipboardScheduledTimer: AnyObject {
    func cancel()
}

/// Where the module's timers come from. The shipping implementation uses
/// dispatch timers on the main queue; tests use a scheduler they fire by hand.
@MainActor
public protocol ClipboardScheduling: AnyObject {
    func schedule(
        every interval: TimeInterval,
        leeway: TimeInterval,
        repeats: Bool,
        handler: @escaping @MainActor () -> Void
    ) -> any ClipboardScheduledTimer
}

@MainActor
public final class DispatchClipboardScheduler: ClipboardScheduling {
    private final class Timer: ClipboardScheduledTimer {
        private var source: DispatchSourceTimer?

        init(source: DispatchSourceTimer) { self.source = source }

        func cancel() {
            source?.cancel()
            source = nil
        }
    }

    public init() {}

    public func schedule(
        every interval: TimeInterval,
        leeway: TimeInterval,
        repeats: Bool,
        handler: @escaping @MainActor () -> Void
    ) -> any ClipboardScheduledTimer {
        let source = DispatchSource.makeTimerSource(queue: .main)
        let leeway = DispatchTimeInterval.milliseconds(Int(leeway * 1000))
        if repeats {
            source.schedule(deadline: .now() + interval, repeating: interval, leeway: leeway)
        } else {
            source.schedule(deadline: .now() + interval, leeway: leeway)
        }
        source.setEventHandler {
            // The source targets the main queue, so the handler runs on the main thread.
            MainActor.assumeIsolated { handler() }
        }
        source.resume()
        return Timer(source: source)
    }
}

/// How often the pasteboard's change count is read.
public struct ClipboardCadence: Equatable, Sendable {
    /// While the user is at the keyboard or pointer.
    public var activeInterval: TimeInterval = 0.5
    public var activeLeeway: TimeInterval = 0.1
    /// After `idleThreshold` seconds without any input event.
    public var idleInterval: TimeInterval = 3.0
    public var idleLeeway: TimeInterval = 1.0
    public var idleThreshold: TimeInterval = 60

    public init() {}

    func interval(idleFor seconds: TimeInterval) -> (interval: TimeInterval, leeway: TimeInterval) {
        seconds >= idleThreshold ? (idleInterval, idleLeeway) : (activeInterval, activeLeeway)
    }
}

/// Watches `NSPasteboard.changeCount`.
///
/// macOS has no notification for pasteboard changes, so this is MONO's one
/// justified poll. It reads a single integer per tick, slows down when the
/// user is away, lets the system coalesce its wake-ups (leeway), and holds no
/// timer at all while stopped. See docs/clipboard.md for the reasoning.
@MainActor
public final class ClipboardMonitor {
    private let pasteboard: any PasteboardAccessing
    private let scheduler: any ClipboardScheduling
    private let secondsSinceUserInput: @MainActor () -> TimeInterval
    public let cadence: ClipboardCadence

    private var timer: (any ClipboardScheduledTimer)?
    /// The change count last seen. A different value on a tick is a new copy.
    public private(set) var lastChangeCount: Int
    /// Interval of the live timer, `nil` while stopped.
    public private(set) var currentInterval: TimeInterval?
    /// Number of ticks since creation, for tests and diagnostics.
    public private(set) var tickCount = 0
    public var onChange: (@MainActor () -> Void)?

    public init(
        pasteboard: any PasteboardAccessing,
        scheduler: any ClipboardScheduling,
        cadence: ClipboardCadence = ClipboardCadence(),
        secondsSinceUserInput: @escaping @MainActor () -> TimeInterval
    ) {
        self.pasteboard = pasteboard
        self.scheduler = scheduler
        self.cadence = cadence
        self.secondsSinceUserInput = secondsSinceUserInput
        lastChangeCount = pasteboard.changeCount
    }

    public var isRunning: Bool { timer != nil }

    /// Starts watching. With `adoptCurrentContent`, whatever is on the
    /// pasteboard now is treated as already seen: it was copied before the
    /// user asked MONO to record, so it is not MONO's to keep.
    public func start(adoptCurrentContent: Bool) {
        guard timer == nil else { return }
        if adoptCurrentContent { lastChangeCount = pasteboard.changeCount }
        arm(cadence.interval(idleFor: secondsSinceUserInput()))
    }

    public func stop() {
        timer?.cancel()
        timer = nil
        currentInterval = nil
    }

    /// MONO wrote to the pasteboard itself; that change is not a copy.
    public func adopt(changeCount: Int) {
        lastChangeCount = changeCount
    }

    private func arm(_ choice: (interval: TimeInterval, leeway: TimeInterval)) {
        timer?.cancel()
        currentInterval = choice.interval
        timer = scheduler.schedule(every: choice.interval, leeway: choice.leeway, repeats: true) { [weak self] in
            self?.tick()
        }
    }

    private func tick() {
        guard timer != nil else { return }
        tickCount += 1
        let count = pasteboard.changeCount
        if count != lastChangeCount {
            lastChangeCount = count
            onChange?()
        }
        guard timer != nil else { return } // `onChange` may have stopped the monitor.
        let choice = cadence.interval(idleFor: secondsSinceUserInput())
        if choice.interval != currentInterval { arm(choice) }
    }
}

public enum ClipboardSystemProbe {
    /// Seconds since the last keyboard or pointer event in this login
    /// session. A public CoreGraphics counter; it needs no permission and
    /// says nothing about what was typed.
    @MainActor
    public static func secondsSinceUserInput() -> TimeInterval {
        // `kCGAnyInputEventType` is `~0` in the C headers.
        guard let anyInput = CGEventType(rawValue: ~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
    }

    /// The frontmost application. A heuristic for "who copied": correct when
    /// the copy came from the app the user is in, wrong for background writers.
    @MainActor
    public static func frontmostApp() -> ClipboardSourceApp? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return ClipboardSourceApp(bundleID: app.bundleIdentifier, name: app.localizedName)
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

// Time for the Now Playing and Calendar widgets, behind a protocol so tests
// drive it by hand. Shared by both widgets, hence the name of this file.

/// A handle on scheduled work. Cancelling twice, or after it ran, is harmless.
@MainActor
public final class WidgetScheduledWork {
    private var onCancel: (@MainActor () -> Void)?

    public init(onCancel: @escaping @MainActor () -> Void) {
        self.onCancel = onCancel
    }

    public var isCancelled: Bool { onCancel == nil }

    public func cancel() {
        let action = onCancel
        onCancel = nil
        action?()
    }
}

@MainActor
public protocol WidgetScheduling: AnyObject {
    var now: Date { get }
    /// Runs `action` once, at `date` (immediately if it is past).
    func scheduleOnce(at date: Date, _ action: @escaping @MainActor () -> Void) -> WidgetScheduledWork
    /// Runs `action` every `interval` seconds until cancelled. Only for work
    /// that is on screen: callers cancel it when their view goes away.
    func scheduleRepeating(every interval: TimeInterval, _ action: @escaping @MainActor () -> Void) -> WidgetScheduledWork
}

/// The real scheduler: one sleeping task per piece of work, no run-loop timer.
///
/// `Task.sleep` counts on the continuous clock, which keeps running while the
/// Mac sleeps, so work that came due during sleep runs right after wake.
@MainActor
public final class TaskWidgetScheduler: WidgetScheduling {
    public init() {}

    public var now: Date { Date() }

    public func scheduleOnce(at date: Date, _ action: @escaping @MainActor () -> Void) -> WidgetScheduledWork {
        let delay = max(0, date.timeIntervalSinceNow)
        let task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            action()
        }
        return WidgetScheduledWork { task.cancel() }
    }

    public func scheduleRepeating(
        every interval: TimeInterval, _ action: @escaping @MainActor () -> Void
    ) -> WidgetScheduledWork {
        let task = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(max(0.25, interval)))
                guard !Task.isCancelled else { return }
                action()
            }
        }
        return WidgetScheduledWork { task.cancel() }
    }
}

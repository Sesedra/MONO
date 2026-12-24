// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Observation

/// How much an activity matters. Higher values pre-empt lower ones.
public struct ActivityPriority: RawRepresentable, Comparable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// Nice to know (a copy was captured).
    public static let low = ActivityPriority(rawValue: 0)
    /// The default (track changed, charger connected).
    public static let normal = ActivityPriority(rawValue: 10)
    /// Time-bound (an event starts in five minutes).
    public static let high = ActivityPriority(rawValue: 20)
    /// Must be seen even in silent mode (battery critically low).
    public static let critical = ActivityPriority(rawValue: 30)

    public static func < (lhs: ActivityPriority, rhs: ActivityPriority) -> Bool { lhs.rawValue < rhs.rawValue }
}

public struct ActivityKind: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let power = ActivityKind(rawValue: "power")
    public static let clipboard = ActivityKind(rawValue: "clipboard")
    public static let media = ActivityKind(rawValue: "media")
    public static let calendar = ActivityKind(rawValue: "calendar")
    /// Reserved for Shelf.
    public static let transfer = ActivityKind(rawValue: "transfer")
    /// Reserved for a future timer.
    public static let timer = ActivityKind(rawValue: "timer")
    public static let system = ActivityKind(rawValue: "system")
}

public enum ActivityTone: String, Sendable {
    case neutral, positive, warning, critical
}

/// A short-lived thing a module wants shown (on the Island today).
/// Presentation data only: a symbol, a few words, an optional value.
public struct ActivityRequest: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var source: ModuleID?
    public var kind: ActivityKind
    public var priority: ActivityPriority
    /// SF Symbol name.
    public var symbolName: String
    /// Short label. A localisation key unless `isTitleVerbatim`.
    public var title: String
    public var isTitleVerbatim: Bool
    /// Trailing value, shown as is ("61%", "2 items").
    public var value: String?
    public var tone: ActivityTone
    /// `nil` lets the presenter use the user's preferred duration.
    public var duration: Duration?
    /// A newer request with the same key replaces an older one instead of
    /// queueing behind it (successive copies, successive track changes).
    public var coalescingKey: String?

    public init(
        source: ModuleID?,
        kind: ActivityKind,
        priority: ActivityPriority = .normal,
        symbolName: String,
        title: String,
        isTitleVerbatim: Bool = false,
        value: String? = nil,
        tone: ActivityTone = .neutral,
        duration: Duration? = nil,
        coalescingKey: String? = nil
    ) {
        id = UUID()
        self.source = source
        self.kind = kind
        self.priority = priority
        self.symbolName = symbolName
        self.title = title
        self.isTitleVerbatim = isTitleVerbatim
        self.value = value
        self.tone = tone
        self.duration = duration
        self.coalescingKey = coalescingKey
    }
}

public enum ActivityDropReason: Equatable, Sendable {
    /// Silent mode is on and the request is not critical.
    case silenced
    /// Nothing can show activities right now (Island off or in menu-bar-only mode).
    case noPresenter
    /// The queue is full of requests that matter at least as much.
    case queueFull
}

public enum ActivityDisposition: Equatable, Sendable {
    /// Shown now. `preempted` is the request it interrupted, if any.
    case presented(preempted: UUID?)
    case queued(position: Int)
    /// Replaced the request on screen that had the same coalescing key.
    case replacedCurrent
    case replacedQueued
    case dropped(ActivityDropReason)
}

/// Decides which activity is shown when several modules ask at once.
///
/// Rules:
/// - One activity at a time.
/// - A higher priority interrupts the one on screen. The interrupted one is
///   discarded: activities are transient and would be stale later.
/// - Equal or lower priority waits, highest first, then oldest first.
/// - Same coalescing key: the newer replaces the older in place.
/// - The queue is bounded; when full, the least important newest loses.
/// - Silent mode drops everything below `.critical`.
/// - With no presenter attached, nothing is kept: no backlog to flood the
///   Island with when it comes back.
///
/// The arbiter has no clock. The presenter shows `current`, and calls
/// `finishCurrent` when its time is up.
@MainActor
@Observable
public final class ActivityArbiter {
    public private(set) var current: ActivityRequest?
    public private(set) var pending: [ActivityRequest] = []
    public var maximumPending = 3

    public var isSilenced = false {
        didSet {
            guard isSilenced, !oldValue else { return }
            pending.removeAll { $0.priority < .critical }
            if let current, current.priority < .critical { finishCurrent(current.id) }
        }
    }

    @ObservationIgnored private var presenterCount = 0

    public init() {}

    public var hasPresenter: Bool { presenterCount > 0 }

    /// A presenter (the Island) announces it can show activities.
    public func attachPresenter() { presenterCount += 1 }

    public func detachPresenter() {
        presenterCount = max(0, presenterCount - 1)
        if presenterCount == 0 { reset() }
    }

    @discardableResult
    public func submit(_ request: ActivityRequest) -> ActivityDisposition {
        guard hasPresenter else { return .dropped(.noPresenter) }
        if isSilenced, request.priority < .critical { return .dropped(.silenced) }

        if let key = request.coalescingKey {
            if let current, current.coalescingKey == key {
                self.current = request
                return .replacedCurrent
            }
            if let index = pending.firstIndex(where: { $0.coalescingKey == key }) {
                if let current, request.priority > current.priority {
                    // The newer request outranks what is on screen: it does
                    // not wait in the place of the one it replaces.
                    pending.remove(at: index)
                    self.current = request
                    return .presented(preempted: current.id)
                }
                pending[index] = request
                sortPending()
                return .replacedQueued
            }
        }

        guard let current else {
            self.current = request
            return .presented(preempted: nil)
        }

        if request.priority > current.priority {
            self.current = request
            return .presented(preempted: current.id)
        }

        pending.append(request)
        sortPending()
        if pending.count > maximumPending {
            // Sorted by priority then age: the last one is the least important newest.
            let dropped = pending.removeLast()
            if dropped.id == request.id { return .dropped(.queueFull) }
        }
        return .queued(position: (pending.firstIndex { $0.id == request.id } ?? 0) + 1)
    }

    /// The presenter is done with `id`. Ignored if `id` is no longer current
    /// (it was replaced or pre-empted meanwhile), so a late timer is harmless.
    public func finishCurrent(_ id: UUID) {
        guard current?.id == id else { return }
        current = pending.isEmpty ? nil : pending.removeFirst()
    }

    /// Withdraws a request, on screen or waiting.
    public func cancel(_ id: UUID) {
        pending.removeAll { $0.id == id }
        finishCurrent(id)
    }

    /// Withdraws everything a module submitted. Called when the module stops.
    public func cancelAll(from source: ModuleID) {
        pending.removeAll { $0.source == source }
        if let current, current.source == source { finishCurrent(current.id) }
    }

    public func reset() {
        pending.removeAll()
        current = nil
    }

    private func sortPending() {
        // Stable: equal priorities keep submission order.
        pending = pending.enumerated()
            .sorted { $0.element.priority != $1.element.priority ? $0.element.priority > $1.element.priority : $0.offset < $1.offset }
            .map(\.element)
    }
}

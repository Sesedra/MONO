// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// A fact one module announces to whoever cares. Events are values: they
/// carry identifiers and small summaries, never live objects or user content
/// that the receiver could not have obtained through its own permissions.
public protocol ModuleEvent: Sendable {}

/// Handle for one subscription. Cancelling is idempotent.
@MainActor
public final class EventSubscription {
    private var onCancel: (@MainActor () -> Void)?

    init(onCancel: @escaping @MainActor () -> Void) {
        self.onCancel = onCancel
    }

    public var isActive: Bool { onCancel != nil }

    public func cancel() {
        onCancel?()
        onCancel = nil
    }
}

/// Typed publish/subscribe between modules.
///
/// Modules never import each other; they talk through event types declared
/// in MonoCore. Delivery is synchronous on the main actor, in subscription
/// order. An event published while another is being delivered is queued and
/// delivered after it, so handlers always observe a consistent order.
/// The bus owns no timer and no thread: with nothing published it does nothing.
@MainActor
public final class ModuleEventBus {
    private struct Handler {
        let token: UInt64
        let owner: ModuleID?
        let invoke: @MainActor (any ModuleEvent) -> Void
    }

    private var handlers: [ObjectIdentifier: [Handler]] = [:]
    private var nextToken: UInt64 = 1
    private var isDelivering = false
    private var backlog: [any ModuleEvent] = []

    public init() {}

    /// Number of live subscriptions, for diagnostics and tests.
    public var subscriptionCount: Int { handlers.values.reduce(0) { $0 + $1.count } }

    public func subscriptionCount(ownedBy owner: ModuleID) -> Int {
        handlers.values.reduce(0) { $0 + $1.filter { $0.owner == owner }.count }
    }

    /// Subscribes to one event type. Keep the returned subscription, or pass
    /// a `scope` so the subscription ends when the module stops.
    @discardableResult
    public func subscribe<E: ModuleEvent>(
        _ type: E.Type,
        owner: ModuleID? = nil,
        scope: ModuleScope? = nil,
        handler: @escaping @MainActor (E) -> Void
    ) -> EventSubscription {
        let key = ObjectIdentifier(type)
        let token = nextToken
        nextToken += 1
        handlers[key, default: []].append(Handler(token: token, owner: owner) { event in
            if let typed = event as? E { handler(typed) }
        })
        let subscription = EventSubscription { [weak self] in
            self?.handlers[key]?.removeAll { $0.token == token }
        }
        scope?.onStop { subscription.cancel() }
        return subscription
    }

    public func publish<E: ModuleEvent>(_ event: E) {
        backlog.append(event)
        guard !isDelivering else { return }
        isDelivering = true
        defer { isDelivering = false }
        while !backlog.isEmpty {
            let next = backlog.removeFirst()
            // Copy: a handler may subscribe or cancel while we iterate.
            let current = handlers[ObjectIdentifier(type(of: next))] ?? []
            for handler in current {
                // Skip handlers cancelled earlier in this same delivery.
                guard handlers[ObjectIdentifier(type(of: next))]?.contains(where: { $0.token == handler.token }) == true
                else { continue }
                handler.invoke(next)
            }
        }
    }

    /// Ends every subscription registered with `owner`. The module manager
    /// calls this when a module stops.
    public func cancelAll(ownedBy owner: ModuleID) {
        for key in handlers.keys {
            handlers[key]?.removeAll { $0.owner == owner }
        }
    }
}

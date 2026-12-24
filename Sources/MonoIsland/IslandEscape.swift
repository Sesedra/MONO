// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation

// Escape and the Island (decision D21).
//
// The Island's panel can never be key, and a global *key* monitor needs a
// privacy permission, so the only way for Escape to reach the Island is a
// transient system-wide hot key, which takes the key from every application
// while it is registered. The Island therefore holds it for as little time
// as it can: only while the user is driving the Island
// (`IslandStateMachine.isKeyboardEngaged`), never because it is merely open.
//
// Two services make that possible, both injected so the rule is testable:
// `IslandEscapeKeyMonitoring` is the hot key; `IslandAttentionMonitoring`
// tells the Island when the user turned to something else, which is when the
// hot key is given back.

/// Lets the Island hear the Escape key while the user is driving it.
///
/// The app shell injects an implementation (a transient hot key, registered
/// on `activate` and unregistered on `deactivate`). The Island activates it
/// only while it is open **and** keyboard-engaged, so Escape is taken from
/// other apps only while a press is plausibly meant for the Island.
@MainActor
public protocol IslandEscapeKeyMonitoring: AnyObject {
    /// Start delivering Escape presses to `handler`. Called once per engagement.
    func activate(handler: @escaping @MainActor () -> Void)
    /// Stop. After this call Escape reaches the frontmost app again.
    func deactivate()
}

/// The default: Escape is not monitored. The Island still closes with its
/// shortcut, the pin control and the pointer.
@MainActor
public final class NoEscapeKeyMonitor: IslandEscapeKeyMonitoring {
    public init() {}
    public func activate(handler: @escaping @MainActor () -> Void) {}
    public func deactivate() {}
}

/// Tells the Island that the user turned to something that is not the
/// Island, while it holds Escape. Active exactly as long as the Escape
/// monitor is; nothing is observed the rest of the time.
@MainActor
public protocol IslandAttentionMonitoring: AnyObject {
    func activate(handler: @escaping @MainActor () -> Void)
    func deactivate()
}

/// The default: nothing is observed (unit tests, off-screen renders).
@MainActor
public final class NoAttentionMonitor: IslandAttentionMonitoring {
    public init() {}
    public func activate(handler: @escaping @MainActor () -> Void) {}
    public func deactivate() {}
}

/// The shipping monitor. Four signals, none of which needs a permission:
///
/// 1. A mouse button going down in **another application**
///    (`NSEvent.addGlobalMonitorForEvents`). AppKit's documentation
///    (`NSEvent.h`) restricts global monitors for *key* events to processes
///    trusted for Accessibility and puts no condition on mouse events; the
///    handler receives a copy and cannot alter the event. Only the fact that
///    a button went down is used: neither the position nor the target.
/// 2. A mouse button going down in one of MONO's own windows other than the
///    Island (a local monitor; the event is passed on untouched).
/// 3. Another application coming forward, or MONO itself
///    (`NSWorkspace.didActivateApplicationNotification`).
/// 4. Any MONO window becoming key (`NSWindow.didBecomeKeyNotification`).
///    The Island's panel can never be key, so that is always another surface.
///
/// What cannot be seen without a key monitor: the user typing in the
/// application that was already in front, without clicking. See
/// `docs/island.md` for that limit.
@MainActor
public final class SystemAttentionMonitor: IslandAttentionMonitoring {
    private var handler: (@MainActor () -> Void)?
    private var eventMonitors: [Any] = []
    private var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []

    public init() {}

    public var isActive: Bool { handler != nil }

    public func activate(handler: @escaping @MainActor () -> Void) {
        deactivate()
        self.handler = handler

        let buttons: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: buttons, handler: { [weak self] _ in
            // Delivered asynchronously by AppKit; hop rather than assume.
            Task { @MainActor [weak self] in self?.handler?() }
        }) {
            eventMonitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: buttons, handler: { [weak self] event in
            // Local monitors run inside `NSApplication.sendEvent`, on the main thread.
            MainActor.assumeIsolated {
                if !(event.window is IslandPanel) { self?.handler?() }
            }
            return event
        }) {
            eventMonitors.append(monitor)
        }

        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didActivateApplicationNotification)
        observe(.default, NSWindow.didBecomeKeyNotification)
    }

    public func deactivate() {
        for monitor in eventMonitors { NSEvent.removeMonitor(monitor) }
        eventMonitors.removeAll()
        for observer in observers { observer.center.removeObserver(observer.token) }
        observers.removeAll()
        handler = nil
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            // Posted on the main queue, as asked just above.
            MainActor.assumeIsolated { self?.handler?() }
        }
        observers.append((center, token))
    }
}

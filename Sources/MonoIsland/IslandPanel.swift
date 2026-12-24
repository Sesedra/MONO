// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoDesignSystem
import SwiftUI

/// The Island's window: borderless, above the menu bar, on every Space,
/// never key, never main, never activating MONO.
final class IslandPanel: MonoFloatingPanel {
    /// A mouse button went down in this window, at this point in screen
    /// coordinates. Called before the click is dispatched to the views. This
    /// is how the Island learns that the user is working with it; nothing
    /// outside its own window is observed for that.
    var onMouseDown: (@MainActor (CGPoint) -> Void)?

    init() {
        super.init(contentRect: .zero)
        // Above the menu bar (so it can sit over the notch area) and below
        // menus themselves (`.popUpMenu`), so an open menu always wins.
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        allowsKeyStatus = false
        // `ignoresMouseEvents` is deliberately left alone. Its default is
        // already `false`, and for a transparent borderless window that
        // default lets the window server pass clicks on fully transparent
        // pixels (the margin around the surface) to whatever is below.
        // Assigning the property, even to `false`, is widely reported to
        // switch that pass-through off for good. Not verifiable off screen:
        // see "Clicks outside the surface" in docs/island.md.
        isExcludedFromWindowsMenu = true
        // Screenshots and screen sharing should show the screen, not MONO's chrome
        // over the camera housing; keep the default sharing type so the Island
        // remains visible in recordings where the user expects their screen as-is.
        setAccessibilityElement(true)
        setAccessibilityRole(.popover)
        setAccessibilityLabel(String(localized: "MONO Island"))
    }

    /// Whether the panel may follow into full-screen Spaces.
    ///
    /// The Island must never rest over a full-screen app. In notch mode it
    /// cannot: the system keeps the housing strip black there. A floating
    /// Island becomes on-demand as soon as the menu bar is gone
    /// (`IslandLayout.placement`), and only then is it allowed into
    /// full-screen Spaces, for what the user summons and for activities.
    /// A floating Island that rests stays out of them, so if the hidden menu
    /// bar were ever not detected, the failure is "absent", not "in the way".
    func apply(_ placement: IslandPlacement) {
        var behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if IslandPanel.joinsFullScreenSpaces(placement) { behavior.insert(.fullScreenAuxiliary) }
        if collectionBehavior != behavior { collectionBehavior = behavior }
    }

    nonisolated static func joinsFullScreenSpaces(_ placement: IslandPlacement) -> Bool {
        placement.mode == .notch || placement.presence == .onDemand
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            onMouseDown?(convertPoint(toScreen: event.locationInWindow))
        default:
            break
        }
        super.sendEvent(event)
    }
}

/// Hosts the SwiftUI surface and reports pointer crossings and movement.
///
/// Tracking is done in AppKit with `.activeAlways`, so hover works although
/// the panel is never key and MONO is never the active app. Movement is
/// reported only inside the Island's own window: nothing is observed
/// elsewhere on screen.
final class IslandHostingView: NSHostingView<IslandRootView> {
    var onPointerChange: (@MainActor (Bool) -> Void)?
    /// Position in screen coordinates and the event's timestamp.
    var onPointerMove: (@MainActor (CGPoint, TimeInterval) -> Void)?
    /// A swipe or a wheel over the Island. True when it was used.
    var onScroll: (@MainActor (NSEvent) -> Bool)?
    private var trackingArea: NSTrackingArea?
    /// SwiftUI walks its whole tree at each move it is told about, about a
    /// millisecond with every widget shown, up to 120 times a second. A hover
    /// needs far less: it hears one move in every `moveInterval`, and always
    /// the last one.
    static let moveInterval: TimeInterval = 1.0 / 30
    private var lastMove: TimeInterval = 0
    private var pendingMove: Task<Void, Never>?
    private(set) var forwardedMoves = 0

    required init(rootView: IslandRootView) {
        super.init(rootView: rootView)
        // The controller owns the window frame; the hosting view must not resize it.
        sizingOptions = []
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onPointerChange?(true)
    }

    override func mouseExited(with event: NSEvent) {
        pendingMove?.cancel()
        pendingMove = nil
        super.mouseExited(with: event)
        onPointerChange?(false)
    }

    override func mouseMoved(with event: NSEvent) {
        forward(event)
        guard let onPointerMove, let window else { return }
        onPointerMove(window.convertPoint(toScreen: event.locationInWindow), event.timestamp)
    }

    private func forward(_ event: NSEvent) {
        pendingMove?.cancel()
        pendingMove = nil
        let wait = lastMove + Self.moveInterval - event.timestamp
        guard wait > 0, wait <= Self.moveInterval else {
            lastMove = event.timestamp
            forwardedMoves += 1
            super.mouseMoved(with: event)
            return
        }
        // Events are delivered on the main thread and handled there again.
        nonisolated(unsafe) let event = event
        pendingMove = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self else { return }
            self.pendingMove = nil
            self.lastMove = event.timestamp + wait
            self.forwardedMoves += 1
            self.superMouseMoved(event)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        if onScroll?(event) != true { super.scrollWheel(with: event) }
    }

    private func superMouseMoved(_ event: NSEvent) { super.mouseMoved(with: event) }

    // A click must reach the Island even though its window is not key.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

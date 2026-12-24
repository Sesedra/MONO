// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Observation
import SwiftUI

// How a keyboard panel arrives and leaves, for the AppKit controller that
// owns its window. The entrance is the content's (`monoPanelPresence`); the
// exit is the window's, in a second window that never takes the keyboard,
// so that a fade costs the application in front nothing. Rules and reasons
// are in docs/motion.md, "Palettes and panels".

// MARK: - Preferences outside a view

public extension MonoMotionPreference {
    /// What `\.monoReduceMotion` is inside a view, for code that has no
    /// view to read it from (a panel's controller).
    @MainActor
    var reducesMotion: Bool {
        self == .reduced || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
}

// MARK: - Presence

/// What a controller tells the content of its panel about its life on
/// screen. One per presentation.
@MainActor
@Observable
public final class MonoPanelPresence {
    /// False until the content has appeared once: the entrance starts there.
    public var isPresented = false
    /// The window has been ordered out and only its fading image is left.
    /// Content that is about to be emptied by its model stops being drawn.
    public var isLeaving = false
    /// The size of the surface, noted while it is on screen, for the blank
    /// surface that takes its place when `isLeaving`.
    @ObservationIgnored public var surfaceSize: CGSize = .zero

    public init() {}
}

private struct MonoPanelPresenceHost: ViewModifier {
    let presence: MonoPanelPresence

    func body(content: Content) -> some View {
        content
            .monoPanelPresence(presence.isPresented)
            .onAppear { presence.isPresented = true }
    }
}

public extension View {
    /// The entrance of a keyboard panel, driven by the presence its
    /// controller holds: laid out at its final size on the first frame, it
    /// fades in and rises (it only fades with Reduce Motion).
    func monoPanelPresence(_ presence: MonoPanelPresence) -> some View {
        modifier(MonoPanelPresenceHost(presence: presence))
    }
}

// MARK: - Exit

/// Which closes of a keyboard panel fade, and for how long.
public enum MonoPanelExit: Equatable, Sendable {
    /// Ordered out at once: the panel launched something, was replaced by
    /// another keyboard surface, or motion is reduced.
    case immediate
    /// Ordered out at once too, and its image fades where it was.
    case fade(TimeInterval)

    /// - Parameter isDismissal: the user backed out (Escape, a click
    ///   elsewhere). Nothing follows the panel on screen, so its going is
    ///   the only thing to see.
    public static func plan(isDismissal: Bool, reduceMotion: Bool, motion: MonoMotion = .paletteClose) -> MonoPanelExit {
        isDismissal && !reduceMotion ? .fade(motion.settlingTime) : .immediate
    }
}

/// The window a panel's content fades in after the panel itself is gone.
/// It cannot become key or main, lets every click through and is not an
/// accessibility element: for the system it is a picture.
private final class MonoPanelGhostWindow: NSPanel {
    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
        setAccessibilityElement(false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Fades a keyboard panel out without keeping the keyboard for the length
/// of the fade.
///
/// The controller orders its panel out exactly as it would with no fade, in
/// the same turn: the application in front has its keys back at once. What
/// fades is the panel's content view, moved into a window that never takes
/// the keyboard and ignores the pointer. The fade is the window's opacity:
/// no view is laid out and no text is drawn again while it runs.
///
/// One at a time, and interruptible: `cancel()` (called by the controller
/// when its panel is shown again) removes the fading image at once. The
/// image is also removed by a one-shot task at the end of the duration,
/// whatever became of the animation.
@MainActor
public final class MonoPanelExitFade {
    private var ghost: MonoPanelGhostWindow?
    private var removal: Task<Void, Never>?

    public init() {}

    public var isRunning: Bool { ghost != nil }

    /// Moves `panel`'s content view to a window of the same frame, level
    /// and Spaces behaviour, and fades that window. The caller orders
    /// `panel` out right after.
    public func run(from panel: NSWindow, duration: TimeInterval) {
        cancel()
        guard duration > 0, panel.isVisible, let content = panel.contentView else { return }
        let ghost = MonoPanelGhostWindow(frame: panel.frame)
        ghost.level = panel.level
        ghost.collectionBehavior = panel.collectionBehavior
        ghost.appearance = panel.appearance
        panel.contentView = nil
        ghost.contentView = content
        ghost.setFrame(panel.frame, display: true)
        // Shown without becoming key and without activating MONO.
        ghost.orderFrontRegardless()
        self.ghost = ghost

        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ghost.animator().alphaValue = 0
        }
        removal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.remove()
        }
    }

    /// Removes the fading image now.
    public func cancel() {
        removal?.cancel()
        remove()
    }

    private func remove() {
        removal = nil
        guard let ghost else { return }
        self.ghost = nil
        ghost.orderOut(nil)
        ghost.contentView = nil
    }
}

// MARK: - Solid surfaces

private struct MonoSolidWhenReducedModifier: ViewModifier {
    @Environment(\.monoReduceTransparency) private var reduceTransparency
    @Environment(\.monoTheme) private var theme

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(theme.background)
        } else {
            content
        }
    }
}

public extension View {
    /// For a view that sits on a material the system draws (a popover, a
    /// sidebar): with Reduce Transparency, from macOS or from MONO's own
    /// "Materials: Reduced", the view covers it with the opaque window
    /// background. Without, nothing is drawn and the material shows.
    func monoSolidWhenReduced() -> some View {
        modifier(MonoSolidWhenReducedModifier())
    }
}

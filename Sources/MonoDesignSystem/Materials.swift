// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// Where a surface sits in the visual hierarchy.
public enum MonoSurfaceStyle: Sendable {
    /// A panel that floats above other apps (palette, popover-like surface).
    case floating
    /// A grouped region inside a window.
    case inset
}

private struct MonoSurfaceModifier<S: InsettableShape>: ViewModifier {
    @Environment(\.monoReduceTransparency) private var reduceTransparency
    @Environment(\.monoTheme) private var theme
    let style: MonoSurfaceStyle
    let shape: S

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(theme.surfaceOpaque, in: shape)
                .overlay(shape.strokeBorder(theme.separator, lineWidth: 1))
        } else {
            switch style {
            case .floating:
                // macOS 26 and later: the system glass material, through the
                // public API. Earlier systems get the closest system material.
                // MONO never imitates glass with hand-made gradients.
                if #available(macOS 26.0, *) {
                    content.glassEffect(.regular, in: shape)
                } else {
                    content
                        .background(.regularMaterial, in: shape)
                        .overlay(shape.strokeBorder(MonoColor.separator.opacity(0.6), lineWidth: 0.5))
                }
            case .inset:
                content.background(theme.fillSubtle, in: shape)
            }
        }
    }
}

public extension View {
    /// Gives the view a MONO surface. Respects Reduce Transparency.
    func monoSurface(_ style: MonoSurfaceStyle, in shape: some InsettableShape) -> some View {
        modifier(MonoSurfaceModifier(style: style, shape: shape))
    }

    func monoSurface(_ style: MonoSurfaceStyle, radius: CGFloat = MonoRadius.lg) -> some View {
        monoSurface(style, in: MonoRadius.shape(radius))
    }
}

/// A borderless panel that floats above other apps without activating MONO
/// or taking keyboard focus unless a text field inside asks for it.
///
/// Used by the Island today and by future palettes (Command, Clipboard).
open class MonoFloatingPanel: NSPanel {
    /// Set to `true` for panels with text input (palettes). The Island keeps `false`.
    public var allowsKeyStatus = false

    public init(contentRect: NSRect = .zero) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        titleVisibility = .hidden
    }

    override open var canBecomeKey: Bool { allowsKeyStatus }

    /// The height the panel may take, for its views (`\.monoPanelRoom`).
    public let room = MonoPanelRoom()
    private var shadowMargin: CGFloat?

    /// Keeps the panel whole when a display is unplugged, the lid closes or
    /// the resolution changes while it is open. The Island places itself.
    public func staysOnDisplay(shadowMargin: CGFloat) {
        if self.shadowMargin == nil {
            NotificationCenter.default.addObserver(
                self, selector: #selector(displaysChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil
            )
        }
        self.shadowMargin = shadowMargin
    }

    /// The usable area of the display the panel is on: the one that holds
    /// most of it, else the one with the keyboard.
    public var usableArea: CGRect {
        let screens = NSScreen.screens
        let margin = shadowMargin ?? 0
        let on = isVisible
            ? MonoPanelPlacement.display(of: frame.insetBy(dx: margin, dy: margin), among: screens.map(\.frame)).map { screens[$0] }
            : nil
        return (on ?? NSScreen.main ?? screens.first)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
    }

    // Posted by AppKit on the main thread.
    @objc private func displaysChanged() {
        keepOnDisplay()
        // The system moves windows of its own accord after a change: once more.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            self?.keepOnDisplay()
        }
    }

    private func keepOnDisplay() {
        guard isVisible, let shadowMargin else { return }
        let area = usableArea
        room.update(for: area)
        let kept = MonoPanelPlacement.kept(frame, shadowMargin: shadowMargin, in: area)
        if kept != frame { setFrame(kept, display: true) }
    }
    override open var canBecomeMain: Bool { false }
}

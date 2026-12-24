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
    override open var canBecomeMain: Bool { false }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// MONO's mark: a circle, half filled. One shape, one colour.
/// Drawn in code so it is crisp at every size and scale, in the menu bar and in the UI.
public enum MonoMark {
    /// A template image for the menu bar (the system tints it).
    public static func statusBarImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            draw(in: rect.insetBy(dx: 2.25, dy: 2.25), lineWidth: 1.5, color: .black)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "MONO"
        return image
    }

    /// Draws the mark into `rect` with the current graphics context.
    public static func draw(in rect: NSRect, lineWidth: CGFloat, color: NSColor) {
        color.setStroke()
        color.setFill()
        let inset = rect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
        let ring = NSBezierPath(ovalIn: inset)
        ring.lineWidth = lineWidth
        ring.stroke()

        let half = NSBezierPath()
        let center = NSPoint(x: rect.midX, y: rect.midY)
        half.move(to: NSPoint(x: center.x, y: inset.maxY))
        half.appendArc(withCenter: center, radius: inset.width / 2, startAngle: 90, endAngle: 270)
        half.close()
        half.fill()
    }
}

// The mark as a SwiftUI view is `MonoMarkGlyph`, in MonoDesignSystem.

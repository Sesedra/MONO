// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit

/// Keeps a window of MONO whole on its display, title included, whatever the
/// size of that display. Found on a second Mac: the welcome window was up
/// under the menu bar, its top out of reach.
enum WindowFit {
    static let margin: CGFloat = 8

    /// The size, reduced if the display is smaller, in the middle of what the
    /// menu bar and the Dock leave.
    static func centred(_ size: CGSize, in visible: CGRect) -> CGRect {
        let fitted = CGSize(width: min(size.width, visible.width - 2 * margin), height: min(size.height, visible.height - 2 * margin))
        return CGRect(
            x: (visible.midX - fitted.width / 2).rounded(), y: (visible.midY - fitted.height / 2).rounded(),
            width: fitted.width, height: fitted.height
        )
    }

    /// The same window, moved and reduced only as much as it takes.
    static func kept(_ frame: CGRect, in visible: CGRect) -> CGRect {
        guard !visible.contains(frame) else { return frame }
        let width = min(frame.width, visible.width), height = min(frame.height, visible.height)
        return CGRect(
            x: min(max(frame.minX, visible.minX), visible.maxX - width),
            y: min(max(frame.minY, visible.minY), visible.maxY - height),
            width: width, height: height
        )
    }

    /// Now, and once SwiftUI has laid the window out: it can resize it then.
    @MainActor
    static func keepOnScreen(_ window: NSWindow) {
        apply(to: window)
        Task { [weak window] in
            try? await Task.sleep(for: .milliseconds(300))
            if let window { apply(to: window) }
        }
    }

    @MainActor
    private static func apply(to window: NSWindow) {
        // A full-screen window has the whole display, menu bar included.
        guard window.isVisible, !window.styleMask.contains(.fullScreen), let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        let frame = kept(window.frame, in: visible)
        if frame != window.frame { window.setFrame(frame, display: true) }
    }
}

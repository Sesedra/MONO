// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// Puts a SwiftUI view in a view whose window is sized by its controller.
///
/// The order matters and is easy to get wrong: a hosting view answers
/// `fittingSize` 0 × 0 once `sizingOptions` is empty (measured on macOS
/// 26.7). Until 0.3.0 the Windows panels emptied the options first and opened
/// one point wide.
@MainActor
public enum MonoPanelHosting {
    /// The view, no longer resizing its window, and the size it wants.
    public static func measured<Content: View>(_ root: Content) -> (host: NSHostingView<Content>, size: CGSize) {
        let host = NSHostingView(rootView: root)
        let size = host.fittingSize
        host.sizingOptions = []
        return (host, size)
    }
}

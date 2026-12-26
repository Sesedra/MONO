// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// One view to render.
@MainActor
struct SnapshotScene {
    let name: String
    /// `nil` uses the view's fitting size.
    var size: CGSize?
    var schemes: [ColorScheme] = [.dark, .light]
    /// Painted behind the view. `nil` uses the window background colour.
    var backdrop: Color?
    /// Seconds to wait before capturing (layout, `onAppear`, short animations).
    var settle: TimeInterval = 0.35
    let makeView: @MainActor () -> AnyView

    init(
        _ name: String,
        size: CGSize? = nil,
        schemes: [ColorScheme] = [.dark, .light],
        backdrop: Color? = nil,
        settle: TimeInterval = 0.35,
        @ViewBuilder view: @escaping @MainActor () -> some View
    ) {
        self.name = name
        self.size = size
        self.schemes = schemes
        self.backdrop = backdrop
        self.settle = settle
        makeView = { AnyView(view()) }
    }
}

/// Every scene, grouped by area. Each area lives in its own file so that
/// people working in parallel never edit the same one.
@MainActor
enum SnapshotScenes {
    static var all: [SnapshotScene] { design + island + widgets + clipboard + command + windows + app + monitor + shelf + creative + beta + motion }
}

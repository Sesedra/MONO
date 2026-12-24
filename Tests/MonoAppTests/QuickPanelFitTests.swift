// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import SwiftUI
import Testing
@testable import MonoApp

@MainActor
@Suite("The menu bar panel fits its display")
struct QuickPanelFitTests {
    private func size(maxHeight: CGFloat) -> CGSize {
        let view = QuickPanelView(
            services: Harness().makeServices(), openSettings: { _ in }, quit: {}, maxHeight: maxHeight
        )
        let host = NSHostingController(rootView: view)
        host.sizingOptions = .preferredContentSize
        host.view.layoutSubtreeIfNeeded()
        return host.view.fittingSize
    }

    @Test("its size is known before it is shown, and never more than the display leaves")
    func height() {
        let natural = size(maxHeight: .infinity)
        #expect(natural.width == QuickPanelView.width)
        #expect(natural.height > 300)
        #expect(size(maxHeight: 900) == natural)
        #expect(size(maxHeight: 300).height == 300)
    }

    @Test("without a display to ask, no limit")
    func noDisplay() {
        #expect(QuickPanelView.maxHeight(on: nil) == .infinity)
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import Testing
@testable import MonoDesignSystem

@MainActor
@Suite struct PanelHostingTests {
    @Test func theSizeIsReadBeforeTheHostStopsMeasuring() {
        let (host, size) = MonoPanelHosting.measured(Color.red.frame(width: 320, height: 90))
        #expect(size == CGSize(width: 320, height: 90))
        #expect(host.sizingOptions.isEmpty)
    }
}

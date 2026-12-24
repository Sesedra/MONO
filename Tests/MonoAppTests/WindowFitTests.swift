// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Testing
@testable import MonoApp

/// Reported on a second Mac: the welcome window was up under the menu bar.
@Suite struct WindowFitTests {
    /// What the menu bar and a Dock at the bottom leave, on real scaled sizes.
    static let displays = [
        CGRect(x: 0, y: 75, width: 1440, height: 801), CGRect(x: 0, y: 75, width: 1024, height: 541),
        CGRect(x: 0, y: 80, width: 1147, height: 632), CGRect(x: 1512, y: -300, width: 1920, height: 1055),
    ]

    @Test(arguments: displays)
    func theTourIsWholeOnEveryDisplay(_ visible: CGRect) {
        let frame = WindowFit.centred(OnboardingView.size, in: visible)
        #expect(visible.contains(frame) && frame.width == OnboardingView.size.width)
        #expect(abs(frame.midX - visible.midX) <= 1 && abs(frame.midY - visible.midY) <= 1)
    }

    @Test(arguments: displays)
    func aWindowOutOfReachComesBack(_ visible: CGRect) {
        for lost in [
            CGRect(x: visible.minX + 40, y: visible.maxY - 300, width: 680, height: 590),
            CGRect(x: visible.maxX + 200, y: visible.minY - 900, width: 820, height: 560),
            CGRect(x: visible.minX, y: visible.minY, width: 3000, height: 3000),
        ] {
            let kept = WindowFit.kept(lost, in: visible)
            #expect(visible.contains(kept) && kept.width <= lost.width && kept.height <= lost.height)
        }
    }

    @Test func aWindowInItsPlaceDoesNotMove() {
        let frame = CGRect(x: 100, y: 100, width: 680, height: 590)
        #expect(WindowFit.kept(frame, in: Self.displays[0]) == frame)
    }
}

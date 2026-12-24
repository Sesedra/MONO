// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Testing
@testable import MonoDesignSystem

@MainActor
@Suite struct PointerLightTests {
    private func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: 0, pressure: 0
        ))
    }

    @Test func itFollowsThePointerAndTakesNoClick() throws {
        let view = PointerLightView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        view.configure(color: .white, radius: 20, follows: true)
        view.mouseMoved(with: try event(.mouseMoved, CGPoint(x: 40, y: 30)))
        #expect(view.light.position == CGPoint(x: 40, y: 30))
        #expect(view.hitTest(CGPoint(x: 40, y: 30)) == nil)
        #expect(view.trackingAreas.count == 1)
    }

    @Test func withReduceMotionItStaysInTheMiddle() throws {
        let view = PointerLightView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        view.configure(color: .white, radius: 20, follows: false)
        view.mouseMoved(with: try event(.mouseMoved, CGPoint(x: 40, y: 30)))
        #expect(view.light.position == CGPoint(x: 100, y: 50))
    }
}

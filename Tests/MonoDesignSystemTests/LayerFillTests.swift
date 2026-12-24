// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import Testing
@testable import MonoDesignSystem

@MainActor
@Suite("Hover fade in a layer")
struct LayerFillTests {
    private func fills(in view: NSView) -> [MonoLayerFillView] {
        (view as? MonoLayerFillView).map { [$0] } ?? view.subviews.flatMap(fills)
    }

    private func host(_ surface: MonoSurfaceContext, hovered: Bool) -> NSView {
        let host = NSHostingView(rootView: Button("Go") {}.buttonStyle(.monoPressable(role: .raised))
            .monoInteractionOverride(hovered ? .hovered : []).monoSurfaceContext(surface).frame(width: 80, height: 30))
        host.frame = CGRect(x: 0, y: 0, width: 80, height: 30)
        host.layoutSubtreeIfNeeded()
        return host
    }

    @Test("a control of the Island is filled by a layer, one of a window by SwiftUI")
    func whereItApplies() {
        #expect(fills(in: host(.island, hovered: false)).count == 1)
        #expect(fills(in: host(.standard, hovered: false)).isEmpty)
    }

    @Test("the layer has the colour of the state, and the shape of the control")
    func colour() throws {
        let rest = try #require(fills(in: host(.island, hovered: false)).first)
        let hover = try #require(fills(in: host(.island, hovered: true)).first)
        #expect(rest.fill.fillColor != nil && hover.fill.fillColor != nil && rest.fill.fillColor != hover.fill.fillColor)
        rest.layoutSubtreeIfNeeded()
        #expect(rest.fill.path?.boundingBox.size == rest.bounds.size)
    }

    @Test("it takes no click and says nothing to VoiceOver")
    func inert() {
        let view = MonoLayerFillView()
        view.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        #expect(view.hitTest(CGPoint(x: 5, y: 5)) == nil)
        #expect(!view.isAccessibilityElement())
    }
}

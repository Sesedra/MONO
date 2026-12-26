// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import Testing
@testable import MonoCreative

/// What sets things moving, and the bounds of it. How it looks is for a person.
@MainActor
@Suite("Creative · what sets things moving")
struct CreativeMotionTests {
    private let pasteboard = FakePasteboard()

    private func studio() -> CreativeStudioModel {
        let store = InMemoryPreferences()
        return CreativeStudioModel(
            color: .init(red: 1, green: 2, blue: 3), library: CreativeLibrary(store: store),
            settings: CreativeSettings(store: store), pasteboard: pasteboard
        )
    }

    @Test("the flood covers the surface from wherever it starts, outside included")
    func reach() {
        let size = CGSize(width: 456, height: 196)
        for point in [CGPoint(x: 0, y: 0), CGPoint(x: 228, y: 98), CGPoint(x: 120, y: 420), CGPoint(x: -40, y: 10)] {
            let radius = CreativeFlood.reach(from: point, in: size)
            for corner in [CGPoint(x: 0, y: 0), CGPoint(x: 456, y: 0), CGPoint(x: 0, y: 196), CGPoint(x: 456, y: 196)] {
                #expect(hypot(corner.x - point.x, corner.y - point.y) <= radius + 0.001)
            }
        }
    }

    @Test("a colour that arrives floods; one that passes under a slider or a key does not")
    func arrivals() {
        let model = studio()
        model.show(.init(red: 200, green: 0, blue: 0))
        #expect(model.arrival == 1)
        model.show(.init(red: 200, green: 0, blue: 0))
        model.slide(.hue, to: 90)
        model.type("00FF00", in: .hex)
        model.cancelEditing()
        #expect(model.arrival == 1)
    }

    @Test("a copy answers where it was made; a refusal shakes once per attempt")
    func answers() {
        let model = studio()
        model.copy(.rgb)
        #expect(model.copied == .format(.rgb))
        model.copy(.init(red: 9, green: 9, blue: 9))
        #expect(model.copied == .swatch(.init(red: 9, green: 9, blue: 9)))
        model.type("12", in: .hex)
        #expect(model.refusals == 0, "typing is not a mistake yet")
        model.saveEditing()
        #expect(model.refusals == 1 && model.isEditing)
    }

    @Test("a page of any length is revealed in about a second, in order")
    func reveal() {
        for count in [0, 1, 6, 24, 5_000] {
            #expect(CreativeReveal.duration(count: count) < 1.1)
            #expect(CreativeReveal.delay(of: 0, count: count) == 0)
        }
        #expect(CreativeReveal.delay(of: 2, count: 6) > CreativeReveal.delay(of: 1, count: 6))
    }

    @Test("the shutter answers an image in hand, over what was taken; never a refusal or an Escape")
    func shutter() async throws {
        let rig = try await Rig().start()
        _ = await rig.handle.run(.captureDisplay)
        #expect(rig.selector.shutters == [Displays.retina.frame])
        rig.selector.act = { $0.cancel() }
        _ = await rig.handle.run(.captureArea)
        rig.screen.error = .system(1)
        _ = await rig.handle.run(.captureDisplay)
        #expect(rig.selector.shutters.count == 1)
        await rig.module.stop()
    }

    @Test("the light that passes over an image being read asks for 60 frames a second, not for the display's rate")
    func scanLight() {
        let view = CreativeScanLight.ScanView()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 60, height: 60), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        #expect(view.light.animation(forKey: "pass")?.preferredFrameRateRange == MonoFrameRate.glide.range)
        window.contentView = nil
        #expect((view.light.animationKeys() ?? []).isEmpty)
    }
}

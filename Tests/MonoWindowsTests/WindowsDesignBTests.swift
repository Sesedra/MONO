// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import CoreGraphics
import Foundation
import MonoDesignSystem
import Testing
@testable import MonoWindows

// What the design pass B changed around the Windows panel, without a
// screen: where the placement overlay draws, and what the picker shows once
// it is told whose window it places.

@MainActor
@Suite("Windows · the placement overlay and the picker's header")
struct WindowsDesignBTests {
    /// A built-in display and a larger one to its right, as AppKit gives them.
    private let screens = [
        CGRect(x: 0, y: 0, width: 1512, height: 982),
        CGRect(x: 1512, y: 0, width: 2560, height: 1440),
    ]

    @Test("a destination is drawn on the display that holds it, in that display's own coordinates, top left origin")
    func overlayTargets() {
        // The left half of the first display's usable area.
        let frame = CGRect(x: 0, y: 70, width: 756, height: 874)
        let targets = WindowsOverlayLayout.targets(for: [frame], screens: screens)
        #expect(targets.keys.sorted() == [0])
        // AppKit's y grows upwards: 982 - (70 + 874) = 38 from the top.
        #expect(targets[0] == [CGRect(x: 0, y: 38, width: 756, height: 874)])

        // On the second display: its own origin, not the first one's.
        let other = CGRect(x: 1512 + 1280, y: 0, width: 1280, height: 1415)
        let second = WindowsOverlayLayout.targets(for: [other], screens: screens)
        #expect(second.keys.sorted() == [1])
        #expect(second[1] == [CGRect(x: 1280, y: 25, width: 1280, height: 1415)])
    }

    @Test("a profile's destinations are grouped by display; an empty or stray frame draws nothing")
    func overlayGroups() {
        let frames = [
            CGRect(x: 0, y: 70, width: 1008, height: 874),
            CGRect(x: 1008, y: 70, width: 504, height: 874),
            CGRect(x: 1512, y: 0, width: 1280, height: 1415),
            CGRect(x: 9000, y: 9000, width: 400, height: 300), // on no display
            CGRect(x: 10, y: 10, width: 0, height: 300), // empty
        ]
        let targets = WindowsOverlayLayout.targets(for: frames, screens: screens)
        #expect(targets[0]?.count == 2 && targets[1]?.count == 1)
        #expect(targets.values.reduce(0) { $0 + $1.count } == 3)
        #expect(WindowsOverlayLayout.targets(for: [], screens: screens).isEmpty)
        #expect(WindowsOverlayLayout.targets(for: frames, screens: []).isEmpty)
    }

    @Test("a frame that straddles two displays goes to the one that holds its centre")
    func overlayStraddle() {
        let straddling = CGRect(x: 1400, y: 100, width: 400, height: 300) // centre at x 1600: the second
        #expect(WindowsOverlayLayout.screenIndex(holding: straddling, in: screens) == 1)
        // Centre in the gap above the smaller display: the larger overlap wins.
        let above = CGRect(x: 1300, y: 950, width: 300, height: 200)
        #expect(WindowsOverlayLayout.screenIndex(holding: above, in: screens) == 1)
    }

    @Test("the picker names no application and shows no key until it is told")
    func pickerSubjectAndKeys() {
        let model = WindowsPickerModel(hasSeveralDisplays: false) { _ in .success(.zero) }
        #expect(model.subject == nil)
        #expect(WindowsPresentation.pickerItems(rows: model.rows, keys: model.keys).allSatisfy { $0.keys.isEmpty })

        model.subject = WindowsPickerModel.Subject(name: "Éditeur", bundleID: "com.example.editor")
        model.keys = { $0 == .leftHalf ? ["⌃", "⌥", "←"] : [] }
        let items = WindowsPresentation.pickerItems(rows: model.rows, keys: model.keys)
        #expect(items.first { $0.id == .leftHalf }?.keys == ["⌃", "⌥", "←"])
        #expect(items.filter { !$0.keys.isEmpty }.count == 1)
        #expect(items.count == model.layouts.count)
    }

    @Test("the panel fades only when the user backed out, and never with Reduce Motion")
    func exitPlan() {
        #expect(MonoPanelExit.plan(isDismissal: true, reduceMotion: false) == .fade(MonoMotion.paletteClose.settlingTime))
        #expect(MonoPanelExit.plan(isDismissal: true, reduceMotion: true) == .immediate)
        #expect(MonoPanelExit.plan(isDismissal: false, reduceMotion: false) == .immediate)
    }
}

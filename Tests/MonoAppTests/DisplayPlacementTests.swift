// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoClipboard
import MonoCommand
import MonoDesignSystem
import SwiftUI
import Testing
@testable import MonoApp
@testable import MonoCreative
@testable import MonoMonitor
@testable import MonoShelf
@testable import MonoWindows

/// Every panel but the Island's, on displays nobody has here. The displays
/// are simulated: what a real one does when it is unplugged takes a person.
@Suite("Panels on every display")
@MainActor
struct DisplayPlacementTests {
    struct Display: CustomTestStringConvertible {
        let testDescription: String
        /// What the menu bar and the Dock leave.
        let visible: CGRect
    }

    nonisolated static let displays = [
        Display(testDescription: "notch, 14 inches", visible: CGRect(x: 0, y: 63, width: 1512, height: 886)),
        Display(testDescription: "notch, larger text", visible: CGRect(x: 0, y: 75, width: 1024, height: 553)),
        Display(testDescription: "no notch, 13 inches", visible: CGRect(x: 0, y: 75, width: 1440, height: 801)),
        Display(testDescription: "Intel, 1280 by 800", visible: CGRect(x: 0, y: 70, width: 1280, height: 706)),
        Display(testDescription: "smallest scaled size", visible: CGRect(x: 0, y: 75, width: 1024, height: 541)),
        Display(testDescription: "external on the left, its own menu bar", visible: CGRect(x: -2560, y: 200, width: 2560, height: 1415)),
        Display(testDescription: "external above, no menu bar", visible: CGRect(x: 100, y: 982, width: 1920, height: 1080)),
        Display(testDescription: "external on its side, Dock on the side", visible: CGRect(x: 1512, y: -600, width: 1010, height: 1895)),
    ]

    /// The largest each panel can be, as rendered, bounded by the display as
    /// its views are (`monoScrollsOnShortDisplay`).
    private func height(_ natural: CGFloat, on display: Display) -> CGFloat {
        let room = MonoPanelRoom()
        room.update(for: display.visible)
        return min(natural, room.height)
    }

    @Test("each panel opens whole", arguments: displays)
    func opensWhole(_ display: Display) {
        let visible = display.visible
        func surface(_ window: CGRect, _ margin: CGFloat) -> CGRect { window.insetBy(dx: margin, dy: margin) }
        let surfaces = [
            "Command": CommandPanelLayout.paletteFrame(in: visible),
            "Clipboard": surface(
                ClipboardPanelLayout.windowFrame(contentSize: ClipboardPanelMetrics.size, in: visible), ClipboardPanelLayout.shadowMargin
            ),
            "Monitor": surface(
                MonitorPanelLayout.frame(content: CGSize(width: 560, height: height(620, on: display)), in: visible), MonitorPanelLayout.margin
            ),
            "Shelf": surface(
                ShelfPanelLayout.windowFrame(contentSize: CGSize(width: 420, height: height(640, on: display)), in: visible),
                ShelfPanelLayout.shadowMargin
            ),
            "Creative": surface(
                CreativePanelLayout.windowFrame(contentSize: CGSize(width: 680, height: height(720, on: display)), in: visible),
                CreativePanelLayout.shadowMargin
            ),
            "Windows": surface(
                WindowsPanelLayout.windowFrame(contentSize: CGSize(width: 600, height: height(700, on: display)), in: visible),
                WindowsPanelLayout.shadowMargin
            ),
            "Welcome": WindowFit.centred(OnboardingView.size, in: visible),
            "Control": WindowFit.kept(CGRect(x: 4000, y: 3000, width: 820, height: 560), in: visible),
        ]
        for (name, surface) in surfaces { #expect(visible.contains(surface), "\(name): \(surface) in \(visible)") }
    }

    @Test("the display under a panel goes: it comes back whole on what is left", arguments: displays)
    func unplugged(_ display: Display) {
        for lost in [
            CGRect(x: -2400, y: 900, width: 624, height: 600), CGRect(x: 3000, y: -700, width: 624, height: 600),
            CGRect(x: display.visible.maxX - 100, y: display.visible.minY - 200, width: 624, height: 600),
        ] {
            let kept = MonoPanelPlacement.kept(lost, shadowMargin: 32, in: display.visible)
            #expect(display.visible.contains(kept.insetBy(dx: 32, dy: 32)) && kept.size == lost.size)
            #expect(MonoPanelPlacement.kept(kept, shadowMargin: 32, in: display.visible) == kept)
        }
    }

    @Test("the display of a panel is the one that holds most of its surface")
    func display() {
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080), right = CGRect(x: 0, y: 0, width: 1512, height: 982)
        #expect(MonoPanelPlacement.display(of: CGRect(x: -100, y: 100, width: 420, height: 400), among: [left, right]) == 1)
        #expect(MonoPanelPlacement.display(of: CGRect(x: -400, y: 100, width: 420, height: 400), among: [left, right]) == 0)
        #expect(MonoPanelPlacement.display(of: CGRect(x: 5000, y: 100, width: 420, height: 400), among: [left, right]) == nil)
        #expect(MonoPanelPlacement.display(of: right, among: []) == nil)
    }

    @Test("the Shelf comes back where it was, not on the display its shadow reached")
    func shelfRemembered() throws {
        let main = CGRect(x: 0, y: 63, width: 1512, height: 886), side = CGRect(x: 1512, y: 0, width: 1920, height: 1055)
        let size = CGSize(width: 420, height: 400)
        let first = ShelfPanelLayout.windowFrame(contentSize: size, in: main)
        #expect(first.maxX > side.minX, "the shadow is over the edge")
        let corner = CGPoint(x: first.maxX, y: first.maxY)
        for displays in [[main, side], [side, main]] {
            #expect(ShelfPanelLayout.remembered(topRight: corner, contentSize: size, displays: displays) == first)
        }
        // Left on the display at the side, which is gone since.
        #expect(ShelfPanelLayout.remembered(topRight: CGPoint(x: 3000, y: 900), contentSize: size, displays: [main]) == nil)
        // Taller than when it was closed: whole all the same.
        let low = try #require(ShelfPanelLayout.remembered(
            topRight: CGPoint(x: 800, y: 500), contentSize: CGSize(width: 420, height: 640), displays: [main]
        ))
        #expect(main.contains(low.insetBy(dx: 32, dy: 32)))
    }

    private func fitting(_ view: some View, on display: Display?) async -> CGFloat {
        let room = MonoPanelRoom()
        if let display { room.update(for: display.visible) }
        let host = NSHostingView(rootView: view.environment(\.monoPanelRoom, room).monoEnvironment())
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(100))
        return host.fittingSize.height
    }

    @Test("a tall panel scrolls on a short display, and is left alone on the others")
    func scrolls() async throws {
        func tall(_ height: CGFloat) -> some View { Color.clear.frame(width: 300, height: height).monoScrollsOnShortDisplay() }
        let small = Self.displays[4]
        #expect(await fitting(tall(700), on: small) == 525)
        #expect(await fitting(tall(300), on: small) == 300)
        #expect(await fitting(tall(700), on: Self.displays[0]) == 700)
        #expect(await fitting(tall(700), on: nil) == 700)
        let list = Color.clear.frame(width: 300, height: 1200).monoScrollsOnShortDisplay(isUnbounded: true)
        #expect(await fitting(list, on: Self.displays[0]) == 870)
    }

    @Test("the Shelf with many items keeps its header and its buttons in view")
    func shelfOnSmallDisplays() async {
        for scenario in [ShelfPreview.Scenario.many, .manySelected, .confirm, .undo] {
            #expect(await fitting(ShelfPreview.panel(scenario), on: Self.displays[4]) <= 541 + 64, "\(scenario)")
        }
    }
}

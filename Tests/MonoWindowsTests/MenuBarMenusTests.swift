// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Testing
@testable import MonoWindows

/// The reader with an invented application. What the Accessibility API answers
/// for a real one is checked by a person (docs/testing.md).
@MainActor
@Suite("Where the menus are")
struct MenuBarMenusTests {
    private actor Calls {
        private(set) var count = 0
        func note() { count += 1 }
    }

    private final class Box { var allowed = true; var changes = 0 }

    @Test("without the permission nothing is read and nothing is known")
    func notAllowed() async {
        let calls = Calls()
        let menus = MenuBarMenus(isAllowed: { false }, owner: { 42 }, read: { _ in
            await calls.note()
            return [CGRect(x: 0, y: 0, width: 10, height: 10)]
        })
        menus.start {}
        try? await Task.sleep(for: .milliseconds(50))
        #expect(menus.frames == nil && !menus.isReading)
        #expect(await calls.count == 0)
        menus.stop()
    }

    @Test("positions are converted to AppKit's, told once, and forgotten when the permission goes or the reader stops")
    func lifetime() async throws {
        let box = Box()
        let menus = MenuBarMenus(isAllowed: { box.allowed }, owner: { 42 }, read: { _ in
            [CGRect(x: 12, y: 5, width: 40, height: 22)]
        })
        menus.start { box.changes += 1 }
        let deadline = ContinuousClock.now + .seconds(60)
        while menus.frames == nil, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        #expect(menus.frames == [CGRect(x: 12, y: top - 27, width: 40, height: 22)])
        #expect(box.changes == 1)

        box.allowed = false
        menus.refresh()
        #expect(menus.frames == nil && box.changes == 2)

        box.allowed = true
        menus.refresh()
        menus.stop()
        #expect(menus.frames == nil && !menus.isReading)
        menus.refresh()
        #expect(!menus.isReading, "stopped: it reads nothing")
        #expect(box.changes == 2)
    }

    @Test("an application that does not answer is not known; no application either")
    func noAnswer() async {
        let silent = MenuBarMenus(isAllowed: { true }, owner: { 42 }, read: { _ in nil })
        silent.start {}
        try? await Task.sleep(for: .milliseconds(50))
        #expect(silent.frames == nil)
        silent.stop()
        let nobody = MenuBarMenus(isAllowed: { true }, owner: { nil }, read: { _ in [] })
        nobody.start {}
        #expect(!nobody.isReading)
        nobody.stop()
    }
}

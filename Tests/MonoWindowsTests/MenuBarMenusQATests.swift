// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Testing
@testable import MonoWindows

/// Independent review of 2026-12-24. See `IslandStabilisationQATests`.
@MainActor
@Suite("Where the menus are: stabilisation review")
struct MenuBarMenusQATests {
    @MainActor private final class Front { var pid: pid_t = 1 }

    private actor Reads {
        private(set) var pids: [pid_t] = []
        func note(_ pid: pid_t) { pids.append(pid) }
    }

    private func wait(_ limit: Duration = .seconds(120), until condition: () async -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + limit
        while !(await condition()) {
            if ContinuousClock.now > deadline { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    @Test("SQ-1: the menus of one application are not taken for those of the next")
    func staleFrames() async {
        let front = Front()
        let menus = MenuBarMenus(isAllowed: { true }, owner: { front.pid }, read: { pid in
            // The second application is slow to answer.
            if pid == 2 { try? await Task.sleep(for: .seconds(30)) }
            return [CGRect(x: 10, y: 0, width: 100, height: 24)]
        })
        menus.start {}
        #expect(await wait { menus.frames != nil })
        front.pid = 2
        menus.refresh()
        #expect(menus.isReading)
        #expect(menus.frames == nil)
        menus.stop()
    }

    @Test("SQ-8: the second look is at the application that owns the menu bar by then")
    func ownerChangesBetweenLooks() async {
        let front = Front()
        let reads = Reads()
        let menus = MenuBarMenus(isAllowed: { true }, owner: { front.pid }, read: { pid in
            await reads.note(pid)
            // The menu bar changes hands during the first look, whatever the
            // speed of the machine.
            await MainActor.run { front.pid = 2 }
            return [CGRect(x: 10, y: 0, width: 100, height: 24)]
        })
        menus.start {}
        #expect(await wait { await reads.pids.count == 2 })
        let pids = await reads.pids
        #expect(pids == [1, 2])
        menus.stop()
    }

    @Test("an answer that arrives after the reader stopped, or after another switch, is dropped")
    func lateAnswers() async {
        let front = Front()
        let reads = Reads()
        let menus = MenuBarMenus(isAllowed: { true }, owner: { front.pid }, read: { pid in
            await reads.note(pid)
            // Ignores the cancellation, like a call into the system.
            if pid == 1 { await Task.detached { try? await Task.sleep(for: .milliseconds(200)) }.value }
            return [CGRect(x: CGFloat(pid) * 100, y: 0, width: 50, height: 24)]
        })
        menus.start {}
        #expect(await wait { await reads.pids.first == 1 })
        front.pid = 2
        menus.refresh()
        #expect(await wait { menus.frames?.first?.minX == 200 })
        try? await Task.sleep(for: .milliseconds(400))
        #expect(menus.frames?.first?.minX == 200)
        front.pid = 1
        menus.refresh()
        menus.stop()
        try? await Task.sleep(for: .milliseconds(400))
        #expect(menus.frames == nil && !menus.isReading)
    }
}

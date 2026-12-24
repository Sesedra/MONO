// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import CoreGraphics
import Foundation
import MonoCore
import Testing
@testable import MonoWindows

/// What the callbacks of a model received.
@MainActor
private final class PickerLog {
    var applied: [WindowLayout] = []
    var closed: [Bool] = []
    var previews: [CGRect?] = []
    var outcome = PlacementOutcome.placed
    var opened = 0
}

@MainActor
@Suite("Windows panel: the picker model")
struct WindowsPickerModelTests {
    private func model(displays: Bool = false, initial: WindowLayout = .leftHalf) -> WindowsPickerModel {
        WindowsPickerModel(hasSeveralDisplays: displays, initial: initial) { layout in
            layout == .nextDisplay ? .failure(.noOtherDisplay) : .success(CGRect(x: 0, y: 0, width: 100, height: 100))
        }
    }

    @Test("every layout appears exactly once; the display row only with several displays")
    func rows() {
        let single = model()
        #expect(single.rows.count == 3)
        #expect(Set(single.layouts) == Set(WindowLayout.assignable))
        #expect(single.layouts.count == WindowLayout.assignable.count)
        let several = model(displays: true)
        #expect(Set(several.layouts) == Set(WindowLayout.allCases))
        #expect(several.layouts.count == WindowLayout.allCases.count)
    }

    @Test("arrow keys move in two dimensions and stop at the edges")
    func arrows() {
        let model = model(displays: true)
        #expect(model.selection == .leftHalf)
        model.handle(.left)
        #expect(model.selection == .leftHalf, "no wrap on the left edge")
        model.handle(.up)
        #expect(model.selection == .leftHalf, "no wrap on the top edge")
        for _ in 0..<10 { model.handle(.right) }
        #expect(model.selection == .maximise, "the row ends there")
        model.handle(.down)
        #expect(model.selection == .rightTwoThirds)
        model.handle(.down)
        #expect(model.selection == .centre)
        // The last row is shorter: the column is brought to its last item.
        model.handle(.down)
        #expect(model.selection == .nextDisplay)
        model.handle(.down)
        #expect(model.selection == .nextDisplay, "no wrap at the bottom")
        model.handle(.left)
        #expect(model.selection == .previousDisplay)
        model.handle(.up)
        #expect(model.selection == .topLeft)
    }

    @Test("Tab and Shift-Tab walk through every layout and wrap around")
    func tab() {
        let model = model()
        var seen: [WindowLayout] = [model.selection]
        for _ in 1..<model.layouts.count {
            model.handle(.next)
            seen.append(model.selection)
        }
        #expect(seen == model.layouts)
        model.handle(.next)
        #expect(model.selection == .leftHalf)
        model.handle(.previous)
        #expect(model.selection == .centre)
    }

    @Test("selecting previews; a layout that cannot apply shows why and previews nothing")
    func preview() {
        let model = model(displays: true)
        let log = PickerLog()
        model.onPreview = { log.previews.append($0) }
        #expect(model.previewFrame != nil)
        model.select(.topRight)
        model.select(.topRight)
        model.select(.nextDisplay)
        #expect(log.previews.count == 2, "selecting the same layout again does nothing")
        #expect(log.previews.last == .some(nil))
        #expect(model.previewIssue == .noOtherDisplay && model.previewFrame == nil)
    }

    @Test("Return applies and closes on success; on failure the picker stays with the reason")
    func applyAndCancel() {
        let model = model()
        let log = PickerLog()
        model.onApply = {
            log.applied.append($0)
            return log.outcome
        }
        model.onClose = { log.closed.append($0) }
        model.handle(.right)
        model.handle(.confirm)
        #expect(log.applied == [.rightHalf] && log.closed == [true])

        log.outcome = .failed(.windowClosed)
        model.handle(.confirm)
        #expect(model.failure == .windowClosed)
        #expect(log.closed == [true], "not closed: the user sees why nothing moved")
        model.handle(.down)
        #expect(model.failure == nil, "moving on clears the message")

        log.outcome = .constrained([.minimumWidth])
        model.choose(.maximise)
        #expect(log.applied.last == .maximise && log.closed == [true, true])
        model.handle(.cancel)
        #expect(log.closed == [true, true, false])
    }

    @Test("an initial layout that is not offered falls back to the first one")
    func initial() {
        #expect(model(initial: .nextDisplay).selection == .leftHalf)
        #expect(model(displays: true, initial: .nextDisplay).selection == .nextDisplay)
        #expect(model(initial: .centre).selection == .centre)
    }
}

@MainActor
@Suite("Windows panel: keys and geometry")
struct WindowsPanelKeyTests {
    @Test("the keys the panel understands; with a modifier, only ⌘Return and ⌘O")
    func keys() {
        #expect(WindowsPanelKey(keyCode: 123, modifiers: []) == .left)
        #expect(WindowsPanelKey(keyCode: 124, modifiers: []) == .right)
        #expect(WindowsPanelKey(keyCode: 125, modifiers: []) == .down)
        #expect(WindowsPanelKey(keyCode: 126, modifiers: []) == .up)
        #expect(WindowsPanelKey(keyCode: 36, modifiers: []) == .confirm)
        #expect(WindowsPanelKey(keyCode: 76, modifiers: []) == .confirm)
        #expect(WindowsPanelKey(keyCode: 53, modifiers: []) == .cancel)
        #expect(WindowsPanelKey(keyCode: 48, modifiers: []) == .next)
        #expect(WindowsPanelKey(keyCode: 48, modifiers: [.shift]) == .previous)
        // Arrow keys carry the function and numeric-pad flags: they must not matter.
        #expect(WindowsPanelKey(keyCode: 123, modifiers: [.function, .numericPad]) == .left)
        #expect(WindowsPanelKey(keyCode: 123, modifiers: [.control, .option]) == nil, "that is the global shortcut, not a panel key")
        // Changed by the design pass B (QA3-64): ⌘Return is now a key of the
        // panel, the only one that lets the explanation ask macOS.
        #expect(WindowsPanelKey(keyCode: 36, modifiers: [.command]) == .commandConfirm)
        #expect(WindowsPanelKey(keyCode: 36, modifiers: [.option]) == nil)
        #expect(WindowsPanelKey(keyCode: 0, modifiers: []) == nil)
    }

    @Test("the profile preview and the permission panel leave the arrow keys alone")
    func unhandledKeys() {
        let system = FakeWindowSystem()
        let permission = WindowsPermissionModel(permissions: FakePermissions(system: system), openSettings: {})
        #expect(!WindowsPanelContent.permission(permission).handle(.left))
        let profile = WorkProfile(name: "P", assignments: [])
        let run = WindowsProfileRunModel(profile: profile, plan: ProfilePlan(profileID: profile.id, steps: [])) { $0 }
        #expect(!WindowsPanelContent.profile(run).handle(.down))
        #expect(WindowsPanelContent.profile(run).handle(.cancel))
        #expect(WindowsPanelContent.permission(permission).staysWhenInactive)
        #expect(!WindowsPanelContent.profile(run).staysWhenInactive)
    }

    @Test("the panel is centred, above the middle, and never leaves the visible frame")
    func layout() {
        let visible = CGRect(x: 0, y: 70, width: 1440, height: 805)
        let margin = WindowsPanelLayout.shadowMargin
        let frame = WindowsPanelLayout.windowFrame(contentSize: CGSize(width: 548, height: 420), in: visible)
        #expect(frame.size == CGSize(width: 548 + margin * 2, height: 420 + margin * 2))
        #expect(abs(frame.midX - visible.midX) <= 1)
        #expect(frame.midY > visible.midY)
        #expect(frame.isOnWholePoints)

        let tall = WindowsPanelLayout.windowFrame(contentSize: CGSize(width: 460, height: 2000), in: visible)
        #expect(tall.maxY - margin <= visible.maxY)
        let negative = CGRect(x: -2560, y: 100, width: 2560, height: 1415)
        let onLeft = WindowsPanelLayout.windowFrame(contentSize: CGSize(width: 548, height: 420), in: negative)
        #expect(negative.insetBy(dx: -margin, dy: -margin).encloses(onLeft))
    }

    @Test("the permission model: Continue asks the system once; Return closes once granted")
    func permissionModel() async {
        let system = FakeWindowSystem()
        system.trusted = false
        let permissions = FakePermissions(system: system)
        let log = PickerLog()
        let model = WindowsPermissionModel(permissions: permissions) { log.opened += 1 }
        model.onClose = { log.closed.append(true) }
        #expect(model.status == .notGranted)
        await model.askSystem()
        #expect(permissions.requests == [.accessibility] && model.hasAskedSystem && !model.isGranted)
        model.openSystemSettings()
        #expect(log.opened == 1)
        system.trusted = true
        model.refresh()
        #expect(model.isGranted)
        await model.askSystem()
        #expect(permissions.requests.count == 1, "nothing to ask once granted")
        model.handle(.confirm)
        #expect(log.closed == [true])
    }

    // Changed on purpose by the design pass B (QA3-64, QA3-75): this suite
    // asserted that Return asks the system.
    @Test("QA3-64: in the explanation, Return and Escape leave; only ⌘Return asks macOS, and only while Continue is shown")
    func permissionKeys() async {
        let system = FakeWindowSystem()
        system.trusted = false
        let permissions = FakePermissions(system: system)
        let log = PickerLog()
        let model = WindowsPermissionModel(permissions: permissions) { log.opened += 1 }
        model.onClose = { log.closed.append(true) }

        // A Return on its way to the user's document: it closes, it never asks.
        #expect(model.canAskSystem)
        #expect(model.handle(.confirm))
        await settle()
        #expect(permissions.requests.isEmpty, "plain Return must not raise the system's prompt")
        #expect(log.closed == [true])
        #expect(model.handle(.cancel))
        #expect(log.closed == [true, true] && permissions.requests.isEmpty)

        // ⌘O opens System Settings, and asks nothing.
        #expect(model.handle(.openSettings))
        #expect(log.opened == 1 && permissions.requests.isEmpty)

        // ⌘Return is "Continue".
        #expect(model.handle(.commandConfirm))
        for _ in 0..<200 where permissions.requests.isEmpty { await settle() }
        for _ in 0..<200 where model.isAsking { await settle() }
        #expect(permissions.requests == [.accessibility] && model.hasAskedSystem)

        // "Continue" has left the panel: no key asks again.
        #expect(!model.canAskSystem)
        #expect(model.handle(.commandConfirm))
        #expect(model.handle(.confirm))
        await settle()
        #expect(permissions.requests.count == 1, "once asked, nothing asks the system again")

        // Granted: ⌘O no longer leads anywhere, Return closes.
        system.trusted = true
        model.refresh()
        let opened = log.opened
        #expect(model.handle(.openSettings))
        #expect(log.opened == opened)
        #expect(model.handle(.commandConfirm))
        await settle()
        #expect(permissions.requests.count == 1)

        // The other keys of the panel are not the explanation's.
        #expect(!model.handle(.left) && !model.handle(.next))
    }

    @Test("⌘Return and ⌘O are keys of the panel; the picker leaves them alone")
    func commandKeys() {
        #expect(WindowsPanelKey(keyCode: 36, modifiers: [.command]) == .commandConfirm)
        #expect(WindowsPanelKey(keyCode: 76, modifiers: [.command]) == .commandConfirm)
        #expect(WindowsPanelKey(keyCode: 31, modifiers: [.command]) == .openSettings)
        #expect(WindowsPanelKey(keyCode: 31, modifiers: []) == nil)
        #expect(WindowsPanelKey(keyCode: 36, modifiers: [.command, .shift]) == nil)
        let picker = WindowsPickerModel(hasSeveralDisplays: false) { _ in .success(.zero) }
        var applied = 0
        picker.onApply = { _ in applied += 1; return .placed }
        #expect(!picker.handle(.commandConfirm) && !picker.handle(.openSettings))
        #expect(applied == 0)
    }

    private func settle() async {
        try? await Task.sleep(for: .milliseconds(5))
    }
}

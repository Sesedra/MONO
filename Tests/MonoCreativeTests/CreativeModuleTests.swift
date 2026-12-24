// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCore
import Testing
@testable import MonoCreative

@MainActor
@Suite("Creative · module")
struct CreativeModuleTests {
    @Test("starting asks nothing and reads nothing; stopping leaves nothing")
    func lifetime() async throws {
        let rig = try await Rig().start()
        #expect(rig.handle.isRunning && rig.permissions.requests.isEmpty && rig.screen.readCount == 0 && rig.screen.windowLists == 0)
        #expect(rig.shortcuts.handlers.count == CreativeModule.shortcuts.count)
        #expect(Set(rig.actions.actions.map(\.id)) == [
            "creative.open", "creative.pickColor", "creative.openColors", "creative.captureArea",
            "creative.captureWindow", "creative.captureDisplay", "creative.recogniseText",
        ])
        _ = await rig.handle.run(.captureDisplay)
        #expect(rig.panel.preview != nil && rig.focus.holds(.creative))
        let service = rig.service
        await rig.module.stop()
        #expect(service.isQuiescent && !rig.panel.isVisible && rig.focus.holder == nil)
        #expect(rig.shortcuts.handlers.isEmpty && rig.actions.actions.isEmpty && !rig.handle.isRunning)
        #expect(await rig.handle.run(.captureArea) == .unavailable(reason: "Creative is off"))
        await rig.module.stop()
    }

    @Test("shortcuts: unique, valid, and none that MONO or macOS already uses")
    func shortcuts() {
        let combos = CreativeModule.shortcuts.compactMap(\.defaultCombo)
        #expect(combos.count == Set(combos).count && combos.allSatisfy(\.isValidGlobalShortcut))
        // O, I, V, W, C, the arrows, Return and Delete with ⌃⌥ belong to the others.
        let taken = [31, 34, 9, 13, 8, 123, 124, 125, 126, 36, 51].map { KeyCombo(keyCode: $0, modifiers: [.control, .option]) }
        #expect(Set(taken).isDisjoint(with: combos))
        // ⇧⌘3, 4, 5 and their ⌃ variants are macOS's.
        #expect(combos.allSatisfy { !$0.modifiers.contains(.command) })
        #expect(Set(CreativeModule.shortcuts.map(\.id)).count == CreativeModule.shortcuts.count)
    }

    @Test("a mono:// address cannot read the screen: every capture declares it, and the rest take the keyboard")
    func gates() async throws {
        let rig = try await Rig().start()
        for action in rig.actions.actions {
            #expect(action.takesKeyboard && !action.isDestructive, "\(action.id)")
            #expect(action.affectsPrivacy == (action.id.contains("capture") || action.id == "creative.pickColor"), "\(action.id)")
        }
        rig.permissions.screen = .notGranted
        for id in ["creative.captureArea", "creative.captureWindow", "creative.captureDisplay"] {
            #expect(rig.actions.availability(of: id) == .permissionRequired(.screenRecording))
        }
        for id in ["creative.open", "creative.pickColor", "creative.recogniseText", "creative.openColors"] {
            #expect(rig.actions.availability(of: id) == .available, "needs no permission")
        }
        await rig.module.stop()
    }
}

@MainActor
@Suite("Creative · colour, from the command to the clipboard")
struct CreativePickTests {
    @Test("picked with a shortcut: kept, copied, published, said on the Island; no panel")
    func pick() async throws {
        let rig = try await Rig().start()
        #expect(await rig.handle.run(.pickColor).isSuccess)
        #expect(rig.library.latest?.hexDigits == "FF5C9A" && rig.pasteboard.colors == ["#FF5C9A"])
        #expect(rig.finished == [.pickedColor] && !rig.panel.isVisible && rig.activities.current?.title == "FF5C9A")
        rig.handle.settings.copiesPickedColor = false
        rig.handle.settings.showsIslandFeedback = false
        rig.activities.reset()
        _ = await rig.handle.run(.pickColor)
        #expect(rig.pasteboard.colors.count == 1 && rig.activities.current == nil)
        await rig.module.stop()
    }

    @Test("picked from the launcher: the studio opens on the colour, and says when it was outside sRGB")
    func fromLauncher() async throws {
        let rig = try await Rig().start()
        rig.sampler.result = .init(color: .init(red: 255, green: 0, blue: 0), wasClipped: true)
        rig.handle.toggle()
        #expect(rig.panel.launcher?.handle(.pick) == true)
        await rig.until { rig.panel.studio != nil }
        #expect(rig.panel.studio?.color.hexDigits == "FF0000" && rig.panel.studio?.wasClipped == true)
        // Escape in the sampler: the studio comes back as it was.
        rig.sampler.result = nil
        let studio = rig.panel.studio
        studio?.handle(.pick)
        await rig.until { rig.sampler.count == 2 && rig.panel.studio != nil }
        #expect(rig.panel.studio === studio)
        await rig.module.stop()
    }

    @Test("a colour that arrives after Creative stopped goes nowhere")
    func late() async throws {
        let rig = try await Rig().start()
        let gate = Gate()
        rig.sampler.gate = gate
        let pick = Task { await rig.handle.run(.pickColor) }
        await rig.until { rig.sampler.count == 1 }
        #expect(await rig.handle.run(.pickColor) == .unavailable(reason: "Creative is already busy on screen"))
        await rig.module.stop()
        gate.open()
        #expect(await pick.value == .cancelled)
        #expect(rig.library.history.isEmpty && rig.pasteboard.isUntouched && rig.finished.isEmpty)
    }

    @Test("the launcher imports from the clipboard on the click only")
    func importing() async throws {
        let rig = Rig()
        var asked = 0
        rig.handle.clipboardColor = { asked += 1; return asked == 1 ? nil : "#2F6FED" }
        _ = try await rig.start()
        rig.handle.toggle()
        let launcher = try #require(rig.panel.launcher)
        #expect(launcher.offersClipboard && asked == 0)
        await launcher.importFromClipboard()
        #expect(launcher.notice != nil && rig.panel.launcher === launcher)
        await launcher.importFromClipboard()
        #expect(rig.panel.studio?.color.hexDigits == "2F6FED")
        await rig.module.stop()
    }
}

@MainActor
@Suite("Creative · capture, from the command to the preview")
struct CreativeCaptureFlowTests {
    private let area = CGRect(x: 100, y: 100, width: 50, height: 40)

    private func drawing(_ rig: Rig) {
        rig.selector.act = { [area] model in
            model.pointerDown(at: CGPoint(x: area.minX, y: area.minY))
            model.pointerUp(at: CGPoint(x: area.maxX, y: area.maxY))
            model.confirm()
        }
    }

    @Test("without the permission: MONO explains, reads nothing, and asks macOS only when told to")
    func permission() async throws {
        let rig = try await Rig().start()
        rig.permissions.screen = .notGranted
        #expect(await rig.handle.run(.captureArea) == .permissionRequired(.screenRecording))
        let model = try #require(rig.panel.permission)
        #expect(rig.permissions.requests.isEmpty && rig.selector.shown == 0 && rig.screen.windowLists == 0 && rig.screen.readCount == 0)
        // Plain Return leaves without asking (QA3-64).
        model.handle(.confirm)
        #expect(rig.permissions.requests.isEmpty && !rig.panel.isVisible)
        _ = await rig.handle.run(.captureArea)
        let again = try #require(rig.panel.permission)
        await again.askSystem()
        await again.askSystem()
        #expect(rig.permissions.requests == [.screenRecording] && !again.isGranted && !again.canAskSystem)
        // Granted in System Settings: seen when the panel comes back.
        rig.permissions.screen = .granted
        rig.panel.onApplicationChange?()
        #expect(again.isGranted && rig.handle.permission == .granted)
        await rig.module.stop()
    }

    @Test("an area: chosen, read once, shown; nothing leaves before an act")
    func areaCapture() async throws {
        let rig = try await Rig().start()
        drawing(rig)
        rig.handle.settings.capturesPointer = true
        #expect(await rig.handle.run(.captureArea).isSuccess)
        #expect(rig.screen.pieces.count == 1 && rig.screen.pieces[0].pixelSize == CGSize(width: 100, height: 80))
        #expect(rig.screen.pointers == [true] && !rig.selector.isShown)
        let preview = try #require(rig.panel.preview)
        #expect(preview.image.scale == 2 && preview.image.pointSize == area.size)
        #expect(rig.pasteboard.isUntouched && rig.finished == [.captured])
        #expect(rig.store.allKeys().allSatisfy { !$0.contains("capture") || $0 == "creative.capturesPointer" })
        await rig.module.stop()
    }

    @Test("across two displays: two reads, one image")
    func twoDisplays() async throws {
        let rig = try await Rig().start()
        rig.screen.displayList = [Displays.retina, Displays.external]
        rig.selector.act = { model in
            model.pointerDown(at: CGPoint(x: 900, y: 200))
            model.pointerUp(at: CGPoint(x: 1200, y: 300))
            model.confirm()
        }
        _ = await rig.handle.run(.captureArea)
        #expect(rig.screen.pieces.map(\.displayID) == [1, 2])
        #expect(rig.panel.preview?.image.pixelSize == CGSize(width: 600, height: 200))
        await rig.module.stop()
    }

    @Test("a display: at once when it is alone, chosen when there are several")
    func display() async throws {
        let rig = try await Rig().start()
        _ = await rig.handle.run(.captureDisplay)
        #expect(rig.selector.shown == 0 && rig.panel.preview?.image.pixelSize == CGSize(width: 2000, height: 1200))
        rig.screen.displayList = [Displays.retina, Displays.external]
        rig.selector.act = { $0.handle(.next); $0.handle(.confirm) }
        _ = await rig.handle.run(.captureDisplay)
        #expect(rig.selector.shown == 1 && rig.screen.pieces.last?.displayID == 2)
        await rig.module.stop()
    }

    @Test("a window, and a window that is gone")
    func window() async throws {
        let rig = try await Rig().start()
        rig.screen.windowList = [CaptureWindow(id: 7, applicationName: "A", frame: CGRect(x: 0, y: 0, width: 200, height: 200))]
        rig.selector.act = { $0.confirm() }
        _ = await rig.handle.run(.captureWindow)
        #expect(rig.screen.windowReads == [7] && rig.panel.preview?.image.origin == .capture(.window))
        // Closed between the choice and the reading.
        rig.service.dismissAll()
        rig.selector.act = { model in
            rig.screen.error = .targetGone
            model.confirm()
        }
        guard case .failed = await rig.handle.run(.captureWindow) else { Issue.record("a window that is gone is a failure"); return }
        #expect(rig.panel.failure != nil)
        // No window at all: the selection stays, and something else can be chosen.
        rig.screen.error = nil
        rig.screen.windowList = []
        rig.selector.act = { model in
            model.confirm()
            model.handle(.target(.display))
            model.confirm()
        }
        #expect(await rig.handle.run(.captureWindow).isSuccess)
        #expect(rig.panel.preview?.image.origin == .capture(.display))
        await rig.module.stop()
    }

    @Test("Escape: nothing is read, no panel, the Island says it once")
    func cancelled() async throws {
        let rig = try await Rig().start()
        rig.selector.act = { $0.handle(.cancel) }
        #expect(await rig.handle.run(.captureArea) == .cancelled)
        #expect(rig.screen.readCount == 0 && !rig.panel.isVisible && rig.focus.holder == nil)
        #expect(rig.activities.current?.title == "Capture cancelled" && rig.service.isOperating == false)
        await rig.module.stop()
    }

    @Test("withdrawn while running: explained as such; another error offers to try again and logs a number")
    func revoked() async throws {
        let rig = try await Rig().start()
        rig.screen.error = .permissionMissing
        #expect(await rig.handle.run(.captureDisplay) == .permissionRequired(.screenRecording))
        #expect(rig.panel.permission?.wasRevoked == true && rig.permissions.requests.isEmpty)
        rig.screen.error = .system(-3811)
        _ = await rig.handle.run(.captureDisplay)
        #expect(rig.log == ["capture failed: -3811"])
        rig.screen.error = nil
        rig.panel.failure?.handle(.confirm)
        await rig.until { rig.panel.preview != nil }
        #expect(rig.panel.preview != nil)
        await rig.module.stop()
    }

    @Test("a display unplugged, another surface, sleep and stop each end the selection")
    func interrupted() async throws {
        let rig = try await Rig().start()
        let endings: [@MainActor (Rig) async -> Void] = [
            { $0.selector.onDisplayChange?() },
            { $0.focus.acquire(.command, owner: .command) {}; $0.focus.release(.command) },
            { await $0.module.suspend(); await $0.module.resume() },
            { await $0.module.stop() },
        ]
        for end in endings {
            let before = rig.selector.shown
            let capture = Task { await rig.handle.run(.captureArea) }
            await rig.until { rig.selector.shown == before + 1 }
            await end(rig)
            #expect(await capture.value == .cancelled)
            #expect(!rig.selector.isShown && rig.screen.readCount == 0)
        }
    }

    @Test("an image that arrives after the stop is dropped")
    func lateImage() async throws {
        let rig = try await Rig().start()
        let gate = Gate()
        rig.screen.gate = gate
        let capture = Task { await rig.handle.run(.captureDisplay) }
        await rig.until { rig.screen.readCount == 1 }
        await rig.module.stop()
        gate.open()
        #expect(await capture.value == .cancelled)
        #expect(!rig.panel.isVisible && rig.finished.isEmpty)
    }

    @Test("the capture is released when the preview closes")
    func released() async throws {
        let rig = try await Rig().start()
        _ = await rig.handle.run(.captureDisplay)
        weak var model = rig.panel.preview
        #expect(model != nil)
        rig.panel.preview?.handle(.cancel)
        await rig.until { model == nil }
        #expect(model == nil && !rig.panel.isVisible)
        await rig.module.stop()
    }

    @Test("work not kept survives: another surface, a cancelled capture, the studio opened over it")
    func unsavedWork() async throws {
        let rig = try await Rig().start()
        _ = await rig.handle.run(.captureDisplay)
        let preview = try #require(rig.panel.preview)
        // The palette takes the keyboard: the preview stays, without it.
        rig.focus.acquire(.command, owner: .command) {}
        #expect(rig.panel.preview === preview && rig.focus.holds(.command))
        rig.focus.release(.command)
        rig.panel.onBecomeKey?()
        #expect(rig.focus.holds(.creative))
        rig.selector.act = { $0.cancel() }
        _ = await rig.handle.run(.captureArea)
        #expect(rig.panel.preview === preview)
        rig.handle.showStudio()
        rig.panel.studio?.handle(.cancel)
        #expect(rig.panel.preview === preview)
        rig.permissions.screen = .notGranted
        _ = await rig.handle.run(.captureArea)
        rig.panel.permission?.handle(.cancel)
        #expect(rig.panel.preview === preview)
        // The shortcut of the launcher brings it forward.
        rig.handle.toggle()
        #expect(rig.panel.preview === preview)
        preview.handle(.back)
        #expect(rig.panel.launcher != nil)
        rig.panel.launcher?.handle(.cancel)
        #expect(!rig.panel.isVisible, "left by the way back: dropped")
        await rig.module.stop()
    }

    @Test("a second capture does not throw the first away: it waits underneath")
    func secondCapture() async throws {
        let rig = try await Rig().start()
        _ = await rig.handle.run(.captureDisplay)
        let first = try #require(rig.panel.preview)
        _ = await rig.handle.run(.captureDisplay)
        let second = try #require(rig.panel.preview)
        #expect(second !== first)
        second.handle(.cancel)
        #expect(rig.panel.preview === first)
        await rig.module.stop()
    }

    @Test("sleep during a selection ends it and gives the unsaved capture back")
    func sleepDuringSelection() async throws {
        let rig = try await Rig().start()
        _ = await rig.handle.run(.captureDisplay)
        let first = try #require(rig.panel.preview)
        rig.selector.act = { _ in Task { await rig.module.suspend() } }
        _ = await rig.handle.run(.captureArea)
        #expect(rig.panel.preview === first)
        await rig.module.stop()
    }

    @Test("from the capture to its text and back")
    func toText() async throws {
        let rig = try await Rig().start()
        _ = await rig.handle.run(.captureDisplay)
        let preview = rig.panel.preview
        preview?.handle(.recognise)
        await rig.until { rig.panel.text?.phase == .done }
        #expect(rig.panel.text?.text == "One\nTwo" && rig.finished == [.captured, .recognisedText])
        rig.panel.text?.copy()
        #expect(rig.pasteboard.texts == ["One\nTwo"] && rig.pasteboard.colors.isEmpty)
        #expect(rig.activities.current?.title == "Text copied" && rig.activities.current?.value?.contains("2") == true)
        rig.panel.text?.handle(.back)
        #expect(rig.panel.preview === preview)
        await rig.module.stop()
    }

    @Test("a capture asked from the text view goes to the text")
    func captureForText() async throws {
        let rig = try await Rig().start()
        drawing(rig)
        _ = await rig.handle.run(.recogniseText)
        #expect(rig.panel.text?.phase == .ready)
        rig.panel.text?.handle(.capture)
        await rig.until { rig.panel.text?.phase == .done }
        #expect(rig.panel.text?.image?.pointSize == area.size)
        await rig.module.stop()
    }

    @Test("the launcher closes when the user turns elsewhere; a second press closes it too")
    func launcher() async throws {
        let rig = try await Rig().start()
        rig.handle.toggle()
        rig.panel.onResignKey?()
        #expect(!rig.panel.isVisible && rig.focus.holder == nil)
        rig.handle.toggle()
        rig.handle.toggle()
        #expect(!rig.panel.isVisible)
        await rig.module.suspend()
        #expect(rig.handle.toggle() == .unavailable(reason: "Creative is paused"))
        await rig.module.resume()
        #expect(rig.handle.toggle().isSuccess)
        await rig.module.stop()
    }
}

@MainActor
@Suite("Creative · what is written on the pasteboard")
struct CreativePasteboardTests {
    @Test("captures and texts carry the two markers; a colour is an ordinary copy")
    func markers() {
        let board = NSPasteboard(name: .init("mono.test.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let writer = CreativePasteboard(board)
        writer.copyPrivateImage(Data([1, 2, 3]))
        #expect(board.data(forType: .png) == Data([1, 2, 3]))
        for marker in CreativePasteboard.privateMarkers { #expect(board.types?.contains(.init(marker)) == true) }
        writer.copyPrivateText("x")
        #expect(board.string(forType: .string) == "x" && board.data(forType: .png) == nil)
        for marker in CreativePasteboard.privateMarkers { #expect(board.types?.contains(.init(marker)) == true) }
        writer.copyColor("#FF5C9A")
        #expect(board.string(forType: .string) == "#FF5C9A")
        for marker in CreativePasteboard.privateMarkers { #expect(board.types?.contains(.init(marker)) == false) }
    }

    @Test("the panel stays on the display and does not jump when its content grows")
    func layout() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 860)
        let frame = CreativePanelLayout.windowFrame(contentSize: CGSize(width: 480, height: 300), in: screen)
        #expect(abs(frame.midX - 720) <= 1)
        let grown = CreativePanelLayout.resized(frame, contentSize: CGSize(width: 680, height: 420), in: screen)
        #expect(grown.maxY == frame.maxY && abs(grown.midX - frame.midX) <= 1)
        let huge = CreativePanelLayout.windowFrame(contentSize: CGSize(width: 480, height: 2_000), in: screen)
        #expect(huge.maxY <= screen.maxY + CreativePanelLayout.shadowMargin, "the header stays in reach")
    }
}

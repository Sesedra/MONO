// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCore
import Testing
import UniformTypeIdentifiers
@testable import MonoShelf

@MainActor
@Suite("Shelf module: registration and lifetime")
struct ShelfModuleTests {
    let rig = ShelfRig()

    @Test func isInTheCatalogue() {
        #expect(ModuleCatalog.all.contains { $0.id == .shelf })
    }

    @Test("start registers one shortcut and three actions, and shows nothing")
    func start() async throws {
        try await rig.start()
        #expect(rig.handle.isRunning)
        #expect(rig.panel.shows == 0)
        let shortcut = try #require(rig.shortcuts.registered[.toggleShelf]?.definition)
        #expect(shortcut.defaultCombo == KeyCombo(keyCode: 1, modifiers: [.control, .option]))
        #expect(shortcut.defaultCombo?.isValidGlobalShortcut == true)
        #expect(Set(rig.actions.actions.map(\.id)) == ["shelf.toggle", "shelf.clear", "shelf.addFiles"])
        for action in rig.actions.actions {
            #expect(action.owner == .shelf && !action.affectsPrivacy)
            #expect(NSImage(systemSymbolName: action.symbolName, accessibilityDescription: nil) != nil)
        }
        #expect(rig.actions.action("shelf.clear")?.isDestructive == true)
        #expect(rig.actions.action("shelf.clear")?.confirmsItself == false)
        #expect(rig.actions.action("shelf.toggle")?.takesKeyboard == true)
    }

    @Test("stop leaves no action, shortcut, panel, focus or task, and is idempotent")
    func stop() async throws {
        try await rig.start()
        _ = await rig.handle.add(urls: rig.originals("a.txt"))
        rig.handle.showPanel()
        weak let service = rig.service
        await rig.stop()
        #expect(rig.actions.actions.isEmpty && rig.shortcuts.registered.isEmpty)
        #expect(rig.panel.hides == [false] && rig.focus.holder == nil)
        #expect(!rig.handle.isRunning && rig.handle.items.isEmpty)
        #expect(rig.settings.onPersistenceChange == nil)
        try await waitUntil { service == nil }
        await rig.stop()
        rig.handle.togglePanel()
        rig.handle.clear()
        #expect(!rig.handle.isPanelVisible)
    }

    @Test("the scope alone also brings everything down")
    func scope() async throws {
        try await rig.start()
        rig.handle.showPanel()
        rig.scope.cancelAll()
        #expect(!rig.handle.isRunning && rig.panel.hides.count == 1)
    }

    @Test("a folder that cannot be made fails the start")
    func failure() async throws {
        rig.temporary.file("MONO")
        await #expect(throws: (any Error).self) { try await rig.start() }
        #expect(!rig.handle.isRunning && rig.actions.actions.isEmpty)
    }

    @Test("clear is unavailable on an empty Shelf, and can be undone")
    func clearAction() async throws {
        try await rig.start()
        #expect(rig.actions.availability(of: "shelf.clear") == .unavailable(reason: "The Shelf is empty"))
        _ = await rig.handle.add(urls: rig.originals("a.txt", "b.txt"))
        #expect(await rig.actions.run("shelf.clear").isSuccess)
        #expect(rig.handle.itemCount == 0)
        #expect(rig.handle.undoRemoval() && rig.handle.itemCount == 2)
    }

    @Test("choosing files adds them; cancelling is a cancellation")
    func addFiles() async throws {
        try await rig.start()
        #expect(await rig.actions.run("shelf.addFiles") == .cancelled)
        rig.chosen = rig.originals("a.txt")
        #expect(await rig.actions.run("shelf.addFiles").isSuccess)
        #expect(rig.handle.itemCount == 1)
        #expect(await rig.actions.run("shelf.addFiles") == .failed(message: "Nothing could be added to the Shelf"))
    }

    @Test("the Island is told a count, never a name; not while the Shelf is on screen, nor when turned off")
    func activity() async throws {
        rig.activities.attachPresenter()
        try await rig.start()
        _ = await rig.handle.add(urls: rig.originals("secret plan.txt"))
        let shown = try #require(rig.activities.current)
        #expect(shown.title == "Added to Shelf" && shown.value == "1" && shown.kind == .transfer)
        rig.activities.finishCurrent(shown.id)
        rig.handle.showPanel()
        _ = await rig.handle.add(urls: rig.originals("b.txt"))
        #expect(rig.activities.current == nil)
        rig.handle.hidePanel()
        rig.settings.showsIslandFeedback = false
        _ = await rig.handle.add(urls: rig.originals("c.txt"))
        #expect(rig.activities.current == nil)
    }

    @Test("settings persist, with their defaults")
    func settings() {
        #expect(rig.settings.keepsItems && rig.settings.afterDragOut == .keep && rig.settings.acceptsIslandDrops)
        #expect(!rig.settings.showsNamesOnIsland)
        rig.settings.keepsItems = false
        rig.settings.afterDragOut = .remove
        rig.settings.maxItems = 25
        let again = ShelfSettings(store: rig.preferences)
        #expect(!again.keepsItems && again.afterDragOut == .remove && again.maxItems == 25)
        #expect(rig.preferences.allKeys().allSatisfy { $0.hasPrefix("shelf.") })
    }

    @Test("every glyph exists, and kinds are told apart")
    func kinds() {
        for kind in ShelfItemKind.allCases {
            #expect(NSImage(systemSymbolName: kind.symbolName, accessibilityDescription: nil) != nil, "\(kind)")
        }
        func kind(_ ext: String) -> ShelfItemKind { ShelfItemKind(contentType: UTType(filenameExtension: ext), isDirectory: false) }
        #expect(kind("pdf") == .document && kind("txt") == .document && kind("swift") == .document)
        #expect(kind("png") == .image && kind("mov") == .video && kind("mp3") == .audio)
        #expect(kind("zip") == .archive && kind("dmg") == .archive)
        #expect(ShelfItemKind(contentType: .application, isDirectory: true) == .application)
        #expect(ShelfItemKind(contentType: .folder, isDirectory: true) == .folder)
        #expect(ShelfItemKind(contentType: nil, isDirectory: false) == .other)
    }

    @Test("names: unique without regard to case, sanitised, bounded")
    func names() {
        #expect(ShelfNames.unique("a.png", taken: []) == "a.png")
        #expect(ShelfNames.unique("A.png", taken: ["a.PNG", "a 2.png"]) == "A 3.png")
        #expect(ShelfNames.unique("Folder", taken: ["Folder"]) == "Folder 2")
        #expect(ShelfNames.sanitised("../a/b:c\n.txt") == "-a-b-c.txt")
        #expect(ShelfNames.sanitised("...") == "File" && ShelfNames.sanitised("") == "File")
        let long = ShelfNames.sanitised(String(repeating: "é", count: 400) + ".png")
        #expect(long.utf8.count <= 210 && long.hasSuffix(".png"))
        #expect(ShelfStore.fileName("Meeting v1.2", type: .png) == "Meeting v1.2.png")
        #expect(ShelfStore.fileName("photo.jpeg", type: .jpeg) == "photo.jpeg")
        #expect(ShelfStore.fileName("photo.tiff", type: .png) == "photo.png")
    }
}

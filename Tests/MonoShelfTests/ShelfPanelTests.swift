// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCore
import MonoDesignSystem
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import MonoShelf

@Suite("Shelf: selection")
struct ShelfSelectionTests {
    let ids = (0..<7).map { _ in UUID() }

    @Test("one, several, a range, all")
    func choosing() {
        var selection = ShelfSelection()
        selection.select(only: ids[2])
        selection.extend(to: ids[4], order: ids)
        #expect(selection.ids == Set(ids[2...4]))
        // The range turns around its anchor.
        selection.extend(to: ids[0], order: ids)
        #expect(selection.ids == Set(ids[0...2]))
        selection.toggle(ids[6])
        #expect(selection.ids.count == 4 && selection.cursor == ids[6])
        selection.toggle(ids[6])
        #expect(selection.ids.count == 3)
        selection.selectAll(ids)
        #expect(selection.ids == Set(ids))
    }

    @Test("arrows: from nothing, along a line, across lines, never past an end")
    func arrows() {
        var selection = ShelfSelection()
        selection.move(by: 1, extending: false, order: ids)
        #expect(selection.ids == [ids[0]])
        selection.move(by: -1, extending: false, order: ids)
        selection.move(by: -3, extending: false, order: ids)
        #expect(selection.ids == [ids[0]])
        selection.move(by: 3, extending: true, order: ids)
        #expect(selection.ids == Set(ids[0...3]))
        selection.move(by: 3, extending: false, order: ids)
        selection.move(by: 3, extending: false, order: ids)
        #expect(selection.ids == [ids[6]])
        selection.move(by: 1, extending: false, order: [])
        #expect(selection.ids == [ids[6]])
    }

    @Test("after a removal the keyboard goes to the item that took the place")
    func pruning() {
        var selection = ShelfSelection()
        selection.select(only: ids[2])
        var rest = ids
        rest.remove(at: 2)
        selection.prune(rest, previous: ids)
        #expect(selection.ids == [ids[3]])
        selection.prune([], previous: rest)
        #expect(selection == ShelfSelection())
    }
}

@Suite("Shelf: keys")
struct ShelfPanelKeyTests {
    @Test("the keys and what they ask")
    func keys() {
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], _ characters: String = "") -> ShelfPanelKey? {
            ShelfPanelKey(keyCode: code, characters: characters, modifiers: flags)
        }
        #expect(key(126) == .move(.up, extending: false))
        #expect(key(124, .shift) == .move(.right, extending: true))
        #expect(key(125, .option) == .shift(.down))
        #expect(key(123, .command) == nil)
        #expect(key(53) == .close && key(36) == .open && key(49) == .quickLook && key(48) == .tab)
        #expect(key(51) == .remove && key(51, .command) == .remove && key(117) == .remove)
        #expect(key(51, [.command, .shift]) == .clear)
        // By character, wherever the letter is on the keyboard; Caps Lock does not matter.
        #expect(key(12, [.command, .capsLock], "A") == .selectAll)
        for (character, expected) in ["c": .copy, "v": .paste, "r": .reveal, "z": .undo, "o": .addFiles] as [String: ShelfPanelKey] {
            #expect(key(0, .command, character) == expected)
        }
        #expect(key(0, [], "a") == nil && key(0, [.command, .option], "a") == nil)
    }
}

@MainActor
@Suite("Shelf: panel")
struct ShelfPanelModelTests {
    let rig = ShelfRig()

    private func open(_ names: [String]) async throws -> ShelfPanelModel {
        try await rig.start()
        _ = await rig.handle.add(urls: names.map { rig.temporary.file("Originals/\($0)") })
        rig.handle.showPanel()
        await rig.service.refreshed()
        return rig.service.panelModel!
    }

    @Test("a pressed item of the selection stays chosen for a drag; the release alone chooses it")
    func clicks() async throws {
        let model = try await open(["a", "b", "c"])
        let ids = model.items.map(\.id)
        model.click(ids[0], modifiers: [], isDown: true)
        model.click(ids[0], modifiers: [], isDown: false)
        model.click(ids[2], modifiers: .shift, isDown: true)
        #expect(model.selection.ids.count == 3)
        model.click(ids[1], modifiers: [], isDown: true)
        #expect(model.selection.ids.count == 3)
        #expect(model.dragEntries(model.targets(of: ids[1]), frame: CGRect(x: 0, y: 0, width: 100, height: 90)).map(\.id) == ids)
        model.click(ids[1], modifiers: [], isDown: false)
        #expect(model.selection.ids == [ids[1]])
        #expect(model.targets(of: ids[0]) == [ids[0]])
    }

    @Test("commands act on the selection, in the order of the Shelf")
    func commands() async throws {
        let model = try await open(["a", "b", "c"])
        _ = model.handle(.selectAll)
        _ = model.handle(.open)
        _ = model.handle(.reveal)
        _ = model.handle(.copy)
        for urls in [rig.opened, rig.revealed, rig.copied] { #expect(urls.map { $0.map(\.lastPathComponent) } == [["a", "b", "c"]]) }
        _ = model.handle(.remove)
        #expect(model.items.isEmpty && model.offersUndo)
        _ = model.handle(.undo)
        #expect(model.items.count == 3 && !model.offersUndo)
    }

    @Test("a missing original: nothing is opened, the panel says why and offers the way out")
    func missing() async throws {
        let model = try await open(["a", "b"])
        try FileManager.default.removeItem(at: rig.temporary.url.appendingPathComponent("Originals/a"))
        await rig.service.refreshed()
        _ = model.handle(.move(.right, extending: false))
        #expect(model.problem?.status == .missing)
        _ = model.handle(.open)
        #expect(rig.opened.isEmpty && model.notice != nil)
        #expect(model.dragEntries([model.items[0].id], frame: .zero).isEmpty)
        rig.chosen = [rig.temporary.file("Originals/found")]
        await rig.service.locate(model.items[0].id)
        #expect(model.items.map(\.name) == ["found", "b"])
    }

    @Test("clearing asks first: Return confirms, any other key backs out")
    func clearing() async throws {
        let model = try await open(["a", "b"])
        _ = model.handle(.clear)
        #expect(model.isConfirmingClear)
        #expect(model.handle(.close))
        #expect(!model.isConfirmingClear && model.items.count == 2 && rig.handle.isPanelVisible)
        _ = model.handle(.clear)
        _ = model.handle(.open)
        #expect(model.items.isEmpty && model.offersUndo)
        // Nothing to ask about an empty Shelf.
        model.askToClear()
        #expect(!model.isConfirmingClear)
    }

    @Test("Tab gives Space and Return to the buttons; an arrow takes them back")
    func tab() async throws {
        let model = try await open(["a"])
        _ = model.handle(.move(.right, extending: false))
        #expect(!model.handle(.tab))
        #expect(!model.handle(.open) && !model.handle(.quickLook))
        _ = model.handle(.move(.right, extending: false))
        #expect(model.handle(.open))
        #expect(rig.opened.count == 1)
    }

    @Test("rows change places by pointer and by keyboard")
    func reorder() async throws {
        let model = try await open(["a", "b", "c", "d"])
        func names() -> [String] { model.items.map(\.name) }
        func id(_ name: String) -> UUID { model.items.first { $0.name == name }!.id }
        model.dropRows([id("a")], on: id("c"), .after)
        #expect(names() == ["b", "c", "a", "d"])
        model.dropRows([id("d")], on: id("b"), .before)
        #expect(names() == ["d", "b", "c", "a"])
        model.click(id("b"), modifiers: [], isDown: true)
        _ = model.handle(.shift(.right))
        #expect(names() == ["d", "c", "b", "a"])
        _ = model.handle(.shift(.left))
        _ = model.handle(.shift(.left))
        _ = model.handle(.shift(.left))
        #expect(names() == ["b", "d", "c", "a"])
        _ = model.handle(.shift(.down))
        #expect(names() == ["d", "c", "a", "b"])
    }

    @Test("paste, for someone who does not drag; a refusal is said")
    func paste() async throws {
        let model = try await open([])
        rig.pasted = ShelfDropPayload(urls: [rig.temporary.file("Originals/x")])
        _ = model.handle(.paste)
        try await waitUntil { model.items.count == 1 }
        rig.pasted = ShelfDropPayload()
        _ = model.handle(.paste)
        try await waitUntil { model.notice != nil }
    }

    @Test("few items are tiles, many are rows")
    func layout() async throws {
        let model = try await open((1...12).map(String.init))
        #expect(model.layout == .grid)
        _ = await rig.handle.add(urls: [rig.temporary.file("Originals/13")])
        #expect(model.layout == .list)
    }

    @Test("reading text is offered on one image, and only if something reads it")
    func readText() async throws {
        let model = try await open(["a.png", "b.txt"])
        let ids = model.items.map(\.id)
        #expect(!model.canRecogniseText([ids[0]]))
        var read: [URL] = []
        rig.handle.recogniseText = { read.append($0) }
        #expect(model.canRecogniseText([ids[0]]) && !model.canRecogniseText([ids[1]]) && !model.canRecogniseText(Set(ids)))
        model.recogniseText([ids[0]])
        #expect(read.map(\.lastPathComponent) == ["a.png"])
    }

    @Test("an item taken by another application stays, or goes if the user chose so; a cancelled drag changes nothing")
    func afterDragOut() async throws {
        let model = try await open(["a", "b"])
        let ids = model.items.map(\.id)
        model.dragBegan([ids[0]])
        model.dragEnded([ids[0]], isAccepted: true)
        #expect(model.items.count == 2)
        rig.settings.afterDragOut = .remove
        model.dragEnded([ids[0]], isAccepted: false)
        #expect(model.items.count == 2)
        model.dragEnded([ids[0]], isAccepted: true)
        #expect(model.items.map(\.id) == [ids[1]] && model.offersUndo)
        #expect(exists(rig.temporary.url.appendingPathComponent("Originals/a")))
    }

    // MARK: The keyboard between MONO's surfaces

    @Test("the Shelf stays when another application is clicked, and gives the keyboard up")
    func staysOpen() async throws {
        _ = try await open(["a"])
        #expect(rig.focus.holds(.shelf))
        rig.panel.onKeyChange?(false)
        #expect(rig.handle.isPanelVisible && rig.focus.holder == nil)
        // The shortcut first brings the keyboard back, then closes.
        rig.handle.togglePanel()
        #expect(rig.panel.shows == 2 && rig.focus.holds(.shelf))
        rig.handle.togglePanel()
        #expect(!rig.handle.isPanelVisible && rig.panel.hides == [true] && rig.focus.holder == nil)
    }

    @Test("another surface of MONO that takes the keyboard replaces the Shelf")
    func yields() async throws {
        _ = try await open(["a"])
        rig.focus.acquire(.command) {}
        #expect(!rig.handle.isPanelVisible && rig.panel.hides == [false])
        #expect(rig.focus.holds(.command))
    }

    @Test("where the panel goes: near the trailing top corner, inside the screen, same top when it grows")
    func geometry() {
        let screen = CGRect(x: 100, y: 50, width: 1400, height: 850)
        let margin = ShelfPanelLayout.shadowMargin
        let frame = ShelfPanelLayout.windowFrame(contentSize: CGSize(width: 420, height: 400), in: screen)
        #expect(frame.maxX - margin == screen.maxX - ShelfPanelLayout.edgeInset)
        #expect(frame.maxY - margin == screen.maxY - ShelfPanelLayout.edgeInset)
        let taller = ShelfPanelLayout.resized(frame, contentSize: CGSize(width: 420, height: 600), in: screen)
        #expect(taller.maxY == frame.maxY && taller.height == 600 + margin * 2)
        let outside = ShelfPanelLayout.resized(
            CGRect(x: 5000, y: -900, width: 484, height: 464), contentSize: CGSize(width: 420, height: 400), in: screen
        )
        #expect(screen.contains(outside.insetBy(dx: margin, dy: margin)))
    }
}

@MainActor
func waitUntil(_ condition: @MainActor () -> Bool) async throws {
    for _ in 0..<1000 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    #expect(condition())
}

@MainActor
@Suite("Shelf: thumbnails")
struct ShelfThumbnailTests {
    private func item(_ name: String) -> ShelfItem {
        ShelfItem(name: name, kind: .image, byteCount: 1, source: .original(bookmark: Data()), addedAt: Date())
    }

    @Test("the cache is bounded and forgets the least recently used")
    func bounded() {
        let cache = ShelfThumbnailCache(source: NoThumbnails(), capacity: 3)
        let items = (0..<5).map { item("\($0)") }
        for item in items { cache.store(NSImage(size: NSSize(width: 1, height: 1)), for: ShelfThumbnailCache.key(item)) }
        #expect(cache.count == 3)
        #expect(cache.cached(items[0]) == nil && cache.cached(items[4]) != nil)
        cache.removeAll()
        #expect(cache.count == 0)
    }

    @Test("the system draws a real image from a temporary file")
    func quickLook() async throws {
        let temporary = TemporaryFolder()
        let url = temporary.url.appendingPathComponent("a.png")
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 300, pixelsHigh: 200, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        try rep.representation(using: .png, properties: [:])!.write(to: url)
        let image = try #require(await QuickLookThumbnailer().image(for: url, side: 128, scale: 1))
        #expect(image.width <= 128 && image.width > 32)
    }
}

/// The real view tree in a window that is never shown.
@MainActor
@Suite("Shelf: what a click and a drag meet")
struct ShelfHitTests {
    @Test("tiles and the pile get the pointer; a drag from outside finds the drop view above them")
    func hits() async throws {
        let rig = ShelfRig()
        try await rig.start()
        _ = await rig.handle.add(urls: ["a", "b", "c", "d"].map { rig.temporary.file("Originals/\($0)") })
        rig.handle.showPanel()
        let model = try #require(rig.service.panelModel)
        var resized: [CGSize] = []
        let (host, size) = ShelfPanelController.makeHost(
            model: model, motion: .system, transparency: .system, onResize: { resized.append($0) }
        )
        #expect(size.width == 420 && size.height > 300)
        let margin = ShelfPanelLayout.shadowMargin
        host.frame = NSRect(x: 0, y: 0, width: size.width + margin * 2, height: size.height + margin * 2)
        let receiver = ShelfDropReceiver(capacity: { (10, 50) }, accept: { rig.service.accept($0) })
        let target = ShelfDropTargetView(receiver: receiver, content: host)
        let window = NSWindow(contentRect: target.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = target
        try await Task.sleep(for: .milliseconds(200))
        target.layoutSubtreeIfNeeded()

        /// `y` from the top of the panel, as the design reads.
        func hit(_ x: CGFloat, _ y: CGFloat) -> NSView? { target.hitTest(NSPoint(x: margin + x, y: margin + size.height - y)) }
        let firstTile = try #require(hit(75, 12 + 30 + 10 + 108 + 10 + 50) as? ShelfPointerView)
        #expect(firstTile.area.dragEntries(firstTile.bounds).map(\.id) == [model.items[0].id])
        #expect(firstTile.registeredDraggedTypes == [ShelfDragPasteboard.itemType])
        let pile = try #require(hit(size.width - 80, 12 + 30 + 10 + 54) as? ShelfPointerView)
        #expect(pile.area.dragEntries(pile.bounds).count == 4)
        // Between the views under the pointer and the drop view, nothing
        // else is registered for files.
        var view: NSView? = firstTile
        while let current = view, current !== target {
            #expect(!current.registeredDraggedTypes.contains(.fileURL))
            view = current.superview
        }
        #expect(view === target)
        // The window follows the content: a question makes the panel taller,
        // and says so.
        model.askToClear()
        try await waitUntil { resized.last.map { $0.height > size.height } ?? false }
        window.contentView = nil
    }
}

@MainActor
@Suite("Shelf: motion")
struct ShelfMotionTests {
    @Test("the light breathes only in a window, never with Reduce Motion, and in the render server")
    func light() {
        let view = ShelfBreathingLight.Light()
        view.breathes = true
        #expect(view.light.animationKeys() == nil)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 50, height: 50), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        #expect(view.light.animationKeys() == [ShelfBreathingLight.Light.key])
        // Without end, so at a modest rate.
        #expect(view.light.animation(forKey: ShelfBreathingLight.Light.key)?.preferredFrameRateRange == MonoFrameRate.loop.range)
        view.breathes = false
        #expect((view.light.animationKeys() ?? []).isEmpty)
        view.breathes = true
        window.contentView = nil
        #expect((view.light.animationKeys() ?? []).isEmpty)
    }
}

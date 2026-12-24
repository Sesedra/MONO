// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import MonoShelf

/// Real pasteboards with names of their own, never the general one. The drag
/// around them is a stand-in: a real one needs a hand.
@MainActor
@Suite("Shelf: drops and drags")
struct ShelfDropTests {
    let rig = ShelfRig()

    private func pasteboard(_ objects: [any NSPasteboardWriting]) -> NSPasteboard { FakeDrag(objects).pasteboard }

    @Test("files on a pasteboard are read as files, several at once")
    func files() {
        let urls = rig.originals("a.txt", "b c é.png")
        let payload = ShelfDropPayload.read(pasteboard(urls.map { $0 as NSURL }))
        #expect(payload.urls.map(\.path) == urls.map(\.path))
        #expect(payload.promises.isEmpty && payload.contents.isEmpty)
    }

    @Test("an image from a page is read once: the promise when there is one, the image otherwise")
    func images() {
        let page = NSPasteboardItem()
        page.setString("https://example.com/cat.png", forType: .URL)
        page.setData(ShelfRig.png, forType: .png)
        page.setData(ShelfRig.png, forType: .tiff)
        let payload = ShelfDropPayload.read(pasteboard([page]))
        #expect(payload.urls.isEmpty && payload.contents.count == 1)
        #expect(payload.contents.first?.type == .png)

        let provider = NSFilePromiseProvider(fileType: UTType.png.identifier, delegate: PromiseDelegate.shared)
        let promised = ShelfDropPayload.read(pasteboard([provider]))
        #expect(promised.promises.count == 1 && promised.contents.isEmpty)
    }

    @Test("a link or text is refused before the drop, and says so")
    func refused() {
        let receiver = ShelfDropReceiver(capacity: { (5, 100) }, accept: { _ in Task { ShelfAddReport() } })
        for drag in [FakeDrag(["some text" as NSString]), FakeDrag([URL(string: "https://example.com")! as NSURL])] {
            #expect(receiver.update(drag) == [])
            #expect(receiver.state == .refused)
            #expect(!receiver.perform(drag))
            drag.release()
        }
    }

    @Test("what the panel answers: how many, no room, nothing while the Shelf is off")
    func states() {
        var capacity: (room: Int, limit: Int)? = (5, 100)
        var states: [ShelfDropState] = []
        let receiver = ShelfDropReceiver(capacity: { capacity }, accept: { _ in Task { ShelfAddReport() } })
        receiver.onStateChange = { states.append($0) }
        let drag = FakeDrag(rig.originals("a", "b", "c").map { $0 as NSURL })
        #expect(receiver.update(drag) == .copy)
        #expect(receiver.update(drag) == .copy)
        receiver.leave()
        capacity = (0, 100)
        #expect(receiver.update(drag) == [])
        capacity = nil
        #expect(receiver.update(drag) == [])
        #expect(states == [.ready(count: 3), .idle, .full(count: 3, limit: 100), .idle])
        drag.release()
    }

    @Test("a source is never told to move or delete")
    func incomingOperation() {
        #expect(ShelfDropReceiver.operation(for: [.move, .copy, .link]) == .copy)
        #expect(ShelfDropReceiver.operation(for: [.move, .link]) == .link)
        #expect(ShelfDropReceiver.operation(for: [.generic, .move]) == .generic)
        #expect(ShelfDropReceiver.operation(for: [.move, .delete]) == [])
        #expect(ShelfDropReceiver.operation(for: .every) == .copy)
    }

    @Test("out of MONO only a copy is allowed; inside, a change of order")
    func outgoingOperation() {
        #expect(ShelfDragSource.outsideMask == .copy)
        for forbidden in [NSDragOperation.move, .delete, .generic, .link] { #expect(!ShelfDragSource.outsideMask.contains(forbidden)) }
        #expect(ShelfDragSource.insideMask == .move)
    }

    @Test("a dropped file goes through the view, the receiver and the service, on a real pasteboard")
    func roundTripIn() async throws {
        try await rig.start()
        let receiver = rig.handle.makeIslandDropReceiver()
        var report: ShelfAddReport?
        receiver.onReport = { report = $0 }
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 80, height: 40))
        let view = ShelfDropTargetView(receiver: receiver, content: content)
        #expect(content.superview === view)
        #expect(view.registeredDraggedTypes.contains(.fileURL))
        let drag = FakeDrag(rig.originals("a.txt", "b.txt").map { $0 as NSURL })
        #expect(view.draggingEntered(drag) == .copy)
        #expect(view.performDragOperation(drag))
        try await waitUntil { report != nil }
        #expect(report?.accepted.count == 2 && rig.service.items.map(\.name) == ["a.txt", "b.txt"])

        rig.settings.acceptsIslandDrops = false
        #expect(view.draggingEntered(drag) == [] && !view.performDragOperation(drag))
        await rig.stop()
        rig.settings.acceptsIslandDrops = true
        #expect(view.draggingEntered(drag) == [])
        drag.release()
    }

    @Test("dragged out: every item is a file URL any application reads, and MONO's own drag is not taken back")
    func roundTripOut() async throws {
        try await rig.start()
        _ = await rig.handle.add(urls: rig.originals("a.txt", "b c.txt"))
        let items = rig.service.items
        let board = pasteboard(items.map { ShelfDragPasteboard.writer(for: $0.id, url: rig.service.resolution(of: $0.id).url!) })
        let read = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        #expect(read?.map(\.lastPathComponent) == ["a.txt", "b c.txt"])
        #expect(read?.allSatisfy(exists) == true)
        #expect(ShelfDragPasteboard.ids(board) == Set(items.map(\.id)))

        let own = FakeDrag(items.map { ShelfDragPasteboard.writer(for: $0.id, url: rig.service.resolution(of: $0.id).url!) }, mask: .move)
        let receiver = rig.handle.makeIslandDropReceiver()
        #expect(receiver.update(own) == [] && receiver.state == .idle && !receiver.perform(own))
        own.release()
    }

    @Test("a copied reference is what Finder pastes")
    func copyReferences() {
        let urls = rig.originals("a.txt", "b.txt")
        let board = pasteboard([])
        #expect(ShelfEnvironment.copy(urls, to: board))
        #expect(ShelfDropPayload.read(board).urls.map(\.path) == urls.map(\.path))
    }

    @Test("a row takes only rows, and tells the half it is over")
    func rowDrop() throws {
        var over: [ShelfPointerArea.Edge?] = []
        var dropped: (Set<UUID>, ShelfPointerArea.Edge)?
        var area = ShelfPointerArea(dragEntries: { _ in [] })
        area.onRowsOver = { over.append($0) }
        area.onRowsDrop = { dropped = ($0, $1) }
        let view = ShelfPointerView(area: area)
        view.frame = NSRect(x: 0, y: 0, width: 100, height: 40)
        #expect(view.registeredDraggedTypes == [ShelfDragPasteboard.itemType])
        let id = UUID()
        let drag = FakeDrag([ShelfDragPasteboard.writer(for: id, url: rig.originals("a")[0])], mask: .move)
        drag.draggingLocation = NSPoint(x: 10, y: 35)
        #expect(view.draggingEntered(drag) == .move)
        #expect(view.performDragOperation(drag))
        #expect(dropped?.0 == [id])
        #expect(over.count == 1)
        view.area.isVertical = false
        #expect(view.edge(at: NSPoint(x: 10, y: 35)) == .before && view.edge(at: NSPoint(x: 90, y: 5)) == .after)
        let files = FakeDrag(rig.originals("b").map { $0 as NSURL })
        #expect(view.draggingEntered(files) == [])
        drag.release()
        files.release()
    }
}

private final class PromiseDelegate: NSObject, NSFilePromiseProviderDelegate {
    @MainActor static let shared = PromiseDelegate()
    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String { "promised.png" }
    func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL) async throws {}
}

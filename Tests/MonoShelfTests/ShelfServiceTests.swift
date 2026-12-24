// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCore
import Testing
import UniformTypeIdentifiers
@testable import MonoShelf

@MainActor
@Suite("Shelf: items and files")
struct ShelfServiceTests {
    let rig = ShelfRig()

    private func names() -> [String] { rig.service.items.map(\.name) }

    // MARK: Adding

    @Test("files and folders are referenced, in the order given, newest first")
    func adds() async throws {
        try await rig.start()
        let first = rig.originals("a.txt", "b.png")
        let folder = rig.temporary.folder("Originals/Assets")
        rig.temporary.file("Originals/Assets/1.txt")
        rig.temporary.file("Originals/Assets/.hidden")
        let report = await rig.handle.add(urls: first)
        #expect(report.accepted.count == 2 && report.refused.isEmpty)
        _ = await rig.handle.add(urls: [folder])
        #expect(names() == ["Assets", "a.txt", "b.png"])
        #expect(rig.service.items.map(\.kind) == [.folder, .document, .image])
        #expect(rig.service.items[0].childCount == 1 && rig.service.items[0].byteCount == nil)
        #expect(rig.service.items[1].byteCount == Int64("original a.txt".utf8.count))
        #expect(rig.service.items.allSatisfy { !$0.isOwned })
        // Nothing was copied.
        #expect(rig.folder.boxes().isEmpty)
        #expect(rig.changes == [
            ShelfDidChangeEvent(change: .added, changedCount: 2, itemCount: 2),
            ShelfDidChangeEvent(change: .added, changedCount: 1, itemCount: 3),
        ])
        #expect(rig.permissions.requests.isEmpty)
    }

    @Test("what cannot be placed is refused with its reason")
    func refuses() async throws {
        try await rig.start()
        let file = rig.originals("a.txt")[0]
        _ = await rig.handle.add(urls: [file])
        let report = await rig.handle.add(urls: [
            file, rig.temporary.url.appendingPathComponent("nowhere.txt"), URL(string: "https://example.com/page")!,
            rig.temporary.url.appendingPathComponent("Originals/../Originals/a.txt"),
        ])
        #expect(report.accepted.isEmpty)
        #expect(report.refused.map(\.reason) == [.alreadyThere, .unreadable, .notAFile, .alreadyThere])
        #expect(names() == ["a.txt"])
    }

    @Test("the limit refuses clearly and keeps what fits; the default is 50")
    func limit() async throws {
        #expect(rig.settings.limits.maxItems == 50)
        rig.settings.maxItems = 3
        try await rig.start()
        let files = (1...5).map { rig.temporary.file("Originals/\($0).txt") }
        let report = await rig.handle.add(urls: files)
        #expect(report.accepted.count == 3)
        #expect(report.refused.map(\.reason) == [.limitReached(3), .limitReached(3)])
        let content = await rig.handle.add(content: ShelfContent(data: ShelfRig.png, type: .png))
        #expect(content.refused.map(\.reason) == [.limitReached(3)])
        #expect(rig.folder.boxes().isEmpty)
        // A limit lowered later takes nothing away.
        rig.settings.maxItems = 1
        #expect(rig.service.items.count == 3)
    }

    @Test("additions at the same time never exceed the limit")
    func concurrentLimit() async throws {
        rig.settings.maxItems = 10
        try await rig.start()
        let files = (1...24).map { rig.temporary.file("Originals/\($0).txt") }
        let handle = rig.handle
        let tasks = stride(from: 0, to: 24, by: 6).map { start in
            Task { await handle.add(urls: Array(files[start..<start + 6])) }
        }
        var accepted = 0
        for task in tasks { accepted += await task.value.accepted.count }
        #expect(accepted == 10 && rig.service.items.count == 10)
    }

    @Test("absurd limits in the preferences file are bounded")
    func boundedLimits() {
        rig.settings.maxItems = -4
        rig.settings.maxContentMegabytes = .max
        rig.settings.maxTotalMegabytes = 0
        #expect(rig.settings.limits.maxItems == 1)
        #expect(rig.settings.limits.maxContentBytes == 10_000_000_000)
        #expect(rig.settings.limits.maxTotalBytes == 1_000_000)
    }

    @Test("off: every way in answers that the Shelf is off")
    func off() async {
        let report = await rig.handle.add(urls: rig.originals("a.txt"))
        #expect(report.refused.map(\.reason) == [.shelfIsOff])
        #expect(await rig.handle.add(content: ShelfContent(data: ShelfRig.png, type: .png)).refused.count == 1)
        #expect(!exists(rig.storage))
    }

    // MARK: Content without a file

    @Test("an image without a file is written in MONO's folder, with a name of its own")
    func content() async throws {
        try await rig.start()
        let (first, firstURL) = try await rig.addOwned("Picture.png")
        let (second, _) = try await rig.addOwned("Picture.png")
        #expect(first.isOwned && first.kind == .image)
        #expect(second.name == "Picture 2.png")
        #expect(firstURL.path.hasPrefix(rig.folder.contents.path + "/"))
        #expect(try Data(contentsOf: firstURL) == ShelfRig.png)
    }

    @Test("TIFF becomes PNG, and a hostile name stays inside the box")
    func tiffAndName() async throws {
        try await rig.start()
        let tiff = try #require(NSImage(data: ShelfRig.png)?.tiffRepresentation)
        let report = await rig.handle.add(content: ShelfContent(data: tiff, type: .tiff, suggestedName: "../../../evil\n.tiff"))
        let id = try #require(report.accepted.first)
        let url = try #require(rig.service.resolution(of: id).url)
        #expect(url.pathExtension == "png")
        #expect(url.deletingLastPathComponent().deletingLastPathComponent().path == rig.folder.contents.path)
        #expect(try Data(contentsOf: url).prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]))
    }

    @Test("content over the size limits is refused and leaves nothing on disk")
    func contentLimits() async throws {
        rig.settings.maxContentMegabytes = 1
        rig.settings.maxTotalMegabytes = 1
        try await rig.start()
        let big = await rig.handle.add(content: ShelfContent(data: Data(count: 1_000_001), type: .png))
        #expect(big.refused.map(\.reason) == [.tooLarge(1_000_000)])
        _ = await rig.handle.add(content: ShelfContent(data: Data(count: 600_000), type: .png))
        let second = await rig.handle.add(content: ShelfContent(data: Data(count: 600_000), type: .png))
        #expect(second.refused.map(\.reason) == [.storageFull(1_000_000)])
        #expect(rig.folder.boxes().count == 1)
    }

    // MARK: Promises

    @Test("promised files are taken in, renamed on conflict, and the transfer is announced")
    func promise() async throws {
        try await rig.start()
        _ = try await rig.addOwned("one.png")
        let promise = FakePromise(["one.png", "two.txt"], .delivers(["one.png": "1", "two.txt": "2"]))
        let report = await rig.service.accept(ShelfDropPayload(promises: [promise])).value
        #expect(report.accepted.count == 2 && report.refused.isEmpty)
        #expect(Set(names()) == ["one.png", "one 2.png", "two.txt"])
        #expect(rig.service.items.allSatisfy { $0.isOwned })
        #expect(rig.service.pendingDeliveries == 0)
        #expect(rig.transfers.map(\.phase) == [.began, .ended])
        for item in rig.service.items { #expect(exists(try #require(rig.service.resolution(of: item.id).url))) }
    }

    @Test("a promise is called in before the drop returns")
    func promiseIsImmediate() async throws {
        try await rig.start()
        let promise = FakePromise(["a.txt"], .delivers(["a.txt": "1"]))
        let task = rig.service.accept(ShelfDropPayload(promises: [promise]))
        #expect(promise.folder != nil)
        _ = await task.value
    }

    // On its own: no other promise races its short limit on a slow machine.
    @Test("a promise that is never kept ends by itself and leaves no folder")
    func silentPromise() async throws {
        rig.promiseTimeout = .seconds(1)
        try await rig.start()
        let report = await rig.service.accept(ShelfDropPayload(promises: [FakePromise(["b"], .silent)])).value
        #expect(report.accepted.isEmpty && report.refused.map(\.reason) == [.notDelivered])
        #expect(rig.service.pendingDeliveries == 0)
        #expect(rig.folder.boxes().isEmpty)
    }

    @Test("a promise that fails takes nothing from the one beside it, and leaves no folder")
    func brokenPromises() async throws {
        rig.promiseTimeout = .seconds(120)
        try await rig.start()
        let good = FakePromise(["ok.txt"], .delivers(["ok.txt": "1"]))
        let report = await rig.service.accept(ShelfDropPayload(promises: [
            FakePromise(["a"], .fails), good,
        ])).value
        #expect(report.accepted.count == 1)
        #expect(report.refused.map(\.reason) == [.notDelivered])
        #expect(rig.service.pendingDeliveries == 0)
        #expect(rig.folder.boxes().count == 1)
    }

    @Test("stopping while a file is awaited ends the wait and leaves no folder")
    func stopDuringPromise() async throws {
        try await rig.start()
        let task = rig.service.accept(ShelfDropPayload(promises: [FakePromise(["b"], .silent)]))
        await rig.stop()
        #expect(await task.value.refused.map(\.reason) == [.shelfIsOff])
        #expect(rig.folder.boxes().isEmpty)
    }

    @Test("a promised file over the limit is deleted, not kept")
    func promiseTooLarge() async throws {
        rig.settings.maxContentMegabytes = 1
        try await rig.start()
        let promise = FakePromise(["big.txt"], .delivers(["big.txt": String(repeating: "x", count: 1_000_001)]))
        let report = await rig.service.accept(ShelfDropPayload(promises: [promise])).value
        #expect(report.refused.map(\.reason) == [.tooLarge(1_000_000)])
        #expect(rig.folder.boxes().isEmpty)
    }

    // MARK: Taking away: the originals

    @Test("removing, clearing, undoing, letting the undo expire and stopping never touch an original", arguments: [true, false])
    func originalsAreSafe(keeps: Bool) async throws {
        rig.settings.keepsItems = keeps
        rig.undoLifetime = .milliseconds(30)
        try await rig.start()
        let files = rig.originals("a.txt", "b.txt", "c.txt")
        let folder = rig.temporary.folder("Originals/Assets")
        rig.temporary.file("Originals/Assets/inside.txt")
        let before = rig.temporary.fingerprint("Originals")

        _ = await rig.handle.add(urls: files + [folder])
        rig.service.remove([rig.service.items[0].id])
        #expect(rig.temporary.fingerprint("Originals") == before)
        rig.handle.undoRemoval()
        rig.handle.clear()
        try await waitUntil { rig.service.undo == nil }
        await rig.service.drain()
        #expect(rig.service.items.isEmpty)
        #expect(rig.temporary.fingerprint("Originals") == before)

        _ = await rig.handle.add(urls: files + [folder])
        rig.handle.removeOwnedContent()
        #expect(rig.service.items.count == 4)
        try await rig.relaunch()
        #expect(rig.service.items.count == (keeps ? 4 : 0))
        await rig.stop()
        #expect(rig.temporary.fingerprint("Originals") == before)
    }

    @Test("an index edited to call an original MONO's own cannot make MONO delete it")
    func forgedIndex() async throws {
        let original = rig.originals("a.txt")[0]
        try rig.folder.prepare()
        let box = UUID()
        try FileManager.default.createSymbolicLink(
            at: rig.folder.boxURL(box), withDestinationURL: original.deletingLastPathComponent()
        )
        let forged = [
            ShelfItem(name: "a.txt", kind: .document, byteCount: 1, source: .owned(box: box, fileName: "a.txt"), addedAt: Date()),
            ShelfItem(name: "b", kind: .document, byteCount: 1,
                      source: .owned(box: UUID(), fileName: "../../../../Originals/a.txt"), addedAt: Date()),
        ]
        try JSONEncoder().encode(ShelfStore.Index(items: forged)).write(to: rig.folder.indexFile)
        rig.undoLifetime = .milliseconds(10)
        try await rig.start()
        #expect(rig.service.items.count == 2)
        await rig.service.refreshed()
        #expect(rig.service.items.allSatisfy { rig.service.resolution(of: $0.id).status == .missing })
        rig.handle.clear()
        try await waitUntil { rig.service.undo == nil }
        await rig.stop()
        #expect(exists(original))
    }

    @Test("what MONO wrote survives the removal as long as it can be undone, then goes")
    func ownedLifetime() async throws {
        try await rig.start()
        let (item, url) = try await rig.addOwned()
        rig.service.remove([item.id])
        await rig.service.drain()
        #expect(exists(url))
        #expect(rig.handle.undoRemoval())
        #expect(exists(url) && rig.service.items == [item])

        // The same with an undo that ends at once.
        let short = ShelfRig()
        short.undoLifetime = .milliseconds(20)
        try await short.start()
        let (gone, goneURL) = try await short.addOwned()
        short.service.remove([gone.id])
        try await waitUntil { !exists(goneURL) }
        #expect(!short.handle.undoRemoval())
    }

    @Test("undo puts items back where they were; a second removal ends the first undo")
    func undoOrder() async throws {
        try await rig.start()
        _ = await rig.handle.add(urls: rig.originals("a.txt", "b.txt", "c.txt", "d.txt"))
        let items = rig.service.items
        rig.service.remove([items[1].id, items[3].id])
        #expect(names() == ["a.txt", "c.txt"])
        #expect(rig.handle.undoRemoval())
        #expect(rig.service.items == items)
        rig.service.remove([items[0].id])
        rig.service.remove([items[1].id])
        rig.handle.undoRemoval()
        #expect(names() == ["b.txt", "c.txt", "d.txt"])
        #expect(!rig.handle.undoRemoval())
        #expect(rig.changes.map(\.change) == [.added, .removed, .restored, .removed, .removed, .restored])
    }

    @Test("undoing after the same file was placed again does not make two")
    func undoDuplicate() async throws {
        try await rig.start()
        let files = rig.originals("a.txt")
        _ = await rig.handle.add(urls: files)
        rig.handle.clear()
        _ = await rig.handle.add(urls: files)
        #expect(!rig.handle.undoRemoval())
        #expect(rig.service.items.count == 1)
    }

    // MARK: What became of the files

    @Test("a file that was renamed is followed; one that was deleted is said missing")
    func followsAndMisses() async throws {
        try await rig.start()
        let files = rig.originals("a.txt", "b.txt")
        _ = await rig.handle.add(urls: files)
        let moved = rig.temporary.folder("Originals/Later").appendingPathComponent("renamed.txt")
        try FileManager.default.moveItem(at: files[0], to: moved)
        try FileManager.default.removeItem(at: files[1])
        await rig.service.refreshed()
        let items = rig.service.items
        #expect(items[0].name == "renamed.txt")
        #expect(rig.service.resolution(of: items[0].id).status == .available)
        #expect(rig.service.resolution(of: items[0].id).url?.lastPathComponent == "renamed.txt")
        #expect(rig.service.resolution(of: items[1].id).status == .missing)
        #expect(rig.service.urls(of: Set(items.map(\.id))).count == 1)
    }

    @Test("a missing original can be located: the item keeps its place")
    func relocate() async throws {
        try await rig.start()
        let files = rig.originals("a.txt", "b.txt")
        _ = await rig.handle.add(urls: files)
        try FileManager.default.removeItem(at: files[0])
        await rig.service.refreshed()
        let id = rig.service.items[0].id
        let other = rig.temporary.file("Originals/found.png")
        #expect(await rig.service.relocate(id, to: files[1]).refused.map(\.reason) == [.alreadyThere])
        #expect(await rig.service.relocate(id, to: other).accepted == [id])
        #expect(names() == ["found.png", "b.txt"])
        await rig.service.refreshed()
        #expect(rig.service.resolution(of: id).status == .available)
    }

    @Test("an answer about the old file does not undo a relocation")
    func relocationDuringLookUp() async throws {
        try await rig.start()
        let files = rig.originals("a.txt")
        _ = await rig.handle.add(urls: files)
        let id = rig.service.items[0].id
        let other = rig.temporary.file("Originals/found.png")
        for _ in 0..<20 {
            let lookUp = Task { await rig.service.refreshed() }
            await Task.yield()
            _ = await rig.service.relocate(id, to: rig.service.items[0].name == "a.txt" ? other : files[0])
            let expected = rig.service.items[0].name
            await lookUp.value
            #expect(rig.service.items[0].name == expected)
            #expect(rig.service.resolution(of: id).url?.lastPathComponent == expected)
        }
    }

    @Test("content MONO wrote stays after it was dragged out, whatever the setting: some applications keep only its path")
    func ownedContentStays() async throws {
        try await rig.start()
        rig.settings.afterDragOut = .remove
        _ = await rig.handle.add(content: ShelfContent(data: ShelfRig.png, type: .png))
        _ = await rig.handle.add(urls: rig.originals("a.txt"))
        rig.service.dragDidEnd(Set(rig.service.items.map(\.id)), isAccepted: true)
        #expect(rig.service.items.count == 1 && rig.service.items[0].isOwned)
    }

    @Test("a bookmark that cannot be read is an invalid reference")
    func invalidBookmark() {
        #expect(SystemShelfReferences().look(up: Data("not a bookmark".utf8)).resolution.status == .invalidReference)
    }

    @Test("why a bookmark leads nowhere")
    func classification() {
        func status(_ path: String?, _ volume: String?, _ mounted: [String]) -> ShelfItemStatus {
            SystemShelfReferences.classify(path: path, volume: volume, mounted: mounted)
        }
        #expect(status(nil, nil, ["/"]) == .invalidReference)
        #expect(status("/Users/x/a", "/", ["/"]) == .missing)
        #expect(status("/Volumes/Disk/a", "/Volumes/Disk", ["/"]) == .volumeUnavailable)
        #expect(status("/Volumes/Disk/a", "/Volumes/Disk/", ["/", "/Volumes/Disk"]) == .missing)
        #expect(status("/Volumes/Server/a", nil, ["/"]) == .volumeUnavailable)
        #expect(SystemShelfReferences.isInTrash(URL(fileURLWithPath: "/Users/x/.Trash/a.txt")))
        #expect(!SystemShelfReferences.isInTrash(URL(fileURLWithPath: "/Users/x/Trash/a.txt")))
    }

    @Test("a stale bookmark is made again and kept")
    func staleBookmark() async throws {
        rig.references = StaleReferences()
        try await rig.start()
        _ = await rig.handle.add(urls: rig.originals("a.txt"))
        await rig.service.refreshed()
        #expect(rig.service.items[0].source == .original(bookmark: Data("fresh".utf8)))
        #expect(rig.service.items[0].name == "new name.txt")
        try await rig.relaunch()
        #expect(rig.service.items[0].source == .original(bookmark: Data("fresh".utf8)))
    }

    @Test("a link placed on the Shelf: its removal touches neither the link nor its target")
    func symbolicLink() async throws {
        try await rig.start()
        let target = rig.originals("a.txt")[0]
        let link = rig.temporary.url.appendingPathComponent("Originals/link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let before = rig.temporary.fingerprint("Originals")
        #expect(await rig.handle.add(urls: [link]).accepted.count == 1)
        rig.handle.clear()
        await rig.stop()
        #expect(rig.temporary.fingerprint("Originals") == before)
    }

    // MARK: Persistence

    @Test("kept: items, order and content are there after a relaunch, and no file is looked at until shown")
    func persists() async throws {
        try await rig.start()
        _ = await rig.handle.add(urls: rig.originals("a.txt", "b.txt"))
        let (owned, url) = try await rig.addOwned()
        rig.service.move([owned.id], before: nil)
        let before = rig.service.items
        try await rig.relaunch()
        #expect(rig.service.items == before)
        #expect(rig.service.items.allSatisfy { rig.service.resolution(of: $0.id).status == .unknown })
        #expect(exists(url))
        await rig.service.refreshed()
        #expect(rig.service.items.allSatisfy { rig.service.resolution(of: $0.id).status == .available })
        // Placed again: recognised without having looked at the files first.
        try await rig.relaunch()
        #expect(await rig.handle.add(urls: rig.originals("a.txt")).refused.map(\.reason) == [.alreadyThere])
    }

    @Test("until quit: nothing is written down, and MONO's own files go")
    func untilQuit() async throws {
        rig.settings.keepsItems = false
        try await rig.start()
        _ = await rig.handle.add(urls: rig.originals("a.txt"))
        let (_, url) = try await rig.addOwned()
        await rig.service.drain()
        #expect(!exists(rig.folder.indexFile))
        await rig.stop()
        #expect(!exists(url))
        try await rig.start()
        #expect(rig.service.items.isEmpty)
    }

    @Test("switching the setting writes the list down, or forgets it, at once")
    func switching() async throws {
        try await rig.start()
        _ = await rig.handle.add(urls: rig.originals("a.txt"))
        await rig.service.drain()
        #expect(exists(rig.folder.indexFile))
        rig.settings.keepsItems = false
        await rig.service.drain()
        #expect(!exists(rig.folder.indexFile))
        rig.settings.keepsItems = true
        try await rig.relaunch()
        #expect(names() == ["a.txt"])
    }

    @Test("what a crash left behind is swept at the next start")
    func sweeps() async throws {
        try await rig.start()
        let (_, url) = try await rig.addOwned()
        await rig.stop()
        let orphan = try rig.folder.makeBox()
        try Data().write(to: rig.folder.location(box: orphan, name: "late.txt")!)
        try await rig.start()
        #expect(rig.folder.boxes().count == 1 && exists(url))
    }

    @Test("a damaged list gives back what MONO wrote instead of sweeping it")
    func damagedIndex() async throws {
        try await rig.start()
        let (_, url) = try await rig.addOwned()
        await rig.stop()
        try Data("{ damaged".utf8).write(to: rig.folder.indexFile)
        try await rig.start()
        #expect(names() == ["Capture.png"] && exists(url))
        rig.handle.clear()
        await rig.stop()
        #expect(!exists(url))
    }

    /// The list on disk, changed the way another version of MONO would have written it.
    private func rewriteIndex(_ change: (inout [String: Any]) -> Void) throws -> Data {
        var index = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: rig.folder.indexFile)) as? [String: Any])
        change(&index)
        let data = try JSONSerialization.data(withJSONObject: index)
        try data.write(to: rig.folder.indexFile)
        return data
    }

    @Test("one item this version cannot read costs neither the others nor what MONO wrote for it, and the list is kept as it was")
    func unreadableItem() async throws {
        try await rig.start()
        _ = await rig.handle.add(urls: rig.originals("a.txt", "b.txt"))
        let (owned, url) = try await rig.addOwned()
        await rig.stop()
        let newer = try rewriteIndex { index in
            var items = index["items"] as! [[String: Any]]
            for position in items.indices where items[position]["id"] as? String == owned.id.uuidString {
                items[position]["kind"] = "hologram"
            }
            index["items"] = items
        }
        try await rig.start()
        #expect(names() == ["a.txt", "b.txt", "Capture.png"] && exists(url))
        rig.service.remove([rig.service.items[0].id])
        await rig.stop()
        #expect(try Data(contentsOf: rig.folder.asideIndexFile) == newer)
        try await rig.start()
        #expect(names() == ["b.txt", "Capture.png"])
        #expect(try Data(contentsOf: rig.folder.asideIndexFile) == newer)
    }

    @Test("a list of a newer version is read as far as it goes and kept aside before it is written over")
    func newerIndex() async throws {
        try await rig.start()
        _ = await rig.handle.add(urls: rig.originals("a.txt"))
        await rig.stop()
        let newer = try rewriteIndex { $0["version"] = 2; $0["stacks"] = ["x"] }
        try await rig.start()
        #expect(names() == ["a.txt"])
        _ = await rig.handle.add(urls: rig.originals("b.txt"))
        await rig.stop()
        #expect(try Data(contentsOf: rig.folder.asideIndexFile) == newer)
        // Forgetting the Shelf forgets the copy too.
        rig.settings.keepsItems = false
        try await rig.start()
        #expect(!exists(rig.folder.asideIndexFile))
    }

    @Test("a list that cannot be kept aside is never written over")
    func lockedIndex() async throws {
        try await rig.start()
        _ = await rig.handle.add(urls: rig.originals("a.txt"))
        await rig.stop()
        let newer = try rewriteIndex { $0["version"] = 2 }
        // A folder in the place of the copy: it cannot be made.
        try FileManager.default.createDirectory(at: rig.folder.asideIndexFile.appendingPathComponent("x"), withIntermediateDirectories: true)
        try await rig.start()
        _ = await rig.handle.add(urls: rig.originals("b.txt"))
        await rig.service.drain()
        #expect(rig.handle.saveFailed && rig.service.items.count == 2)
        #expect(try Data(contentsOf: rig.folder.indexFile) == newer)
    }

    @Test("the list is readable by this account only")
    func indexMode() async throws {
        try await rig.start()
        _ = await rig.handle.add(urls: rig.originals("a.txt"))
        await rig.service.drain()
        let mode = try FileManager.default.attributesOfItem(atPath: rig.folder.indexFile.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test("a list that cannot be written is said, and the items stay")
    func saveFailure() async throws {
        try await rig.start()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: rig.storage.path)
        // A folder where the list goes: writing fails whatever the rights.
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: rig.storage.path)
        try FileManager.default.createDirectory(at: rig.folder.indexFile.appendingPathComponent("x"), withIntermediateDirectories: true)
        _ = await rig.handle.add(urls: rig.originals("a.txt"))
        await rig.service.drain()
        #expect(rig.handle.saveFailed && rig.service.items.count == 1)
    }

    @Test("cards that come in land in order; undone ones come back from where they went; seen once")
    func arrivals() async throws {
        try await rig.start()
        _ = await rig.handle.add(urls: rig.originals("a", "b"))
        let ids = rig.service.items.map(\.id)
        #expect(ids.map { rig.service.arrivals[$0] } == [ShelfArrival(origin: .drop, order: 0), ShelfArrival(origin: .drop, order: 1)])
        rig.service.forgetArrivals()
        rig.handle.clear()
        rig.handle.undoRemoval()
        #expect(ids.map { rig.service.arrivals[$0]?.origin } == [.undo, .undo])
        // A hundred cards do not take a hundred turns.
        #expect(ShelfArrival(origin: .drop, order: 99).delay < 0.35)
    }

    // MARK: Order

    @Test("moving one or several items keeps them together, in their order")
    func order() async throws {
        try await rig.start()
        _ = await rig.handle.add(urls: rig.originals("a", "b", "c", "d", "e"))
        func id(_ name: String) -> UUID { rig.service.items.first { $0.name == name }!.id }
        rig.service.move([id("e")], before: id("a"))
        #expect(names() == ["e", "a", "b", "c", "d"])
        rig.service.move([id("e"), id("c")], before: nil)
        #expect(names() == ["a", "b", "d", "e", "c"])
        rig.service.move([id("a"), id("d")], before: id("d"))
        #expect(names() == ["b", "a", "d", "e", "c"])
        rig.service.move([UUID()], before: nil)
        #expect(names() == ["b", "a", "d", "e", "c"])
    }

    // MARK: A hundred

    @Test("a hundred files are placed and looked up; the list stays whole")
    func hundred() async throws {
        rig.settings.maxItems = 100
        try await rig.start()
        let files = (1...100).map { rig.temporary.file("Originals/\($0).txt") }
        #expect(await rig.handle.add(urls: files).accepted.count == 100)
        await rig.service.refreshed()
        #expect(rig.service.urls(of: Set(rig.service.items.map(\.id))).count == 100)
    }
}

private struct StaleReferences: ShelfReferencing {
    func describe(_ url: URL) -> ShelfDescription? {
        ShelfDescription(name: url.lastPathComponent, kind: .document, byteCount: 1, bookmark: Data("old".utf8), path: url.path)
    }

    func look(up bookmark: Data) -> ShelfLookup {
        var lookup = ShelfLookup(.available, url: URL(fileURLWithPath: "/tmp/new name.txt"))
        lookup.refreshedBookmark = bookmark == Data("old".utf8) ? Data("fresh".utf8) : nil
        lookup.name = "new name.txt"
        lookup.byteCount = 1
        return lookup
    }

    func recordedPath(of bookmark: Data) -> String? { nil }
}

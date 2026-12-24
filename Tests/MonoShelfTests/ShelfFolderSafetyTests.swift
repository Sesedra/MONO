// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import MonoShelf

/// The rule (D32): only files MONO wrote in its own folder can be deleted.
@Suite("Shelf safety: what can be deleted")
struct ShelfFolderSafetyTests {
    let temporary = TemporaryFolder()
    var folder: ShelfFolder { ShelfFolder(root: temporary.url.appendingPathComponent("Shelf", isDirectory: true)) }

    private func box(with name: String = "a.txt") throws -> UUID {
        let box = try folder.makeBox()
        try Data("mine".utf8).write(to: folder.location(box: box, name: name)!)
        return box
    }

    private func link(_ link: URL, to target: URL) throws {
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
    }

    @Test("a file MONO wrote is deleted, and its box with it")
    func deletesItsOwn() throws {
        let box = try box()
        #expect(folder.delete(box: box, name: "a.txt") == .deleted)
        #expect(!exists(folder.boxURL(box)))
        #expect(exists(folder.contents))
        #expect(folder.delete(box: box, name: "a.txt") == .absent)
    }

    @Test("a name that is not a plain component is refused", arguments: [
        "", ".", "..", "../a.txt", "../../original.txt", "/etc/hosts", "x/../../original.txt", "a\0b",
    ])
    func names(name: String) throws {
        temporary.file("original.txt")
        let box = try box()
        #expect(folder.delete(box: box, name: name) == .refused)
        #expect(folder.ownedPath(box: box, name: name) == nil)
        #expect(exists(temporary.url.appendingPathComponent("original.txt")))
        #expect(exists(folder.location(box: box, name: "a.txt")!))
    }

    @Test("a link that leads out is refused, and what it points to stays")
    func linkOut() throws {
        let original = temporary.file("original.txt", "precious")
        let box = try folder.makeBox()
        try link(folder.location(box: box, name: "a.txt")!, to: original)
        #expect(folder.delete(box: box, name: "a.txt") == .refused)
        folder.deleteBox(box)
        folder.deleteBoxes(except: [])
        #expect(try String(contentsOf: original, encoding: .utf8) == "precious")
    }

    @Test("a link to a file of another box is refused too")
    func linkAcross() throws {
        let first = try box()
        let second = try folder.makeBox()
        try link(folder.location(box: second, name: "b.txt")!, to: folder.location(box: first, name: "a.txt")!)
        #expect(folder.delete(box: second, name: "b.txt") == .refused)
        #expect(exists(folder.location(box: first, name: "a.txt")!))
    }

    @Test("a box that is a link to a folder of the user is refused")
    func linkedBox() throws {
        let originals = temporary.folder("Originals")
        temporary.file("Originals/a.txt")
        try folder.prepare()
        let box = UUID()
        try link(folder.boxURL(box), to: originals)
        #expect(folder.delete(box: box, name: "a.txt") == .refused)
        folder.deleteBox(box)
        folder.deleteBoxes(except: [])
        #expect(exists(originals.appendingPathComponent("a.txt")))
    }

    @Test("the whole folder replaced by a link: nothing is deleted through it")
    func linkedContents() throws {
        let originals = temporary.folder("Originals")
        let box = UUID()
        temporary.file("Originals/\(box.uuidString)/a.txt")
        try FileManager.default.createDirectory(at: folder.root, withIntermediateDirectories: true)
        try link(folder.contents, to: originals)
        #expect(folder.delete(box: box, name: "a.txt") == .refused)
        folder.deleteBox(box)
        #expect(folder.boxes().isEmpty)
        folder.deleteBoxes(except: [])
        #expect(exists(originals.appendingPathComponent("\(box.uuidString)/a.txt")))
    }

    @Test("the folder reached through a link still works: the user may keep Application Support elsewhere")
    func linkedParent() throws {
        temporary.folder("Elsewhere")
        try link(temporary.url.appendingPathComponent("Alias"), to: temporary.url.appendingPathComponent("Elsewhere"))
        let folder = ShelfFolder(root: temporary.url.appendingPathComponent("Alias/Shelf"))
        let box = try folder.makeBox()
        try Data().write(to: folder.location(box: box, name: "a.txt")!)
        #expect(folder.delete(box: box, name: "a.txt") == .deleted)
    }

    @Test("a folder whose name only starts alike is not MONO's")
    func sharedPrefix() throws {
        try folder.prepare()
        let box = UUID()
        temporary.file("Shelf/Files-old/\(box.uuidString)/a.txt")
        temporary.file("Shelf/FilesBackup/a.txt")
        // The same through a link: the resolved path starts with ".../Files".
        try link(folder.boxURL(box), to: temporary.url.appendingPathComponent("Shelf/Files-old/\(box.uuidString)"))
        #expect(folder.delete(box: box, name: "a.txt") == .refused)
        folder.deleteBoxes(except: [])
        #expect(exists(temporary.url.appendingPathComponent("Shelf/Files-old/\(box.uuidString)/a.txt")))
        #expect(exists(temporary.url.appendingPathComponent("Shelf/FilesBackup/a.txt")))
    }

    @Test("another case is another folder")
    func letterCase() throws {
        try folder.prepare()
        let box = UUID()
        // On a disk that ignores case this folder answers to the box's name.
        let lower = folder.contents.appendingPathComponent(box.uuidString.lowercased())
        try FileManager.default.createDirectory(at: lower, withIntermediateDirectories: true)
        try Data().write(to: lower.appendingPathComponent("a.txt"))
        #expect(folder.delete(box: box, name: "a.txt") != .deleted)
        #expect(folder.boxes().isEmpty)
        folder.deleteBoxes(except: [])
        #expect(exists(lower.appendingPathComponent("a.txt")))
    }

    @Test("a promised folder goes with what it holds; a link inside it is not followed")
    func folderWithLink() throws {
        temporary.file("Originals/keep.txt", "precious")
        let box = try folder.makeBox()
        let delivered = folder.location(box: box, name: "Album")!
        try FileManager.default.createDirectory(at: delivered, withIntermediateDirectories: false)
        try Data().write(to: delivered.appendingPathComponent("1.jpg"))
        try link(delivered.appendingPathComponent("link"), to: temporary.url.appendingPathComponent("Originals"))
        #expect(folder.delete(box: box, name: "Album") == .deleted)
        #expect(temporary.fingerprint("Originals") == ["keep.txt": "precious"])
    }

    @Test("sweeping keeps known boxes and everything that is not a box")
    func sweep() throws {
        let known = try box()
        let orphan = try box()
        let stranger = folder.contents.appendingPathComponent("notes.txt")
        try Data().write(to: stranger)
        #expect(folder.deleteBoxes(except: [known]) == 1)
        #expect(exists(folder.boxURL(known)) && !exists(folder.boxURL(orphan)) && exists(stranger))
    }

    @Test("the folder is private to the account and left out of backups")
    func permissions() throws {
        try folder.prepare()
        for url in [folder.root, folder.contents] {
            let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
            #expect(mode == 0o700)
        }
        #expect(try folder.root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    /// The rule holds because one file can delete. This reads the sources.
    @Test("only ShelfFolder.swift can delete or move a file, and nothing logs a name")
    func sourceRule() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/MonoShelf")
        let files = try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
        #expect(files.count > 8)
        for file in files {
            let code = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            for token in ["removeItem(", "trashItem", "moveItem(", "replaceItem", "unlink(", "rmdir(", "rename(from", ".recycle("]
            where file.lastPathComponent != "ShelfFolder.swift" {
                #expect(!code.contains { $0.contains(token) }, "\(file.lastPathComponent): \(token)")
            }
            for line in code where line.contains("MonoLog.") {
                for word in ["name", "path", "url", "item."] { #expect(!line.lowercased().contains(word), "\(line)") }
            }
            #expect(!code.contains { $0.contains("addGlobalMonitor") || $0.contains("import MonoIsland") || $0.contains("import MonoClipboard") })
        }
    }
}

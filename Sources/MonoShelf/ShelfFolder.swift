// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin
import Foundation

/// MONO's own folder for the Shelf, and the only code of the module that
/// deletes anything.
///
/// The rule (D32): removing an item or clearing the Shelf never deletes or
/// moves an original. So nothing else in MonoShelf calls `removeItem`, and
/// every deletion here goes through `ownedPath(box:name:)`, which looks at
/// where the path *really* leads, with every symbolic link and ".." resolved
/// by the system, and accepts exactly `<contents>/<box>/<name>`.
///
/// Layout: `<root>/index.json` and `<root>/Files/<UUID>/<file>`. One folder
/// ("box") per delivery, so two files of the same name never meet.
struct ShelfFolder: Sendable {
    enum Deletion: Equatable, Sendable {
        case deleted
        /// Nothing there. Nothing was done.
        case absent
        /// The path leads outside MONO's folder, or the system refused.
        case refused
    }

    let root: URL

    var contents: URL { root.appendingPathComponent("Files", isDirectory: true) }
    var indexFile: URL { root.appendingPathComponent("index.json") }
    /// The last list this version could not read whole, as it was.
    var asideIndexFile: URL { root.appendingPathComponent("index-aside.json") }

    // MARK: Paths

    /// A single, plain path component. An index edited by hand can hold
    /// anything; this is where "../../x" stops.
    static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
    }

    func location(box: UUID, name: String) -> URL? {
        guard Self.isPlainName(name) else { return nil }
        return boxURL(box).appendingPathComponent(name)
    }

    func boxURL(_ box: UUID) -> URL { contents.appendingPathComponent(box.uuidString, isDirectory: true) }

    /// The path with every link resolved, `nil` when it leads nowhere.
    static func resolved(_ path: String) -> String? {
        guard let pointer = realpath(path, nil) else { return nil }
        defer { free(pointer) }
        return String(cString: pointer)
    }

    private static func isRealDirectory(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
    }

    /// The resolved path of a box, only if it is a real folder directly
    /// inside `contents` and `contents` itself is not a link to elsewhere.
    private func ownedBoxPath(_ box: UUID) -> String? {
        guard Self.isRealDirectory(contents.path),
              let base = Self.resolved(contents.path),
              let path = Self.resolved(boxURL(box).path),
              Self.components(path) == Self.components(base) + [box.uuidString]
        else { return nil }
        return path
    }

    /// THE check. The resolved path of a file, only if it is exactly one
    /// level inside a box of MONO's folder. A link that leads out, a folder
    /// whose name merely starts alike, another case or a ".." all fail.
    func ownedPath(box: UUID, name: String) -> String? {
        guard let location = location(box: box, name: name),
              let boxPath = ownedBoxPath(box),
              let path = Self.resolved(location.path)
        else { return nil }
        let expected = Self.components(boxPath)
        let actual = Self.components(path)
        guard actual.count == expected.count + 1, Array(actual.dropLast()) == expected else { return nil }
        return path
    }

    private static func components(_ path: String) -> [String] { path.split(separator: "/").map(String.init) }

    // MARK: Writing

    /// Creates the folder, readable by this account only and left out of
    /// Time Machine: what it holds is temporary.
    func prepare() throws {
        try FileManager.default.createDirectory(
            at: contents, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folder = root
        try? folder.setResourceValues(values)
    }

    func makeBox() throws -> UUID {
        let box = UUID()
        try prepare()
        try FileManager.default.createDirectory(
            at: boxURL(box), withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        return box
    }

    /// Gives a file of a box another name in the same box.
    func rename(box: UUID, from name: String, to newName: String) -> Bool {
        guard ownedPath(box: box, name: name) != nil,
              let source = location(box: box, name: name), let target = location(box: box, name: newName)
        else { return false }
        return (try? FileManager.default.moveItem(at: source, to: target)) != nil
    }

    // MARK: Deleting

    /// Deletes one file MONO wrote, and its box once empty.
    @discardableResult
    func delete(box: UUID, name: String) -> Deletion {
        guard let location = location(box: box, name: name) else { return .refused }
        var info = stat()
        guard lstat(location.path, &info) == 0 else {
            removeBoxIfEmpty(box)
            return .absent
        }
        guard let path = ownedPath(box: box, name: name) else { return .refused }
        // A folder is removed with what it holds. A link met inside is
        // removed as a link: `removeItem` never follows one.
        guard (try? FileManager.default.removeItem(atPath: path)) != nil else { return .refused }
        removeBoxIfEmpty(box)
        return .deleted
    }

    /// Deletes a whole delivery (one that was refused, abandoned or orphaned).
    func deleteBox(_ box: UUID) {
        guard let path = ownedBoxPath(box) else { return }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] {
            delete(box: box, name: name)
        }
        removeBoxIfEmpty(box)
    }

    /// Deletes the boxes that no item refers to: what a crash, or a source
    /// application that delivered too late, left behind. Anything in the
    /// folder whose name is not one of MONO's boxes stays.
    @discardableResult
    func deleteBoxes(except known: Set<UUID>) -> Int {
        let orphans = boxes().filter { !known.contains($0) }
        for box in orphans { deleteBox(box) }
        return orphans.count
    }

    func boxes() -> [UUID] {
        guard Self.isRealDirectory(contents.path) else { return [] }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: contents.path)) ?? []
        // The exact spelling MONO writes, not any spelling of an identifier.
        return names.compactMap { name in UUID(uuidString: name).flatMap { $0.uuidString == name ? $0 : nil } }
    }

    /// `rmdir` fails on a folder that is not empty, which is the point.
    private func removeBoxIfEmpty(_ box: UUID) {
        guard let path = ownedBoxPath(box) else { return }
        rmdir(path)
    }

    // MARK: The index

    /// Deletes the list itself. A fixed name in MONO's folder; never a link's target.
    func deleteIndex() {
        unlink(indexFile.path)
        unlink(asideIndexFile.path)
    }

    /// Copies the list aside before it is written again without what could not
    /// be read. False when it could not: the list must then stay as it is.
    func keepIndexAside(_ data: Data) -> Bool {
        if (try? Data(contentsOf: asideIndexFile)) == data { return true }
        guard (try? data.write(to: asideIndexFile, options: .atomic)) != nil else { return false }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: asideIndexFile.path)
        return true
    }

    // MARK: Measuring

    /// Bytes of the files under `url`, a file or a folder. Links are not followed.
    static func byteCount(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return 0 }
        guard values.isDirectory == true else { return Int64(values.fileSize ?? 0) }
        var total: Int64 = 0
        let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys))
        while let file = enumerator?.nextObject() as? URL {
            if let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true {
                total += Int64(values.fileSize ?? 0)
            }
        }
        return total
    }

    func byteCount() -> Int64 {
        FileManager.default.fileExists(atPath: root.path) ? Self.byteCount(of: root) : 0
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import ImageIO
import MonoCore
import UniformTypeIdentifiers

/// The Shelf on disk: the list, and the content that had no file. Serial, off
/// the main thread.
actor ShelfStore {
    struct Index: Codable, Equatable {
        static let currentVersion = 1
        var version = Index.currentVersion
        var items: [ShelfItem] = []
    }

    /// The list as another version may have written it: one item that cannot
    /// be read leaves the others.
    private struct ReadIndex: Decodable {
        struct Entry: Decodable {
            let item: ShelfItem?
            init(from decoder: any Decoder) throws { item = try? ShelfItem(from: decoder) }
        }
        let items: [Entry]
    }

    struct Written: Sendable, Equatable {
        var box: UUID
        var fileName: String
        var kind: ShelfItemKind
        var byteCount: Int64
    }

    nonisolated let folder: ShelfFolder
    private var lastGeneration = 0
    /// The list on disk says more than was read, and has no copy: never written over.
    private var isIndexLocked = false

    init(directory: URL) {
        folder = ShelfFolder(root: directory)
    }

    // MARK: Opening

    /// - Parameter keepsItems: false starts empty and deletes what the last
    ///   run left, whether it ended well or not.
    func open(keepsItems: Bool) throws -> [ShelfItem] {
        try folder.prepare()
        guard keepsItems else {
            folder.deleteIndex()
            folder.deleteBoxes(except: [])
            return []
        }
        let items = readIndex()
        folder.deleteBoxes(except: Self.boxes(of: items))
        return items
    }

    /// What the list says, as far as this version can read it. When that is
    /// not all of it (damaged, or written by another version), the original is
    /// kept aside and no box is an orphan: what MONO wrote is the only copy of
    /// something, so it comes back as an item instead of being swept.
    private func readIndex() -> [ShelfItem] {
        isIndexLocked = false
        guard FileManager.default.fileExists(atPath: folder.indexFile.path) else { return [] }
        let data = try? Data(contentsOf: folder.indexFile)
        let read = data.flatMap { try? JSONDecoder().decode(ReadIndex.self, from: $0) }
        // The same identifier twice would confuse every view that lists items.
        var seen = Set<UUID>()
        let items = (read?.items ?? []).compactMap(\.item).filter { seen.insert($0.id).inserted }
        if let data, let same = try? JSONEncoder().encode(Index(items: items)), PreferenceAside.isSameJSON(data, same) {
            return items
        }
        isIndexLocked = !(data.map(folder.keepIndexAside) ?? false)
        return items + recovered(except: Self.boxes(of: items))
    }

    private func recovered(except known: Set<UUID>) -> [ShelfItem] {
        folder.boxes().filter { !known.contains($0) }.flatMap { box in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.boxURL(box).path)) ?? []
            return names.filter { !$0.hasPrefix(".") }.sorted().compactMap { name -> ShelfItem? in
                guard let path = folder.ownedPath(box: box, name: name) else { return nil }
                let facts = Self.facts(of: URL(fileURLWithPath: path))
                return ShelfItem(
                    name: name, kind: facts.kind, byteCount: facts.byteCount,
                    source: .owned(box: box, fileName: name), addedAt: Date()
                )
            }
        }
    }

    // MARK: Saving

    /// Writes the list. Calls may arrive out of order: an older generation
    /// than the last one written is dropped.
    func save(_ items: [ShelfItem], generation: Int, keepsItems: Bool) -> Bool {
        guard generation > lastGeneration else { return true }
        lastGeneration = generation
        guard keepsItems else {
            folder.deleteIndex()
            return true
        }
        guard !isIndexLocked else { return false }
        do {
            try folder.prepare()
            let data = try JSONEncoder().encode(Index(items: items))
            try data.write(to: folder.indexFile, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: folder.indexFile.path)
            return true
        } catch {
            return false
        }
    }

    // MARK: Content without a file

    /// Writes `content` in a box of its own. Uncompressed TIFF, which is what
    /// a drag often carries, becomes PNG.
    func write(_ content: ShelfContent, name: String) -> Written? {
        var data = content.data
        var type = content.type
        if type.conforms(to: .tiff), let png = Self.png(from: data) {
            data = png
            type = .png
        }
        guard !data.isEmpty, let box = try? folder.makeBox() else { return nil }
        let fileName = Self.fileName(name, type: type)
        guard let url = folder.location(box: box, name: fileName),
              (try? data.write(to: url, options: .withoutOverwriting)) != nil
        else {
            folder.deleteBox(box)
            return nil
        }
        return Written(
            box: box, fileName: fileName, kind: ShelfItemKind(contentType: type, isDirectory: false),
            byteCount: Int64(data.count)
        )
    }

    /// Takes in a file another application wrote in `box`. `nil` when it is
    /// not there, or not really in the box.
    func adopt(_ url: URL, box: UUID, name: String) -> Written? {
        let delivered = url.lastPathComponent
        guard folder.ownedPath(box: box, name: delivered) != nil else { return nil }
        var fileName = delivered
        if name != delivered, folder.rename(box: box, from: delivered, to: name) { fileName = name }
        guard let location = folder.location(box: box, name: fileName) else { return nil }
        let facts = Self.facts(of: location)
        return Written(
            box: box, fileName: fileName, kind: facts.kind,
            byteCount: facts.byteCount ?? ShelfFolder.byteCount(of: location)
        )
    }

    // MARK: Deleting (through `ShelfFolder`, always)

    func delete(_ sources: [ShelfItem.Source]) {
        for case .owned(let box, let name) in sources { folder.delete(box: box, name: name) }
    }

    func deleteBox(_ box: UUID) { folder.deleteBox(box) }

    /// Forgets everything MONO wrote for the Shelf. Originals are not here.
    func erase() {
        folder.deleteIndex()
        folder.deleteBoxes(except: [])
    }

    // MARK: Helpers

    static func boxes(of items: [ShelfItem]) -> Set<UUID> {
        Set(items.compactMap { if case .owned(let box, _) = $0.source { box } else { nil } })
    }

    static func facts(of url: URL) -> (kind: ShelfItemKind, byteCount: Int64?) {
        let values = try? url.resourceValues(forKeys: [.contentTypeKey, .isDirectoryKey, .fileSizeKey])
        let isDirectory = values?.isDirectory == true
        return (
            ShelfItemKind(contentType: values?.contentType, isDirectory: isDirectory),
            isDirectory ? nil : values?.fileSize.map(Int64.init)
        )
    }

    /// `name` with the extension of `type`, unless it already has one that fits.
    static func fileName(_ name: String, type: UTType) -> String {
        let ext = (name as NSString).pathExtension
        if !ext.isEmpty, let own = UTType(filenameExtension: ext), own.conforms(to: type) { return name }
        guard let wanted = type.preferredFilenameExtension else { return name }
        let isExtension = !ext.isEmpty && UTType(filenameExtension: ext)?.isDeclared == true
        return "\(isExtension ? (name as NSString).deletingPathExtension : name).\(wanted)"
    }

    static func png(from data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}

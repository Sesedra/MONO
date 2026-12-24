// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import UniformTypeIdentifiers

/// What the Shelf notes about a file when it is placed.
struct ShelfDescription: Sendable, Equatable {
    var name: String
    var kind: ShelfItemKind
    var byteCount: Int64?
    var childCount: Int?
    var bookmark: Data
    /// Recognises the same file placed twice.
    var path: String
}

/// What a bookmark leads to now.
struct ShelfLookup: Sendable, Equatable {
    var resolution: ShelfResolution
    /// The bookmark made again, when the system said the old one was stale.
    var refreshedBookmark: Data?
    var name: String?
    var byteCount: Int64?
    var childCount: Int?

    init(_ status: ShelfItemStatus, url: URL? = nil) {
        resolution = ShelfResolution(status: status, url: url)
    }
}

/// References to the user's files. The live one uses system bookmarks; both
/// calls may block on a slow disk and are made off the main thread.
protocol ShelfReferencing: Sendable {
    /// `nil` when there is no such file or it cannot be referenced.
    func describe(_ url: URL) -> ShelfDescription?
    func look(up bookmark: Data) -> ShelfLookup
    /// The path noted in the bookmark, read without touching the disk.
    func recordedPath(of bookmark: Data) -> String?
}

struct SystemShelfReferences: ShelfReferencing {
    private static let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .fileSizeKey, .contentTypeKey]

    func describe(_ url: URL) -> ShelfDescription? {
        guard url.isFileURL, let values = try? url.resourceValues(forKeys: Self.keys),
              let bookmark = try? url.bookmarkData(
                  options: [], includingResourceValuesForKeys: [.pathKey, .volumeURLKey], relativeTo: nil
              )
        else { return nil }
        let isDirectory = values.isDirectory == true
        return ShelfDescription(
            name: url.lastPathComponent,
            kind: ShelfItemKind(contentType: values.contentType, isDirectory: isDirectory),
            byteCount: isDirectory ? nil : values.fileSize.map(Int64.init),
            childCount: isDirectory ? Self.childCount(of: url) : nil,
            bookmark: bookmark,
            path: Self.canonicalPath(url)
        )
    }

    func look(up bookmark: Data) -> ShelfLookup {
        var isStale = false
        // Looking must never raise a dialog or mount a disk.
        guard let url = try? URL(
            resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
            relativeTo: nil, bookmarkDataIsStale: &isStale
        ), let values = try? url.resourceValues(forKeys: Self.keys) else {
            return ShelfLookup(failure(of: bookmark))
        }
        var lookup = ShelfLookup(Self.isInTrash(url) ? .inTrash : .available, url: url)
        lookup.name = url.lastPathComponent
        lookup.byteCount = values.isDirectory == true ? nil : values.fileSize.map(Int64.init)
        lookup.childCount = values.isDirectory == true ? Self.childCount(of: url) : nil
        if isStale {
            lookup.refreshedBookmark = try? url.bookmarkData(
                options: [], includingResourceValuesForKeys: [.pathKey, .volumeURLKey], relativeTo: nil
            )
        }
        return lookup
    }

    /// What Finder would count: one level, hidden files left out. A package
    /// is one thing.
    static func childCount(of url: URL) -> Int? {
        guard (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage != true else { return nil }
        return try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [], options: [.skipsHiddenFiles]
        ).count
    }

    func recordedPath(of bookmark: Data) -> String? {
        URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: bookmark)?.path
    }

    private func failure(of bookmark: Data) -> ShelfItemStatus {
        let recorded = URL.resourceValues(forKeys: [.pathKey, .volumeURLKey], fromBookmarkData: bookmark)
        let mounted = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil) ?? []
        return Self.classify(path: recorded?.path, volume: recorded?.volume?.path, mounted: mounted.map(\.path))
    }

    /// Why a bookmark leads nowhere. Pure, so that the case of a disk that
    /// was unplugged is tested without one.
    static func classify(path: String?, volume: String?, mounted: [String]) -> ShelfItemStatus {
        guard let path else { return .invalidReference }
        func normal(_ path: String) -> String { path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path }
        let mounted = Set(mounted.map(normal))
        if let volume, normal(volume) != "/", !mounted.contains(normal(volume)) { return .volumeUnavailable }
        let parts = path.split(separator: "/")
        if parts.count >= 2, parts[0] == "Volumes", !mounted.contains("/Volumes/\(parts[1])") { return .volumeUnavailable }
        return .missing
    }

    /// `~/.Trash`, or `.Trashes/<uid>` at the root of another disk.
    static func isInTrash(_ url: URL) -> Bool {
        url.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
    }

    /// The folder resolved, the last component kept: a link placed on the
    /// Shelf is the link, not what it points to.
    static func canonicalPath(_ url: URL) -> String {
        let parent = url.deletingLastPathComponent()
        let folder = ShelfFolder.resolved(parent.path) ?? parent.standardizedFileURL.path
        return (folder as NSString).appendingPathComponent(url.lastPathComponent)
    }
}

/// Runs what may block on a disk or a server: a few at a time, never on the
/// main thread, and never on the threads Swift's tasks share.
enum ShelfWork {
    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
        return queue
    }()

    static func run<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.addOperation { continuation.resume(returning: work()) }
        }
    }
}

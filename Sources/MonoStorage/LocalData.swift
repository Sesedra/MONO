// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Where MONO keeps data on disk, and how much is there.
/// Backs the Privacy pane: everything listed is real and local.
public struct LocalDataLocations: Sendable {
    public let bundleIdentifier: String
    public let applicationSupport: URL
    public let preferencesFile: URL
    /// Answers of connected features, in the user's Caches: macOS may erase
    /// them, and backups leave them out.
    public let networkCache: URL

    public static let primaryBundleIdentifier = "studio.sedra.mono"

    public init(bundleIdentifier: String, fileManager: FileManager = .default) {
        self.bundleIdentifier = bundleIdentifier
        let library = fileManager.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // MONO itself keeps the readable folder name. Any other copy (a
        // measurement or demo build with its own identifier) gets its own
        // folder, so it can neither read nor erase the user's data.
        let folder = bundleIdentifier == Self.primaryBundleIdentifier ? "MONO" : bundleIdentifier
        applicationSupport = support.appendingPathComponent(folder, isDirectory: true)
        preferencesFile = library
            .appendingPathComponent("Preferences", isDirectory: true)
            .appendingPathComponent("\(bundleIdentifier).plist")
        networkCache = fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(bundleIdentifier, isDirectory: true)
            .appendingPathComponent("Connected", isDirectory: true)
    }

    /// Location reserved for the SQLite database. Not created until a module needs it.
    public var databaseFile: URL { applicationSupport.appendingPathComponent("mono.sqlite") }

    public struct Item: Sendable, Identifiable, Equatable {
        public let title: String
        public let url: URL
        /// `nil` when the file or folder does not exist.
        public let byteCount: Int64?
        public var id: URL { url }
    }

    public func inventory(fileManager: FileManager = .default) -> [Item] {
        [
            Item(title: "Preferences", url: preferencesFile, byteCount: Self.size(of: preferencesFile, fileManager)),
            Item(title: "Application data", url: applicationSupport, byteCount: Self.size(of: applicationSupport, fileManager)),
            Item(title: "Answers from the network", url: networkCache, byteCount: Self.size(of: networkCache, fileManager)),
        ]
    }

    /// Deletes the Application Support folder and the network's answers. Preferences are cleared separately
    /// through `PreferencesStoring.removeAll()` so in-memory state stays coherent.
    public func removeApplicationData(fileManager: FileManager = .default) throws {
        for folder in [networkCache, applicationSupport] where fileManager.fileExists(atPath: folder.path) {
            try fileManager.removeItem(at: folder)
        }
    }

    static func size(of url: URL, _ fileManager: FileManager) -> Int64? {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return nil }
        if !isDirectory.boolValue {
            return (try? fileManager.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
        }
        var total: Int64 = 0
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: keys) else { return 0 }
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: Set(keys))
            if values?.isRegularFile == true { total += Int64(values?.fileSize ?? 0) }
        }
        return total
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Lists installed applications from the standard application folders.
///
/// Each folder is listed one level deep, plus one level into its plain
/// subfolders (`Utilities`, a vendor's folder). Nothing is scanned
/// recursively and nothing runs between two openings of the palette: the
/// list is refreshed when the palette opens and a folder's modification date
/// has changed, which is what installing or removing an application does.
/// The reasons for this choice over a Spotlight query are in `docs/command.md`.
@MainActor
public final class InstalledApplicationCatalog: ApplicationCatalogProviding {
    /// Where to look. Folders that do not exist are skipped.
    public struct Roots: Equatable, Sendable {
        public var folders: [String]
        /// Application bundles that live outside those folders.
        public var bundles: [String]

        public init(folders: [String], bundles: [String] = []) {
            self.folders = folders
            self.bundles = bundles
        }

        /// `/Applications`, the user's `~/Applications`, the system
        /// applications and utilities, the Cryptex that holds Safari, and
        /// the Finder.
        public static var standard: Roots {
            var folders: [String] = []
            for url in FileManager.default.urls(for: .applicationDirectory, in: [.localDomainMask, .userDomainMask, .systemDomainMask]) {
                folders.append(url.path)
            }
            folders.append("/System/Cryptexes/App/System/Applications")
            folders.append("/System/Library/CoreServices/Applications")
            var seen = Set<String>()
            return Roots(
                folders: folders.filter { seen.insert($0).inserted },
                bundles: ["/System/Library/CoreServices/Finder.app"]
            )
        }
    }

    /// Bounds of one listing, so a strange folder cannot make it long.
    public nonisolated static let maximumSubfoldersPerRoot = 48
    public nonisolated static let maximumApplications = 600

    public private(set) var applications: [CommandApplication] = []
    /// How long the last listing took, for diagnostics.
    public private(set) var lastScanDuration: Duration?

    private let roots: Roots
    private let excludedIdentifiers: Set<String>
    private var signature: [String: Date]?
    private var refreshTask: Task<Bool, Never>?

    public init(roots: Roots = .standard, excludedIdentifiers: [String] = []) {
        self.roots = roots
        self.excludedIdentifiers = Set(excludedIdentifiers)
    }

    @discardableResult
    public func refreshIfNeeded(force: Bool = false) async -> Bool {
        // One listing at a time: a second caller waits for the first.
        if let refreshTask { return await refreshTask.value }
        let roots = roots
        let excluded = excludedIdentifiers
        let known = force ? nil : signature
        let task = Task { [weak self] () -> Bool in
            let clock = ContinuousClock()
            let start = clock.now
            let scan = await Task.detached(priority: .userInitiated) { () -> Scan? in
                if let known, Self.signature(of: roots, knownFolders: Array(known.keys)) == known { return nil }
                return Self.scan(roots, excluding: excluded)
            }.value
            guard let self, let scan, !Task.isCancelled else { return false }
            self.signature = scan.signature
            self.lastScanDuration = clock.now - start
            guard scan.applications != self.applications else { return false }
            self.applications = scan.applications
            return true
        }
        refreshTask = task
        let changed = await task.value
        refreshTask = nil
        return changed
    }

    public func reset() {
        refreshTask?.cancel()
        refreshTask = nil
        applications = []
        signature = nil
    }

    // MARK: Listing (off the main actor)

    struct Scan: Sendable {
        var applications: [CommandApplication]
        /// Modification date of every folder that was listed.
        var signature: [String: Date]
    }

    /// The modification dates of the folders of the last listing. A folder's
    /// date changes when an entry is added, removed or renamed in it.
    nonisolated static func signature(of roots: Roots, knownFolders: [String]) -> [String: Date] {
        var result: [String: Date] = [:]
        for folder in Set(roots.folders + knownFolders) {
            if let date = modificationDate(of: folder) { result[folder] = date }
        }
        return result
    }

    private nonisolated static func modificationDate(of path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    nonisolated static func scan(_ roots: Roots, excluding excluded: Set<String>) -> Scan {
        let manager = FileManager.default
        var signature: [String: Date] = [:]
        var found: [CommandApplication] = []
        var seenIdentifiers = Set<String>()
        var seenPaths = Set<String>()

        func add(bundleAt url: URL) {
            guard found.count < maximumApplications else { return }
            let path = url.resolvingSymlinksInPath().path
            guard seenPaths.insert(path).inserted, let application = describe(bundleAt: url) else { return }
            guard !excluded.contains(application.id), seenIdentifiers.insert(application.id).inserted else { return }
            found.append(application)
        }

        func list(_ folder: String, descend: Bool) {
            guard let date = modificationDate(of: folder) else { return }
            signature[folder] = date
            let url = URL(fileURLWithPath: folder, isDirectory: true)
            guard let entries = try? manager.contentsOfDirectory(
                at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
            ) else { return }
            var subfolders = 0
            for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                if entry.pathExtension.lowercased() == "app" {
                    add(bundleAt: entry)
                } else if descend, subfolders < maximumSubfoldersPerRoot,
                          (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
                          entry.pathExtension.isEmpty || entry.pathExtension == "localized" {
                    subfolders += 1
                    list(entry.path, descend: false)
                }
            }
        }

        for folder in roots.folders { list(folder, descend: true) }
        for bundle in roots.bundles where manager.fileExists(atPath: bundle) {
            add(bundleAt: URL(fileURLWithPath: bundle, isDirectory: true))
        }
        found.sort {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        return Scan(applications: found, signature: signature)
    }

    /// Name, identifier and other names of one bundle, read from its
    /// `Info.plist` and from the Finder's display name.
    nonisolated static func describe(bundleAt url: URL) -> CommandApplication? {
        let fileName = url.deletingPathExtension().lastPathComponent
        guard !fileName.isEmpty else { return nil }
        var displayName = FileManager.default.displayName(atPath: url.path)
        if displayName.lowercased().hasSuffix(".app") { displayName = String(displayName.dropLast(4)) }
        if displayName.isEmpty { displayName = fileName }

        let info = infoDictionary(ofBundleAt: url)
        var alternates: [String] = []
        for candidate in [
            fileName,
            info["CFBundleDisplayName"] as? String,
            info["CFBundleName"] as? String,
        ] {
            if let candidate, !candidate.isEmpty, candidate != displayName, !alternates.contains(candidate) {
                alternates.append(candidate)
            }
        }
        return CommandApplication(
            id: (info["CFBundleIdentifier"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? url.path,
            name: displayName,
            alternateNames: alternates,
            path: url.path
        )
    }

    /// The bundle's `Info.plist`, read as a file: `Bundle(url:)` would keep
    /// every bundle it is asked about in memory for the life of the process.
    /// Falls back to `Bundle` for layouts that are not the macOS one.
    private nonisolated static func infoDictionary(ofBundleAt url: URL) -> [String: Any] {
        let plist = url.appendingPathComponent("Contents/Info.plist")
        if let data = try? Data(contentsOf: plist, options: .mappedIfSafe),
           let dictionary = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            return dictionary
        }
        return Bundle(url: url)?.infoDictionary ?? [:]
    }
}

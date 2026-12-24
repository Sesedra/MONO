// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import MonoCommand

/// A folder of invented application bundles in the temporary directory.
final class ApplicationSandbox: Sendable {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("mono-command-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func folder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    func bundle(_ name: String, in folder: URL, identifier: String?, bundleName: String? = nil) throws -> URL {
        let bundle = folder.appendingPathComponent("\(name).app", isDirectory: true)
        let contents = bundle.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        var info: [String: Any] = ["CFBundlePackageType": "APPL"]
        if let identifier { info["CFBundleIdentifier"] = identifier }
        if let bundleName { info["CFBundleName"] = bundleName }
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        return bundle
    }
}

@MainActor
@Suite("Application catalogue")
struct ApplicationCatalogTests {
    @Test("lists bundles one level deep and one level into plain subfolders, never further")
    func listing() async throws {
        let sandbox = try ApplicationSandbox()
        let applications = try sandbox.folder("Applications")
        try sandbox.bundle("Zeta", in: applications, identifier: "test.zeta")
        try sandbox.bundle("Alpha Editor", in: applications, identifier: "test.alpha", bundleName: "Alpha")
        try sandbox.bundle("Tool", in: try sandbox.folder("Applications/Utilities"), identifier: "test.tool")
        try sandbox.bundle("Buried", in: try sandbox.folder("Applications/Utilities/Deeper"), identifier: "test.buried")
        try sandbox.bundle(".Hidden", in: applications, identifier: "test.hidden")
        try sandbox.bundle("Inner", in: try sandbox.bundle("Outer", in: applications, identifier: "test.outer"), identifier: "test.inner")
        try Data("not an application".utf8).write(to: applications.appendingPathComponent("Readme.txt"))
        try sandbox.bundle("No Identifier", in: applications, identifier: nil)

        let catalog = InstalledApplicationCatalog(roots: .init(folders: [applications.path, "/nonexistent/folder"]))
        #expect(catalog.applications.isEmpty)
        #expect(await catalog.refreshIfNeeded(force: false))
        #expect(catalog.applications.map(\.name) == ["Alpha Editor", "No Identifier", "Outer", "Tool", "Zeta"])
        let alpha = try #require(catalog.applications.first)
        #expect(alpha.id == "test.alpha")
        #expect(alpha.alternateNames == ["Alpha"])
        #expect(alpha.path.hasSuffix("/Applications/Alpha Editor.app"))
        // Without an identifier, the path stands in.
        #expect(catalog.applications[1].id.hasSuffix("/No Identifier.app"))
        #expect(catalog.lastScanDuration != nil)
    }

    @Test("the same application in two folders is listed once; excluded identifiers are left out")
    func deduplication() async throws {
        let sandbox = try ApplicationSandbox()
        let first = try sandbox.folder("First")
        let second = try sandbox.folder("Second")
        try sandbox.bundle("Editor", in: first, identifier: "test.editor")
        try sandbox.bundle("Editor Copy", in: second, identifier: "test.editor")
        try sandbox.bundle("Self", in: second, identifier: "studio.sedra.mono")
        let extra = try sandbox.bundle("Elsewhere", in: try sandbox.folder("Core"), identifier: "test.elsewhere")
        let catalog = InstalledApplicationCatalog(
            roots: .init(folders: [first.path, second.path], bundles: [extra.path, "/nonexistent.app"]),
            excludedIdentifiers: ["studio.sedra.mono"]
        )
        await catalog.refreshIfNeeded(force: false)
        #expect(catalog.applications.map(\.name) == ["Editor", "Elsewhere"])
    }

    @Test("nothing is listed again until a folder changes; installing or removing is noticed")
    func refresh() async throws {
        let sandbox = try ApplicationSandbox()
        let applications = try sandbox.folder("Applications")
        let utilities = try sandbox.folder("Applications/Utilities")
        try sandbox.bundle("One", in: applications, identifier: "test.one")
        let catalog = InstalledApplicationCatalog(roots: .init(folders: [applications.path]))
        #expect(await catalog.refreshIfNeeded(force: false))
        #expect(await !catalog.refreshIfNeeded(force: false))
        // Forced, with nothing new: listed again, and the list is the same.
        #expect(await !catalog.refreshIfNeeded(force: true))

        try sandbox.bundle("Two", in: utilities, identifier: "test.two")
        #expect(await catalog.refreshIfNeeded(force: false))
        #expect(catalog.applications.map(\.name) == ["One", "Two"])

        try FileManager.default.removeItem(at: applications.appendingPathComponent("One.app"))
        #expect(await catalog.refreshIfNeeded(force: false))
        #expect(catalog.applications.map(\.name) == ["Two"])

        catalog.reset()
        #expect(catalog.applications.isEmpty)
        #expect(await catalog.refreshIfNeeded(force: false))
        #expect(catalog.applications.map(\.name) == ["Two"])
    }

    @Test("a folder full of subfolders is bounded")
    func bounds() async throws {
        let sandbox = try ApplicationSandbox()
        let applications = try sandbox.folder("Applications")
        for index in 0..<(InstalledApplicationCatalog.maximumSubfoldersPerRoot + 10) {
            let name = String(format: "Vendor %03d", index)
            try sandbox.bundle("App \(name)", in: try sandbox.folder("Applications/\(name)"), identifier: "test.vendor.\(index)")
        }
        let catalog = InstalledApplicationCatalog(roots: .init(folders: [applications.path]))
        await catalog.refreshIfNeeded(force: false)
        #expect(catalog.applications.count == InstalledApplicationCatalog.maximumSubfoldersPerRoot)
    }

    @Test("the standard folders are the documented ones")
    func standardRoots() {
        let roots = InstalledApplicationCatalog.Roots.standard
        #expect(roots.folders.contains("/Applications"))
        #expect(roots.folders.contains("/System/Applications"))
        #expect(roots.folders.contains(NSHomeDirectory() + "/Applications"))
        #expect(roots.folders.contains("/System/Cryptexes/App/System/Applications"))
        #expect(roots.bundles == ["/System/Library/CoreServices/Finder.app"])
        #expect(Set(roots.folders).count == roots.folders.count)
    }

    // Reads the names of the applications installed on this Mac, and nothing
    // else. Asserts only on what every Mac has.
    @Test("on this Mac: the system's applications are found, once each, quickly")
    func realSystem() async throws {
        let catalog = InstalledApplicationCatalog()
        let clock = ContinuousClock()
        let started = clock.now
        #expect(await catalog.refreshIfNeeded(force: false))
        let elapsed = clock.now - started
        let applications = catalog.applications
        #expect(applications.count >= 20)
        #expect(applications.count <= InstalledApplicationCatalog.maximumApplications)
        #expect(Set(applications.map(\.id)).count == applications.count)
        #expect(applications.allSatisfy { $0.path.lowercased().hasSuffix(".app") && !$0.name.isEmpty })
        #expect(applications.allSatisfy { !$0.name.lowercased().hasSuffix(".app") })
        for identifier in ["com.apple.finder", "com.apple.Safari", "com.apple.systempreferences", "com.apple.Terminal"] {
            #expect(applications.contains { $0.id == identifier }, "missing \(identifier)")
        }
        // Wide limits: they catch a hang, not a slow disk (27 s was measured on
        // a shared Intel build machine running three other groups).
        #expect(elapsed < .seconds(90))
        // Nothing changed in the meantime: the second opening lists nothing.
        let again = clock.now
        #expect(await !catalog.refreshIfNeeded(force: false))
        #expect(clock.now - again < .seconds(20))
    }
}

@MainActor
@Suite("File search")
struct FileSearchTests {
    @Test("the words of a query, at most four")
    func tokens() {
        #expect(SpotlightFileSearch.tokens(of: "  annual   report 2026 ") == ["annual", "report", "2026"])
        #expect(SpotlightFileSearch.tokens(of: "a b c d e f") == ["a", "b", "c", "d"])
        #expect(SpotlightFileSearch.tokens(of: "   ").isEmpty)
    }

    @Test("wildcards typed by the user are text, not wildcards")
    func escaping() {
        #expect(SpotlightFileSearch.escapedForLike("report") == "report")
        #expect(SpotlightFileSearch.escapedForLike("*") == "\\*")
        #expect(SpotlightFileSearch.escapedForLike("a?b*c\\d") == "a\\?b\\*c\\\\d")
        let format = SpotlightFileSearch.predicate(for: ["a*b", "it's \"quoted\""]).predicateFormat
        #expect(format.contains("kMDItemFSName LIKE[cd]"))
        #expect(format.contains("kMDItemDisplayName LIKE[cd]"))
        #expect(format.contains(" AND "))
        #expect(format.contains(" OR "))
        // The user's text is an escaped constant inside the predicate.
        #expect(format.contains("a\\\\*b"))
    }

    @Test("one word is not wrapped in an AND: NSMetadataQuery raises an exception for an AND of one")
    func singleToken() throws {
        let single = SpotlightFileSearch.predicate(for: ["report"])
        let compound = try #require(single as? NSCompoundPredicate)
        #expect(compound.compoundPredicateType == .or)
        #expect(compound.subpredicates.count == 2)
        let several = try #require(SpotlightFileSearch.predicate(for: ["annual", "report"]) as? NSCompoundPredicate)
        #expect(several.compoundPredicateType == .and)
        #expect(several.subpredicates.count == 2)
    }

    @Test("the scopes")
    func scopes() throws {
        let home = SpotlightFileSearch.scopes(for: .home)
        #expect(home.count == 1)
        #expect(home.first as? String == NSMetadataQueryUserHomeScope)
        let common = try #require(SpotlightFileSearch.scopes(for: .commonFolders) as? [URL])
        #expect(Set(common.map(\.lastPathComponent)) == ["Desktop", "Documents", "Downloads"])
        #expect(common.allSatisfy { $0.path.hasPrefix(NSHomeDirectory()) })
    }

    @Test("what is not a document of the user's is left out")
    func presentable() {
        let home = "/Users/someone"
        func ok(_ path: String, _ tree: [String] = ["public.data"]) -> Bool {
            SpotlightFileSearch.isPresentable(path: home + path, contentTypeTree: tree)
        }
        #expect(ok("/Documents/Report.pdf"))
        #expect(ok("/Desktop/Folder", ["public.folder"]))
        #expect(!ok("/Library/Caches/report.cache"))
        #expect(!ok("/Documents/.hidden"))
        #expect(!ok("/.config/report.toml"))
        #expect(!ok("/Applications/Editor.app", ["com.apple.application-bundle"]))
        #expect(!ok("/Applications/Editor.app/Contents/Resources/report.png"))
        #expect(!ok("/Developer/Thing.framework/Headers/report.h"))
    }

    // Asks the real index about an empty temporary folder: nothing of the
    // user's is searched, and nothing can be found.
    @Test("a real query on an empty folder answers within its budget and leaves nothing running")
    func liveQuery() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("mono-command-search-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let search = SpotlightFileSearch(scopeOverride: [folder])
        let clock = ContinuousClock()
        let started = clock.now
        let outcome = await search.search(
            FileSearchRequest(text: "zz*qq? it's \"x\" \\", scope: .home, limit: 5, timeBudget: 1)
        )
        #expect(clock.now - started < .seconds(8))
        switch outcome {
        case .hits(let hits, _): #expect(hits.isEmpty)
        case .unavailable: break
        }
        #expect(search.activeSearchCount == 0)
        // One word, then the most words a query keeps.
        for text in ["single", "one two three four five six"] {
            let request = FileSearchRequest(text: text, scope: .home, limit: 5, timeBudget: 1)
            switch await search.search(request) {
            case .hits(let hits, _): #expect(hits.isEmpty)
            case .unavailable: break
            }
        }
        #expect(search.activeSearchCount == 0)
        // Nothing to ask: no query is started at all.
        #expect(await search.search(FileSearchRequest(text: "  ", scope: .home, limit: 5, timeBudget: 1)) == .hits([], isComplete: true))
        #expect(await search.search(FileSearchRequest(text: "a", scope: .home, limit: 0, timeBudget: 1)) == .hits([], isComplete: true))
    }

    @Test("cancelling the task, or cancelling everything, ends a real query at once")
    func liveCancellation() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("mono-command-search-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let search = SpotlightFileSearch(scopeOverride: [folder])
        let request = FileSearchRequest(text: "nothing-here", scope: .home, limit: 5, timeBudget: 30)

        let cancelled = Task { await search.search(request) }
        cancelled.cancel()
        _ = await cancelled.value
        await settle()
        #expect(search.activeSearchCount == 0)

        let swept = Task { await search.search(request) }
        await settle()
        search.cancelAll()
        _ = await swept.value
        #expect(search.activeSearchCount == 0)
    }
}

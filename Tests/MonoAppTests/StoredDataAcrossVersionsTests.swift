// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoClipboard
import MonoCore
import MonoStorage
import Testing
import UniformTypeIdentifiers
@testable import MonoApp
@testable import MonoShelf

/// Data that one version of MONO writes and another opens.
///
/// In the suite: one version, write, open, use, open again, in a temporary
/// folder. `scripts/dev/versions.sh` puts this same file in the source of an
/// older version and gives both the same test folder, one step each: then two
/// versions really read each other. It uses only what 0d421f7 already had.
///
///     MONO_DATA_FOLDER  the data folder of a test copy (Clipboard, Shelf, Lyrics)
///     MONO_DATA_DOMAIN  its preferences; must end with `.qa`
///     MONO_DATA_STEP    write, use or check
@Suite("Stored data, from one version to another", .serialized)
@MainActor
struct StoredDataAcrossVersionsTests {
    enum Step: String { case write, use, check }

    /// Invented, and different from the default of each.
    static var preferences: [String: Any] {
        let id = "7B0E7F64-1A0B-4B8B-9C9A-0D6C0D8A2A11"
        return [
            "app.appearance": "dark", "app.language": "fr", "app.motion": "reduced", "app.transparency": "reduced",
            "app.hasCompletedOnboarding": true,
            "clipboard.maxItems": 200, "clipboard.maxAgeDays": 90, "clipboard.oneTimeCodes": "keep", "clipboard.paused": true,
            "clipboard.excludedApps": "com.example.vault", "clipboard.capturesImages": false,
            "command.fileScope": "home", "command.maxFileResults": 12,
            "command.usage": Data(#"{"version":1,"favourites":["app:a"],"recents":[{"id":"action:b","count":3,"lastUsed":1700000000}]}"#.utf8),
            "creative.colorFormat": "hsl", "creative.colorHistory": Data(#"["FF5C9A","00000080"]"#.utf8),
            "creative.palettes": Data(#"[{"id":"\#(id)","name":"Sea","colors":["0A84FF"]}]"#.utf8),
            "island.widgetOrder": Data(#"["clock","battery"]"#.utf8), "island.density": "compact", "island.openTrigger": "click",
            "island.hoverDelayMilliseconds": 400, "island.activityDuration": 4.0,
            "monitor.refreshSeconds": 5, "shelf.afterDragOut": "remove", "shelf.maxItems": 30,
            "weather.place": Data(#"{"name":"Lyon","region":"France","latitude":45.76,"longitude":4.84}"#.utf8), "weather.unit": "celsius",
            "windows.gap": 8,
            "windows.profiles": Data(#"[{"id":"\#(id)","name":"Work","assignments":[{"id":"\#(id)","bundleID":"com.example.a","placement":{"layout":"leftHalf"},"display":"display:X","fallback":"skip"}]}]"#.utf8),
            "shortcut.app.openControl": "none", "shortcut.island.toggle": "none", "shortcut.clipboard.showHistory": "none",
            "shortcut.command.show": "none", "shortcut.shelf.toggle": "none", "shortcut.creative.open": "none", "shortcut.monitor.toggle": "none",
            // What a version does not know it leaves alone.
            "from.another.version": "kept",
        ]
    }

    static let rich = Data(#"{\rtf1 rich}"#.utf8)
    static let notes = Data("a note without a file".utf8)
    static let lyrics = ["a1.lrc": "[00:01.00]first\n[00:02.00]second\n", "a1.shift": "-750", "b2.lrc": "words without times\n"]

    private func clipboard(_ folder: URL) throws -> URL { folder.appendingPathComponent("Clipboard", isDirectory: true) }

    private func openShelf(_ folder: URL) async throws -> (ShelfStore, [ShelfItem]) {
        let store = ShelfStore(directory: folder.appendingPathComponent("Shelf", isDirectory: true))
        return (store, try await store.open(keepsItems: true))
    }

    // MARK: Steps

    private func write(_ folder: URL, _ domain: String) async throws {
        let store = try await ClipboardStore(directory: try clipboard(folder))
        let source = ClipboardSourceApp(bundleID: "com.example.editor", name: "Editor")
        let start = Date().addingTimeInterval(-600)
        let contents = [
            ClipboardContent(kind: .text, body: .text("plain, été 🎧"), rtf: Self.rich),
            ClipboardContent(kind: .link, body: .text("https://example.com/page")),
            ClipboardContent(kind: .color, body: .text("#FF5C9A")),
            ClipboardContent(kind: .file, body: .files(["/tmp/one.txt", "/tmp/folder/"])),
            ClipboardContent(kind: .image, body: .image(Self.png, typeIdentifier: UTType.png.identifier)),
        ]
        for (index, content) in contents.enumerated() {
            let id = try await store.insert(content, source: source, at: start.addingTimeInterval(Double(index))).id
            if index == 0 { try await store.setFavourite(id, true) }
        }
        await store.close()

        let (shelf, none) = try await openShelf(folder)
        #expect(none.isEmpty)
        let written = try #require(await shelf.write(ShelfContent(data: Self.notes, type: .plainText), name: "note"))
        let original = folder.appendingPathComponent("original.txt")
        try Self.notes.write(to: original)
        let found = try #require(SystemShelfReferences().describe(original))
        let items = [
            ShelfItem(name: written.fileName, kind: written.kind, byteCount: written.byteCount,
                      source: .owned(box: written.box, fileName: written.fileName), addedAt: start),
            ShelfItem(name: found.name, kind: found.kind, byteCount: found.byteCount, source: .original(bookmark: found.bookmark), addedAt: start),
        ]
        #expect(await shelf.save(items, generation: 1, keepsItems: true))

        // By hand: an older version has no library of lyrics.
        let words = folder.appendingPathComponent("Lyrics", isDirectory: true)
        try FileManager.default.createDirectory(at: words, withIntermediateDirectories: true)
        for (name, text) in Self.lyrics { try Data(text.utf8).write(to: words.appendingPathComponent(name)) }

        let defaults = try #require(UserDefaults(suiteName: domain))
        for (key, value) in Self.preferences { defaults.set(value, forKey: UserDefaultsPreferences.keyPrefix + key) }
    }

    /// What a day of use adds: one more of each, and nothing taken away.
    private func use(_ folder: URL, _ domain: String) async throws {
        let store = try await ClipboardStore(directory: try clipboard(folder))
        let before = try await store.count()
        _ = try await store.insert(ClipboardContent(kind: .text, body: .text("used \(UUID().uuidString)")))
        _ = try await store.prune(ClipboardRetentionPolicy())
        #expect(try await store.count() == before + 1)
        await store.close()

        let (shelf, items) = try await openShelf(folder)
        let written = try #require(await shelf.write(ShelfContent(data: Self.notes, type: .plainText), name: "used"))
        let added = ShelfItem(name: written.fileName, kind: written.kind, byteCount: written.byteCount,
                              source: .owned(box: written.box, fileName: written.fileName), addedAt: Date())
        #expect(await shelf.save([added] + items, generation: 1, keepsItems: true))

        let rig = WiringRig(preferences: try #require(UserDefaultsPreferences(suiteName: domain)))
        rig.services.windowsSettings.gap = 8
        withExtendedLifetime(rig) {}
    }

    private func check(_ folder: URL, _ domain: String) async throws {
        let store = try await ClipboardStore(directory: try clipboard(folder))
        #expect(await store.recheckHealth() == .healthy)
        let items = try await store.page(limit: 200)
        let first = Array(items.filter { $0.sourceBundleID == "com.example.editor" }.reversed())
        #expect(first.map(\.kind) == [.text, .link, .color, .file, .image])
        #expect(first.map(\.isFavourite) == [true, false, false, false, false])
        try #require(first.count == 5)
        let text = try #require(try await store.content(first[0].id))
        #expect(text.body == .text("plain, été 🎧") && text.rtf == Self.rich)
        #expect(try await store.content(first[3].id)?.body == .files(["/tmp/one.txt", "/tmp/folder/"]))
        guard case .image(let picture, _) = try await store.content(first[4].id)?.body else { throw CocoaError(.fileReadCorruptFile) }
        #expect(!picture.isEmpty)
        #expect(try await store.page(ClipboardQuery(text: "example.com")).map(\.kind) == [.link], "the search still finds")
        await store.close()

        let (shelf, kept) = try await openShelf(folder)
        #expect(!FileManager.default.fileExists(atPath: shelf.folder.asideIndexFile.path), "the list was taken for a damaged one")
        let names = kept.map(\.name)
        #expect(names.contains("note.txt") && names.contains("original.txt"))
        for item in kept {
            switch item.source {
            case .owned(let box, let name):
                let path = try #require(shelf.folder.ownedPath(box: box, name: name))
                #expect(FileManager.default.contents(atPath: path) == Self.notes)
            case .original(let bookmark):
                #expect(SystemShelfReferences().look(up: bookmark).resolution.status == .available)
            }
        }

        let words = folder.appendingPathComponent("Lyrics", isDirectory: true)
        #expect(try FileManager.default.contentsOfDirectory(atPath: words.path).sorted() == Self.lyrics.keys.sorted())
        for (name, text) in Self.lyrics { #expect(try String(contentsOf: words.appendingPathComponent(name), encoding: .utf8) == text) }

        let preferences = try #require(UserDefaultsPreferences(suiteName: domain))
        let rig = WiringRig(preferences: preferences)
        let services: AppServices = rig.services
        #expect(services.settings.appearance == .dark && services.settings.language == .french)
        #expect(services.creative.library.history.map(\.hexDigits) == ["FF5C9A", "00000080"])
        #expect(services.creative.library.palettes.map(\.name) == ["Sea"])
        #expect(services.islandSettings.widgetOrder.map(\.rawValue) == ["clock", "battery"])
        #expect(services.windowsSettings.profiles.map(\.name) == ["Work"] && services.windowsSettings.gap == 8)
        #expect(services.weatherSettings.place?.name == "Lyon")
        #expect(services.clipboardSettings.maxItems == 200 && services.clipboardSettings.isPaused)
        withExtendedLifetime(rig) {}
        // Every one, byte for byte, and nothing set aside as damaged.
        let stored = try #require(UserDefaults(suiteName: domain)?.persistentDomain(forName: domain))
        for (key, value) in Self.preferences {
            let now = stored[UserDefaultsPreferences.keyPrefix + key] as? NSObject
            #expect(now == value as? NSObject, "\(key)")
        }
        #expect(preferences.allKeys().filter { $0.hasPrefix(PreferenceAside.prefix) } == [])
    }

    private func run(_ step: Step, _ folder: URL, _ domain: String) async throws {
        switch step {
        case .write: try await write(folder, domain)
        case .use: try await use(folder, domain)
        case .check: try await check(folder, domain)
        }
    }

    // MARK: Tests

    @Test("written, opened, used and opened again by this version")
    func oneVersion() async throws {
        let id = UUID().uuidString
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mono-versions-\(id)", isDirectory: true)
        let domain = "studio.sedra.mono.qa.\(id)"
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            UserDefaults.standard.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: folder)
        }
        for step in [Step.write, .check, .use, .check] { try await run(step, folder, domain) }
    }

    @Test("one step on a given test folder, for scripts/dev/versions.sh",
          .enabled(if: ProcessInfo.processInfo.environment["MONO_DATA_STEP"] != nil))
    func givenStep() async throws {
        let environment = ProcessInfo.processInfo.environment
        let step = try #require(environment["MONO_DATA_STEP"].flatMap(Step.init(rawValue:)))
        let folder = URL(fileURLWithPath: try #require(environment["MONO_DATA_FOLDER"]), isDirectory: true)
        let domain = try #require(environment["MONO_DATA_DOMAIN"])
        // Never the data of somebody: a test copy's folder and domain, or nothing.
        try #require(domain.hasSuffix(".qa") && folder.lastPathComponent == domain)
        try await run(step, folder, domain)
    }

    /// One orange pixel.
    static let png = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
}

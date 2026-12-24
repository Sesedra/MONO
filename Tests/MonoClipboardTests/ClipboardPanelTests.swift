// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCore
import Testing
@testable import MonoClipboard

/// A history that lives in an array.
@MainActor
final class FakeHistory: ClipboardHistoryProviding {
    var items: [ClipboardItem]
    private(set) var copied: [Int64] = []
    private(set) var deleted: [Int64] = []
    private(set) var favourites: [Int64: Bool] = [:]
    private(set) var queries: [ClipboardQuery] = []
    /// When set, `page` waits until the test releases it.
    var gate: CheckedContinuation<Void, Never>?
    var holdsNextPage = false

    init(count: Int) {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        items = (0..<count).map { index in
            ClipboardItem(
                id: Int64(count - index),
                kind: index % 5 == 1 ? .link : .text,
                preview: "item \(count - index)",
                createdAt: base.addingTimeInterval(Double(-index)),
                usedAt: base.addingTimeInterval(Double(-index)),
                isFavourite: index == 2
            )
        }
    }

    func page(_ query: ClipboardQuery, after cursor: ClipboardCursor?, limit: Int) async -> [ClipboardItem] {
        queries.append(query)
        if holdsNextPage {
            holdsNextPage = false
            await withCheckedContinuation { gate = $0 }
        }
        var result = items
        if !query.text.isEmpty { result = result.filter { $0.preview.contains(query.text) } }
        if let kinds = query.kinds { result = result.filter { kinds.contains($0.kind) } }
        if query.favouritesOnly { result = result.filter(\.isFavourite) }
        if let cursor { result = result.filter { $0.id < cursor.id } }
        return Array(result.prefix(limit))
    }

    func copy(_ id: Int64) async -> Bool {
        copied.append(id)
        return true
    }

    func setFavourite(_ id: Int64, _ isFavourite: Bool) async { favourites[id] = isFavourite }
    func delete(_ id: Int64) async { deleted.append(id) }
    func thumbnailData(for item: ClipboardItem) async -> Data? { nil }
}

@MainActor
@Suite("History panel model")
struct ClipboardPanelModelTests {
    private func settle() async {
        for _ in 0..<10 { await Task.yield() }
    }

    @Test("opening loads the first page and selects the first item")
    func firstPage() async {
        let history = FakeHistory(count: 120)
        let model = ClipboardPanelModel(provider: history)
        let focusBefore = model.focusRequest
        model.prepareForPresentation()
        await model.waitForLoad()
        #expect(model.items.count == 50)
        #expect(model.hasMore)
        #expect(model.hasLoaded)
        #expect(model.selectedID == 120)
        #expect(model.focusRequest == focusBefore + 1)
    }

    @Test("the list pages as the selection approaches its end, without duplicates")
    func paging() async {
        let history = FakeHistory(count: 120)
        let model = ClipboardPanelModel(provider: history)
        model.prepareForPresentation()
        await model.waitForLoad()

        for _ in 0..<45 { model.handle(.moveDown) }
        await model.waitForLoad()
        #expect(model.items.count == 100)
        for _ in 0..<60 { model.handle(.moveDown) }
        await model.waitForLoad()
        #expect(model.items.count == 120)
        #expect(!model.hasMore)
        #expect(Set(model.items.map(\.id)).count == 120)

        for _ in 0..<200 { model.handle(.moveDown) }
        #expect(model.selectedID == 1)
        for _ in 0..<200 { model.handle(.moveUp) }
        #expect(model.selectedID == 120)
    }

    @Test("typing searches; a slow earlier result never replaces a newer one")
    func searchAndStaleResults() async {
        let history = FakeHistory(count: 30)
        let model = ClipboardPanelModel(provider: history)
        model.prepareForPresentation()
        await model.waitForLoad()

        history.holdsNextPage = true
        model.query = "item 2"
        await settle()
        let slow = history.gate
        model.query = "item 30"
        await model.waitForLoad()
        #expect(model.items.map(\.preview) == ["item 30"])
        slow?.resume()
        await settle()
        #expect(model.items.map(\.preview) == ["item 30"])
        #expect(history.queries.last?.text == "item 30")
    }

    @Test("Tab walks through the filters and each one queries its kind")
    func filters() async {
        let history = FakeHistory(count: 20)
        let model = ClipboardPanelModel(provider: history)
        model.prepareForPresentation()
        await model.waitForLoad()

        model.handle(.nextFilter)
        #expect(model.filter == .favourites)
        await model.waitForLoad()
        #expect(history.queries.last?.favouritesOnly == true)
        #expect(model.items.map(\.id) == [18])

        model.handle(.nextFilter)
        model.handle(.nextFilter)
        #expect(model.filter == .link)
        await model.waitForLoad()
        #expect(history.queries.last?.kinds == [.link])
        #expect(model.items.allSatisfy { $0.kind == .link })

        model.handle(.previousFilter)
        model.handle(.previousFilter)
        model.handle(.previousFilter)
        #expect(model.filter == .all)
        model.handle(.previousFilter)
        #expect(model.filter == .color)
    }

    @Test("Return copies the selection and closes; ⌘-number copies the nth item")
    func activation() async {
        let history = FakeHistory(count: 20)
        let model = ClipboardPanelModel(provider: history)
        let closes = Counter()
        model.onClose = { closes.value += 1 }
        model.prepareForPresentation()
        await model.waitForLoad()

        model.handle(.moveDown)
        model.handle(.activate)
        await settle()
        #expect(history.copied == [19])
        #expect(closes.value == 1)

        model.handle(.quickPick(3))
        await settle()
        #expect(history.copied == [19, 18])
        #expect(closes.value == 2)

        // Out of range: consumed, nothing copied.
        model.query = "item 20"
        await model.waitForLoad()
        #expect(model.handle(.quickPick(5)))
        await settle()
        #expect(history.copied == [19, 18])

        // Changed by the design pass B (QA-D6): with a search typed, the
        // first Escape empties it; the next one closes.
        model.handle(.close)
        #expect(closes.value == 2 && model.query.isEmpty)
        model.handle(.close)
        #expect(closes.value == 3)
    }

    @Test("⌘D toggles the favourite; ⌘⌫ deletes and keeps a selection")
    func favouriteAndDelete() async {
        let history = FakeHistory(count: 5)
        let model = ClipboardPanelModel(provider: history)
        model.prepareForPresentation()
        await model.waitForLoad()

        model.handle(.toggleFavourite)
        await settle()
        #expect(model.items[0].isFavourite)
        #expect(history.favourites == [5: true])

        model.handle(.delete)
        await settle()
        #expect(history.deleted == [5])
        #expect(model.items.map(\.id) == [4, 3, 2, 1])
        #expect(model.selectedID == 4)

        for _ in 0..<5 { model.handle(.moveDown) }
        model.handle(.delete)
        #expect(model.selectedID == 2)
        for _ in 0..<3 { model.handle(.delete) }
        #expect(model.items.isEmpty)
        #expect(model.selectedID == nil)
        // Keys on an empty list are harmless.
        model.handle(.activate)
        model.handle(.delete)
        model.handle(.moveDown)
    }

    @Test("removing a favourite while filtering favourites removes the row")
    func unfavouriteInFavourites() async {
        let history = FakeHistory(count: 5)
        let model = ClipboardPanelModel(provider: history)
        model.prepareForPresentation()
        model.filter = .favourites
        await model.waitForLoad()
        #expect(model.items.map(\.id) == [3])
        model.handle(.toggleFavourite)
        await settle()
        #expect(model.items.isEmpty)
        #expect(history.favourites == [3: false])
    }

    @Test("closing frees the loaded items; reopening starts clean")
    func dismissal() async {
        let history = FakeHistory(count: 60)
        let model = ClipboardPanelModel(provider: history)
        model.prepareForPresentation()
        await model.waitForLoad()
        model.query = "item 1"
        model.filter = .text
        await model.waitForLoad()

        model.didDismiss()
        #expect(model.items.isEmpty)
        #expect(!model.hasLoaded)

        model.prepareForPresentation()
        await model.waitForLoad()
        #expect(model.query.isEmpty)
        #expect(model.filter == .all)
        #expect(model.items.count == 50)
    }

    @Test("the pause button reports to the module")
    func pause() {
        let model = ClipboardPanelModel(provider: FakeHistory(count: 0))
        let calls = Counter()
        model.onSetPaused = { _ in calls.value += 1 }
        model.setPaused(true)
        #expect(model.isPaused)
        model.setPaused(false)
        #expect(!model.isPaused)
        #expect(calls.value == 2)
    }
}

@MainActor
@Suite("History panel keys and layout")
struct ClipboardPanelKeyTests {
    typealias KeyCase = (keyCode: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags, expected: ClipboardPanelKey?)

    nonisolated static let commands: [KeyCase] = [
        (126, nil, [], .moveUp),
        (125, nil, [], .moveDown),
        (36, "\r", [], .activate),
        (76, nil, [], .activate),
        (53, nil, [], .close),
        (48, "\t", [], .nextFilter),
        (48, "\t", [.shift], .previousFilter),
        (18, "&", [.command], .quickPick(1)), // AZERTY: the 1 key types "&"
        (25, "9", [.command], .quickPick(9)),
        (2, "d", [.command], .toggleFavourite),
        (51, nil, [.command], .delete),
        (45, "n", [.control], .moveDown),
        (35, "p", [.control], .moveUp),
        (125, nil, [.numericPad, .function], .moveDown), // arrows carry these flags
        // Typing, plain Backspace and other shortcuts go to the search field.
        (2, "d", [], nil),
        (51, nil, [], nil),
        (18, "1", [], nil),
        (9, "v", [.command], nil),
        (0, "a", [.command], nil),
        (36, "\r", [.shift], nil),
        (2, "d", [.command, .shift], nil),
    ]

    @Test("key presses map to panel commands; everything else goes to the search field")
    func mapping() {
        for item in Self.commands {
            let key = ClipboardPanelKey(keyCode: item.keyCode, characters: item.characters, modifiers: item.modifiers)
            #expect(key == item.expected, "key code \(item.keyCode) with \(item.modifiers.rawValue)")
        }
    }

    @Test("the panel is centred, in the upper part of the screen, and stays on it")
    func layout() {
        let size = ClipboardPanelMetrics.size
        let margin = ClipboardPanelLayout.shadowMargin
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let frame = ClipboardPanelLayout.windowFrame(contentSize: size, in: screen)
        let content = frame.insetBy(dx: margin, dy: margin)
        #expect(content.size == size)
        #expect(abs(content.midX - screen.midX) <= 1)
        #expect(content.maxY == screen.maxY - (screen.height * 0.16).rounded())
        #expect(screen.contains(content))

        // A screen shorter than the panel: the top, with the search field, stays visible.
        let small = CGRect(x: 100, y: 50, width: 500, height: 400)
        let pinned = ClipboardPanelLayout.windowFrame(contentSize: size, in: small).insetBy(dx: margin, dy: margin)
        #expect(pinned.maxY == small.maxY)
        #expect(pinned.minX >= small.minX)
        #expect(pinned.maxX <= small.maxX)

        // A second display to the left of the main one.
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let onLeft = ClipboardPanelLayout.windowFrame(contentSize: size, in: left).insetBy(dx: margin, dy: margin)
        #expect(left.contains(onLeft))
    }
}

@Suite("Row text")
struct ClipboardFormatTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func item(
        _ kind: ClipboardContentKind, preview: String = "", detail: String? = nil, bytes: Int = 0,
        width: Int? = nil, height: Int? = nil, files: Int = 0, source: String? = nil, age: TimeInterval = 10,
        favourite: Bool = false
    ) -> ClipboardItem {
        ClipboardItem(
            id: 1, kind: kind, preview: preview, detail: detail, byteCount: bytes, pixelWidth: width,
            pixelHeight: height, fileCount: files, sourceName: source, createdAt: now.addingTimeInterval(-age),
            usedAt: now.addingTimeInterval(-age), isFavourite: favourite
        )
    }

    @Test("subtitles are adapted to the kind")
    func subtitles() {
        #expect(ClipboardFormat.subtitle(of: item(.text, preview: "hello", source: "Notes"), now: now) == "Notes · Just now")
        #expect(ClipboardFormat.subtitle(of: item(.link, preview: "https://example.com/a", detail: "example.com"), now: now) == "example.com · Just now")
        #expect(ClipboardFormat.subtitle(of: item(.color, preview: "rgb(255,136,0)", detail: "#FF8800"), now: now) == "#FF8800 · Just now")
        let image = ClipboardFormat.subtitle(of: item(.image, bytes: 2_500_000, width: 1920, height: 1080, source: "Preview"), now: now)
        #expect(image.hasPrefix("1920 × 1080 · "))
        #expect(image.hasSuffix(" · Preview · Just now"))
        let files = ClipboardFormat.subtitle(of: item(.file, preview: "a.txt, b.txt", detail: "/Volumes/Work/Docs", files: 2), now: now)
        #expect(files.hasSuffix("/Volumes/Work/Docs · Just now"))
        #expect(ClipboardFormat.title(of: item(.file, preview: "a.txt, b.txt")) == "a.txt, b.txt")
    }

    @Test("older items show a relative time; the home folder is abbreviated")
    func timesAndPaths() {
        let old = ClipboardFormat.relativeTime(from: now.addingTimeInterval(-7200), to: now)
        #expect(old != "Just now")
        #expect(old.contains("2"))
        #expect(ClipboardFormat.abbreviatingHome(NSHomeDirectory() + "/Documents") == "~/Documents")
        #expect(ClipboardFormat.abbreviatingHome("/Volumes/Work") == "/Volumes/Work")
        #expect(ClipboardFormat.firstFileName(of: item(.file, preview: "a.txt, b.txt")) == "a.txt")
    }

    @Test("VoiceOver hears the kind, the content, the context and the favourite state")
    func accessibilityLabel() {
        let label = ClipboardFormat.accessibilityLabel(
            of: item(.link, preview: "https://example.com", detail: "example.com", source: "Safari", favourite: true), now: now
        )
        #expect(label.hasPrefix("Link: https://example.com. example.com, Safari, "))
        #expect(label.hasSuffix("Favourite"))
        #expect(ClipboardFormat.accessibilityLabel(of: item(.image, bytes: 10, width: 4, height: 3), now: now).hasPrefix("Image. 4 × 3"))
    }

    @Test("hex colours parse to components")
    func hexColours() {
        #expect(ClipboardFormat.color(hex: "#FF8800") != nil)
        #expect(ClipboardFormat.color(hex: "#FF880080") != nil)
        #expect(ClipboardFormat.color(hex: "FF8800") == nil)
        #expect(ClipboardFormat.color(hex: "#FF88") == nil)
        #expect(ClipboardFormat.color(hex: nil) == nil)
    }
}

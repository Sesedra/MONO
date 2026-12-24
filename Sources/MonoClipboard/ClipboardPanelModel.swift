// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCore
import Observation
import UniformTypeIdentifiers

/// What the history panel needs from the running module. A protocol so the
/// panel can be driven by a fake in tests and by synthetic items in snapshots.
@MainActor
public protocol ClipboardHistoryProviding: AnyObject {
    func page(_ query: ClipboardQuery, after cursor: ClipboardCursor?, limit: Int) async -> [ClipboardItem]
    func copy(_ id: Int64) async -> Bool
    func setFavourite(_ id: Int64, _ isFavourite: Bool) async
    func delete(_ id: Int64) async
    func thumbnailData(for item: ClipboardItem) async -> Data?
    /// Where files can be sent; `nil` when there is nowhere, or it is off.
    var filePort: ClipboardFilePort? { get }
    func sendFiles(_ id: Int64) async
}

public extension ClipboardHistoryProviding {
    var filePort: ClipboardFilePort? { nil }
    func sendFiles(_ id: Int64) async {}
}

/// The window that shows the history. The shipping implementation is
/// `ClipboardPanelController`.
@MainActor
public protocol ClipboardPanelPresenting: AnyObject {
    var isVisible: Bool { get }
    func show()
    func hide()
}

/// The chips above the list.
public enum ClipboardFilter: String, CaseIterable, Sendable, Identifiable {
    case all, favourites, text, link, image, file, color

    public var id: String { rawValue }

    /// English key of the chip's label.
    public var title: String {
        switch self {
        case .all: "All"
        case .favourites: "Favourites"
        case .text: "Text"
        case .link: "Links"
        case .image: "Images"
        case .file: "Files"
        case .color: "Colours"
        }
    }

    func query(text: String) -> ClipboardQuery {
        switch self {
        case .all: ClipboardQuery(text: text)
        case .favourites: ClipboardQuery(text: text, favouritesOnly: true)
        case .text: ClipboardQuery(text: text, kinds: [.text])
        case .link: ClipboardQuery(text: text, kinds: [.link])
        case .image: ClipboardQuery(text: text, kinds: [.image])
        case .file: ClipboardQuery(text: text, kinds: [.file])
        case .color: ClipboardQuery(text: text, kinds: [.color])
        }
    }
}

/// A key press the panel understands. Everything else goes to the search field.
public enum ClipboardPanelKey: Equatable, Sendable {
    case moveUp
    case moveDown
    /// Return: copy the selected item and close.
    case activate
    /// Escape: empties the search when there is one, closes otherwise.
    case close
    /// Tab and Shift-Tab walk through the filters.
    case nextFilter
    case previousFilter
    /// ⌘1 … ⌘9: copy the nth visible item and close. 1-based.
    case quickPick(Int)
    /// ⌘D.
    case toggleFavourite
    /// ⌘⌫.
    case delete
    /// ⌘P: pause capture, or resume it. The banner's "Resume" is this key.
    case togglePause

    /// Position-based codes of the top-row digits, so ⌘1 works on layouts
    /// where digits need Shift (AZERTY).
    private static let digitKeyCodes: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]

    public init?(keyCode: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags) {
        let flags = modifiers.intersection([.command, .control, .option, .shift])
        switch (keyCode, flags) {
        case (126, []): self = .moveUp
        case (125, []): self = .moveDown
        case (36, []), (76, []): self = .activate
        case (53, []): self = .close
        case (48, []): self = .nextFilter
        case (48, [.shift]): self = .previousFilter
        case (51, [.command]): self = .delete
        default:
            if flags == [.command], let digit = Self.digitKeyCodes[keyCode] {
                self = .quickPick(digit)
            } else if flags == [.command], characters?.lowercased() == "d" {
                self = .toggleFavourite
            } else if flags == [.command], characters?.lowercased() == "p" {
                self = .togglePause
            } else if flags == [.control], characters?.lowercased() == "n" {
                self = .moveDown
            } else if flags == [.control], characters?.lowercased() == "p" {
                self = .moveUp
            } else {
                return nil
            }
        }
    }

    public init?(event: NSEvent) {
        guard event.type == .keyDown else { return nil }
        self.init(
            keyCode: event.keyCode,
            characters: event.charactersIgnoringModifiers,
            modifiers: event.modifierFlags
        )
    }
}

/// State of the history panel: the query, the loaded pages and the selection.
/// Holds no window and no AppKit view, so its behaviour is unit-tested.
@MainActor
@Observable
public final class ClipboardPanelModel {
    public static let pageSize = 50

    public var query = "" {
        didSet { if query != oldValue { reload() } }
    }

    public var filter = ClipboardFilter.all {
        didSet { if filter != oldValue { reload() } }
    }

    public private(set) var items: [ClipboardItem] = []
    public var selectedID: Int64?
    public private(set) var hasMore = false
    /// False until the first page for the current query has arrived.
    public private(set) var hasLoaded = false
    public var isPaused = false
    public var availability = ClipboardCaptureAvailability.available
    /// Anything but `.healthy`: copies are not being kept. For a banner.
    public var storageHealth = ClipboardStoreHealth.healthy
    /// Reference time for "2 min ago". Fixed while the panel is open.
    public var now = Date()
    /// Increases when the search field must take the keyboard focus.
    public private(set) var focusRequest = 0

    @ObservationIgnored private weak var provider: (any ClipboardHistoryProviding)?
    @ObservationIgnored public let thumbnails = ClipboardThumbnailCache()
    @ObservationIgnored public var onClose: (@MainActor () -> Void)?
    @ObservationIgnored public var onSetPaused: (@MainActor (Bool) -> Void)?
    /// The panel has left the screen, whoever closed it.
    @ObservationIgnored public var onDidDismiss: (@MainActor () -> Void)?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var isLoadingMore = false

    public init(provider: any ClipboardHistoryProviding) {
        self.provider = provider
        thumbnails.loader = { [weak provider] item in await provider?.thumbnailData(for: item) }
    }

    // MARK: Presentation

    public func prepareForPresentation(now: Date = Date()) {
        self.now = now
        focusRequest += 1
        if query.isEmpty, filter == .all {
            reload()
        } else {
            // Each `didSet` reloads; the last one wins.
            query = ""
            filter = .all
        }
    }

    /// Frees what the panel loaded. Called when it closes.
    public func didDismiss() {
        generation += 1
        loadTask?.cancel()
        loadTask = nil
        items = []
        selectedID = nil
        hasMore = false
        hasLoaded = false
        thumbnails.removeAll()
        onDidDismiss?()
    }

    // MARK: Loading

    public func reload(keepingSelection: Bool = false) {
        generation += 1
        let token = generation
        let request = filter.query(text: query)
        let previousSelection = keepingSelection ? selectedID : nil
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self, let provider = self.provider else { return }
            let page = await provider.page(request, after: nil, limit: Self.pageSize)
            // A newer query started while this one was running: drop the result.
            guard token == self.generation else { return }
            self.items = page
            self.hasMore = page.count == Self.pageSize
            self.hasLoaded = true
            self.isLoadingMore = false
            if let previousSelection, page.contains(where: { $0.id == previousSelection }) {
                self.selectedID = previousSelection
            } else {
                self.selectedID = page.first?.id
            }
        }
    }

    /// Called as rows appear; fetches the next page when the list nears its end.
    public func loadMoreIfNeeded(after item: ClipboardItem) {
        guard hasMore, !isLoadingMore, let last = items.last,
              let index = items.firstIndex(where: { $0.id == item.id }), index >= items.count - 10
        else { return }
        isLoadingMore = true
        let token = generation
        let request = filter.query(text: query)
        loadTask = Task { [weak self] in
            guard let self, let provider = self.provider else { return }
            let page = await provider.page(request, after: last.cursor, limit: Self.pageSize)
            guard token == self.generation else { return }
            self.items += page
            self.hasMore = page.count == Self.pageSize
            self.isLoadingMore = false
        }
    }

    /// Waits for the load in flight. For tests.
    public func waitForLoad() async {
        await loadTask?.value
    }

    // MARK: Keyboard

    /// Returns `true` when the key was consumed.
    @discardableResult
    public func handle(_ key: ClipboardPanelKey) -> Bool {
        switch key {
        case .moveUp: moveSelection(by: -1)
        case .moveDown: moveSelection(by: 1)
        case .activate:
            if let item = selectedItem { activate(item) }
        case .close:
            // Escape, as in a search field: with a search typed, the first
            // press empties it and the list comes back whole; the next one
            // closes the panel.
            if query.isEmpty { onClose?() } else { query = "" }
        case .nextFilter: stepFilter(by: 1)
        case .previousFilter: stepFilter(by: -1)
        case .quickPick(let number):
            guard number >= 1, number <= items.count else { return true }
            activate(items[number - 1])
        case .toggleFavourite:
            if let item = selectedItem { toggleFavourite(item) }
        case .delete:
            if let item = selectedItem { delete(item) }
        case .togglePause:
            setPaused(!isPaused)
        }
        return true
    }

    public var selectedItem: ClipboardItem? {
        items.first { $0.id == selectedID }
    }

    public func moveSelection(by offset: Int) {
        guard !items.isEmpty else { return }
        let current = items.firstIndex { $0.id == selectedID } ?? (offset > 0 ? -1 : items.count)
        let next = min(max(current + offset, 0), items.count - 1)
        selectedID = items[next].id
        loadMoreIfNeeded(after: items[next])
    }

    private func stepFilter(by offset: Int) {
        let all = ClipboardFilter.allCases
        let index = all.firstIndex(of: filter) ?? 0
        filter = all[(index + offset + all.count) % all.count]
    }

    // MARK: Actions

    /// Copies the item back to the pasteboard and closes the panel.
    public func activate(_ item: ClipboardItem) {
        let provider = provider
        Task { [weak self] in
            _ = await provider?.copy(item.id)
            self?.onClose?()
        }
    }

    /// The command offered for a file, or `nil`.
    public func fileCommand(for item: ClipboardItem) -> String? {
        item.kind == .file ? provider?.filePort?.title : nil
    }

    public func sendFiles(_ item: ClipboardItem) {
        guard fileCommand(for: item) != nil else { return }
        Task { [weak provider] in await provider?.sendFiles(item.id) }
        onClose?()
    }

    public func toggleFavourite(_ item: ClipboardItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        let newValue = !items[index].isFavourite
        if filter == .favourites, !newValue {
            removeRow(at: index)
        } else {
            items[index].isFavourite = newValue
        }
        let provider = provider
        Task { await provider?.setFavourite(item.id, newValue) }
    }

    public func delete(_ item: ClipboardItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        removeRow(at: index)
        thumbnails.remove(item.id)
        let provider = provider
        Task { await provider?.delete(item.id) }
    }

    public func setPaused(_ paused: Bool) {
        isPaused = paused
        onSetPaused?(paused)
    }

    private func removeRow(at index: Int) {
        let removed = items.remove(at: index)
        if selectedID == removed.id {
            selectedID = items.isEmpty ? nil : items[min(index, items.count - 1)].id
        }
    }
}

/// Bounded cache of the small images the list shows: thumbnails of image
/// items and type icons of files. Nothing is loaded until a row asks for it.
@MainActor
public final class ClipboardThumbnailCache {
    private let cache = NSCache<NSNumber, NSImage>()
    private var typeIcons: [String: NSImage] = [:]
    var loader: (@MainActor (ClipboardItem) async -> Data?)?

    public init(countLimit: Int = 120) {
        cache.countLimit = countLimit
    }

    public func cached(_ id: Int64) -> NSImage? {
        cache.object(forKey: NSNumber(value: id))
    }

    public func insert(_ image: NSImage, for id: Int64) {
        cache.setObject(image, forKey: NSNumber(value: id))
    }

    public func remove(_ id: Int64) {
        cache.removeObject(forKey: NSNumber(value: id))
    }

    public func removeAll() {
        cache.removeAllObjects()
        typeIcons.removeAll()
    }

    /// The thumbnail of an image item, from memory or from the blob folder.
    public func thumbnail(for item: ClipboardItem) async -> NSImage? {
        if let image = cached(item.id) { return image }
        guard item.kind == .image, let data = await loader?(item), let image = NSImage(data: data) else { return nil }
        insert(image, for: item.id)
        return image
    }

    /// The system icon for the type of a file, chosen from its name alone.
    /// The file itself is never opened or even looked up.
    public func typeIcon(forPath path: String) -> NSImage {
        let isFolder = path.hasSuffix("/")
        let key = isFolder ? "/" : (path as NSString).pathExtension.lowercased()
        if let icon = typeIcons[key] { return icon }
        let type: UTType = isFolder ? .folder : (UTType(filenameExtension: key) ?? .data)
        let icon = NSWorkspace.shared.icon(for: type)
        if typeIcons.count >= 64 { typeIcons.removeAll() }
        typeIcons[key] = icon
        return icon
    }
}

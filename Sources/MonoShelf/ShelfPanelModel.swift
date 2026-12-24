// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoDesignSystem
import Observation

/// Which items are chosen. One, several, or a range, with the conventions of
/// Finder. Values only: `order` is the Shelf's order at the time of the call.
struct ShelfSelection: Equatable {
    private(set) var ids: Set<ShelfItem.ID> = []
    /// Where a range starts.
    private(set) var anchor: ShelfItem.ID?
    /// Where the keyboard is.
    private(set) var cursor: ShelfItem.ID?

    mutating func select(only id: ShelfItem.ID) {
        ids = [id]
        anchor = id
        cursor = id
    }

    /// ⌘-click.
    mutating func toggle(_ id: ShelfItem.ID) {
        if ids.remove(id) == nil { ids.insert(id) }
        anchor = id
        cursor = id
    }

    /// ⇧-click and ⇧-arrows: everything from the anchor to `id`.
    mutating func extend(to id: ShelfItem.ID, order: [ShelfItem.ID]) {
        guard let from = anchor.flatMap({ order.firstIndex(of: $0) }), let to = order.firstIndex(of: id) else {
            select(only: id)
            return
        }
        ids = Set(order[min(from, to)...max(from, to)])
        cursor = id
    }

    mutating func move(by delta: Int, extending: Bool, order: [ShelfItem.ID]) {
        guard !order.isEmpty else { return }
        guard let current = cursor.flatMap({ order.firstIndex(of: $0) }) else {
            select(only: delta > 0 ? order[0] : order[order.count - 1])
            return
        }
        let target = current + delta
        // Up from the first row of a grid stays put, as in Finder.
        let next = order.indices.contains(target) ? target : (abs(delta) == 1 ? current : (delta > 0 ? order.count - 1 : current))
        if extending { extend(to: order[next], order: order) } else { select(only: order[next]) }
    }

    mutating func selectAll(_ order: [ShelfItem.ID]) {
        ids = Set(order)
        anchor = order.first
        cursor = order.last
    }

    mutating func clear() { self = ShelfSelection() }

    /// Forgets what is not on the Shelf any more. When the whole selection
    /// went, the keyboard goes to the item that took its place.
    mutating func prune(_ order: [ShelfItem.ID], previous: [ShelfItem.ID]) {
        let present = Set(order)
        let position = cursor.flatMap { previous.firstIndex(of: $0) }
        ids.formIntersection(present)
        if let anchor, !present.contains(anchor) { self.anchor = nil }
        guard let cursor, !present.contains(cursor) else { return }
        self.cursor = nil
        if ids.isEmpty, let position, !order.isEmpty { select(only: order[min(position, order.count - 1)]) }
    }
}

/// What a key press asks of the Shelf.
enum ShelfPanelKey: Equatable {
    enum Direction { case up, down, left, right }

    case move(Direction, extending: Bool)
    /// ⌥ and an arrow: the selection changes places.
    case shift(Direction)
    case selectAll, open, quickLook, reveal, copy, paste, addFiles, remove, clear, undo, close, settings
    /// Tab: the keyboard leaves the items for the buttons.
    case tab

    init?(keyCode: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags) {
        let flags = modifiers.intersection([.command, .control, .option, .shift])
        let arrows: [UInt16: Direction] = [126: .up, 125: .down, 123: .left, 124: .right]
        if let direction = arrows[keyCode] {
            switch flags {
            case []: self = .move(direction, extending: false)
            case [.shift]: self = .move(direction, extending: true)
            case [.option]: self = .shift(direction)
            default: return nil
            }
            return
        }
        switch (keyCode, flags) {
        case (36, []), (76, []): self = .open
        case (49, []): self = .quickLook
        case (48, []), (48, [.shift]): self = .tab
        case (51, []), (117, []), (51, [.command]): self = .remove
        case (51, [.command, .shift]): self = .clear
        case (53, []): self = .close
        default:
            // By character: ⌘A is where A is on this keyboard.
            guard flags == [.command] else { return nil }
            switch characters?.lowercased() {
            case "a": self = .selectAll
            case "r": self = .reveal
            case "c": self = .copy
            case "v": self = .paste
            case "o": self = .addFiles
            case "z": self = .undo
            case "w": self = .close
            case ",": self = .settings
            default: return nil
            }
        }
    }

    init?(event: NSEvent) {
        guard event.type == .keyDown else { return nil }
        self.init(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers, modifiers: event.modifierFlags)
    }
}

/// State of the panel: selection, drag, notices. Holds no window and no
/// view, so its behaviour is unit-tested.
@MainActor
@Observable
final class ShelfPanelModel {
    enum Layout: Equatable {
        case grid, list

        /// Tiles while there are few; past that, plain rows (D36: long lists
        /// stay sober).
        static let gridLimit = 12
        static let columns = 3
    }

    @ObservationIgnored let service: ShelfService
    @ObservationIgnored let thumbnails: ShelfThumbnailCache
    @ObservationIgnored var onClose: (@MainActor () -> Void)?
    @ObservationIgnored var onQuickLook: (@MainActor ([URL]) -> Void)?

    private(set) var selection = ShelfSelection()
    var drop = ShelfDropState.idle
    /// Why something was refused, for a few seconds.
    var notice: String?
    private(set) var isConfirmingClear = false
    /// The undo is offered on screen (⌘Z lasts longer).
    private(set) var offersUndo = false
    /// Where a dragged item would land.
    private(set) var insertion: (id: ShelfItem.ID, edge: ShelfPointerArea.Edge)?
    /// The item under a pressed button.
    var heldID: ShelfItem.ID?
    /// Items on their way out, drawn faded.
    private(set) var draggedIDs: Set<ShelfItem.ID> = []
    /// The keyboard is on the buttons: Space and Return are theirs.
    private(set) var isOnControls = false
    @ObservationIgnored private var undoOffer: Task<Void, Never>?

    init(service: ShelfService) {
        self.service = service
        thumbnails = ShelfThumbnailCache(source: service.environment.thumbnails)
    }

    var items: [ShelfItem] { service.items }
    private var order: [ShelfItem.ID] { service.items.map(\.id) }
    var layout: Layout { service.items.count > Layout.gridLimit ? .list : .grid }
    var limit: Int { service.settings.limits.maxItems }
    var isFull: Bool { service.items.count >= limit }

    /// What the actions act on, in the Shelf's order.
    var selectedItems: [ShelfItem] { service.items.filter { selection.ids.contains($0.id) } }
    /// One chosen item whose file is not there: the panel says what to do.
    var problem: (item: ShelfItem, status: ShelfItemStatus)? {
        guard selection.ids.count == 1, let item = selectedItems.first else { return nil }
        let status = service.resolution(of: item.id).status
        return status.isProblem ? (item, status) : nil
    }

    func isSelected(_ id: ShelfItem.ID) -> Bool { selection.ids.contains(id) }

    // MARK: Life on screen

    func prepare() {
        drop = .idle
        notice = nil
        isConfirmingClear = false
        isOnControls = false
        insertion = nil
        draggedIDs = []
        heldID = nil
    }

    func didClose() {
        prepare()
        selection.clear()
        undoOffer?.cancel()
        offersUndo = false
        // Images are for the time they are looked at.
        thumbnails.removeAll()
    }

    // MARK: Choosing

    /// A button of the pointer. Down on a chosen item changes nothing yet: it
    /// may be the start of a drag of all of them; the release decides.
    func click(_ id: ShelfItem.ID, modifiers: NSEvent.ModifierFlags, isDown: Bool) {
        isOnControls = false
        isConfirmingClear = false
        if modifiers.contains(.command) {
            if isDown { selection.toggle(id) }
        } else if modifiers.contains(.shift) {
            if isDown { selection.extend(to: id, order: order) }
        } else if !isDown || !selection.ids.contains(id) {
            selection.select(only: id)
        }
    }

    func clearSelection() { selection.clear() }

    /// The items a command on `id` concerns: the selection when it is part of it.
    func targets(of id: ShelfItem.ID) -> Set<ShelfItem.ID> {
        selection.ids.contains(id) ? selection.ids : [id]
    }

    // MARK: Keys

    /// Returns `false` for a key the Shelf leaves to the system.
    func handle(_ key: ShelfPanelKey) -> Bool {
        if isConfirmingClear {
            switch key {
            // Return and Space belong to the button that has the keyboard.
            case .open where isOnControls, .quickLook where isOnControls: return false
            case .open: confirmClear()
            case .tab: isOnControls = true; return false
            default: isConfirmingClear = false
            }
            return true
        }
        switch key {
        case .tab:
            isOnControls = true
            return false
        case .move(let direction, let extending):
            isOnControls = false
            selection.move(by: step(direction), extending: extending, order: order)
            announceCursor()
        case .shift(let direction): shift(selection.ids, direction)
        case .selectAll:
            selection.selectAll(order)
            announce(ShelfCopy.selected(selection.ids.count))
        case .open:
            guard !isOnControls else { return false }
            open(selection.ids)
        case .quickLook:
            guard !isOnControls else { return false }
            quickLook(selection.ids)
        case .reveal: reveal(selection.ids)
        case .copy: copy(selection.ids)
        case .paste: paste()
        case .addFiles: addFiles()
        case .remove: remove(selection.ids)
        case .clear: askToClear()
        case .undo: undo()
        case .settings: service.environment.openSettings?()
        case .close: onClose?()
        }
        return true
    }

    private func step(_ direction: ShelfPanelKey.Direction) -> Int {
        let line = layout == .grid ? Layout.columns : 1
        return switch direction {
        case .left: -1
        case .right: 1
        case .up: -line
        case .down: line
        }
    }

    // MARK: Commands

    func open(_ ids: Set<ShelfItem.ID>) {
        act(on: ids) { urls in
            if !service.environment.open(urls) { notice = String(localized: "The file could not be opened") }
        }
    }

    func reveal(_ ids: Set<ShelfItem.ID>) { act(on: ids) { service.environment.reveal($0) } }

    func copy(_ ids: Set<ShelfItem.ID>) {
        act(on: ids) { urls in
            guard service.environment.copyReferences(urls) else { return }
            announce(String(localized: "Copied"))
        }
    }

    func quickLook(_ ids: Set<ShelfItem.ID>) { act(on: ids) { onQuickLook?($0) } }

    /// Only for one image, and only when something in MONO reads text.
    func canRecogniseText(_ ids: Set<ShelfItem.ID>) -> Bool {
        guard ids.count == 1, service.environment.recogniseText() != nil,
              let item = service.items.first(where: { ids.contains($0.id) }) else { return false }
        return item.kind == .image && service.resolution(of: item.id).status.isUsable
    }

    func recogniseText(_ ids: Set<ShelfItem.ID>) {
        guard canRecogniseText(ids), let url = service.urls(of: ids).first else { return }
        service.environment.recogniseText()?(url)
    }

    private func act(on ids: Set<ShelfItem.ID>, _ action: ([URL]) -> Void) {
        guard !ids.isEmpty else { return }
        let urls = service.urls(of: ids)
        guard !urls.isEmpty else {
            let status = service.items.first { ids.contains($0.id) }.map { service.resolution(of: $0.id).status }
            notice = status.flatMap(ShelfCopy.problem)
            return
        }
        action(urls)
    }

    func paste() {
        let payload = service.environment.readPasteboard()
        let task = service.accept(payload)
        Task { [weak self] in
            let report = await task.value
            self?.note(report)
        }
    }

    func addFiles() {
        let service = service
        Task { _ = await service.chooseFiles() }
    }

    func locate(_ id: ShelfItem.ID) {
        let service = service
        Task { await service.locate(id) }
    }

    func remove(_ ids: Set<ShelfItem.ID>) {
        guard !ids.isEmpty else { return }
        let previous = order
        service.remove(ids)
        selection.prune(order, previous: previous)
        offerUndo()
    }

    func askToClear() {
        guard !service.items.isEmpty else { return }
        isConfirmingClear = true
        announce(ShelfCopy.clearQuestion(service.items.count))
    }

    func cancelClear() { isConfirmingClear = false }

    func confirmClear() {
        isConfirmingClear = false
        service.clear()
        selection.clear()
        offerUndo()
    }

    func undo() {
        undoOffer?.cancel()
        offersUndo = false
        if service.undoRemoval() { announce(String(localized: "Items are back on the Shelf")) }
    }

    private func offerUndo() {
        guard let undo = service.undo else { return }
        notice = nil
        offersUndo = true
        announce(ShelfCopy.removed(undo.entries.count))
        undoOffer?.cancel()
        undoOffer = Task { [weak self, offer = service.environment.undoOffer] in
            try? await Task.sleep(for: offer)
            if !Task.isCancelled { self?.offersUndo = false }
        }
    }

    // MARK: What came of an addition

    func note(_ report: ShelfAddReport) {
        if !report.accepted.isEmpty { announce(ShelfCopy.added(report.accepted.count)) }
        guard let text = ShelfCopy.refusal(report) else { return }
        notice = text
        announce(text)
    }

    // MARK: Order

    func insertionChanged(_ id: ShelfItem.ID, _ edge: ShelfPointerArea.Edge?) {
        if let edge { insertion = (id, edge) } else if insertion?.id == id { insertion = nil }
    }

    func dropRows(_ ids: Set<ShelfItem.ID>, on id: ShelfItem.ID, _ edge: ShelfPointerArea.Edge) {
        insertion = nil
        switch edge {
        case .before: service.move(ids, before: id)
        case .after:
            let order = order
            let next = order.firstIndex(of: id).map { $0 + 1 } ?? order.count
            service.move(ids, before: next < order.count ? order[next] : nil)
        }
    }

    /// One step towards the start or the end of the Shelf.
    func shift(_ ids: Set<ShelfItem.ID>, _ direction: ShelfPanelKey.Direction) {
        let order = order
        let positions = order.indices.filter { ids.contains(order[$0]) }
        guard let first = positions.first, let last = positions.last else { return }
        let step = step(direction)
        if step < 0 {
            service.move(ids, before: order[max(0, first + step)])
        } else {
            let next = last + step + 1
            service.move(ids, before: next < order.count ? order[next] : nil)
        }
        if let position = self.order.firstIndex(where: { ids.contains($0) }) {
            announce(ShelfCopy.position(position + 1, of: order.count))
        }
    }

    // MARK: Dragging out

    func dragBegan(_ ids: Set<ShelfItem.ID>) {
        draggedIDs = ids
        service.dragDidBegin(count: ids.count)
    }

    func dragEnded(_ ids: Set<ShelfItem.ID>, isAccepted: Bool) {
        draggedIDs = []
        insertion = nil
        let previous = order
        service.dragDidEnd(ids, isAccepted: isAccepted)
        selection.prune(order, previous: previous)
        if order.count < previous.count { offerUndo() }
    }

    // MARK: Speech

    private func announceCursor() {
        guard let item = selection.cursor.flatMap({ id in service.items.first { $0.id == id } }) else { return }
        announce(ShelfCopy.spoken(item, status: service.resolution(of: item.id).status))
    }

    private func announce(_ text: String) { MonoAnnouncement.post(text) }

    #if DEBUG
    func debugState(selected: [ShelfItem.ID] = [], confirming: Bool = false, undo: Bool = false) {
        for id in selected { selection.toggle(id) }
        isConfirmingClear = confirming
        offersUndo = undo
    }
    #endif
}

/// The Shelf's sentences that carry a count or a cause, in one place, in the
/// user's language.
enum ShelfCopy {
    static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    /// The second line of an item.
    static func detail(_ item: ShelfItem) -> String {
        if let bytes = item.byteCount { return size(bytes) }
        if let count = item.childCount { return count == 1 ? String(localized: "1 item") : String(localized: "\(count) items") }
        return title(item.kind)
    }

    static func title(_ kind: ShelfItemKind) -> String { Bundle.main.localizedString(forKey: kind.title, value: nil, table: nil) }

    /// Short, for the line under a name.
    static func problem(_ status: ShelfItemStatus) -> String? {
        switch status {
        case .unknown, .available: nil
        case .missing: String(localized: "Original missing")
        case .inTrash: String(localized: "In the Trash")
        case .invalidReference: String(localized: "Reference lost")
        case .volumeUnavailable: String(localized: "Disk not connected")
        }
    }

    static func explanation(_ status: ShelfItemStatus, name: String) -> (title: String, message: String)? {
        switch status {
        case .unknown, .available: nil
        case .missing: (
            String(localized: "\(name) was moved or deleted"),
            String(localized: "The Shelf keeps a reference, not a copy. Locate the file, or remove it from the Shelf.")
        )
        case .inTrash: (
            String(localized: "\(name) is in the Trash"),
            String(localized: "Put it back from the Trash, or remove it from the Shelf.")
        )
        case .invalidReference: (
            String(localized: "The reference to \(name) cannot be read"),
            String(localized: "The Shelf keeps a reference, not a copy. Locate the file, or remove it from the Shelf.")
        )
        case .volumeUnavailable: (
            String(localized: "The disk of \(name) is not connected"),
            String(localized: "Connect the disk or the server: the item works again by itself.")
        )
        }
    }

    static func spoken(_ item: ShelfItem, status: ShelfItemStatus) -> String {
        [item.name, title(item.kind), problem(status) ?? (item.byteCount == nil && item.childCount == nil ? nil : detail(item))]
            .compactMap { $0 }.joined(separator: ", ")
    }

    static func added(_ count: Int) -> String {
        count == 1 ? String(localized: "1 item added to the Shelf") : String(localized: "\(count) items added to the Shelf")
    }

    static func removed(_ count: Int) -> String {
        count == 1 ? String(localized: "1 item removed") : String(localized: "\(count) items removed")
    }

    static func selected(_ count: Int) -> String {
        count == 1 ? String(localized: "1 item selected") : String(localized: "\(count) items selected")
    }

    static func clearQuestion(_ count: Int) -> String {
        count == 1 ? String(localized: "Remove the only item?") : String(localized: "Remove all \(count) items?")
    }

    static func release(_ count: Int) -> String {
        count == 1 ? String(localized: "Release to add 1 file") : String(localized: "Release to add \(count) files")
    }

    static func noRoom(_ count: Int) -> String {
        count == 1 ? String(localized: "No room for 1 more file") : String(localized: "No room for \(count) more files")
    }

    static func limit(_ limit: Int) -> String { String(localized: "The Shelf holds \(limit) items at most") }

    static func position(_ position: Int, of count: Int) -> String { String(localized: "Position \(position) of \(count)") }

    static func reason(_ reason: ShelfRefusalReason) -> String {
        switch reason {
        case .limitReached(let limit): self.limit(limit)
        case .alreadyThere: String(localized: "Already on the Shelf")
        case .notAFile: String(localized: "Files, folders and images only")
        case .unreadable: String(localized: "MONO cannot read this file")
        case .tooLarge(let bytes): String(localized: "Larger than \(size(bytes)), the most MONO copies")
        case .storageFull(let bytes): String(localized: "MONO’s own folder reached \(size(bytes))")
        case .couldNotWrite: String(localized: "MONO could not write the file")
        case .notDelivered: String(localized: "The other application did not deliver the file")
        case .shelfIsOff: String(localized: "Shelf is off")
        }
    }

    /// One sentence for a whole addition; `nil` when nothing was refused.
    /// The reasons that differ from the first are not listed.
    static func refusal(_ report: ShelfAddReport) -> String? {
        guard let first = report.refused.first else { return nil }
        let reason = reason(first.reason)
        let count = report.refused.count
        return count == 1 ? reason : String(localized: "\(count) not added. \(reason)")
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCore
import MonoDesignSystem
import Observation
import os

/// What the running Shelf needs from the system. Tests replace all of it.
@MainActor
struct ShelfEnvironment {
    var references: any ShelfReferencing
    var thumbnails: any ShelfThumbnailing
    var open: @MainActor ([URL]) -> Bool
    var reveal: @MainActor ([URL]) -> Void
    /// Puts references to the files on the pasteboard. The user pastes.
    var copyReferences: @MainActor ([URL]) -> Bool
    /// Reads the pasteboard, on the user's ⌘V in the Shelf and never otherwise.
    var readPasteboard: @MainActor () -> ShelfDropPayload
    /// The system's open panel. Empty when the user cancels.
    var chooseFiles: @MainActor (_ allowsSeveral: Bool) async -> [URL]
    /// Opens MONO Control at the Shelf. Set by the app shell.
    var openSettings: (@MainActor () -> Void)?
    /// What reads the text of an image, when something in MONO does.
    var recogniseText: @MainActor () -> (@MainActor (URL) -> Void)? = { nil }
    var makePanel: @MainActor (ShelfPanelModel) -> any ShelfPanelPresenting
    var now: @MainActor () -> Date = { Date() }
    /// How long a removal can be undone. Then what MONO wrote is deleted.
    var undoLifetime: Duration = .seconds(60)
    /// How long the Shelf offers it on screen. ⌘Z works until the end of the above.
    var undoOffer: Duration = .seconds(8)
    /// How long another application has to deliver a file it promised.
    var promiseTimeout: Duration = .seconds(120)
}

/// The last removal, as long as it can be taken back.
struct ShelfUndo: Equatable {
    struct Entry: Equatable {
        let index: Int
        let item: ShelfItem
    }

    let id = UUID()
    let isClear: Bool
    let entries: [Entry]
}

/// The Shelf while the module runs: the items, in order, and everything that
/// can be done to them. Exists only between the module's `start` and `stop`.
@MainActor
@Observable
final class ShelfService {
    private(set) var items: [ShelfItem] = []
    private(set) var resolutions: [ShelfItem.ID: ShelfResolution] = [:]
    private(set) var undo: ShelfUndo?
    /// Files other applications promised and have not delivered yet.
    private(set) var pendingDeliveries = 0
    /// The list could not be written: items are here and will not be next time.
    private(set) var saveFailed = false
    private(set) var isPanelVisible = false

    /// Items that have not been seen landing yet. Read once, by their cards.
    @ObservationIgnored private(set) var arrivals: [ShelfItem.ID: ShelfArrival] = [:]

    @ObservationIgnored let settings: ShelfSettings
    @ObservationIgnored let environment: ShelfEnvironment
    @ObservationIgnored let store: ShelfStore
    @ObservationIgnored private let events: ModuleEventBus
    @ObservationIgnored private let activities: ActivityArbiter
    @ObservationIgnored private let focus: KeyboardFocusArbiter
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var isStopped = false
    @ObservationIgnored private var undoExpiry: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var disk: Task<Void, Never>?
    @ObservationIgnored private var deliveries: [UUID: ShelfDelivery] = [:]
    @ObservationIgnored private(set) var panelModel: ShelfPanelModel?
    @ObservationIgnored private var panel: (any ShelfPanelPresenting)?

    init(
        settings: ShelfSettings, store: ShelfStore, environment: ShelfEnvironment,
        events: ModuleEventBus, activities: ActivityArbiter, focus: KeyboardFocusArbiter
    ) {
        self.settings = settings
        self.store = store
        self.environment = environment
        self.events = events
        self.activities = activities
        self.focus = focus
    }

    // MARK: Lifetime

    func start() async throws {
        items = try await store.open(keepsItems: settings.keepsItems)
        settings.onPersistenceChange = { [weak self] in self?.persist() }
    }

    /// Everything that can stop at once does. `stop()` also waits for the disk.
    func halt() {
        guard !isStopped else { return }
        isStopped = true
        settings.onPersistenceChange = nil
        refreshTask?.cancel()
        undoExpiry?.cancel()
        for delivery in deliveries.values { delivery.cancel() }
        deliveries = [:]
        closePanel()
        panel = nil
        panelModel = nil
    }

    func stop() async {
        let dropped = undo?.entries.map(\.item.source) ?? []
        undo = nil
        halt()
        await disk?.value
        await store.delete(dropped)
        if !settings.keepsItems { await store.erase() }
        items = []
        resolutions = [:]
    }

    /// Returns once what was asked of the disk so far is done. For tests.
    func drain() async { await disk?.value }

    private func onDisk(_ work: @escaping @MainActor (ShelfStore) async -> Void) {
        let previous = disk
        let store = store
        disk = Task { @MainActor in
            await previous?.value
            await work(store)
        }
    }

    private func persist() {
        generation += 1
        let (items, generation, keeps) = (items, generation, settings.keepsItems)
        onDisk { [weak self] store in
            let saved = await store.save(items, generation: generation, keepsItems: keeps)
            guard let self else { return }
            if self.saveFailed == saved { self.saveFailed = !saved }
            if !saved { MonoLog.shelf.error("the list could not be written") }
        }
    }

    // MARK: Placing

    /// Places references to files and folders, newest first, in the order given.
    func add(urls: [URL]) async -> ShelfAddReport {
        var report = ShelfAddReport()
        guard !isStopped else {
            for url in urls { report.refuse(url.lastPathComponent, .shelfIsOff) }
            return report
        }
        let known = knownPaths()
        let room = settings.limits.maxItems - items.count
        let own = ShelfFolder.resolved(store.folder.contents.path).map { $0 + "/" }
        let references = environment.references

        enum Reading: Sendable { case described(ShelfDescription, URL), refused(String, ShelfRefusalReason?) }
        let readings = await ShelfWork.run { () -> [Reading] in
            var seen = known
            var count = 0
            return urls.map { url in
                let name = url.lastPathComponent
                guard url.isFileURL else { return .refused(url.host() ?? name, .notAFile) }
                let path = SystemShelfReferences.canonicalPath(url)
                guard !seen.contains(path) else { return .refused(name, .alreadyThere) }
                // MONO's own folder is not a place to reference files from.
                if let own, path.hasPrefix(own) { return .refused(name, .unreadable) }
                // Full: no need to look at the rest of a very large drop.
                guard count < room else { return .refused(name, nil) }
                guard let description = references.describe(url) else { return .refused(name, .unreadable) }
                seen.insert(path)
                count += 1
                return .described(description, url)
            }
        }
        // The Shelf may have changed, or stopped, while the disk was read.
        guard !isStopped else {
            for url in urls { report.refuse(url.lastPathComponent, .shelfIsOff) }
            return report
        }
        let limit = settings.limits.maxItems
        let now = knownPaths()
        var added: [ShelfItem] = []
        for reading in readings {
            switch reading {
            case .refused(let name, let reason):
                report.refuse(name, reason ?? .limitReached(limit))
            case .described(let found, let url):
                if now.contains(found.path) {
                    report.refuse(found.name, .alreadyThere)
                } else if items.count + added.count >= limit {
                    report.refuse(found.name, .limitReached(limit))
                } else {
                    let item = ShelfItem(
                        name: found.name, kind: found.kind, byteCount: found.byteCount, childCount: found.childCount,
                        source: .original(bookmark: found.bookmark), addedAt: environment.now()
                    )
                    resolutions[item.id] = ShelfResolution(status: .available, url: url)
                    added.append(item)
                }
            }
        }
        insert(added, into: &report)
        return report
    }

    /// Writes content that has no file into MONO's folder and places it.
    func add(content: ShelfContent) async -> ShelfAddReport {
        var report = ShelfAddReport()
        let fallback = String(localized: "Image")
        let name = ShelfNames.sanitised(content.suggestedName ?? fallback, fallback: fallback)
        let size = Int64(content.data.count)
        if let reason = refusal(forContentOf: size) {
            report.refuse(name, reason)
            return report
        }
        let fileName = ShelfNames.unique(
            ShelfStore.fileName(name, type: content.type.conforms(to: .tiff) ? .png : content.type), taken: ownedNames()
        )
        let written = await store.write(content, name: fileName)
        guard let written else {
            report.refuse(name, .couldNotWrite)
            return report
        }
        await place(written, into: &report)
        return report
    }

    /// Everything a drop or a paste carried. The promises are called in
    /// before this returns: the other application answers for as long as its
    /// drag lives, not for as long as MONO takes to come round to it.
    func accept(_ payload: ShelfDropPayload) -> Task<ShelfAddReport, Never> {
        let receipts = payload.promises.map(call(in:))
        return Task { @MainActor in
            var report = ShelfAddReport()
            if payload.isEmpty { report.refuse("", .notAFile) }
            if !payload.urls.isEmpty { report.merge(await self.add(urls: payload.urls)) }
            for content in payload.contents { report.merge(await self.add(content: content)) }
            // Together: one that never answers must not hold the others back.
            let finishing = receipts.map { receipt in Task { @MainActor in await self.finish(receipt) } }
            for task in finishing { report.merge(await task.value) }
            return report
        }
    }

    private enum Receipt {
        case waiting(box: UUID, delivery: ShelfDelivery, name: String, expected: Int)
        case refused(String, ShelfRefusalReason)
    }

    /// Asks the other application to write the file it promised, into a
    /// folder made for that one delivery.
    private func call(in promise: any ShelfPromise) -> Receipt {
        let name = promise.names.first ?? String(localized: "File")
        if let reason = refusal(forContentOf: 0, besides: pendingDeliveries) { return .refused(name, reason) }
        guard let box = try? store.folder.makeBox() else { return .refused(name, .couldNotWrite) }
        let announced = promise.names.count
        let delivery = ShelfDelivery(timeout: environment.promiseTimeout)
        deliveries[box] = delivery
        promise.receive(into: store.folder.boxURL(box)) { url in delivery.answer(url) }
        // Older applications name each type once and write several files: the
        // real number is known once the files have been called in.
        let expected = max(announced, promise.names.count, 1)
        pendingDeliveries += expected
        events.publish(TransferActivityEvent(phase: .began, itemCount: expected))
        return .waiting(box: box, delivery: delivery, name: name, expected: expected)
    }

    private func finish(_ receipt: Receipt) async -> ShelfAddReport {
        var report = ShelfAddReport()
        guard case .waiting(let box, let delivery, let name, let expected) = receipt else {
            if case .refused(let name, let reason) = receipt { report.refuse(name, reason) }
            return report
        }
        var answered = 0
        for await url in delivery.answers {
            answered += 1
            pendingDeliveries -= 1
            if let url {
                let wanted = ShelfNames.unique(ShelfNames.sanitised(url.lastPathComponent), taken: ownedNames())
                if let written = await store.adopt(url, box: box, name: wanted) {
                    await place(written, into: &report)
                } else {
                    report.refuse(url.lastPathComponent, .notDelivered)
                }
            } else {
                report.refuse(name, .notDelivered)
            }
            if answered == expected { break }
        }
        delivery.cancel()
        deliveries[box] = nil
        if answered < expected {
            pendingDeliveries -= expected - answered
            report.refuse(name, isStopped ? .shelfIsOff : .notDelivered)
        }
        // Whatever is left in a box no item refers to belongs to nobody.
        if !ShelfStore.boxes(of: items + (undo?.entries.map(\.item) ?? [])).contains(box) { await store.deleteBox(box) }
        events.publish(TransferActivityEvent(phase: .ended, itemCount: expected))
        return report
    }

    /// The last look before content MONO wrote becomes an item: the real size
    /// is known only now, and the Shelf may have filled meanwhile.
    private func place(_ written: ShelfStore.Written, into report: inout ShelfAddReport) async {
        let source = ShelfItem.Source.owned(box: written.box, fileName: written.fileName)
        if let reason = refusal(forContentOf: written.byteCount) {
            await store.delete([source])
            report.refuse(written.fileName, reason)
            return
        }
        let item = ShelfItem(
            name: written.fileName, kind: written.kind, byteCount: written.byteCount, source: source,
            addedAt: environment.now()
        )
        resolutions[item.id] = ShelfResolution(
            status: .available, url: store.folder.location(box: written.box, name: written.fileName)
        )
        insert([item], into: &report)
    }

    private func refusal(forContentOf size: Int64, besides expected: Int = 0) -> ShelfRefusalReason? {
        let limits = settings.limits
        if isStopped { return .shelfIsOff }
        if items.count + expected >= limits.maxItems { return .limitReached(limits.maxItems) }
        if size > limits.maxContentBytes { return .tooLarge(limits.maxContentBytes) }
        if ownedByteCount + size > limits.maxTotalBytes { return .storageFull(limits.maxTotalBytes) }
        return nil
    }

    private func insert(_ added: [ShelfItem], into report: inout ShelfAddReport) {
        guard !added.isEmpty else { return }
        announceArrival(of: added.map(\.id), from: .drop)
        items.insert(contentsOf: added, at: 0)
        report.accepted += added.map(\.id)
        persist()
        MonoLog.shelf.debug("added \(added.count), now \(self.items.count)")
        events.publish(ShelfDidChangeEvent(change: .added, changedCount: added.count, itemCount: items.count))
        // Nothing to confirm to someone who is looking at the Shelf.
        guard settings.showsIslandFeedback, !isPanelVisible else { return }
        activities.submit(ActivityRequest(
            source: .shelf, kind: .transfer, symbolName: "tray.and.arrow.down", title: "Added to Shelf",
            value: items.count.formatted(), coalescingKey: "shelf.added"
        ))
    }

    private func announceArrival(of ids: [ShelfItem.ID], from origin: ShelfArrival.Origin) {
        // Files that came one by one land one after the other too.
        let first = arrivals.count
        for (offset, id) in ids.enumerated() { arrivals[id] = ShelfArrival(origin: origin, order: first + offset) }
    }

    func forgetArrivals() { arrivals = [:] }

    private var ownedByteCount: Int64 {
        // What an undo can bring back still takes room.
        (items + (undo?.entries.map(\.item) ?? [])).reduce(0) { $0 + ($1.isOwned ? $1.byteCount ?? 0 : 0) }
    }

    private func ownedNames() -> Set<String> {
        Set(items.filter(\.isOwned).map(\.name))
    }

    private func path(of item: ShelfItem) -> String? {
        if let url = resolutions[item.id]?.url { return SystemShelfReferences.canonicalPath(url) }
        switch item.source {
        case .original(let bookmark): return environment.references.recordedPath(of: bookmark)
        case .owned(let box, let name): return store.folder.location(box: box, name: name).map(SystemShelfReferences.canonicalPath)
        }
    }

    private func knownPaths() -> Set<String> { Set(items.compactMap(path(of:))) }

    // MARK: Taking away

    /// Takes items off the Shelf. The files they refer to are not touched;
    /// content MONO wrote is deleted once the removal can no longer be undone.
    func remove(_ ids: Set<ShelfItem.ID>) {
        take(ids, isClear: false)
    }

    func clear() {
        take(Set(items.map(\.id)), isClear: true)
    }

    private func take(_ ids: Set<ShelfItem.ID>, isClear: Bool) {
        let entries = items.enumerated().filter { ids.contains($0.element.id) }
            .map { ShelfUndo.Entry(index: $0.offset, item: $0.element) }
        guard !entries.isEmpty, !isStopped else { return }
        forgetUndo()
        items.removeAll { ids.contains($0.id) }
        for id in ids { resolutions[id] = nil }
        let undo = ShelfUndo(isClear: isClear, entries: entries)
        self.undo = undo
        persist()
        events.publish(ShelfDidChangeEvent(
            change: isClear ? .cleared : .removed, changedCount: entries.count, itemCount: items.count
        ))
        undoExpiry = Task { [weak self, lifetime = environment.undoLifetime] in
            try? await Task.sleep(for: lifetime)
            guard !Task.isCancelled, let self, self.undo?.id == undo.id else { return }
            self.forgetUndo()
        }
    }

    /// Puts back what the last removal took, where it was.
    @discardableResult
    func undoRemoval() -> Bool {
        guard let undo, !isStopped else { return false }
        undoExpiry?.cancel()
        self.undo = nil
        let known = knownPaths()
        announceArrival(of: undo.entries.map(\.item.id), from: .undo)
        var restored = 0
        for entry in undo.entries {
            // Placed again by hand in the meantime.
            if let path = path(of: entry.item), known.contains(path) { continue }
            items.insert(entry.item, at: min(entry.index, items.count))
            restored += 1
        }
        guard restored > 0 else { return false }
        persist()
        events.publish(ShelfDidChangeEvent(change: .restored, changedCount: restored, itemCount: items.count))
        refresh()
        return true
    }

    /// The removal is final: what MONO wrote for those items goes.
    private func forgetUndo() {
        undoExpiry?.cancel()
        undoExpiry = nil
        guard let undo else { return }
        self.undo = nil
        let sources = undo.entries.map(\.item.source)
        onDisk { store in await store.delete(sources) }
    }

    /// The user showed where the original is now. The item keeps its place.
    func relocate(_ id: ShelfItem.ID, to url: URL) async -> ShelfAddReport {
        var report = ShelfAddReport()
        let references = environment.references
        guard !knownPaths().contains(SystemShelfReferences.canonicalPath(url)) else {
            report.refuse(url.lastPathComponent, .alreadyThere)
            return report
        }
        guard let found = await ShelfWork.run({ references.describe(url) }) else {
            report.refuse(url.lastPathComponent, .unreadable)
            return report
        }
        guard !isStopped, let index = items.firstIndex(where: { $0.id == id }), !items[index].isOwned else { return report }
        items[index].name = found.name
        items[index].kind = found.kind
        items[index].byteCount = found.byteCount
        items[index].childCount = found.childCount
        items[index].source = .original(bookmark: found.bookmark)
        resolutions[id] = ShelfResolution(status: .available, url: url)
        report.accepted = [id]
        persist()
        return report
    }

    func locate(_ id: ShelfItem.ID) async {
        let wasVisible = isPanelVisible
        closePanel()
        let report = await environment.chooseFiles(false).first.map { url in Task { await relocate(id, to: url) } }
        guard wasVisible else { return }
        showPanel()
        if let report { panelModel?.note(await report.value) }
    }

    /// Content MONO wrote for the Shelf leaves it, and is deleted now.
    func removeOwned() {
        remove(Set(items.filter(\.isOwned).map(\.id)))
        forgetUndo()
    }

    var ownedCount: Int { items.filter(\.isOwned).count }

    // MARK: Order

    /// Moves items so that they stand together before `target` (`nil`: at the end).
    func move(_ ids: Set<ShelfItem.ID>, before target: ShelfItem.ID?) {
        let moved = items.filter { ids.contains($0.id) }
        guard !moved.isEmpty else { return }
        // A target that moves too stands for the next item that does not.
        var anchor: ShelfItem.ID?
        if let target, let index = items.firstIndex(where: { $0.id == target }) {
            anchor = items[index...].first { !ids.contains($0.id) }?.id
        }
        var rest = items.filter { !ids.contains($0.id) }
        let position = anchor.flatMap { id in rest.firstIndex { $0.id == id } } ?? rest.count
        rest.insert(contentsOf: moved, at: position)
        guard rest != items else { return }
        items = rest
        persist()
    }

    // MARK: Using

    func resolution(of id: ShelfItem.ID) -> ShelfResolution { resolutions[id] ?? .unknown }

    /// The files of the usable items among `ids`, in the Shelf's order.
    func urls(of ids: Set<ShelfItem.ID>) -> [URL] {
        items.filter { ids.contains($0.id) }.compactMap { item in
            let resolution = resolution(of: item.id)
            return resolution.status.isUsable ? resolution.url : nil
        }
    }

    /// Looks again at every file, off the main thread. Called when the Shelf
    /// is shown and when disks come and go; never on a timer.
    func refresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in await self?.lookUpItems() }
    }

    func refreshed() async {
        refresh()
        await refreshTask?.value
    }

    private func lookUpItems() async {
        let references = environment.references
        let folder = store.folder
        let snapshot = items
        var changed = false
        await withTaskGroup(of: (ShelfItem.ID, ShelfLookup).self) { group in
            for item in snapshot {
                group.addTask {
                    (item.id, await ShelfWork.run {
                        switch item.source {
                        case .original(let bookmark):
                            return references.look(up: bookmark)
                        case .owned(let box, let name):
                            guard folder.ownedPath(box: box, name: name) != nil else { return ShelfLookup(.missing) }
                            return ShelfLookup(.available, url: folder.location(box: box, name: name))
                        }
                    })
                }
            }
            for await (id, lookup) in group {
                guard !Task.isCancelled, !isStopped, let index = items.firstIndex(where: { $0.id == id }),
                      // The user pointed the item at another file meanwhile:
                      // this answer is about the old one.
                      items[index].source == snapshot.first(where: { $0.id == id })?.source
                else { continue }
                if resolutions[id] != lookup.resolution { resolutions[id] = lookup.resolution }
                guard case .original = items[index].source else { continue }
                var item = items[index]
                if let bookmark = lookup.refreshedBookmark { item.source = .original(bookmark: bookmark) }
                if let name = lookup.name { item.name = name }
                if lookup.resolution.status.isUsable {
                    item.byteCount = lookup.byteCount
                    item.childCount = lookup.childCount
                }
                if item != items[index] {
                    items[index] = item
                    changed = true
                }
            }
        }
        if changed, !isStopped { persist() }
    }

    func dragDidBegin(count: Int) { events.publish(TransferActivityEvent(phase: .began, itemCount: count)) }

    /// `isAccepted`: another application took the drop.
    func dragDidEnd(_ ids: Set<ShelfItem.ID>, isAccepted: Bool) {
        events.publish(TransferActivityEvent(phase: .ended, itemCount: ids.count))
        guard isAccepted, settings.afterDragOut == .remove else { return }
        // Content MONO wrote has no original: some applications keep only its
        // path, and removing it here would delete the file under them. It
        // leaves the Shelf when the user removes it.
        remove(ids.subtracting(items.filter(\.isOwned).map(\.id)))
    }

    // MARK: Panel

    func togglePanel() {
        // Visible behind other work, without the keyboard: the shortcut
        // brings the keyboard back to it before it closes it.
        if isPanelVisible, focus.holds(.shelf) { closePanel(isDismissal: true) } else { showPanel() }
    }

    func showPanel() {
        guard !isStopped else { return }
        let model = panelModel ?? ShelfPanelModel(service: self)
        panelModel = model
        model.prepare()
        let panel = panel ?? environment.makePanel(model)
        self.panel = panel
        model.onClose = { [weak self] in self?.closePanel(isDismissal: true) }
        panel.onKeyChange = { [weak self] isKey in self?.panelKeyDidChange(isKey) }
        isPanelVisible = true
        focus.acquire(.shelf, owner: .shelf) { [weak self] in self?.closePanel() }
        panel.show()
        refresh()
    }

    func closePanel(isDismissal: Bool = false) {
        guard isPanelVisible else { return }
        isPanelVisible = false
        focus.release(.shelf)
        panel?.hide(isDismissal: isDismissal)
        panelModel?.didClose()
        refreshTask?.cancel()
    }

    /// The Shelf stays when the user turns to another application: that is
    /// where the next file comes from, or goes. It only gives the keyboard up.
    private func panelKeyDidChange(_ isKey: Bool) {
        guard isPanelVisible else { return }
        if isKey {
            focus.acquire(.shelf, owner: .shelf) { [weak self] in self?.closePanel() }
            refresh()
        } else {
            focus.release(.shelf)
        }
    }

    /// The system's open panel, for someone who does not drag.
    func chooseFiles() async -> ShelfAddReport {
        let wasVisible = isPanelVisible
        closePanel()
        let urls = await environment.chooseFiles(true)
        let report = urls.isEmpty ? ShelfAddReport() : await add(urls: urls)
        if wasVisible || !report.refused.isEmpty {
            showPanel()
            panelModel?.note(report)
        }
        return report
    }

    #if DEBUG
    /// Fixed content for off-screen renders. No file is read.
    func debugFill(_ items: [ShelfItem], resolutions: [ShelfItem.ID: ShelfResolution], undo: ShelfUndo? = nil, pending: Int = 0) {
        self.items = items
        self.resolutions = resolutions
        self.undo = undo
        pendingDeliveries = pending
    }
    #endif
}

extension FocusSurfaceID {
    static let shelf = FocusSurfaceID(rawValue: "shelf")
}

/// The answers to one promise: a file, or `nil` for one that failed. Ends by
/// itself after a while, because another application may never answer.
final class ShelfDelivery: Sendable {
    let answers: AsyncStream<URL?>
    private let continuation: AsyncStream<URL?>.Continuation
    private let expiry: Task<Void, Never>

    init(timeout: Duration) {
        let (stream, continuation) = AsyncStream.makeStream(of: URL?.self)
        answers = stream
        self.continuation = continuation
        expiry = Task {
            try? await Task.sleep(for: timeout)
            continuation.finish()
        }
    }

    func answer(_ url: URL?) { continuation.yield(url) }

    func cancel() {
        expiry.cancel()
        continuation.finish()
    }
}

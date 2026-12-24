// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

#if DEBUG
import AppKit
import MonoCore
import MonoDesignSystem
import SwiftUI

/// The Shelf with fixed, invented content, for off-screen renders. No file
/// is read or written: the items refer to nothing.
@MainActor
public enum ShelfPreview {
    public enum Scenario: String, CaseIterable, Sendable {
        case empty, one, six, selected, imageSelected, targeted, emptyTargeted, refused, noRoom, missing, disk
        case full, confirm, undo, receiving, notice, reorder, many, manySelected
    }

    private static let samples: [(String, ShelfItemKind, Int64?, Int?)] = [
        ("Brief.pdf", .document, 240_000, nil), ("Cover.png", .image, 1_800_000, nil), ("Assets", .folder, nil, 12),
        ("Diagram.png", .image, 640_000, nil), ("Notes.txt", .document, 4_000, nil), ("Archive.zip", .archive, 9_300_000, nil),
        ("Interview.m4a", .audio, 22_400_000, nil), ("Teaser.mov", .video, 84_000_000, nil),
    ]

    private static func items(_ count: Int) -> [ShelfItem] {
        (0..<count).map { index in
            let sample = samples[index % samples.count]
            let name = index < samples.count ? sample.0 : "Sample \(index + 1).txt"
            return ShelfItem(
                name: name, kind: index < samples.count ? sample.1 : .document, byteCount: sample.2 ?? 12_000,
                childCount: sample.3, source: .original(bookmark: Data()), addedAt: Date(timeIntervalSince1970: 0)
            ).withoutSize(sample.1 == .folder && index < samples.count)
        }
    }

    private static func service(
        _ items: [ShelfItem], statuses: [Int: ShelfItemStatus] = [:], undo: ShelfUndo? = nil, pending: Int = 0, limit: Int = 100,
        readsText: Bool = false
    ) -> ShelfService {
        let settings = ShelfSettings(store: InMemoryPreferences())
        settings.maxItems = limit
        var environment = ShelfEnvironment(
            references: SystemShelfReferences(), thumbnails: QuickLookThumbnailer(), open: { _ in false }, reveal: { _ in },
            copyReferences: { _ in false }, readPasteboard: { ShelfDropPayload() }, chooseFiles: { _ in [] },
            makePanel: { ShelfPanelController(model: $0, motion: { .system }, transparency: { .system }) }
        )
        if readsText { environment.recogniseText = { { _ in } } }
        let service = ShelfService(
            settings: settings, store: ShelfStore(directory: URL(fileURLWithPath: "/Users/example/Library/Application Support/MONO/Shelf")), environment: environment,
            events: ModuleEventBus(), activities: ActivityArbiter(), focus: KeyboardFocusArbiter()
        )
        var resolutions: [ShelfItem.ID: ShelfResolution] = [:]
        for (index, item) in items.enumerated() {
            resolutions[item.id] = ShelfResolution(status: statuses[index] ?? .available, url: nil)
        }
        service.debugFill(items, resolutions: resolutions, undo: undo, pending: pending)
        return service
    }

    public static func panel(_ scenario: Scenario) -> AnyView {
        var count = 6
        var limit = 100
        var statuses: [Int: ShelfItemStatus] = [:]
        switch scenario {
        case .empty, .undo, .emptyTargeted: count = 0
        case .one: count = 1
        case .targeted, .refused, .missing, .disk, .notice: count = 3
        case .many, .manySelected: count = 100
        case .full, .noRoom: limit = 6
        default: break
        }
        if scenario == .missing { statuses[0] = .missing }
        if scenario == .disk { statuses[1] = .volumeUnavailable }
        if scenario == .manySelected { statuses[3] = .missing }
        let items = items(count)
        let undo = scenario == .undo
            ? ShelfUndo(isClear: true, entries: self.items(6).enumerated().map { .init(index: $0.offset, item: $0.element) }) : nil
        let service = service(
            items, statuses: statuses, undo: undo, pending: scenario == .receiving ? 2 : 0, limit: limit,
            readsText: scenario == .imageSelected
        )
        let model = ShelfPanelModel(service: service)
        if count > 1 { model.thumbnails.store(landscape, for: ShelfThumbnailCache.key(items[1])) }
        if count > 3 { model.thumbnails.store(landscape, for: ShelfThumbnailCache.key(items[3])) }
        switch scenario {
        case .selected: model.debugState(selected: [items[0].id, items[1].id])
        case .imageSelected: model.debugState(selected: [items[1].id])
        case .manySelected: model.debugState(selected: [items[1].id, items[2].id, items[3].id])
        case .missing: model.debugState(selected: [items[0].id])
        case .disk: model.debugState(selected: [items[1].id])
        case .confirm: model.debugState(confirming: true)
        case .undo: model.debugState(undo: true)
        case .targeted, .emptyTargeted: model.drop = .ready(count: 3)
        case .refused: model.drop = .refused
        case .noRoom: model.drop = .full(count: 3, limit: limit)
        case .notice: model.notice = ShelfCopy.reason(.tooLarge(200_000_000))
        case .reorder: model.insertionChanged(items[2].id, .before)
        default: break
        }
        return AnyView(ShelfPanelView(model: model).padding(ShelfPanelLayout.shadowMargin))
    }

    /// A handle that says it runs, with `count` invented items.
    public static func handle(count: Int, showsNames: Bool = false) -> ShelfHandle {
        let service = service(items(count))
        service.settings.showsNamesOnIsland = showsNames
        let handle = ShelfHandle(
            storageDirectory: URL(fileURLWithPath: "/Users/example/Library/Application Support/MONO/Shelf"), settings: service.settings
        )
        handle.attach(service)
        return handle
    }

    /// A drawn landscape in place of a photograph.
    private static let landscape = NSImage(size: NSSize(width: 126, height: 96), flipped: false) { rect in
        NSColor(srgbRed: 0.05, green: 0.32, blue: 0.30, alpha: 1).setFill()
        rect.fill()
        NSColor(srgbRed: 1, green: 0.88, blue: 0.10, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 78, y: 58, width: 26, height: 26)).fill()
        NSColor(srgbRed: 0.22, green: 0.86, blue: 0.78, alpha: 1).setFill()
        let hills = NSBezierPath()
        hills.move(to: NSPoint(x: 0, y: 0))
        for point in [(0, 22), (34, 54), (62, 26), (84, 44), (126, 12), (126, 0)] {
            hills.line(to: NSPoint(x: point.0, y: point.1))
        }
        hills.fill()
        return true
    }
}

private extension ShelfItem {
    func withoutSize(_ isFolder: Bool) -> ShelfItem {
        var copy = self
        if isFolder { copy.byteCount = nil } else { copy.childCount = nil }
        return copy
    }
}
#endif

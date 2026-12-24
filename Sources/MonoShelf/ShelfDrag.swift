// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoDesignSystem
import SwiftUI

// Files going out, and rows changing places. Both are the same drag: rows of
// the Shelf take it as a change of order, every other place gets file URLs.

/// What the Shelf writes on the pasteboard of a drag.
@MainActor
enum ShelfDragPasteboard {
    /// The identifiers of the items, for the Shelf itself. Not a file, not a path.
    static let itemType = NSPasteboard.PasteboardType("studio.sedra.mono.shelf.item")

    static func writer(for id: ShelfItem.ID, url: URL) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        item.setString(id.uuidString, forType: itemType)
        return item
    }

    static func ids(_ pasteboard: NSPasteboard) -> Set<ShelfItem.ID> {
        Set((pasteboard.pasteboardItems ?? []).compactMap { $0.string(forType: itemType).flatMap(UUID.init(uuidString:)) })
    }

    static func isOwnDrag(_ info: any NSDraggingInfo) -> Bool {
        info.draggingSource is ShelfDragSource || info.draggingPasteboard.availableType(from: [itemType]) != nil
    }
}

/// Drags items out of the Shelf, one or several.
///
/// **The operation mask.** Outside MONO: `.copy`, and nothing else.
/// - Not `.move` or `.delete`: Finder would move the original out of its
///   folder on the same disk, which is what the Shelf promises never to do.
/// - Not `.generic`: it lets the destination choose, and Finder's choice on
///   the same disk is a move.
/// - Not `.link`: a destination that prefers it would leave an alias where
///   the user expects a file.
/// So ⌘ and ⌥ change nothing, and the worst a drop can do is one more copy.
/// Inside MONO: `.move`, which only means a change of order.
@MainActor
final class ShelfDragSource: NSObject, NSDraggingSource {
    struct Entry {
        let id: ShelfItem.ID
        let url: URL
        let image: NSImage?
        /// In the coordinates of the view the drag starts from.
        let frame: CGRect
    }

    nonisolated static let outsideMask: NSDragOperation = .copy
    nonisolated static let insideMask: NSDragOperation = .move

    /// True when another application took the drop. `.move` is the Shelf's
    /// own answer: the items changed places.
    var onEnd: (@MainActor (Bool) -> Void)?

    @discardableResult
    func begin(_ entries: [Entry], from view: NSView, event: NSEvent) -> Bool {
        guard !entries.isEmpty else { return false }
        let items = entries.map { entry in
            let item = NSDraggingItem(pasteboardWriter: ShelfDragPasteboard.writer(for: entry.id, url: entry.url))
            let image = entry.image ?? NSWorkspace.shared.icon(forFile: entry.url.path)
            item.setDraggingFrame(entry.frame, contents: Self.tilted(image, to: entry.frame.size))
            return item
        }
        let session = view.beginDraggingSession(with: items, event: event, source: self)
        session.draggingFormation = entries.count > 1 ? .pile : .none
        session.animatesToStartingPositionsOnCancelOrFail = true
        return true
    }

    /// The card as it was held: leaning, whole inside its frame.
    static func tilted(_ image: NSImage, to size: NSSize) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            let scale = min(rect.width / max(image.size.width, 1), rect.height / max(image.size.height, 1)) * 0.9
            let card = NSSize(width: image.size.width * scale, height: image.size.height * scale)
            let turn = NSAffineTransform()
            turn.translateX(by: rect.midX, yBy: rect.midY)
            turn.rotate(byDegrees: 5)
            turn.concat()
            let place = NSRect(x: -card.width / 2, y: -card.height / 2, width: card.width, height: card.height)
            NSBezierPath(roundedRect: place, xRadius: MonoRadius.sm, yRadius: MonoRadius.sm).addClip()
            image.draw(in: place)
            return true
        }
    }

    func draggingSession(
        _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        context == .withinApplication ? Self.insideMask : Self.outsideMask
    }

    // ⌘ held would leave an empty mask and a drop that silently fails.
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onEnd?(operation != [] && operation != Self.insideMask)
    }
}

/// The pointer on one row, or on the pile: click, click with a modifier,
/// double click, context menu, drag out, and the place a dragged row falls.
/// A transparent view over the drawing; VoiceOver uses the drawing.
struct ShelfPointerArea: NSViewRepresentable {
    enum Edge { case before, after }

    /// Rows of a list are above each other, tiles of a grid side by side.
    var isVertical = true

    var onClick: @MainActor (NSEvent.ModifierFlags, _ isDown: Bool) -> Void = { _, _ in }
    /// A button is down on the item, until released or until its drag ends.
    var onHold: @MainActor (Bool) -> Void = { _ in }
    var onDoubleClick: @MainActor () -> Void = {}
    var menu: @MainActor () -> NSMenu? = { nil }
    /// What a drag that starts here carries. Empty: no drag.
    var dragEntries: @MainActor (_ frame: CGRect) -> [ShelfDragSource.Entry]
    var onDragBegin: @MainActor (Int) -> Void = { _ in }
    /// The items, and whether another application took them.
    var onDragEnd: @MainActor (Set<ShelfItem.ID>, Bool) -> Void = { _, _ in }
    /// `nil`: rows cannot be dropped here.
    var onRowsOver: (@MainActor (Edge?) -> Void)?
    var onRowsDrop: (@MainActor (Set<ShelfItem.ID>, Edge) -> Void)?

    func makeNSView(context: Context) -> ShelfPointerView { ShelfPointerView(area: self) }
    func updateNSView(_ view: ShelfPointerView, context: Context) { view.area = self }
}

final class ShelfPointerView: NSView {
    var area: ShelfPointerArea
    private var downPoint: NSPoint?
    private var source: ShelfDragSource?

    init(area: ShelfPointerArea) {
        self.area = area
        super.init(frame: .zero)
        if area.onRowsDrop != nil { registerForDraggedTypes([ShelfDragPasteboard.itemType]) }
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    // The first click counts: the Shelf is rarely the key window.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        downPoint = event.locationInWindow
        area.onHold(true)
        area.onClick(event.modifierFlags, true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = downPoint else { return }
        let distance = hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y)
        guard distance >= 4 else { return }
        downPoint = nil
        let entries = area.dragEntries(bounds)
        let source = ShelfDragSource()
        let onEnd = area.onDragEnd
        source.onEnd = { [weak self] isTaken in
            self?.area.onHold(false)
            onEnd(Set(entries.map(\.id)), isTaken)
            self?.source = nil
        }
        guard source.begin(entries, from: self, event: event) else { return }
        self.source = source
        area.onDragBegin(entries.count)
    }

    override func mouseUp(with event: NSEvent) {
        area.onHold(false)
        guard downPoint != nil else { return }
        downPoint = nil
        if event.clickCount == 2 { area.onDoubleClick() } else { area.onClick(event.modifierFlags, false) }
    }

    override func menu(for event: NSEvent) -> NSMenu? { area.menu() }

    // MARK: Order

    func edge(at point: NSPoint) -> ShelfPointerArea.Edge { (area.isVertical ? point.y < bounds.midY : point.x < bounds.midX) ? .before : .after }

    private func rowsOver(_ info: any NSDraggingInfo) -> NSDragOperation {
        guard let onRowsOver = area.onRowsOver, ShelfDragPasteboard.isOwnDrag(info),
              info.draggingSourceOperationMask.contains(.move) else { return [] }
        onRowsOver(edge(at: convert(info.draggingLocation, from: nil)))
        return .move
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { rowsOver(sender) }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { rowsOver(sender) }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { area.onRowsOver?(nil) }
    override func draggingEnded(_ sender: any NSDraggingInfo) { area.onRowsOver?(nil) }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let ids = ShelfDragPasteboard.ids(sender.draggingPasteboard)
        guard !ids.isEmpty, let onRowsDrop = area.onRowsDrop else { return false }
        onRowsDrop(ids, edge(at: convert(sender.draggingLocation, from: nil)))
        return true
    }
}

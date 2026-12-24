// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import UniformTypeIdentifiers

// Files coming in. One reader for a pasteboard, one receiver for the calls of
// a drag, one view for whoever wants to be a place to drop.
//
// Nothing here watches the screen: a drag is known only once it is over a
// view of MONO, because the system says so to that view (D33).

/// A file another application offers to write on request.
@MainActor
protocol ShelfPromise {
    /// The names announced, one per file. May be empty.
    var names: [String] { get }
    /// `answer` is called once per file, on any thread: the file, or `nil`.
    func receive(into folder: URL, answer: @escaping @Sendable (URL?) -> Void)
}

struct SystemShelfPromise: ShelfPromise {
    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        return queue
    }()

    let receiver: NSFilePromiseReceiver

    // `fileNames` is empty until the files are called in; the types are known.
    var names: [String] {
        receiver.fileNames.isEmpty ? receiver.fileTypes.map { _ in String(localized: "File") } : receiver.fileNames
    }

    func receive(into folder: URL, answer: @escaping @Sendable (URL?) -> Void) {
        receiver.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: Self.queue) { url, error in
            answer(error == nil ? url : nil)
        }
    }
}

/// What a drop or a paste holds that the Shelf can take.
@MainActor
struct ShelfDropPayload {
    var urls: [URL] = []
    var promises: [any ShelfPromise] = []
    var contents: [ShelfContent] = []

    var isEmpty: Bool { urls.isEmpty && promises.isEmpty && contents.isEmpty }
    var count: Int { urls.count + promises.count + contents.count }

    /// Image types taken as they are, in order of preference. TIFF last: it
    /// is what the system adds to everything.
    static let imageTypes: [UTType] = [.png, .jpeg, .heic, .gif, .webP, .tiff]

    static var readableTypes: [NSPasteboard.PasteboardType] {
        [.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
            + imageTypes.map { NSPasteboard.PasteboardType($0.identifier) }
    }

    /// For each thing on the pasteboard: the file if there is one, else the
    /// promise of one, else the image itself. An image dragged from a page
    /// often carries all three, and must arrive once.
    static func read(_ pasteboard: NSPasteboard) -> ShelfDropPayload {
        var payload = ShelfDropPayload()
        let objects = pasteboard.readObjects(
            forClasses: [NSURL.self, NSFilePromiseReceiver.self], options: [.urlReadingFileURLsOnly: true]
        ) ?? []
        for object in objects {
            if let url = object as? URL, url.isFileURL {
                payload.urls.append(url)
            } else if let receiver = object as? NSFilePromiseReceiver {
                payload.promises.append(SystemShelfPromise(receiver: receiver))
            }
        }
        guard payload.isEmpty else { return payload }
        for item in pasteboard.pasteboardItems ?? [] {
            for type in imageTypes {
                guard let data = item.data(forType: NSPasteboard.PasteboardType(type.identifier)) else { continue }
                payload.contents.append(ShelfContent(data: data, type: type))
                break
            }
        }
        return payload
    }

    /// Whether `read` would find something, without reading any content.
    static func canRead(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.canReadObject(
            forClasses: [NSURL.self, NSFilePromiseReceiver.self], options: [.urlReadingFileURLsOnly: true]
        ) || pasteboard.availableType(from: imageTypes.map { NSPasteboard.PasteboardType($0.identifier) }) != nil
    }
}

/// What a drag over a place of MONO would lead to. Said before the drop.
public enum ShelfDropState: Equatable, Sendable {
    /// No drag here.
    case idle
    case ready(count: Int)
    /// No room at all.
    case full(count: Int, limit: Int)
    /// Text, a link: nothing that is a file.
    case refused

    public var isIdle: Bool { self == .idle }
}

/// Answers the system during a drag over a place of MONO that leads to the
/// Shelf. A view forwards the calls of `NSDraggingDestination` to it.
@MainActor
public final class ShelfDropReceiver {
    /// What a place that accepts drops registers for. Links and text are in
    /// it so that the refusal can be shown: a view is told nothing about a
    /// drag of a type it did not name.
    public static var registeredTypes: [NSPasteboard.PasteboardType] { ShelfDropPayload.readableTypes + [.URL, .string] }

    public var onStateChange: (@MainActor (ShelfDropState) -> Void)?
    /// What came of a drop.
    public var onReport: (@MainActor (ShelfAddReport) -> Void)?

    /// Room left and the limit; `nil` while nothing can be dropped at all.
    private let capacity: @MainActor () -> (room: Int, limit: Int)?
    private let accept: @MainActor (ShelfDropPayload) -> Task<ShelfAddReport, Never>
    public private(set) var state = ShelfDropState.idle {
        didSet { if state != oldValue { onStateChange?(state) } }
    }

    init(
        capacity: @escaping @MainActor () -> (room: Int, limit: Int)?,
        accept: @escaping @MainActor (ShelfDropPayload) -> Task<ShelfAddReport, Never>
    ) {
        self.capacity = capacity
        self.accept = accept
    }

    /// For `draggingEntered` and `draggingUpdated`. An empty answer refuses.
    public func update(_ info: any NSDraggingInfo) -> NSDragOperation {
        // The Shelf's own items, dragged over the Shelf: nothing to do.
        guard let capacity = capacity(), !ShelfDragPasteboard.isOwnDrag(info) else {
            state = .idle
            return []
        }
        let operation = Self.operation(for: info.draggingSourceOperationMask)
        guard operation != [], ShelfDropPayload.canRead(info.draggingPasteboard) else {
            state = .refused
            return []
        }
        let count = max(info.draggingPasteboard.pasteboardItems?.count ?? 1, 1)
        guard capacity.room > 0 else {
            state = .full(count: count, limit: capacity.limit)
            return []
        }
        state = .ready(count: count)
        return operation
    }

    /// For `draggingExited` and `draggingEnded`.
    public func leave() { state = .idle }

    /// For `performDragOperation`.
    public func perform(_ info: any NSDraggingInfo) -> Bool {
        state = .idle
        guard let capacity = capacity(), capacity.room > 0, !ShelfDragPasteboard.isOwnDrag(info) else { return false }
        let payload = ShelfDropPayload.read(info.draggingPasteboard)
        guard !payload.isEmpty else { return false }
        let task = accept(payload)
        Task { [weak self] in
            let report = await task.value
            self?.onReport?(report)
        }
        return true
    }

    /// What MONO answers to the source. Never `.move` nor `.delete`: a source
    /// told "move" may delete its file once the drop is done.
    nonisolated static func operation(for mask: NSDragOperation) -> NSDragOperation {
        for operation in [NSDragOperation.copy, .link, .generic] where mask.contains(operation) { return operation }
        return []
    }
}

/// A place to drop, around any content: the content is a subview, sees every
/// click as before, and drags that it does not take itself arrive here.
public final class ShelfDropTargetView: NSView {
    private let receiver: ShelfDropReceiver

    public init(receiver: ShelfDropReceiver, content: NSView? = nil) {
        self.receiver = receiver
        super.init(frame: content?.frame ?? .zero)
        registerForDraggedTypes(ShelfDropReceiver.registeredTypes)
        if let content {
            content.frame = bounds
            content.autoresizingMask = [.width, .height]
            addSubview(content)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { receiver.update(sender) }
    public override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { receiver.update(sender) }
    public override func draggingExited(_ sender: (any NSDraggingInfo)?) { receiver.leave() }
    public override func draggingEnded(_ sender: any NSDraggingInfo) { receiver.leave() }
    public override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool { receiver.perform(sender) }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

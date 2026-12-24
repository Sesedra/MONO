// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCore
import UniformTypeIdentifiers
@testable import MonoShelf

// Every file of these tests is made in a temporary folder of its own and
// removed with it. No file of the user is read, listed or touched; the
// general pasteboard is not used.

final class TemporaryFolder {
    let url: URL

    init() {
        let made = FileManager.default.temporaryDirectory
            .appendingPathComponent("mono-shelf-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        // The real path: /var is a link to /private/var.
        url = URL(fileURLWithPath: ShelfFolder.resolved(made.path) ?? made.path, isDirectory: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func file(_ name: String, _ content: String = "content") -> URL {
        let file = url.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(content.utf8).write(to: file)
        return file
    }

    @discardableResult
    func folder(_ name: String) -> URL {
        let folder = url.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Every path under the folder with its content: what "untouched" means.
    func fingerprint(_ sub: String = "") -> [String: String] {
        let root = sub.isEmpty ? url : url.appendingPathComponent(sub)
        var found: [String: String] = [:]
        let enumerator = FileManager.default.enumerator(atPath: root.path)
        while let path = enumerator?.nextObject() as? String {
            found[path] = (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? "<folder>"
        }
        return found
    }
}

func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

@MainActor
final class FakePanel: ShelfPanelPresenting {
    var onKeyChange: (@MainActor (Bool) -> Void)?
    var shows = 0
    var hides: [Bool] = []

    func show() { shows += 1 }
    func hide(isDismissal: Bool) { hides.append(isDismissal) }
}

/// Another application that promised files.
@MainActor
final class FakePromise: ShelfPromise {
    enum Behaviour { case delivers([String: String]), fails, silent }

    let names: [String]
    let behaviour: Behaviour
    private(set) var folder: URL?

    init(_ names: [String], _ behaviour: Behaviour) {
        self.names = names
        self.behaviour = behaviour
    }

    func receive(into folder: URL, answer: @escaping @Sendable (URL?) -> Void) {
        self.folder = folder
        switch behaviour {
        case .silent: break
        case .fails: for _ in names { answer(nil) }
        case .delivers(let files):
            DispatchQueue.global().async {
                for (name, content) in files.sorted(by: { $0.key < $1.key }) {
                    let url = folder.appendingPathComponent(name)
                    try? Data(content.utf8).write(to: url)
                    answer(url)
                }
            }
        }
    }
}

struct NoThumbnails: ShelfThumbnailing {
    func image(for url: URL, side: CGFloat, scale: CGFloat) async -> CGImage? { nil }
}

@MainActor
final class FakeShortcuts: ShortcutRegistering {
    var registered: [ShortcutID: (definition: ShortcutDefinition, handler: @MainActor () -> Void)] = [:]
    func register(_ definition: ShortcutDefinition, handler: @escaping @MainActor () -> Void) {
        registered[definition.id] = (definition, handler)
    }
    func unregister(_ id: ShortcutID) { registered[id] = nil }
    func unregisterAll(ownedBy owner: ModuleID) { registered = registered.filter { $0.value.definition.owner != owner } }
}

@MainActor
final class NoPermissions: PermissionProviding {
    private(set) var requests: [PermissionKind] = []
    func status(of kind: PermissionKind) -> PermissionStatus { .notGranted }
    func currentStatus(of kind: PermissionKind) -> PermissionStatus { .notGranted }
    func request(_ kind: PermissionKind) async -> PermissionStatus {
        requests.append(kind)
        return .notGranted
    }
}

/// The module with stand-ins for everything outside the temporary folder.
@MainActor
final class ShelfRig {
    let temporary = TemporaryFolder()
    let preferences = InMemoryPreferences()
    let settings: ShelfSettings
    let handle: ShelfHandle
    let events = ModuleEventBus()
    let activities = ActivityArbiter()
    let actions = ModuleActionRegistry()
    let focus = KeyboardFocusArbiter()
    let shortcuts = FakeShortcuts()
    let permissions = NoPermissions()
    let panel = FakePanel()
    private(set) var module: ShelfModule?
    private(set) var scope = ModuleScope()

    var references: any ShelfReferencing = SystemShelfReferences()
    var undoLifetime: Duration = .seconds(60)
    var promiseTimeout: Duration = .seconds(20)
    var opened: [[URL]] = []
    var revealed: [[URL]] = []
    var copied: [[URL]] = []
    var chosen: [URL] = []
    var pasted = ShelfDropPayload()
    var changes: [ShelfDidChangeEvent] = []
    var transfers: [TransferActivityEvent] = []
    private var subscriptions: [Any] = []

    var storage: URL { temporary.url.appendingPathComponent("MONO/Shelf", isDirectory: true) }
    var folder: ShelfFolder { ShelfFolder(root: storage) }
    var service: ShelfService { module!.service! }

    init() {
        settings = ShelfSettings(store: preferences)
        handle = ShelfHandle(
            storageDirectory: temporary.url.appendingPathComponent("MONO/Shelf", isDirectory: true), settings: settings
        )
        subscriptions.append(events.subscribe(ShelfDidChangeEvent.self) { [weak self] in self?.changes.append($0) })
        subscriptions.append(events.subscribe(TransferActivityEvent.self) { [weak self] in self?.transfers.append($0) })
    }

    func environment() -> ShelfEnvironment {
        var environment = ShelfEnvironment(
            references: references, thumbnails: NoThumbnails(),
            open: { [weak self] in self?.opened.append($0); return true },
            reveal: { [weak self] in self?.revealed.append($0) },
            copyReferences: { [weak self] in self?.copied.append($0); return true },
            readPasteboard: { [weak self] in self?.pasted ?? ShelfDropPayload() },
            chooseFiles: { [weak self] _ in self?.chosen ?? [] },
            makePanel: { [panel] _ in panel }
        )
        environment.undoLifetime = undoLifetime
        environment.promiseTimeout = promiseTimeout
        return environment
    }

    func start() async throws {
        scope = ModuleScope()
        let module = ShelfModule(handle: handle, environment: { [unowned self] in self.environment() })
        self.module = module
        try await module.start(context: ModuleContext(
            moduleID: .shelf, preferences: preferences, permissions: permissions, shortcuts: shortcuts,
            events: events, activities: activities, actions: actions, focus: focus, scope: scope
        ))
    }

    func stop() async {
        await module?.stop()
        scope.cancelAll()
        module = nil
    }

    /// Quits and opens MONO again.
    func relaunch() async throws {
        await stop()
        try await start()
    }

    func originals(_ names: String...) -> [URL] { names.map { temporary.file("Originals/\($0)", "original \($0)") } }

    static let png: Data = {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        return rep.representation(using: .png, properties: [:])!
    }()

    func addOwned(_ name: String = "Capture.png") async throws -> (item: ShelfItem, url: URL) {
        let report = await handle.add(content: ShelfContent(data: Self.png, type: .png, suggestedName: name))
        let id = report.accepted[0]
        let item = service.items.first { $0.id == id }!
        return (item, service.resolution(of: id).url!)
    }
}

/// The part of a drag the Shelf looks at, over a pasteboard of its own.
@MainActor
final class FakeDrag: NSObject, @preconcurrency NSDraggingInfo {
    let pasteboard: NSPasteboard
    var source: Any?
    var mask: NSDragOperation

    init(_ objects: [any NSPasteboardWriting] = [], mask: NSDragOperation = [.copy, .link, .generic, .move], source: Any? = nil) {
        pasteboard = NSPasteboard(name: NSPasteboard.Name("mono-shelf-tests-\(UUID().uuidString)"))
        pasteboard.clearContents()
        pasteboard.writeObjects(objects)
        self.mask = mask
        self.source = source
    }

    func release() { pasteboard.releaseGlobally() }

    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { mask }
    var draggingLocation: NSPoint = .zero
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingPasteboard: NSPasteboard { pasteboard }
    var draggingSource: Any? { source }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 0
    func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}

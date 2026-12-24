// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import ImageIO
import MonoCore
import UniformTypeIdentifiers
@testable import MonoClipboard

/// A pasteboard that lives in memory. Tests never touch the user's clipboard.
@MainActor
final class FakePasteboard: PasteboardAccessing {
    var changeCount = 0
    var access = PasteboardAccess.allowed
    private(set) var contents: [String: Data] = [:]
    private(set) var urls: [URL] = []
    private(set) var writes: [ClipboardContent] = []
    /// How many times content (not type names) was read.
    private(set) var contentReads = 0

    func put(_ entries: [String: Data], files: [URL] = []) {
        contents = entries
        urls = files
        if !files.isEmpty { contents[PasteboardTypeName.fileURL] = Data(files[0].absoluteString.utf8) }
        changeCount += 1
    }

    func copy(_ text: String, markers: [String] = [], extra: [String: Data] = [:]) {
        var entries = extra
        entries[PasteboardTypeName.string] = Data(text.utf8)
        for marker in markers { entries[marker] = Data() }
        put(entries)
    }

    func types() -> [String] { Array(contents.keys) }

    func string(forType type: String) -> String? {
        contentReads += 1
        return contents[type].flatMap { String(data: $0, encoding: .utf8) }
    }

    func data(forType type: String) -> Data? {
        contentReads += 1
        return contents[type]
    }

    func fileURLs() -> [URL] {
        contentReads += 1
        return urls
    }

    @discardableResult
    func write(_ content: ClipboardContent) -> Int {
        writes.append(content)
        var entries: [String: Data] = [PasteboardTypeName.monoOwnWrite: Data()]
        var files: [URL] = []
        switch content.body {
        case .text(let text):
            entries[PasteboardTypeName.string] = Data(text.utf8)
            if let rtf = content.rtf { entries[PasteboardTypeName.rtf] = rtf }
            if let html = content.html { entries[PasteboardTypeName.html] = html }
        case .files(let paths):
            files = paths.map { URL(fileURLWithPath: $0) }
        case .image(let data, let type):
            entries[type] = data
        }
        put(entries, files: files)
        return changeCount
    }
}

/// Timers that fire only when a test says so.
@MainActor
final class ManualScheduler: ClipboardScheduling {
    @MainActor
    final class Timer: ClipboardScheduledTimer {
        let interval: TimeInterval
        let leeway: TimeInterval
        let repeats: Bool
        let handler: @MainActor () -> Void
        private(set) var isCancelled = false

        init(interval: TimeInterval, leeway: TimeInterval, repeats: Bool, handler: @escaping @MainActor () -> Void) {
            self.interval = interval
            self.leeway = leeway
            self.repeats = repeats
            self.handler = handler
        }

        func cancel() { isCancelled = true }
    }

    private(set) var timers: [Timer] = []

    var active: [Timer] { timers.filter { !$0.isCancelled } }
    var activeRepeating: [Timer] { active.filter(\.repeats) }
    var activeOneShot: [Timer] { active.filter { !$0.repeats } }

    func schedule(
        every interval: TimeInterval, leeway: TimeInterval, repeats: Bool,
        handler: @escaping @MainActor () -> Void
    ) -> any ClipboardScheduledTimer {
        let timer = Timer(interval: interval, leeway: leeway, repeats: repeats, handler: handler)
        timers.append(timer)
        return timer
    }

    /// One tick of the pasteboard monitor.
    func tick() {
        for timer in activeRepeating { timer.handler() }
    }

    func fireOneShots() {
        for timer in activeOneShot {
            timer.cancel()
            timer.handler()
        }
    }
}

@MainActor
final class FakePanel: ClipboardPanelPresenting {
    let model: ClipboardPanelModel
    private(set) var isVisible = false
    private(set) var showCount = 0

    init(model: ClipboardPanelModel) { self.model = model }

    func show() {
        isVisible = true
        showCount += 1
    }

    func hide() {
        guard isVisible else { return }
        isVisible = false
        model.didDismiss()
    }
}

@MainActor
final class FakeShortcuts: ShortcutRegistering {
    private(set) var registered: [ShortcutID: ShortcutDefinition] = [:]
    private(set) var handlers: [ShortcutID: @MainActor () -> Void] = [:]

    func register(_ definition: ShortcutDefinition, handler: @escaping @MainActor () -> Void) {
        registered[definition.id] = definition
        handlers[definition.id] = handler
    }

    func unregister(_ id: ShortcutID) {
        registered[id] = nil
        handlers[id] = nil
    }

    func unregisterAll(ownedBy owner: ModuleID) {
        for (id, definition) in registered where definition.owner == owner { unregister(id) }
    }
}

@MainActor
final class FakePermissions: PermissionProviding {
    func status(of kind: PermissionKind) -> PermissionStatus { .notDetermined }
}

/// A temporary folder removed when the test ends. Never Application Support.
final class TemporaryDirectory: Sendable {
    let url: URL

    init() {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("mono-clipboard-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    /// True when any regular file below the folder contains `needle`.
    func containsBytes(_ needle: String) -> Bool {
        let pattern = Data(needle.utf8)
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) else { return false }
        for case let file as URL in enumerator {
            guard let data = try? Data(contentsOf: file) else { continue }
            if data.range(of: pattern) != nil { return true }
        }
        return false
    }

    func fileNames(in folder: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: url.appendingPathComponent(folder).path)) ?? []
    }
}

enum TestImage {
    /// A small opaque image, encoded. `seed` changes the pixels.
    static func data(width: Int = 64, height: Int = 48, seed: UInt8 = 1, type: UTType = .png) -> Data {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for index in 0..<(width * height) {
            pixels[index * 4] = UInt8(truncatingIfNeeded: index &* Int(seed))
            pixels[index * 4 + 1] = seed
            pixels[index * 4 + 2] = UInt8(truncatingIfNeeded: index / width)
        }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        let image = CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )!
        let output = NSMutableData()
        let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return output as Data
    }
}

/// A started Clipboard module with every dependency faked.
@MainActor
final class ClipboardHarness {
    let directory = TemporaryDirectory()
    let preferences = InMemoryPreferences()
    let settings: ClipboardSettings
    let handle: ClipboardHandle
    let pasteboard = FakePasteboard()
    let scheduler = ManualScheduler()
    let events = ModuleEventBus()
    let activities = ActivityArbiter()
    let actions = ModuleActionRegistry()
    let shortcuts = FakeShortcuts()
    var scope = ModuleScope()
    var module: ClipboardModule?

    var frontmost: ClipboardSourceApp? = ClipboardSourceApp(bundleID: "com.example.editor", name: "Editor")
    var idleSeconds: TimeInterval = 0
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var confirmClearAnswer = true
    private(set) var confirmClearCount = 0
    private(set) var panels: [FakePanel] = []

    private(set) var captureEvents: [ClipboardDidCaptureEvent] = []
    private(set) var colorEvents: [ClipboardDidDetectColorEvent] = []

    var storageURL: URL { directory.url.appendingPathComponent("Clipboard", isDirectory: true) }

    init() {
        settings = ClipboardSettings(store: preferences)
        handle = ClipboardHandle(
            storageDirectory: directory.url.appendingPathComponent("Clipboard", isDirectory: true),
            settings: settings
        )
        activities.attachPresenter()
        events.subscribe(ClipboardDidCaptureEvent.self) { [weak self] in self?.captureEvents.append($0) }
        events.subscribe(ClipboardDidDetectColorEvent.self) { [weak self] in self?.colorEvents.append($0) }
    }

    func makeModule() -> ClipboardModule {
        ClipboardModule(settings: settings, handle: handle) { [unowned self] in
            ClipboardEnvironment(
                pasteboard: self.pasteboard,
                scheduler: self.scheduler,
                frontmostApp: { self.frontmost },
                secondsSinceUserInput: { self.idleSeconds },
                now: { self.now },
                makePanel: { model in
                    let panel = FakePanel(model: model)
                    self.panels.append(panel)
                    return panel
                },
                confirmClear: {
                    self.confirmClearCount += 1
                    return self.confirmClearAnswer
                }
            )
        }
    }

    func start() async throws {
        let module = makeModule()
        scope = ModuleScope()
        let context = ModuleContext(
            moduleID: .clipboard, preferences: preferences, permissions: FakePermissions(),
            shortcuts: shortcuts, events: events, activities: activities, actions: actions, scope: scope
        )
        try await module.start(context: context)
        self.module = module
    }

    func stop() async {
        await module?.stop()
        scope.cancelAll()
        module = nil
    }

    /// Lets the monitor notice the pasteboard, then waits for the store.
    func tick() async {
        now.addTimeInterval(1)
        scheduler.tick()
        await drain()
    }

    func drain() async {
        await module?.service?.drain()
    }

    /// Copies `text` in the fake pasteboard and lets MONO capture it.
    func userCopies(_ text: String, markers: [String] = []) async {
        pasteboard.copy(text, markers: markers)
        await tick()
    }

    func items(_ query: ClipboardQuery = ClipboardQuery(), limit: Int = 100) async -> [ClipboardItem] {
        await module?.service?.page(query, after: nil, limit: limit) ?? []
    }
}

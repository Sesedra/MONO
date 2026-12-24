// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import CoreText
import Foundation
import MonoCore
@testable import MonoCreative

// Stand-ins for everything Creative touches outside itself. No test here
// reads the screen, shows a system panel or prompt, or writes to the user's
// clipboard.

@MainActor
final class FakePermissions: PermissionProviding {
    var screen: PermissionStatus = .granted
    var answer: PermissionStatus?
    private(set) var requests: [PermissionKind] = []
    func status(of kind: PermissionKind) -> PermissionStatus { kind == .screenRecording ? screen : .notGranted }
    func request(_ kind: PermissionKind) async -> PermissionStatus {
        requests.append(kind)
        if let answer { screen = answer }
        return screen
    }
}

@MainActor
final class FakeScreen: CreativeScreenReading {
    var displayList = [Displays.retina]
    var windowList: [CaptureWindow] = []
    var error: CreativeCaptureError?
    private(set) var pieces: [CapturePiece] = []
    private(set) var windowReads: [UInt32] = []
    private(set) var windowLists = 0
    private(set) var pointers: [Bool] = []
    var readCount: Int { pieces.count + windowReads.count }
    /// Holds a read until released, to act while it is in flight.
    var gate: Gate?

    func displays() -> [CaptureDisplay] { displayList }
    func pointerLocation() -> CGPoint { CGPoint(x: 100, y: 100) }
    func windows() async throws -> [CaptureWindow] {
        windowLists += 1
        if let error { throw error }
        return windowList
    }

    func image(of piece: CapturePiece, showsPointer: Bool) async throws -> CGImage {
        pieces.append(piece)
        pointers.append(showsPointer)
        await gate?.wait()
        if let error { throw error }
        return Images.solid(Int(piece.pixelSize.width), Int(piece.pixelSize.height), .init(red: 0, green: 128, blue: 255))
    }

    func image(ofWindow id: UInt32, showsPointer: Bool) async throws -> (image: CGImage, scale: CGFloat) {
        windowReads.append(id)
        if let error { throw error }
        return (Images.solid(200, 100, .init(red: 9, green: 9, blue: 9)), 2)
    }
}

@MainActor
final class Gate {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false
    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiting.append($0) }
    }
    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

@MainActor
final class FakeSampler: CreativeColorSampling {
    var result: CreativeColor.Conversion? = .init(color: .init(red: 0xFF, green: 0x5C, blue: 0x9A), wasClipped: false)
    var gate: Gate?
    private(set) var count = 0
    func sample() async -> CreativeColor.Conversion? {
        count += 1
        await gate?.wait()
        return result
    }
}

@MainActor
final class FakePasteboard: CreativePasteboardWriting {
    private(set) var colors: [String] = []
    private(set) var texts: [String] = []
    private(set) var images: [Data] = []
    var isUntouched: Bool { colors.isEmpty && texts.isEmpty && images.isEmpty }
    func copyColor(_ text: String) { colors.append(text) }
    func copyPrivateText(_ text: String) { texts.append(text) }
    func copyPrivateImage(_ png: Data) { images.append(png) }
}

@MainActor
final class FakeFiles: CreativeFileChoosing {
    var image: URL?
    var destination: URL?
    private(set) var names: [String] = []
    func chooseImage() async -> URL? { image }
    func chooseDestination(suggestedName: String, kind: CreativeFileKind) async -> URL? {
        names.append(suggestedName)
        return destination
    }
}

final class FakeRecognizer: CreativeTextRecognizing, @unchecked Sendable {
    var result: Result<[String], TextRecognitionError> = .success(["One", "Two"])
    var delay: Duration?
    var languages = ["en-US", "fr-FR"]
    private(set) var options: [TextRecognitionOptions] = []
    func supportedLanguages() -> [String] { languages }
    func recognise(
        _ image: CGImage, options: TextRecognitionOptions, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> [RecognisedLine] {
        self.options.append(options)
        if let delay { try await Task.sleep(for: delay) }
        progress(1)
        return try result.get().map { RecognisedLine(text: $0, box: .init(x: 0, y: 0, width: 1, height: 0.1)) }
    }
}

@MainActor
final class FakeSelector: CaptureSelecting {
    var onDisplayChange: (@MainActor () -> Void)?
    private(set) var model: CaptureSelectionModel?
    private(set) var isShown = false
    private(set) var shown = 0
    /// What the user does as soon as the selection appears.
    var act: (@MainActor (CaptureSelectionModel) -> Void)?
    func show(_ model: CaptureSelectionModel) {
        self.model = model
        isShown = true
        shown += 1
        if let act { Task { act(model) } }
    }
    func hide() { isShown = false }
    private(set) var shutters: [CGRect] = []
    func shutter(over rect: CGRect) { shutters.append(rect) }
    func cancelShutter() {}
}

@MainActor
final class FakePanel: CreativePanelPresenting {
    private(set) var content: CreativePanelContent?
    private(set) var shown = 0
    var isVisible: Bool { content != nil }
    var onResignKey: (@MainActor () -> Void)?
    var onBecomeKey: (@MainActor () -> Void)?
    var onApplicationChange: (@MainActor () -> Void)?
    func show(_ content: CreativePanelContent) {
        self.content = content
        shown += 1
    }
    func hide() { content = nil }

    var launcher: CreativeLauncherModel? { if case .launcher(let model) = content { model } else { nil } }
    var studio: CreativeStudioModel? { if case .studio(let model) = content { model } else { nil } }
    var preview: CreativePreviewModel? { if case .preview(let model) = content { model } else { nil } }
    var text: CreativeTextModel? { if case .text(let model) = content { model } else { nil } }
    var permission: CreativePermissionModel? { if case .permission(let model) = content { model } else { nil } }
    var failure: CreativeFailureModel? { if case .failure(let model) = content { model } else { nil } }
}

@MainActor
final class FakeShortcuts: ShortcutRegistering {
    private(set) var handlers: [ShortcutID: @MainActor () -> Void] = [:]
    func register(_ definition: ShortcutDefinition, handler: @escaping @MainActor () -> Void) { handlers[definition.id] = handler }
    func unregister(_ id: ShortcutID) { handlers[id] = nil }
    func unregisterAll(ownedBy owner: ModuleID) { handlers = [:] }
}

enum Displays {
    static let retina = CaptureDisplay(id: 1, name: "Built-in", frame: CGRect(x: 0, y: 0, width: 1000, height: 600), scale: 2)
    /// To the right, higher up, at one pixel per point.
    static let external = CaptureDisplay(id: 2, name: "External", frame: CGRect(x: 1000, y: 100, width: 1920, height: 1080), scale: 1)
}

enum Images {
    static func solid(_ width: Int, _ height: Int, _ color: CreativeColor) -> CGImage {
        let context = context(width, height)
        context.setFillColor(CGColor(srgbRed: color.components.red, green: color.components.green, blue: color.components.blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    /// Black text on white, one line every `spacing` pixels from the top.
    static func text(_ lines: [String], width: Int, height: Int, size: CGFloat = 40, spacing: CGFloat = 80) -> CGImage {
        let context = context(width, height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for (index, line) in lines.enumerated() {
            let string = NSAttributedString(string: line, attributes: [
                .font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.black,
            ])
            context.textPosition = CGPoint(x: 40, y: CGFloat(height) - spacing * CGFloat(index + 1))
            CTLineDraw(CTLineCreateWithAttributedString(string), context)
        }
        return context.makeImage()!
    }

    static func pixel(_ image: CGImage, x: Int, yFromTop: Int) -> CreativeColor {
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let rect = CGRect(x: -x, y: -(image.height - 1 - yFromTop), width: image.width, height: image.height)
        context.draw(image, in: rect)
        return CreativeColor(red: bytes[0], green: bytes[1], blue: bytes[2], alpha: bytes[3])
    }

    private static func context(_ width: Int, _ height: Int) -> CGContext {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
    }
}

/// A Creative module started on fakes.
@MainActor
final class Rig {
    let store = InMemoryPreferences()
    let permissions = FakePermissions()
    let screen = FakeScreen()
    let sampler = FakeSampler()
    let pasteboard = FakePasteboard()
    let files = FakeFiles()
    let recognizer = FakeRecognizer()
    let selector = FakeSelector()
    let panel = FakePanel()
    let shortcuts = FakeShortcuts()
    let events = ModuleEventBus()
    let activities = ActivityArbiter()
    let actions = ModuleActionRegistry()
    let focus = KeyboardFocusArbiter()
    let scope = ModuleScope()
    let handle: CreativeHandle
    let module: CreativeModule
    private(set) var finished: [CreativeDidFinishEvent.Operation] = []
    private(set) var log: [String] = []
    private var subscription: EventSubscription?
    private var openedSettings = 0

    init() {
        let settings = CreativeSettings(store: store)
        handle = CreativeHandle(
            settings: settings, library: CreativeLibrary(store: store), permissions: permissions,
            openScreenRecordingSettings: {}
        )
        weak var rig: Rig?
        let environment = CreativeEnvironment(
            screen: screen, sampler: sampler, pasteboard: pasteboard, files: files, recognizer: recognizer,
            makeSelector: { [selector] in selector }, makePanel: { [panel] in panel },
            log: { rig?.log.append($0) }
        )
        module = CreativeModule(handle: handle) { environment }
        rig = self
        activities.attachPresenter()
        subscription = events.subscribe(CreativeDidFinishEvent.self) { [weak self] in self?.finished.append($0.operation) }
    }

    var service: CreativeService { module.service! }
    var library: CreativeLibrary { handle.library }

    func start() async throws -> Rig {
        try await module.start(context: ModuleContext(
            moduleID: .creative, preferences: store, permissions: permissions, shortcuts: shortcuts, events: events,
            activities: activities, actions: actions, focus: focus, scope: scope
        ))
        return self
    }

    /// Lets tasks started by a callback run, until `condition` holds.
    func until(_ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    }
}

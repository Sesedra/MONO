// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCore
import MonoDesignSystem
import Observation

// The view models of what the Creative panel shows: the launcher, the colour
// studio, the preview of a capture, the text view and the explanation of the
// permission. All behaviour lives here; the views only draw.

/// A key press the Creative panel understands.
public enum CreativePanelKey: Equatable, Sendable {
    case left, right, up, down, next, previous
    case confirm, cancel
    /// ⌘Return: the only key that lets macOS be asked for the permission.
    case commandConfirm
    case copy, save, open, undo, pick, addToShelf, addToPalette, recognise, capture, back, delete

    /// - Parameter isEditing: a text field or the recognised text has the
    ///   caret. The keys of text editing then belong to it.
    public init?(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, characters: String?, isEditing: Bool) {
        let flags = modifiers.intersection([.command, .control, .option, .shift])
        if flags == [.command, .shift], characters?.lowercased() == "s" {
            self = .addToShelf
            return
        }
        if flags == [.command] {
            // By the letter typed, so ⌘Z is Z on every keyboard layout.
            switch characters?.lowercased() {
            case "w": self = .cancel
            case "s": self = .save
            case "o": self = .open
            case "c" where !isEditing: self = .copy
            case "z" where !isEditing: self = .undo
            case "p": self = .pick
            case "d": self = .addToPalette
            case "t": self = .recognise
            case "[": self = .back
            default:
                guard keyCode == 36 || keyCode == 76 else { return nil }
                self = .commandConfirm
            }
            return
        }
        if keyCode == 53, flags.isEmpty {
            self = .cancel
            return
        }
        guard !isEditing else { return nil }
        switch (keyCode, flags) {
        case (123, []): self = .left
        case (124, []): self = .right
        case (125, []): self = .down
        case (126, []): self = .up
        case (48, []): self = .next
        case (48, [.shift]): self = .previous
        case (36, []), (76, []): self = .confirm
        case (51, []), (117, []): self = .delete
        default:
            guard flags.isEmpty else { return nil }
            // The letters the launcher shows on its tiles.
            switch characters?.lowercased() {
            case "p": self = .pick
            case "c": self = .capture
            case "t": self = .recognise
            default: return nil
            }
        }
    }
}

/// What the panel is showing.
public enum CreativePanelContent {
    case launcher(CreativeLauncherModel)
    case studio(CreativeStudioModel)
    case preview(CreativePreviewModel)
    case text(CreativeTextModel)
    case permission(CreativePermissionModel)
    case failure(CreativeFailureModel)

    /// `true` when the key was consumed.
    @MainActor
    public func handle(_ key: CreativePanelKey) -> Bool {
        switch self {
        case .launcher(let model): model.handle(key)
        case .studio(let model): model.handle(key)
        case .preview(let model): model.handle(key)
        case .text(let model): model.handle(key)
        case .permission(let model): model.handle(key)
        case .failure(let model): model.handle(key)
        }
    }

    /// The panel stays when the user turns to another application: it holds
    /// something they are working with, or sends them to System Settings.
    public var staysWhenInactive: Bool {
        if case .launcher = self { return false }
        return true
    }

    /// Closing it would lose what exists nowhere else: a capture that was
    /// not saved, a text that was not copied. When another MONO surface takes
    /// the keyboard, this panel gives it up and stays.
    public var holdsUnsavedWork: Bool {
        switch self {
        case .preview, .text: true
        case .launcher, .studio, .permission, .failure: false
        }
    }
}

extension CreativePanelContent {
    /// Work that exists only here and was not kept: an image not copied nor
    /// saved, a text being read or read.
    @MainActor
    var wouldLoseWork: Bool {
        switch self {
        case .preview(let model): !model.isKept
        case .text(let model): model.isBusy || model.hasText
        case .launcher, .studio, .permission, .failure: false
        }
    }
}

/// Shows the Creative panel. An `NSPanel` in production, a recorder in tests.
@MainActor
public protocol CreativePanelPresenting: AnyObject {
    func show(_ content: CreativePanelContent)
    func hide()
    var isVisible: Bool { get }
    var onResignKey: (@MainActor () -> Void)? { get set }
    var onBecomeKey: (@MainActor () -> Void)? { get set }
    /// Another application came forward (System Settings, maybe).
    var onApplicationChange: (@MainActor () -> Void)? { get set }
}

// MARK: - Launcher

/// What the launcher, the shortcuts and the actions can start.
public enum CreativeCommand: String, CaseIterable, Sendable {
    case pickColor, openColors, captureArea, captureWindow, captureDisplay, recogniseText

    public var title: String {
        switch self {
        case .pickColor: "Pick a Colour"
        case .openColors: "Colours and Palettes"
        case .captureArea: "Capture an Area"
        case .captureWindow: "Capture a Window"
        case .captureDisplay: "Capture a Display"
        case .recogniseText: "Recognise Text"
        }
    }

    public var symbolName: String {
        switch self {
        case .pickColor: "eyedropper"
        case .openColors: "swatchpalette"
        case .captureArea: "viewfinder"
        case .captureWindow: "macwindow"
        case .captureDisplay: "display"
        case .recogniseText: "text.viewfinder"
        }
    }

    public var captureTarget: CaptureTarget? {
        switch self {
        case .captureArea: .area
        case .captureWindow: .window
        case .captureDisplay: .display
        case .pickColor, .openColors, .recogniseText: nil
        }
    }
}

@MainActor
@Observable
public final class CreativeLauncherModel {
    /// The three acts, in reading order.
    public static let order: [CreativeCommand] = [.pickColor, .captureArea, .recogniseText]

    public private(set) var selection: CreativeCommand = .pickColor
    public let recent: [CreativeColor]
    /// The clipboard is asked when the user presses Import, not to draw this.
    public let offersClipboard: Bool
    /// Localisation key: the import found nothing.
    public private(set) var notice: String?
    @ObservationIgnored public var onShowColor: (@MainActor (CreativeColor?) -> Void)?
    /// Answers whether a colour was found (and shown).
    @ObservationIgnored public var onImport: (@MainActor () async -> Bool)?
    @ObservationIgnored public var onSettings: (@MainActor () -> Void)?
    @ObservationIgnored public var onRun: (@MainActor (CreativeCommand) -> Void)?
    @ObservationIgnored public var onClose: (@MainActor () -> Void)?

    public init(recent: [CreativeColor], offersClipboard: Bool = false) {
        self.recent = recent
        self.offersClipboard = offersClipboard
    }

    public func importFromClipboard() async {
        guard let onImport else { return }
        if await !onImport() { notice = "No colour in the clipboard history" }
    }

    public func run(_ command: CreativeCommand) { onRun?(command) }

    @discardableResult
    public func handle(_ key: CreativePanelKey) -> Bool {
        switch key {
        case .cancel: onClose?()
        case .confirm: run(selection)
        case .right, .down, .next: step(1)
        case .left, .up, .previous: step(-1)
        case .pick: run(.pickColor)
        case .capture: run(.captureArea)
        case .recognise: run(.recogniseText)
        default: return false
        }
        return true
    }

    private func step(_ offset: Int) {
        let index = Self.order.firstIndex(of: selection) ?? 0
        selection = Self.order[(index + offset + Self.order.count) % Self.order.count]
        MonoAnnouncement.post(key: selection.title)
    }
}

// MARK: - Preview of a capture

@MainActor
@Observable
public final class CreativePreviewModel {
    public enum Work: Equatable, Sendable { case copying, saving, shelving }

    public let image: CreativeImage
    public private(set) var work: Work?
    public var confirmation: MonoConfirmation?
    /// Localisation key of the last failure.
    public private(set) var failure: String?
    /// Something was done with the capture: it is no longer only here.
    public private(set) var isKept = false

    @ObservationIgnored let pasteboard: any CreativePasteboardWriting
    @ObservationIgnored let files: any CreativeFileChoosing
    @ObservationIgnored let shelf: CreativeShelfPort?
    @ObservationIgnored let fileName: String
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored public var onRecognise: (@MainActor (CreativeImage) -> Void)?
    /// What was done, for the confirmation on the Island.
    @ObservationIgnored public var onDone: (@MainActor (Work) -> Void)?
    @ObservationIgnored public var onBack: (@MainActor () -> Void)?
    @ObservationIgnored public var onClose: (@MainActor () -> Void)?

    public init(
        image: CreativeImage, fileName: String, pasteboard: any CreativePasteboardWriting,
        files: any CreativeFileChoosing, shelf: CreativeShelfPort?
    ) {
        self.image = image
        self.fileName = fileName
        self.pasteboard = pasteboard
        self.files = files
        self.shelf = shelf
    }

    /// `nil`: the application has no Shelf to offer, and shows no button.
    public var isShelfAvailable: Bool? { shelf?.isAvailable() }

    public func copy() {
        perform(.copying) { [pasteboard] png in
            pasteboard.copyPrivateImage(png)
            return "Copied"
        }
    }

    public func save() {
        guard work == nil else { return }
        work = .saving
        failure = nil
        task = Task { [weak self, files, fileName, image] in
            guard let url = await files.chooseDestination(suggestedName: fileName, kind: .png) else {
                self?.work = nil
                return
            }
            let result = await Self.offMain { () throws in
                try CreativeImageCodec.png(image).write(to: url, options: .atomic)
            }
            guard let self, !Task.isCancelled else { return }
            self.finish(result.map { "Saved" }, or: "The file could not be written")
        }
    }

    public func addToShelf() {
        guard let shelf, shelf.isAvailable() else { return }
        perform(.shelving) { [fileName] png in
            await shelf.add(png, fileName + ".png") ? "Added to Shelf" : nil
        }
    }

    public func recogniseText() { onRecognise?(image) }

    /// Encodes away from the main thread, then hands the PNG to `use`, which
    /// answers with a confirmation (a localisation key) or `nil` for a failure.
    private func perform(_ kind: Work, use: @escaping @MainActor (Data) async -> String?) {
        guard work == nil else { return }
        work = kind
        failure = nil
        task = Task { [weak self, image] in
            let encoded = await Self.offMain { () throws in try CreativeImageCodec.png(image) }
            guard !Task.isCancelled else { return }
            switch encoded {
            case .failure:
                self?.finish(encoded.map { _ in "" }, or: CreativeImageError.encoding.message)
            case .success(let png):
                let message = await use(png)
                guard !Task.isCancelled else { return }
                self?.finish(message.map { .success($0) } ?? .failure(CreativeImageError.encoding), or: "The Shelf did not take it")
            }
        }
    }

    private func finish(_ result: Result<String, any Error>, or failureKey: String) {
        let done = work
        work = nil
        switch result {
        case .success(let key):
            isKept = true
            if let done { onDone?(done) }
            confirmation = MonoConfirmation(Bundle.main.localizedString(forKey: key, value: nil, table: nil))
        case .failure:
            failure = failureKey
        }
    }

    static func offMain<Value: Sendable>(
        _ body: @escaping @Sendable () throws -> Value
    ) async -> Result<Value, any Error> {
        await Task.detached(priority: .userInitiated) { Result { try body() } }.value
    }

    /// Stops what is running. The image goes with the model.
    func stop() {
        task?.cancel()
        task = nil
    }

    /// For tests: waits for the work in progress.
    func settle() async { await task?.value }

    @discardableResult
    public func handle(_ key: CreativePanelKey) -> Bool {
        switch key {
        case .cancel: onClose?()
        case .copy: copy()
        case .save: save()
        case .addToShelf: addToShelf()
        case .recognise: recogniseText()
        case .back: onBack?()
        default: return false
        }
        return true
    }
}

// MARK: - Text

@MainActor
@Observable
public final class CreativeTextModel {
    public enum Phase: Equatable, Sendable {
        /// Waiting for an image.
        case ready
        case opening
        /// 0…1, in bands of the image.
        case reading(Double)
        case done
        /// Read to the end: there is no text in the image.
        case empty
        case cancelled
        /// Localisation key.
        case failed(String)
    }

    public private(set) var phase: Phase = .ready
    public private(set) var image: CreativeImage?
    /// The lines as they were read, for the marks on the image.
    public private(set) var lines: [RecognisedLine] = []
    /// What was read, then what the user made of it.
    public var text = ""
    public var confirmation: MonoConfirmation?
    public private(set) var exportFailure: String?

    @ObservationIgnored private let recognizer: any CreativeTextRecognizing
    @ObservationIgnored private let settings: CreativeSettings
    @ObservationIgnored private let pasteboard: any CreativePasteboardWriting
    @ObservationIgnored private let files: any CreativeFileChoosing
    @ObservationIgnored private let fileName: String
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Which reading the callbacks belong to: a late one changes nothing.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored public var onCapture: (@MainActor () -> Void)?
    @ObservationIgnored public var onBack: (@MainActor () -> Void)?
    @ObservationIgnored public var onClose: (@MainActor () -> Void)?
    @ObservationIgnored public var onRecognised: (@MainActor (_ lineCount: Int) -> Void)?
    @ObservationIgnored public var onCopied: (@MainActor (_ lineCount: Int) -> Void)?
    @ObservationIgnored public var onSettings: (@MainActor () -> Void)?
    public let languages: [String]

    public init(
        recognizer: any CreativeTextRecognizing, settings: CreativeSettings,
        pasteboard: any CreativePasteboardWriting, files: any CreativeFileChoosing,
        fileName: String
    ) {
        self.recognizer = recognizer
        self.settings = settings
        self.pasteboard = pasteboard
        self.files = files
        self.fileName = fileName
        languages = recognizer.supportedLanguages()
    }

    public var isBusy: Bool {
        switch phase {
        case .opening, .reading: true
        case .ready, .done, .empty, .cancelled, .failed: false
        }
    }

    public var hasText: Bool { phase == .done && !text.allSatisfy(\.isWhitespace) }

    /// The language asked for. One that this Mac no longer offers is detected.
    public var language: String {
        get { languages.contains(settings.textLanguage) ? settings.textLanguage : "" }
        set {
            guard newValue != settings.textLanguage else { return }
            settings.textLanguage = newValue
            if let image { read(image) }
        }
    }

    // MARK: Input

    public func openImage() {
        Task { [weak self, files] in
            guard let url = await files.chooseImage() else { return }
            self?.load { () throws(CreativeImageError) in try CreativeImageCodec.load(url) }
        }
    }

    public func open(_ url: URL) { load { () throws(CreativeImageError) in try CreativeImageCodec.load(url) } }
    public func open(_ data: Data) { load { () throws(CreativeImageError) in try CreativeImageCodec.load(data) } }

    private func load(_ body: @escaping @Sendable () throws(CreativeImageError) -> CreativeImage) {
        let turn = begin(.opening)
        image = nil
        task = Task { [weak self] in
            let result = await CreativePreviewModel.offMain { () throws in try body() }
            guard let self, self.generation == turn else { return }
            switch result {
            case .success(let image): self.read(image)
            case .failure(let error):
                self.phase = .failed((error as? CreativeImageError ?? .unreadable).message)
            }
        }
    }

    public func read(_ image: CreativeImage) {
        let turn = begin(.reading(0))
        self.image = image
        let options = TextRecognitionOptions(language: language, correctsText: settings.correctsText)
        let report: @Sendable (Double) -> Void = { [weak self] value in
            Task { @MainActor in self?.advance(to: value, turn: turn) }
        }
        task = Task { [weak self, recognizer] in
            let result: Result<[RecognisedLine], any Error>
            do {
                result = .success(try await recognizer.recognise(image.cgImage, options: options, progress: report))
            } catch {
                result = .failure(error)
            }
            guard let self, self.generation == turn else { return }
            self.conclude(result)
        }
    }

    private func begin(_ phase: Phase) -> Int {
        task?.cancel()
        generation += 1
        self.phase = phase
        text = ""
        lines = []
        exportFailure = nil
        return generation
    }

    private func advance(to value: Double, turn: Int) {
        guard generation == turn, case .reading(let current) = phase, value > current else { return }
        phase = .reading(min(value, 1))
    }

    private func conclude(_ result: Result<[RecognisedLine], any Error>) {
        task = nil
        switch result {
        case .success(let lines) where lines.allSatisfy({ $0.text.allSatisfy(\.isWhitespace) }):
            phase = .empty
            MonoAnnouncement.post(key: "No text found")
        case .success(let lines):
            self.lines = lines
            text = lines.map(\.text).joined(separator: "\n")
            phase = .done
            MonoAnnouncement.post(key: "Text recognised")
            onRecognised?(lines.count)
        case .failure(TextRecognitionError.cancelled), .failure(is CancellationError):
            phase = .cancelled
        case .failure:
            phase = .failed("The text could not be read")
        }
    }

    public func cancelReading() {
        guard isBusy else { return }
        generation += 1
        task?.cancel()
        task = nil
        phase = .cancelled
    }

    public func retry() {
        if let image { read(image) }
    }

    // MARK: Output

    public var lineCount: Int { text.split(whereSeparator: \.isNewline).count }

    public func copy() {
        guard hasText else { return }
        pasteboard.copyPrivateText(text)
        onCopied?(lineCount)
        confirmation = MonoConfirmation(Bundle.main.localizedString(forKey: "Copied", value: nil, table: nil))
    }

    public func export() {
        guard hasText else { return }
        exportFailure = nil
        let text = text
        Task { [weak self, files, fileName] in
            guard let url = await files.chooseDestination(suggestedName: fileName, kind: .text) else { return }
            let result = await CreativePreviewModel.offMain { () throws in
                try Data(text.utf8).write(to: url, options: .atomic)
            }
            guard let self else { return }
            switch result {
            case .success:
                self.confirmation = MonoConfirmation(Bundle.main.localizedString(forKey: "Saved", value: nil, table: nil))
            case .failure:
                self.exportFailure = "The file could not be written"
            }
        }
    }

    func stop() {
        generation += 1
        task?.cancel()
        task = nil
    }

    func settle() async {
        while let running = task {
            await running.value
            if task == running { break }
        }
    }

    @discardableResult
    public func handle(_ key: CreativePanelKey) -> Bool {
        switch key {
        // Escape stops the reading first, then closes.
        case .cancel: if isBusy { cancelReading() } else { onClose?() }
        case .copy: copy()
        case .save: export()
        case .open: openImage()
        case .back: onBack?()
        case .capture: onCapture?()
        default: return false
        }
        return true
    }
}

// MARK: - Permission

/// MONO's own explanation of Screen Recording, before macOS asks.
@MainActor
@Observable
public final class CreativePermissionModel {
    public private(set) var status: PermissionStatus
    public private(set) var hasAskedSystem = false
    public private(set) var isAsking = false
    /// macOS answered "refused" to a capture although MONO had been allowed.
    public let wasRevoked: Bool

    @ObservationIgnored private let permissions: any PermissionProviding
    @ObservationIgnored private let openSettings: @MainActor () -> Void
    @ObservationIgnored public var onClose: (@MainActor () -> Void)?
    /// Reading the text of a file needs no permission: offered instead.
    @ObservationIgnored public var onChooseImage: (@MainActor () -> Void)?

    public init(
        permissions: any PermissionProviding, wasRevoked: Bool = false, openSettings: @escaping @MainActor () -> Void
    ) {
        self.permissions = permissions
        self.wasRevoked = wasRevoked
        self.openSettings = openSettings
        status = permissions.currentStatus(of: .screenRecording)
    }

    public var isGranted: Bool { status.isGranted }
    public var canAskSystem: Bool { !isGranted && !hasAskedSystem && !isAsking }

    public func refresh() {
        let fresh = permissions.currentStatus(of: .screenRecording)
        if fresh != status { status = fresh }
    }

    public func askSystem() async {
        guard canAskSystem else { return }
        isAsking = true
        hasAskedSystem = true
        status = await permissions.request(.screenRecording)
        isAsking = false
    }

    public func openSystemSettings() { openSettings() }

    /// As for Accessibility (QA3-64): the panel may have been raised by a
    /// shortcut while the user was typing, so plain Return only leaves.
    @discardableResult
    public func handle(_ key: CreativePanelKey) -> Bool {
        switch key {
        case .cancel, .confirm: onClose?()
        case .commandConfirm: Task { await askSystem() }
        case .open: if !isGranted { openSystemSettings() }
        default: return false
        }
        return true
    }
}

// MARK: - Failure

/// A capture that could not be made. Nothing half done is shown.
@MainActor
@Observable
public final class CreativeFailureModel {
    /// Localisation key.
    public let message: String
    @ObservationIgnored public var onRetry: (@MainActor () -> Void)?
    @ObservationIgnored public var onClose: (@MainActor () -> Void)?

    public init(message: String) { self.message = message }

    @discardableResult
    public func handle(_ key: CreativePanelKey) -> Bool {
        switch key {
        case .cancel: onClose?()
        case .confirm: onRetry?()
        default: return false
        }
        return true
    }
}

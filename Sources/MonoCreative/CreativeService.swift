// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import MonoCore
import MonoDesignSystem

public extension FocusSurfaceID {
    /// The Creative panel and the selection of a capture.
    static let creative = FocusSurfaceID(rawValue: "creative")
}

public extension ActivityKind {
    static let creative = ActivityKind(rawValue: "creative")
}

/// The running part of Creative: what a command does from start to finish,
/// and which surface is up. One surface at a time, one operation at a time.
@MainActor
final class CreativeService {
    private let settings: CreativeSettings
    private let library: CreativeLibrary
    private let environment: CreativeEnvironment
    private let permissions: any PermissionProviding
    private let events: ModuleEventBus
    private let activities: ActivityArbiter
    private let focus: KeyboardFocusArbiter
    private weak var handle: CreativeHandle?

    private var panel: (any CreativePanelPresenting)?
    private var selector: (any CaptureSelecting)?
    private(set) var content: CreativePanelContent?
    /// A capture or a text not kept yet, covered by another surface (the
    /// studio, the explanation). It comes back when that one closes.
    private(set) var parked: CreativePanelContent?
    /// Put aside while a colour or a capture is being chosen.
    private var interrupted: CreativePanelContent?
    private var selection: CaptureSelectionModel?
    /// A colour is being sampled, or a capture is being chosen or read.
    private(set) var isOperating = false
    /// Raised by everything that makes a running operation pointless.
    private var generation = 0
    private(set) var isSuspended = false

    init(
        settings: CreativeSettings, library: CreativeLibrary, environment: CreativeEnvironment,
        permissions: any PermissionProviding, events: ModuleEventBus, activities: ActivityArbiter,
        focus: KeyboardFocusArbiter, handle: CreativeHandle
    ) {
        self.settings = settings
        self.library = library
        self.environment = environment
        self.permissions = permissions
        self.events = events
        self.activities = activities
        self.focus = focus
        self.handle = handle
    }

    private static let paused = ActionResult.unavailable(reason: "Creative is paused")
    private static let busy = ActionResult.unavailable(reason: "Creative is already busy on screen")

    // MARK: Commands

    @discardableResult
    func run(_ command: CreativeCommand) async -> ActionResult {
        switch command {
        case .pickColor: await pickColor()
        case .openColors: showStudio()
        case .captureArea: await capture(.area)
        case .captureWindow: await capture(.window)
        case .captureDisplay: await capture(.display)
        case .recogniseText: showText()
        }
    }

    /// Opens the launcher, or closes it when it is already there.
    @discardableResult
    func toggleLauncher() -> ActionResult {
        guard !isSuspended else { return Self.paused }
        guard !isOperating else { return Self.busy }
        if case .launcher = content {
            close()
            return .success()
        }
        // A capture or a text that was not kept comes forward instead of
        // being thrown away by a shortcut.
        if let content, content.holdsUnsavedWork {
            present(content)
            return .success()
        }
        showLauncher()
        return .success()
    }

    private func showLauncher(dropping: Bool = false) {
        let clipboardColor = settings.offersClipboardColor ? handle?.clipboardColor : nil
        let model = CreativeLauncherModel(recent: library.history, offersClipboard: clipboardColor != nil)
        model.onShowColor = { [weak self] color in self?.showStudio(on: color) }
        model.onImport = { [weak self] in
            guard let self, let hex = await clipboardColor?(), let color = CreativeColorParser.parse(hex) else { return false }
            self.library.record(color, limit: self.settings.historyLimit)
            self.showStudio(on: color)
            return true
        }
        model.onSettings = settingsAction
        model.onRun = { [weak self] command in
            // From the launcher the result of a pick is looked at: the
            // studio opens on it.
            Task { await command == .pickColor ? self?.pickColor(thenShowStudio: true) : self?.run(command) }
        }
        model.onClose = { [weak self] in self?.close() }
        replace(with: .launcher(model), dropping: dropping)
    }

    /// Opens Creative's settings and leaves; `nil` when the shell gave no way.
    private var settingsAction: (@MainActor () -> Void)? {
        guard let open = handle?.openModuleSettings else { return nil }
        return { [weak self] in
            if self?.content?.holdsUnsavedWork != true { self?.close() }
            open()
        }
    }

    // MARK: Colour

    @discardableResult
    func showStudio(
        on color: CreativeColor? = nil, wasClipped: Bool = false, arrivingOver: CreativeColor? = nil
    ) -> ActionResult {
        guard !isSuspended else { return Self.paused }
        guard !isOperating else { return Self.busy }
        let model = CreativeStudioModel(
            color: color, wasClipped: wasClipped, library: library, settings: settings,
            pasteboard: environment.pasteboard, clipboardColor: handle?.clipboardColor
        )
        model.arrivingOver = arrivingOver
        model.onBack = { [weak self] in self?.showLauncher() }
        model.onSettings = settingsAction
        model.onPick = { [weak self] in Task { await self?.pickColor(thenShowStudio: true) } }
        model.onClose = { [weak self] in self?.close() }
        replace(with: .studio(model))
        return .success()
    }

    func copy(_ color: CreativeColor) -> ActionResult {
        guard !isSuspended else { return Self.paused }
        environment.pasteboard.copyColor(settings.text(of: color))
        confirm(
            color.hexDigits, symbol: "eyedropper",
            value: Bundle.main.localizedString(forKey: "Copied", value: nil, table: nil)
        )
        return .success(message: "Colour copied")
    }

    /// macOS's sampler. It reads the one pixel the user clicks and needs no
    /// permission.
    @discardableResult
    func pickColor(thenShowStudio: Bool = false) async -> ActionResult {
        guard !isSuspended else { return Self.paused }
        guard !isOperating else { return Self.busy }
        let previous = beginOperation()
        let turn = generation
        let sample = await environment.sampler.sample()
        guard turn == generation else { return .cancelled }
        endOperation()
        guard let sample else {
            if let previous { present(previous) }
            return .cancelled
        }
        let before = library.latest ?? CreativeStudioModel.placeholder
        library.record(sample.color, limit: settings.historyLimit)
        if settings.copiesPickedColor {
            environment.pasteboard.copyColor(settings.text(of: sample.color))
        }
        confirm(
            sample.color.hexDigits, symbol: "eyedropper",
            value: settings.copiesPickedColor ? Bundle.main.localizedString(forKey: "Copied", value: nil, table: nil) : nil
        )
        events.publish(CreativeDidFinishEvent(operation: .pickedColor))
        if thenShowStudio {
            discard(previous)
            showStudio(on: sample.color, wasClipped: sample.wasClipped, arrivingOver: before)
        } else if let previous {
            present(previous)
        }
        return .success(message: settings.copiesPickedColor ? "Colour copied" : nil)
    }

    // MARK: Capture

    enum Destination { case preview, text }

    /// Permission, choice, reading, preview. Nothing is read from the screen
    /// before the user has chosen what.
    @discardableResult
    func capture(_ target: CaptureTarget, for destination: Destination = .preview) async -> ActionResult {
        guard !isSuspended else { return Self.paused }
        guard !isOperating else { return Self.busy }
        // Read from the system each time: it can be withdrawn at any moment.
        guard permissions.currentStatus(of: .screenRecording).isGranted else {
            handle?.refreshPermission()
            showPermissionExplanation()
            return .permissionRequired(.screenRecording)
        }
        let previous = beginOperation()
        let turn = generation
        let outcome: Result<CreativeImage, CreativeCaptureError>
        do {
            outcome = .success(try await take(target, turn: turn))
        } catch let error as CreativeCaptureError {
            outcome = .failure(error)
        } catch is CancellationError {
            outcome = .failure(.cancelled)
        } catch {
            outcome = .failure(.system((error as NSError).code))
        }
        guard turn == generation else { return .cancelled }
        endOperation()

        switch outcome {
        case .success(let image):
            if destination == .preview, let previous, previous.wouldLoseWork {
                // Not kept yet: it waits under the new capture (`replace`).
                content = previous
            } else {
                discard(previous)
            }
            events.publish(CreativeDidFinishEvent(operation: .captured))
            switch destination {
            case .preview: showPreview(image)
            case .text: showText(reading: image)
            }
            return .success()
        case .failure(let error):
            if let previous { present(previous) }
            return report(error, target: target, destination: destination)
        }
    }

    private func take(_ target: CaptureTarget, turn: Int) async throws -> CreativeImage {
        let screen = environment.screen
        let displays = screen.displays()
        guard !displays.isEmpty else { throw CreativeCaptureError.targetGone }
        let choice: CaptureSelectionResult
        /// Where the chosen window is, for the shutter.
        var frame: CGRect?
        if target == .display, displays.count == 1 {
            // Nothing to choose.
            choice = .display(displays[0].id)
        } else {
            // Only a choice that starts on the windows waits for their list;
            // an area is drawn at once and the list arrives meanwhile.
            let windows = target == .window ? try await screen.windows() : nil
            try check(turn)
            let model = CaptureSelectionModel(
                target: target, displays: displays, windows: windows, pointer: screen.pointerLocation()
            )
            let listing = windows == nil ? Task { [weak model] in
                if let found = try? await screen.windows(), !Task.isCancelled { model?.supply(windows: found) }
            } : nil
            let answer = await choose(model)
            listing?.cancel()
            guard let chosen = answer else { throw CreativeCaptureError.cancelled }
            try check(turn)
            choice = chosen
            frame = model.window?.frame
        }

        let pointer = settings.capturesPointer
        // The user may have changed what they were choosing.
        let target: CaptureTarget = switch choice {
        case .area: .area
        case .window: .window
        case .display: .display
        }
        let selector = selector ?? environment.makeSelector()
        self.selector = selector
        switch choice {
        case .window(let id):
            let result = try await screen.image(ofWindow: id, showsPointer: pointer)
            try check(turn)
            if let frame { selector.shutter(over: frame) }
            return CreativeImage(cgImage: result.image, scale: result.scale, origin: .capture(target))
        case .display(let id):
            guard let display = displays.first(where: { $0.id == id }) else { throw CreativeCaptureError.targetGone }
            let image = try await read(display.frame, of: [display], target: target, pointer: pointer, turn: turn)
            selector.shutter(over: display.frame)
            return image
        case .area(let area):
            let image = try await read(area, of: displays, target: target, pointer: pointer, turn: turn)
            selector.shutter(over: area)
            return image
        }
    }

    private func read(
        _ area: CGRect, of displays: [CaptureDisplay], target: CaptureTarget, pointer: Bool, turn: Int
    ) async throws -> CreativeImage {
        guard let plan = CaptureGeometry.plan(for: area, on: displays) else { throw CreativeCaptureError.targetGone }
        var parts: [(image: CGImage, destination: CGRect)] = []
        for piece in plan.pieces {
            parts.append((try await environment.screen.image(of: piece, showsPointer: pointer), piece.destination))
            try check(turn)
        }
        if parts.count == 1 { return CreativeImage(cgImage: parts[0].image, scale: plan.scale, origin: .capture(target)) }
        let size = plan.size
        let pieces = parts
        let composed = await Task.detached(priority: .userInitiated) { CreativeImageCodec.compose(pieces, size: size) }.value
        guard let composed else { throw CreativeCaptureError.system(0) }
        return CreativeImage(cgImage: composed, scale: plan.scale, origin: .capture(target))
    }

    private func check(_ turn: Int) throws {
        guard turn == generation else { throw CreativeCaptureError.cancelled }
    }

    /// Shows the selection and waits for the user. Its windows are gone when
    /// this returns.
    private func choose(_ model: CaptureSelectionModel) async -> CaptureSelectionResult? {
        let selector = selector ?? environment.makeSelector()
        self.selector = selector
        selection = model
        selector.onDisplayChange = { [weak model] in model?.cancel() }
        focus.acquire(.creative, owner: .creative) { [weak model] in model?.cancel() }
        let result = await withCheckedContinuation { continuation in
            model.onFinish = { continuation.resume(returning: $0) }
            selector.show(model)
        }
        selector.hide()
        selector.onDisplayChange = nil
        selection = nil
        focus.release(.creative)
        return result
    }

    private func report(
        _ error: CreativeCaptureError, target: CaptureTarget, destination: Destination
    ) -> ActionResult {
        switch error {
        case .cancelled:
            // Said once on the Island; no panel.
            if !isSuspended { confirm("Capture cancelled", isKey: true, symbol: "viewfinder", value: nil) }
            return .cancelled
        case .permissionMissing:
            // It was granted when we looked: withdrawn since, or macOS wants
            // MONO reopened before it takes effect.
            handle?.refreshPermission()
            showPermissionExplanation(wasRevoked: true)
            return .permissionRequired(.screenRecording)
        case .targetGone:
            return showFailure("What you chose is no longer on screen. Nothing was kept.", target, destination)
        case .system(let code):
            environment.log("capture failed: \(code)")
            return showFailure(
                "Nothing was kept. The display may have changed while you were choosing.", target, destination
            )
        }
    }

    private func showFailure(_ key: String, _ target: CaptureTarget, _ destination: Destination) -> ActionResult {
        // What was on screen before (a capture not kept) matters more.
        guard content?.holdsUnsavedWork != true else {
            confirm("The screen could not be captured", isKey: true, symbol: "exclamationmark.triangle", value: nil, tone: .warning)
            return .failed(message: key)
        }
        let model = CreativeFailureModel(message: key)
        model.onRetry = { [weak self] in Task { await self?.capture(target, for: destination) } }
        model.onClose = { [weak self] in self?.close() }
        replace(with: .failure(model))
        return .failed(message: key)
    }

    /// A line on the Island: what was just done, with the lowest priority.
    /// It carries a colour the user picked or a count, never a text or a path.
    private func confirm(
        _ title: String, isKey: Bool = false, symbol: String, value: String?, tone: ActivityTone = .positive
    ) {
        guard settings.showsIslandFeedback else { return }
        activities.submit(ActivityRequest(
            source: .creative, kind: .creative, priority: .low, symbolName: symbol, title: title,
            isTitleVerbatim: !isKey, value: value, tone: tone, duration: .milliseconds(2800),
            coalescingKey: "creative.feedback"
        ))
    }

    private func showPreview(_ image: CreativeImage) {
        let model = CreativePreviewModel(
            image: image, fileName: fileName("Capture"),
            pasteboard: environment.pasteboard, files: environment.files, shelf: handle?.shelf
        )
        model.onRecognise = { [weak self, weak model] image in self?.showText(reading: image, from: model) }
        // Leaving the preview drops the capture, like the bin and Escape.
        model.onBack = { [weak self] in self?.showLauncher(dropping: true) }
        model.onDone = { [weak self] work in
            switch work {
            case .copying: self?.confirm("Capture copied", isKey: true, symbol: "viewfinder", value: nil)
            case .shelving: self?.confirm("Added to Shelf", isKey: true, symbol: "viewfinder", value: nil)
            case .saving: break
            }
        }
        model.onClose = { [weak self] in self?.close() }
        replace(with: .preview(model))
    }

    private func fileName(_ key: String) -> String {
        CreativeImageCodec.fileName(
            for: Date(), prefix: Bundle.main.localizedString(forKey: key, value: nil, table: nil)
        )
    }

    // MARK: Text

    /// The text view: waiting for an image, or reading one at once.
    @discardableResult
    func showText(
        reading image: CreativeImage? = nil, opening url: URL? = nil, from preview: CreativePreviewModel? = nil
    ) -> ActionResult {
        guard !isSuspended else { return Self.paused }
        guard !isOperating else { return Self.busy }
        if image == nil, url == nil, let content, case .text = content {
            present(content)
            return .success()
        }
        let model = CreativeTextModel(
            recognizer: environment.recognizer, settings: settings, pasteboard: environment.pasteboard,
            files: environment.files, fileName: fileName("Text")
        )
        model.onCapture = { [weak self] in Task { await self?.capture(.area, for: .text) } }
        model.onBack = { [weak self] in
            // The capture the text came from, else the launcher.
            if let preview { self?.replace(with: .preview(preview), dropping: true) } else { self?.showLauncher(dropping: true) }
        }
        model.onSettings = settingsAction
        model.onCopied = { [weak self] count in
            let lines = String(format: Bundle.main.localizedString(forKey: "%lld lines", value: nil, table: nil), count)
            self?.confirm("Text copied", isKey: true, symbol: "text.viewfinder", value: lines)
        }
        model.onClose = { [weak self] in self?.close() }
        model.onRecognised = { [weak self] _ in
            self?.events.publish(CreativeDidFinishEvent(operation: .recognisedText))
        }
        replace(with: .text(model), dropping: preview != nil)
        if let image { model.read(image) } else if let url { model.open(url) }
        return .success()
    }

    // MARK: Permission

    func showPermissionExplanation(wasRevoked: Bool = false) {
        guard !isSuspended, !isOperating else { return }
        if case .permission(let model) = content, model.wasRevoked == wasRevoked {
            model.refresh()
            present(.permission(model))
            return
        }
        let model = CreativePermissionModel(
            permissions: permissions, wasRevoked: wasRevoked, openSettings: environment.openPermissionSettings
        )
        model.onClose = { [weak self] in self?.close() }
        model.onChooseImage = { [weak self] in
            self?.showText()
            if case .text(let text) = self?.content { text.openImage() }
        }
        replace(with: .permission(model))
    }

    // MARK: Surfaces

    /// Hides what is up without ending it, takes the keyboard from whoever
    /// had it, and returns what to show again if the user backs out.
    private func beginOperation() -> CreativePanelContent? {
        isOperating = true
        generation += 1
        let previous: CreativePanelContent? = if let content, content.staysWhenInactive { content } else { nil }
        if previous == nil { discard(content) }
        interrupted = previous
        content = nil
        panel?.hide()
        // The palette the command was run from closes before the screen is read.
        focus.acquire(.creative, owner: .creative) {}
        focus.release(.creative)
        handle?.update(isSurfaceVisible: true)
        return previous
    }

    private func endOperation() {
        isOperating = false
        interrupted = nil
        handle?.update(isSurfaceVisible: content != nil)
    }

    /// - Parameter dropping: the user left the old surface for this one.
    ///   Otherwise work not kept yet waits underneath.
    private func replace(with new: CreativePanelContent, dropping: Bool = false) {
        if !dropping, let content, content.wouldLoseWork {
            discard(parked)
            parked = content
        } else {
            discard(content)
        }
        content = nil
        present(new)
    }

    /// Ends the work of a surface that will not be shown again. The image or
    /// the text it held goes with it.
    private func discard(_ old: CreativePanelContent?) {
        switch old {
        case .preview(let model): model.stop()
        case .text(let model): model.stop()
        case .studio, .launcher, .permission, .failure, nil: break
        }
    }

    private func present(_ new: CreativePanelContent) {
        let panel = panel ?? environment.makePanel()
        self.panel = panel
        content = new
        panel.onResignKey = { [weak self] in self?.panelDidResignKey() }
        panel.onBecomeKey = { [weak self] in self?.panelDidBecomeKey() }
        panel.onApplicationChange = { [weak self] in self?.refreshPermissionModel() }
        takeKeyboard()
        panel.show(new)
        handle?.update(isSurfaceVisible: true)
    }

    private func takeKeyboard() {
        focus.acquire(.creative, owner: .creative) { [weak self] in
            guard let self, let content = self.content else { return }
            // A capture or a text not yet kept would be lost by closing: the
            // panel gives the keyboard up and stays on screen.
            if !content.holdsUnsavedWork, self.parked == nil { self.close(releaseFocus: false) }
        }
    }

    private func panelDidResignKey() {
        guard let content else { return }
        if !content.staysWhenInactive {
            close()
        } else if content.holdsUnsavedWork {
            focus.release(.creative)
        }
    }

    private func panelDidBecomeKey() {
        guard content != nil else { return }
        if !focus.holds(.creative) { takeKeyboard() }
        refreshPermissionModel()
    }

    private func refreshPermissionModel() {
        guard case .permission(let model) = content else { return }
        model.refresh()
        handle?.refreshPermission()
    }

    func close(releaseFocus: Bool = true) {
        let wasVisible = content != nil
        discard(content)
        content = nil
        if wasVisible, let waiting = parked {
            parked = nil
            library.forgetUndo()
            present(waiting)
            return
        }
        if wasVisible {
            panel?.hide()
            library.forgetUndo()
            if releaseFocus { focus.release(.creative) }
        }
        if !isOperating { handle?.update(isSurfaceVisible: false) }
    }

    /// Closes everything that is on screen, a selection included.
    func dismissAll() {
        selection?.cancel()
        dropParked()
        close()
    }

    private func dropParked() {
        discard(parked)
        parked = nil
    }

    // MARK: Lifetime

    /// Before sleep: a selection covering the screen ends. A preview or a
    /// text stays: the user has not finished with it.
    func suspend() {
        if let kept = cancelOperation() { present(kept) }
        if case .launcher = content { close() }
        isSuspended = true
    }

    func resume() { isSuspended = false }

    /// Returns what the operation had put aside, for the caller to show again
    /// or to drop.
    private func cancelOperation() -> CreativePanelContent? {
        guard isOperating else { return nil }
        let kept = interrupted
        // The late answer of the sampler or of ScreenCaptureKit is dropped.
        generation += 1
        selection?.cancel()
        endOperation()
        return kept
    }

    /// Stops for good. Idempotent.
    func halt() {
        discard(cancelOperation())
        dropParked()
        close()
        library.forgetUndo()
        panel?.onResignKey = nil
        panel?.onBecomeKey = nil
        panel?.onApplicationChange = nil
        panel = nil
        selector?.cancelShutter()
        selector = nil
        isSuspended = true
    }

    /// True when nothing of the service is on screen or running.
    var isQuiescent: Bool {
        content == nil && parked == nil && panel == nil && selector == nil && selection == nil && !isOperating && !focus.holds(.creative)
    }
}

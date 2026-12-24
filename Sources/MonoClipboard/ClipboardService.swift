// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCore
import MonoDesignSystem

/// Everything the module takes from the outside world. The shipping values
/// are in `live()`; tests replace each of them.
@MainActor
public struct ClipboardEnvironment {
    public var pasteboard: any PasteboardAccessing
    public var scheduler: any ClipboardScheduling
    public var cadence: ClipboardCadence
    public var frontmostApp: @MainActor () -> ClipboardSourceApp?
    public var secondsSinceUserInput: @MainActor () -> TimeInterval
    public var now: @MainActor () -> Date
    /// Builds the history panel for a model. Tests return a recorder.
    public var makePanel: @MainActor (ClipboardPanelModel) -> any ClipboardPanelPresenting
    /// Asks the user before the `clipboard.clear` action erases the history.
    public var confirmClear: @MainActor () -> Bool

    public init(
        pasteboard: any PasteboardAccessing,
        scheduler: any ClipboardScheduling,
        cadence: ClipboardCadence = ClipboardCadence(),
        frontmostApp: @escaping @MainActor () -> ClipboardSourceApp?,
        secondsSinceUserInput: @escaping @MainActor () -> TimeInterval,
        now: @escaping @MainActor () -> Date = { Date() },
        makePanel: @escaping @MainActor (ClipboardPanelModel) -> any ClipboardPanelPresenting,
        confirmClear: @escaping @MainActor () -> Bool
    ) {
        self.pasteboard = pasteboard
        self.scheduler = scheduler
        self.cadence = cadence
        self.frontmostApp = frontmostApp
        self.secondsSinceUserInput = secondsSinceUserInput
        self.now = now
        self.makePanel = makePanel
        self.confirmClear = confirmClear
    }

    public static func live(
        motion: @escaping @MainActor () -> MonoMotionPreference = { .system },
        transparency: @escaping @MainActor () -> MonoTransparencyPreference = { .system }
    ) -> ClipboardEnvironment {
        ClipboardEnvironment(
            pasteboard: SystemPasteboard(),
            scheduler: DispatchClipboardScheduler(),
            frontmostApp: { ClipboardSystemProbe.frontmostApp() },
            secondsSinceUserInput: { ClipboardSystemProbe.secondsSinceUserInput() },
            makePanel: { ClipboardPanelController(model: $0, motion: motion, transparency: transparency) },
            confirmClear: { ClipboardClearConfirmation.run() }
        )
    }
}

/// The running module: reads the pasteboard when the monitor says it
/// changed, applies the privacy rules, stores what passes and tells the rest
/// of MONO. Exists only between the module's `start` and `stop`.
@MainActor
final class ClipboardService: ClipboardHistoryProviding {
    private let settings: ClipboardSettings
    private let store: ClipboardStore
    private let environment: ClipboardEnvironment
    private let events: ModuleEventBus
    private let activities: ActivityArbiter
    private let focus: KeyboardFocusArbiter
    private weak var handle: ClipboardHandle?
    let monitor: ClipboardMonitor

    /// Serialises every store operation in arrival order.
    private var tail: Task<Void, Never>?
    private var resumeTimer: (any ClipboardScheduledTimer)?
    private var settingsObservation: ObservationToken?
    private var isSuspended = false
    private var isStopped = false
    /// The pasteboard content present when capture (re)starts is not captured.
    private var adoptsContentOnNextStart = true
    private var lastRetention: ClipboardRetentionPolicy?

    private var panelModel: ClipboardPanelModel?
    private var panel: (any ClipboardPanelPresenting)?

    private(set) var skipCounts: [ClipboardSkipReason: Int] = [:]
    private(set) var capturedCount = 0
    static let recentCacheSize = 10

    init(
        settings: ClipboardSettings,
        store: ClipboardStore,
        environment: ClipboardEnvironment,
        events: ModuleEventBus,
        activities: ActivityArbiter,
        focus: KeyboardFocusArbiter = KeyboardFocusArbiter(),
        handle: ClipboardHandle
    ) {
        self.settings = settings
        self.store = store
        self.environment = environment
        self.events = events
        self.activities = activities
        self.focus = focus
        self.handle = handle
        monitor = ClipboardMonitor(
            pasteboard: environment.pasteboard,
            scheduler: environment.scheduler,
            cadence: environment.cadence,
            secondsSinceUserInput: environment.secondsSinceUserInput
        )
    }

    // MARK: Lifecycle

    func start() async {
        monitor.onChange = { [weak self] in self?.pasteboardDidChange() }
        // The store tells, from its own executor, each time writes start or
        // stop failing. Nothing is announced or logged here; the state is
        // shown (handle, panel), because a module that says "running" while
        // every copy is lost is lying.
        await store.setHealthObserver { [weak self] health in
            Task { @MainActor in self?.storageHealthDidChange(health) }
        }
        lastRetention = settings.retentionPolicy
        _ = try? await store.prune(settings.retentionPolicy, now: environment.now())
        await refreshSummary()
        guard !isStopped else { return }
        applyCaptureState()

        // Settings changed from MONO Control take effect without a restart.
        settingsObservation = observeContinuously({ [settings] in
            _ = settings.isPaused
            _ = settings.pauseResumeDate
            _ = settings.showsPreviewOnIsland
            _ = settings.retentionPolicy
        }, onChange: { [weak self] in
            self?.settingsDidChange()
        })
    }

    /// Stops every timer and closes the panel. Synchronous, idempotent.
    func halt() {
        isStopped = true
        monitor.stop()
        monitor.onChange = nil
        resumeTimer?.cancel()
        resumeTimer = nil
        settingsObservation?.cancel()
        settingsObservation = nil
        panel?.hide()
        focus.release(.clipboard)
        panel = nil
        panelModel?.onDidDismiss = nil
        panelModel = nil
    }

    func stop() async {
        halt()
        await store.setHealthObserver(nil)
        await drain()
        await store.close()
    }

    private func storageHealthDidChange(_ health: ClipboardStoreHealth) {
        guard !isStopped else { return }
        handle?.update(storageHealth: health)
        panelModel?.storageHealth = health
    }

    /// Tries the write lock again and publishes what the store found.
    func recheckStorageHealth() async {
        guard !isStopped else { return }
        let health = await store.recheckHealth()
        storageHealthDidChange(health)
    }

    func suspend() {
        isSuspended = true
        applyCaptureState()
    }

    func resume() {
        isSuspended = false
        applyCaptureState()
        enqueue { [weak self] in
            guard let self, !self.isStopped else { return }
            if await self.pruneNow() { await self.refreshSummary() }
        }
    }

    /// True while a timer of the module is alive.
    var hasLiveTimer: Bool { monitor.isRunning || resumeTimer != nil }

    // MARK: Pause

    func setPaused(_ paused: Bool, for duration: TimeInterval? = nil) {
        settings.pauseResumeDate = paused ? duration.map { environment.now().addingTimeInterval($0) } : nil
        settings.isPaused = paused
        applyCaptureState()
    }

    func togglePause() {
        if settings.isPaused {
            setPaused(false)
        } else {
            let minutes = settings.autoResumeMinutes
            setPaused(true, for: minutes > 0 ? TimeInterval(minutes) * 60 : nil)
        }
    }

    private func settingsDidChange() {
        guard !isStopped else { return }
        applyCaptureState()
        let retention = settings.retentionPolicy
        let retentionChanged = retention != lastRetention
        lastRetention = retention
        enqueue { [weak self] in
            guard let self, !self.isStopped else { return }
            if retentionChanged { _ = await self.pruneNow() }
            await self.refreshSummary()
        }
    }

    /// One place decides whether the monitor runs: not stopped, not
    /// suspended, not paused. Also keeps the auto-resume timer in step.
    private func applyCaptureState() {
        resumeTimer?.cancel()
        resumeTimer = nil

        if settings.isPaused, let date = settings.pauseResumeDate, date <= environment.now() {
            settings.pauseResumeDate = nil
            settings.isPaused = false
        }
        let shouldRun = !isStopped && !isSuspended && !settings.isPaused
        if shouldRun {
            if !monitor.isRunning {
                monitor.start(adoptCurrentContent: adoptsContentOnNextStart)
                adoptsContentOnNextStart = false
            }
        } else {
            monitor.stop()
            // What is copied during a pause stays out of the history for good.
            if settings.isPaused { adoptsContentOnNextStart = true }
        }
        if !isStopped, !isSuspended, settings.isPaused, let date = settings.pauseResumeDate {
            let delay = max(0.1, date.timeIntervalSince(environment.now()))
            resumeTimer = environment.scheduler.schedule(every: delay, leeway: 1, repeats: false) { [weak self] in
                self?.setPaused(false)
            }
        }
        handle?.update(isPaused: settings.isPaused, pausedUntil: settings.pauseResumeDate)
        handle?.update(availability: availability)
        panelModel?.isPaused = settings.isPaused
        panelModel?.availability = availability
    }

    private var availability: ClipboardCaptureAvailability {
        switch environment.pasteboard.access {
        case .allowed: .available
        case .asksEveryTime: .asksEveryTime
        case .denied: .deniedBySystem
        }
    }

    // MARK: Capture

    private func pasteboardDidChange(attempt: Int = 0) {
        guard !isStopped, !settings.isPaused else { return }
        let policy = settings.capturePolicy
        let countBefore = environment.pasteboard.changeCount
        let result = PasteboardReader.read(
            environment.pasteboard, policy: policy, frontmostApp: environment.frontmostApp()
        )
        let countAfter = environment.pasteboard.changeCount
        if countAfter != countBefore {
            // The pasteboard was replaced while it was being read. The type
            // names (and so the privacy markers) may belong to one copy and
            // the content to the next: what was read is dropped, unseen, and
            // the new content is examined from the start.
            monitor.adopt(changeCount: countAfter)
            if attempt < 2 {
                pasteboardDidChange(attempt: attempt + 1)
            } else {
                noteSkip(.empty)
            }
            return
        }
        handle?.update(availability: availability)
        panelModel?.availability = availability
        switch result {
        case .skipped(let reason):
            noteSkip(reason)
        case .content(let content, let source):
            enqueue { [weak self] in await self?.storeCaptured(content, source: source, policy: policy) }
        }
    }

    private func noteSkip(_ reason: ClipboardSkipReason) {
        skipCounts[reason, default: 0] += 1
        // The reason only. Never the content, never its size.
        ClipboardLog.logger.debug("copy skipped: \(reason.rawValue, privacy: .public)")
    }

    private func storeCaptured(_ content: ClipboardContent, source: ClipboardSourceApp?, policy: ClipboardCapturePolicy) async {
        guard !isStopped else { return }
        let result: ClipboardInsertResult
        do {
            result = try await store.insert(
                content, source: source, at: environment.now(), maxImageBytes: policy.maxImageBytes
            )
        } catch ClipboardStoreError.imageTooLarge {
            noteSkip(.tooLarge)
            return
        } catch ClipboardStoreError.unreadableImage, ClipboardStoreError.emptyContent {
            noteSkip(.empty)
            return
        } catch {
            ClipboardLog.logger.error("capture could not be stored: \(String(describing: type(of: error)), privacy: .public)")
            return
        }
        capturedCount += 1
        _ = await pruneNow()
        await refreshSummary()
        guard !isStopped else { return }

        ClipboardLog.logger.debug("captured \(result.kind.rawValue, privacy: .public), new: \(result.isNew)")
        events.publish(ClipboardDidCaptureEvent(itemID: result.id, kind: result.kind))
        if content.kind == .color, let hex = content.detail {
            events.publish(ClipboardDidDetectColorEvent(hex: hex))
        }
        if settings.showsIslandFeedback {
            // A symbol and one fixed word. The activity never carries content.
            activities.submit(ActivityRequest(
                source: .clipboard,
                kind: .clipboard,
                priority: .low,
                symbolName: result.kind.symbolName,
                title: "Copied",
                coalescingKey: "clipboard.copy"
            ))
        }
        panelModel?.reload(keepingSelection: true)
    }

    private func pruneNow() async -> Bool {
        ((try? await store.prune(settings.retentionPolicy, now: environment.now())) ?? 0) > 0
    }

    // MARK: Serial queue

    private func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        let previous = tail
        tail = Task { @MainActor in
            await previous?.value
            await operation()
        }
    }

    private func perform<T: Sendable>(_ operation: @escaping @MainActor () async -> T) async -> T {
        let previous = tail
        let task = Task { @MainActor in
            await previous?.value
            return await operation()
        }
        tail = Task { @MainActor in _ = await task.value }
        return await task.value
    }

    /// Returns once every capture and command accepted so far has finished.
    func drain() async {
        while let current = tail {
            await current.value
            if tail == current { tail = nil }
        }
    }

    // MARK: History

    func page(_ query: ClipboardQuery, after cursor: ClipboardCursor?, limit: Int) async -> [ClipboardItem] {
        (try? await store.page(query, after: cursor, limit: limit)) ?? []
    }

    func recentItems(limit: Int) async -> [ClipboardItem] {
        await page(ClipboardQuery(), after: nil, limit: limit)
    }

    func copy(_ id: Int64) async -> Bool {
        await perform { [weak self] in
            guard let self, !self.isStopped, let content = try? await self.store.content(id) else { return false }
            // Write and adopt in one synchronous step: no tick can see the
            // new change count before the monitor knows it is ours.
            let changeCount = self.environment.pasteboard.write(content)
            self.monitor.adopt(changeCount: changeCount)
            try? await self.store.markUsed(id, at: self.environment.now())
            await self.refreshSummary()
            self.panelModel?.reload(keepingSelection: true)
            return true
        }
    }

    var filePort: ClipboardFilePort? {
        guard let port = handle?.filePort, port.isAvailable() else { return nil }
        return port
    }

    /// Hands the paths of one item over. Nothing touches the pasteboard.
    func sendFiles(_ id: Int64) async {
        guard let port = filePort, !isStopped, let content = try? await store.content(id),
              case .files(let paths) = content.body
        else { return }
        await port.send(paths.map { URL(fileURLWithPath: $0) })
    }

    func setFavourite(_ id: Int64, _ isFavourite: Bool) async {
        await perform { [weak self] in
            guard let self else { return }
            try? await self.store.setFavourite(id, isFavourite)
            await self.refreshSummary()
        }
    }

    func delete(_ id: Int64) async {
        await perform { [weak self] in
            guard let self else { return }
            try? await self.store.delete(id)
            await self.refreshSummary()
        }
    }

    /// Erases the history. Returns `false` when the store refused.
    @discardableResult
    func clear() async -> Bool {
        await perform { [weak self] in
            guard let self else { return false }
            var erased = true
            do {
                try await self.store.clear()
            } catch {
                erased = false
                ClipboardLog.logger.error("history could not be cleared")
            }
            await self.refreshSummary()
            // Decoded thumbnails of erased images must not outlive them.
            self.panelModel?.thumbnails.removeAll()
            self.panelModel?.reload()
            return erased
        }
    }

    func thumbnailData(for item: ClipboardItem) async -> Data? {
        guard let name = item.blobName else { return nil }
        return await store.thumbnailData(forBlob: name)
    }

    private func refreshSummary() async {
        let recent = (try? await store.page(ClipboardQuery(), after: nil, limit: Self.recentCacheSize)) ?? []
        let count = (try? await store.count()) ?? 0
        guard !isStopped else { return }
        handle?.update(itemCount: count, recent: recent, showsPreview: settings.showsPreviewOnIsland)
    }

    // MARK: Panel

    var isPanelVisible: Bool { panel?.isVisible ?? false }

    /// Shows the history. The panel takes the keyboard (it has a search
    /// field), so it becomes the one keyboard holder among MONO's surfaces:
    /// whoever held it (the Island's Escape, a palette) yields first, and the
    /// panel closes in turn when another surface takes over.
    func showPanel() {
        guard !isStopped else { return }
        let model: ClipboardPanelModel
        if let panelModel {
            model = panelModel
        } else {
            model = ClipboardPanelModel(provider: self)
            model.onClose = { [weak self] in self?.hidePanel() }
            model.onSetPaused = { [weak self] in self?.setPaused($0) }
            // The window can also close by itself (a click elsewhere).
            model.onDidDismiss = { [weak self] in self?.focus.release(.clipboard) }
            panelModel = model
        }
        if panel == nil { panel = environment.makePanel(model) }
        model.isPaused = settings.isPaused
        model.availability = availability
        model.storageHealth = handle?.storageHealth ?? .healthy
        model.prepareForPresentation(now: environment.now())
        // Before the window appears: the previous holder has closed, or given
        // Escape back, by the time this panel is key.
        focus.acquire(.clipboard, owner: .clipboard) { [weak self] in self?.panel?.hide() }
        panel?.show()
        // Opening the history is a good moment to enforce "maximum age",
        // and to find out whether a storage that was failing has been repaired.
        enqueue { [weak self] in
            guard let self, !self.isStopped else { return }
            if self.handle?.storageHealth != .healthy { await self.recheckStorageHealth() }
            if await self.pruneNow() {
                await self.refreshSummary()
                self.panelModel?.reload(keepingSelection: true)
            }
        }
    }

    func hidePanel() {
        panel?.hide()
        focus.release(.clipboard)
    }

    func togglePanel() {
        if isPanelVisible { hidePanel() } else { showPanel() }
    }

    // MARK: Actions

    /// Whether capture is running: not paused, not suspended, not stopped.
    var isCapturing: Bool { !isStopped && !settings.isPaused }
    var isPaused: Bool { settings.isPaused }

    /// The `clipboard.clear` action: asks first, and says what happened.
    func confirmAndClear() async -> ActionResult {
        guard !isStopped else { return .unavailable(reason: "Clipboard is not running") }
        guard environment.confirmClear() else { return .cancelled }
        return await clear()
            ? .success(message: "Clipboard history cleared")
            : .failed(message: "The clipboard history could not be cleared")
    }
}

/// The confirmation shown before the `clipboard.clear` action erases the history.
@MainActor
enum ClipboardClearConfirmation {
    /// What `runModal()` returns when the user chose to erase.
    static let confirmResponse = NSApplication.ModalResponse.alertSecondButtonReturn

    static func makeAlert() -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Clear clipboard history?")
        alert.informativeText = String(localized: "Every item, favourites included, is removed from MONO's history and from its files. This cannot be undone. Backups and snapshots made earlier are not MONO's to change.")
        // Cancel comes first and "Clear History" answers to no key, so
        // neither Return nor Escape can erase. The action is reachable from
        // `mono://action/clipboard.clear`, which any web page can open while
        // the user is typing.
        alert.addButton(withTitle: String(localized: "Cancel"))
        let clear = alert.addButton(withTitle: String(localized: "Clear History"))
        clear.hasDestructiveAction = true
        clear.keyEquivalent = ""
        return alert
    }

    /// The alert needs MONO in front. MONO is a menu bar app: once the alert
    /// is gone it would stay the active application with no window, and the
    /// keyboard would go nowhere until the user clicked. So the application
    /// that was in front is brought back afterwards.
    static func run() -> Bool {
        let alert = makeAlert()
        let previous = previousApplicationToRestore(
            frontmost: NSWorkspace.shared.frontmostApplication, current: .current
        )
        NSApp.activate(ignoringOtherApps: true)
        let confirmed = alert.runModal() == confirmResponse
        if let previous {
            NSApp.yieldActivation(to: previous)
            previous.activate()
        }
        return confirmed
    }

    /// The application to give the keyboard back to, or `nil` when MONO was
    /// already in front (the user is in MONO Control: stay there).
    static func previousApplicationToRestore(
        frontmost: NSRunningApplication?, current: NSRunningApplication
    ) -> NSRunningApplication? {
        guard let frontmost, frontmost != current, !frontmost.isTerminated else { return nil }
        return frontmost
    }
}

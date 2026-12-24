// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Observation

/// The app shell's window onto Clipboard: observable status plus commands.
/// It outlives the module instance, which only exists while Clipboard runs.
///
/// Everything here is cheap to read from the main actor. Nothing exposes
/// content unless the caller asks for items, and `latest.preview` is `nil`
/// unless the user allowed previews outside the history panel.
@MainActor
@Observable
public final class ClipboardHandle {
    /// Folder that holds the database and the images.
    @ObservationIgnored public let storageDirectory: URL
    @ObservationIgnored private let settings: ClipboardSettings
    @ObservationIgnored private weak var service: ClipboardService?

    public private(set) var isRunning = false
    public private(set) var isPaused: Bool
    /// End of a timed pause, `nil` otherwise.
    public private(set) var pausedUntil: Date?
    public private(set) var availability: ClipboardCaptureAvailability = .available
    /// Whether the history can be written to, as the store found out at its
    /// last write. Anything but `.healthy` while the module runs means that
    /// copies are not being kept (disk full, folder turned read-only,
    /// damaged file): the module is running and must say so (QA3-06).
    public private(set) var storageHealth = ClipboardStoreHealth.healthy
    public private(set) var itemCount = 0
    /// Kind and time of the latest item; a text excerpt only if the user
    /// enabled "show latest item preview on the Island".
    public private(set) var latest: ClipboardLatestSummary?
    /// The most recent items (up to ten), kept current while the module runs.
    /// They carry previews: apply `ClipboardSettings.showsPreviewOnIsland`
    /// before showing them anywhere but the history panel.
    public private(set) var recent: [ClipboardItem] = []
    /// Increases whenever the history changes. Observe it to refresh a view.
    public private(set) var revision = 0

    public init(storageDirectory: URL, settings: ClipboardSettings) {
        self.storageDirectory = storageDirectory
        self.settings = settings
        isPaused = settings.isPaused
        pausedUntil = settings.pauseResumeDate
    }

    /// Set by the app shell: where a copied file can be sent from the history,
    /// on the user's own choice in the item's menu. Clipboard does not know
    /// what stands behind it.
    @ObservationIgnored public var filePort: ClipboardFilePort?

    // MARK: Commands

    /// Up to `limit` items, most recently used first. Served from memory when
    /// `limit` is ten or less.
    public func recentItems(limit: Int) async -> [ClipboardItem] {
        guard let service, limit > 0 else { return [] }
        if limit <= recent.count || recent.count < ClipboardService.recentCacheSize {
            return Array(recent.prefix(limit))
        }
        return await service.recentItems(limit: limit)
    }

    /// Puts the item back on the system pasteboard. The user pastes with ⌘V.
    @discardableResult
    public func copy(_ item: ClipboardItem) async -> Bool {
        await service?.copy(item.id) ?? false
    }

    public func setFavourite(_ item: ClipboardItem, _ isFavourite: Bool) async {
        await service?.setFavourite(item.id, isFavourite)
    }

    public func delete(_ item: ClipboardItem) async {
        await service?.delete(item.id)
    }

    /// Erases the whole history, favourites included. Works when the module
    /// is off too: the folder is then removed from disk directly.
    public func clear() async {
        if let service {
            await service.clear()
        } else {
            let directory = storageDirectory
            await Task.detached { try? ClipboardStore.eraseDirectory(directory) }.value
            itemCount = 0
            recent = []
            latest = nil
            revision += 1
        }
    }

    public func togglePanel() { service?.togglePanel() }
    public func showPanel() { service?.showPanel() }
    public func hidePanel() { service?.hidePanel() }
    public var isPanelVisible: Bool { service?.isPanelVisible ?? false }

    /// Pauses or resumes capture at once. `duration` ends the pause by itself.
    public func setPaused(_ paused: Bool, for duration: TimeInterval? = nil) {
        if let service {
            service.setPaused(paused, for: duration)
        } else {
            settings.pauseResumeDate = paused ? duration.map { Date().addingTimeInterval($0) } : nil
            settings.isPaused = paused
            isPaused = paused
            pausedUntil = settings.pauseResumeDate
        }
    }

    public func togglePause() {
        if let service { service.togglePause() } else { setPaused(!settings.isPaused) }
    }

    /// Bytes the history uses on disk right now.
    public func storageByteCount() async -> Int64 {
        let directory = storageDirectory
        return await Task.detached { ClipboardStore.diskUsage(of: directory) }.value
    }

    /// Tries the storage again, now: the way back after the user freed
    /// space or repaired the folder, without waiting for the next copy.
    /// Does nothing while the module is off.
    public func recheckStorage() async {
        await service?.recheckStorageHealth()
    }

    // MARK: Module side

    func attach(_ service: ClipboardService) {
        self.service = service
        isRunning = true
    }

    func update(storageHealth: ClipboardStoreHealth) {
        if self.storageHealth != storageHealth { self.storageHealth = storageHealth }
    }

    func detach() {
        service = nil
        isRunning = false
        // A stopped module claims nothing about its storage; the next start
        // opens the store again and fails honestly if it cannot.
        storageHealth = .healthy
        recent = []
        latest = nil
        isPaused = settings.isPaused
        pausedUntil = settings.pauseResumeDate
    }

    func update(isPaused: Bool, pausedUntil: Date?) {
        if self.isPaused != isPaused { self.isPaused = isPaused }
        if self.pausedUntil != pausedUntil { self.pausedUntil = pausedUntil }
    }

    func update(availability: ClipboardCaptureAvailability) {
        if self.availability != availability { self.availability = availability }
    }

    func update(itemCount: Int, recent: [ClipboardItem], showsPreview: Bool) {
        self.itemCount = itemCount
        self.recent = recent
        latest = recent.first.map { item in
            let excerpt = item.kind == .image || !showsPreview ? nil : String(item.preview.prefix(80))
            return ClipboardLatestSummary(itemID: item.id, kind: item.kind, date: item.usedAt, preview: excerpt)
        }
        revision += 1
    }
}

public extension ShortcutID {
    static let showClipboardHistory = ShortcutID("clipboard.showHistory")
}

/// Clipboard as a MONO module. Starting it opens the history and starts the
/// pasteboard monitor; stopping it releases both. Nothing runs while it is off.
@MainActor
public final class ClipboardModule: MonoModule {
    public enum ActionID {
        public static let showHistory = "clipboard.showHistory"
        public static let togglePause = "clipboard.togglePause"
        public static let pause = "clipboard.pause"
        public static let resume = "clipboard.resume"
        public static let clear = "clipboard.clear"

        static let all = [showHistory, togglePause, pause, resume, clear]
    }

    /// ⌃⌥V. Key code 9 is `kVK_ANSI_V`.
    public static let showHistoryShortcut = ShortcutDefinition(
        id: .showClipboardHistory,
        title: "Show Clipboard History",
        owner: .clipboard,
        defaultCombo: KeyCombo(keyCode: 9, modifiers: [.control, .option])
    )

    private let settings: ClipboardSettings
    private let handle: ClipboardHandle
    private let makeEnvironment: @MainActor () -> ClipboardEnvironment
    /// The running service. Internal so tests can wait for its queue.
    private(set) var service: ClipboardService?
    // Kept until `stop()` so the module removes what it registered itself,
    // whether or not the manager does it as well.
    private var shortcuts: (any ShortcutRegistering)?
    private var actions: ModuleActionRegistry?

    public init(
        settings: ClipboardSettings,
        handle: ClipboardHandle,
        environment: @escaping @MainActor () -> ClipboardEnvironment = { .live() }
    ) {
        self.settings = settings
        self.handle = handle
        makeEnvironment = environment
    }

    public func start(context: ModuleContext) async throws {
        // Throws when the folder or the database cannot be opened: the manager
        // then reports the module as failed and nothing is left running.
        let store = try await ClipboardStore(directory: handle.storageDirectory)
        let service = ClipboardService(
            settings: settings,
            store: store,
            environment: makeEnvironment(),
            events: context.events,
            activities: context.activities,
            focus: context.focus,
            handle: handle
        )
        self.service = service
        shortcuts = context.shortcuts
        actions = context.actions
        handle.attach(service)
        // Belt and braces: even if `stop()` were skipped, the scope stops the
        // timers when the manager cancels it.
        context.scope.onStop { [weak service, weak handle] in
            service?.halt()
            handle?.detach()
        }
        await service.start()

        context.shortcuts.register(Self.showHistoryShortcut) { [weak service] in
            service?.togglePanel()
        }
        registerActions(in: context.actions, service: service)
    }

    /// Clipboard's actions, with what a caller needs to know before running
    /// one: `affectsPrivacy` for anything that can start capture again (never
    /// obeyed from a `mono://` URL), `isDestructive` for the erase.
    private func registerActions(in actions: ModuleActionRegistry, service: ClipboardService) {
        let handle = handle
        let stopped = ActionResult.unavailable(reason: "Clipboard is not running")

        actions.register(
            ModuleAction(
                id: ActionID.showHistory, title: "Show Clipboard History",
                subtitle: "Search what you copied and copy it again",
                symbolName: "doc.on.clipboard", owner: .clipboard, category: .clipboard,
                keywords: ["paste", "copy", "history", "pasteboard", "search"], takesKeyboard: true
            ),
            availability: nil,
            handler: { [weak service] in
                guard let service else { return stopped }
                service.showPanel()
                return service.isPanelVisible ? .success() : .failed(message: "The clipboard history could not be shown")
            }
        )
        actions.register(
            ModuleAction(
                id: ActionID.togglePause, title: "Pause or Resume Clipboard Capture",
                subtitle: "Stop recording what you copy, or start again",
                symbolName: "pause.circle", owner: .clipboard, category: .clipboard,
                keywords: ["pause", "resume", "stop", "record", "private"],
                // One direction of it starts recording again.
                affectsPrivacy: true
            ),
            availability: nil,
            handler: { [weak service] in
                guard let service else { return stopped }
                service.togglePause()
                return .success(message: service.isPaused ? "Clipboard capture paused" : "Clipboard capture resumed")
            }
        )
        actions.register(
            ModuleAction(
                id: ActionID.pause, title: "Pause Clipboard Capture",
                subtitle: "What you copy while paused is never recorded",
                symbolName: "pause.circle", owner: .clipboard, category: .clipboard,
                keywords: ["stop", "record", "private", "incognito"]
            ),
            availability: { [weak service] in
                service?.isPaused == true ? .unavailable(reason: "Clipboard capture is already paused") : .available
            },
            handler: { [weak service] in
                guard let service else { return stopped }
                // The same pause as the toggle: it ends by itself when the
                // user chose an automatic resume.
                if !service.isPaused { service.togglePause() }
                return .success(message: "Clipboard capture paused")
            }
        )
        actions.register(
            ModuleAction(
                id: ActionID.resume, title: "Resume Clipboard Capture",
                subtitle: "Start recording what you copy again",
                symbolName: "play.circle", owner: .clipboard, category: .clipboard,
                keywords: ["start", "record", "unpause"],
                affectsPrivacy: true
            ),
            availability: { [weak service] in
                service?.isPaused == false ? .unavailable(reason: "Clipboard capture is not paused") : .available
            },
            handler: { [weak service] in
                guard let service else { return stopped }
                service.setPaused(false)
                return .success(message: "Clipboard capture resumed")
            }
        )
        actions.register(
            ModuleAction(
                id: ActionID.clear, title: "Clear Clipboard History…",
                subtitle: "Delete every item, favourites included",
                symbolName: "trash", owner: .clipboard, category: .clipboard,
                keywords: ["erase", "delete", "remove", "wipe", "empty"],
                isDestructive: true, confirmsItself: true
            ),
            availability: { [weak handle] in
                handle?.itemCount == 0 ? .unavailable(reason: "The clipboard history is empty") : .available
            },
            // Asks for confirmation itself, whoever the caller is, and
            // answers `.cancelled` when the user declines.
            handler: { [weak service] in
                guard let service else { return stopped }
                return await service.confirmAndClear()
            }
        )
    }

    public func stop() async {
        shortcuts?.unregister(.showClipboardHistory)
        for id in ActionID.all { actions?.unregister(id) }
        shortcuts = nil
        actions = nil
        handle.detach()
        await service?.stop()
        service = nil
    }

    public func suspend() async {
        service?.suspend()
    }

    public func resume() async {
        service?.resume()
    }
}

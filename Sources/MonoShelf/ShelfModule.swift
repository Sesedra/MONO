// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCore
import MonoDesignSystem
import Observation

/// The app shell's window onto the Shelf: observable content plus commands.
/// It outlives the module instance, which exists only while the Shelf runs.
@MainActor
@Observable
public final class ShelfHandle {
    @ObservationIgnored public let settings: ShelfSettings
    /// The list, and the content MONO wrote. Never an original.
    @ObservationIgnored public let storageDirectory: URL
    private var service: ShelfService?

    /// Set by the app shell. Opens MONO Control at the Shelf.
    @ObservationIgnored public var openSettings: (@MainActor () -> Void)?
    /// Set by the app shell when something can read the text of an image
    /// (Creative). The Shelf offers "Read Text" on one image only then.
    public var recogniseText: (@MainActor (URL) -> Void)?

    public init(storageDirectory: URL, settings: ShelfSettings) {
        self.storageDirectory = storageDirectory
        self.settings = settings
    }

    public var isRunning: Bool { service != nil }
    /// Newest first, unless the user changed the order.
    public var items: [ShelfItem] { service?.items ?? [] }
    public var itemCount: Int { service?.items.count ?? 0 }
    /// Items whose content MONO wrote itself.
    public var ownedCount: Int { service?.ownedCount ?? 0 }
    public var isPanelVisible: Bool { service?.isPanelVisible ?? false }
    /// Files other applications promised and are still writing.
    public var pendingDeliveries: Int { service?.pendingDeliveries ?? 0 }
    /// The list cannot be written: items will not be there next time.
    public var saveFailed: Bool { service?.saveFailed ?? false }

    public func status(of id: ShelfItem.ID) -> ShelfItemStatus { service?.resolution(of: id).status ?? .unknown }

    // MARK: Placing: the way in for every other part of MONO

    /// Places references to files and folders. The files stay where they
    /// are. Says what was accepted and what was refused, and why.
    @discardableResult
    public func add(urls: [URL]) async -> ShelfAddReport {
        guard let service else { return Self.off(urls.map(\.lastPathComponent)) }
        return await service.add(urls: urls)
    }

    /// Places content that has no file (a capture): MONO writes it in its
    /// own folder, within the limits of the settings.
    @discardableResult
    public func add(content: ShelfContent) async -> ShelfAddReport {
        guard let service else { return Self.off([content.suggestedName ?? ""]) }
        return await service.add(content: content)
    }

    /// Answers the drags over a place of MONO other than the Shelf itself
    /// (the Island). Refuses while the Shelf is off or, for the Island, when
    /// the user turned that off.
    public func makeIslandDropReceiver() -> ShelfDropReceiver {
        ShelfDropReceiver(
            capacity: { [weak self] in
                guard let self, let service = self.service, self.settings.acceptsIslandDrops else { return nil }
                let limit = self.settings.limits.maxItems
                return (max(0, limit - service.items.count), limit)
            },
            accept: { [weak self] payload in
                self?.service?.accept(payload) ?? Task { Self.off([""]) }
            }
        )
    }

    private static func off(_ names: [String]) -> ShelfAddReport {
        var report = ShelfAddReport()
        for name in names { report.refuse(name, .shelfIsOff) }
        return report
    }

    // MARK: Commands

    public func togglePanel() { service?.togglePanel() }
    public func showPanel() { service?.showPanel() }
    public func hidePanel() { service?.closePanel() }

    /// Takes every item off the Shelf. No original is touched.
    public func clear() { service?.clear() }
    @discardableResult
    public func undoRemoval() -> Bool { service?.undoRemoval() ?? false }
    /// Removes and deletes, now, the content MONO wrote for the Shelf.
    public func removeOwnedContent() { service?.removeOwned() }
    /// Looks again at what became of the files.
    public func refresh() { service?.refresh() }

    /// Bytes in the Shelf's own folder.
    public func storageByteCount() async -> Int64 {
        let folder = ShelfFolder(root: storageDirectory)
        return await ShelfWork.run { folder.byteCount() }
    }

    // MARK: Module side

    func attach(_ service: ShelfService) { self.service = service }
    func detach() { service = nil }
}

public extension ShortcutID {
    static let toggleShelf = ShortcutID("shelf.toggle")
}

/// The Shelf as a MONO module. Starting it reads its list; it looks at no
/// file until the Shelf is shown, watches no drag and runs no timer.
@MainActor
public final class ShelfModule: MonoModule {
    public enum ActionID {
        public static let toggle = "shelf.toggle"
        public static let clear = "shelf.clear"
        public static let addFiles = "shelf.addFiles"

        static let all = [toggle, clear, addFiles]
    }

    /// ⌃⌥S. Key code 1 is `kVK_ANSI_S`.
    public static let toggleShortcut = ShortcutDefinition(
        id: .toggleShelf, title: "Show or Hide the Shelf", owner: .shelf,
        defaultCombo: KeyCombo(keyCode: 1, modifiers: [.control, .option])
    )

    private let handle: ShelfHandle
    private let makeEnvironment: @MainActor () -> ShelfEnvironment
    /// The running service. Internal so tests can inspect it.
    private(set) var service: ShelfService?
    private var shortcuts: (any ShortcutRegistering)?
    private var actions: ModuleActionRegistry?
    private var focus: KeyboardFocusArbiter?

    public convenience init(
        handle: ShelfHandle,
        motion: @escaping @MainActor () -> MonoMotionPreference = { .system },
        transparency: @escaping @MainActor () -> MonoTransparencyPreference = { .system }
    ) {
        self.init(handle: handle, environment: { .live(motion: motion, transparency: transparency) })
    }

    init(handle: ShelfHandle, environment: @escaping @MainActor () -> ShelfEnvironment) {
        self.handle = handle
        makeEnvironment = environment
    }

    public func start(context: ModuleContext) async throws {
        var environment = makeEnvironment()
        if environment.openSettings == nil { environment.openSettings = { [weak handle] in handle?.openSettings?() } }
        environment.recogniseText = { [weak handle] in handle?.recogniseText }
        let service = ShelfService(
            settings: handle.settings, store: ShelfStore(directory: handle.storageDirectory), environment: environment,
            events: context.events, activities: context.activities, focus: context.focus
        )
        // Throws when the folder cannot be made: the module is then failed,
        // and nothing is left running.
        try await service.start()
        self.service = service
        shortcuts = context.shortcuts
        actions = context.actions
        focus = context.focus
        handle.attach(service)
        // Belt and braces: even if `stop()` were skipped, the scope closes
        // the panel and ends the tasks when the manager cancels it.
        context.scope.onStop { [weak service, weak handle] in
            service?.halt()
            handle?.detach()
        }
        context.shortcuts.register(Self.toggleShortcut) { [weak service] in service?.togglePanel() }
        registerActions(context.actions, service: service)
    }

    public func stop() async {
        shortcuts?.unregister(.toggleShelf)
        for id in ActionID.all { actions?.unregister(id) }
        shortcuts = nil
        actions = nil
        handle.detach()
        await service?.stop()
        focus?.releaseAll(ownedBy: .shelf)
        focus = nil
        service = nil
    }

    private func registerActions(_ actions: ModuleActionRegistry, service: ShelfService) {
        let off = ActionResult.unavailable(reason: "Shelf is off")
        let category = ActionCategory(rawValue: ModuleID.shelf.rawValue)
        actions.register(
            ModuleAction(
                id: ActionID.toggle, title: "Show or Hide the Shelf",
                subtitle: "Files set down between two windows",
                symbolName: "tray", owner: .shelf, category: category,
                keywords: ["files", "drop", "park", "tray", "temporary", "drag"], takesKeyboard: true
            ),
            availability: nil
        ) { [weak service] in
            guard let service else { return off }
            service.togglePanel()
            return .success()
        }
        actions.register(
            ModuleAction(
                id: ActionID.addFiles, title: "Add Files to the Shelf…",
                subtitle: "Choose files. They stay where they are",
                symbolName: "plus", owner: .shelf, category: category,
                keywords: ["files", "choose", "open", "add", "tray"], takesKeyboard: true
            ),
            availability: nil
        ) { [weak service] in
            guard let service else { return off }
            let report = await service.chooseFiles()
            if !report.accepted.isEmpty { return .success(message: "Added to Shelf") }
            return report.refused.isEmpty ? .cancelled : .failed(message: "Nothing could be added to the Shelf")
        }
        actions.register(
            // The caller confirms (`isDestructive`); the removal can still be
            // undone from the Shelf.
            ModuleAction(
                id: ActionID.clear, title: "Clear the Shelf",
                subtitle: "The files themselves are not touched",
                symbolName: "trash", owner: .shelf, category: category,
                keywords: ["empty", "remove", "files", "tray"], isDestructive: true
            ),
            availability: { [weak service] in
                service?.items.isEmpty == false ? .available : .unavailable(reason: "The Shelf is empty")
            }
        ) { [weak service] in
            guard let service else { return off }
            service.clear()
            return .success(message: "Shelf cleared")
        }
    }
}

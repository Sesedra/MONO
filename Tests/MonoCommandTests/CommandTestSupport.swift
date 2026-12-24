// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCore
@testable import MonoCommand

// Fakes for everything Command takes from the outside world. No test in this
// target launches an application, opens a file, writes to the pasteboard or
// touches the real preferences.

@MainActor
final class FakeApplicationCatalog: ApplicationCatalogProviding {
    var applications: [CommandApplication]
    /// What the next refresh will find. `nil`: nothing changed.
    var pending: [CommandApplication]?
    private(set) var refreshCount = 0
    private(set) var forcedRefreshCount = 0
    private(set) var resetCount = 0

    init(_ applications: [CommandApplication] = []) {
        self.applications = applications
    }

    func refreshIfNeeded(force: Bool) async -> Bool {
        refreshCount += 1
        if force { forcedRefreshCount += 1 }
        guard let pending else { return false }
        self.pending = nil
        guard pending != applications else { return false }
        applications = pending
        return true
    }

    func reset() {
        resetCount += 1
    }
}

/// A file index that answers at once, or only when the test says so.
@MainActor
final class FakeFileSearch: FileSearching {
    private struct Pending {
        let number: Int
        let request: FileSearchRequest
        let continuation: CheckedContinuation<FileSearchOutcome, Never>
    }

    /// Answer given at once. `nil`: every search waits for `answer`.
    var immediate: FileSearchOutcome? = .hits([], isComplete: true)
    /// A slow index that does not notice it was cancelled: it still answers,
    /// late, when the test tells it to.
    var ignoresCancellation = false
    private(set) var requests: [FileSearchRequest] = []
    private(set) var cancelAllCount = 0
    private var pending: [Pending] = []
    private var counter = 0

    var activeSearchCount: Int { ignoresCancellation ? 0 : pending.count }
    var pendingTexts: [String] { pending.map(\.request.text) }

    func search(_ request: FileSearchRequest) async -> FileSearchOutcome {
        requests.append(request)
        if let immediate { return immediate }
        counter += 1
        let number = counter
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                pending.append(Pending(number: number, request: request, continuation: continuation))
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, !self.ignoresCancellation else { return }
                self.resolve(number, with: .hits([], isComplete: false))
            }
        }
    }

    func cancelAll() {
        cancelAllCount += 1
        guard !ignoresCancellation else { return }
        for entry in pending { resolve(entry.number, with: .hits([], isComplete: false)) }
    }

    /// Answers the oldest waiting search for `text`.
    @discardableResult
    func answer(_ text: String, with outcome: FileSearchOutcome) -> Bool {
        guard let entry = pending.first(where: { $0.request.text == text }) else { return false }
        resolve(entry.number, with: outcome)
        return true
    }

    private func resolve(_ number: Int, with outcome: FileSearchOutcome) {
        guard let index = pending.firstIndex(where: { $0.number == number }) else { return }
        pending.remove(at: index).continuation.resume(returning: outcome)
    }
}

@MainActor
final class FakeWorkspace: CommandWorkspace {
    var ownProcessIdentifier: Int32 = 100
    var frontmost: CommandAppReference? = CommandAppReference(processIdentifier: 200, bundleIdentifier: "com.example.editor")
    var opens = true
    private(set) var openedApplications: [String] = []
    private(set) var openedFiles: [String] = []
    private(set) var revealed: [String] = []
    private(set) var activated: [CommandAppReference] = []
    private(set) var iconRequests = 0

    func frontmostApplication() -> CommandAppReference? { frontmost }
    func activate(_ application: CommandAppReference) { activated.append(application) }

    func openApplication(atPath path: String) async -> Bool {
        openedApplications.append(path)
        return opens
    }

    func openFile(atPath path: String) async -> Bool {
        openedFiles.append(path)
        return opens
    }

    func revealInFinder(path: String) { revealed.append(path) }

    func applicationIcon(atPath path: String) async -> NSImage? {
        iconRequests += 1
        return nil
    }

    func fileTypeIcon(forName name: String, isFolder: Bool) -> NSImage? { nil }

    /// True when nothing was launched, opened, revealed or activated.
    var isUntouched: Bool {
        openedApplications.isEmpty && openedFiles.isEmpty && revealed.isEmpty && activated.isEmpty
    }
}

@MainActor
final class FakeCommandPasteboard: CommandPasteboardWriting {
    private(set) var writes: [String] = []
    func write(_ text: String) { writes.append(text) }
}

@MainActor
final class FakeCommandPanel: CommandPanelPresenting {
    private(set) var isVisible = false
    private(set) var showCount = 0
    private(set) var hideCount = 0

    func show() {
        isVisible = true
        showCount += 1
    }

    func hide() {
        isVisible = false
        hideCount += 1
    }
}

@MainActor
final class RecordingShortcuts: ShortcutRegistering {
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

    func press(_ id: ShortcutID) { handlers[id]?() }
}

@MainActor
final class FakePermissions: PermissionProviding {
    func status(of kind: PermissionKind) -> PermissionStatus { .notDetermined }
}

@MainActor
final class Recorder<Value> {
    var values: [Value] = []
    func record(_ value: Value) { values.append(value) }
}

/// A translation table standing in for the French bundle.
let testTranslations: [String: String] = [
    "Show Clipboard History": "Afficher l’historique du presse-papiers",
    "Left Half": "Moitié gauche",
    "window": "fenêtre",
    "Application": "Application",
    "Clipboard": "Presse-papiers",
]

enum Fixtures {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func application(_ name: String, id: String? = nil, alternates: [String] = []) -> CommandApplication {
        CommandApplication(
            id: id ?? "com.example." + name.lowercased().replacingOccurrences(of: " ", with: "-"),
            name: name, alternateNames: alternates, path: "/Applications/\(name).app"
        )
    }

    static let applications: [CommandApplication] = [
        application("Safari", id: "com.apple.Safari"),
        application("Visual Studio Code", id: "com.microsoft.VSCode", alternates: ["Code"]),
        application("Calculette", id: "com.apple.calculator", alternates: ["Calculator"]),
        application("Notes", id: "com.apple.Notes"),
        application("Notes Helper"),
        application("Réglages Système", id: "com.apple.systempreferences", alternates: ["System Settings"]),
        application("Mail", id: "com.apple.mail"),
        application("Calendar", id: "com.apple.iCal"),
        application("GarageBand", id: "com.apple.garageband"),
        application("Google Chrome", id: "com.google.Chrome"),
    ]

    static func file(_ name: String, in folder: String = "/Users/someone/Documents", kind: String? = "Document") -> CommandFileHit {
        CommandFileHit(path: "\(folder)/\(name)", name: name, kind: kind)
    }
}

/// A palette model with fakes all around.
@MainActor
final class PaletteHarness {
    let catalog: FakeApplicationCatalog
    let files = FakeFileSearch()
    let workspace = FakeWorkspace()
    let pasteboard = FakeCommandPasteboard()
    let preferences = InMemoryPreferences()
    let settings: CommandSettings
    let usage: CommandUsageStore
    let actions = ModuleActionRegistry()
    let closes = Recorder<CommandCloseReason>()
    let announcements = Recorder<String>()
    let openedSettings = Recorder<PermissionKind>()
    let failures = Recorder<CommandNotice>()
    let environment: CommandEnvironment
    let model: CommandPaletteModel

    init(
        applications: [CommandApplication] = Fixtures.applications,
        timings: CommandTimings = CommandTimings(fileDebounce: .zero, slowSearchDelay: .seconds(30)),
        locale: Locale = Locale(identifier: "en_US"),
        translations: [String: String] = [:],
        configure: (CommandSettings) -> Void = { _ in }
    ) {
        catalog = FakeApplicationCatalog(applications)
        settings = CommandSettings(store: preferences)
        configure(settings)
        usage = CommandUsageStore(preferences: preferences)
        let announcements = announcements
        let openedSettings = openedSettings
        environment = CommandEnvironment(
            applications: catalog, files: files, workspace: workspace, pasteboard: pasteboard,
            timings: timings,
            locale: { locale },
            now: { Fixtures.now },
            localize: { translations[$0] ?? $0 },
            openPermissionSettings: { openedSettings.record($0) },
            announce: { announcements.record($0) },
            makePanel: { _ in FakeCommandPanel() }
        )
        model = CommandPaletteModel(environment: environment, settings: settings, usage: usage, actions: actions)
        let closes = closes
        let failures = failures
        // Like the service: closing dismisses the model.
        model.onClose = { [weak model] reason in
            closes.record(reason)
            model?.didDismiss()
        }
        model.onOpenFailure = { failures.record($0) }
        model.prepareForPresentation()
    }

    func type(_ text: String) async {
        model.query = text
        await settle()
    }

    var ids: [String] { model.results.map(\.id) }
    var titles: [String] { model.results.map(\.title) }

    func result(_ id: String) -> CommandResult? { model.results.first { $0.id == id } }
}

/// Lets the main actor run what was just scheduled: search tasks, their
/// cancellation handlers, the continuation of an action.
@MainActor
func settle() async {
    for _ in 0..<3 {
        try? await Task.sleep(for: .milliseconds(2))
        for _ in 0..<20 { await Task.yield() }
    }
}

/// Waits until `condition` holds, for at most a few seconds. For the rare
/// test that depends on a real delay, so a busy machine cannot fail it.
@MainActor
func eventually(timeout: Duration = .seconds(8), _ condition: @MainActor () -> Bool) async {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while !condition(), clock.now < deadline {
        try? await Task.sleep(for: .milliseconds(5))
        await Task.yield()
    }
}

@MainActor
func action(
    _ id: String, _ title: String, owner: ModuleID? = nil, category: ActionCategory = .general,
    keywords: [String] = [], destructive: Bool = false, confirmsItself: Bool = false
) -> ModuleAction {
    ModuleAction(
        id: id, title: title, symbolName: "circle", owner: owner, category: category,
        keywords: keywords, isDestructive: destructive, confirmsItself: confirmsItself
    )
}

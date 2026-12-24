// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Observation
import os

/// Numbers about the palette, for measurements. Durations and counts only:
/// nothing here says what was typed or found.
public struct CommandDiagnostics: Equatable, Sendable {
    public var showCount = 0
    /// From the request to show the palette to the window being in front,
    /// key, and drawn once. Milliseconds.
    public var lastShowMilliseconds: Double?
    public var slowestShowMilliseconds: Double?
    public var searchCount = 0
    /// The synchronous part of one search: calculator, applications and
    /// commands ranked and published. Milliseconds.
    public var lastSearchMilliseconds: Double?
    public var slowestSearchMilliseconds: Double?
    public var totalSearchMilliseconds = 0.0
    public var fileSearchCount = 0
    /// One answer of the file index, without the pause before asking.
    public var lastFileSearchMilliseconds: Double?
    public var applicationCount = 0

    public var meanSearchMilliseconds: Double? {
        searchCount > 0 ? totalSearchMilliseconds / Double(searchCount) : nil
    }
}

/// The result of `CommandHandle.measure(queries:)`.
public struct CommandMeasurement: Equatable, Sendable {
    public var showMilliseconds: Double
    /// One entry per query, in order: the synchronous part of the search.
    public var searchMilliseconds: [Double]
    /// Rows listed for each query, once files have answered.
    public var resultCounts: [Int]
    public var applicationCount: Int
}

/// The app shell's window onto Command: observable status plus commands.
/// It outlives the module instance, which only exists while Command runs.
@MainActor
@Observable
public final class CommandHandle {
    @ObservationIgnored public let settings: CommandSettings
    /// Favourites and recents. Usable while the module is off, so they can
    /// be cleared from the settings pane at any time.
    @ObservationIgnored public let usage: CommandUsageStore
    @ObservationIgnored private weak var service: CommandService?

    public private(set) var isRunning = false
    public private(set) var isPaletteVisible = false
    /// Not observable on purpose: it changes at every key press and no view
    /// should redraw for it. Read it when you need it.
    @ObservationIgnored public private(set) var diagnostics = CommandDiagnostics()

    public init(settings: CommandSettings, preferences: any PreferencesStoring) {
        self.settings = settings
        usage = CommandUsageStore(preferences: preferences)
    }

    // MARK: Commands

    public func toggle() { service?.toggle() }
    public func show() { service?.show() }
    public func hide() { service?.hide(.toggled) }

    /// Forgets favourites and recents.
    public func clearUsage() {
        usage.clear()
    }

    /// Switches the recording of recents. Switching it off forgets them.
    public func setKeepsRecents(_ keeps: Bool) {
        settings.keepsRecents = keeps
        if !keeps { usage.clearRecents() }
    }

    /// The application that was in front when the palette opened. `nil`
    /// while the palette is closed, and when nothing was in front.
    ///
    /// For the app shell: an action run from the palette that acts on "the
    /// window in front" (MONO Windows) is told which application that was
    /// before the palette took the keyboard.
    public var originApplication: CommandAppReference? {
        guard let service, service.isShowing else { return nil }
        return service.previousApplication
    }

    public func resetDiagnostics() {
        diagnostics = CommandDiagnostics()
    }

    /// Opens the palette, runs each query as if it had been typed, waits for
    /// its results, and closes. Nothing is activated: no application is
    /// launched and no command runs. Returns `nil` when the module is off.
    public func measure(queries: [String]) async -> CommandMeasurement? {
        guard let service else { return nil }
        return await service.measure(queries: queries)
    }

    // MARK: Module side

    func attach(_ service: CommandService) {
        self.service = service
        isRunning = true
    }

    func detach() {
        service = nil
        isRunning = false
        isPaletteVisible = false
    }

    func update(isPaletteVisible: Bool) {
        if self.isPaletteVisible != isPaletteVisible { self.isPaletteVisible = isPaletteVisible }
    }

    func noteShow(_ duration: Duration) {
        let milliseconds = duration.milliseconds
        diagnostics.showCount += 1
        diagnostics.lastShowMilliseconds = milliseconds
        diagnostics.slowestShowMilliseconds = max(diagnostics.slowestShowMilliseconds ?? 0, milliseconds)
    }

    func noteSearch(_ duration: Duration) {
        let milliseconds = duration.milliseconds
        diagnostics.searchCount += 1
        diagnostics.lastSearchMilliseconds = milliseconds
        diagnostics.totalSearchMilliseconds += milliseconds
        diagnostics.slowestSearchMilliseconds = max(diagnostics.slowestSearchMilliseconds ?? 0, milliseconds)
    }

    func noteFileSearch(_ duration: Duration) {
        diagnostics.fileSearchCount += 1
        diagnostics.lastFileSearchMilliseconds = duration.milliseconds
    }

    func noteApplications(_ count: Int) {
        diagnostics.applicationCount = count
    }
}

extension Duration {
    var milliseconds: Double {
        let parts = components
        return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
    }
}

public extension ShortcutID {
    static let showCommandPalette = ShortcutID("command.show")
}

/// What Command may write to the system log. Every message is listed here so
/// a test can check them all: counts and durations, never a query, a name,
/// a path or a result.
public enum CommandLogEvent: Equatable, Sendable {
    case started
    case stopped
    case suspended
    case resumed
    case applicationsListed(count: Int, milliseconds: Int)
    case openingFailed

    public var message: String {
        switch self {
        case .started: "Command started"
        case .stopped: "Command stopped"
        case .suspended: "Command suspended"
        case .resumed: "Command resumed"
        case .applicationsListed(let count, let milliseconds): "Applications listed: \(count) in \(milliseconds) ms"
        case .openingFailed: "An item chosen in the palette could not be opened"
        }
    }
}

enum CommandLog {
    static func write(_ event: CommandLogEvent) {
        let message = event.message
        MonoLog.command.info("\(message, privacy: .public)")
    }
}

/// Command as a MONO module. Starting it registers the shortcut and the
/// actions and lists the installed applications once; the palette window
/// exists only while it is open. Nothing runs while the module is off.
@MainActor
public final class CommandModule: MonoModule {
    public enum ActionID {
        public static let show = "command.show"
        public static let toggle = "command.toggle"
    }

    /// ⌃⇧Space. Key code 49 is `kVK_Space`.
    ///
    /// The other combinations with Space belong to macOS: ⌘Space is
    /// Spotlight, ⌥⌘Space the Finder's search, ⌃⌘Space the emoji picker,
    /// ⌃Space and ⌃⌥Space the previous and next input source (live for
    /// anyone with two keyboard layouts), and ⌥Space types a non-breaking
    /// space on a French keyboard.
    public static let showShortcut = ShortcutDefinition(
        id: .showCommandPalette,
        title: "Show Command Palette",
        owner: .command,
        defaultCombo: KeyCombo(keyCode: 49, modifiers: [.control, .shift])
    )

    /// Combinations with Space that macOS uses itself. The default must
    /// never be one of them.
    public static let systemSpaceCombos: [KeyCombo] = [
        KeyCombo(keyCode: 49, modifiers: [.command]),
        KeyCombo(keyCode: 49, modifiers: [.command, .option]),
        KeyCombo(keyCode: 49, modifiers: [.command, .control]),
        KeyCombo(keyCode: 49, modifiers: [.control]),
        KeyCombo(keyCode: 49, modifiers: [.control, .option]),
        KeyCombo(keyCode: 49, modifiers: [.option]),
    ]

    private let handle: CommandHandle
    private let makeEnvironment: @MainActor () -> CommandEnvironment
    /// The running service. Internal so tests can look inside.
    private(set) var service: CommandService?
    // Kept until `stop()` so the module removes what it registered itself,
    // whether or not the manager does it as well.
    private var shortcuts: (any ShortcutRegistering)?
    private var actions: ModuleActionRegistry?

    public init(
        handle: CommandHandle,
        environment: @escaping @MainActor () -> CommandEnvironment = { .live() }
    ) {
        self.handle = handle
        makeEnvironment = environment
    }

    public func start(context: ModuleContext) async throws {
        let service = CommandService(
            handle: handle,
            environment: makeEnvironment(),
            actions: context.actions,
            focus: context.focus
        )
        self.service = service
        shortcuts = context.shortcuts
        actions = context.actions
        handle.attach(service)
        // Belt and braces: even if `stop()` were skipped, the scope closes
        // the palette and stops the searches when the manager cancels it.
        context.scope.onStop { [weak service, weak handle] in
            service?.halt()
            handle?.detach()
        }
        service.start()

        context.shortcuts.register(Self.showShortcut) { [weak service] in
            service?.toggle()
        }
        context.actions.register(
            ModuleAction(
                id: ActionID.show, title: "Show Command Palette", symbolName: "command", owner: .command,
                keywords: ["launcher", "search", "palette"], takesKeyboard: true
            )
        ) { [weak service] in service?.show() }
        context.actions.register(
            ModuleAction(
                id: ActionID.toggle, title: "Show or Hide Command Palette", symbolName: "command", owner: .command,
                keywords: ["launcher", "search", "palette"], takesKeyboard: true
            )
        ) { [weak service] in service?.toggle() }
        CommandLog.write(.started)
    }

    public func stop() async {
        shortcuts?.unregister(.showCommandPalette)
        actions?.unregister(ActionID.show)
        actions?.unregister(ActionID.toggle)
        shortcuts = nil
        actions = nil
        handle.detach()
        if service != nil { CommandLog.write(.stopped) }
        service?.halt()
        service = nil
    }

    public func suspend() async {
        service?.suspend()
    }

    public func resume() async {
        service?.resume()
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import CoreGraphics
import Foundation
import MonoClipboard
import MonoCommand
import MonoCore
import MonoIsland
import MonoPermissions
import MonoShortcuts
import MonoStorage
import MonoWindows
import Testing
@testable import MonoApp

// Iteration 03, wave 2: the doubles under the wiring of Command and Windows.
// Nothing here opens a window, lists the real applications, searches a real
// file, reads the Accessibility API, opens System Settings or lets the
// system show a permission prompt.

// MARK: - Permissions

/// A probe whose answers the test changes, as System Settings would.
final class WiringProbe: PermissionProbing, @unchecked Sendable {
    private let lock = NSLock()
    private var statuses: [PermissionKind: PermissionStatus] = [:]

    func set(_ kind: PermissionKind, _ status: PermissionStatus) {
        lock.lock()
        statuses[kind] = status
        lock.unlock()
    }

    func status(of kind: PermissionKind) -> PermissionStatus {
        lock.lock()
        defer { lock.unlock() }
        return statuses[kind] ?? .notGranted
    }
}

/// Records that the system's prompt would have been shown. Shows nothing.
final class WiringRequester: PermissionRequesting, @unchecked Sendable {
    private let lock = NSLock()
    private var asked: [PermissionKind] = []

    var requests: [PermissionKind] {
        lock.lock()
        defer { lock.unlock() }
        return asked
    }

    func request(_ kind: PermissionKind) async {
        note(kind)
    }

    private func note(_ kind: PermissionKind) {
        lock.lock()
        asked.append(kind)
        lock.unlock()
    }
}

// MARK: - Command

@MainActor
final class WiringCatalog: ApplicationCatalogProviding {
    var applications: [CommandApplication]
    private var listed = false

    init(_ applications: [CommandApplication] = []) { self.applications = applications }

    func refreshIfNeeded(force: Bool) async -> Bool {
        defer { listed = true }
        return force || !listed
    }

    func reset() { listed = false }
}

@MainActor
final class WiringFiles: FileSearching {
    var hits: [CommandFileHit] = []
    private(set) var requests: [FileSearchRequest] = []
    var activeSearchCount: Int { 0 }

    func search(_ request: FileSearchRequest) async -> FileSearchOutcome {
        requests.append(request)
        return .hits(hits, isComplete: true)
    }

    func cancelAll() {}
}

@MainActor
final class WiringWorkspace: CommandWorkspace {
    var ownProcessIdentifier: Int32 = 1
    /// The application in front, as `NSWorkspace` would report it.
    var frontmost: CommandAppReference?
    private(set) var activated: [CommandAppReference] = []
    private(set) var openedApplications: [String] = []
    private(set) var openedFiles: [String] = []

    func frontmostApplication() -> CommandAppReference? { frontmost }
    func activate(_ application: CommandAppReference) { activated.append(application) }
    func openApplication(atPath path: String) async -> Bool {
        openedApplications.append(path)
        return true
    }

    func openFile(atPath path: String) async -> Bool {
        openedFiles.append(path)
        return true
    }

    func revealInFinder(path: String) {}
    func applicationIcon(atPath path: String) async -> NSImage? { nil }
    func fileTypeIcon(forName name: String, isFolder: Bool) -> NSImage? { nil }
}

@MainActor
final class WiringCommandPasteboard: CommandPasteboardWriting {
    private(set) var written: [String] = []
    func write(_ text: String) { written.append(text) }
}

@MainActor
final class WiringCommandPanel: CommandPanelPresenting {
    private(set) var isVisible = false
    var onShow: (@MainActor () -> Void)?
    func show() {
        isVisible = true
        onShow?()
    }

    func hide() { isVisible = false }
}

// MARK: - Clipboard

@MainActor
final class WiringClipboardPanel: ClipboardPanelPresenting {
    private(set) var isVisible = false
    var onShow: (@MainActor () -> Void)?
    func show() {
        isVisible = true
        onShow?()
    }

    func hide() { isVisible = false }
}

// MARK: - Windows

@MainActor
final class WiringWindow {
    let id: Int
    let pid: pid_t
    /// Accessibility coordinates: top-left origin, y down.
    var frame: CGRect
    private(set) var writes = 0

    init(id: Int, pid: pid_t, frame: CGRect) {
        self.id = id
        self.pid = pid
        self.frame = frame
    }

    var reference: WindowReference { WindowReference(pid: pid, element: AnyHashable(id)) }
    func noteWrite() { writes += 1 }
}

/// A window server in memory: one display, a few applications, one focused
/// window each. It answers like an application that does what it is asked.
@MainActor
final class WiringWindowSystem: WindowSystem {
    static let display = WindowDisplay(
        id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875), isPrimary: true, isBuiltIn: true
    )

    var ownPID: pid_t = 1
    var applications: [WindowApplication] = [WindowApplication(pid: 1, bundleID: "studio.sedra.mono.tests")]
    var frontmostPID: pid_t?
    private(set) var windows: [WiringWindow] = []
    private(set) var activations: [pid_t] = []
    /// Every Accessibility message, read or write.
    private(set) var messageCount = 0

    /// Adds a regular application with one focused window.
    @discardableResult
    func launch(pid: pid_t, bundleID: String, frame: CGRect = CGRect(x: 300, y: 200, width: 700, height: 400)) -> WiringWindow {
        applications.append(WindowApplication(pid: pid, bundleID: bundleID))
        let window = WiringWindow(id: Int(pid) * 10, pid: pid, frame: frame)
        windows.append(window)
        return window
    }

    func quit(pid: pid_t) {
        applications.removeAll { $0.pid == pid }
        windows.removeAll { $0.pid == pid }
    }

    func window(of pid: pid_t) -> WiringWindow? { windows.first { $0.pid == pid } }
    var writeCount: Int { windows.reduce(0) { $0 + $1.writes } }

    private func find(_ reference: WindowReference) throws(WindowSystemError) -> WiringWindow {
        messageCount += 1
        guard let window = windows.first(where: { $0.reference == reference }) else { throw .invalidElement }
        return window
    }

    func displays() -> [WindowDisplay] { [Self.display] }
    func frontmostApplication() -> WindowApplication? { frontmostPID.flatMap(application(pid:)) }
    func runningApplications() -> [WindowApplication] { applications }
    func application(pid: pid_t) -> WindowApplication? { applications.first { $0.pid == pid } }
    func applicationsFrontToBack() -> [WindowApplication] { applications.filter { $0.pid != ownPID } }

    func focusedWindow(of pid: pid_t) throws(WindowSystemError) -> WindowReference? {
        messageCount += 1
        return window(of: pid)?.reference
    }

    func windows(of pid: pid_t) throws(WindowSystemError) -> [WindowReference] {
        messageCount += 1
        return windows.filter { $0.pid == pid }.map(\.reference)
    }

    func snapshot(of window: WindowReference) throws(WindowSystemError) -> WindowSnapshot {
        WindowSnapshot(frame: try find(window).frame)
    }

    func frame(of window: WindowReference) throws(WindowSystemError) -> CGRect { try find(window).frame }

    func setPosition(_ position: CGPoint, of window: WindowReference) throws(WindowSystemError) {
        let target = try find(window)
        target.frame.origin = position
        target.noteWrite()
    }

    func setSize(_ size: CGSize, of window: WindowReference) throws(WindowSystemError) {
        let target = try find(window)
        target.frame.size = size
        target.noteWrite()
    }

    func activate(pid: pid_t) { activations.append(pid) }
}

@MainActor
final class WiringWindowsPanel: WindowsPanelPresenting {
    private(set) var isVisible = false
    private(set) var content: WindowsPanelContent?
    var onResignKey: (@MainActor () -> Void)?
    var onApplicationChange: (@MainActor () -> Void)?
    var onDisplayChange: (@MainActor () -> Void)?
    var onShow: (@MainActor () -> Void)?

    func show(_ content: WindowsPanelContent) {
        self.content = content
        isVisible = true
        onShow?()
    }

    func hide() {
        isVisible = false
        content = nil
    }

    var showsPicker: Bool {
        if case .picker = content { return true }
        return false
    }

    var showsPermission: Bool {
        if case .permission = content { return true }
        return false
    }

    var showsProfile: Bool {
        if case .profile = content { return true }
        return false
    }
}

@MainActor
final class WiringOverlay: WindowsOverlayPresenting {
    private(set) var isVisible = false
    func show(_ frames: [CGRect]) { isVisible = true }
    func hide() { isVisible = false }
}

// MARK: - Inert environments, for suites that are about something else

@MainActor
enum InertEnvironments {
    /// Command with nothing to find and a window that is only a flag.
    static func command() -> CommandEnvironment {
        CommandEnvironment(
            applications: WiringCatalog(), files: WiringFiles(), workspace: WiringWorkspace(),
            pasteboard: WiringCommandPasteboard(), makePanel: { _ in WiringCommandPanel() }
        )
    }

    /// Windows over an empty window server.
    static func windows() -> WindowsEnvironment {
        WindowsEnvironment(
            system: WiringWindowSystem(), makePanel: { WiringWindowsPanel() }, makeOverlay: { WiringOverlay() },
            openAccessibilitySettings: {}, applicationName: { _ in nil }
        )
    }
}

// MARK: - The rig

/// The whole application with doubles underneath: the five modules, the
/// real module manager, shortcut centre, action registry, event bus,
/// activity and keyboard arbiters and permission centre, and the adapters
/// of `MonoApp` between them.
@MainActor
final class WiringRig {
    static let editorPID: pid_t = 200
    static let browserPID: pid_t = 300
    static let editor = CommandAppReference(processIdentifier: 200, bundleIdentifier: "com.example.editor")
    static let browser = CommandAppReference(processIdentifier: 300, bundleIdentifier: "com.example.browser")

    let preferences: any PreferencesStoring
    let backend = StubBackend()
    let shell = ShellRecorder()
    let probe = WiringProbe()
    let requester = WiringRequester()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("mono-wiring-\(UUID().uuidString)")

    // Clipboard
    let pasteboard = StubPasteboard()
    let scheduler = StubScheduler()
    let clipboardPanel = WiringClipboardPanel()
    var confirmsClear = false

    // Command
    let catalog = WiringCatalog([
        CommandApplication(id: "com.example.editor", name: "Editor", path: "/Applications/Editor.app"),
        CommandApplication(id: "com.example.browser", name: "Browser", path: "/Applications/Browser.app"),
    ])
    let files = WiringFiles()
    let workspace = WiringWorkspace()
    let commandPasteboard = WiringCommandPasteboard()
    let commandPanel = WiringCommandPanel()
    /// The palette's model, handed to the window factory when the palette first opens.
    private(set) var palette: CommandPaletteModel?

    // Windows
    let system = WiringWindowSystem()
    let windowsPanel = WiringWindowsPanel()
    let overlay = WiringOverlay()

    /// What was opened in System Settings. Nothing is opened.
    private(set) var openedSettings: [PermissionKind] = []
    /// The order in which MONO's panels came on screen.
    private(set) var shown: [String] = []
    /// Filled when a panel came on screen while another one was still
    /// there, or while the Island still held Escape. Must stay empty.
    private(set) var overlaps: [String] = []

    private(set) var services: AppServices!

    init(preferences: any PreferencesStoring = InMemoryPreferences()) {
        self.preferences = preferences
        let escape = EscapeKeyMonitor(backend: backend)
        commandPanel.onShow = { [unowned self] in panelDidShow("command") }
        windowsPanel.onShow = { [unowned self] in panelDidShow("windows") }
        clipboardPanel.onShow = { [unowned self] in panelDidShow("clipboard") }
        services = AppServices(
            info: AppInfo(),
            preferences: preferences,
            permissionProbe: probe,
            hotKeyBackend: backend,
            loginItem: StubLoginItem(),
            islandEnvironment: {
                IslandEnvironment(
                    screens: { [ScreenDescriptor(
                        id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                        visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 876), isPrimary: true
                    )] },
                    power: StubPower(), sampler: SystemSampler(),
                    presentsPanel: false, observesSystemEvents: false, escapeMonitor: escape
                )
            },
            clipboardDirectory: directory,
            clipboardEnvironment: { [unowned self] in
                ClipboardEnvironment(
                    pasteboard: pasteboard, scheduler: scheduler,
                    frontmostApp: { nil }, secondsSinceUserInput: { 0 },
                    makePanel: { [unowned self] _ in clipboardPanel }, confirmClear: { [unowned self] in confirmsClear }
                )
            },
            permissionRequester: requester,
            openPermissionSettings: { [unowned self] kind in openedSettings.append(kind) },
            commandEnvironment: { [unowned self] in
                CommandEnvironment(
                    applications: catalog, files: files, workspace: workspace, pasteboard: commandPasteboard,
                    timings: CommandTimings(fileDebounce: .zero, slowSearchDelay: .seconds(30)),
                    makePanel: { [unowned self] model in
                        palette = model
                        return commandPanel
                    }
                )
            },
            windowsEnvironment: { [unowned self] in
                WindowsEnvironment(
                    system: system, makePanel: { [unowned self] in windowsPanel }, makeOverlay: { [unowned self] in overlay },
                    openAccessibilitySettings: {}, applicationName: { _ in nil }
                )
            }
        )
        services.registerShellActions(shell)

        // Two ordinary applications, each with a window; the editor in front.
        system.launch(pid: Self.editorPID, bundleID: "com.example.editor")
        system.launch(pid: Self.browserPID, bundleID: "com.example.browser", frame: CGRect(x: 60, y: 80, width: 500, height: 300))
        bringToFront(Self.editor)
    }

    /// A panel is on screen: at that instant it must be the only surface of
    /// MONO that holds the keyboard.
    private func panelDidShow(_ name: String) {
        shown.append(name)
        let others = keyboardSurfacesOnScreen.filter { $0 != name }
        if !others.isEmpty { overlaps.append("\(name) appeared over \(others.joined(separator: ", "))") }
    }

    /// What `NSWorkspace` and the window server would both say.
    func bringToFront(_ application: CommandAppReference?) {
        workspace.frontmost = application
        system.frontmostPID = application?.processIdentifier
    }

    /// Starts what is on by default, plus what the test asks for.
    func start(clipboard: Bool = false, windows: Bool = false, accessibility: Bool = false) async {
        if accessibility { probe.set(.accessibility, .granted) }
        await services.modules.startEnabledModules()
        if clipboard { await services.modules.setEnabled(.clipboard, true) }
        if windows { await services.modules.setEnabled(.windows, true) }
    }

    func wait(_ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<400 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    func finish() async {
        await services.modules.stopAll()
        try? FileManager.default.removeItem(at: directory)
    }

    var actions: ModuleActionRegistry { services.modules.actions }
    var focus: KeyboardFocusArbiter { services.modules.focus }
    var modules: ModuleManager { services.modules }

    /// True while a bare Escape is registered as a system-wide hot key.
    var escapeIsTaken: Bool {
        backend.live.values.contains { $0.keyCode == 53 && $0.modifiers.isEmpty }
    }

    var editorWindow: WiringWindow { system.window(of: Self.editorPID)! }
    var browserWindow: WiringWindow { system.window(of: Self.browserPID)! }

    // MARK: Driving the palette as a person does

    /// Opens the palette (its shortcut) and types.
    @discardableResult
    func openPalette(typing text: String = "") async throws -> CommandPaletteModel {
        services.command.show()
        let model = try #require(palette)
        if !text.isEmpty { model.query = text }
        await model.waitUntilIdle()
        return model
    }

    /// The row of a MONO command in the palette as it is now.
    func row(_ actionID: String) -> CommandResult? {
        palette?.results.first { $0.id == CommandResult.identifier(forAction: actionID) }
    }

    /// Return on the row of `actionID`, and what followed.
    func pressReturn(on actionID: String) async throws {
        let model = try #require(palette)
        let result = try #require(row(actionID), "\(actionID) is not listed for “\(model.query)”")
        model.select(result)
        _ = model.handle(.activate)
        await model.waitUntilIdle()
    }

    /// How many surfaces of MONO hold the keyboard, by what is on screen.
    var keyboardSurfacesOnScreen: [String] {
        var names: [String] = []
        if commandPanel.isVisible { names.append("command") }
        if clipboardPanel.isVisible { names.append("clipboard") }
        if windowsPanel.isVisible { names.append("windows") }
        if services.island.holdsEscape { names.append("island") }
        return names
    }
}

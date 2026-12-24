// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import MonoCore
import MonoDesignSystem
@testable import MonoWindows

// A window system that lives in memory. No test in this target touches a
// real window, asks for a permission or reads the Accessibility API.

/// One window of the fake window system. Frames are in Accessibility
/// coordinates (top-left origin, y down), as the real API reports them.
@MainActor
final class FakeWindow {
    let id: Int
    let pid: pid_t
    var frame: CGRect
    var minSize = CGSize(width: 120, height: 80)
    var maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    var canMove = true
    var canResize = true
    var isMinimised = false
    var isFullScreen = false
    var kind = WindowKind.standard
    var isClosed = false
    /// On another Space: the application does not list it and it is not focused.
    var isOnOtherSpace = false
    /// Answers "success" and changes nothing.
    var ignoresRequests = false
    /// Sizes move in steps of this many points (a terminal's character cell).
    var sizeStep: CGFloat?
    /// Error returned by every request to change the size.
    var sizeError: WindowSystemError?

    init(id: Int, pid: pid_t, frame: CGRect) {
        self.id = id
        self.pid = pid
        self.frame = frame
    }

    var ref: WindowReference { WindowReference(pid: pid, element: AnyHashable(id)) }
}

@MainActor
final class FakeWindowSystem: WindowSystem {
    enum Call: Equatable {
        case focusedWindow(pid_t)
        case windows(pid_t)
        case snapshot(Int)
        case frame(Int)
        case setPosition(Int, CGPoint)
        case setSize(Int, CGSize)
        case activate(pid_t)

        var isWrite: Bool {
            switch self {
            case .setPosition, .setSize: true
            default: false
            }
        }

        var isAccessibility: Bool {
            if case .activate = self { return false }
            return true
        }
    }

    var ownPID: pid_t = 1
    var displayList: [WindowDisplay]
    var applications: [WindowApplication] = []
    var frontmostPID: pid_t?
    /// Front to back.
    var windows: [FakeWindow] = []
    var focused: [pid_t: Int] = [:]
    /// Applications that never answer: every message times out.
    var silent: Set<pid_t> = []
    /// What the system would answer to `AXIsProcessTrusted`.
    var trusted = true
    /// The permission is withdrawn once this many Accessibility calls were made.
    var revokeAfterCalls: Int?
    /// A window closes once this many Accessibility calls were made.
    var closeAfterCalls: (window: Int, calls: Int)?
    /// Every application stops answering once this many Accessibility calls were made.
    var silentAfterCalls: Int?
    /// A window cannot be made larger than the display it is on, as on macOS.
    var limitsSizeToDisplay = true
    private(set) var calls: [Call] = []
    private var nextWindowID = 100

    init(displays: [WindowDisplay] = [Displays.laptop()]) {
        displayList = displays
        applications = [WindowApplication(pid: 1, bundleID: Fixture.monoBundleID)]
    }

    var accessibilityCalls: [Call] { calls.filter(\.isAccessibility) }
    var writes: [Call] { calls.filter(\.isWrite) }
    func writes(to window: FakeWindow) -> [Call] {
        calls.filter {
            switch $0 {
            case .setPosition(let id, _), .setSize(let id, _): id == window.id
            default: false
            }
        }
    }

    func resetCalls() { calls = [] }

    // MARK: Building the scene

    @discardableResult
    func launch(_ bundleID: String, pid: pid_t, regular: Bool = true, hidden: Bool = false) -> WindowApplication {
        let application = WindowApplication(pid: pid, bundleID: bundleID, isRegular: regular, isHidden: hidden)
        applications.append(application)
        return application
    }

    func quit(pid: pid_t) {
        applications.removeAll { $0.pid == pid }
        for window in windows where window.pid == pid { window.isClosed = true }
        if frontmostPID == pid { frontmostPID = nil }
    }

    /// Adds a window. `appKitFrame` is in AppKit coordinates, like `NSScreen`.
    @discardableResult
    func addWindow(pid: pid_t, appKitFrame: CGRect, focus: Bool = true) -> FakeWindow {
        nextWindowID += 1
        let window = FakeWindow(id: nextWindowID, pid: pid, frame: arrangement.accessibilityRect(fromAppKit: appKitFrame))
        windows.insert(window, at: 0)
        if focus { focused[pid] = window.id }
        return window
    }

    /// One regular application in front with one focused window.
    @discardableResult
    func frontWindow(
        bundleID: String = Fixture.editor,
        pid: pid_t = 200,
        appKitFrame: CGRect = CGRect(x: 200, y: 200, width: 800, height: 500)
    ) -> FakeWindow {
        if !applications.contains(where: { $0.pid == pid }) { launch(bundleID, pid: pid) }
        frontmostPID = pid
        return addWindow(pid: pid, appKitFrame: appKitFrame)
    }

    var arrangement: DisplayArrangement { DisplayArrangement(displayList) }

    /// A window's frame in AppKit coordinates.
    func appKitFrame(of window: FakeWindow) -> CGRect {
        arrangement.appKitRect(fromAccessibility: window.frame)
    }

    // MARK: WindowSystem, without permission

    func displays() -> [WindowDisplay] { displayList }

    func frontmostApplication() -> WindowApplication? {
        applications.first { $0.pid == frontmostPID }
    }

    func runningApplications() -> [WindowApplication] { applications }

    func application(pid: pid_t) -> WindowApplication? {
        applications.first { $0.pid == pid }
    }

    func applicationsFrontToBack() -> [WindowApplication] {
        var seen: Set<pid_t> = []
        return windows.compactMap { window in
            guard !window.isClosed, !window.isMinimised, !window.isOnOtherSpace, seen.insert(window.pid).inserted else { return nil }
            return application(pid: window.pid)
        }
    }

    func activate(pid: pid_t) {
        calls.append(.activate(pid))
        frontmostPID = pid
    }

    // MARK: WindowSystem, through the fake Accessibility API

    private func gate(_ call: Call, pid: pid_t) throws(WindowSystemError) {
        if let limit = revokeAfterCalls, accessibilityCalls.count >= limit { trusted = false }
        if let closing = closeAfterCalls, accessibilityCalls.count >= closing.calls {
            windows.first { $0.id == closing.window }?.isClosed = true
        }
        let goesSilent = silentAfterCalls.map { accessibilityCalls.count >= $0 } ?? false
        calls.append(call)
        guard trusted else { throw .notTrusted }
        guard application(pid: pid) != nil else { throw .invalidElement }
        if silent.contains(pid) || goesSilent { throw .noAnswer }
    }

    private func window(_ ref: WindowReference, call: (Int) -> Call) throws(WindowSystemError) -> FakeWindow {
        guard let id = ref.element.base as? Int else { throw .invalidElement }
        try gate(call(id), pid: ref.pid)
        guard let window = windows.first(where: { $0.id == id && $0.pid == ref.pid }), !window.isClosed else {
            throw .invalidElement
        }
        return window
    }

    func focusedWindow(of pid: pid_t) throws(WindowSystemError) -> WindowReference? {
        try gate(.focusedWindow(pid), pid: pid)
        guard let id = focused[pid], let window = windows.first(where: { $0.id == id }),
              !window.isClosed, !window.isOnOtherSpace
        else { return nil }
        return window.ref
    }

    func windows(of pid: pid_t) throws(WindowSystemError) -> [WindowReference] {
        try gate(.windows(pid), pid: pid)
        return windows.filter { $0.pid == pid && !$0.isClosed && !$0.isOnOtherSpace }.map(\.ref)
    }

    func snapshot(of ref: WindowReference) throws(WindowSystemError) -> WindowSnapshot {
        let window = try window(ref) { .snapshot($0) }
        return WindowSnapshot(
            frame: window.frame, kind: window.kind, isMinimised: window.isMinimised,
            isFullScreen: window.isFullScreen, canMove: window.canMove, canResize: window.canResize
        )
    }

    func frame(of ref: WindowReference) throws(WindowSystemError) -> CGRect {
        try window(ref) { .frame($0) }.frame
    }

    func setPosition(_ position: CGPoint, of ref: WindowReference) throws(WindowSystemError) {
        let window = try window(ref) { .setPosition($0, position) }
        guard window.canMove, !window.ignoresRequests else { return }
        window.frame.origin = position
    }

    func setSize(_ size: CGSize, of ref: WindowReference) throws(WindowSystemError) {
        let window = try window(ref) { .setSize($0, size) }
        if let error = window.sizeError { throw error }
        guard window.canResize, !window.ignoresRequests else { return }
        var width = min(max(size.width, window.minSize.width), window.maxSize.width)
        var height = min(max(size.height, window.minSize.height), window.maxSize.height)
        if let step = window.sizeStep, step > 0 {
            width = (width / step).rounded(.down) * step
            height = (height / step).rounded(.down) * step
        }
        if limitsSizeToDisplay, let display = arrangement.display(containing: appKitFrame(of: window)) {
            width = min(width, display.frame.width)
            height = min(height, display.frame.height)
        }
        window.frame.size = CGSize(width: width, height: height)
    }
}

/// The permission as the fake system reports it.
@MainActor
final class FakePermissions: PermissionProviding {
    let system: FakeWindowSystem
    private(set) var requests: [PermissionKind] = []
    private(set) var currentReads = 0
    /// What the user answers when the system prompt appears.
    var grantsOnRequest = false

    init(system: FakeWindowSystem) { self.system = system }

    func status(of kind: PermissionKind) -> PermissionStatus {
        kind == .accessibility && system.trusted ? .granted : .notGranted
    }

    func currentStatus(of kind: PermissionKind) -> PermissionStatus {
        currentReads += 1
        return status(of: kind)
    }

    func request(_ kind: PermissionKind) async -> PermissionStatus {
        requests.append(kind)
        if grantsOnRequest, kind == .accessibility { system.trusted = true }
        return status(of: kind)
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

    func press(_ id: ShortcutID) { handlers[id]?() }
}

@MainActor
final class RecordingPanel: WindowsPanelPresenting {
    var onResignKey: (@MainActor () -> Void)?
    var onApplicationChange: (@MainActor () -> Void)?
    var onDisplayChange: (@MainActor () -> Void)?
    private(set) var isVisible = false
    private(set) var content: WindowsPanelContent?
    private(set) var showCount = 0
    private(set) var hideCount = 0

    func show(_ content: WindowsPanelContent) {
        self.content = content
        isVisible = true
        showCount += 1
    }

    func hide() {
        guard isVisible else { return }
        isVisible = false
        content = nil
        hideCount += 1
    }

    var picker: WindowsPickerModel? {
        if case .picker(let model) = content { return model }
        return nil
    }

    var profile: WindowsProfileRunModel? {
        if case .profile(let model) = content { return model }
        return nil
    }

    var permission: WindowsPermissionModel? {
        if case .permission(let model) = content { return model }
        return nil
    }

    /// A key press, as the real panel forwards it.
    @discardableResult
    func press(_ key: WindowsPanelKey) -> Bool {
        content?.handle(key) ?? false
    }
}

@MainActor
final class RecordingOverlay: WindowsOverlayPresenting {
    private(set) var frames: [CGRect] = []
    private(set) var history: [[CGRect]] = []
    var isVisible: Bool { !frames.isEmpty }

    func show(_ frames: [CGRect]) {
        self.frames = frames
        history.append(frames)
    }

    func hide() { frames = [] }
}

/// Bundle identifiers and names used by the tests. All invented.
enum Fixture {
    static let monoBundleID = "studio.sedra.mono.tests"
    static let editor = "com.example.editor"
    static let browser = "com.example.browser"
    static let terminal = "com.example.terminal"
    static let mail = "com.example.mail"
    /// A window title that must never appear anywhere.
    static let secretTitle = "Salaires 2027 — confidentiel.xlsx"
    static let names: [String: String] = [
        editor: "Éditeur Exemple", browser: "Navigateur Exemple", terminal: "Terminal Exemple", mail: "Courrier Exemple",
    ]
}

/// Display arrangements. Frames are in AppKit coordinates.
enum Displays {
    enum Dock: Sendable {
        case bottom(CGFloat), left(CGFloat), right(CGFloat), hidden
    }

    static func make(
        id: UInt32,
        origin: CGPoint = .zero,
        size: CGSize,
        menuBar: CGFloat = 25,
        dock: Dock = .bottom(70),
        primary: Bool = false,
        notch: CGFloat = 0,
        scale: CGFloat = 2,
        builtIn: Bool = false,
        uuid: String? = nil
    ) -> WindowDisplay {
        let frame = CGRect(origin: origin, size: size)
        var visible = frame
        visible.size.height -= max(menuBar, notch)
        switch dock {
        case .bottom(let height):
            visible.origin.y += height
            visible.size.height -= height
        case .left(let width):
            visible.origin.x += width
            visible.size.width -= width
        case .right(let width):
            visible.size.width -= width
        case .hidden:
            break
        }
        return WindowDisplay(
            id: id, uuid: uuid ?? "UUID-\(id)", frame: frame, visibleFrame: visible, safeAreaTop: notch,
            backingScale: scale, isPrimary: primary, isBuiltIn: builtIn, name: "Display \(id)"
        )
    }

    static func laptop(dock: Dock = .bottom(70), menuBar: CGFloat = 25) -> WindowDisplay {
        make(id: 1, size: CGSize(width: 1440, height: 900), menuBar: menuBar, dock: dock, primary: true, builtIn: true)
    }

    static func notched() -> WindowDisplay {
        make(id: 1, size: CGSize(width: 1512, height: 982), menuBar: 38, dock: .bottom(64), primary: true, notch: 38, builtIn: true)
    }

    static func external(id: UInt32 = 2, at origin: CGPoint, size: CGSize = CGSize(width: 2560, height: 1440), scale: CGFloat = 1, dock: Dock = .hidden) -> WindowDisplay {
        make(id: id, origin: origin, size: size, dock: dock, scale: scale)
    }

    /// Every arrangement the geometry must hold on, by name.
    static let arrangements: [(name: String, displays: [WindowDisplay])] = [
        ("single", [laptop()]),
        ("external right", [laptop(), external(at: CGPoint(x: 1440, y: -200))]),
        ("external left", [laptop(), external(at: CGPoint(x: -2560, y: 100))]),
        ("external above", [laptop(), external(at: CGPoint(x: -300, y: 900))]),
        ("external below", [laptop(), external(at: CGPoint(x: 0, y: -1440))]),
        ("three displays", [
            laptop(), external(at: CGPoint(x: -1920, y: -180), size: CGSize(width: 1920, height: 1080)),
            external(id: 3, at: CGPoint(x: 1440, y: 0), size: CGSize(width: 3008, height: 1692), scale: 2),
        ]),
        ("notch", [notched(), external(at: CGPoint(x: 1512, y: 0), scale: 2)]),
        ("dock left", [laptop(dock: .left(68))]),
        ("dock right", [laptop(dock: .right(68))]),
        ("dock hidden", [laptop(dock: .hidden)]),
        ("menu bar hidden", [laptop(dock: .hidden, menuBar: 0)]),
        ("tiny", [make(id: 1, size: CGSize(width: 640, height: 480), dock: .bottom(48), primary: true, scale: 1)]),
        ("ultra-wide", [make(id: 1, size: CGSize(width: 5120, height: 1440), dock: .bottom(80), primary: true, scale: 1)]),
        ("odd sizes", [make(id: 1, size: CGSize(width: 1707, height: 1067), menuBar: 24, dock: .bottom(61), primary: true)]),
    ]
}

extension CGRect {
    var isOnWholePoints: Bool {
        minX == minX.rounded() && minY == minY.rounded() && width == width.rounded() && height == height.rounded()
    }

    /// `other` lies inside the receiver, edges included.
    func encloses(_ other: CGRect) -> Bool {
        other.minX >= minX - 0.001 && other.maxX <= maxX + 0.001 && other.minY >= minY - 0.001 && other.maxY <= maxY + 0.001
    }
}

@MainActor
private final class RigBox {
    weak var rig: WindowsRig?
}

/// A whole running module with fake services, for end-to-end tests.
@MainActor
final class WindowsRig {
    let system: FakeWindowSystem
    let permissions: FakePermissions
    let preferences = InMemoryPreferences()
    let settings: WindowsSettings
    let handle: WindowsHandle
    let shortcuts = FakeShortcuts()
    let events = ModuleEventBus()
    let actions = ModuleActionRegistry()
    let focus = KeyboardFocusArbiter()
    let scope = ModuleScope()
    let panel = RecordingPanel()
    let overlay = RecordingOverlay()
    let module: WindowsModule
    private(set) var placed: [WindowDidPlaceEvent] = []
    private(set) var logLines: [String] = []
    fileprivate(set) var settingsOpened = 0
    private(set) var panelsMade = 0
    private(set) var overlaysMade = 0
    private var clock: TimeInterval = 0

    init(system: FakeWindowSystem = FakeWindowSystem(), trusted: Bool = true) {
        self.system = system
        system.trusted = trusted
        permissions = FakePermissions(system: system)
        settings = WindowsSettings(store: preferences)
        // The handle and the module need closures that reach the rig, which
        // does not exist yet: they go through this box.
        let box = RigBox()
        handle = WindowsHandle(settings: settings, permissions: permissions) { box.rig?.settingsOpened += 1 }
        module = WindowsModule(settings: settings, handle: handle) { box.rig!.makeEnvironment() }
        box.rig = self
        events.subscribe(WindowDidPlaceEvent.self) { [unowned self] event in self.placed.append(event) }
    }

    private func makeEnvironment() -> WindowsEnvironment {
        WindowsEnvironment(
            system: system,
            makePanel: { [unowned self] in
                self.panelsMade += 1
                return self.panel
            },
            makeOverlay: { [unowned self] in
                self.overlaysMade += 1
                return self.overlay
            },
            openAccessibilitySettings: { [unowned self] in self.settingsOpened += 1 },
            applicationName: { Fixture.names[$0] },
            now: { [unowned self] in
                self.clock += 0.001
                return self.clock
            },
            log: { [unowned self] in self.logLines.append($0) }
        )
    }

    var context: ModuleContext {
        ModuleContext(
            moduleID: .windows, preferences: preferences, permissions: permissions, shortcuts: shortcuts,
            events: events, activities: ActivityArbiter(), actions: actions, focus: focus, scope: scope
        )
    }

    func start() async throws {
        try await module.start(context: context)
    }

    var engine: WindowsEngine { module.service!.engine }
}

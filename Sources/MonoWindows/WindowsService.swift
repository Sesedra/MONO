// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import MonoCore
import MonoDesignSystem

/// Everything Windows needs from outside the module, so that tests can swap
/// the window system, the panel and the overlay for their own.
public struct WindowsEnvironment {
    public var system: any WindowSystem
    /// Builds the panel (picker, profile preview, permission explanation).
    public var makePanel: @MainActor () -> any WindowsPanelPresenting
    /// Builds the click-through preview rectangles.
    public var makeOverlay: @MainActor () -> any WindowsOverlayPresenting
    /// Opens System Settings ▸ Privacy & Security ▸ Accessibility.
    public var openAccessibilitySettings: @MainActor () -> Void
    /// The display name of an application, for lists. Never stored.
    public var applicationName: @MainActor (_ bundleID: String) -> String?
    /// The key caps of the shortcut bound to an action now, empty when it
    /// has none. The app shell answers: Windows does not know the shortcut
    /// centre, only what it registers with it.
    public var shortcutKeys: @MainActor (ShortcutDefinition) -> [String] = { _ in [] }
    /// Monotonic seconds, for the diagnostics.
    public var now: @MainActor () -> TimeInterval
    /// Receives the module's log lines. They carry outcomes and codes,
    /// never a title, an application or a profile name.
    public var log: @MainActor (String) -> Void

    public init(
        system: any WindowSystem,
        makePanel: @escaping @MainActor () -> any WindowsPanelPresenting,
        makeOverlay: @escaping @MainActor () -> any WindowsOverlayPresenting,
        openAccessibilitySettings: @escaping @MainActor () -> Void,
        applicationName: @escaping @MainActor (String) -> String?,
        now: @escaping @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        log: @escaping @MainActor (String) -> Void = { _ in }
    ) {
        self.system = system
        self.makePanel = makePanel
        self.makeOverlay = makeOverlay
        self.openAccessibilitySettings = openAccessibilitySettings
        self.applicationName = applicationName
        self.now = now
        self.log = log
    }
}

/// The running part of Windows: the engine, the panel, the overlay and the
/// conversion of what happened into action results and events.
@MainActor
final class WindowsService {
    private let settings: WindowsSettings
    private let environment: WindowsEnvironment
    private let permissions: any PermissionProviding
    private let events: ModuleEventBus
    private let focus: KeyboardFocusArbiter
    private weak var handle: WindowsHandle?

    let engine: WindowsEngine
    private var panel: (any WindowsPanelPresenting)?
    private var overlay: (any WindowsOverlayPresenting)?
    private var content: WindowsPanelContent?
    private var pickerTarget: WindowTarget?
    private var pendingProfile: CheckedContinuation<ActionResult, Never>?
    private(set) var isSuspended = false

    init(
        settings: WindowsSettings,
        environment: WindowsEnvironment,
        permissions: any PermissionProviding,
        events: ModuleEventBus,
        focus: KeyboardFocusArbiter,
        handle: WindowsHandle
    ) {
        self.settings = settings
        self.environment = environment
        self.permissions = permissions
        self.events = events
        self.focus = focus
        self.handle = handle
        engine = WindowsEngine(
            system: environment.system,
            permissions: permissions,
            gap: { [weak settings] in settings?.gapPoints ?? 0 },
            now: environment.now,
            designatedApplication: { [weak handle] in handle?.designatedApplication?() }
        )
    }

    var isSurfaceVisible: Bool { content != nil }
    var isPickerVisible: Bool {
        if case .picker = content { return true }
        return false
    }

    // MARK: Layout actions

    /// A layout asked by a shortcut or an action: capture, place, report.
    @discardableResult
    func perform(_ layout: WindowLayout) -> ActionResult {
        guard !isSuspended else { return .unavailable(reason: "Windows is paused") }
        closePickerForDirectAction()
        return conclude(engine.placeFrontWindow(layout), explainPermission: true)
    }

    @discardableResult
    func restore() -> ActionResult {
        guard !isSuspended else { return .unavailable(reason: "Windows is paused") }
        closePickerForDirectAction()
        return conclude(engine.restoreFrontWindow(), explainPermission: true)
    }

    @discardableResult
    func undo() -> ActionResult {
        guard !isSuspended else { return .unavailable(reason: "Windows is paused") }
        closePickerForDirectAction()
        return conclude(engine.undoLastPlacement(), explainPermission: true)
    }

    /// A shortcut pressed while the picker is open decides for itself: the
    /// picker and its preview, now out of date, go away first.
    private func closePickerForDirectAction() {
        if isPickerVisible { dismissSurface(restoreFocusTo: nil) }
    }

    /// Publishes the event, updates the handle, and starts the permission
    /// explanation when that is what was missing.
    private func conclude(_ report: PlacementReport, explainPermission: Bool) -> ActionResult {
        syncHandle()
        if report.outcome == .failed(.permissionMissing) {
            handle?.record(title: report.title, outcome: report.outcome)
            if explainPermission { showPermissionExplanation() }
            return .permissionRequired(.accessibility)
        }
        handle?.record(title: report.title, outcome: report.outcome)
        if report.reachedWindow {
            events.publish(WindowDidPlaceEvent(layoutTitle: report.title, outcome: report.outcome.eventOutcome))
        }
        if case .failed(let issue) = report.outcome, !issue.isUnavailability {
            environment.log("placement failed: \(Self.code(for: issue))")
        }
        return report.actionResult
    }

    /// A short, content-free token for the log.
    static func code(for issue: WindowsIssue) -> String {
        switch issue {
        case .system(let code): "ax-error \(code)"
        case .notResponding: "no-answer"
        case .windowClosed: "window-closed"
        case .targetChanged: "target-changed"
        case .notMovable: "not-movable"
        case .refused: "refused"
        case .permissionMissing: "not-trusted"
        default: "unavailable"
        }
    }

    // MARK: Picker

    /// Captures the target, then shows the picker over it. The target is the
    /// window that was focused before the picker took the keyboard.
    @discardableResult
    func showPicker() -> ActionResult {
        guard !isSuspended else { return .unavailable(reason: "Windows is paused") }
        if isPickerVisible { return .success() }
        let target: WindowTarget
        switch engine.captureTarget() {
        case .failure(.permissionMissing):
            syncHandle()
            showPermissionExplanation()
            return .permissionRequired(.accessibility)
        case .failure(let issue):
            syncHandle()
            handle?.record(title: "Choose a Layout…", outcome: .failed(issue))
            return issue.isUnavailability ? .unavailable(reason: issue.reason) : .failed(message: issue.reason)
        case .success(let captured):
            target = captured
        }
        dismissSurface(restoreFocusTo: nil)

        let engine = engine
        let model = WindowsPickerModel(hasSeveralDisplays: environment.system.displays().count > 1) { layout in
            engine.previewFrame(for: .layout(layout), target: target)
        }
        if let bundleID = target.application.bundleID, let name = environment.applicationName(bundleID) {
            model.subject = WindowsPickerModel.Subject(name: name, bundleID: bundleID)
        }
        let shortcutKeys = environment.shortcutKeys
        model.keys = { shortcutKeys($0.shortcut) }
        model.onPreview = { [weak self] frame in self?.showOverlay(frame.map { [$0] } ?? []) }
        model.onApply = { [weak self] layout in
            guard let self else { return .failed(.windowClosed) }
            let report = self.engine.place(.layout(layout), on: target)
            _ = self.conclude(report, explainPermission: false)
            return report.outcome
        }
        model.onClose = { [weak self] _ in
            self?.dismissSurface(restoreFocusTo: target.application.pid)
        }
        pickerTarget = target
        present(.picker(model))
        showOverlay(model.previewFrame.map { [$0] } ?? [])
        return .success()
    }

    // MARK: Profiles

    /// Shows what a profile would do and waits for the user: nothing moves
    /// before the explicit confirmation. Returns when the profile has been
    /// applied, or when the user backed out.
    func runProfile(_ id: UUID) async -> ActionResult {
        guard !isSuspended else { return .unavailable(reason: "Windows is paused") }
        guard let profile = settings.profile(id) else {
            return .unavailable(reason: "This profile no longer exists")
        }
        guard !profile.assignments.isEmpty else {
            return .unavailable(reason: "This profile has no application yet")
        }
        guard engine.isTrusted else {
            syncHandle()
            showPermissionExplanation()
            return .permissionRequired(.accessibility)
        }
        dismissSurface(restoreFocusTo: nil)

        let front = environment.system.frontmostApplication()
        let plan = engine.plan(profile)
        let names = environment.applicationName
        let model = WindowsProfileRunModel(profile: profile, plan: plan) { bundleID in
            names(bundleID) ?? bundleID
        }
        model.onConfirm = { [weak self] in
            guard let self else { return ProfileReport(profileID: profile.id, results: []) }
            // The profile as it is now: it may have been edited meanwhile.
            let report = self.engine.apply(self.settings.profile(id) ?? profile)
            self.overlay?.hide()
            self.syncHandle()
            self.handle?.record(report: report)
            self.events.publish(WindowDidPlaceEvent(layoutTitle: "Work Profile", outcome: report.eventOutcome))
            if report.failedCount > 0 {
                self.environment.log("profile applied: \(report.placedCount) placed, \(report.constrainedCount) limited, \(report.failedCount) not placed")
            }
            self.resolveProfile(report.actionResult)
            return report
        }
        model.onClose = { [weak self] _ in
            let pid = front.flatMap { $0.pid == self?.environment.system.ownPID ? nil : $0.pid }
            self?.dismissSurface(restoreFocusTo: pid)
        }
        present(.profile(model))
        showOverlay(plan.frames)
        return await withCheckedContinuation { continuation in
            pendingProfile = continuation
        }
    }

    private func resolveProfile(_ result: ActionResult) {
        pendingProfile?.resume(returning: result)
        pendingProfile = nil
    }

    // MARK: Permission

    /// MONO's explanation, before the system's prompt. Shown when an action
    /// needed the permission, or when the user asks from the settings.
    func showPermissionExplanation() {
        guard !isSuspended else { return }
        if case .permission(let model) = content {
            model.refresh()
            return
        }
        dismissSurface(restoreFocusTo: nil)
        let model = WindowsPermissionModel(permissions: permissions, openSettings: environment.openAccessibilitySettings)
        model.onClose = { [weak self] in self?.dismissSurface(restoreFocusTo: nil) }
        present(.permission(model))
    }

    // MARK: Surface

    private func present(_ content: WindowsPanelContent) {
        let panel = panel ?? environment.makePanel()
        self.panel = panel
        self.content = content
        panel.onResignKey = { [weak self] in self?.panelDidResignKey() }
        panel.onApplicationChange = { [weak self] in self?.applicationDidChange() }
        panel.onDisplayChange = { [weak self] in self?.displaysDidChange() }
        // One MONO surface holds the keyboard: whoever had it closes first,
        // and this one closes when someone else takes it.
        focus.acquire(.windowsPicker, owner: .windows) { [weak self] in
            self?.dismissSurface(restoreFocusTo: nil, releaseFocus: false)
        }
        panel.show(content)
        handle?.update(isSurfaceVisible: true)
    }

    private func panelDidResignKey() {
        guard let content else { return }
        // The explanation stays in view while the user is in System
        // Settings. It keeps its place with the arbiter, so that another
        // MONO surface opening still closes it: never two at once.
        if content.staysWhenInactive { return }
        dismissSurface(restoreFocusTo: nil)
    }

    private func applicationDidChange() {
        if case .permission(let model) = content {
            model.refresh()
            syncHandle()
        }
    }

    private func showOverlay(_ frames: [CGRect]) {
        guard !frames.isEmpty else {
            overlay?.hide()
            return
        }
        let overlay = overlay ?? environment.makeOverlay()
        self.overlay = overlay
        overlay.show(frames)
    }

    /// Closes whatever is shown and leaves nothing behind: no overlay, no
    /// keyboard, no pending confirmation.
    ///
    /// - Parameter restoreFocusTo: the application the surface was summoned
    ///   over. The panel never activates MONO, so that application normally
    ///   still has the keyboard; it is activated only if MONO ended up in
    ///   front in its place.
    func dismissSurface(restoreFocusTo pid: pid_t?, releaseFocus: Bool = true) {
        let wasVisible = content != nil
        content = nil
        pickerTarget = nil
        overlay?.hide()
        if wasVisible {
            panel?.hide()
            if releaseFocus { focus.release(.windowsPicker) }
        }
        resolveProfile(.cancelled)
        handle?.update(isSurfaceVisible: false)
        if wasVisible, let pid, pid != environment.system.ownPID,
           environment.system.frontmostApplication()?.pid == environment.system.ownPID {
            environment.system.activate(pid: pid)
        }
    }

    /// The displays changed (one was unplugged while the picker was open).
    func displaysDidChange() {
        if case .picker(let model) = content { model.displaysDidChange() }
    }

    // MARK: Lifetime

    func suspend() {
        isSuspended = true
        dismissSurface(restoreFocusTo: nil)
        releaseWindows()
    }

    func resume() {
        isSuspended = false
        syncHandle()
    }

    /// Stops for good: closes the surfaces, releases the windows, forgets
    /// the history. Idempotent.
    func halt() {
        dismissSurface(restoreFocusTo: nil)
        releaseWindows()
        engine.reset()
        isSuspended = true
    }

    private func releaseWindows() {
        panel?.onResignKey = nil
        panel?.onApplicationChange = nil
        panel?.onDisplayChange = nil
        panel = nil
        overlay = nil
    }

    /// True when nothing of the service is on screen or waiting.
    var isQuiescent: Bool {
        content == nil && panel == nil && overlay == nil && pendingProfile == nil && !focus.holds(.windowsPicker)
    }

    func syncHandle() {
        handle?.update(permission: permissions.currentStatus(of: .accessibility), diagnostics: engine.diagnostics, canUndo: engine.canUndo)
    }
}

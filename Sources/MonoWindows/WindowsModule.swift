// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import MonoCore
import Observation

/// The app shell's window onto Windows: observable status plus commands.
/// It outlives the module instance, which only exists while Windows runs.
///
/// Nothing here exposes a window title or says which application is in
/// front: the handle reports outcomes, counts and timings.
@MainActor
@Observable
public final class WindowsHandle {
    /// The last thing Windows did or declined to do.
    public struct LastOutcome: Equatable, Sendable {
        /// Localisation key of what was asked.
        public let title: String
        public let outcome: PlacementOutcome
    }

    @ObservationIgnored public let settings: WindowsSettings
    @ObservationIgnored private let permissions: any PermissionProviding
    @ObservationIgnored private let openSettings: @MainActor () -> Void
    @ObservationIgnored private weak var service: WindowsService?

    public private(set) var isRunning = false
    /// The Accessibility permission as the system reported it last. Call
    /// `refreshPermission()` to read it again.
    public private(set) var permission: PermissionStatus
    public private(set) var lastOutcome: LastOutcome?
    /// The report of the last profile applied, line by line.
    public private(set) var lastProfileReport: ProfileReport?
    /// Engine timings, for measurements.
    public private(set) var diagnostics = WindowsDiagnostics()
    public private(set) var canUndo = false
    /// The picker, a profile preview or the permission explanation is up.
    public private(set) var isSurfaceVisible = false

    /// Set by the app shell. Asked at every request: the process identifier
    /// of the application whose window to act on when that is not simply the
    /// one in front, `nil` otherwise.
    ///
    /// It exists for one case: an action run from another MONO surface (the
    /// Command palette) must place the window the user came from, never the
    /// palette and never whatever happens to be in front when Return is
    /// pressed. Windows knows nothing of that surface; the adapter that
    /// answers lives in `MonoApp`. MONO's own process is refused as always.
    @ObservationIgnored public var designatedApplication: (@MainActor () -> pid_t?)?

    /// - Parameters:
    ///   - permissions: read for the state shown in the settings; asked only
    ///     by `askSystemForPermission()` and by the explanation panel.
    ///   - openAccessibilitySettings: opens the Accessibility list of System
    ///     Settings. The app shell passes its permission centre's.
    public init(
        settings: WindowsSettings,
        permissions: any PermissionProviding,
        openAccessibilitySettings: @escaping @MainActor () -> Void
    ) {
        self.settings = settings
        self.permissions = permissions
        openSettings = openAccessibilitySettings
        permission = permissions.status(of: .accessibility)
    }

    public var profiles: [WorkProfile] { settings.profiles }

    // MARK: Commands

    /// Shows the layout picker over the window in front.
    @discardableResult
    public func showPicker() -> ActionResult {
        service?.showPicker() ?? .unavailable(reason: "Windows is off")
    }

    @discardableResult
    public func place(_ layout: WindowLayout) -> ActionResult {
        service?.perform(layout) ?? .unavailable(reason: "Windows is off")
    }

    @discardableResult
    public func restore() -> ActionResult {
        service?.restore() ?? .unavailable(reason: "Windows is off")
    }

    @discardableResult
    public func undo() -> ActionResult {
        service?.undo() ?? .unavailable(reason: "Windows is off")
    }

    /// Previews a profile and waits for the user's decision. Nothing moves
    /// before the explicit confirmation in the preview.
    @discardableResult
    public func runProfile(_ id: UUID) async -> ActionResult {
        guard let service else { return .unavailable(reason: "Windows is off") }
        return await service.runProfile(id)
    }

    /// Closes the picker, the profile preview or the explanation.
    public func dismissSurface() {
        service?.dismissSurface(restoreFocusTo: nil)
    }

    // MARK: Permission

    /// Reads the permission from the system now.
    @discardableResult
    public func refreshPermission() -> PermissionStatus {
        let fresh = permissions.currentStatus(of: .accessibility)
        if fresh != permission { permission = fresh }
        return fresh
    }

    /// Shows MONO's explanation, from which the user can let the system
    /// prompt appear. Does nothing while Windows is off.
    public func explainPermission() {
        service?.showPermissionExplanation()
    }

    /// Lets the system's own prompt appear. Only ever called from a control
    /// the user pressed.
    @discardableResult
    public func askSystemForPermission() async -> PermissionStatus {
        let result = await permissions.request(.accessibility)
        if result != permission { permission = result }
        return result
    }

    public func openAccessibilitySettings() {
        openSettings()
    }

    // MARK: For the profile editor

    /// The displays attached now. Empty while Windows is off.
    public func displays() -> [WindowDisplay] {
        service?.engine.currentDisplays() ?? []
    }

    /// Regular applications running now, MONO excluded.
    public func runningApplications() -> [WindowApplication] {
        service?.engine.placeableApplications() ?? []
    }

    /// The application just behind MONO's windows.
    public func frontExternalApplication() -> WindowApplication? {
        service?.engine.frontExternalApplication()
    }

    /// Where an application's front window is now, as something a profile
    /// can store.
    public func capturePlacement(ofBundleID bundleID: String) -> Result<(placement: WindowPlacement, display: DisplayReference), WindowsIssue> {
        guard let service else { return .failure(.noWindow) }
        let result = service.engine.capturePlacement(ofBundleID: bundleID)
        service.syncHandle()
        return result
    }

    // MARK: Module side

    func attach(_ service: WindowsService) {
        self.service = service
        isRunning = true
        refreshPermission()
    }

    func detach() {
        service = nil
        isRunning = false
        isSurfaceVisible = false
        canUndo = false
    }

    func update(permission: PermissionStatus, diagnostics: WindowsDiagnostics, canUndo: Bool) {
        if self.permission != permission { self.permission = permission }
        if self.diagnostics != diagnostics { self.diagnostics = diagnostics }
        if self.canUndo != canUndo { self.canUndo = canUndo }
    }

    func update(isSurfaceVisible: Bool) {
        if self.isSurfaceVisible != isSurfaceVisible { self.isSurfaceVisible = isSurfaceVisible }
    }

    func record(title: String, outcome: PlacementOutcome) {
        lastOutcome = LastOutcome(title: title, outcome: outcome)
    }

    func record(report: ProfileReport) {
        lastProfileReport = report
    }
}

public extension ShortcutID {
    static let showWindowsPicker = ShortcutID("windows.showPicker")
    static let restoreWindow = ShortcutID("windows.restore")
    static let undoWindowPlacement = ShortcutID("windows.undo")
}

/// Windows as a MONO module. Starting it registers the actions and the
/// shortcuts; it asks for nothing and touches no window until the user
/// performs one of them. Stopping it leaves nothing behind.
@MainActor
public final class WindowsModule: MonoModule {
    public enum ActionID {
        public static let showPicker = "windows.showPicker"
        public static let restore = "windows.restore"
        public static let undo = "windows.undo"
        /// Opens MONO's explanation of the Accessibility permission.
        public static let allowAccess = "windows.allowAccess"

        public static func layout(_ layout: WindowLayout) -> String { layout.actionID }
        public static func profile(_ id: UUID) -> String { WorkProfile.actionID(for: id) }
    }

    /// ⌃⌥W. Key code 13 is `kVK_ANSI_W`.
    public static let pickerShortcut = ShortcutDefinition(
        id: .showWindowsPicker, title: "Choose a Layout…", owner: .windows,
        defaultCombo: KeyCombo(keyCode: 13, modifiers: [.control, .option])
    )
    /// ⌃⌥⌫. Key code 51 is `kVK_Delete`.
    public static let restoreShortcut = ShortcutDefinition(
        id: .restoreWindow, title: WindowsEngine.restoreTitle, owner: .windows,
        defaultCombo: KeyCombo(keyCode: 51, modifiers: [.control, .option])
    )
    /// Unassigned by default.
    public static let undoShortcut = ShortcutDefinition(
        id: .undoWindowPlacement, title: WindowsEngine.undoTitle, owner: .windows, defaultCombo: nil
    )

    /// Every shortcut Windows registers, in the order the settings list them.
    public static var shortcuts: [ShortcutDefinition] {
        [pickerShortcut] + WindowLayout.allCases.map(\.shortcut) + [restoreShortcut, undoShortcut]
    }

    private let settings: WindowsSettings
    private let handle: WindowsHandle
    private let makeEnvironment: @MainActor () -> WindowsEnvironment
    /// The running service. Internal so tests can inspect it.
    private(set) var service: WindowsService?
    // Kept until `stop()` so the module removes what it registered itself,
    // whether or not the manager does it as well.
    private var shortcuts: (any ShortcutRegistering)?
    private var actions: ModuleActionRegistry?
    private var focus: KeyboardFocusArbiter?
    private var profileActionIDs: Set<String> = []

    public init(
        settings: WindowsSettings,
        handle: WindowsHandle,
        environment: @escaping @MainActor () -> WindowsEnvironment = { .live() }
    ) {
        self.settings = settings
        self.handle = handle
        makeEnvironment = environment
    }

    public func start(context: ModuleContext) async throws {
        // No permission is read to decide whether to start, and none is
        // asked for: the module is useful to configure without it, and the
        // request belongs to the first placement.
        let service = WindowsService(
            settings: settings,
            environment: makeEnvironment(),
            permissions: context.permissions,
            events: context.events,
            focus: context.focus,
            handle: handle
        )
        self.service = service
        shortcuts = context.shortcuts
        actions = context.actions
        focus = context.focus
        handle.attach(service)
        // Belt and braces: even if `stop()` were skipped, the scope closes
        // the surfaces when the manager cancels it.
        context.scope.onStop { [weak service, weak handle, weak settings] in
            service?.halt()
            handle?.detach()
            settings?.onProfilesChange = nil
        }

        registerShortcuts(context.shortcuts, service: service)
        registerActions(context.actions, service: service)
        syncProfileActions()
        settings.onProfilesChange = { [weak self] in self?.syncProfileActions() }
    }

    public func stop() async {
        settings.onProfilesChange = nil
        for definition in Self.shortcuts { shortcuts?.unregister(definition.id) }
        for id in Self.fixedActionIDs + Array(profileActionIDs) { actions?.unregister(id) }
        profileActionIDs = []
        service?.halt()
        focus?.releaseAll(ownedBy: .windows)
        handle.detach()
        shortcuts = nil
        actions = nil
        focus = nil
        service = nil
    }

    public func suspend() async {
        service?.suspend()
    }

    public func resume() async {
        service?.resume()
    }

    // MARK: Registration

    static var fixedActionIDs: [String] {
        WindowLayout.allCases.map(\.actionID) + [ActionID.showPicker, ActionID.restore, ActionID.undo, ActionID.allowAccess]
    }

    private func registerShortcuts(_ shortcuts: any ShortcutRegistering, service: WindowsService) {
        shortcuts.register(Self.pickerShortcut) { [weak service] in service?.showPicker() }
        for layout in WindowLayout.allCases {
            shortcuts.register(layout.shortcut) { [weak service] in service?.perform(layout) }
        }
        shortcuts.register(Self.restoreShortcut) { [weak service] in service?.restore() }
        shortcuts.register(Self.undoShortcut) { [weak service] in service?.undo() }
    }

    private func registerActions(_ actions: ModuleActionRegistry, service: WindowsService) {
        let off = ActionResult.unavailable(reason: "Windows is off")
        let front: @MainActor () -> ActionAvailability = { [weak service] in
            service?.engine.quickAvailability() ?? .unavailable(reason: "Windows is off")
        }

        actions.register(
            ModuleAction(
                id: ActionID.showPicker, title: "Choose a Layout…",
                subtitle: "Pick where the window in front goes",
                symbolName: "rectangle.3.group", owner: .windows, category: .windows,
                keywords: ["window", "layout", "picker", "snap", "tile", "arrange"], takesKeyboard: true
            ),
            availability: front
        ) { [weak service] in service?.showPicker() ?? off }

        for layout in WindowLayout.allCases {
            let availability: @MainActor () -> ActionAvailability = { [weak service] in
                guard let service else { return .unavailable(reason: "Windows is off") }
                let base = service.engine.quickAvailability()
                if base == .available, layout == .nextDisplay || layout == .previousDisplay,
                   service.engine.currentDisplays().count < 2 {
                    return .unavailable(reason: WindowsIssue.noOtherDisplay.reason)
                }
                return base
            }
            actions.register(
                ModuleAction(
                    id: layout.actionID, title: layout.title, subtitle: "Place the window in front",
                    symbolName: layout.symbolName, owner: .windows, category: .windows, keywords: layout.keywords
                ),
                availability: availability
            ) { [weak service] in service?.perform(layout) ?? off }
        }

        actions.register(
            ModuleAction(
                id: ActionID.restore, title: WindowsEngine.restoreTitle,
                subtitle: "Put the window in front back where it was",
                symbolName: "arrow.uturn.backward.square", owner: .windows, category: .windows,
                keywords: ["window", "restore", "previous", "original", "back"]
            ),
            availability: front
        ) { [weak service] in service?.restore() ?? off }

        actions.register(
            ModuleAction(
                id: ActionID.undo, title: WindowsEngine.undoTitle,
                subtitle: "Revert the last change Windows made",
                symbolName: "arrow.uturn.backward", owner: .windows, category: .windows,
                keywords: ["window", "undo", "revert", "placement"]
            ),
            availability: { [weak service] in
                guard let service else { return .unavailable(reason: "Windows is off") }
                guard service.engine.isTrusted else { return .permissionRequired(.accessibility) }
                return service.engine.canUndo ? .available : .unavailable(reason: WindowsIssue.nothingToUndo.reason)
            }
        ) { [weak service] in service?.undo() ?? off }

        actions.register(
            ModuleAction(
                id: ActionID.allowAccess, title: "Allow MONO to Move Windows…",
                subtitle: "Explains the Accessibility permission and where to grant it",
                symbolName: "accessibility", owner: .windows, category: .windows,
                keywords: ["window", "permission", "accessibility", "allow", "grant", "privacy"], takesKeyboard: true
            ),
            availability: { [weak service] in
                guard let service else { return .unavailable(reason: "Windows is off") }
                return service.engine.isTrusted
                    ? .unavailable(reason: "MONO already has the Accessibility permission")
                    : .available
            }
        ) { [weak service] in
            guard let service else { return off }
            service.showPermissionExplanation()
            return .success()
        }
    }

    /// Keeps exactly one action per profile registered.
    private func syncProfileActions() {
        guard let actions, let service else { return }
        // Never `uniqueKeysWithValues`: it traps on a repeated key, and the
        // profiles come from a preferences file (QA3-53).
        let wanted = Dictionary(settings.profiles.map { ($0.actionID, $0) }, uniquingKeysWith: { first, _ in first })
        for id in profileActionIDs where wanted[id] == nil { actions.unregister(id) }
        for (id, profile) in wanted {
            // Registering again replaces: a renamed profile gets its new title.
            let profileID = profile.id
            actions.register(
                ModuleAction(
                    id: id, title: profile.name, subtitle: "Work profile: preview, then apply",
                    symbolName: "rectangle.3.group.fill", owner: .windows, category: .windows,
                    keywords: ["profile", "workspace", "arrange", "windows", "layout"]
                ),
                availability: { [weak service] in
                    guard let service else { return .unavailable(reason: "Windows is off") }
                    return service.engine.isTrusted ? .available : .permissionRequired(.accessibility)
                }
            ) { [weak service] in
                guard let service else { return .unavailable(reason: "Windows is off") }
                return await service.runProfile(profileID)
            }
        }
        profileActionIDs = Set(wanted.keys)
    }
}

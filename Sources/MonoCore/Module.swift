// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public struct ModuleID: RawRepresentable, Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public var description: String { rawValue }

    public static let island = ModuleID("island")
    public static let clipboard = ModuleID("clipboard")
    public static let command = ModuleID("command")
    public static let windows = ModuleID("windows")
    public static let monitor = ModuleID("monitor")
    public static let shelf = ModuleID("shelf")
    public static let creative = ModuleID("creative")
}

public enum ModuleAvailability: Equatable, Sendable {
    /// Implemented and shippable in this build.
    case available
    /// Not implemented. `iteration` is the roadmap iteration it is planned for.
    case planned(iteration: Int)
}

/// Static description of a module. Cheap to create; holds no live resources.
public struct ModuleDescriptor: Identifiable, Sendable, Equatable {
    public let id: ModuleID
    public let title: String
    public let summary: String
    /// SF Symbol name.
    public let symbolName: String
    public let availability: ModuleAvailability
    /// Modules that must be running before this one starts.
    public let dependencies: [ModuleID]
    /// Without these the module cannot do anything useful and will not start.
    public let requiredPermissions: [PermissionKind]
    /// The module starts without these and degrades the related feature.
    public let optionalPermissions: [PermissionKind]
    public let enabledByDefault: Bool

    public init(
        id: ModuleID,
        title: String,
        summary: String,
        symbolName: String,
        availability: ModuleAvailability,
        dependencies: [ModuleID] = [],
        requiredPermissions: [PermissionKind] = [],
        optionalPermissions: [PermissionKind] = [],
        enabledByDefault: Bool = false
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.symbolName = symbolName
        self.availability = availability
        self.dependencies = dependencies
        self.requiredPermissions = requiredPermissions
        self.optionalPermissions = optionalPermissions
        self.enabledByDefault = enabledByDefault
    }
}

public enum ModuleBlockReason: Equatable, Sendable {
    case missingPermissions([PermissionKind])
    case dependencyNotRunning(ModuleID)
}

public enum ModuleState: Equatable, Sendable {
    /// The module is not implemented in this build.
    case unavailable(plannedIteration: Int)
    /// Implemented, switched off by the user. Nothing is running.
    case disabled
    case starting
    case running
    case stopping
    /// Switched on, but cannot run yet. It starts by itself once unblocked.
    case blocked(ModuleBlockReason)
    /// Switched on, and `start` threw. Nothing is running.
    case failed(message: String)
    /// Started, then paused by the host (system sleep). The instance is alive
    /// but has stopped its timers and sampling until it is resumed.
    case suspended

    public var isRunning: Bool { self == .running }

    /// True when no service, observer, timer or task of the module is alive.
    public var isQuiescent: Bool {
        switch self {
        case .unavailable, .disabled, .blocked, .failed: true
        case .starting, .running, .stopping, .suspended: false
        }
    }
}

/// A unit of functionality with an explicit lifetime.
///
/// Instances are created lazily by the `ModuleManager` the first time the
/// module starts and released when it stops, so a disabled module costs nothing.
@MainActor
public protocol MonoModule: AnyObject {
    /// Bring services up. Throwing leaves the module in `.failed`; anything
    /// registered on `context.scope` before the throw is still torn down.
    func start(context: ModuleContext) async throws
    /// Tear services down. Must be idempotent.
    func stop() async
    /// Pause periodic work (timers, sampling, monitoring) without tearing
    /// down. Called before system sleep. Default: nothing.
    func suspend() async
    /// Undo `suspend`. Default: nothing.
    func resume() async
}

public extension MonoModule {
    func suspend() async {}
    func resume() async {}
}

/// Owns everything a running module must release when it stops.
///
/// Modules register their tasks and observers here instead of tracking them
/// by hand. The manager cancels the scope after `stop()`, so a module that
/// forgets something still ends up quiescent.
@MainActor
public final class ModuleScope {
    private var tasks: [Task<Void, Never>] = []
    private var cleanups: [@MainActor () -> Void] = []
    public private(set) var isCancelled = false

    public init() {}

    /// Number of live registrations. Zero after `cancelAll()`.
    public var activeCount: Int { tasks.count + cleanups.count }

    /// Runs `operation` on the main actor until it returns or the scope is cancelled.
    @discardableResult
    public func task(_ operation: @escaping @MainActor @Sendable () async -> Void) -> Task<Void, Never> {
        let task = Task { @MainActor in await operation() }
        if isCancelled {
            task.cancel()
        } else {
            tasks.append(task)
        }
        return task
    }

    /// Registers teardown work (remove an observer, invalidate a source…).
    /// Runs exactly once, in reverse registration order.
    public func onStop(_ cleanup: @escaping @MainActor () -> Void) {
        if isCancelled {
            cleanup()
        } else {
            cleanups.append(cleanup)
        }
    }

    public func cancelAll() {
        guard !isCancelled else { return }
        isCancelled = true
        for task in tasks { task.cancel() }
        tasks.removeAll()
        let pending = cleanups.reversed()
        cleanups.removeAll()
        for cleanup in pending { cleanup() }
    }
}

/// Everything a module receives from the host. Typed services only: a module
/// never reaches into the app shell or into another module.
@MainActor
public final class ModuleContext {
    public let moduleID: ModuleID
    public let preferences: any PreferencesStoring
    public let permissions: any PermissionProviding
    public let shortcuts: any ShortcutRegistering
    /// Publish and subscribe to events shared between modules.
    public let events: ModuleEventBus
    /// Ask for a transient activity to be shown (on the Island).
    public let activities: ActivityArbiter
    /// Expose actions other parts of MONO can trigger.
    public let actions: ModuleActionRegistry
    /// Take and give back the keyboard, so only one MONO surface holds it.
    public let focus: KeyboardFocusArbiter
    public let scope: ModuleScope

    public init(
        moduleID: ModuleID,
        preferences: any PreferencesStoring,
        permissions: any PermissionProviding,
        shortcuts: any ShortcutRegistering,
        events: ModuleEventBus,
        activities: ActivityArbiter,
        actions: ModuleActionRegistry,
        focus: KeyboardFocusArbiter = KeyboardFocusArbiter(),
        scope: ModuleScope
    ) {
        self.moduleID = moduleID
        self.preferences = preferences
        self.permissions = permissions
        self.shortcuts = shortcuts
        self.events = events
        self.activities = activities
        self.actions = actions
        self.focus = focus
        self.scope = scope
    }
}

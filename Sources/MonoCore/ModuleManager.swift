// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Observation

public struct ModuleStateChange: Sendable, Equatable {
    public let id: ModuleID
    public let state: ModuleState
}

/// Registers modules and drives their lifecycle.
///
/// Rules the manager guarantees:
/// - A module instance exists only between `start` and `stop` (lazy creation).
/// - Lifecycle operations are serialised: toggling quickly cannot interleave
///   a start with a stop.
/// - When a module stops, its scope is cancelled and its shortcuts are
///   unregistered, whatever the module itself did or forgot to do.
/// - A module whose dependency or required permission is missing is `.blocked`,
///   never reported as running, and starts by itself once unblocked.
/// - The user's on/off choice is persisted and survives relaunch.
@MainActor
@Observable
public final class ModuleManager {
    public typealias Factory = @MainActor () -> any MonoModule

    private struct Entry {
        let descriptor: ModuleDescriptor
        let factory: Factory?
        var instance: (any MonoModule)?
        var scope: ModuleScope?
    }

    /// Registration order. Stable, used for display.
    public private(set) var descriptors: [ModuleDescriptor] = []
    public private(set) var states: [ModuleID: ModuleState] = [:]
    /// The user's persisted choice, mirrored here so SwiftUI can observe it.
    public private(set) var enabledFlags: [ModuleID: Bool] = [:]

    @ObservationIgnored private var entries: [ModuleID: Entry] = [:]
    @ObservationIgnored private let preferences: any PreferencesStoring
    @ObservationIgnored private let permissions: any PermissionProviding
    @ObservationIgnored private let shortcuts: any ShortcutRegistering
    @ObservationIgnored private var queueTail: Task<Void, Never>?
    @ObservationIgnored private var observers: [UUID: AsyncStream<ModuleStateChange>.Continuation] = [:]

    /// Inter-module events. Shared by every module this manager runs.
    @ObservationIgnored public let events: ModuleEventBus
    /// Arbitration of transient activities between modules.
    @ObservationIgnored public let activities: ActivityArbiter
    /// Actions exposed by running modules.
    @ObservationIgnored public let actions: ModuleActionRegistry
    /// The one keyboard holder among MONO's surfaces.
    @ObservationIgnored public let focus: KeyboardFocusArbiter

    public init(
        preferences: any PreferencesStoring,
        permissions: any PermissionProviding,
        shortcuts: any ShortcutRegistering,
        events: ModuleEventBus = ModuleEventBus(),
        activities: ActivityArbiter = ActivityArbiter(),
        actions: ModuleActionRegistry = ModuleActionRegistry(),
        focus: KeyboardFocusArbiter = KeyboardFocusArbiter()
    ) {
        self.preferences = preferences
        self.permissions = permissions
        self.shortcuts = shortcuts
        self.events = events
        self.activities = activities
        self.actions = actions
        self.focus = focus
    }

    // MARK: Registration

    /// Registers a module. `factory` is required for available modules and
    /// ignored for planned ones. Nothing is instantiated here.
    public func register(_ descriptor: ModuleDescriptor, factory: Factory? = nil) {
        precondition(entries[descriptor.id] == nil, "Module \(descriptor.id) registered twice")
        switch descriptor.availability {
        case .available:
            precondition(factory != nil, "Available module \(descriptor.id) needs a factory")
            let stored = preferences.bool(forKey: Self.enabledKey(descriptor.id))
            enabledFlags[descriptor.id] = stored ?? descriptor.enabledByDefault
            states[descriptor.id] = .disabled
        case .planned(let iteration):
            enabledFlags[descriptor.id] = false
            states[descriptor.id] = .unavailable(plannedIteration: iteration)
        }
        entries[descriptor.id] = Entry(descriptor: descriptor, factory: factory)
        descriptors.append(descriptor)
    }

    // MARK: Queries

    public func descriptor(for id: ModuleID) -> ModuleDescriptor? { entries[id]?.descriptor }

    public func state(of id: ModuleID) -> ModuleState {
        states[id] ?? .disabled
    }

    /// The user's choice. Always `false` for modules that are not implemented.
    public func isEnabled(_ id: ModuleID) -> Bool { enabledFlags[id] ?? false }

    /// True while an instance of the module is alive. Exposed for diagnostics and tests.
    public func hasLiveInstance(_ id: ModuleID) -> Bool { entries[id]?.instance != nil }

    /// A stream of every state transition. Each call returns an independent stream.
    public func stateChanges() -> AsyncStream<ModuleStateChange> {
        let token = UUID()
        return AsyncStream { continuation in
            self.observers[token] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor in self?.observers[token] = nil }
            }
        }
    }

    // MARK: Lifecycle

    /// Starts every module the user has enabled. Call once at launch.
    public func startEnabledModules() async {
        await enqueue { [self] in
            for descriptor in descriptors where isEnabled(descriptor.id) {
                await startIfPossible(descriptor.id)
            }
        }
    }

    /// Persists the user's choice and applies it. Enabling a module also
    /// enables the modules it depends on; disabling one stops its dependents
    /// (they stay enabled and resume when the dependency returns).
    public func setEnabled(_ id: ModuleID, _ enabled: Bool) async {
        await enqueue { [self] in
            guard let entry = entries[id], entry.descriptor.availability == .available else { return }
            if enabled {
                for dependency in entry.descriptor.dependencies {
                    if entries[dependency]?.descriptor.availability == .available {
                        persistEnabled(dependency, true)
                    }
                }
                persistEnabled(id, true)
                await startIfPossible(id)
            } else {
                persistEnabled(id, false)
                await stop(id, resulting: .disabled)
            }
        }
    }

    /// Re-checks blocked modules. Call when permissions may have changed.
    public func reevaluateBlockedModules() async {
        await enqueue { [self] in
            for descriptor in descriptors {
                if case .blocked = state(of: descriptor.id) {
                    await startIfPossible(descriptor.id)
                }
            }
        }
    }

    /// Stops everything, in reverse registration order. Call before quitting.
    /// The user's choices are kept; only live state is torn down.
    public func stopAll() async {
        await enqueue { [self] in
            for descriptor in descriptors.reversed() where descriptor.availability == .available {
                await stop(descriptor.id, resulting: .disabled, cascadeAsBlocked: false)
            }
        }
    }

    // MARK: Suspension

    /// Pauses every running module (system sleep). Modules keep their
    /// instance and state; they stop periodic work until `resumeAll()`.
    public func suspendAll() async {
        await enqueue { [self] in
            events.publish(SystemWillSuspendEvent())
            for descriptor in descriptors.reversed() where state(of: descriptor.id) == .running {
                await entries[descriptor.id]?.instance?.suspend()
                setState(descriptor.id, .suspended)
            }
        }
    }

    public func resumeAll() async {
        await enqueue { [self] in
            for descriptor in descriptors where state(of: descriptor.id) == .suspended {
                await entries[descriptor.id]?.instance?.resume()
                setState(descriptor.id, .running)
            }
            events.publish(SystemDidResumeEvent())
        }
    }

    // MARK: Internals

    /// Everything a module may have left in shared services. Runs on every
    /// stop and on a failed start, whatever the module itself cleaned up.
    private func releaseSharedResources(of id: ModuleID) {
        shortcuts.unregisterAll(ownedBy: id)
        events.cancelAll(ownedBy: id)
        activities.cancelAll(from: id)
        actions.unregisterAll(ownedBy: id)
        focus.releaseAll(ownedBy: id)
    }

    private static func enabledKey(_ id: ModuleID) -> String { "module.\(id.rawValue).enabled" }

    private func persistEnabled(_ id: ModuleID, _ enabled: Bool) {
        preferences.set(enabled, forKey: Self.enabledKey(id))
        enabledFlags[id] = enabled
    }

    private func enqueue(_ operation: @escaping @MainActor () async -> Void) async {
        let previous = queueTail
        let task = Task { @MainActor in
            await previous?.value
            await operation()
        }
        queueTail = task
        await task.value
    }

    private func setState(_ id: ModuleID, _ state: ModuleState) {
        guard states[id] != state else { return }
        states[id] = state
        MonoLog.lifecycle.info("module \(id.rawValue, privacy: .public) → \(String(describing: state), privacy: .public)")
        let change = ModuleStateChange(id: id, state: state)
        for continuation in observers.values { continuation.yield(change) }
    }

    private func startIfPossible(_ id: ModuleID) async {
        guard let entry = entries[id],
              entry.descriptor.availability == .available,
              let factory = entry.factory,
              isEnabled(id),
              entry.instance == nil
        else { return }

        for dependency in entry.descriptor.dependencies {
            guard entries[dependency]?.descriptor.availability == .available, isEnabled(dependency) else {
                setState(id, .blocked(.dependencyNotRunning(dependency)))
                return
            }
            await startIfPossible(dependency)
            guard state(of: dependency).isRunning || state(of: dependency) == .suspended else {
                setState(id, .blocked(.dependencyNotRunning(dependency)))
                return
            }
        }

        let missing = permissions.missing(from: entry.descriptor.requiredPermissions)
        guard missing.isEmpty else {
            setState(id, .blocked(.missingPermissions(missing)))
            return
        }

        setState(id, .starting)
        let scope = ModuleScope()
        let instance = factory()
        let context = ModuleContext(
            moduleID: id,
            preferences: preferences,
            permissions: permissions,
            shortcuts: shortcuts,
            events: events,
            activities: activities,
            actions: actions,
            focus: focus,
            scope: scope
        )
        do {
            try await instance.start(context: context)
            entries[id]?.instance = instance
            entries[id]?.scope = scope
            setState(id, .running)
        } catch {
            await instance.stop()
            scope.cancelAll()
            releaseSharedResources(of: id)
            let message = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            MonoLog.lifecycle.error("module \(id.rawValue, privacy: .public) failed to start: \(message, privacy: .public)")
            setState(id, .failed(message: message))
            return
        }

        // Resume dependents that were waiting for this module.
        for descriptor in descriptors where descriptor.dependencies.contains(id) {
            if state(of: descriptor.id) == .blocked(.dependencyNotRunning(id)) {
                await startIfPossible(descriptor.id)
            }
        }
    }

    private func stop(_ id: ModuleID, resulting state: ModuleState, cascadeAsBlocked: Bool = true) async {
        guard let entry = entries[id], entry.descriptor.availability == .available else { return }

        // Dependents go down first.
        for descriptor in descriptors where descriptor.dependencies.contains(id) {
            guard descriptor.availability == .available else { continue }
            let dependentState: ModuleState = cascadeAsBlocked && isEnabled(descriptor.id)
                ? .blocked(.dependencyNotRunning(id))
                : .disabled
            await stop(descriptor.id, resulting: dependentState, cascadeAsBlocked: cascadeAsBlocked)
        }

        if let instance = entry.instance {
            setState(id, .stopping)
            await instance.stop()
            entries[id]?.scope?.cancelAll()
            releaseSharedResources(of: id)
            entries[id]?.instance = nil
            entries[id]?.scope = nil
        }
        setState(id, state)
    }
}

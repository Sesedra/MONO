// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
@testable import MonoCore

@MainActor
final class FakePermissions: PermissionProviding {
    var statuses: [PermissionKind: PermissionStatus] = [:]
    func status(of kind: PermissionKind) -> PermissionStatus { statuses[kind] ?? .notDetermined }
}

@MainActor
final class FakeShortcuts: ShortcutRegistering {
    private(set) var registered: [ShortcutID: ShortcutDefinition] = [:]
    private(set) var unregisterAllCalls: [ModuleID] = []

    func register(_ definition: ShortcutDefinition, handler: @escaping @MainActor () -> Void) {
        registered[definition.id] = definition
    }

    func unregister(_ id: ShortcutID) { registered[id] = nil }

    func unregisterAll(ownedBy owner: ModuleID) {
        unregisterAllCalls.append(owner)
        registered = registered.filter { $0.value.owner != owner }
    }
}

struct FakeStartError: LocalizedError {
    var errorDescription: String? { "the service refused to start" }
}

/// Records everything the manager does to it.
@MainActor
final class Probe {
    var created = 0
    var started = 0
    var stopped = 0
    var cleanedUp = 0
    var taskWasCancelled = false
    var shouldFail = false
    var startDelay: Duration?
}

@MainActor
final class FakeModule: MonoModule {
    let probe: Probe
    let shortcut: ShortcutDefinition?

    init(probe: Probe, shortcut: ShortcutDefinition? = nil) {
        self.probe = probe
        self.shortcut = shortcut
        probe.created += 1
    }

    func start(context: ModuleContext) async throws {
        let probe = probe
        context.scope.onStop { probe.cleanedUp += 1 }
        context.scope.task {
            try? await Task.sleep(for: .seconds(3600))
            if Task.isCancelled { probe.taskWasCancelled = true }
        }
        if let shortcut { context.shortcuts.register(shortcut) {} }
        if let delay = probe.startDelay { try? await Task.sleep(for: delay) }
        if probe.shouldFail { throw FakeStartError() }
        probe.started += 1
    }

    func stop() async { probe.stopped += 1 }
}

extension ModuleDescriptor {
    static func test(
        _ id: String,
        availability: ModuleAvailability = .available,
        dependencies: [ModuleID] = [],
        required: [PermissionKind] = [],
        enabledByDefault: Bool = false
    ) -> ModuleDescriptor {
        ModuleDescriptor(
            id: ModuleID(id), title: id, summary: "", symbolName: "square",
            availability: availability, dependencies: dependencies,
            requiredPermissions: required, enabledByDefault: enabledByDefault
        )
    }
}

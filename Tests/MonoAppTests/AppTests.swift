// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCommand
import MonoCore
import MonoDesignSystem
import MonoIsland
import MonoPermissions
import MonoShortcuts
import MonoStorage
import Testing
@testable import MonoApp

// MARK: - Doubles

struct StubProbe: PermissionProbing {
    func status(of kind: PermissionKind) -> PermissionStatus { .notDetermined }
}

@MainActor
final class StubBackend: HotKeyBackend {
    private(set) var live: [HotKeyToken: KeyCombo] = [:]
    private var next: UInt32 = 1

    func register(_ combo: KeyCombo, handler: @escaping @MainActor () -> Void) -> HotKeyToken? {
        let token = HotKeyToken(rawValue: next)
        next += 1
        live[token] = combo
        return token
    }

    func unregister(_ token: HotKeyToken) { live[token] = nil }
}

@MainActor
final class StubPower: PowerSourceProviding {
    var current = BatteryState(hasBattery: true, level: 50, isCharging: false, isCharged: false, isPluggedIn: false)
    private(set) var isStarted = false
    func start(onChange: @escaping @MainActor (BatteryState) -> Void) { isStarted = true }
    func stop() { isStarted = false }
}

@MainActor
final class StubLoginItem: LoginItemControlling {
    var status: LoginItemStatus = .disabled
    var error: (any Error)?

    func setEnabled(_ enabled: Bool) throws {
        if let error { throw error }
        status = enabled ? .enabled : .disabled
    }
}

struct StubError: LocalizedError {
    var errorDescription: String? { "not allowed" }
}

@MainActor
struct Harness {
    let preferences: any PreferencesStoring
    let backend = StubBackend()
    let power = StubPower()
    let loginItem = StubLoginItem()

    init(preferences: any PreferencesStoring = InMemoryPreferences()) {
        self.preferences = preferences
    }

    func makeServices() -> AppServices {
        let power = power
        return AppServices(
            info: AppInfo(),
            preferences: preferences,
            permissionProbe: StubProbe(),
            hotKeyBackend: backend,
            loginItem: loginItem,
            islandEnvironment: {
                IslandEnvironment(
                    screens: { [ScreenDescriptor(
                        id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                        visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 876), isPrimary: true
                    )] },
                    power: power,
                    sampler: SystemSampler(),
                    presentsPanel: false,
                    observesSystemEvents: false
                )
            },
            permissionRequester: WiringRequester(),
            openPermissionSettings: { _ in },
            commandEnvironment: { InertEnvironments.command() },
            windowsEnvironment: { InertEnvironments.windows() }
        )
    }
}

// MARK: - Tests

@MainActor
@Suite("App wiring")
struct AppServicesTests {
    // Adapted in iteration 03, wave 2: Command and Windows are implemented.
    @Test("every module of the catalog is registered and exists; Island and Command are on by default")
    func registration() {
        let services = Harness().makeServices()
        #expect(services.modules.descriptors.map(\.id) == ModuleCatalog.all.map(\.id))
        for id in ModuleCatalog.all.map(\.id) {
            #expect(services.modules.state(of: id) == .disabled, "\(id): nothing runs before the modules are started")
        }
        #expect(services.modules.isEnabled(.island) && services.modules.isEnabled(.command))
        for id in [ModuleID.clipboard, .windows, .monitor, .shelf, .creative] {
            #expect(!services.modules.isEnabled(id), "\(id) waits for the user")
        }
    }

    @Test("the Island starts by default and registers its shortcut")
    func islandStarts() async {
        let harness = Harness()
        let services = harness.makeServices()
        await services.modules.startEnabledModules()

        #expect(services.modules.state(of: .island) == .running)
        #expect(services.island.isRunning)
        #expect(services.island.state == .compact)
        #expect(services.island.battery?.level == 50)
        #expect(harness.power.isStarted)
        // Adapted in wave 2: Command is on by default, with a shortcut of its own.
        #expect(services.shortcuts.bindings.map(\.id) == [.toggleIsland, .showCommandPalette])
        #expect(harness.backend.live.count == 2)
    }

    @Test("disabling the Island stops its services and removes its shortcut; enabling restores both")
    func islandToggle() async {
        let harness = Harness()
        let services = harness.makeServices()
        await services.modules.startEnabledModules()

        await services.modules.setEnabled(.island, false)
        #expect(services.modules.state(of: .island) == .disabled)
        #expect(!services.island.isRunning)
        #expect(services.island.state == .disabled)
        #expect(!harness.power.isStarted)
        // Adapted in wave 2: what is left is Command's, which keeps running.
        #expect(services.shortcuts.bindings.map(\.id) == [.showCommandPalette])
        #expect(harness.backend.live.count == 1)
        #expect(!services.modules.hasLiveInstance(.island))
        #expect(services.modules.state(of: .command) == .running)

        await services.modules.setEnabled(.island, true)
        #expect(services.island.isRunning)
        #expect(harness.power.isStarted)
        #expect(harness.backend.live.count == 2)
    }

    @Test("the Island's on/off choice survives a relaunch")
    func islandChoicePersists() async {
        let harness = Harness()
        let first = harness.makeServices()
        await first.modules.startEnabledModules()
        await first.modules.setEnabled(.island, false)

        let second = harness.makeServices()
        await second.modules.startEnabledModules()
        #expect(!second.modules.isEnabled(.island))
        #expect(!second.island.isRunning)
    }

    @Test("commands on a stopped Island do nothing")
    func commandsWhenStopped() {
        let services = Harness().makeServices()
        services.island.toggleExpanded()
        services.island.dismiss()
        services.island.restore()
        #expect(services.island.state == .disabled)
    }

    @Test("app and module shortcuts coexist; quitting the module leaves the app's")
    func shortcuts() async {
        let harness = Harness()
        let services = harness.makeServices()
        services.shortcuts.register(AppServices.openControlShortcut) {}
        await services.modules.startEnabledModules()
        #expect(services.shortcuts.bindings.map(\.id) == [.openControl, .toggleIsland, .showCommandPalette])
        #expect(services.shortcuts.bindings.allSatisfy { $0.status == .active })

        await services.modules.stopAll()
        #expect(services.shortcuts.bindings.map(\.id) == [.openControl])
    }

    @Test("erasing local data clears every stored preference")
    func erase() async throws {
        let harness = Harness()
        let services = harness.makeServices()
        services.settings.appearance = .dark
        services.islandSettings.openTrigger = .click
        await services.modules.setEnabled(.island, false)
        #expect(!harness.preferences.allKeys().isEmpty)

        harness.preferences.removeAll()
        #expect(harness.preferences.allKeys().isEmpty)
        #expect(AppSettings(store: harness.preferences).appearance == .system)
    }
}

@MainActor
@Suite("App settings")
struct AppSettingsTests {
    @Test("defaults are sensible on first launch")
    func defaults() {
        let settings = AppSettings(store: InMemoryPreferences())
        #expect(settings.appearance == .system)
        #expect(settings.motion == .system)
        #expect(settings.transparency == .system)
        #expect(settings.showMenuBarIcon)
        #expect(settings.language == .system)
        #expect(!settings.hasCompletedOnboarding)
    }

    @Test("every setting persists to disk and is restored after a relaunch")
    func persistence() throws {
        let suite = "studio.sedra.mono.tests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }

        let first = AppSettings(store: try #require(UserDefaultsPreferences(suiteName: suite)))
        first.appearance = .dark
        first.motion = .reduced
        first.transparency = .reduced
        first.showMenuBarIcon = false
        first.language = .french
        first.hasCompletedOnboarding = true

        let second = AppSettings(store: try #require(UserDefaultsPreferences(suiteName: suite)))
        #expect(second.appearance == .dark)
        #expect(second.motion == .reduced)
        #expect(second.transparency == .reduced)
        #expect(!second.showMenuBarIcon)
        #expect(second.language == .french)
        #expect(second.hasCompletedOnboarding)
    }

    @Test("appearance maps to the right AppKit appearance")
    func appearance() {
        #expect(AppAppearance.system.nsAppearance == nil)
        #expect(AppAppearance.light.nsAppearance?.name == .aqua)
        #expect(AppAppearance.dark.nsAppearance?.name == .darkAqua)
    }

    @Test("the language preference writes the per-app override and removes it for System")
    func language() throws {
        let suite = "studio.sedra.mono.tests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))

        LanguageApplier.apply(.french, to: defaults)
        #expect(defaults.persistentDomain(forName: suite)?["AppleLanguages"] as? [String] == ["fr"])
        LanguageApplier.apply(.english, to: defaults)
        #expect(defaults.persistentDomain(forName: suite)?["AppleLanguages"] as? [String] == ["en"])
        LanguageApplier.apply(.system, to: defaults)
        #expect(defaults.persistentDomain(forName: suite)?["AppleLanguages"] == nil)
    }
}

@MainActor
@Suite("Launch at login")
struct LoginItemTests {
    @Test("the toggle reflects the system, not a stored copy")
    func reflectsSystem() {
        let stub = StubLoginItem()
        let model = LoginItemModel(controller: stub)
        #expect(!model.isOn)

        model.setEnabled(true)
        #expect(model.isOn)
        #expect(model.lastError == nil)

        stub.status = .disabled
        model.refresh()
        #expect(!model.isOn)
    }

    @Test("a failure is surfaced and the toggle stays truthful")
    func failure() {
        let stub = StubLoginItem()
        stub.error = StubError()
        let model = LoginItemModel(controller: stub)
        model.setEnabled(true)
        #expect(!model.isOn)
        #expect(model.lastError == "not allowed")
    }

    @Test("'requires approval' shows as on, so the user is sent to approve it")
    func requiresApproval() {
        let stub = StubLoginItem()
        stub.status = .requiresApproval
        #expect(LoginItemModel(controller: stub).isOn)
    }

    @Test("outside an app bundle the feature reports itself unavailable")
    func unbundled() {
        let item = SystemLoginItem(isBundled: false)
        #expect(item.status == .unavailable)
        #expect(throws: LoginItemError.self) { try item.setEnabled(true) }
    }
}

@MainActor
@Suite("MONO Control structure")
struct SettingsSectionTests {
    @Test("the sidebar has the fifteen sections, each exactly once")
    func sections() {
        let expected = ["general", "appearance", "island", "clipboard", "command", "windows", "monitor",
                        "shelf", "creative", "shortcuts", "permissions", "privacy", "connections", "updates", "about"]
        #expect(SettingsSection.allCases.map(\.rawValue) == expected)
        let grouped = SettingsSection.groups.flatMap(\.sections)
        #expect(grouped.count == 15)
        #expect(Set(grouped).count == 15)
    }

    @Test("no section is marked as planned, and every module has one")
    func planned() {
        #expect(SettingsSection.allCases.allSatisfy { !$0.isPlanned })
        #expect(Set(SettingsSection.allCases.compactMap { $0.moduleDescriptor?.id }) == Set(ModuleCatalog.all.map(\.id)))
    }

    @Test("search filters the sidebar")
    func search() {
        let navigation = SettingsNavigation()
        #expect(SettingsSection.allCases.allSatisfy(navigation.matches))
        navigation.searchText = "isl"
        #expect(SettingsSection.allCases.filter(navigation.matches) == [.island])
        navigation.searchText = "  "
        #expect(SettingsSection.allCases.allSatisfy(navigation.matches))
    }

    @Test("onboarding has five steps and only the middle three can be skipped")
    func onboarding() {
        #expect(OnboardingStep.allCases.count == 5)
        #expect(OnboardingStep.allCases.filter(\.isOptional) == [.home, .modules, .connections])
    }
}

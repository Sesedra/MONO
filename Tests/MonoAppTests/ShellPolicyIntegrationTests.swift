// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoClipboard
import MonoCommand
import MonoCore
import MonoIsland
import MonoShortcuts
import MonoStorage
import MonoWindows
import Testing
@testable import MonoApp

// Iteration 03, wave 2. What the application shell decides around the two
// new modules: what a `mono://` URL may do, the measurement commands, what
// an upgrade from 0.2.0 finds, and the defects of the registry closed here.

@MainActor
@Suite("Integration · the mono:// gate, with every action registered")
struct URLGateIntegrationTests {
    private func command(_ text: String) -> MonoURLCommand? {
        URL(string: text).flatMap(MonoURLCommand.parse)
    }

    @Test("every registered action, the five modules' and the shell's: held back exactly when the rule says so")
    func everyAction() async throws {
        let rig = WiringRig()
        await rig.start(clipboard: true, windows: true, accessibility: true)
        let profile = try #require(rig.services.windowsSettings.addProfile(named: "Work"))
        rig.services.windowsSettings.addAssignment(to: profile.id, bundleID: "com.example.editor")
        let lookup = rig.actions.action

        var owners: Set<String> = []
        var held: [String] = []
        var free: [String] = []
        for action in rig.actions.actions {
            owners.insert(action.owner?.rawValue ?? "shell")
            guard let parsed = command("mono://action/\(action.id)") else {
                // The parser accepts letters, digits and dots: a profile's
                // identifier (a UUID, with hyphens) is not reachable at all.
                #expect(action.id.hasPrefix(WorkProfile.actionPrefix), "\(action.id) cannot be written as a URL")
                continue
            }
            let turnsOnAnOffByDefaultModule = ShellActionID.moduleEnabled(by: action.id)
                .map { id in ModuleCatalog.all.first { $0.id == id }?.enabledByDefault != true } ?? false
            let expected = action.affectsPrivacy || action.isDestructive || action.takesKeyboard
                || turnsOnAnOffByDefaultModule || action.owner == .windows
            #expect(parsed.needsUserPresence(action: lookup) == expected, "\(action.id)")
            if expected {
                held.append(action.id)
                // Where the user can do it by hand: the module's own pane.
                #expect(parsed.settingsSectionForConsent(action: lookup) != nil, "\(action.id)")
            } else {
                free.append(action.id)
            }
        }
        #expect(owners == ["shell", "island", "clipboard", "command", "windows"])

        // Named, so that a change of metadata that opens one of these is seen.
        let mustBeHeld = [
            "windows.leftHalf", "windows.maximise", "windows.nextDisplay", "windows.showPicker", "windows.restore",
            "windows.undo", "windows.allowAccess", "clipboard.clear", "clipboard.resume", "clipboard.togglePause",
            "app.module.clipboard.enable", "app.module.windows.enable",
            // QA3-60: they raise a surface that takes the keyboard.
            "command.show", "command.toggle", "clipboard.showHistory",
        ]
        for id in mustBeHeld { #expect(held.contains(id), "\(id) must need the person at the Mac") }
        for layout in WindowLayout.allCases { #expect(held.contains(layout.actionID), "\(layout.actionID)") }
        let mustBeFree = [
            "island.toggle", "island.open", "clipboard.pause",
            "app.openControl", "app.settings.command", "app.settings.windows", "app.module.command.enable",
            "app.module.command.disable", "app.module.windows.disable",
        ]
        for id in mustBeFree { #expect(free.contains(id), "\(id) stays automatable") }

        for id in ["windows.leftHalf", "windows.showPicker", "windows.allowAccess", "app.module.windows.enable"] {
            #expect(command("mono://action/\(id)")?.settingsSectionForConsent(action: lookup) == .windows, "\(id)")
        }
        #expect(command("mono://module/windows/on")?.needsUserPresence(action: lookup) == true)
        #expect(command("mono://module/command/on")?.needsUserPresence(action: lookup) == false, "Command is on by default")
        #expect(command("mono://action/\(WorkProfile.actionID(for: profile.id))") == nil)
        await rig.finish()
    }

    @Test("with Windows off there is nothing to hold back: its actions do not exist, and running one does nothing")
    func windowsOff() async {
        let rig = WiringRig()
        await rig.start()
        #expect(command("mono://action/windows.leftHalf")?.needsUserPresence(action: rig.actions.action) == false)
        if case .unavailable = await rig.actions.run("windows.leftHalf") {} else { Issue.record("expected unavailable") }
        #expect(rig.system.messageCount == 0)
        await rig.finish()
    }

    @Test("the measurement commands are recognised, bounded, and are not something a user consents to")
    func measurementCommands() {
        #expect(command("mono://diagnostics/command") == .commandDiagnostics)
        #expect(command("mono://diagnostics/windows") == .windowsDiagnostics(count: 20))
        #expect(command("mono://diagnostics/windows?count=50") == .windowsDiagnostics(count: 50))
        #expect(command("mono://diagnostics/windows?count=0") == .windowsDiagnostics(count: 0))
        #expect(command("mono://diagnostics/windows?count=-4") == .windowsDiagnostics(count: 0))
        #expect(command("mono://diagnostics/windows?count=999999999") == .windowsDiagnostics(count: 200))
        #expect(command("mono://diagnostics/windows?count=lots") == .windowsDiagnostics(count: 20))
        #expect(command("mono://diagnostics/windows/extra") == nil)
        #expect(command("mono://diagnostics/unknown") == nil)

        for text in ["mono://diagnostics/command", "mono://diagnostics/windows?count=3"] {
            let parsed = command(text)!
            #expect(parsed.isMeasurement, "\(text)")
            #expect(!parsed.needsUserPresence(action: { _ in nil }), "ignored, not routed to a consent pane")
        }
        #expect(command("mono://diagnostics/latency")?.isMeasurement == false, "reading a figure opens nothing")
        #expect(command("mono://action/island.toggle")?.isMeasurement == false)
        // Logged by their shape.
        #expect(command("mono://diagnostics/command")?.logDescription == "diagnostics/command")
        #expect(command("mono://diagnostics/windows?count=7&x=<script>")?.logDescription == "diagnostics/windows (7)")
        // The test process was not launched for automation: `AppController.handle` would ignore both.
        #expect(!MonoURLCommand.isAutomationTrusted())
    }
}

@MainActor
@Suite("Integration · measurements for the lead")
struct MeasurementIntegrationTests {
    @Test("Windows without the permission: every request is a refusal, said plainly, and no application is asked anything")
    func windowsWithoutPermission() async {
        let rig = WiringRig()
        await rig.start(windows: true)
        let line = MeasurementCommands.windows(rig.services, count: 12)
        #expect(line.contains("Accessibility NOT granted"))
        #expect(line.contains("requested 12") && line.contains("permission required 12") && line.contains("success 0"))
        #expect(line.contains("refused before a window 12"))
        #expect(line.contains("reached a window 0"))
        #expect(rig.system.messageCount == 0 && rig.system.writeCount == 0)
        #expect(rig.requester.requests.isEmpty, "measuring never lets the system prompt appear")
        #expect(!rig.windowsPanel.isVisible && rig.focus.holder == nil, "the explanation it raised is dismissed")
        await rig.finish()
    }

    @Test("Windows with the permission: the placements are counted and timed, and the line names no application")
    func windowsWithPermission() async {
        let rig = WiringRig()
        await rig.start(windows: true, accessibility: true)
        let line = MeasurementCommands.windows(rig.services, count: 6)
        #expect(line.contains("Accessibility granted") && line.contains("success 6") && line.contains("reached a window 6"))
        #expect(rig.editorWindow.writes > 0 && rig.browserWindow.writes == 0)
        for forbidden in ["Editor", "com.example", "editor", "Left", "Right"] { #expect(!line.contains(forbidden), "\(forbidden)") }
        #expect(MeasurementCommands.windows(rig.services, count: 1).contains("reached a window 7"), "figures are since the module started")
        await rig.modules.setEnabled(.windows, false)
        #expect(MeasurementCommands.windows(rig.services, count: 3) == "windows diagnostics: Windows is off")
        await rig.finish()
    }

    @Test("Command: opening time, one figure and one row count per fixed query, and not one of the queries in the line")
    func command() async {
        let rig = WiringRig()
        await rig.start(clipboard: true)
        let line = await MeasurementCommands.command(rig.services)
        let count = MeasurementCommands.commandQueries.count
        #expect(line.hasPrefix("command diagnostics: applications 2, opening "))
        #expect(line.contains("queries \(count) of \(count)"))
        #expect(line.contains("search ms [") && line.contains("rows ["))
        for query in MeasurementCommands.commandQueries where query.count >= 4 {
            #expect(!line.contains(query), "\(query)")
        }
        // Nothing was activated, and the palette is closed again.
        #expect(!rig.commandPanel.isVisible && rig.focus.holder == nil)
        #expect(rig.workspace.openedApplications.isEmpty && rig.workspace.openedFiles.isEmpty)
        #expect(rig.commandPasteboard.written.isEmpty)
        #expect(rig.services.command.usage.recentCount == 0, "measuring is not using")

        await rig.modules.setEnabled(.command, false)
        #expect(await MeasurementCommands.command(rig.services) == "command diagnostics: Command is off")
        await rig.finish()
    }

    @Test("the fixed queries are harmless: short words and two sums, nothing that names a person or a path")
    func queries() {
        let queries = MeasurementCommands.commandQueries
        #expect(queries.count >= 10)
        #expect(queries.allSatisfy { $0.count <= 12 && !$0.contains("/") && !$0.contains("~") && !$0.contains("@") })
    }
}

@MainActor
@Suite("Integration · upgrading from 0.2.0")
struct UpgradeIntegrationTests {
    /// What a 0.2.0 build had written for someone who used it: the Island
    /// tuned, Clipboard turned on and configured, a custom shortcut, the
    /// tour completed. Under the same `mono.` prefix, in a throwaway domain.
    static func values() -> [String: Any] {
        [
            "module.island.enabled": true,
            "module.clipboard.enabled": true,
            "app.appearance": "dark",
            "app.language": "fr",
            "app.motion": "reduced",
            "app.transparency": "system",
            "app.showMenuBarIcon": true,
            "app.hasCompletedOnboarding": true,
            "island.displayMode": "floating",
            "island.openTrigger": "click",
            "island.restingStyle": "minimal",
            "island.density": "compact",
            "island.hoverDelayMilliseconds": 250,
            "island.activityDuration": 4.0,
            "island.isSilent": false,
            "island.showsPowerActivity": false,
            "island.screenPreference": "automatic",
            "island.widgetOrder": try! JSONEncoder().encode(["nowPlaying", "battery", "clipboard", "calendar", "system"]),
            "island.disabledWidgets": try! JSONEncoder().encode(["system"]),
            "clipboard.paused": false,
            "clipboard.maxItems": 200,
            "clipboard.maxAgeDays": 7,
            "clipboard.maxImageMegabytes": 4,
            "clipboard.capturesImages": false,
            "clipboard.filtersSensitiveContent": true,
            "clipboard.showsPreviewOnIsland": false,
            "clipboard.showsIslandFeedback": false,
            "clipboard.excludedApps": "com.example.vault\ncom.example.bank",
            "shortcut.island.toggle": "34:6144",
            "shortcut.clipboard.showHistory": "none",
        ]
    }

    private func legacyStore(_ values: [String: Any]) -> (UserDefaults, UserDefaultsPreferences, cleanup: () -> Void) {
        let suite = "studio.sedra.mono.wiring.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        for (key, value) in values { defaults.set(value, forKey: "mono." + key) }
        return (defaults, UserDefaultsPreferences(defaults: defaults), { defaults.removePersistentDomain(forName: suite) })
    }

    private func same(_ left: Any?, _ right: Any) -> Bool {
        (left as? NSObject)?.isEqual(right) ?? false
    }

    @Test("Command is on, Windows is off, Clipboard is as it was, and every preference 0.2.0 wrote is still there, unchanged")
    func upgrade() async {
        let written = Self.values()
        let (defaults, store, cleanup) = legacyStore(written)
        defer { cleanup() }
        let rig = WiringRig(preferences: store)
        await rig.start()

        #expect(rig.modules.state(of: .command) == .running, "new, on by default (D17)")
        #expect(rig.modules.state(of: .windows) == .disabled, "new, off until asked for")
        #expect(rig.modules.state(of: .clipboard) == .running, "the user had turned it on")
        #expect(rig.modules.state(of: .island) == .running)

        // The settings mean what they meant.
        #expect(rig.services.settings.appearance == .dark && rig.services.settings.language == .french)
        #expect(rig.services.settings.hasCompletedOnboarding)
        #expect(OnboardingJournal(settings: rig.services.settings).stepAtLaunch == nil, "the tour is not shown again")
        #expect(rig.services.islandSettings.displayMode == .floating && rig.services.islandSettings.openTrigger == .click)
        #expect(rig.services.islandSettings.disabledWidgets == [.system])
        #expect(rig.services.clipboardSettings.maxItems == 200 && !rig.services.clipboardSettings.capturesImages)
        #expect(rig.services.clipboardSettings.excludedBundleIDs.contains("com.example.vault"))
        // The shortcuts the user chose, and the one they removed.
        let bindings = rig.services.shortcuts.bindings
        #expect(bindings.first { $0.id == .toggleIsland }?.combo == KeyCombo(keyCode: 34, modifiers: .init(rawValue: 6144)))
        #expect(bindings.first { $0.id == .showClipboardHistory }?.combo == nil)
        // The new module's shortcut is live beside them.
        #expect(bindings.first { $0.id == .showCommandPalette }?.status == .active)

        // Used for a while: palette opened, a command run, a module toggled.
        rig.services.command.show()
        rig.services.command.hide()
        _ = await rig.actions.run("island.toggle")
        await rig.modules.stopAll()

        for (key, value) in written {
            #expect(same(defaults.object(forKey: "mono." + key), value), "\(key) changed or disappeared")
        }
        // Nothing was written for the modules the user did not touch: their
        // state stays "whatever the default is", so a later change of
        // default still reaches this user.
        #expect(defaults.object(forKey: "mono.module.command.enabled") == nil)
        #expect(defaults.object(forKey: "mono.module.windows.enabled") == nil)
        let added = Set(defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("mono.") })
            .subtracting(written.keys.map { "mono." + $0 })
        #expect(added.allSatisfy { $0.hasPrefix("mono.command.") || $0.hasPrefix("mono.windows.") || $0.hasPrefix("mono.app.onboarding") },
                "new keys belong to the new modules: \(added.sorted())")
        try? FileManager.default.removeItem(at: rig.directory)
    }

    @Test("someone who never turned Clipboard on still has it off, and someone who had turned the Island off keeps it off")
    func untouchedChoices() async {
        var written = Self.values()
        written["module.clipboard.enabled"] = nil
        written["module.island.enabled"] = false
        let (_, store, cleanup) = legacyStore(written)
        defer { cleanup() }
        let rig = WiringRig(preferences: store)
        await rig.start()
        #expect(rig.modules.state(of: .clipboard) == .disabled && !rig.modules.isEnabled(.clipboard))
        #expect(rig.modules.state(of: .island) == .disabled)
        #expect(rig.modules.state(of: .command) == .running, "Command does not depend on the Island")
        #expect(rig.modules.state(of: .windows) == .disabled)
        #expect(!FileManager.default.fileExists(atPath: rig.directory.path), "no clipboard folder for someone who never asked")
        await rig.finish()
    }

    @Test("a fresh installation writes nothing for Command or Windows until the user changes something")
    func freshDefaults() async {
        let rig = WiringRig()
        await rig.start()
        #expect(rig.preferences.allKeys().filter { $0.hasPrefix("command.") || $0.hasPrefix("windows.") || $0.hasPrefix("module.") }.isEmpty)
        #expect(rig.services.commandSettings.searchesFiles && rig.services.commandSettings.keepsRecents)
        #expect(rig.services.windowsSettings.gap == 0 && rig.services.windowsSettings.showsIslandFeedback)
        #expect(rig.services.windowsSettings.profiles.isEmpty)
        await rig.finish()
    }
}

@MainActor
@Suite("Integration · MONO Control and the shell's actions for the two modules")
struct ShellSurfaceIntegrationTests {
    /// Every French key, from every fragment.
    static let french: Set<String> = Set(LocalizationQATests.tables("fr").flatMap(\.keys))
    /// Names that are the same in French: products and the word itself.
    static let untranslated: Set<String> = ["MONO", "MONO Control", "Island", "Clipboard", "Command", "Windows", "Monitor", "Shelf", "Creative"]

    @Test("every module has a real pane, and its section is searchable")
    func sections() {
        #expect(SettingsSection.allCases.filter(\.isPlanned).isEmpty)
        let navigation = SettingsNavigation()
        navigation.searchText = "wind"
        #expect(SettingsSection.allCases.filter(navigation.matches) == [.windows])
    }

    @Test("the shell offers on/off and a settings action for each of the four modules, each with a French title")
    func shellActions() async {
        let rig = WiringRig()
        await rig.start(clipboard: true, windows: true)
        for id in ["command", "windows"] {
            for action in ["app.module.\(id).enable", "app.module.\(id).disable", "app.settings.\(id)"] {
                let registered = rig.actions.action(action)
                #expect(registered != nil, "\(action)")
                #expect(registered?.keywords.isEmpty == false && registered?.subtitle?.isEmpty == false, "\(action)")
                #expect(Self.french.contains(registered?.title ?? ""), "no French for “\(registered?.title ?? action)”")
            }
        }
        #expect(rig.actions.action("app.module.command.enable")?.title == "Turn On Command")
        #expect(rig.actions.action("app.module.windows.enable")?.category == .windows)
        #expect(rig.actions.action("app.module.command.enable")?.category == .command)
        #expect(rig.actions.action("app.settings.windows")?.title == "Windows Settings")
        // Turning Windows on from the palette is a success only if it runs.
        await rig.modules.setEnabled(.windows, false)
        #expect(await rig.actions.run("app.module.windows.enable") == .success(message: "Module turned on"))
        #expect(rig.modules.state(of: .windows) == .running)
        #expect(rig.requester.requests.isEmpty, "turning Windows on asks for nothing")
        await rig.finish()
    }

    @Test("every title, subtitle and heading the palette can show for a module's action exists in French")
    func frenchForActions() async {
        let rig = WiringRig()
        await rig.start(clipboard: true, windows: true)
        var missing: Set<String> = []
        for action in rig.actions.actions {
            for text in [action.title, action.subtitle ?? "", action.category.title] where !text.isEmpty {
                if !Self.french.contains(text), !Self.untranslated.contains(text) { missing.insert(text) }
            }
        }
        #expect(missing.isEmpty, "\(missing.sorted())")
        await rig.finish()
    }

    @Test("what this wiring added to the interface exists in French")
    func frenchForWiring() {
        let keys = [
            "Command could not start", "Windows could not start", "Open Palette", "Command settings", "Windows settings",
            // "Will ask for Accessibility" replaced "Needs Accessibility to
            // place a window" in the design pass B: Windows runs without it.
            "No active shortcut", "Ready", "Will ask for Accessibility", "Allow Access…", "Limited", "Not placed",
            "Copies are not being saved", "Check Again",
            "Command remembers identifiers only", "Windows reads positions only",
            "Windows is off: nothing in MONO uses this permission at the moment.",
            "Windows is off. The Island uses the permission to see where the menus are.",
        ]
            + PermissionKind.allCases.map(PermissionCopy.rationale(for:))
            + [ClipboardStoreHealth.readOnly, .diskFull, .failing].compactMap(ClipboardStorageCopy.message(for:))
        for key in keys { #expect(Self.french.contains(key), "no French for “\(key)”") }
        #expect(ClipboardStorageCopy.message(for: .healthy) == nil)
    }

    @Test("the Windows pane lists each shortcut as it is or will be, also while Windows is off")
    func shortcutsOfAModuleThatIsOff() async {
        let rig = WiringRig()
        await rig.start()
        let center = rig.services.shortcuts
        let left = WindowLayout.leftHalf.shortcut
        // Off: nothing of Windows is registered, and the pane must not say "not assigned".
        #expect(center.effectiveCombo(for: left.id) == nil && center.bindings.allSatisfy { $0.definition.owner != .windows })
        #expect(center.combo(for: left) == left.defaultCombo && left.defaultCombo != nil)
        #expect(center.combo(for: WindowsModule.undoShortcut) == nil, "unassigned by default")

        // The user's choice, made while it was on, is what is listed after turning it off.
        await rig.modules.setEnabled(.windows, true)
        let chosen = KeyCombo(keyCode: 123, modifiers: [.control, .command])
        #expect(center.setCombo(chosen, for: left.id))
        #expect(center.setCombo(nil, for: ShortcutID.showWindowsPicker))
        await rig.modules.setEnabled(.windows, false)
        #expect(center.combo(for: left) == chosen)
        #expect(center.combo(for: WindowsModule.pickerShortcut) == nil)
        // On again: the centre and the listing agree for all twenty.
        await rig.modules.setEnabled(.windows, true)
        for definition in WindowsModule.shortcuts {
            #expect(center.combo(for: definition) == center.effectiveCombo(for: definition.id), "\(definition.id)")
        }
        await rig.finish()
    }

    @Test("the header of a module's pane says the truth about its shortcut")
    func shortcutNotes() {
        #expect(ModulePaneHeader.shortcutNote(.active) == ModulePaneHeader.shortcutNote(nil))
        let notes = [ModulePaneHeader.shortcutNote(.active), ModulePaneHeader.shortcutNote(.unassigned),
                     ModulePaneHeader.shortcutNote(.conflict(with: .toggleIsland)), ModulePaneHeader.shortcutNote(.rejectedBySystem)]
        #expect(Set(notes.map { "\($0)" }).count == 4, "a text per situation")
    }
}

@MainActor
@Suite("Integration · defects of the registry closed with the wiring")
struct RegistryFixIntegrationTests {
    @Test("QA3-06: a Clipboard that runs and cannot store says so, on its handle, its Island widget and in MONO Control, and recovers")
    func failingStoreIsShown() async throws {
        let rig = WiringRig()
        await rig.start(clipboard: true)
        let clipboard = rig.services.clipboard
        let database = rig.directory.appendingPathComponent("clipboard.sqlite")

        rig.pasteboard.copy("kept")
        rig.scheduler.fire()
        #expect(await rig.wait { clipboard.itemCount == 1 })
        #expect(clipboard.storageHealth == .healthy)
        let widget = try #require(rig.services.island.widgets.widget(.clipboard))
        #expect(widget.availability == .available)

        // From a second connection: every insert now aborts, as on a damaged file.
        var other = try SQLiteDatabase(url: database)
        try await other.execute("CREATE TRIGGER wiring_refuse BEFORE INSERT ON items BEGIN SELECT RAISE(ABORT, 'refused for the test'); END;")
        await other.close()

        rig.pasteboard.copy("lost")
        rig.scheduler.fire()
        #expect(await rig.wait { clipboard.storageHealth == .failing })
        #expect(rig.modules.state(of: .clipboard) == .running, "the module still runs: that is why it must say it")
        #expect(clipboard.itemCount == 1)
        #expect(widget.availability == .error(message: "Copies are not being saved"))
        let message = try #require(ClipboardStorageCopy.message(for: clipboard.storageHealth))
        #expect(!message.contains("/"), "never a path")

        // Repaired: "Check Again" finds out without waiting for a copy.
        other = try SQLiteDatabase(url: database)
        try await other.execute("DROP TRIGGER wiring_refuse")
        await other.close()
        await clipboard.recheckStorage()
        rig.pasteboard.copy("kept again")
        rig.scheduler.fire()
        #expect(await rig.wait { clipboard.itemCount == 2 })
        #expect(await rig.wait { clipboard.storageHealth == .healthy })
        #expect(widget.availability == .available)

        // A stopped module claims nothing about its storage.
        await rig.modules.setEnabled(.clipboard, false)
        #expect(clipboard.storageHealth == .healthy)
        await rig.finish()
    }

    @Test("QA-D11: a shortcut recording interrupted by switching application or window gives every shortcut back")
    func interruptedRecording() async {
        let backend = StubBackend()
        let center = ShortcutCenter(backend: backend, preferences: InMemoryPreferences())
        center.register(IslandModule.toggleShortcut) {}
        center.register(CommandModule.showShortcut) {}
        #expect(backend.live.count == 2)

        for interruption in ShortcutRecorder.interruptions {
            let notifications = NotificationCenter()
            let recorder = ShortcutRecorder(center: center, notifications: notifications)
            recorder.start(.showCommandPalette)
            #expect(recorder.recordingID == .showCommandPalette)
            #expect(center.isSuspended && backend.live.isEmpty, "recording suspends the hot keys so one can be typed again")

            // The user walks away without typing a key.
            notifications.post(name: interruption, object: nil)
            for _ in 0..<200 where center.isSuspended { try? await Task.sleep(for: .milliseconds(5)) }
            #expect(!center.isSuspended, "\(interruption.rawValue)")
            #expect(recorder.recordingID == nil)
            #expect(backend.live.count == 2, "both shortcuts are live again")

            // A later notification changes nothing, and nothing is left observing.
            notifications.post(name: interruption, object: nil)
            #expect(!center.isSuspended && backend.live.count == 2)
        }
        #expect(ShortcutRecorder.interruptions.contains(NSApplication.didResignActiveNotification))
        #expect(ShortcutRecorder.interruptions.contains(NSWindow.didResignKeyNotification))
    }

    @Test("QA3-25: the welcome tour and MONO Control describe the modules and permissions of this version")
    func tourCopy() {
        let ready = ModuleCatalog.all.filter { $0.availability == .available }.count
        #expect(ready == 7, "the first step of the tour says “Seven small tools”")
        #expect(OnboardingCopy.needs(of: .windows)?.contains("Accessibility") == true)
        #expect(OnboardingCopy.needs(of: .island)?.contains("calendar") == true)
    }
}

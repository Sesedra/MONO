// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoClipboard
import MonoCore
import MonoDesignSystem
import MonoIsland
import MonoPermissions
import MonoStorage
import Testing
@testable import MonoApp

// QA, iteration 02. The `mono://` scheme, the launch-argument overrides,
// settings written by iteration 01, the translation tables, and the wiring
// that joins modules in the app shell. Nothing here launches MONO.

/// A probe whose answer the test changes, as System Settings would.
final class MutableProbe: PermissionProbing, @unchecked Sendable {
    private let lock = NSLock()
    private var calendar: PermissionStatus

    init(calendar: PermissionStatus) { self.calendar = calendar }

    func set(_ status: PermissionStatus) {
        lock.lock()
        calendar = status
        lock.unlock()
    }

    func status(of kind: PermissionKind) -> PermissionStatus {
        lock.lock()
        defer { lock.unlock() }
        return kind == .calendar ? calendar : .notGranted
    }
}

@Suite("QA · mono:// commands")
struct MonoURLQATests {
    private func parse(_ text: String) -> MonoURLCommand? {
        URL(string: text).flatMap(MonoURLCommand.parse)
    }

    @Test("every documented command is recognised")
    func documentedCommands() {
        #expect(parse("mono://settings") == .settings(nil))
        #expect(parse("mono://settings/island") == .settings(.island))
        #expect(parse("mono://settings/clipboard") == .settings(.clipboard))
        #expect(parse("mono://settings/nonsense") == .settings(nil))
        #expect(parse("mono://island/toggle") == .islandToggle)
        #expect(parse("mono://island/hide") == .islandHide)
        #expect(parse("mono://island/show") == .islandShow)
        #expect(parse("mono://onboarding") == .onboarding)
        #expect(parse("mono://diagnostics/latency") == .latencyDiagnostics)
        #expect(parse("mono://module/island/on") == .module(.island, enabled: true))
        #expect(parse("mono://module/island/off") == .module(.island, enabled: false))
        #expect(parse("mono://module/clipboard/on") == .module(.clipboard, enabled: true))
        #expect(parse("mono://action/island.toggle") == .action("island.toggle"))
        #expect(parse("mono://action/clipboard.showHistory") == .action("clipboard.showHistory"))
        #expect(parse("MONO://island/toggle") == .islandToggle)
    }

    @Test("anything else is not a command", arguments: [
        "http://settings", "https://island/toggle", "mono:", "mono://", "mono:///island/toggle", "mono://island",
        "mono://island/", "mono://island/explode", "mono://island/toggle/extra", "mono://module/island",
        "mono://module/island/maybe", "mono://module/unknown/on", "mono://module/../on", "mono://module/island/on/now",
        "mono://action", "mono://action/", "mono://action/island.toggle/extra", "mono://action/a%20b",
        "mono://action/..%2F..%2Fetc", "mono://action/clipboard.clear;rm", "mono://action/%00", "mono://action/é",
        "mono://diagnostics", "mono://diagnostics/memory", "mono://onboarding/3", "mono://quit", "mono://erase",
        "mono://clipboard/clear", "mono://settings/island/extra", "mono://debug/snapshots", "mono://debug/snapshots?dir=relative/path",
        "file:///etc/passwd", "mono://action/" + String(repeating: "a", count: 65),
    ])
    func rejected(text: String) {
        #expect(parse(text) == nil, "\(text) was accepted as \(String(describing: parse(text)))")
    }

    @Test("generated URLs never crash the parser, and only ever yield a known command (5 000 cases)")
    func fuzz() {
        var state: UInt64 = 7
        func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        let pieces = ["mono", "://", "/", "settings", "island", "module", "action", "clipboard", "toggle", "on", "off",
                      "clipboard.clear", "clipboard.togglePause", "..", "%2F", "%00", "?", "dir=", "#", "@", ":", "é", " ", "debug",
                      "snapshots", "diagnostics", "latency", "onboarding", "a.b.c", "\\", "&", "="]
        var accepted = 0
        for _ in 0..<5_000 {
            var text = next() % 4 == 0 ? "" : "mono://"
            for _ in 0..<(1 + next() % 7) { text += pieces[Int(next() % UInt64(pieces.count))] }
            guard let url = URL(string: text), let command = MonoURLCommand.parse(url) else { continue }
            accepted += 1
            // Whatever was accepted is described without the URL's free text.
            #expect(command.logDescription.count <= 80)
            if case .action(let id) = command {
                #expect(id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == ".") })
            }
            if case .module(let id, _) = command {
                #expect(ModuleCatalog.all.contains { $0.id == id })
            }
        }
        #expect(accepted > 0)
    }

    // Adapted in iteration 03 (decision D20): the gate no longer lists
    // commands by name, it reads what each action declares. Two expectations
    // changed on purpose: `clipboard.clear` is now held back (it is
    // destructive: a web page must not even raise its confirmation), and an
    // action whose module is not running needs nobody (running it does nothing).
    @Test("what records personal data, or deletes, is not obeyed from a URL: it needs the person at the Mac")
    @MainActor
    func consentGate() async {
        let rig = IntegrationRig()
        await rig.start()
        let lookup = rig.actions.action
        func needsUser(_ text: String) -> Bool? { parse(text)?.needsUserPresence(action: lookup) }

        // Clipboard is off by default because recording the clipboard is the user's decision.
        #expect(needsUser("mono://module/clipboard/on") == true)
        #expect(parse("mono://module/clipboard/on")!.settingsSectionForConsent(action: lookup) == .clipboard)
        // A paused capture must not be resumed by a web page.
        #expect(needsUser("mono://action/clipboard.togglePause") == true)
        #expect(parse("mono://action/clipboard.togglePause")!.settingsSectionForConsent(action: lookup) == .clipboard)
        #expect(needsUser("mono://action/clipboard.resume") == true)
        // Nor the history erased, or its confirmation raised over the user's work.
        #expect(needsUser("mono://action/clipboard.clear") == true)
        // Turning things off, and everything about the Island, stays automatable.
        for text in ["mono://module/clipboard/off", "mono://module/island/on", "mono://module/island/off",
                     "mono://island/toggle", "mono://island/hide", "mono://island/show", "mono://settings/privacy",
                     "mono://action/island.toggle", "mono://action/island.hide",
                     "mono://action/clipboard.pause", "mono://onboarding", "mono://diagnostics/latency"] {
            #expect(needsUser(text) == false, "\(text)")
        }
        // The history takes the keyboard: a URL does not raise it (QA3-60).
        #expect(needsUser("mono://action/clipboard.showHistory") == true)
        // Every module that is off by default is covered, including the ones not built yet.
        for descriptor in ModuleCatalog.all where !descriptor.enabledByDefault {
            #expect(MonoURLCommand.module(descriptor.id, enabled: true).needsUserPresence(action: lookup), "\(descriptor.id)")
        }
        await rig.finish()

        // With Clipboard off its actions are not registered: the URL does nothing, and asks nobody.
        #expect(parse("mono://action/clipboard.togglePause")?.needsUserPresence(action: { _ in nil }) == false)
    }

    @Test("a measurement copy is trusted only through its launch arguments")
    func automationTrust() {
        #expect(!MonoURLCommand.isAutomationTrusted(arguments: [:]))
        #expect(MonoURLCommand.isAutomationTrusted(arguments: ["mono.automation.trusted": "YES"]))
        #expect(MonoURLCommand.isAutomationTrusted(arguments: ["mono.automation.trusted": "true"]))
        #expect(MonoURLCommand.isAutomationTrusted(arguments: ["mono.automation.trusted": "1"]))
        #expect(!MonoURLCommand.isAutomationTrusted(arguments: ["mono.automation.trusted": "NO"]))
        #expect(!MonoURLCommand.isAutomationTrusted(arguments: ["mono.automation.trusted": "maybe"]))
        #expect(!MonoURLCommand.isAutomationTrusted(arguments: ["mono.automation.other": "YES"]))
        // The test process was not launched with the flag.
        #expect(!MonoURLCommand.isAutomationTrusted())
        // A value in a preferences file is not a launch argument.
        let suite = "studio.sedra.mono.qa.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("YES", forKey: "mono.automation.trusted")
        #expect(defaults.string(forKey: "mono.automation.trusted") == "YES")
        #expect(!MonoURLCommand.isAutomationTrusted(arguments: defaults.volatileDomain(forName: UserDefaults.argumentDomain)))
    }

    @Test("a command is logged by its shape, never with text chosen by whoever opened the URL")
    func logDescriptions() {
        #expect(parse("mono://settings/nonsense-<script>")?.logDescription == "settings/")
        #expect(parse("mono://action/island.toggle")?.logDescription == "action/island.toggle")
        #expect(parse("mono://module/clipboard/on")?.logDescription == "module/clipboard/on")
    }
}

@MainActor
@Suite("QA · App wiring")
struct AppWiringQATests {
    @Test("the clipboard folder override is read from launch arguments only, and must be absolute")
    func storageOverride() {
        #expect(AppServices.clipboardDirectoryOverride(arguments: [:]) == nil)
        #expect(AppServices.clipboardDirectoryOverride(arguments: ["mono.clipboard.storageDirectory": "/tmp/bench/items-100"])?.path == "/tmp/bench/items-100")
        #expect(AppServices.clipboardDirectoryOverride(arguments: ["mono.clipboard.storageDirectory": "relative/folder"]) == nil)
        #expect(AppServices.clipboardDirectoryOverride(arguments: ["mono.clipboard.storageDirectory": ""]) == nil)
        #expect(AppServices.clipboardDirectoryOverride(arguments: ["mono.clipboard.storageDirectory": 42]) == nil)
        // The test process has no such argument.
        #expect(AppServices.clipboardDirectoryOverride() == nil)

        // Before the fix the key was read with `UserDefaults.string(forKey:)`,
        // which also finds it in the preferences file.
        let suite = "studio.sedra.mono.qa.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("/tmp/planted", forKey: "mono.clipboard.storageDirectory")
        #expect(defaults.string(forKey: "mono.clipboard.storageDirectory") == "/tmp/planted")
        #expect(AppServices.clipboardDirectoryOverride(arguments: defaults.volatileDomain(forName: UserDefaults.argumentDomain)) == nil)
    }

    @Test("the player notification suffix of a measurement copy comes from launch arguments only, and is a dot and letters")
    func playerSuffixOverride() {
        let key = AppServices.playerNotificationSuffixArgument
        #expect(AppServices.playerNotificationSuffixOverride(arguments: [:]) == "")
        #expect(AppServices.playerNotificationSuffixOverride(arguments: [key: ".bench"]) == ".bench")
        for refused in ["bench", ".", "", ".Bench", ".be nch", ".bench2", ".a.b", "." + String(repeating: "a", count: 17)] {
            #expect(AppServices.playerNotificationSuffixOverride(arguments: [key: refused]) == "", "\(refused)")
        }
        #expect(AppServices.playerNotificationSuffixOverride(arguments: [key: 42]) == "")
        // The test process has no such argument: the app listens to the real players.
        #expect(AppServices.playerNotificationSuffixOverride() == "")
        #expect(SystemPlayerEvents.notificationName(for: .music, suffix: "") == "com.apple.Music.playerInfo")
        #expect(SystemPlayerEvents.notificationName(for: .music, suffix: ".bench") == "com.apple.Music.playerInfo.bench")
        #expect(SystemPlayerEvents.notificationName(for: .spotify, suffix: "") == "com.spotify.client.PlaybackStateChanged")
        // And back: a copy with a suffix recognises its own notifications and no others.
        for player in MediaPlayerID.allCases {
            for suffix in ["", ".bench"] {
                let name = SystemPlayerEvents.notificationName(for: player, suffix: suffix)
                #expect(SystemPlayerEvents.player(forNotificationNamed: name, suffix: suffix) == player)
            }
            #expect(SystemPlayerEvents.player(forNotificationNamed: player.notificationName, suffix: ".bench") == nil)
            #expect(SystemPlayerEvents.player(forNotificationNamed: player.notificationName + ".bench", suffix: "") == nil)
        }
    }

    @Test("the Calendar widget re-reads the system's answer when the Island opens, through the app's wiring")
    func calendarRefreshIsWired() async throws {
        let probe = MutableProbe(calendar: .notDetermined)
        let services = AppServices(
            info: AppInfo(), preferences: InMemoryPreferences(), permissionProbe: probe,
            hotKeyBackend: StubBackend(), loginItem: StubLoginItem(),
            islandEnvironment: {
                IslandEnvironment(
                    screens: { [] }, power: StubPower(), sampler: SystemSampler(),
                    presentsPanel: false, observesSystemEvents: false
                )
            },
            permissionRequester: WiringRequester(),
            openPermissionSettings: { _ in },
            commandEnvironment: { InertEnvironments.command() },
            windowsEnvironment: { InertEnvironments.windows() }
        )
        let widget = try #require(services.island.widgets.widget(.calendar) as? CalendarWidget)
        widget.start()
        #expect(widget.availability == .locked(message: "Calendar access needed"))
        #expect(widget.unlockAction?.id == "calendar.allowAccess")

        // Refused in System Settings while MONO runs in the background. Never
        // "granted" here: that would create a real event store.
        probe.set(.denied)
        #expect(services.permissions.status(of: .calendar) == .notDetermined, "the centre caches until asked")
        widget.setVisible(true)
        // Read right after the first frame of the open Island.
        for _ in 0..<100 where services.permissions.status(of: .calendar) != .denied {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(services.permissions.status(of: .calendar) == .denied)
        #expect(widget.availability == .locked(message: "Calendar access is off"))
        #expect(widget.unlockAction?.id == "calendar.openPrivacySettings")
        widget.stop()
    }

    @Test("the Clipboard widget is on the Island exactly while the Clipboard module runs")
    func clipboardWidgetFollowsTheModule() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mono-qa-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let scheduler = QAScheduler()
        let services = AppServices(
            info: AppInfo(), preferences: InMemoryPreferences(), permissionProbe: StubProbe(),
            hotKeyBackend: StubBackend(), loginItem: StubLoginItem(),
            islandEnvironment: {
                IslandEnvironment(
                    screens: { [] }, power: StubPower(), sampler: SystemSampler(),
                    presentsPanel: false, observesSystemEvents: false
                )
            },
            clipboardDirectory: folder,
            clipboardEnvironment: {
                ClipboardEnvironment(
                    pasteboard: QAPasteboard(), scheduler: scheduler,
                    frontmostApp: { nil }, secondsSinceUserInput: { 0 },
                    makePanel: { _ in QAPanel() }, confirmClear: { false }
                )
            },
            permissionRequester: WiringRequester(),
            openPermissionSettings: { _ in },
            commandEnvironment: { InertEnvironments.command() },
            windowsEnvironment: { InertEnvironments.windows() }
        )
        func hasWidget() -> Bool { services.island.widgets.widget(.clipboard) != nil }
        func wait(_ condition: @MainActor () -> Bool) async -> Bool {
            for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
            return condition()
        }
        #expect(!hasWidget())
        await services.modules.setEnabled(.clipboard, true)
        #expect(services.modules.state(of: .clipboard) == .running)
        #expect(await wait { hasWidget() })
        #expect(scheduler.live == 1, "one poll timer while Clipboard is on")

        // Sleep: the one poll in MONO stops. Wake: it starts again.
        await services.modules.suspendAll()
        #expect(scheduler.live == 0)
        await services.modules.resumeAll()
        #expect(scheduler.live == 1)

        await services.modules.setEnabled(.clipboard, false)
        #expect(await wait { !hasWidget() })
        #expect(scheduler.live == 0)
        #expect(!services.clipboard.isRunning)
        #expect(services.modules.actions.actions.allSatisfy { $0.owner != .clipboard })
        await services.modules.stopAll()
    }
}

@MainActor
final class QAPasteboard: PasteboardAccessing {
    var changeCount = 0
    var access = PasteboardAccess.allowed
    func types() -> [String] { [] }
    func string(forType type: String) -> String? { nil }
    func data(forType type: String) -> Data? { nil }
    func fileURLs() -> [URL] { [] }
    func write(_ content: ClipboardContent) -> Int { changeCount }
}

@MainActor
final class QAPanel: ClipboardPanelPresenting {
    var isVisible = false
    func show() { isVisible = true }
    func hide() { isVisible = false }
}

@MainActor
final class QAScheduler: ClipboardScheduling {
    final class Timer: ClipboardScheduledTimer {
        var isCancelled = false
        func cancel() { isCancelled = true }
    }

    private var timers: [Timer] = []
    var live: Int { timers.filter { !$0.isCancelled }.count }

    func schedule(
        every interval: TimeInterval, leeway: TimeInterval, repeats: Bool, handler: @escaping @MainActor () -> Void
    ) -> any ClipboardScheduledTimer {
        let timer = Timer()
        timers.append(timer)
        return timer
    }
}

@MainActor
@Suite("QA · Settings written by iteration 01")
struct SettingsMigrationQATests {
    /// A throwaway defaults domain holding what an iteration 01 build wrote.
    private func legacyStore(_ values: [String: Any]) -> (UserDefaultsPreferences, cleanup: () -> Void) {
        let suite = "studio.sedra.mono.qa.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        for (key, value) in values { defaults.set(value, forKey: "mono." + key) }
        return (UserDefaultsPreferences(defaults: defaults), { defaults.removePersistentDomain(forName: suite) })
    }

    @Test("every key iteration 01 wrote is still read with the meaning it had")
    func everyLegacyKey() {
        let (store, cleanup) = legacyStore([
            "island.openTrigger": "click",
            "island.restingStyle": "minimal",
            "island.floatingOnNotchlessDisplays": false,
            "island.showsPowerActivity": false,
            "app.appearance": "dark",
            "app.motion": "reduced",
            "app.transparency": "reduced",
            "app.showMenuBarIcon": false,
            "app.language": "fr",
            "app.hasCompletedOnboarding": true,
            "module.island.enabled": false,
        ])
        defer { cleanup() }

        let island = IslandSettings(store: store)
        #expect(island.openTrigger == .click)
        #expect(island.restingStyle == .minimal)
        #expect(island.showsPowerActivity == false)
        #expect(island.displayMode == .notch, "'Floating Island' off meant: only at the notch")
        // What iteration 01 did not have takes its default.
        #expect(island.screenPreference == .automatic)
        #expect(island.hoverDelayMilliseconds == IslandConfiguration.defaultHoverDelay)
        #expect(island.density == .regular)
        #expect(island.widgetOrder.isEmpty && island.disabledWidgets.isEmpty)
        #expect(island.activityDuration == IslandConfiguration.defaultActivityDuration)
        #expect(!island.isSilent)

        let app = AppSettings(store: store)
        #expect(app.appearance == .dark)
        #expect(app.motion == .reduced)
        #expect(app.transparency == .reduced)
        #expect(app.showMenuBarIcon == false)
        #expect(app.language == .french)
        #expect(app.hasCompletedOnboarding)

        // The user had turned the Island off: it stays off, and Clipboard,
        // which did not exist, is off until they choose.
        let services = Harness(preferences: store).makeServices()
        #expect(!services.modules.isEnabled(.island))
        #expect(!services.modules.isEnabled(.clipboard))
        // Nothing was rewritten or dropped by reading.
        #expect(store.bool(forKey: "island.floatingOnNotchlessDisplays") == false)
        #expect(store.string(forKey: "island.displayMode") == nil)
    }

    @Test("the legacy switch only decides while no mode has been chosen, and a chosen mode survives relaunch")
    func legacySwitchPrecedence() {
        let (store, cleanup) = legacyStore(["island.floatingOnNotchlessDisplays": false])
        defer { cleanup() }
        let first = IslandSettings(store: store)
        #expect(first.displayMode == .notch)
        first.displayMode = .floating
        #expect(IslandSettings(store: store).displayMode == .floating)
        // "On" in iteration 01 is today's default.
        let (on, cleanupOn) = legacyStore(["island.floatingOnNotchlessDisplays": true])
        defer { cleanupOn() }
        #expect(IslandSettings(store: on).displayMode == .auto)
        let (none, cleanupNone) = legacyStore([:])
        defer { cleanupNone() }
        #expect(IslandSettings(store: none).displayMode == .auto)
    }

    @Test("values of the wrong type or from a newer build fall back to defaults instead of crashing")
    func damagedPreferences() {
        let (store, cleanup) = legacyStore([
            "island.openTrigger": 42,
            "island.restingStyle": "enormous",
            "island.displayMode": "hologram",
            "island.screenPreference": "display:",
            "island.hoverDelayMilliseconds": "soon",
            "island.density": true,
            "island.widgetOrder": "not data",
            "island.disabledWidgets": Data([0xFF, 0x00]),
            "island.activityDuration": -3.0,
            "island.isSilent": "yes",
            "app.appearance": ["dark"],
            "app.language": "tlh",
            "clipboard.maxItems": "many",
            "clipboard.excludedApps": 7,
            "clipboard.pauseResumeAt": "tomorrow",
            "module.island.enabled": "perhaps",
        ])
        defer { cleanup() }
        let island = IslandSettings(store: store)
        #expect(island.openTrigger == .hover)
        #expect(island.restingStyle == .compact)
        #expect(island.displayMode == .auto)
        #expect(island.screenPreference == .automatic)
        #expect(island.hoverDelayMilliseconds == IslandConfiguration.defaultHoverDelay)
        #expect(island.density == .regular)
        #expect(island.widgetOrder.isEmpty && island.disabledWidgets.isEmpty)
        #expect(island.activityDuration == IslandConfiguration.activityDurationRange.lowerBound)
        let app = AppSettings(store: store)
        #expect(app.appearance == .system)
        #expect(app.language == .system)
        let clipboard = ClipboardSettings(store: store)
        #expect(clipboard.maxItems == 500)
        // `UserDefaults` hands a stored number back as text: the list is then
        // that text. Not empty, not a crash; the defaults are one click away.
        #expect(clipboard.excludedBundleIDs == ["7"])
        #expect(clipboard.pauseResumeDate == nil)
        let services = Harness(preferences: store).makeServices()
        #expect(services.modules.isEnabled(.island), "an unreadable choice falls back to the module's default")
    }

    @Test("out-of-range numbers are clamped when used: hover delay, activity duration")
    func clamping() {
        let (store, cleanup) = legacyStore([
            "island.hoverDelayMilliseconds": 1_000_000,
            "island.activityDuration": 1e12,
        ])
        defer { cleanup() }
        let island = IslandSettings(store: store)
        #expect(island.hoverDelayMilliseconds == 600)
        #expect(island.activityDuration == 6.0)
        #expect(IslandSettings.clampedHoverDelay(-50) == 0)
        #expect(IslandSettings.clampedHoverDelay(.max) == 600)
        #expect(IslandSettings.clampedActivityDuration(.nan) == IslandConfiguration.defaultActivityDuration)
        #expect(IslandSettings.clampedActivityDuration(.infinity) == IslandConfiguration.defaultActivityDuration)
        #expect(IslandSettings.clampedActivityDuration(-.greatestFiniteMagnitude) == 1.5)
    }
}

@Suite("QA · Translation tables")
struct LocalizationQATests {
    /// `Resources/<language>.lproj`, found from this file's location.
    static func tables(_ language: String) -> [(name: String, keys: [String])] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let folder = root.appendingPathComponent("Resources/\(language).lproj")
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0 == "Localizable.strings" || ($0.hasPrefix("Localizable+") && $0.hasSuffix(".strings")) }
            .sorted()
        return names.map { name in
            let text = (try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)) ?? ""
            let keys = text.split(separator: "\n").compactMap { line -> String? in
                // The same shape `scripts/build.sh` looks for: "key" = at the start of a line.
                guard line.hasPrefix("\""), let end = line.range(of: "\" = ") else { return nil }
                return String(line[line.index(after: line.startIndex)..<end.lowerBound])
            }
            return (name, keys)
        }
    }

    @Test("the French fragments exist and each one parses as a strings table")
    func fragmentsParse() throws {
        let tables = Self.tables("fr")
        #expect(tables.count >= 4)
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for table in tables {
            let url = root.appendingPathComponent("Resources/fr.lproj/\(table.name)")
            let data = try Data(contentsOf: url)
            let parsed = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]
            #expect(parsed != nil, "\(table.name) is not a valid strings table")
            #expect(!table.keys.isEmpty, "\(table.name)")
            for (key, value) in parsed ?? [:] {
                #expect(!value.isEmpty, "\(table.name): '\(key)' has an empty translation")
                // The same number of placeholders on both sides.
                func placeholders(_ text: String) -> Int { text.components(separatedBy: "%").count - 1 - 2 * (text.components(separatedBy: "%%").count - 1) }
                #expect(placeholders(key) == placeholders(value), "\(table.name): placeholders differ in '\(key)'")
            }
        }
    }

    @Test("no key is translated twice across the fragments (scripts/build.sh refuses to build otherwise)")
    func noDuplicateKeys() {
        var owners: [String: [String]] = [:]
        for table in Self.tables("fr") {
            for key in table.keys { owners[key, default: []].append(table.name) }
        }
        let duplicates = owners.filter { $0.value.count > 1 }
        // QA-B1 was closed on `main` in iteration 02 (`df5519c`). This was
        // still wrapped as an intermittent known issue, which would have let
        // a new duplicate through as "known": it is a plain assertion now.
        #expect(duplicates.isEmpty, "\(duplicates.map { "\($0.key): \($0.value)" }.sorted())")
    }
}

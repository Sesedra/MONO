// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoApp
import MonoClipboard
import MonoCore
import MonoDesignSystem
import MonoIsland
import MonoPermissions
import MonoShortcuts
import MonoStorage
import MonoWindows
import SwiftUI

// Scenes for: app (MONO Control, the quick panel, the welcome tour).
//
// Each scene builds real services with in-memory preferences, a simulated
// display and a fixed battery. When Clipboard is on, the real module runs
// against a pasteboard that exists only in this tool and is fed invented
// text: the user's clipboard is never read, and the history is written to a
// temporary folder that is removed at the next run.
extension SnapshotScenes {
    static var app: [SnapshotScene] { control + quickPanel + onboarding }

    // MARK: MONO Control

    private static func connectedServices() -> AppServices {
        let services = SnapshotApp().services
        services.weatherSettings.place = WeatherPlace(name: "Lisbon", region: "Portugal", latitude: 38.72, longitude: -9.13)
        services.connectedConsent.allow(ConnectedCatalog.weather)
        services.connectedConsent.allow(ConnectedCatalog.updates)
        return services
    }

    private static var control: [SnapshotScene] {
        let panes: [(SettingsSection, CGFloat)] = [
            (.general, 600), (.appearance, 440), (.island, 1400), (.clipboard, 2560),
            // Command runs (it is on by default); Windows is shown as installed, off.
            (.command, 1180), (.windows, 1900), (.shortcuts, 520), (.permissions, 760), (.privacy, 1000),
            (.connections, 900), (.updates, 420), (.about, 660),
        ]
        var scenes = panes.map { section, height in
            SnapshotScene("control-\(section.rawValue)", size: CGSize(width: 620, height: height), settle: 1.2) {
                // Clipboard is shown switched on, with a few invented items.
                SettingsPanePreview(
                    services: SnapshotApp(clipboard: section == .clipboard || section == .privacy).services,
                    section: section
                )
            }
        }
        scenes.append(SnapshotScene("control-clipboard-off", size: CGSize(width: 620, height: 560)) {
            SettingsPanePreview(services: SnapshotApp().services, section: .clipboard)
        })
        scenes.append(SnapshotScene("control-island-menubar-mode", size: CGSize(width: 620, height: 560)) {
            SettingsPanePreview(services: SnapshotApp(mode: .menuBarOnly).services, section: .island)
        })
        // The longest title of the pickers, on every kind of display.
        scenes.append(SnapshotScene("control-island-always-mark", size: CGSize(width: 620, height: 760)) {
            let app = SnapshotApp()
            for kind in IslandDisplayKind.allCases { app.services.islandSettings.setBehavior(.compact, on: kind) }
            return SettingsPanePreview(services: app.services, section: .island)
        })
        // Accessibility granted earlier, Windows off: the Island still uses it.
        for section in [SettingsSection.permissions, .windows] {
            scenes.append(SnapshotScene("control-\(section.rawValue)-granted-windows-off", size: CGSize(width: 620, height: 620), settle: 1.2) {
                SettingsPanePreview(services: SnapshotApp(accessibility: .granted).services, section: section)
            })
        }
        scenes.append(SnapshotScene("control-window-island", size: CGSize(width: 820, height: 560), settle: 1.2) {
            SettingsWindowPreview(services: SnapshotApp(clipboard: true).services, section: .island)
        })
        // Connected features allowed, on a Mac without a connection (a render
        // never reaches a server): the town, and the exchange that failed.
        scenes.append(SnapshotScene("control-connections-on", size: CGSize(width: 620, height: 1150), settle: 1.2) {
            SettingsPanePreview(services: connectedServices(), section: .connections)
        })
        // Windows switched on: the permission's real state and what it
        // means, the shortcuts as they are held.
        scenes.append(SnapshotScene("control-windows-on", size: CGSize(width: 620, height: 760), settle: 1.2) {
            SettingsPanePreview(services: SnapshotApp(windows: true).services, section: .windows)
        })
        scenes.append(SnapshotScene("control-windows-granted", size: CGSize(width: 620, height: 640), settle: 1.2) {
            SettingsPanePreview(services: SnapshotApp(windows: true, accessibility: .granted).services, section: .windows)
        })
        scenes.append(SnapshotScene("control-windows-refused", size: CGSize(width: 620, height: 760), settle: 1.2) {
            SettingsPanePreview(services: SnapshotApp(windows: true, accessibility: .denied).services, section: .windows)
        })
        // Every module on: the shortcuts by owner, the layouts with their glyphs.
        scenes.append(SnapshotScene("control-shortcuts-all-modules", size: CGSize(width: 620, height: 1560), settle: 1.2) {
            SettingsPanePreview(services: SnapshotApp(clipboard: true, windows: true).services, section: .shortcuts)
        })
        // A shortcut given the combination of another: said in the header
        // of the module's pane and on its row in Shortcuts (QA3-52).
        scenes.append(SnapshotScene("control-command-shortcut-conflict", size: CGSize(width: 620, height: 300), settle: 1.2) {
            SettingsPanePreview(services: SnapshotApp(conflict: true).services, section: .command)
        })
        scenes.append(SnapshotScene("control-shortcuts-conflict", size: CGSize(width: 620, height: 460), settle: 1.2) {
            SettingsPanePreview(services: SnapshotApp(conflict: true).services, section: .shortcuts)
        })
        // Clipboard running while its history refuses every write (QA3-06).
        scenes.append(SnapshotScene("control-clipboard-storage-failing", size: CGSize(width: 620, height: 420), settle: 1.2) {
            SettingsPanePreview(services: SnapshotApp(clipboard: true, failingStorage: true).services, section: .clipboard)
        })
        // Clipboard that could not start: its folder cannot be created.
        scenes.append(SnapshotScene("control-clipboard-could-not-start", size: CGSize(width: 620, height: 360), settle: 1.2) {
            SettingsPanePreview(services: SnapshotApp(brokenClipboard: true).services, section: .clipboard)
        })
        // One-time codes kept or never recorded: the footnote changes with it.
        scenes.append(SnapshotScene("control-clipboard-codes-never", size: CGSize(width: 620, height: 1180), settle: 1.2) {
            let app = SnapshotApp(clipboard: true)
            app.services.clipboardSettings.oneTimeCodeHandling = .skip
            return SettingsPanePreview(services: app.services, section: .clipboard)
        })
        return scenes
    }

    // MARK: Quick panel

    private static var quickPanel: [SnapshotScene] {
        [
            // As installed: the Island runs, Clipboard is off.
            SnapshotScene("quick-panel-island-on", settle: 1.2) {
                QuickPanelPreview(services: SnapshotApp().services)
            },
            SnapshotScene("quick-panel-clipboard-on", settle: 1.2) {
                QuickPanelPreview(services: SnapshotApp(clipboard: true).services)
            },
            SnapshotScene("quick-panel-clipboard-paused", settle: 1.2) {
                QuickPanelPreview(services: SnapshotApp(clipboard: true, paused: true).services)
            },
            // A display too short for every module: they scroll between the
            // header and the footer.
            SnapshotScene("quick-panel-short-display", size: CGSize(width: 320, height: 420), settle: 1.2) {
                QuickPanelPreview(services: SnapshotApp(clipboard: true, windows: true, accessibility: .granted).services, maxHeight: 420)
            },
            // The rows of widgets arrive one by one, slowly off screen.
            SnapshotScene("quick-panel-menubar-only", settle: 5) {
                QuickPanelPreview(services: SnapshotApp(mode: .menuBarOnly, clipboard: true).services)
            },
            SnapshotScene("quick-panel-all-off", settle: 0.6) {
                QuickPanelPreview(services: SnapshotApp(island: false, command: false).services)
            },
            // Windows on without the permission, then with it (QA3-52).
            SnapshotScene("quick-panel-windows-needs-permission", settle: 1.2) {
                QuickPanelPreview(services: SnapshotApp(windows: true).services)
            },
            SnapshotScene("quick-panel-windows-ready", settle: 1.2) {
                QuickPanelPreview(services: SnapshotApp(clipboard: true, windows: true, accessibility: .granted).services)
            },
            // What needs attention: a module that could not start, copies
            // that are not kept, a palette with no shortcut that works.
            SnapshotScene("quick-panel-clipboard-could-not-start", settle: 1.2) {
                QuickPanelPreview(services: SnapshotApp(brokenClipboard: true).services)
            },
            SnapshotScene("quick-panel-clipboard-storage-failing", settle: 1.2) {
                QuickPanelPreview(services: SnapshotApp(clipboard: true, failingStorage: true).services)
            },
            SnapshotScene("quick-panel-command-shortcut-conflict", settle: 1.2) {
                QuickPanelPreview(services: SnapshotApp(conflict: true).services)
            },
        ]
    }

    // MARK: Welcome tour

    private static var onboarding: [SnapshotScene] {
        var scenes = OnboardingPreview.stepNames.enumerated().map { index, name in
            SnapshotScene("onboarding-\(index + 1)-\(name)", settle: 0.8) {
                OnboardingPreview(services: SnapshotApp().services, step: index)
            }
        }
        // Every module on: the last step lists the way into each of them.
        scenes.append(SnapshotScene("onboarding-5-ready-all-modules", settle: 1.2) {
            OnboardingPreview(services: SnapshotApp(clipboard: true, windows: true).services, step: 4)
        })
        scenes.append(SnapshotScene("onboarding-2-modules-all-on", settle: 1.2) {
            OnboardingPreview(services: SnapshotApp(clipboard: true, windows: true).services, step: 1)
        })
        return scenes
    }
}

/// Real services for one render.
@MainActor
final class SnapshotApp {
    /// Kept alive for the life of the tool: the views observe them.
    private static var retained: [SnapshotApp] = []
    private static var didCleanStorage = false

    let services: AppServices
    private let pasteboard = SnapshotPasteboard()
    private let scheduler = SnapshotScheduler()

    /// - Parameters:
    ///   - windows: Windows switched on, over an invented window system:
    ///     no window of this Mac is read, and no permission is asked.
    ///   - accessibility: what the permission probe answers for Accessibility.
    ///   - conflict: the palette's shortcut is given the Island's combination.
    ///   - failingStorage: once Clipboard runs, its history refuses every write.
    ///   - brokenClipboard: Clipboard's folder cannot be created, so it cannot start.
    init(
        mode: IslandDisplayMode = .auto, island: Bool = true, clipboard: Bool = false, paused: Bool = false,
        command: Bool = true, windows: Bool = false, accessibility: PermissionStatus = .notDetermined,
        conflict: Bool = false, failingStorage: Bool = false, brokenClipboard: Bool = false
    ) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mono-snapshots-app", isDirectory: true)
        if !Self.didCleanStorage {
            Self.didCleanStorage = true
            try? FileManager.default.removeItem(at: root)
        }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var clipboardDirectory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        if brokenClipboard {
            // A file where the folder's parent should be.
            let blocker = root.appendingPathComponent("blocker-\(UUID().uuidString)")
            FileManager.default.createFile(atPath: blocker.path, contents: Data())
            clipboardDirectory = blocker.appendingPathComponent("Clipboard", isDirectory: true)
        }
        let pasteboard = pasteboard, scheduler = scheduler
        services = AppServices(
            info: AppInfo(),
            preferences: InMemoryPreferences(),
            permissionProbe: SnapshotAppProbe(accessibility: accessibility),
            hotKeyBackend: SnapshotAppHotKeys(),
            loginItem: SnapshotAppLoginItem(),
            islandEnvironment: {
                IslandEnvironment(
                    screens: { [SnapshotIsland.Display.notchless.descriptor] },
                    power: SnapshotAppPower(SnapshotIsland.onBattery), sampler: SystemSampler(),
                    presentsPanel: false, observesSystemEvents: false
                )
            },
            clipboardDirectory: clipboardDirectory,
            clipboardEnvironment: {
                ClipboardEnvironment(
                    pasteboard: pasteboard, scheduler: scheduler,
                    frontmostApp: { nil }, secondsSinceUserInput: { 0 },
                    makePanel: { _ in SnapshotPanel() }, confirmClear: { false }
                )
            },
            openPermissionSettings: { _ in },
            windowsEnvironment: {
                let surface = NoWindowsSurface()
                return WindowsEnvironment(
                    system: SyntheticWindowSystem(), makePanel: { surface }, makeOverlay: { surface },
                    openAccessibilitySettings: {}, applicationName: { SyntheticWindowSystem.names[$0] }
                )
            }
        )
        services.islandSettings.displayMode = mode
        let services = services
        Task {
            if !island { await services.modules.setEnabled(.island, false) }
            if !command { await services.modules.setEnabled(.command, false) }
            await services.modules.startEnabledModules()
            if clipboard || brokenClipboard { await services.modules.setEnabled(.clipboard, true) }
            if windows { await services.modules.setEnabled(.windows, true) }
        }
        Self.spin(for: 3) {
            (services.island.isRunning == island) && (services.clipboard.isRunning == clipboard)
                && (services.windows.isRunning == windows) && (services.command.isRunning == command)
                && (!brokenClipboard || services.modules.state(of: .clipboard) != .starting)
        }
        if conflict, let island = services.shortcuts.bindings.first(where: { $0.id == .toggleIsland })?.combo {
            _ = services.shortcuts.setCombo(island, for: .showCommandPalette)
        }

        if clipboard {
            // Invented copies, through the real capture path.
            let samples = [
                "Liste : pain, café, citrons",
                "https://developer.apple.com/design",
                "#FF8A3D",
                "Réunion déplacée à jeudi 14 h, salle Lumière",
            ]
            for (index, sample) in samples.enumerated() {
                pasteboard.copy(sample)
                scheduler.fire()
                Self.spin(for: 1.5) { services.clipboard.itemCount > index }
            }
            if paused { services.clipboard.setPaused(true, for: nil) }
            if failingStorage {
                // From a second connection every insert now aborts, as on a
                // damaged file; the next copy is the one that is not kept.
                let url = clipboardDirectory.appendingPathComponent("clipboard.sqlite")
                var done = false
                Task {
                    if let other = try? SQLiteDatabase(url: url) {
                        try? await other.execute(
                            "CREATE TRIGGER snapshot_refuse BEFORE INSERT ON items BEGIN SELECT RAISE(ABORT, 'refused'); END;"
                        )
                        await other.close()
                    }
                    done = true
                }
                Self.spin(for: 2) { done }
                pasteboard.copy("Une copie que l’historique refuse")
                scheduler.fire()
                Self.spin(for: 2) { !services.clipboard.storageHealth.canStore }
            }
        }
        Self.retained.append(self)
    }

    private static func spin(for seconds: TimeInterval, until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(seconds)
        while !done(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }
}

// MARK: - Stand-ins for the system

@MainActor
private final class SnapshotPasteboard: PasteboardAccessing {
    var changeCount = 1
    var access: PasteboardAccess { .allowed }
    private var text: String?

    func types() -> [String] { text == nil ? [] : ["public.utf8-plain-text"] }
    func string(forType type: String) -> String? { text }
    func data(forType type: String) -> Data? { nil }
    func fileURLs() -> [URL] { [] }
    func write(_ content: ClipboardContent) -> Int {
        changeCount += 1
        return changeCount
    }

    func copy(_ value: String) {
        text = value
        changeCount += 1
    }
}

@MainActor
private final class SnapshotTimer: ClipboardScheduledTimer {
    private(set) var isCancelled = false
    func cancel() { isCancelled = true }
}

@MainActor
private final class SnapshotScheduler: ClipboardScheduling {
    private var timers: [(timer: SnapshotTimer, handler: @MainActor () -> Void)] = []

    func schedule(
        every interval: TimeInterval, leeway: TimeInterval, repeats: Bool,
        handler: @escaping @MainActor () -> Void
    ) -> any ClipboardScheduledTimer {
        let timer = SnapshotTimer()
        timers.append((timer, handler))
        return timer
    }

    /// What the poll timer would do.
    func fire() {
        for entry in timers where !entry.timer.isCancelled { entry.handler() }
    }
}

@MainActor
private final class SnapshotPanel: ClipboardPanelPresenting {
    var isVisible = false
    func show() { isVisible = true }
    func hide() { isVisible = false }
}

@MainActor
private final class SnapshotAppPower: PowerSourceProviding {
    let current: BatteryState
    init(_ state: BatteryState) { current = state }
    func start(onChange: @escaping @MainActor (BatteryState) -> Void) {}
    func stop() {}
}

private struct SnapshotAppProbe: PermissionProbing {
    var accessibility = PermissionStatus.notDetermined
    func status(of kind: PermissionKind) -> PermissionStatus { kind == .accessibility ? accessibility : .notDetermined }
}

@MainActor
private final class SnapshotAppHotKeys: HotKeyBackend {
    private var next: UInt32 = 1
    func register(_ combo: KeyCombo, handler: @escaping @MainActor () -> Void) -> HotKeyToken? {
        next += 1
        return HotKeyToken(rawValue: next)
    }

    func unregister(_ token: HotKeyToken) {}
}

@MainActor
private final class SnapshotAppLoginItem: LoginItemControlling {
    var status: LoginItemStatus = .disabled
    func setEnabled(_ enabled: Bool) throws {}
}

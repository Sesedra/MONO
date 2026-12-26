// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Carbon.HIToolbox
import AppKit
import Foundation
import MonoClipboard
import MonoCommand
import MonoCore
import MonoCreative
import MonoIsland
import MonoMetrics
import MonoMonitor
import MonoNetwork
import MonoPermissions
import MonoShelf
import MonoShortcuts
import MonoStorage
import MonoUpdates
import MonoWindows

public extension ShortcutID {
    static let openControl = ShortcutID("app.openControl")
}

/// The composition root: builds every long-lived service once and wires the
/// modules to them. Nothing else in the app constructs services.
@MainActor
public final class AppServices {
    public let info: AppInfo
    public let preferences: any PreferencesStoring
    public let settings: AppSettings
    public let permissions: PermissionCenter
    public let shortcuts: ShortcutCenter
    public let modules: ModuleManager
    public let islandSettings: IslandSettings
    public let island: IslandHandle
    public let loginItem: LoginItemModel
    public let locations: LocalDataLocations
    public let clipboardSettings: ClipboardSettings
    public let clipboard: ClipboardHandle
    public let commandSettings: CommandSettings
    public let command: CommandHandle
    public let windowsSettings: WindowsSettings
    public let windows: WindowsHandle
    /// The one reader of system metrics (D29).
    public let metrics: MetricsService
    public let monitorSettings: MonitorSettings
    public let monitor: MonitorHandle
    public let shelfSettings: ShelfSettings
    public let shelf: ShelfHandle
    private let islandDropTarget: ShelfIslandDropTarget
    private var shelfWidgetObservation: ObservationToken?
    public let creative: CreativeHandle
    /// What the user agreed to send, feature by feature (D42).
    public let connectedConsent: ConnectedConsent
    /// The one way out to the network. Nothing leaves without the consent above.
    public let network: NetworkService
    public let weatherSettings: WeatherSettings
    public let updates: SparkleUpdater
    /// Opens MONO Control ▸ Connections. Set by the shell.
    private var openConnections: @MainActor () -> Void = {}
    /// Opens the pane of System Settings where a permission is granted.
    /// Every part of the app goes through this one closure, so tests can
    /// stand in for it and nothing opens System Settings behind their back.
    public let openPermissionSettings: @MainActor (PermissionKind) -> Void
    /// What a missing permission leads to, for the palette.
    let permissionGuide: PermissionGuide
    private var clipboardWidgetObservation: ObservationToken?
    private var monitorWidgetObservation: ObservationToken?
    private var creativeWidgetObservation: ObservationToken?
    private var shelfTextObservation: ObservationToken?
    private var windowsFeedback: WindowsIslandFeedback?

    public static let openControlShortcut = ShortcutDefinition(
        id: .openControl,
        title: "Open MONO Control",
        owner: nil,
        defaultCombo: KeyCombo(keyCode: UInt32(kVK_ANSI_O), modifiers: [.control, .option])
    )

    public init(
        info: AppInfo,
        preferences: any PreferencesStoring,
        permissionProbe: any PermissionProbing,
        hotKeyBackend: any HotKeyBackend,
        loginItem: any LoginItemControlling,
        islandEnvironment: @escaping @MainActor () -> IslandEnvironment,
        clipboardDirectory: URL? = nil,
        playerNotificationSuffix: String = "",
        clipboardEnvironment: (@MainActor () -> ClipboardEnvironment)? = nil,
        permissionRequester: (any PermissionRequesting)? = nil,
        openPermissionSettings: (@MainActor (PermissionKind) -> Void)? = nil,
        commandEnvironment: (@MainActor () -> CommandEnvironment)? = nil,
        windowsEnvironment: (@MainActor () -> WindowsEnvironment)? = nil,
        creativeEnvironment: (@MainActor () -> CreativeEnvironment)? = nil,
        networkTransport: @autoclosure @escaping @MainActor () -> any NetworkTransport = NoTransport(),
        networkCacheFolder: URL? = nil,
        updateConfiguration: UpdateConfiguration? = nil
    ) {
        self.info = info
        self.preferences = preferences
        settings = AppSettings(store: preferences)
        let permissions = PermissionCenter(probe: permissionProbe, requester: permissionRequester ?? SystemPermissionRequester())
        self.permissions = permissions
        let openSettings = openPermissionSettings ?? { [permissions] kind in permissions.openSystemSettings(for: kind) }
        self.openPermissionSettings = openSettings
        shortcuts = ShortcutCenter(backend: hotKeyBackend, preferences: preferences)
        modules = ModuleManager(preferences: preferences, permissions: permissions, shortcuts: shortcuts)
        islandSettings = IslandSettings(store: preferences)
        island = IslandHandle()
        self.loginItem = LoginItemModel(controller: loginItem)
        locations = LocalDataLocations(bundleIdentifier: info.bundleIdentifier)
        clipboardSettings = ClipboardSettings(store: preferences)
        clipboard = ClipboardHandle(
            storageDirectory: clipboardDirectory
                ?? locations.applicationSupport.appendingPathComponent("Clipboard", isDirectory: true),
            settings: clipboardSettings
        )
        commandSettings = CommandSettings(store: preferences)
        command = CommandHandle(settings: commandSettings, preferences: preferences)
        windowsSettings = WindowsSettings(store: preferences)
        windows = WindowsHandle(
            settings: windowsSettings,
            permissions: permissions,
            openAccessibilitySettings: { openSettings(.accessibility) }
        )
        metrics = MetricsService(source: SystemMetricsSource())
        monitorSettings = MonitorSettings(store: preferences)
        monitor = MonitorHandle(settings: monitorSettings)
        shelfSettings = ShelfSettings(store: preferences)
        shelf = ShelfHandle(
            storageDirectory: locations.applicationSupport.appendingPathComponent("Shelf", isDirectory: true),
            settings: shelfSettings
        )
        islandDropTarget = ShelfIslandDropTarget(shelf: shelf)
        creative = CreativeHandle(
            settings: CreativeSettings(store: preferences), library: CreativeLibrary(store: preferences),
            permissions: permissions, openScreenRecordingSettings: { openSettings(.screenRecording) }
        )
        let consent = ConnectedConsent(store: preferences)
        connectedConsent = consent
        network = NetworkService(
            consent: consent, transport: networkTransport(), cacheFolder: networkCacheFolder,
            identification: MonoProject.identification(version: info.version)
        )
        weatherSettings = WeatherSettings(store: preferences)
        updates = SparkleUpdater(
            version: info.version, build: info.build, store: preferences, consent: consent,
            engine: updateConfiguration.map { [network] in Self.updateEngine($0, version: info.version, network: network) },
            connection: { updateConfiguration?.staysOnThisMac == true ? nil : await ConnectionState.current().problem },
            site: { UpdateSite().problem(for: $0) },
            announce: { [activities = modules.activities] release in
                let said = activities.submit(ActivityRequest(
                    source: nil, kind: .system, symbolName: "arrow.down.circle.fill", title: "New version of MONO",
                    value: release.version, coalescingKey: "app.update"
                ))
                if case .dropped = said { return false }
                return true
            },
            eraseTraces: { SparkleEngine.eraseTraces() }
        )
        permissionGuide = PermissionGuide(windows: windows, creative: creative, openSystemSettings: openSettings)

        registerModules(
            islandEnvironment: islandEnvironment, clipboardEnvironment: clipboardEnvironment,
            commandEnvironment: commandEnvironment, windowsEnvironment: windowsEnvironment,
            creativeEnvironment: creativeEnvironment
        )
        registerIslandWidgets(playerNotificationSuffix: playerNotificationSuffix)
        connectModules()
    }

    /// Made at the first question. Its exchanges are listed with the others.
    private static func updateEngine(
        _ configuration: UpdateConfiguration, version: String, network: NetworkService
    ) -> @MainActor () -> any UpdateEngine {
        {
            SparkleEngine(configuration: configuration, identification: MonoProject.identification(version: version)) { exchange in
                network.record(ConnectedCatalog.updates, host: exchange.host, bytes: exchange.bytes, outcome: exchange.outcome.journal)
            }
        }
    }

    /// The adapters between two features. Features never import each other;
    /// what one needs from another passes through here (`ModuleAdapters.swift`).
    private func connectModules() {
        // Command → Windows: a layout run from the palette places the window
        // the user came from.
        PaletteWindowTarget.connect(command: command, windows: windows)
        // Clipboard → Creative: the last colour detected, asked when the user presses Import.
        creative.clipboardColor = { [weak clipboard] in
            guard let clipboard, clipboard.isRunning else { return nil }
            return clipboard.recent.first { $0.kind == .color }?.detail
        }
        // Creative → Shelf: a capture the user sends there.
        creative.shelf = CreativeShelfPort(isAvailable: { [weak shelf] in shelf?.isRunning ?? false }) { [weak shelf] png, name in
            guard let shelf else { return false }
            return await !shelf.add(content: ShelfContent(data: png, type: .png, suggestedName: name)).accepted.isEmpty
        }
        // Clipboard → Shelf: a reference to files the user picks in the history.
        clipboard.filePort = ClipboardFilePort(title: "Add to Shelf", isAvailable: { [weak shelf] in shelf?.isRunning ?? false }) { [weak shelf, activities = modules.activities] urls in
            guard let shelf else { return }
            Self.reportRefusals(of: await shelf.add(urls: urls), to: activities)
        }
        // Shelf → Creative: read the text of an image, while Creative runs.
        syncShelfTextReading()
        shelfTextObservation = observeContinuously({ [creative] in _ = creative.isRunning }) { [weak self] in
            self?.syncShelfTextReading()
        }
        // Creative on the Island, only while it runs.
        syncCreativeWidget()
        creativeWidgetObservation = observeContinuously({ [creative] in _ = creative.isRunning }) { [weak self] in
            self?.syncCreativeWidget()
        }
        // Windows → Island: a short confirmation of a placement.
        windowsFeedback = WindowsIslandFeedback(
            events: modules.events, activities: modules.activities,
            isEnabled: { [windowsSettings] in windowsSettings.showsIslandFeedback }
        )
    }

    private func syncCreativeWidget() {
        if creative.isRunning {
            if island.widgets.widget(.creative) == nil { island.widgets.register(CreativeIslandWidget(creative: creative)) }
        } else {
            island.widgets.unregister(.creative)
        }
    }

    /// The services of the shipping app.
    public static func live() -> AppServices {
        let info = AppInfo()
        let hotKeys = CarbonHotKeyBackend()
        // One monitor for the app's lifetime; it holds a hot key only while
        // the Island is open.
        let escape = EscapeKeyMonitor(backend: hotKeys)
        // Measurements point a copy of MONO at a prepared folder with
        // `-mono.clipboard.storageDirectory <path>` on the command line
        // (the argument domain: nothing is written to preferences).
        let override = Self.clipboardDirectoryOverride()
        return AppServices(
            info: info,
            preferences: UserDefaultsPreferences(),
            permissionProbe: SystemPermissionProbe(),
            hotKeyBackend: hotKeys,
            loginItem: SystemLoginItem(isBundled: info.isBundled),
            islandEnvironment: { .live(escapeMonitor: escape) },
            clipboardDirectory: override,
            playerNotificationSuffix: Self.playerNotificationSuffixOverride(),
            networkTransport: URLSessionTransport(),
            networkCacheFolder: LocalDataLocations(bundleIdentifier: info.bundleIdentifier).networkCache,
            updateConfiguration: info.isBundled ? UpdateConfiguration(info: Bundle.main.infoDictionary ?? [:]) : nil
        )
    }

    static let clipboardDirectoryArgument = "mono.clipboard.storageDirectory"

    /// The folder given with `-mono.clipboard.storageDirectory <path>`, if any.
    ///
    /// Read from the argument domain alone. `UserDefaults.string(forKey:)`
    /// searches every domain, so the same key written to the preferences file
    /// (by any process running as the user) would silently move the history
    /// to a folder that "Erase all local data" and the Privacy pane do not know.
    static func clipboardDirectoryOverride(
        arguments: [String: Any] = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
    ) -> URL? {
        guard let path = arguments[clipboardDirectoryArgument] as? String, path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    static let playerNotificationSuffixArgument = "mono.nowPlaying.notificationSuffix"

    /// The suffix given with `-mono.nowPlaying.notificationSuffix .bench`, if
    /// any: a measurement copy listens to `<player notification>.bench`, so
    /// the synthetic tracks of `scripts/perf.sh` never reach the owner's copy.
    ///
    /// Read from the argument domain alone, like the folder above: written to
    /// a preferences file it would make MONO deaf to the real players. Only a
    /// dot and a few lowercase letters are accepted.
    static func playerNotificationSuffixOverride(
        arguments: [String: Any] = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
    ) -> String {
        guard let suffix = arguments[playerNotificationSuffixArgument] as? String,
              suffix.count >= 2, suffix.count <= 17, suffix.hasPrefix("."),
              suffix.dropFirst().allSatisfy({ $0.isASCII && $0.isLowercase && $0.isLetter })
        else { return "" }
        return suffix
    }

    private func registerModules(
        islandEnvironment: @escaping @MainActor () -> IslandEnvironment,
        clipboardEnvironment: (@MainActor () -> ClipboardEnvironment)?,
        commandEnvironment: (@MainActor () -> CommandEnvironment)?,
        windowsEnvironment: (@MainActor () -> WindowsEnvironment)?,
        creativeEnvironment: (@MainActor () -> CreativeEnvironment)?
    ) {
        for descriptor in ModuleCatalog.all {
            switch descriptor.id {
            case .island:
                let settings = islandSettings
                let handle = island
                let appSettings = self.settings
                let permissions = self.permissions
                // The Island follows MONO Control ▸ Appearance like every
                // other surface of the app.
                let environment: @MainActor () -> IslandEnvironment = {
                    var environment = islandEnvironment()
                    environment.motionPreference = { appSettings.motion }
                    environment.transparencyPreference = { appSettings.transparency }
                    if environment.observesSystemEvents {
                        environment.menus = MenuBarMenus { permissions.currentStatus(of: .accessibility).isGranted }
                    }
                    return environment
                }
                modules.register(descriptor) {
                    IslandModule(settings: settings, handle: handle, environment: environment)
                }
            case .clipboard:
                let moduleSettings = clipboardSettings
                let handle = clipboard
                let appSettings = settings
                let environment = clipboardEnvironment ?? {
                    .live(motion: { appSettings.motion }, transparency: { appSettings.transparency })
                }
                modules.register(descriptor) {
                    ClipboardModule(settings: moduleSettings, handle: handle, environment: environment)
                }
            case .command:
                let handle = command
                let appSettings = settings
                let guide = permissionGuide
                // Whatever builds the environment (the shipping one, or a
                // test's), a missing permission leads where the app decides.
                let environment: @MainActor () -> CommandEnvironment = {
                    var environment = commandEnvironment?() ?? .live(
                        motion: { appSettings.motion }, transparency: { appSettings.transparency }
                    )
                    environment.openPermissionSettings = { guide.proceed(for: $0) }
                    environment.permissionActionTitle = { guide.actionTitle(for: $0) }
                    return environment
                }
                modules.register(descriptor) {
                    CommandModule(handle: handle, environment: environment)
                }
            case .windows:
                let moduleSettings = windowsSettings
                let handle = windows
                let shortcutCenter = shortcuts
                let appSettings = settings
                let openSettings = openPermissionSettings
                let environment: @MainActor () -> WindowsEnvironment = {
                    var environment = windowsEnvironment?() ?? .live(
                        motion: { appSettings.motion }, transparency: { appSettings.transparency }
                    )
                    environment.openAccessibilitySettings = { openSettings(.accessibility) }
                    environment.shortcutKeys = { [weak shortcutCenter] definition in
                        shortcutCenter?.combo(for: definition).map { KeyComboFormatter.symbols(for: $0) } ?? []
                    }
                    return environment
                }
                modules.register(descriptor) {
                    WindowsModule(settings: moduleSettings, handle: handle, environment: environment)
                }
            case .monitor:
                let moduleSettings = monitorSettings
                let handle = monitor
                let metrics = metrics
                let appSettings = settings
                modules.register(descriptor) {
                    MonitorModule(settings: moduleSettings, handle: handle, metrics: metrics) {
                        .live(motion: { appSettings.motion }, transparency: { appSettings.transparency })
                    }
                }
            case .shelf:
                let handle = shelf
                let appSettings = settings
                modules.register(descriptor) {
                    ShelfModule(
                        handle: handle, motion: { appSettings.motion }, transparency: { appSettings.transparency }
                    )
                }
            case .creative:
                let handle = creative
                let appSettings = settings
                let openSettings = openPermissionSettings
                let environment: @MainActor () -> CreativeEnvironment = {
                    var environment = creativeEnvironment?() ?? .live(
                        motion: { appSettings.motion }, transparency: { appSettings.transparency }
                    )
                    environment.openPermissionSettings = { openSettings(.screenRecording) }
                    return environment
                }
                modules.register(descriptor) { CreativeModule(handle: handle, environment: environment) }
            default:
                // Planned modules: declared, never instantiated.
                modules.register(descriptor)
            }
        }
    }

    /// Widgets that do not come from the Island itself. Battery and System
    /// are built in; Calendar and Now Playing need app-level services; the
    /// Clipboard widget exists only while the Clipboard module runs.
    private func registerIslandWidgets(playerNotificationSuffix suffix: String) {
        island.widgets.register(CalendarWidget(
            permissions: permissions, arbiter: modules.activities,
            // The calendar's alone: reading them all took 13 ms of every opening.
            refreshPermissions: { [permissions] in _ = permissions.currentStatus(of: .calendar) }
        ))
        let online: OnlineLyrics? = nil
        island.widgets.register(NowPlayingWidget(
            source: suffix.isEmpty ? nil : SystemNowPlayingSource(notificationSuffix: suffix),
            arbiter: modules.activities,
            showsTrackChanges: true,
            openAutomationSettings: {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                    NSWorkspace.shared.open(url)
                }
            },
            online: online,
            files: LyricsImport(
                library: LyricsLibrary(folder: locations.applicationSupport.appendingPathComponent("Lyrics", isDirectory: true)),
                choose: { await LyricsFileChooser.choose() }
            )
        ))
        island.widgets.register(WeatherWidget(
            settings: weatherSettings, consent: connectedConsent, service: network,
            openSettings: { [weak self] in self?.openConnections() }
        ))

        island.widgets.register(FocusTimerWidget(arbiter: modules.activities))

        // Monitor's four tiles say more than the System widget: they take its
        // place while the module runs, and leave with it.
        let monitorWidgets = MonitorIslandWidget.all(service: metrics, monitor: monitor)
        let systemWidget = island.widgets.widget(.system)
        let syncMonitor: @MainActor () -> Void = { [island, monitor] in
            let isShown = island.widgets.widget(MonitorIslandWidget.id(.cpu)) != nil
            guard isShown != monitor.isRunning else { return }
            if monitor.isRunning {
                island.widgets.unregister(.system)
                for widget in monitorWidgets { island.widgets.register(widget) }
            } else {
                for widget in monitorWidgets { island.widgets.unregister(widget.id) }
                if let systemWidget { island.widgets.register(systemWidget) }
            }
        }
        syncMonitor()
        monitorWidgetObservation = observeContinuously({ [monitor] in _ = monitor.isRunning }, onChange: syncMonitor)

        registerShelfOnIsland()

        let widget = ClipboardIslandWidget(clipboard: clipboard, settings: clipboardSettings)
        let sync: @MainActor () -> Void = { [island, clipboard] in
            if clipboard.isRunning {
                if island.widgets.widget(.clipboard) == nil { island.widgets.register(widget) }
            } else {
                island.widgets.unregister(.clipboard)
            }
        }
        sync()
        clipboardWidgetObservation = observeContinuously({ [clipboard] in _ = clipboard.isRunning }, onChange: sync)
    }

    /// The Shelf on the Island: its tile while it runs, and the Island as a
    /// place to drop files. The receiver refuses everything while the Shelf is
    /// off or the user does not want drops there.
    private func registerShelfOnIsland() {
        let tile = ShelfIslandWidget(shelf: shelf)
        let sync: @MainActor () -> Void = { [island, shelf] in
            if shelf.isRunning {
                if island.widgets.widget(.shelf) == nil { island.widgets.register(tile) }
            } else {
                island.widgets.unregister(.shelf)
            }
        }
        sync()
        shelfWidgetObservation = observeContinuously({ [shelf] in _ = shelf.isRunning }, onChange: sync)

        island.wrapContent = { [islandDropTarget] in islandDropTarget.wrap($0) }
        islandDropTarget.onStateChange = { [island] state in
            island.present(state.isIdle ? nil : IslandOverlay(height: 132) { ShelfIslandDropView(state: state) })
        }
        islandDropTarget.onReport = { [activities = modules.activities] in Self.reportRefusals(of: $0, to: activities) }
    }

    /// What the Shelf refused is said: the user must not believe a file safe
    /// that is not there. A count, never a name. (What it accepted, it says.)
    private static func reportRefusals(of report: ShelfAddReport, to activities: ActivityArbiter) {
        guard !report.refused.isEmpty else { return }
        activities.submit(ActivityRequest(
            source: .shelf, kind: .transfer, symbolName: "exclamationmark.triangle.fill", title: "Not added to Shelf",
            value: "\(report.refused.count)", tone: .warning, coalescingKey: "shelf.refused"
        ))
    }

    private func syncShelfTextReading() {
        guard creative.isRunning else { return shelf.recogniseText = nil }
        shelf.recogniseText = { [weak creative] url in creative?.recogniseText(in: url) }
    }

    // MARK: Connected features

    /// The switch of a connected feature, in MONO Control. Turning the weather
    /// on also puts it on the Island, where it is to be seen.
    func setConnected(_ feature: ConnectedFeature, _ isOn: Bool) {
        guard isOn else { return connectedConsent.withdraw(feature) }
        guard canConnect(feature) else { return }
        connectedConsent.allow(feature)
        if feature == ConnectedCatalog.weather { islandSettings.setWidget(.weather, enabled: true) }
        if feature == ConnectedCatalog.updates { updates.checkIfDue() }
    }

    /// False for updates in a copy that could not recognise them: agreeing
    /// to something that cannot work is not a choice.
    func canConnect(_ feature: ConnectedFeature) -> Bool { feature != ConnectedCatalog.updates || updates.isConfigured }

    func withdrawAllConnections() {
        for feature in ConnectedCatalog.all where connectedConsent.isAllowed(feature) { connectedConsent.withdraw(feature) }
    }

    // MARK: Shell actions

    /// Modules whose whole purpose is to record what the user does. Turning
    /// one on is marked `affectsPrivacy`, so nothing but the user can do it.
    static let modulesRecordingPersonalData: Set<ModuleID> = [.clipboard]

    /// The actions of the application itself, for the command palette and
    /// `mono://action/<id>`: open MONO Control, open one of its sections,
    /// show the welcome tour, turn a module on or off.
    ///
    /// Quitting MONO is deliberately not an action. Everything in the
    /// registry can be reached from a `mono://` URL and bound to a shortcut,
    /// and the only declaration that keeps a URL away is `isDestructive`,
    /// which would misdescribe quitting and force a confirmation on it. ⌘Q
    /// in MONO Control and "Quit" in the menu bar panel are one step from
    /// "Open MONO Control".
    func registerShellActions(_ shell: any AppActions) {
        shelf.openSettings = { [weak shell] in shell?.showSettings(.shelf) }
        monitor.openSettings = { [weak shell] in shell?.showSettings(.monitor) }
        openConnections = { [weak shell] in shell?.showSettings(.connections) }
        let actions = modules.actions
        let modules = modules

        actions.register(
            ModuleAction(
                id: ShellActionID.openControl, title: "Open MONO Control",
                subtitle: "Settings for MONO and every module",
                symbolName: "slider.horizontal.3", owner: nil, category: .general,
                keywords: ["settings", "preferences", "options", "configure"]
            ),
            availability: nil,
            handler: { [weak shell] in
                guard let shell else { return .unavailable(reason: "This action is not available") }
                shell.showSettings(nil)
                return .success()
            }
        )
        for section in SettingsSection.allCases where !section.isPlanned {
            actions.register(
                ModuleAction(
                    id: ShellActionID.settings(section), title: ShellActionID.settingsTitle(section),
                    subtitle: "Open in MONO Control",
                    symbolName: section.symbol, owner: nil, category: .settings,
                    keywords: ["settings", "preferences", "options", section.rawValue]
                ),
                availability: nil,
                handler: { [weak shell] in
                    guard let shell else { return .unavailable(reason: "This action is not available") }
                    shell.showSettings(section)
                    return .success()
                }
            )
        }
        actions.register(
            ModuleAction(
                id: ShellActionID.showWelcomeTour, title: "Show Welcome Tour",
                subtitle: "A short tour of MONO, in five steps",
                symbolName: "hand.wave", owner: nil, category: .general,
                keywords: ["onboarding", "introduction", "tour", "welcome", "help"]
            ),
            availability: nil,
            handler: { [weak shell] in
                guard let shell else { return .unavailable(reason: "This action is not available") }
                shell.showOnboarding()
                return .success()
            }
        )
        for descriptor in ModuleCatalog.all where descriptor.availability == .available {
            let id = descriptor.id
            let category = ActionCategory(rawValue: id.rawValue)
            actions.register(
                ModuleAction(
                    id: ShellActionID.enableModule(id), title: "Turn On \(descriptor.title)",
                    subtitle: "Start this module",
                    symbolName: descriptor.symbolName, owner: nil, category: category,
                    keywords: ["enable", "start", "activate", "module"],
                    affectsPrivacy: Self.modulesRecordingPersonalData.contains(id)
                ),
                availability: { modules.isEnabled(id) ? .unavailable(reason: "This module is already on") : .available },
                handler: {
                    await modules.setEnabled(id, true)
                    return Self.result(ofEnabling: id, state: modules.state(of: id))
                }
            )
            actions.register(
                ModuleAction(
                    id: ShellActionID.disableModule(id), title: "Turn Off \(descriptor.title)",
                    subtitle: "Stop this module. Its settings and data are kept",
                    symbolName: descriptor.symbolName, owner: nil, category: category,
                    keywords: ["disable", "stop", "deactivate", "module"]
                ),
                availability: { modules.isEnabled(id) ? .available : .unavailable(reason: "This module is already off") },
                handler: {
                    await modules.setEnabled(id, false)
                    return modules.isEnabled(id)
                        ? .failed(message: "The module could not be turned off")
                        : .success(message: "Module turned off")
                }
            )
        }
    }

    /// What turning a module on led to. Only `.running` is a success: a
    /// module that is switched on but blocked is reported as such.
    static func result(ofEnabling id: ModuleID, state: ModuleState) -> ActionResult {
        switch state {
        case .running, .suspended:
            .success(message: "Module turned on")
        case .blocked(.missingPermissions(let kinds)):
            kinds.first.map(ActionResult.permissionRequired) ?? .failed(message: "The module could not start")
        case .blocked(.dependencyNotRunning):
            .unavailable(reason: "A module this one depends on is not running")
        case .unavailable:
            .unavailable(reason: "This module is not available yet")
        case .failed, .disabled, .starting, .stopping:
            .failed(message: "The module could not start")
        }
    }

    /// Erases everything MONO stored: preferences (including custom shortcuts,
    /// module choices and agreements to connect), the Application Support
    /// folder and the answers kept from the network. The caller
    /// relaunches afterwards so no in-memory state outlives the data.
    public func eraseLocalData() throws {
        withdrawAllConnections()
        preferences.removeAll()
        LegacyIdentity.erase(for: info.bundleIdentifier)
        SparkleEngine.eraseTraces()
        LanguageApplier.apply(.system)
        try locations.removeApplicationData()
    }
}

/// Identifiers of the actions the application shell registers.
enum ShellActionID {
    static let openControl = "app.openControl"
    static let showWelcomeTour = "app.showWelcomeTour"

    static func settings(_ section: SettingsSection) -> String { "app.settings.\(section.rawValue)" }
    static func enableModule(_ id: ModuleID) -> String { "app.module.\(id.rawValue).enable" }
    static func disableModule(_ id: ModuleID) -> String { "app.module.\(id.rawValue).disable" }

    /// English key of the title of a section's action: "Island Settings".
    static func settingsTitle(_ section: SettingsSection) -> String {
        section == .about ? "About MONO" : "\(section.title) Settings"
    }

    /// The module that `actionID` turns on, if it is one of the shell's
    /// "turn on" actions. Lets the `mono://` gate apply one rule to both
    /// ways of asking (`mono://module/<id>/on` and this action).
    static func moduleEnabled(by actionID: String) -> ModuleID? {
        ModuleCatalog.all.map(\.id).first { enableModule($0) == actionID }
    }
}

// Updates speak neither of the journal nor of the connection's state: here is
// where they meet.

private extension UpdateExchange.Outcome {
    var journal: NetworkService.JournalEntry.Outcome {
        switch self {
        case .answered: .answered
        case .offline: .offline
        case .lowData: .lowData
        case .failed: .failed
        }
    }
}

private extension ConnectionState {
    var problem: UpdateProblem? {
        switch self {
        case .usable: nil
        case .offline: .offline
        case .lowData: .lowData
        }
    }
}

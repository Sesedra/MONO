// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import MonoIsland
import MonoStorage
import Observation

/// Entry point used by the `MONO` executable.
@MainActor
public enum MonoApplication {
    private static var controller: AppController?

    public static func run() {
        let application = NSApplication.shared
        let controller = AppController()
        Self.controller = controller
        application.delegate = controller
        // A menu bar utility: no Dock icon, no app switcher entry.
        application.setActivationPolicy(.accessory)
        application.run()
    }
}

/// The application's lifecycle: launch, windows, commands, termination.
@MainActor
public final class AppController: NSObject, NSApplicationDelegate {
    private var services: AppServices!
    private var statusItem: StatusItemController?
    private var settingsWindow: SettingsWindowController?
    private var onboardingWindow: OnboardingWindowController?
    private var settingsObservation: ObservationToken?
    private var isTerminating = false

    // MARK: Launch

    public func applicationDidFinishLaunching(_ notification: Notification) {
        if activateExistingInstanceIfAny() { return }
        // Before any preference is written, the import included.
        LanguageApplier.captureLaunchState()
        guard let copied = replaceLegacyCopy() else { return NSApp.terminate(nil) }

        let services = AppServices.live()
        self.services = services
        MonoLog.app.info("MONO \(services.info.version, privacy: .public) (\(services.info.build, privacy: .public)) launched")

        NSApp.mainMenu = MainMenuBuilder.build(target: self)
        applyAppearance()

        statusItem = StatusItemController(services: services, actions: self)
        statusItem?.setVisible(services.settings.showMenuBarIcon)

        services.island.onOpenSettings = { [weak self] in self?.showSettings(.island) }
        services.creative.openModuleSettings = { [weak self] in self?.showSettings(.creative) }
        services.shortcuts.register(AppServices.openControlShortcut) { [weak self] in
            self?.showSettings(nil)
        }

        // Permissions can change while MONO is in the background (the user is
        // in System Settings). Re-check on activation and unblock modules.
        services.permissions.onChange = { [weak services] in
            Task { await services?.modules.reevaluateBlockedModules() }
        }
        services.permissions.startObserving()

        settingsObservation = observeContinuously { [settings = services.settings] in
            _ = settings.appearance
            _ = settings.showMenuBarIcon
            _ = settings.language
        } onChange: { [weak self] in
            self?.settingsDidChange()
        }

        observeSystemSleep()

        Task {
            await services.modules.startEnabledModules()
            // One line of ground truth in the system log after launch settles.
            try? await Task.sleep(for: .seconds(1))
            services.updates.checkIfDue()
            let item = self.statusItem?.diagnosticDescription ?? "none"
            let island = services.island.state.logDescription
            MonoLog.app.notice("launch state: menu bar icon [\(item, privacy: .public)], island \(island, privacy: .public), shortcuts \(services.shortcuts.bindings.map { "\($0.id.rawValue)=\($0.status)" }.joined(separator: " "), privacy: .public)")
        }

        services.registerShellActions(self)
        if copied > 0 { explainNewIdentity() }

        // First launch, or a tour that was on screen when MONO last ended.
        if let step = OnboardingJournal(settings: services.settings).stepAtLaunch {
            presentOnboarding(at: step, recordsProgress: true)
        }
    }

    /// MONO is a single-instance app. A second launch hands over to the first.
    private func activateExistingInstanceIfAny() -> Bool {
        guard let identifier = Bundle.main.bundleIdentifier else { return false }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            .filter { $0 != .current }
        guard let existing = others.first else { return false }
        existing.activate()
        // Ask the running instance to show its window, then leave.
        // Addressed to that copy: another application may claim `mono://`.
        if let url = URL(string: "mono://settings"), let application = existing.bundleURL {
            NSWorkspace.shared.open([url], withApplicationAt: application, configuration: NSWorkspace.OpenConfiguration())
        }
        NSApp.terminate(nil)
        return true
    }

    /// The settings of the time when MONO had another identifier, once. A copy
    /// of that time still running shares the data folder: it is asked to quit,
    /// and nothing is read or opened before it is gone.
    /// - Returns: how many settings were copied; `nil` if that copy stays.
    private func replaceLegacyCopy() -> Int? {
        guard let identifier = Bundle.main.bundleIdentifier, identifier == LocalDataLocations.primaryBundleIdentifier else { return 0 }
        let old = NSRunningApplication.runningApplications(withBundleIdentifier: LegacyIdentity.bundleIdentifier)
        for copy in old { copy.terminate() }
        let deadline = Date.now.addingTimeInterval(10)
        // The run loop is what tells that an application ended.
        while old.contains(where: { !$0.isTerminated }), Date.now < deadline {
            RunLoop.current.run(until: .now.addingTimeInterval(0.05))
        }
        guard old.allSatisfy(\.isTerminated) else {
            let alert = NSAlert()
            alert.messageText = String(localized: "Another MONO is still open")
            alert.informativeText = String(localized: "It is an earlier version, and both would use the same data. Quit it, then open this one again.")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            return nil
        }
        let copied = LegacyIdentity.importPreferences(for: identifier)
        if copied > 0 { MonoLog.app.notice("\(copied, privacy: .public) settings taken over from the former identifier") }
        return copied
    }

    /// Once, after the import: what macOS ties to the identifier did not come.
    private func explainNewIdentity() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Your settings are here")
        alert.informativeText = String(localized: "To macOS this version of MONO is a new application: it will ask again for the permissions you had given. If MONO opened at login, turn that on again in General.")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: Sleep and wake

    private var sleepObservers: [any NSObjectProtocol] = []

    private var quiet = QuietPeriod()

    /// Modules pause their periodic work before the Mac sleeps, and while
    /// another user's session is on the displays, and pick it up after. The
    /// orchestrator does it for all of them in one place.
    private func observeSystemSleep() {
        let center = NSWorkspace.shared.notificationCenter
        func observe(_ name: Notification.Name, _ handler: @escaping @MainActor (AppController) -> Void) {
            sleepObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // Delivered on the main queue, as asked.
                MainActor.assumeIsolated {
                    guard let self else { return }
                    handler(self)
                }
            })
        }
        observe(NSWorkspace.willSleepNotification) { $0.fallQuiet(.systemSleep) }
        observe(NSWorkspace.didWakeNotification) { $0.pickUp(.systemSleep) }
        observe(NSWorkspace.sessionDidResignActiveNotification) { $0.fallQuiet(.anotherSession) }
        observe(NSWorkspace.sessionDidBecomeActiveNotification) { $0.pickUp(.anotherSession) }
    }

    private func fallQuiet(_ reason: QuietPeriod.Reason) {
        guard let services, quiet.begin(reason) else { return }
        services.metrics.suspend()
        Task { await services.modules.suspendAll() }
    }

    private func pickUp(_ reason: QuietPeriod.Reason) {
        guard let services, quiet.end(reason) else { return }
        services.metrics.resume()
        Task {
            await services.modules.resumeAll()
            // Once the connection had time to come back.
            try? await Task.sleep(for: .seconds(20))
            services.updates.checkIfDue()
        }
    }

    // MARK: Lifecycle

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Launching MONO again (Finder, Spotlight, `open`) shows MONO Control.
    /// This is also the way back in when the menu bar icon is hidden.
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings(nil)
        return true
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let services, !isTerminating else { return .terminateNow }
        isTerminating = true
        // Quitting with the welcome tour open is an interruption, not an
        // answer: it reopens at the same step next time.
        onboardingWindow?.prepareForTermination()
        // Stop every module (observers, timers, hot keys, windows) before exit.
        Task {
            // First: an update waiting for the button must not install itself.
            await services.updates.stop()
            await services.modules.stopAll()
            services.shortcuts.unregister(.openControl)
            services.permissions.stopObserving()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { handle(url) }
    }

    public func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // MARK: Settings changes

    private func settingsDidChange() {
        applyAppearance()
        statusItem?.setVisible(services.settings.showMenuBarIcon)
        LanguageApplier.apply(services.settings.language)
    }

    private func applyAppearance() {
        NSApp.appearance = services.settings.appearance.nsAppearance
    }

    // MARK: URL commands

    /// `mono://` commands, for automation and for handing over between
    /// instances. The grammar is `MonoURLCommand.parse`.
    ///
    /// Any application and any web page can open a `mono://` URL, so a URL
    /// is never the user. What an action declares decides what a URL may do:
    /// one that starts or resumes the recording of personal data
    /// (`affectsPrivacy`) or that deletes something (`isDestructive`) is not
    /// run; MONO Control opens on the pane where the user can do it
    /// themselves. The same holds for switching on a module that is off by
    /// default, and for every action of a module that acts on other
    /// applications (Windows): moving someone's window is not destructive,
    /// but a web page has no business doing it. And for an action that
    /// raises a surface taking the keyboard (`takesKeyboard`: the palette,
    /// the history): what the user was typing elsewhere would land in it. A measurement or demo copy
    /// launched with `-mono.automation.trusted YES` obeys everything (a web
    /// page cannot add a launch argument).
    ///
    /// The measurement commands (`mono://diagnostics/command`, `/windows`,
    /// `/update`) open a panel, place windows in a loop or press the buttons
    /// of the update pane: they exist for such a copy
    /// only, and are ignored by any other.
    func handle(_ url: URL) {
        guard services != nil else { return }
        #if DEBUG
        // Debug commands raise synthetic activities, change Island settings
        // and write PNG files where the URL says: for a copy launched for
        // automation only, like the measurements (QA3-62).
        if url.host == "debug" {
            if MonoURLCommand.isAutomationTrusted() {
                if handleDebugCommand(url) { return }
            } else {
                MonoLog.app.notice("mono://debug ignored, the copy was not launched for automation")
                return
            }
        }
        #endif
        guard let command = MonoURLCommand.parse(url) else {
            // The command only: a URL is written by whoever opened it.
            MonoLog.app.notice("ignored an unknown mono:// command")
            return
        }
        let registry = services.modules.actions
        if command.isMeasurement, !MonoURLCommand.isAutomationTrusted() {
            MonoLog.app.notice("mono:// measurement ignored, the copy was not launched for automation: \(command.logDescription, privacy: .public)")
            return
        }
        if command.needsUserPresence(action: registry.action), !MonoURLCommand.isAutomationTrusted() {
            MonoLog.app.notice("mono:// command needs the user: \(command.logDescription, privacy: .public)")
            showSettings(command.settingsSectionForConsent(action: registry.action))
            return
        }
        switch command {
        case .settings(let section):
            showSettings(section)
        case .islandToggle:
            // Not from the keyboard: the Island opens without taking Escape.
            services.island.toggleExpanded()
        case .islandHide:
            services.island.dismiss()
        case .islandShow:
            services.island.restore()
        case .onboarding:
            showOnboarding()
        case .action(let id):
            // mono://action/<id>: any action a running module or the shell exposes.
            let island = services.island
            let isIslandAction = registry.action(id)?.owner == .island
            Task {
                let result = await registry.run(id)
                // An Island action engages the keyboard, as it should when a
                // palette runs it. A URL is not the keyboard: give Escape back.
                if isIslandAction { island.releaseKeyboard() }
                // The identifier was validated by the parser; the result is
                // reduced to its kind. No message, no user content.
                MonoLog.app.notice("mono:// \(command.logDescription, privacy: .public): \(result.logDescription, privacy: .public)")
            }
        case .latencyDiagnostics:
            // Writes the Island's opening latency figures to the system log.
            let recorder = services.island.latency
            MonoLog.app.notice("island opening latency: \(recorder.summary ?? "no sample yet", privacy: .public)")
        case .commandDiagnostics:
            let services = services!
            Task {
                let line = await MeasurementCommands.command(services)
                MonoLog.app.notice("\(line, privacy: .public)")
            }
        case .windowsDiagnostics(let count):
            let line = MeasurementCommands.windows(services, count: count)
            MonoLog.app.notice("\(line, privacy: .public)")
        case .updateDiagnostics(let step):
            let line = MeasurementCommands.update(services, step)
            MeasurementCommands.report(line)
            MonoLog.app.notice("\(line, privacy: .public)")
        case .exercise(let sleeps):
            Task {
                let line = await MeasurementCommands.exercise(services, sleeps: sleeps)
                MeasurementCommands.report(line)
            }
        case .handDiagnostics(let seconds):
            Task {
                let line = await HandTrial.record(seconds: seconds)?.line ?? "hand trial: one is under way"
                MeasurementCommands.report(line)
                MonoLog.app.notice("\(line, privacy: .public)")
            }
        case .module(let id, let enabled):
            let modules = services.modules
            Task {
                await modules.setEnabled(id, enabled)
                MonoLog.app.notice("mono:// \(command.logDescription, privacy: .public): \(modules.state(of: id).logName, privacy: .public)")
            }
        #if DEBUG
        case .debugSnapshots(let directory):
            runDebugSnapshots(into: directory)
        #endif
        }
    }
}

extension ActionResult {
    /// The kind of result, for logs. Messages and reasons stay out: they are
    /// fixed texts today, but a log line must not depend on that.
    var logDescription: String {
        switch self {
        case .success: "success"
        case .unavailable: "unavailable"
        case .permissionRequired(let kind): "permission required (\(kind.rawValue))"
        case .cancelled: "cancelled"
        case .failed: "failed"
        }
    }
}

extension ModuleState {
    /// The state's name, for logs, without a failure's message.
    var logName: String {
        switch self {
        case .unavailable: "unavailable"
        case .disabled: "disabled"
        case .starting: "starting"
        case .running: "running"
        case .stopping: "stopping"
        case .blocked: "blocked"
        case .failed: "failed"
        case .suspended: "suspended"
        }
    }
}

/// A `mono://` command, parsed. Pure, so the routing is tested without
/// launching the application.
///
///     mono://settings            mono://settings/<section>
///     mono://island/toggle       mono://island/hide       mono://island/show
///     mono://module/<id>/on      mono://module/<id>/off
///     mono://action/<id>         (island.toggle, clipboard.showHistory, …)
///     mono://diagnostics/latency
///     mono://diagnostics/command          (measurement copies only)
///     mono://diagnostics/windows?count=N  (measurement copies only; N from 0 to 200, 20 by default; 0 reports the permission and places nothing)
///     mono://diagnostics/hand?seconds=N   (measurement copies only; N from 5 to 300, 60 by default; scripts/dev/hand.sh)
///     mono://diagnostics/exercise?sleep=1 (measurement copies only; one round of use, scripts/dev/endurance.sh)
///     mono://diagnostics/update?do=STEP   (measurement copies only; STEP is a case of `UpdateStep`, state by default)
///     mono://onboarding
enum MonoURLCommand: Equatable {
    case settings(SettingsSection?)
    case islandToggle
    case islandHide
    case islandShow
    case onboarding
    case action(String)
    case latencyDiagnostics
    /// Runs the palette's own measurement and logs its timings.
    case commandDiagnostics
    /// Runs `count` placements through Windows and logs timings and outcomes.
    case windowsDiagnostics(count: Int)
    /// Presses one button of the update pane and logs where updates stand.
    case updateDiagnostics(UpdateStep)
    /// Records what a person's use of the Island costs, in figures.
    case handDiagnostics(seconds: Int)
    /// One round of use, for an endurance run.
    case exercise(sleeps: Bool)
    case module(ModuleID, enabled: Bool)
    #if DEBUG
    case debugSnapshots(URL)
    #endif

    /// What a person can do about an update, and quitting, which matters while
    /// one is waiting. Agreeing is not in the list: no URL can do it.
    enum UpdateStep: String, CaseIterable {
        case state, check, download, cancel, install, skip, withdraw, quit
    }

    /// Zero places nothing: the line only says whether the permission is held,
    /// which a script must know before it asks for placements that would move
    /// the window in front.
    static let windowsDiagnosticsCounts = 0...200
    static let defaultWindowsDiagnosticsCount = 20

    /// Launch argument (argument domain only) that lets a measurement copy
    /// be driven entirely by URLs.
    static let automationArgument = "mono.automation.trusted"

    static func parse(_ url: URL) -> MonoURLCommand? {
        guard url.scheme?.lowercased() == "mono", let host = url.host else { return nil }
        let parts = Array(url.pathComponents.dropFirst())
        switch (host, parts.count) {
        case ("settings", 0):
            return .settings(nil)
        case ("settings", 1):
            // An unknown section opens MONO Control where it was.
            return .settings(SettingsSection(rawValue: parts[0]))
        case ("island", 1):
            switch parts[0] {
            case "toggle": return .islandToggle
            case "hide": return .islandHide
            case "show": return .islandShow
            default: return nil
            }
        case ("onboarding", 0):
            return .onboarding
        case ("action", 1):
            // Identifiers are dotted words. Anything else is not an action,
            // and is not worth a line in the log either.
            let id = parts[0]
            let allowed = id.unicodeScalars.allSatisfy {
                ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "."
            }
            guard allowed, !id.isEmpty, id.count <= 64 else { return nil }
            return .action(id)
        case ("diagnostics", 1) where parts[0] == "latency":
            return .latencyDiagnostics
        case ("diagnostics", 1) where parts[0] == "command":
            return .commandDiagnostics
        case ("diagnostics", 1) where parts[0] == "windows":
            // A number, clamped. Anything else is the default: the query
            // never reaches a log or a loop as it was written.
            let asked = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "count" }?.value.flatMap { Int($0) }
            let range = windowsDiagnosticsCounts
            let count = asked.map { min(max($0, range.lowerBound), range.upperBound) } ?? defaultWindowsDiagnosticsCount
            return .windowsDiagnostics(count: count)
        case ("diagnostics", 1) where parts[0] == "update":
            let asked = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "do" }?.value
            guard let asked else { return .updateDiagnostics(.state) }
            return UpdateStep(rawValue: asked).map { .updateDiagnostics($0) }
        case ("diagnostics", 1) where parts[0] == "exercise":
            return .exercise(sleeps: URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.contains { $0.name == "sleep" && $0.value == "1" } ?? false)
        case ("diagnostics", 1) where parts[0] == "hand":
            // A number, clamped, like the count of windows above.
            let asked = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "seconds" }?.value.flatMap { Int($0) }
            let range = HandTrialFigures.secondsRange
            return .handDiagnostics(seconds: asked.map { min(max($0, range.lowerBound), range.upperBound) } ?? HandTrialFigures.defaultSeconds)
        case ("module", 2):
            guard ["on", "off"].contains(parts[1]),
                  ModuleCatalog.all.contains(where: { $0.id.rawValue == parts[0] })
            else { return nil }
            return .module(ModuleID(parts[0]), enabled: parts[1] == "on")
        #if DEBUG
        case ("debug", 1) where parts[0] == "snapshots":
            let directory = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "dir" }?.value
            guard let directory, directory.hasPrefix("/") else { return nil }
            return .debugSnapshots(URL(fileURLWithPath: directory))
        #endif
        default:
            return nil
        }
    }

    /// True for a command that must come from the person at the Mac, not
    /// from whatever opened a URL.
    ///
    /// Nothing is listed here by name. An action is held back when it says
    /// of itself that it starts or resumes the recording of personal data
    /// (`affectsPrivacy`) or deletes something (`isDestructive`); so a module
    /// written later is covered by declaring its actions honestly. Switching
    /// on a module that is off by default is held back whichever way it is
    /// asked (`mono://module/<id>/on` or the shell's own action): modules are
    /// off by default because turning them on is the user's decision.
    ///
    /// One rule is about the module rather than the action: everything a
    /// module that acts on other applications offers is held back
    /// (`modulesActingOnOtherApplications`, Windows today).
    /// Placing a window deletes nothing and records nothing, but it reaches
    /// into another application on the say-so of whoever opened the URL; so
    /// does raising the layout picker or the permission explanation over
    /// the user's work. The user has the palette, the shortcuts and the
    /// menu bar for that.
    ///
    /// - Parameter lookup: the registry's `action(_:)`. An identifier that is
    ///   not registered needs nobody: running it does nothing.
    func needsUserPresence(action lookup: (String) -> ModuleAction?) -> Bool {
        switch self {
        case .module(let id, enabled: true):
            return Self.isOffByDefault(id)
        case .action(let id):
            if let module = ShellActionID.moduleEnabled(by: id), Self.isOffByDefault(module) { return true }
            guard let action = lookup(id) else { return false }
            if let owner = action.owner, Self.modulesActingOnOtherApplications.contains(owner) { return true }
            return action.affectsPrivacy || action.isDestructive || action.takesKeyboard
        default:
            return false
        }
    }

    /// Modules whose actions reach into other applications. None of their
    /// actions runs from a `mono://` URL unless the copy was launched for
    /// automation.
    static let modulesActingOnOtherApplications: Set<ModuleID> = [.windows]

    /// True for the commands that exist to measure a separate copy of MONO.
    /// They are obeyed only by a copy launched with the automation argument
    /// and ignored, with one line in the log, by any other: there is nothing
    /// for the user to consent to.
    var isMeasurement: Bool {
        switch self {
        case .commandDiagnostics, .windowsDiagnostics, .updateDiagnostics, .handDiagnostics, .exercise: true
        default: false
        }
    }

    private static func isOffByDefault(_ id: ModuleID) -> Bool {
        ModuleCatalog.all.first { $0.id == id }?.enabledByDefault != true
    }

    /// Where the user can do by hand what the URL asked for.
    func settingsSectionForConsent(action lookup: (String) -> ModuleAction?) -> SettingsSection? {
        switch self {
        case .module(let id, _):
            return SettingsSection(rawValue: id.rawValue)
        case .action(let id):
            if let module = ShellActionID.moduleEnabled(by: id) { return SettingsSection(rawValue: module.rawValue) }
            guard let action = lookup(id) else { return nil }
            return action.owner.flatMap { SettingsSection(rawValue: $0.rawValue) }
                ?? SettingsSection(rawValue: action.category.rawValue)
        default:
            return nil
        }
    }

    /// For logs: the command, never the URL's free text.
    var logDescription: String {
        switch self {
        case .settings(let section): "settings/\(section?.rawValue ?? "")"
        case .islandToggle: "island/toggle"
        case .islandHide: "island/hide"
        case .islandShow: "island/show"
        case .onboarding: "onboarding"
        case .action(let id): "action/\(id)"
        case .latencyDiagnostics: "diagnostics/latency"
        case .commandDiagnostics: "diagnostics/command"
        case .windowsDiagnostics(let count): "diagnostics/windows (\(count))"
        case .updateDiagnostics(let step): "diagnostics/update (\(step.rawValue))"
        case .exercise(let sleeps): "diagnostics/exercise (\(sleeps ? "sleep" : "plain"))"
        case .handDiagnostics(let seconds): "diagnostics/hand (\(seconds))"
        case .module(let id, let enabled): "module/\(id.rawValue)/\(enabled ? "on" : "off")"
        #if DEBUG
        case .debugSnapshots: "debug/snapshots"
        #endif
        }
    }

    static func isAutomationTrusted(
        arguments: [String: Any] = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
    ) -> Bool {
        switch arguments[automationArgument] {
        case let text as String: ["yes", "true", "1"].contains(text.lowercased())
        case let number as NSNumber: number.boolValue
        default: false
        }
    }
}

// MARK: - Actions

/// Commands the UI can invoke on the app shell.
@MainActor
protocol AppActions: AnyObject {
    func showSettings(_ section: SettingsSection?)
    func showOnboarding()
    func relaunch()
    func quit()
}

extension AppController: AppActions {
    func showSettings(_ section: SettingsSection?) {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(services: services, actions: self)
        }
        settingsWindow?.show(section: section)
    }

    /// The user asked for the welcome tour: an unfinished one resumes at the
    /// step where it stopped.
    func showOnboarding() {
        if let onboardingWindow, onboardingWindow.window != nil {
            onboardingWindow.bringToFront()
            return
        }
        let step = OnboardingJournal(settings: services.settings).stepOnRequest
        presentOnboarding(at: step, recordsProgress: true)
    }

    /// Shows one given step, to look at it (debug renders). Nothing is
    /// remembered: the user's own progress in the tour is left as it was.
    func showOnboarding(at step: OnboardingStep?) {
        guard let step else {
            showOnboarding()
            return
        }
        presentOnboarding(at: step, recordsProgress: false)
    }

    private func presentOnboarding(at step: OnboardingStep, recordsProgress: Bool) {
        if onboardingWindow == nil {
            onboardingWindow = OnboardingWindowController(services: services) { [weak self] in
                self?.onboardingWindow = nil
            }
        }
        onboardingWindow?.show(step: step, recordsProgress: recordsProgress)
    }

    /// Starts a fresh copy once this one has exited.
    func relaunch() {
        let path = services.info.bundlePath
        guard services.info.isBundled else {
            quit()
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Wait for this process to go away, then open the same bundle again.
        process.arguments = ["-c", "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.1; done; /usr/bin/open \"$0\"", path]
        try? process.run()
        quit()
    }

    func quit() {
        NSApp.terminate(nil)
    }

    @objc func showSettingsFromMenu(_ sender: Any?) { showSettings(nil) }
    @objc func showAboutFromMenu(_ sender: Any?) { showSettings(.about) }
}

#if DEBUG
extension AppController {
    var debugServices: AppServices { services }
    var debugSettingsWindow: NSWindow? { settingsWindow?.window }
    var debugOnboardingWindow: NSWindow? { onboardingWindow?.window }
    func debugShowQuickPanel() -> NSWindow? { statusItem?.showPanel() }
    func debugCloseQuickPanel() { statusItem?.closePanel() }
}
#endif

// MARK: - Main menu

/// An accessory app shows no menu bar of its own, but its windows still need
/// one for the standard key equivalents (⌘W, ⌘Q, ⌘C/⌘V in text fields, ⌘,).
@MainActor
enum MainMenuBuilder {
    static func build(target: AppController) -> NSMenu {
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(item("About MONO", #selector(AppController.showAboutFromMenu(_:)), "", target))
        appMenu.addItem(.separator())
        appMenu.addItem(item("Settings…", #selector(AppController.showSettingsFromMenu(_:)), ",", target))
        appMenu.addItem(.separator())
        appMenu.addItem(item("Quit MONO", #selector(NSApplication.terminate(_:)), "q", nil))
        main.addItem(submenu("MONO", appMenu))

        let edit = NSMenu(title: "Edit")
        edit.addItem(item("Undo", Selector(("undo:")), "z", nil))
        edit.addItem(item("Redo", Selector(("redo:")), "Z", nil))
        edit.addItem(.separator())
        edit.addItem(item("Cut", #selector(NSText.cut(_:)), "x", nil))
        edit.addItem(item("Copy", #selector(NSText.copy(_:)), "c", nil))
        edit.addItem(item("Paste", #selector(NSText.paste(_:)), "v", nil))
        edit.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a", nil))
        main.addItem(submenu("Edit", edit))

        let window = NSMenu(title: "Window")
        window.addItem(item("Close", #selector(NSWindow.performClose(_:)), "w", nil))
        window.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m", nil))
        main.addItem(submenu("Window", window))
        NSApp.windowsMenu = window

        return main
    }

    private static func item(_ title: String, _ action: Selector, _ key: String, _ target: AnyObject?) -> NSMenuItem {
        let item = NSMenuItem(title: NSLocalizedString(title, comment: ""), action: action, keyEquivalent: key)
        item.target = target
        return item
    }

    private static func submenu(_ title: String, _ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }
}

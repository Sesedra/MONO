// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoClipboard
import MonoCore
import MonoIsland
import MonoShortcuts
import MonoStorage
import Testing
@testable import MonoApp

// Iteration 03, Integration agent. The app shell's side of three decisions:
// one keyboard holder among MONO's surfaces and Escape only for an Island
// the user is driving (D21); actions that say what they can do and what they
// did, and a `mono://` policy read from their declarations (D20); a welcome
// tour that only an explicit action completes.
//
// No window, no key press, no preference of the real application.

/// Records what the shell was asked to do.
@MainActor
final class ShellRecorder: AppActions {
    private(set) var shownSections: [SettingsSection?] = []
    private(set) var onboardingRequests = 0
    private(set) var quitRequests = 0

    func showSettings(_ section: SettingsSection?) { shownSections.append(section) }
    func showOnboarding() { onboardingRequests += 1 }
    func relaunch() { quitRequests += 1 }
    func quit() { quitRequests += 1 }
}

/// The app's services with doubles underneath, and the real Escape monitor
/// on a fake hot key backend: what it registers is what the system would hold.
@MainActor
final class IntegrationRig {
    let preferences = InMemoryPreferences()
    let backend = StubBackend()
    let shell = ShellRecorder()
    let panel = StubPanel()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("mono-integration-\(UUID().uuidString)")
    var confirmsClear = false
    private(set) var services: AppServices!

    init() {
        let backend = backend, panel = panel
        let escape = EscapeKeyMonitor(backend: backend)
        services = AppServices(
            info: AppInfo(),
            preferences: preferences,
            permissionProbe: StubProbe(),
            hotKeyBackend: backend,
            loginItem: StubLoginItem(),
            islandEnvironment: {
                IslandEnvironment(
                    screens: { [ScreenDescriptor(
                        id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                        visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 876), isPrimary: true
                    )] },
                    power: StubPower(), sampler: SystemSampler(),
                    presentsPanel: false, observesSystemEvents: false, escapeMonitor: escape
                )
            },
            clipboardDirectory: directory,
            clipboardEnvironment: { [unowned self] in
                ClipboardEnvironment(
                    pasteboard: StubPasteboard(), scheduler: StubScheduler(),
                    frontmostApp: { nil }, secondsSinceUserInput: { 0 },
                    makePanel: { _ in panel }, confirmClear: { self.confirmsClear }
                )
            },
            permissionRequester: WiringRequester(),
            openPermissionSettings: { _ in },
            commandEnvironment: { InertEnvironments.command() },
            windowsEnvironment: { InertEnvironments.windows() }
        )
        services.registerShellActions(shell)
    }

    func start(clipboard: Bool = true) async {
        await services.modules.startEnabledModules()
        if clipboard { await services.modules.setEnabled(.clipboard, true) }
    }

    func wait(_ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<400 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    func finish() async {
        await services.modules.stopAll()
        try? FileManager.default.removeItem(at: directory)
    }

    /// True while a bare Escape is registered as a system-wide hot key.
    var escapeIsTaken: Bool {
        backend.live.values.contains { $0.keyCode == 53 && $0.modifiers.isEmpty }
    }

    var actions: ModuleActionRegistry { services.modules.actions }
    var focus: KeyboardFocusArbiter { services.modules.focus }
}

@MainActor
@Suite("Integration · one keyboard holder, and Escape only for an Island the user drives")
struct KeyboardFocusIntegrationTests {
    @Test("Island, Clipboard panel and a third surface: never two holders, and Escape registered only for the Island")
    func threeSurfaces() async {
        let rig = IntegrationRig()
        await rig.start()
        #expect(!rig.escapeIsTaken && rig.focus.holder == nil)

        // Opened from the menu bar or `mono://island/toggle`: passive.
        rig.services.island.toggleExpanded()
        #expect(rig.services.island.state == .pinned)
        #expect(!rig.escapeIsTaken, "an Island that is merely open leaves Escape to the app in front")
        rig.services.island.toggleExpanded()

        // Opened by a command: the Island holds the keyboard and Escape.
        #expect(await rig.actions.run(IslandModule.ActionID.open).isSuccess)
        #expect(rig.escapeIsTaken && rig.focus.holder == .island)

        // The history panel takes the keyboard: Escape is given back before
        // the panel is on screen, so it reaches the panel. The Island then
        // closes: open, it would sit on top of the panel's search field.
        rig.services.clipboard.showPanel()
        #expect(rig.panel.isVisible && rig.focus.holder == .clipboard)
        #expect(!rig.escapeIsTaken)
        #expect(!rig.services.island.holdsEscape)
        #expect(await rig.wait { rig.services.island.state == .compact })
        #expect(rig.panel.isVisible && rig.focus.holder == .clipboard, "the Island closing changes nothing for the panel")

        // A third surface (the layout picker, a palette) takes over: the panel closes.
        var pickerIsOpen = true
        rig.focus.acquire(.windowsPicker, owner: .windows) { pickerIsOpen = false }
        #expect(!rig.panel.isVisible && rig.focus.holder == .windowsPicker)
        #expect(!rig.escapeIsTaken)

        // A blocked action runs nothing, so it cannot take the keyboard from the picker.
        #expect(await rig.actions.run(IslandModule.ActionID.close) == .unavailable(reason: "The Island is not open"))
        #expect(pickerIsOpen && rig.focus.holder == .windowsPicker && !rig.escapeIsTaken)

        // The Island summoned from the keyboard: the picker yields.
        #expect(await rig.actions.run(IslandModule.ActionID.open).isSuccess)
        #expect(!pickerIsOpen && rig.focus.holder == .island && rig.escapeIsTaken)

        // And round again, the other way: the panel opens, the Island lets go and closes.
        rig.services.clipboard.showPanel()
        #expect(rig.focus.holder == .clipboard && !rig.escapeIsTaken && rig.panel.isVisible)
        #expect(await rig.wait { !rig.services.island.state.showsOpenSurface })
        rig.services.clipboard.hidePanel()
        #expect(rig.focus.holder == nil && !rig.escapeIsTaken)

        // A module switched off while it holds the keyboard lets go of it.
        rig.services.island.open(engagingKeyboard: true)
        #expect(rig.escapeIsTaken)
        await rig.services.modules.setEnabled(.island, false)
        #expect(!rig.escapeIsTaken && rig.focus.holder == nil)

        rig.services.clipboard.showPanel()
        #expect(rig.focus.holder == .clipboard)
        await rig.services.modules.setEnabled(.clipboard, false)
        #expect(rig.focus.holder == nil && !rig.panel.isVisible)
        await rig.finish()
        // Only the app's own shortcut may be left; never Escape.
        #expect(!rig.escapeIsTaken)
    }

    @Test("system sleep gives Escape back and wake does not take it again")
    func sleep() async {
        let rig = IntegrationRig()
        await rig.start(clipboard: false)
        #expect(await rig.actions.run(IslandModule.ActionID.toggle).isSuccess)
        #expect(rig.escapeIsTaken)
        await rig.services.modules.suspendAll()
        #expect(!rig.escapeIsTaken && rig.focus.holder == nil)
        await rig.services.modules.resumeAll()
        #expect(!rig.escapeIsTaken)
        await rig.finish()
    }
}

@MainActor
@Suite("Integration · the shell's actions")
struct ShellActionTests {
    @Test("the shell registers MONO Control, one action per real section, the tour, and on/off for each real module")
    func registered() async {
        let rig = IntegrationRig()
        await rig.start(clipboard: false)
        let shell = rig.actions.actions.filter { $0.owner == nil }
        let ids = Set(shell.map(\.id))

        #expect(ids.contains("app.openControl") && ids.contains("app.showWelcomeTour"))
        for section in SettingsSection.allCases {
            #expect(ids.contains("app.settings.\(section.rawValue)") == !section.isPlanned, "\(section)")
        }
        for descriptor in ModuleCatalog.all {
            let isReal = descriptor.availability == .available
            #expect(ids.contains("app.module.\(descriptor.id.rawValue).enable") == isReal, "\(descriptor.id)")
            #expect(ids.contains("app.module.\(descriptor.id.rawValue).disable") == isReal, "\(descriptor.id)")
        }
        #expect(!ids.contains { $0.lowercased().contains("quit") }, "quitting is deliberately not an action")
        #expect(!ids.contains { $0.lowercased().contains("erase") || $0.lowercased().contains("reset") })

        for action in shell {
            #expect(action.subtitle?.isEmpty == false && !action.keywords.isEmpty && !action.symbolName.isEmpty, "\(action.id)")
            #expect(!action.isDestructive, "\(action.id)")
        }
        #expect(shell.filter { $0.id.hasPrefix("app.settings.") }.allSatisfy { $0.category == .settings })
        #expect(rig.actions.action("app.settings.island")?.title == "Island Settings")
        #expect(rig.actions.action("app.settings.about")?.title == "About MONO")
        #expect(rig.actions.action("app.module.clipboard.enable")?.title == "Turn On Clipboard")
        #expect(rig.actions.action("app.module.clipboard.enable")?.category == .clipboard)

        // Only turning on what records personal data affects privacy.
        #expect(shell.filter(\.affectsPrivacy).map(\.id) == ["app.module.clipboard.enable"])
        // The modules' own actions are untouched by the shell's.
        #expect(rig.actions.action("island.toggle")?.owner == .island)
        await rig.finish()
    }

    @Test("the shell's actions do what they say and answer with what happened")
    func results() async {
        let rig = IntegrationRig()
        await rig.start(clipboard: false)
        let actions = rig.actions

        #expect(await actions.run("app.openControl") == .success())
        #expect(await actions.run("app.settings.privacy") == .success())
        #expect(await actions.run("app.settings.clipboard") == .success())
        #expect(rig.shell.shownSections == [nil, .privacy, .clipboard])
        #expect(await actions.run("app.settings.nowhere") == .unavailable(reason: "This action is not available"))
        #expect(await actions.run("app.showWelcomeTour") == .success())
        #expect(rig.shell.onboardingRequests == 1)

        // Modules: each direction is available only when it would change something.
        #expect(actions.availability(of: "app.module.island.enable") == .unavailable(reason: "This module is already on"))
        #expect(actions.availability(of: "app.module.island.disable") == .available)
        #expect(actions.availability(of: "app.module.clipboard.enable") == .available)
        #expect(actions.availability(of: "app.module.clipboard.disable") == .unavailable(reason: "This module is already off"))
        #expect(await actions.run("app.module.clipboard.disable") == .unavailable(reason: "This module is already off"))

        #expect(await actions.run("app.module.clipboard.enable") == .success(message: "Module turned on"))
        #expect(rig.services.modules.state(of: .clipboard) == .running)
        #expect(actions.action("clipboard.showHistory") != nil)
        #expect(await actions.run("app.module.clipboard.disable") == .success(message: "Module turned off"))
        #expect(rig.services.modules.state(of: .clipboard) == .disabled)
        #expect(actions.action("clipboard.showHistory") == nil)

        #expect(await actions.run("app.module.island.disable") == .success(message: "Module turned off"))
        #expect(!rig.services.island.isRunning)
        #expect(await actions.run("island.toggle") == .unavailable(reason: "This action is not available"))
        #expect(await actions.run("app.module.island.enable") == .success(message: "Module turned on"))
        #expect(rig.services.island.isRunning)
        #expect(rig.shell.quitRequests == 0)
        await rig.finish()
    }

    @Test("turning a module on is a success only if it runs: blocked and failed are reported as such")
    func enablingOutcomes() {
        #expect(AppServices.result(ofEnabling: .windows, state: .running) == .success(message: "Module turned on"))
        #expect(AppServices.result(ofEnabling: .windows, state: .blocked(.missingPermissions([.accessibility])))
            == .permissionRequired(.accessibility))
        #expect(AppServices.result(ofEnabling: .windows, state: .blocked(.dependencyNotRunning(.island)))
            == .unavailable(reason: "A module this one depends on is not running"))
        #expect(AppServices.result(ofEnabling: .monitor, state: .unavailable(plannedIteration: 4))
            == .unavailable(reason: "This module is not available yet"))
        for state in [ModuleState.failed(message: "secret detail"), .disabled, .starting, .stopping] {
            #expect(AppServices.result(ofEnabling: .clipboard, state: state) == .failed(message: "The module could not start"))
        }
    }

    @Test("a result is logged by its kind, never with its text")
    func logging() {
        #expect(ActionResult.success(message: "Island opened").logDescription == "success")
        #expect(ActionResult.unavailable(reason: "The Island is not open").logDescription == "unavailable")
        #expect(ActionResult.failed(message: "/Users/someone/private.txt").logDescription == "failed")
        #expect(ActionResult.cancelled.logDescription == "cancelled")
        #expect(ActionResult.permissionRequired(.accessibility).logDescription == "permission required (accessibility)")
        #expect(ModuleState.failed(message: "/Users/someone/private.txt").logName == "failed")
        #expect(ModuleState.blocked(.missingPermissions([.calendar])).logName == "blocked")
    }
}

@MainActor
@Suite("Integration · mono:// obeys what the actions declare")
struct URLPolicyTests {
    private func command(_ text: String) -> MonoURLCommand {
        MonoURLCommand.parse(URL(string: text)!)!
    }

    @Test("an action that affects privacy or destroys is not run from a URL; the others are")
    func byMetadata() async {
        let rig = IntegrationRig()
        await rig.start()
        let lookup = rig.actions.action

        // Every registered action, judged by its own declaration and nothing else.
        #expect(rig.actions.actions.count > 20)
        for action in rig.actions.actions {
            let needsUser = command("mono://action/\(action.id)").needsUserPresence(action: lookup)
            let turnsOnAnOffByDefaultModule = ShellActionID.moduleEnabled(by: action.id)
                .map { id in ModuleCatalog.all.first { $0.id == id }?.enabledByDefault != true } ?? false
            // Wave 2: everything Windows offers is held back as well (it acts on other applications).
            let actsOnOtherApplications = action.owner == .windows
            #expect(
                needsUser == (action.affectsPrivacy || action.isDestructive || action.takesKeyboard
                    || turnsOnAnOffByDefaultModule || actsOnOtherApplications),
                "\(action.id)"
            )
        }

        // Named, so a change of metadata that would open one of these is seen.
        // QA3-60: a surface that takes the keyboard is the user's to raise.
        #expect(command("mono://action/clipboard.showHistory").needsUserPresence(action: lookup))
        for held in ["clipboard.togglePause", "clipboard.resume", "clipboard.clear", "app.module.clipboard.enable"] {
            #expect(command("mono://action/\(held)").needsUserPresence(action: lookup), "\(held)")
            #expect(command("mono://action/\(held)").settingsSectionForConsent(action: lookup) == .clipboard, "\(held)")
        }
        for free in ["island.toggle", "island.open", "island.close", "island.hide", "island.show",
                     "clipboard.pause", "app.openControl", "app.settings.privacy", "app.showWelcomeTour",
                     "app.module.clipboard.disable", "app.module.island.disable", "app.module.island.enable"] {
            #expect(!command("mono://action/\(free)").needsUserPresence(action: lookup), "\(free)")
        }
        // Unknown, or its module is off: nothing would run, so nobody is needed.
        #expect(!command("mono://action/command.run").needsUserPresence(action: lookup))
        await rig.finish()
    }

    @Test("the gate does not depend on the action being registered when it is about switching a module on")
    func moduleSwitches() {
        let nothing: (String) -> ModuleAction? = { _ in nil }
        for descriptor in ModuleCatalog.all {
            let expected = !descriptor.enabledByDefault
            let id = descriptor.id.rawValue
            #expect(command("mono://module/\(id)/on").needsUserPresence(action: nothing) == expected, "\(id)")
            #expect(!command("mono://module/\(id)/off").needsUserPresence(action: nothing), "\(id)")
            #expect(command("mono://action/app.module.\(id).enable").needsUserPresence(action: nothing) == expected, "\(id)")
            #expect(!command("mono://action/app.module.\(id).disable").needsUserPresence(action: nothing), "\(id)")
            if expected {
                #expect(command("mono://module/\(id)/on").settingsSectionForConsent(action: nothing)?.rawValue == id)
                #expect(command("mono://action/app.module.\(id).enable").settingsSectionForConsent(action: nothing)?.rawValue == id)
            }
        }
        #expect(ShellActionID.moduleEnabled(by: "app.module.clipboard.enable") == .clipboard)
        #expect(ShellActionID.moduleEnabled(by: "app.module.clipboard.disable") == nil)
        #expect(ShellActionID.moduleEnabled(by: "app.module.unknown.enable") == nil)
    }

    @Test("a module written later is covered by declaring its actions honestly")
    func futureModule() {
        let registry = ModuleActionRegistry()
        registry.register(
            ModuleAction(id: "shelf.startRecording", title: "Record", symbolName: "circle", owner: .shelf, affectsPrivacy: true),
            availability: nil, handler: { .success() }
        )
        registry.register(
            ModuleAction(id: "windows.forgetLayouts", title: "Forget", symbolName: "trash", owner: .windows,
                         category: .windows, isDestructive: true),
            availability: nil, handler: { .success() }
        )
        registry.register(
            ModuleAction(id: "windows.leftHalf", title: "Left Half", symbolName: "rectangle", owner: .windows, category: .windows),
            availability: nil, handler: { .success() }
        )
        #expect(command("mono://action/shelf.startRecording").needsUserPresence(action: registry.action))
        #expect(command("mono://action/shelf.startRecording").settingsSectionForConsent(action: registry.action) == .shelf)
        #expect(command("mono://action/windows.forgetLayouts").needsUserPresence(action: registry.action))
        #expect(command("mono://action/windows.forgetLayouts").settingsSectionForConsent(action: registry.action) == .windows)
        // Changed on purpose in wave 2: placing a window is neither destructive
        // nor a recording, and is still not for a web page to do.
        #expect(command("mono://action/windows.leftHalf").needsUserPresence(action: registry.action))
        #expect(command("mono://action/windows.leftHalf").settingsSectionForConsent(action: registry.action) == .windows)
    }

    @Test("an Island action run for a URL does not keep Escape: the shell releases it")
    func urlDoesNotEngage() async {
        let rig = IntegrationRig()
        await rig.start(clipboard: false)
        // What `AppController.handle` does for `mono://action/island.open`.
        _ = await rig.actions.run("island.open")
        #expect(rig.escapeIsTaken, "run by a palette, the action engages the keyboard")
        rig.services.island.releaseKeyboard()
        #expect(!rig.escapeIsTaken)
        #expect(rig.services.island.state == .pinned)
        await rig.finish()
    }
}

@MainActor
@Suite("Integration · the welcome tour is completed only by an explicit action")
struct OnboardingTests {
    private func settings(_ values: [String: Any] = [:]) -> (AppSettings, InMemoryPreferences) {
        let store = InMemoryPreferences()
        for (key, value) in values {
            switch value {
            case let flag as Bool: store.set(flag, forKey: key)
            case let number as Int: store.set(number, forKey: key)
            case let text as String: store.set(text, forKey: key)
            default: break
            }
        }
        return (AppSettings(store: store), store)
    }

    /// What the next launch would do, read from what was persisted.
    private func relaunch(_ store: InMemoryPreferences) -> (settings: AppSettings, launch: OnboardingStep?, request: OnboardingStep) {
        let settings = AppSettings(store: store)
        let journal = OnboardingJournal(settings: settings)
        return (settings, journal.stepAtLaunch, journal.stepOnRequest)
    }

    @Test("first launch: the tour opens at the first step")
    func firstLaunch() {
        let (settings, _) = settings()
        #expect(OnboardingJournal(settings: settings).stepAtLaunch == .welcome)
        #expect(OnboardingJournal(settings: settings).stepOnRequest == .welcome)
        #expect(!settings.hasCompletedOnboarding)
    }

    @Test("the last button completes it, and nothing else does")
    func explicitCompletion() {
        let (settings, store) = settings()
        let session = OnboardingSession(settings: settings, recordsProgress: true)
        for step in OnboardingStep.allCases {
            session.didShow(step)
            #expect(!settings.hasCompletedOnboarding, "reaching \(step) is not completing")
        }
        #expect(settings.onboardingStep == OnboardingStep.ready.rawValue)

        session.userFinished()
        session.windowWillClose() // the button closes the window
        #expect(settings.hasCompletedOnboarding)
        #expect(settings.onboardingStep == nil && !settings.isOnboardingDeferred)

        let next = relaunch(store)
        #expect(next.settings.hasCompletedOnboarding)
        #expect(next.launch == nil, "never shown again unasked")
        #expect(next.request == .welcome, "asked for, it starts from the beginning")
    }

    @Test("quitting MONO with the tour open does not complete it: it reopens at the same step", arguments: OnboardingStep.allCases)
    func quitWhileOpen(step: OnboardingStep) {
        let (settings, store) = settings()
        let session = OnboardingSession(settings: settings, recordsProgress: true)
        session.didShow(.welcome)
        session.didShow(step)

        // ⌘Q, log-out, restart: AppKit may or may not close the window on the way.
        session.appWillTerminate()
        session.windowWillClose()

        let next = relaunch(store)
        #expect(!next.settings.hasCompletedOnboarding)
        #expect(!next.settings.isOnboardingDeferred)
        #expect(next.launch == step)
        #expect(next.request == step)
    }

    @Test("a new version installed over a running copy, or a crash: nothing is written, it reopens at the same step")
    func killedWhileOpen() {
        let (settings, store) = settings()
        let session = OnboardingSession(settings: settings, recordsProgress: true)
        session.didShow(.welcome)
        session.didShow(.modules)
        session.didShow(.connections)
        // The process ends here: no delegate call, no termination notice.
        let next = relaunch(store)
        #expect(!next.settings.hasCompletedOnboarding)
        #expect(next.launch == .connections)
    }

    @Test("closing the window does not complete it: it waits to be asked for, and resumes where it stopped")
    func closedByTheUser() {
        let (settings, store) = settings()
        let session = OnboardingSession(settings: settings, recordsProgress: true)
        session.didShow(.welcome)
        session.didShow(.modules)
        session.didShow(.home)
        session.windowWillClose()
        #expect(!settings.hasCompletedOnboarding)
        #expect(settings.isOnboardingDeferred)

        // The next launches leave the user alone.
        var next = relaunch(store)
        #expect(!next.settings.hasCompletedOnboarding)
        #expect(next.launch == nil)
        #expect(next.request == .home)

        // "Show Welcome": resumed at the step, and from then on it counts as
        // in progress again (a quit would bring it back).
        let resumed = OnboardingSession(settings: next.settings, recordsProgress: true)
        resumed.didShow(next.request)
        #expect(!next.settings.isOnboardingDeferred)
        resumed.didShow(.connections)
        resumed.appWillTerminate()
        next = relaunch(store)
        #expect(next.launch == .connections)

        // Finished this time.
        let last = OnboardingSession(settings: next.settings, recordsProgress: true)
        last.didShow(.ready)
        last.userFinished()
        last.windowWillClose()
        #expect(relaunch(store).settings.hasCompletedOnboarding)
        #expect(relaunch(store).launch == nil)
    }

    @Test("someone who completed the tour in an earlier version is never shown it unasked, and looking again changes nothing")
    func existingUsers() {
        let (settings, store) = settings(["app.hasCompletedOnboarding": true])
        #expect(OnboardingJournal(settings: settings).stepAtLaunch == nil)
        #expect(OnboardingJournal(settings: settings).stepOnRequest == .welcome)

        // They ask for it, walk two steps and close it.
        let session = OnboardingSession(settings: settings, recordsProgress: true)
        session.didShow(.welcome)
        session.didShow(.modules)
        session.windowWillClose()
        #expect(settings.hasCompletedOnboarding)
        #expect(settings.onboardingStep == nil && !settings.isOnboardingDeferred)
        #expect(store.allKeys().sorted() == ["app.hasCompletedOnboarding"])
        #expect(relaunch(store).launch == nil)
    }

    @Test("resuming resets no preference: only the tour's own three keys are ever written")
    func nothingElseIsTouched() {
        let existing: [String: Any] = [
            "app.appearance": "dark", "app.language": "fr", "app.showMenuBarIcon": false,
            "island.displayMode": "floating", "island.openTrigger": "click", "island.density": "compact",
            "module.island.enabled": false, "module.clipboard.enabled": true,
            "clipboard.paused": true, "clipboard.maxItems": 200, "shortcut.island.toggle": "custom",
        ]
        let (settings, store) = settings(existing)
        func snapshot() -> [String: String] {
            var values: [String: String] = [:]
            for key in store.allKeys() where existing[key] != nil {
                values[key] = store.string(forKey: key) ?? store.bool(forKey: key).map { "\($0)" }
                    ?? store.int(forKey: key).map { "\($0)" } ?? "?"
            }
            return values
        }
        let before = snapshot()
        #expect(before.count == existing.count)

        // Interrupted, relaunched, resumed, closed, resumed again, finished.
        var session = OnboardingSession(settings: settings, recordsProgress: true)
        session.didShow(.welcome)
        session.didShow(.connections)
        session.appWillTerminate()
        var next = relaunch(store)
        #expect(next.launch == .connections)
        session = OnboardingSession(settings: next.settings, recordsProgress: true)
        session.didShow(.connections)
        session.windowWillClose()
        next = relaunch(store)
        session = OnboardingSession(settings: next.settings, recordsProgress: true)
        session.didShow(next.request)
        #expect(snapshot() == before)
        #expect(Set(store.allKeys()).subtracting(existing.keys) == ["app.onboarding.step", "app.onboarding.deferred"])
        session.userFinished()

        #expect(snapshot() == before, "no existing preference was reset")
        #expect(Set(store.allKeys()).subtracting(existing.keys) == ["app.hasCompletedOnboarding", "app.onboarding.deferred"])
        #expect(next.settings.appearance == .dark && next.settings.language == .french && !next.settings.showMenuBarIcon)
    }

    @Test("looking at a step for documentation leaves the user's own progress alone")
    func documentationVisits() {
        let (settings, store) = settings()
        let own = OnboardingSession(settings: settings, recordsProgress: true)
        own.didShow(.modules)
        let keys = store.allKeys().sorted()

        let visit = OnboardingSession(settings: settings, recordsProgress: false)
        for step in OnboardingStep.allCases { visit.didShow(step) }
        visit.userFinished()
        visit.windowWillClose()
        #expect(!settings.hasCompletedOnboarding)
        #expect(settings.onboardingStep == OnboardingStep.modules.rawValue && !settings.isOnboardingDeferred)
        #expect(store.allKeys().sorted() == keys)
    }

    @Test("a step written by a newer build with more steps reads as the start, not as a crash")
    func unknownStep() {
        let (settings, _) = settings(["app.onboarding.step": 42])
        #expect(OnboardingJournal(settings: settings).stepAtLaunch == .welcome)
        #expect(OnboardingJournal(settings: settings).stepOnRequest == .welcome)
        let (negative, _) = self.settings(["app.onboarding.step": -3, "app.onboarding.deferred": true])
        #expect(OnboardingJournal(settings: negative).stepAtLaunch == nil)
        #expect(OnboardingJournal(settings: negative).stepOnRequest == .welcome)
    }

    @Test("the tour's progress survives a real relaunch, on disk")
    func persistsOnDisk() throws {
        let suite = "studio.sedra.mono.tests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let first = AppSettings(store: try #require(UserDefaultsPreferences(suiteName: suite)))
        let session = OnboardingSession(settings: first, recordsProgress: true)
        session.didShow(.home)
        session.windowWillClose()

        let second = AppSettings(store: try #require(UserDefaultsPreferences(suiteName: suite)))
        #expect(second.onboardingStep == OnboardingStep.home.rawValue)
        #expect(second.isOnboardingDeferred && !second.hasCompletedOnboarding)
        OnboardingSession(settings: second, recordsProgress: true).userFinished()

        let third = AppSettings(store: try #require(UserDefaultsPreferences(suiteName: suite)))
        #expect(third.hasCompletedOnboarding && third.onboardingStep == nil && !third.isOnboardingDeferred)
    }
}

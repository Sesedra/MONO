// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Testing
@testable import MonoIsland

@MainActor
@Suite("Island settings")
struct IslandSettingsTests {
    let preferences = InMemoryPreferences()

    @Test("defaults")
    func defaults() {
        let settings = IslandSettings(store: preferences)
        #expect(settings.displayMode == .auto)
        #expect(settings.screenPreference == .automatic)
        #expect(settings.openTrigger == .hover)
        #expect(settings.hoverDelayMilliseconds == 110)
        #expect(settings.restingStyle == .compact)
        #expect(settings.density == .regular)
        #expect(settings.widgetOrder.isEmpty)
        #expect(settings.disabledWidgets.isEmpty)
        #expect(settings.activityDuration == 2.8)
        #expect(!settings.isSilent)
        #expect(settings.showsPowerActivity)
        // Reading defaults writes nothing.
        #expect(preferences.allKeys().isEmpty)
    }

    @Test("moving a widget keeps the place of one another version of MONO brought")
    func foreignWidget() {
        let settings = IslandSettings(store: preferences)
        settings.widgetOrder = [.system, IslandWidgetID(rawValue: "later"), .battery]
        settings.moveWidget(.battery, by: -1, in: [.system, .battery])
        #expect(settings.widgetOrder.map(\.rawValue) == ["battery", "system", "later"])
    }

    @Test("every setting persists")
    func persistence() {
        let settings = IslandSettings(store: preferences)
        settings.displayMode = .onDemand
        settings.screenPreference = .display(uuid: "37D8832A-2D66-02CA-B9F7-8F30A301B230")
        settings.openTrigger = .click
        settings.hoverDelayMilliseconds = 340
        settings.restingStyle = .minimal
        settings.density = .comfortable
        settings.widgetOrder = [.system, .battery, .calendar]
        settings.disabledWidgets = [.nowPlaying, .clipboard]
        settings.activityDuration = 4.5
        settings.isSilent = true
        settings.showsPowerActivity = false

        let reloaded = IslandSettings(store: preferences)
        #expect(reloaded.displayMode == .onDemand)
        #expect(reloaded.screenPreference == .display(uuid: "37D8832A-2D66-02CA-B9F7-8F30A301B230"))
        #expect(reloaded.openTrigger == .click)
        #expect(reloaded.hoverDelayMilliseconds == 340)
        #expect(reloaded.restingStyle == .minimal)
        #expect(reloaded.density == .comfortable)
        #expect(reloaded.widgetOrder == [.system, .battery, .calendar])
        #expect(reloaded.disabledWidgets == [.nowPlaying, .clipboard])
        #expect(reloaded.activityDuration == 4.5)
        #expect(reloaded.isSilent)
        #expect(!reloaded.showsPowerActivity)

        // Back to automatic persists too.
        reloaded.screenPreference = .automatic
        #expect(IslandSettings(store: preferences).screenPreference == .automatic)
    }

    @Test("every mode round-trips", arguments: IslandDisplayMode.allCases)
    func modes(mode: IslandDisplayMode) {
        let store = InMemoryPreferences()
        IslandSettings(store: store).displayMode = mode
        #expect(IslandSettings(store: store).displayMode == mode)
    }

    @Test("out-of-range values are clamped when stored, when loaded and when used")
    func clamping() {
        let settings = IslandSettings(store: preferences)
        settings.hoverDelayMilliseconds = 5000
        settings.activityDuration = 60
        #expect(settings.configuration.hoverIntentDelay == .milliseconds(600))
        #expect(settings.configuration.activityDuration == .milliseconds(6000))
        let reloaded = IslandSettings(store: preferences)
        #expect(reloaded.hoverDelayMilliseconds == 600)
        #expect(reloaded.activityDuration == 6)

        reloaded.hoverDelayMilliseconds = -20
        reloaded.activityDuration = 0.1
        #expect(reloaded.configuration.hoverIntentDelay == .zero)
        #expect(reloaded.configuration.activityDuration == .milliseconds(1500))

        // Values written by hand (or by a future build) are clamped on load.
        preferences.set(99_999, forKey: "island.hoverDelayMilliseconds")
        preferences.set(Double.nan, forKey: "island.activityDuration")
        let odd = IslandSettings(store: preferences)
        #expect(odd.hoverDelayMilliseconds == 600)
        #expect(odd.activityDuration == 2.8)
    }

    @Test("the configuration carries the trigger, the resting style, the hover delay and the activity duration")
    func configuration() {
        let settings = IslandSettings(store: preferences)
        settings.openTrigger = .click
        settings.restingStyle = .minimal
        settings.hoverDelayMilliseconds = 0
        settings.activityDuration = 1.5
        let configuration = settings.configuration
        #expect(configuration.openTrigger == .click)
        #expect(configuration.restingStyle == .minimal)
        #expect(configuration.hoverIntentDelay == .zero)
        #expect(configuration.activityDuration == .milliseconds(1500))
    }

    @Test("iteration 01's 'Floating Island' switch, when off, becomes the notch mode")
    func migration() {
        preferences.set(false, forKey: "island.floatingOnNotchlessDisplays")
        #expect(IslandSettings(store: preferences).displayMode == .notch)

        let on = InMemoryPreferences()
        on.set(true, forKey: "island.floatingOnNotchlessDisplays")
        #expect(IslandSettings(store: on).displayMode == .auto)

        // A mode chosen since wins over the old switch.
        preferences.set(IslandDisplayMode.floating.rawValue, forKey: "island.displayMode")
        #expect(IslandSettings(store: preferences).displayMode == .floating)
    }

    @Test("values this build does not know fall back to the defaults")
    func unknownValues() {
        preferences.set("hologram", forKey: "island.displayMode")
        preferences.set("somewhere", forKey: "island.screenPreference")
        preferences.set("display:", forKey: "island.screenPreference")
        preferences.set("enormous", forKey: "island.density")
        preferences.set(Data("not json".utf8), forKey: "island.widgetOrder")
        let settings = IslandSettings(store: preferences)
        #expect(settings.displayMode == .auto)
        #expect(settings.screenPreference == .automatic)
        #expect(settings.density == .regular)
        #expect(settings.widgetOrder.isEmpty)
    }

    @Test("widgets are enabled unless disabled, and the choice persists")
    func widgetEnablement() {
        let settings = IslandSettings(store: preferences)
        #expect(settings.isWidgetEnabled(.battery))
        settings.setWidget(.battery, enabled: false)
        settings.setWidget(.system, enabled: false)
        settings.setWidget(.system, enabled: true)
        #expect(!settings.isWidgetEnabled(.battery))
        #expect(settings.isWidgetEnabled(.system))
        #expect(IslandSettings(store: preferences).disabledWidgets == [.battery])
    }

    @Test("moving a widget reorders the list, stops at the ends, and persists")
    func reorder() {
        let ids = ["a", "b", "c", "d"].map(IslandWidgetID.init(rawValue:))
        func moved(_ id: String, _ offset: Int) -> [String] {
            IslandSettings.reordered(ids, moving: IslandWidgetID(rawValue: id), by: offset).map(\.rawValue)
        }
        #expect(moved("c", -1) == ["a", "c", "b", "d"])
        #expect(moved("a", 1) == ["b", "a", "c", "d"])
        #expect(moved("a", -1) == ["a", "b", "c", "d"])
        #expect(moved("d", 1) == ["a", "b", "c", "d"])
        #expect(moved("a", 10) == ["b", "c", "d", "a"])
        #expect(moved("zzz", 1) == ["a", "b", "c", "d"])

        let settings = IslandSettings(store: preferences)
        settings.moveWidget(ids[3], by: -1, in: ids)
        #expect(IslandSettings(store: preferences).widgetOrder.map(\.rawValue) == ["a", "b", "d", "c"])
    }

    @Test("the stored order drives the registry: listed widgets first, new ones after by priority")
    func orderResolution() {
        let registry = IslandWidgetRegistry()
        registry.register(ProbeWidget("battery", priority: 100))
        registry.register(ProbeWidget("system", priority: 10))
        registry.register(ProbeWidget("new", priority: 50))
        let settings = IslandSettings(store: preferences)
        settings.widgetOrder = [.system, .battery]
        settings.setWidget(.battery, enabled: false)
        let resolved = registry.resolved(order: settings.widgetOrder, disabled: settings.disabledWidgets)
        #expect(resolved.map(\.id.rawValue) == ["system", "new"])
    }
}

@MainActor
@Suite("Island handle")
struct IslandHandleTests {
    @Test("the registry outlives the module and already holds the built-in widgets")
    func builtIns() {
        let handle = IslandHandle()
        #expect(handle.widgets.widgets.map(\.id) == [
            .battery, .companion, .system, .year, .clock, .flipCalendar, .coin, .lookAway,
        ])
        #expect(handle.widgets.widget(.battery) is BatteryWidget)
        #expect(handle.widgets.widget(.system) is SystemGlanceWidget)
        #expect(handle.widgets.resolved(order: [], disabled: [], optedIn: []).map(\.id) == [.battery, .companion, .system])
        #expect(!handle.isRunning)
        #expect(handle.battery == nil)
        #expect(handle.state == .disabled)
        // Nothing runs before the module starts.
        #expect(handle.power.holderCount == 0)
        #expect(!handle.power.isLive)
    }

    @Test("commands on a handle with no running Island do nothing")
    func commandsWhenStopped() {
        let handle = IslandHandle()
        handle.toggleExpanded()
        handle.open()
        handle.close()
        handle.setPinned(true)
        handle.dismiss()
        handle.restore()
        handle.setMenuBarContentVisible(true)
        #expect(handle.state == .disabled)
        #expect(handle.debugPresent(activity()) == .dropped(.noPresenter))
    }

    @Test("the module runs the handle's widgets, registers its shortcut and actions, and releases them all")
    func module() async throws {
        let preferences = InMemoryPreferences()
        let power = FakePower(.battery(42, pluggedIn: false))
        let escape = FakeEscapeMonitor()
        let handle = IslandHandle()
        let late = ProbeWidget("late")
        handle.widgets.register(late)
        let settings = IslandSettings(store: preferences)
        let manager = ModuleManager(
            preferences: preferences, permissions: NoPermissions(), shortcuts: NoShortcuts()
        )
        let descriptor = ModuleCatalog.island
        manager.register(descriptor) {
            IslandModule(settings: settings, handle: handle) {
                IslandEnvironment(
                    screens: { [Screens.notchless] }, power: power, sampler: FakeSampler(),
                    presentsPanel: false, observesSystemEvents: false, escapeMonitor: escape
                )
            }
        }

        await manager.setEnabled(.island, true)
        #expect(manager.state(of: .island) == .running)
        #expect(handle.isRunning)
        #expect(handle.state == .compact)
        #expect(handle.battery?.level == 42)
        #expect(power.isStarted)
        #expect(late.isStarted)
        #expect(manager.activities.hasPresenter)
        #expect(Set(manager.actions.actions.map(\.id)) == [
            "island.toggle", "island.open", "island.close", "island.hide", "island.show",
        ])

        // Actions and the handle drive the same controller. Since iteration
        // 03 an action answers with a result, so it is awaited (`run`).
        #expect(await manager.actions.run("island.toggle") == .success(message: "Island opened"))
        #expect(handle.state == .pinned)
        #expect(escape.isActive, "an action is a command: the Island it opens takes Escape")
        handle.close()
        #expect(handle.state == .dismissing)
        #expect(!escape.isActive)
        #expect(await manager.actions.run("island.open").isSuccess)
        #expect(handle.state == .pinned)
        handle.setPinned(false)
        #expect(handle.state == .expanded)
        #expect(await manager.actions.run("island.hide").isSuccess)
        #expect(handle.state == .hidden)
        #expect(await manager.actions.run("island.show").isSuccess)
        #expect(handle.state == .compact)

        // A module's activity reaches the Island through the shared arbiter.
        let request = activity("copied")
        manager.activities.submit(request)
        #expect(await eventually { handle.state == .activity(request) })

        // Sleep and wake through the module manager.
        await manager.suspendAll()
        #expect(handle.state == .compact)
        #expect(!manager.activities.hasPresenter)
        await manager.resumeAll()
        #expect(manager.activities.hasPresenter)

        await manager.setEnabled(.island, false)
        #expect(!handle.isRunning)
        #expect(handle.state == .disabled)
        #expect(handle.battery == nil)
        #expect(!power.isStarted)
        #expect(!late.isStarted)
        #expect(!escape.isActive)
        #expect(!manager.activities.hasPresenter)
        #expect(manager.actions.actions.isEmpty)
        #expect(!manager.actions.perform("island.toggle"))
        #expect(handle.power.holderCount == 0)
        // The registry is still there for the next start.
        #expect(handle.widgets.widgets.count == 9)

        await manager.setEnabled(.island, true)
        #expect(handle.state == .compact)
        #expect(late.log.filter { $0 == "start" || $0 == "stop" } == ["start", "stop", "start"])
        #expect(!late.isVisible)
        await manager.stopAll()
    }
}

@MainActor
@Suite("Power feed")
struct IslandPowerFeedTests {
    @Test("the source runs only while the feed is bound and someone holds it")
    func holding() {
        let source = FakePower(.battery(70, pluggedIn: false))
        let feed = IslandPowerFeed()
        feed.acquire()
        #expect(!feed.isLive)

        feed.bind(source)
        #expect(source.isStarted && feed.isLive)
        #expect(feed.state.level == 70)

        feed.acquire()
        feed.release()
        #expect(source.isStarted)
        feed.release()
        #expect(!source.isStarted && !feed.isLive)
        // Releasing more than was acquired is harmless.
        feed.release()
        #expect(feed.holderCount == 0)

        feed.acquire()
        #expect(source.isStarted)
        feed.unbind()
        #expect(!source.isStarted && !feed.isBound)
        #expect(source.startCount == 2 && source.stopCount == 2)
    }

    @Test("listeners hear changes with the previous state, not the starting point, and not after removal")
    func listeners() {
        let source = FakePower(.battery(70, pluggedIn: false))
        let feed = IslandPowerFeed()
        var heard: [(Int?, Int?)] = []
        let token = feed.addListener { previous, current in heard.append((previous.level, current.level)) }
        feed.bind(source)
        feed.acquire()
        #expect(heard.isEmpty)

        source.emit(.battery(69, pluggedIn: false))
        source.emit(.battery(69, pluggedIn: false))
        #expect(heard.count == 1)
        #expect(heard[0].0 == 70 && heard[0].1 == 69)

        feed.removeListener(token)
        source.emit(.battery(68, pluggedIn: false))
        #expect(heard.count == 1)
        #expect(feed.state.level == 68)
    }

    @Test("a refresh updates the state without telling listeners")
    func refresh() {
        let source = FakePower(.battery(70, pluggedIn: false))
        let feed = IslandPowerFeed()
        var count = 0
        _ = feed.addListener { _, _ in count += 1 }
        feed.bind(source)
        feed.acquire()
        source.current = .battery(90, pluggedIn: true, charging: true)
        feed.refresh()
        #expect(feed.state.level == 90)
        #expect(count == 0)
    }
}

@MainActor
@Suite("Island latency")
struct IslandLatencyTests {
    @Test("no samples, no percentiles")
    func empty() {
        let recorder = IslandLatencyRecorder()
        #expect(recorder.p50 == nil && recorder.p95 == nil)
        #expect(recorder.summary == nil)
    }

    @Test("percentiles use the nearest rank")
    func percentiles() {
        let recorder = IslandLatencyRecorder()
        for value in [50, 10, 40, 20, 30] { recorder.record(.milliseconds(value)) }
        #expect(recorder.p50 == .milliseconds(30))
        #expect(recorder.p95 == .milliseconds(50))
        #expect(recorder.percentile(0) == .milliseconds(10))
        #expect(recorder.percentile(1) == .milliseconds(50))
        #expect(recorder.percentile(7) == .milliseconds(50))
        #expect(recorder.summary == "p50 30.0 ms, p95 50.0 ms (n=5)")

        let hundred = IslandLatencyRecorder()
        for value in 1...100 { hundred.record(.milliseconds(value)) }
        #expect(hundred.p50 == .milliseconds(50))
        #expect(hundred.p95 == .milliseconds(95))
    }

    @Test("only the last 200 samples are kept")
    func capacity() {
        let recorder = IslandLatencyRecorder()
        for value in 1...250 { recorder.record(.milliseconds(value)) }
        #expect(recorder.samples.count == 200)
        #expect(recorder.samples.first == .milliseconds(51))
        #expect(recorder.samples.last == .milliseconds(250))
        recorder.reset()
        #expect(recorder.samples.isEmpty)
    }

    @Test("a measurement runs from begin to end, once, and can be abandoned")
    func measuring() {
        let recorder = IslandLatencyRecorder()
        let start = ContinuousClock.now
        recorder.end(at: start)
        #expect(recorder.samples.isEmpty)

        recorder.begin(at: start)
        #expect(recorder.isMeasuring)
        recorder.end(at: start + .milliseconds(12))
        #expect(recorder.samples == [.milliseconds(12)])
        recorder.end(at: start + .milliseconds(40))
        #expect(recorder.samples.count == 1)

        recorder.begin(at: start)
        recorder.cancel()
        recorder.end(at: start + .milliseconds(5))
        #expect(recorder.samples.count == 1)
    }
}

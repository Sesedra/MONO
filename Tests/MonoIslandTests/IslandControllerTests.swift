// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import MonoCore
import Testing
@testable import MonoIsland

@MainActor
@Suite("Island controller")
struct IslandControllerTests {
    // MARK: Lifecycle

    @Test("start brings services up and shows real battery state")
    func start() {
        let rig = IslandRig()
        rig.controller.start()

        #expect(rig.controller.isRunning)
        #expect(rig.power.isStarted)
        #expect(rig.controller.state == .compact)
        #expect(rig.feed.state.level == 60)
        #expect(rig.controller.model.placement?.mode == .floating)
        #expect(rig.controller.startedWidgetIDs == [.battery, .system])
        #expect(rig.controller.isActivityPresenter)
        #expect(rig.arbiter.hasPresenter)
        #expect(!rig.controller.showsWidgets)
        #expect(rig.systemWidget?.isSampling == false)
        #expect(rig.sampler.sampleCount == 0)
        rig.controller.stop()
    }

    @Test("stop is effective: no timer, task, observer, observation, presenter, monitor or started widget is left")
    func stop() async {
        let probe = ProbeWidget("probe")
        let rig = IslandRig()
        rig.registry.register(probe)
        rig.controller.start()
        // From the keyboard, so that Escape, the watch for clicks elsewhere
        // and the keyboard holder are all live when `stop()` is called.
        rig.controller.toggleExpanded(engagingKeyboard: true)
        rig.controller.setPinned(false)
        rig.controller.submit(activity("While open"))
        #expect(rig.controller.state == .expanded)
        #expect(rig.controller.activeTimerCount == 2)
        #expect(rig.systemWidget?.isSampling == true)
        #expect(rig.escape.isActive && rig.attention.isActive && rig.focus.holder == .island)
        #expect(probe.isStarted && probe.isVisible)

        rig.controller.stop()

        #expect(!rig.controller.isRunning)
        #expect(rig.controller.state == .disabled)
        #expect(rig.controller.model.state == .disabled)
        #expect(rig.controller.activeTimerCount == 0)
        #expect(!rig.controller.hasPendingTask)
        #expect(rig.controller.observerCount == 0)
        #expect(rig.controller.observationCount == 0)
        #expect(!rig.controller.hasPanel)
        // Activities
        #expect(!rig.controller.isActivityPresenter)
        #expect(!rig.arbiter.hasPresenter)
        #expect(rig.arbiter.current == nil && rig.arbiter.pending.isEmpty)
        // Escape
        #expect(!rig.escape.isActive)
        #expect(!rig.controller.isEscapeMonitored)
        // Widgets
        #expect(rig.controller.startedWidgetIDs.isEmpty)
        #expect(rig.controller.model.widgets.isEmpty)
        #expect(!probe.isStarted && !probe.isVisible)
        #expect(probe.log == ["start", "visible", "hidden", "stop"])
        #expect(rig.systemWidget?.isSampling == false)
        #expect(rig.systemWidget?.snapshot == nil)
        #expect(rig.batteryWidget?.isStarted == false)
        // Power
        #expect(!rig.power.isStarted)
        #expect(rig.power.stopCount == 1)
        #expect(rig.feed.holderCount == 0)
        #expect(rig.feed.listenerCount == 0)
        #expect(!rig.feed.isBound && !rig.feed.isLive)

        // Nothing sampled after the stop.
        let frozen = rig.sampler.sampleCount
        await settle(.milliseconds(80))
        #expect(rig.sampler.sampleCount == frozen)

        // Stopping twice is harmless.
        rig.controller.stop()
        #expect(rig.power.stopCount == 1)
        #expect(probe.log == ["start", "visible", "hidden", "stop"])
    }

    @Test("nothing reaches a stopped Island")
    func noEventsAfterStop() {
        let rig = IslandRig()
        rig.controller.start()
        rig.controller.stop()

        rig.power.emit(.battery(60, pluggedIn: true, charging: true))
        rig.controller.toggleExpanded()
        rig.controller.open()
        rig.controller.setPinned(true)
        rig.controller.restore()
        rig.controller.setMenuBarContentVisible(true)
        rig.controller.systemWillSleep()
        rig.controller.systemDidWake()
        rig.controller.refreshPlacement()
        #expect(rig.controller.submit(activity()) == .dropped(.noPresenter))
        rig.escape.press()

        #expect(rig.controller.state == .disabled)
        #expect(rig.controller.activeTimerCount == 0)
        #expect(!rig.controller.showsWidgets)
        #expect(!rig.arbiter.hasPresenter)
    }

    @Test("a stopped Island starts again cleanly")
    func restart() {
        let rig = IslandRig()
        rig.controller.start()
        rig.controller.toggleExpanded()
        rig.controller.stop()
        rig.controller.start()
        #expect(rig.controller.state == .compact)
        #expect(rig.power.isStarted)
        #expect(rig.controller.startedWidgetIDs == [.battery, .system])
        #expect(rig.arbiter.hasPresenter)
        rig.controller.stop()
        #expect(rig.feed.holderCount == 0)
    }

    // MARK: Opening, pinning, closing

    @Test("the shortcut opens pinned and closes through dismissing")
    func toggle() async {
        let rig = IslandRig()
        rig.controller.start()
        rig.controller.toggleExpanded()
        #expect(rig.controller.state == .pinned)
        #expect(rig.controller.model.isPinned)

        rig.controller.toggleExpanded()
        #expect(rig.controller.state == .dismissing)
        #expect(await eventually { rig.controller.state == .compact })
        #expect(rig.controller.activeTimerCount == 0)
        rig.controller.stop()
    }

    @Test("a real hover opens after the configured delay and a real exit closes after the grace")
    func hoverTimers() async {
        let rig = IslandRig { $0.hoverDelayMilliseconds = 20 }
        rig.controller.start()
        rig.controller.send(.pointerEntered)
        #expect(rig.controller.state == .hover)
        #expect(await eventually { rig.controller.state == .expanded })

        rig.controller.send(.pointerExited)
        #expect(await eventually { rig.controller.state == .dismissing })
        #expect(await eventually { rig.controller.state == .compact })
        rig.controller.stop()
    }

    @Test("a pointer travelling over the Island does not open it; one that settles does")
    func pointerTolerance() async {
        let rig = IslandRig { $0.hoverDelayMilliseconds = 600 }
        rig.controller.start()
        rig.controller.send(.pointerEntered)
        // 40 points every 10 ms, for longer than the hover delay: travelling.
        // The wait restarts at each sample.
        for step in 0..<70 {
            rig.controller.pointerDidMove(to: CGPoint(x: Double(step) * 40, y: 0), at: 100 + Double(step) * 0.01)
            await settle(.milliseconds(10))
        }
        #expect(rig.controller.state == .hover)

        // It stops moving: the Island opens.
        #expect(await eventually { rig.controller.state == .expanded })

        // Movement over an open Island is not looked at.
        rig.controller.pointerDidMove(to: CGPoint(x: 0, y: 0), at: 200)
        rig.controller.pointerDidMove(to: CGPoint(x: 500, y: 0), at: 200.01)
        #expect(rig.controller.state == .expanded)
        rig.controller.stop()
    }

    @Test("the pin control keeps an expanded Island open without the pointer")
    func pin() async {
        let rig = IslandRig()
        rig.controller.start()
        rig.controller.send(.clicked)
        #expect(rig.controller.state == .expanded)
        rig.controller.model.onSetPinned?(true)
        #expect(rig.controller.state == .pinned)
        rig.controller.send(.pointerEntered)
        rig.controller.send(.pointerExited)
        await settle(.milliseconds(300))
        #expect(rig.controller.state == .pinned)
        rig.controller.stop()
    }

    // MARK: Escape

    // Iteration 03 (decision D21) changed the rule these two tests state. In
    // iteration 02 Escape was held for as long as the Island was open.

    @Test("Escape is held only while the user drives the open Island, never because it is merely open")
    func escapeMonitoring() async {
        let rig = IslandRig()
        rig.controller.start()
        #expect(!rig.escape.isActive)

        // Opened by hover: passive. Escape still reaches the app in front.
        rig.controller.send(.pointerEntered)
        #expect(rig.controller.state == .hover)
        rig.controller.send(.timerFired(.hoverIntent))
        #expect(rig.controller.state == .expanded)
        #expect(!rig.escape.isActive)

        // A click on it: the user is working with the Island.
        rig.controller.send(.clicked)
        #expect(rig.escape.isActive)
        #expect(rig.focus.holder == .island)

        // Expanded to pinned and back: still one activation.
        rig.controller.setPinned(true)
        rig.controller.setPinned(false)
        rig.controller.setPinned(true)
        #expect(rig.escape.isActive)
        #expect(rig.escape.activationCount == 1)

        // Pinned and left: Escape is given back, the Island stays.
        rig.controller.send(.pointerExited)
        #expect(rig.controller.state == .pinned)
        #expect(!rig.escape.isActive)
        #expect(rig.escape.deactivationCount == 1)
        #expect(rig.focus.holder == nil)
        rig.escape.press()
        #expect(rig.controller.state == .pinned, "nothing is listening")

        // The shortcut closes it, and reopening from the keyboard during the
        // close takes Escape.
        rig.controller.toggleExpanded(engagingKeyboard: true)
        #expect(rig.controller.state == .dismissing)
        #expect(!rig.escape.isActive)
        rig.controller.toggleExpanded(engagingKeyboard: true)
        #expect(rig.controller.state == .pinned)
        #expect(rig.escape.isActive)

        rig.escape.press()
        #expect(rig.controller.state == .dismissing)
        #expect(!rig.escape.isActive)
        #expect(await eventually { rig.controller.state == .compact })
        #expect(!rig.escape.isActive)

        // An activity is not something Escape closes.
        rig.controller.submit(activity())
        #expect(rig.controller.state.isVisible && !rig.controller.state.isOpen)
        #expect(!rig.escape.isActive)

        rig.controller.stop()
        #expect(rig.escape.activationCount == rig.escape.deactivationCount)
    }

    @Test("Escape pressed when nothing is open does nothing; opened without the keyboard, the Island never takes it")
    func escapeEdges() {
        let rig = IslandRig()
        rig.controller.start()
        rig.escape.press()
        #expect(rig.controller.state == .compact)

        // Menu bar, `mono://`: pinned, and Escape is left alone.
        rig.controller.toggleExpanded()
        #expect(rig.controller.state == .pinned)
        #expect(!rig.escape.isActive)
        #expect(rig.escape.activationCount == 0)

        // From the keyboard, then hidden: given back.
        rig.controller.open(engagingKeyboard: true)
        #expect(rig.escape.isActive)
        rig.controller.dismiss()
        #expect(rig.controller.state == .hidden)
        #expect(!rig.escape.isActive)
        rig.controller.stop()
    }

    // MARK: Widgets

    @Test("widgets start with the Island, become visible when it opens and hidden when it has closed")
    func widgetLifetime() async {
        let probe = ProbeWidget("probe")
        let rig = IslandRig(builtIns: false)
        rig.registry.register(probe)
        #expect(probe.log.isEmpty)

        rig.controller.start()
        #expect(probe.log == ["start"])

        rig.controller.toggleExpanded()
        #expect(probe.log == ["start", "visible"])

        // Still visible while the content fades out.
        rig.controller.toggleExpanded()
        #expect(rig.controller.state == .dismissing)
        #expect(probe.isVisible)

        #expect(await eventually { rig.controller.state == .compact })
        #expect(probe.log == ["start", "visible", "hidden"])

        // Reopening during the close does not flicker the visibility.
        rig.controller.toggleExpanded()
        rig.controller.toggleExpanded()
        rig.controller.toggleExpanded()
        #expect(rig.controller.state == .pinned)
        #expect(probe.log == ["start", "visible", "hidden", "visible"])

        rig.controller.stop()
        #expect(probe.log == ["start", "visible", "hidden", "visible", "hidden", "stop"])
    }

    @Test("an activity does not make widgets visible")
    func activityKeepsWidgetsHidden() {
        let probe = ProbeWidget("probe")
        let rig = IslandRig(builtIns: false)
        rig.registry.register(probe)
        rig.controller.start()
        rig.controller.submit(activity())
        #expect(rig.controller.state.isVisible)
        #expect(!probe.isVisible)
        rig.controller.stop()
    }

    @Test("disabling a widget stops it at once; enabling it starts it, visible if the Island is open")
    func widgetEnableDisable() async {
        let first = ProbeWidget("first", priority: 2)
        let second = ProbeWidget("second", priority: 1)
        let rig = IslandRig(builtIns: false) { $0.setWidget(IslandWidgetID(rawValue: "second"), enabled: false) }
        rig.registry.register(first)
        rig.registry.register(second)
        rig.controller.start()
        #expect(rig.controller.startedWidgetIDs.map(\.rawValue) == ["first"])
        #expect(second.log.isEmpty)

        rig.controller.toggleExpanded()
        rig.settings.setWidget(second.id, enabled: true)
        #expect(await eventually { second.isStarted })
        #expect(second.log == ["start", "visible"])
        #expect(rig.controller.model.widgets.map(\.id.rawValue) == ["first", "second"])

        rig.settings.setWidget(first.id, enabled: false)
        #expect(await eventually { !first.isStarted })
        #expect(first.log == ["start", "visible", "hidden", "stop"])
        #expect(rig.controller.model.widgets.map(\.id.rawValue) == ["second"])
        rig.controller.stop()
        #expect(first.log == ["start", "visible", "hidden", "stop"])
    }

    @Test("reordering changes the order shown without restarting anything")
    func widgetReorder() async {
        let a = ProbeWidget("a", priority: 3)
        let b = ProbeWidget("b", priority: 2)
        let c = ProbeWidget("c", priority: 1)
        let rig = IslandRig(builtIns: false)
        for widget in [a, b, c] { rig.registry.register(widget) }
        rig.controller.start()
        #expect(rig.controller.model.widgets.map(\.id.rawValue) == ["a", "b", "c"])

        rig.settings.moveWidget(c.id, by: -2, in: rig.controller.model.widgets.map(\.id))
        #expect(await eventually { rig.controller.model.widgets.map(\.id.rawValue) == ["c", "a", "b"] })
        #expect(rig.settings.widgetOrder.map(\.rawValue) == ["c", "a", "b"])
        for widget in [a, b, c] { #expect(widget.log == ["start"]) }
        rig.controller.stop()
    }

    @Test("a widget registered while the Island runs is started; one that is replaced or removed is stopped")
    func widgetRegistryChanges() async {
        let rig = IslandRig(builtIns: false)
        rig.controller.start()
        #expect(rig.controller.startedWidgetIDs.isEmpty)

        let late = ProbeWidget("late")
        rig.registry.register(late)
        #expect(await eventually { late.isStarted })

        let replacement = ProbeWidget("late")
        rig.registry.register(replacement)
        #expect(await eventually { replacement.isStarted })
        #expect(late.log == ["start", "stop"])

        rig.registry.unregister(replacement.id)
        #expect(await eventually { !replacement.isStarted })
        #expect(rig.controller.startedWidgetIDs.isEmpty)
        rig.controller.stop()
    }

    @Test("a widget that cannot show anything keeps its tile, gives up its compact slot, and has no detail")
    func unavailableWidget() async {
        let battery = ProbeWidget("battery", priority: 2, compact: .standard)
        let calendar = ProbeWidget("calendar", priority: 1, compact: .standard)
        calendar.hasDetail = true
        let rig = IslandRig(builtIns: false)
        rig.registry.register(battery)
        rig.registry.register(calendar)
        rig.controller.start()
        #expect(rig.controller.model.compactSlots.leading == battery.id)
        #expect(rig.controller.model.compactSlots.trailing == calendar.id)

        let openHeight: () -> CGFloat = { rig.controller.model.surfaceSize.height }
        rig.controller.toggleExpanded()
        let height = openHeight()
        rig.controller.model.onSelectDetail?(calendar.id)
        #expect(rig.controller.model.detailWidgetID == calendar.id)

        for state in [
            IslandWidgetAvailability.locked(message: "Calendar access is off"), .unavailable(message: "x"),
            .error(message: "x"), .empty(message: "x"), .loading,
        ] {
            calendar.availability = state
            #expect(await eventually { rig.controller.model.compactSlots.trailing == nil })
            // Its detail closes, its tile stays: same composition, same height.
            #expect(await eventually { rig.controller.model.detailWidgetID == nil })
            #expect(rig.controller.model.widgets.count == 2)
            #expect(openHeight() == height)
            #expect(calendar.isStarted)
            calendar.availability = .available
            #expect(await eventually { rig.controller.model.compactSlots.trailing == calendar.id })
        }
        rig.controller.stop()
    }

    @Test("the battery widget is unavailable on a Mac without a battery, and loading until the Island runs")
    func batteryAvailability() {
        let desktop = IslandRig(battery: .desktop)
        #expect(desktop.batteryWidget?.availability == .loading)
        desktop.controller.start()
        #expect(desktop.batteryWidget?.availability == .unavailable(message: "This Mac has no battery"))
        #expect(desktop.batteryWidget?.compactPresence == IslandCompactPresence.none)
        #expect(desktop.controller.model.compactSlots.leading == nil)
        desktop.controller.stop()

        let laptop = IslandRig()
        laptop.controller.start()
        #expect(laptop.batteryWidget?.availability == .available)
        #expect(laptop.batteryWidget?.compactPresence == .standard)
        #expect(laptop.controller.model.compactSlots.leading == .battery)
        // Nothing claims the other side: the Island shows the time there itself.
        #expect(laptop.controller.model.compactSlots.trailing == nil)
        laptop.power.emit(.battery(59, pluggedIn: false))
        #expect(laptop.batteryWidget?.state.level == 59)
        laptop.controller.stop()
        #expect(laptop.batteryWidget?.availability == .loading)
    }

    @Test("the system is sampled only while the Island is open, and storage is read once per opening")
    func samplingFollowsVisibility() async {
        let rig = IslandRig()
        rig.controller.start()
        #expect(rig.sampler.sampleCount == 0)
        #expect(rig.systemWidget?.availability == .loading)

        rig.controller.toggleExpanded()
        #expect(rig.sampler.resetCount == 1)
        #expect(rig.systemWidget?.snapshot != nil)
        #expect(rig.systemWidget?.availability == .available)
        #expect(await eventually { rig.sampler.sampleCount >= 3 })
        // The sampler is reset (and so re-reads storage) once per opening, not per sample.
        #expect(rig.sampler.resetCount == 1)

        rig.controller.toggleExpanded()
        #expect(await eventually { rig.controller.state == .compact })
        #expect(rig.systemWidget?.isSampling == false)
        #expect(rig.systemWidget?.availability == .available)
        let frozen = rig.sampler.sampleCount
        await settle(.milliseconds(80))
        #expect(rig.sampler.sampleCount == frozen)

        rig.controller.toggleExpanded()
        #expect(rig.sampler.resetCount == 2)
        rig.controller.stop()
    }

    @Test("a disabled system widget never samples")
    func disabledSystemWidget() async {
        let rig = IslandRig { $0.setWidget(.system, enabled: false) }
        rig.controller.start()
        rig.controller.toggleExpanded()
        await settle()
        #expect(rig.sampler.sampleCount == 0)
        #expect(rig.controller.startedWidgetIDs == [.battery])
        rig.controller.stop()
    }

    // MARK: Composition and size

    @Test("the expanded height is computed from the composition and follows the density")
    func composedHeight() async {
        let rig = IslandRig()
        rig.controller.start()
        let compact = rig.controller.model.surfaceSize
        #expect(compact.width == IslandLayout.floatingCompactWidth)

        rig.controller.toggleExpanded()
        // Battery (half, alone on its row) above System (full).
        let system = SystemGlanceWidget()
        let board = IslandExpressiveTile.height(for: .regular) + IslandLayout.rowSpacing(for: .regular)
            + system.expandedHeight(for: .regular)
        let expected = IslandLayout.floatingExpandedTopInset + IslandLayout.expandedBodyHeight(boardHeight: board)
        #expect(rig.controller.model.surfaceSize.height == expected)
        #expect(rig.controller.model.surfaceSize.width > compact.width)

        rig.settings.density = .comfortable
        #expect(await eventually { rig.controller.model.density == .comfortable })
        let comfortable = IslandExpressiveTile.height(for: .comfortable) + IslandLayout.rowSpacing(for: .comfortable)
            + system.expandedHeight(for: .comfortable)
        #expect(rig.controller.model.surfaceSize.height
            == IslandLayout.floatingExpandedTopInset + IslandLayout.expandedBodyHeight(boardHeight: comfortable))

        // One widget fewer, one row fewer.
        rig.settings.setWidget(.system, enabled: false)
        #expect(await eventually { rig.controller.model.widgets.count == 1 })
        #expect(rig.controller.model.surfaceSize.height
            == IslandLayout.floatingExpandedTopInset + IslandLayout.expandedBodyHeight(boardHeight: IslandExpressiveTile.height(for: .comfortable)))

        // None at all: a line says so.
        rig.settings.setWidget(.battery, enabled: false)
        #expect(await eventually { rig.controller.model.widgets.isEmpty })
        #expect(rig.controller.model.surfaceSize.height
            == IslandLayout.floatingExpandedTopInset + IslandLayout.expandedBodyHeight(boardHeight: IslandLayout.emptyBoardHeight))
        rig.controller.stop()
    }

    @Test("a widget that changes span or height resizes the open Island")
    func compositionFollowsWidgets() async {
        let a = ProbeWidget("a", priority: 2)
        let b = ProbeWidget("b", priority: 1)
        let rig = IslandRig(builtIns: false)
        rig.registry.register(a)
        rig.registry.register(b)
        rig.controller.start()
        rig.controller.toggleExpanded()
        let oneRow = rig.controller.model.surfaceSize.height

        b.span = .full
        #expect(await eventually { rig.controller.model.surfaceSize.height == oneRow + 8 + 54 })

        b.height = 100
        #expect(await eventually { rig.controller.model.surfaceSize.height == oneRow + 8 + 100 })
        rig.controller.stop()
    }

    @Test("opening a widget's detail resizes the Island; closing the Island forgets it")
    func detail() async {
        let rig = IslandRig()
        rig.controller.start()

        // Not while closed.
        rig.controller.model.onSelectDetail?(.battery)
        #expect(rig.controller.model.detailWidgetID == nil)

        rig.controller.toggleExpanded()
        let tiles = rig.controller.model.surfaceSize.height
        rig.controller.model.onSelectDetail?(.battery)
        #expect(rig.controller.model.detailWidgetID == .battery)
        let detailBoard = IslandLayout.boardHeight(items: [], density: .regular, showsDetail: true)
        #expect(rig.controller.model.surfaceSize.height
            == IslandLayout.floatingExpandedTopInset + IslandLayout.expandedBodyHeight(boardHeight: detailBoard))

        rig.controller.model.onSelectDetail?(nil)
        #expect(rig.controller.model.surfaceSize.height == tiles)

        // A widget without a detail, or one that is not enabled, has none to show.
        rig.controller.model.onSelectDetail?(IslandWidgetID(rawValue: "unknown"))
        #expect(rig.controller.model.detailWidgetID == nil)

        rig.controller.model.onSelectDetail?(.system)
        #expect(rig.controller.model.detailWidgetID == .system)
        rig.controller.toggleExpanded()
        #expect(await eventually { rig.controller.state == .compact })
        #expect(rig.controller.model.detailWidgetID == nil)
        rig.controller.toggleExpanded()
        #expect(rig.controller.model.surfaceSize.height == tiles)
        rig.controller.stop()
    }

    @Test("the surface has no size when nothing is shown")
    func surfaceSize() {
        let rig = IslandRig()
        #expect(rig.controller.model.surfaceSize == .zero)
        rig.controller.start()
        #expect(rig.controller.model.surfaceSize != .zero)
        rig.controller.dismiss()
        #expect(rig.controller.model.surfaceSize == .zero)
        rig.controller.stop()
        #expect(rig.controller.model.surfaceSize == .zero)
    }

    // MARK: Live settings

    @Test("a setting changed in MONO Control applies to the running Island")
    func liveSettings() async {
        let rig = IslandRig()
        rig.controller.start()
        #expect(rig.controller.state == .compact)

        rig.settings.restingStyle = .minimal
        #expect(await eventually { rig.controller.state == .idle })
        #expect(rig.controller.model.restingStyle == .minimal)

        rig.settings.restingStyle = .compact
        #expect(await eventually { rig.controller.state == .compact })

        // The trigger: with "click", hovering never opens.
        rig.settings.openTrigger = .click
        rig.settings.hoverDelayMilliseconds = 0
        await settle()
        rig.controller.send(.pointerEntered)
        await settle(.milliseconds(120))
        #expect(rig.controller.state == .hover)
        rig.controller.send(.clicked)
        #expect(rig.controller.state == .expanded)
        rig.controller.stop()
    }

    @Test("the hover delay and the activity duration settings reach the running Island, live")
    func timingSettings() async {
        let rig = IslandRig {
            $0.hoverDelayMilliseconds = 600
            $0.activityDuration = 6
        }
        rig.controller.start()
        #expect(rig.controller.configuration.hoverIntentDelay == .milliseconds(600))
        #expect(rig.controller.configuration.activityDuration == .seconds(6))

        rig.settings.hoverDelayMilliseconds = 0
        rig.settings.activityDuration = 1.5
        #expect(await eventually { rig.controller.configuration.hoverIntentDelay == .zero })
        #expect(rig.controller.configuration.activityDuration == .milliseconds(1500))

        // No delay: a hover opens at once.
        rig.controller.send(.pointerEntered)
        #expect(await eventually { rig.controller.state == .expanded })
        rig.controller.stop()
    }

    // MARK: Latency

    @Test("opening is timed from its trigger to the first layout of the open content")
    func latency() async {
        let rig = IslandRig()
        rig.controller.start()
        #expect(rig.latency.samples.isEmpty)
        #expect(!rig.latency.isMeasuring)

        rig.controller.toggleExpanded()
        #expect(rig.latency.isMeasuring)
        rig.controller.debugNoteOpenContentAppeared()
        #expect(rig.latency.samples.count == 1)
        #expect(!rig.latency.isMeasuring)
        #expect(rig.latency.samples[0] >= .zero && rig.latency.samples[0] < .seconds(1))

        // A second layout pass of the same opening is not a sample.
        rig.controller.debugNoteOpenContentAppeared()
        #expect(rig.latency.samples.count == 1)

        // Pinning an open Island is not an opening.
        rig.controller.setPinned(false)
        rig.controller.setPinned(true)
        #expect(!rig.latency.isMeasuring)

        // An opening that is closed before it is laid out is abandoned.
        rig.controller.toggleExpanded()
        #expect(await eventually { rig.controller.state == .compact })
        rig.controller.send(.clicked)
        #expect(rig.latency.isMeasuring)
        rig.controller.close()
        #expect(!rig.latency.isMeasuring)
        rig.controller.debugNoteOpenContentAppeared()
        #expect(rig.latency.samples.count == 1)
        rig.controller.stop()
    }
}

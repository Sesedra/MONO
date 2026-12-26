// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import Observation
import SwiftUI

/// What the Island's views render. Written only by `IslandController`.
@MainActor
@Observable
public final class IslandModel {
    public internal(set) var state: IslandState = .disabled
    public internal(set) var placement: IslandPlacement?
    public internal(set) var restingStyle: IslandRestingStyle = .compact
    public internal(set) var density: IslandDensity = .regular
    /// The enabled widgets, started, in the user's order.
    public internal(set) var widgets: [any IslandWidget] = []
    /// What another part of MONO shows in place of everything, for a moment:
    /// a drop target while files are dragged over the Island.
    public internal(set) var overlay: IslandOverlay?
    /// Where the resting Island shows its mark.
    public internal(set) var idleForm: IslandIdleForm = .edge
    /// The widget whose detail is shown in place of the tiles, if any.
    public internal(set) var detailWidgetID: IslandWidgetID?
    /// The page of widgets on screen, when there are several.
    public let pager = IslandPager()
    /// The user lets the widgets be split into pages.
    public internal(set) var splitsIntoPages = true
    /// Size of the surface for the current state and composition.
    public internal(set) var surfaceSize: CGSize = .zero
    /// Hidden because the user asked ("Hide Island"), as opposed to an
    /// on-demand Island at rest or one with no display to live on.
    public internal(set) var isHiddenByUser = false

    @ObservationIgnored var onClick: (@MainActor () -> Void)?
    @ObservationIgnored var onOpenSettings: (@MainActor () -> Void)?
    @ObservationIgnored var onSetPinned: (@MainActor (Bool) -> Void)?
    @ObservationIgnored var onSelectDetail: (@MainActor (IslandWidgetID?) -> Void)?
    @ObservationIgnored var onOpenContentAppeared: (@MainActor () -> Void)?
    /// The app's own "Animations" and "Materials" preferences. Read inside
    /// view bodies, so a change in MONO Control reaches the Island at once.
    @ObservationIgnored var motionPreference: @MainActor () -> MonoMotionPreference = { .system }
    @ObservationIgnored var transparencyPreference: @MainActor () -> MonoTransparencyPreference = { .system }

    public init() {}

    public var isPinned: Bool { state == .pinned }

    #if DEBUG
    /// What a click on a widget's tile does, for off-screen renders.
    public func debugSelectDetail(_ id: IslandWidgetID?) { onSelectDetail?(id) }
    #endif

    /// The mark of what is under way, for the resting Island. Only widgets
    /// that have something to show are candidates.
    public var idleMark: IslandIdleMark? {
        widget(IslandComposer.idleWidget(widgets.map {
            IslandComposer.CompactCandidate(
                id: $0.id, presence: $0.availability.isAvailable ? $0.idleMark == nil ? .none : $0.compactPresence : .none
            )
        }))?.idleMark
    }

    public func widget(_ id: IslandWidgetID?) -> (any IslandWidget)? {
        guard let id else { return nil }
        return widgets.first { $0.id == id }
    }
}

/// Content that takes the place of the header and the widgets.
@MainActor
public struct IslandOverlay {
    let view: AnyView
    let height: CGFloat

    public init(height: CGFloat, @ViewBuilder content: () -> some View) {
        view = AnyView(content())
        self.height = height
    }
}

/// The system services the Island runs on. Replaceable for tests.
@MainActor
public struct IslandEnvironment {
    public var screens: @MainActor () -> [ScreenDescriptor]
    public var power: any PowerSourceProviding
    public var sampler: any SystemSampling
    /// When false no window is created (unit tests).
    public var presentsPanel: Bool
    /// When false no system notification is observed (unit tests).
    public var observesSystemEvents: Bool
    /// Seconds between system samples while the system widget is on screen.
    public var samplingInterval: Duration
    /// Hears Escape while the user is driving the Island. The default hears nothing.
    public var escapeMonitor: any IslandEscapeKeyMonitoring
    /// Says when the user turned to something else, while Escape is held.
    public var attentionMonitor: any IslandAttentionMonitoring
    /// Where the menus are, so that the resting Island never hides one.
    public var menus: any IslandMenuLocating = UnknownMenus()
    /// The app's in-app motion and transparency preferences (MONO Control ▸
    /// Appearance). The system accessibility settings apply in any case.
    public var motionPreference: @MainActor () -> MonoMotionPreference = { .system }
    public var transparencyPreference: @MainActor () -> MonoTransparencyPreference = { .system }

    public init(
        screens: @escaping @MainActor () -> [ScreenDescriptor],
        power: any PowerSourceProviding,
        sampler: any SystemSampling,
        presentsPanel: Bool,
        observesSystemEvents: Bool,
        samplingInterval: Duration = .seconds(2),
        escapeMonitor: any IslandEscapeKeyMonitoring = NoEscapeKeyMonitor(),
        attentionMonitor: any IslandAttentionMonitoring = NoAttentionMonitor()
    ) {
        self.screens = screens
        self.power = power
        self.sampler = sampler
        self.presentsPanel = presentsPanel
        self.observesSystemEvents = observesSystemEvents
        self.samplingInterval = samplingInterval
        self.escapeMonitor = escapeMonitor
        self.attentionMonitor = attentionMonitor
    }

    public static func live(
        escapeMonitor: any IslandEscapeKeyMonitoring = NoEscapeKeyMonitor()
    ) -> IslandEnvironment {
        IslandEnvironment(
            screens: { ScreenDescriptor.current() },
            power: SystemPowerSource(),
            sampler: SystemSampler(),
            presentsPanel: true,
            observesSystemEvents: true,
            escapeMonitor: escapeMonitor,
            attentionMonitor: SystemAttentionMonitor()
        )
    }
}

/// A built-in widget that reads from the running Island's environment.
/// Bound before it is started.
@MainActor
protocol IslandEnvironmentBound: AnyObject {
    func bind(to environment: IslandEnvironment)
}

/// Runs the Island: feeds events to the state machine, executes its timers,
/// presents the arbiter's activities, drives the widgets' lifetimes, owns the
/// panel and the system observers, and tears all of it down on `stop()`.
@MainActor
public final class IslandController {
    public let model = IslandModel()
    public var onOpenSettings: (@MainActor () -> Void)?

    private let settings: IslandSettings
    private let environment: IslandEnvironment
    private let registry: IslandWidgetRegistry
    private let power: IslandPowerFeed
    private let arbiter: ActivityArbiter
    private let focus: KeyboardFocusArbiter
    private let latency: IslandLatencyRecorder
    private(set) var machine: IslandStateMachine

    private(set) var panel: IslandPanel?
    private var timers: [IslandTimer: Task<Void, Never>] = [:]
    /// Gives back the window's extra room, or orders it out, once an animation settled.
    private var settleTask: Task<Void, Never>?
    private var spaceRecheckTask: Task<Void, Never>?
    private var notificationObservers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []
    private var observations: [ObservationToken] = []
    private var powerListener: UInt64?
    private var holdsPower = false
    private(set) var startedWidgets: [any IslandWidget] = []
    /// The widgets told that they are on screen.
    private(set) var visibleWidgets: Set<IslandWidgetID> = []
    private var pageScroll = IslandPageScroll()
    private var isMenuBarContentVisible = false
    private var isPresenterAttached = false
    private var isEscapeMonitorActive = false
    private var isAsleep = false
    /// Another user's session is on the displays.
    private var isSessionAway = false
    /// Nobody can see the Island: nothing is read, nothing is announced.
    private var isAway: Bool { isAsleep || isSessionAway }
    private var pendingEvents: [IslandEvent] = []
    private var isDispatching = false
    /// The next presentation happens on another display: jump, do not grow.
    private var placementDidJump = false
    private var pointerMotion = IslandPointerMotion()
    private var overlayOpenedIsland = false
    private var overlayIsLeaving = false
    public private(set) var isRunning = false

    public init(
        settings: IslandSettings,
        environment: IslandEnvironment,
        widgets: IslandWidgetRegistry = IslandWidgetRegistry(),
        power: IslandPowerFeed = IslandPowerFeed(),
        activities: ActivityArbiter = ActivityArbiter(),
        focus: KeyboardFocusArbiter = KeyboardFocusArbiter(),
        latency: IslandLatencyRecorder = IslandLatencyRecorder()
    ) {
        self.settings = settings
        self.environment = environment
        registry = widgets
        self.power = power
        arbiter = activities
        self.focus = focus
        self.latency = latency
        machine = IslandStateMachine(configuration: settings.configuration)
        model.motionPreference = environment.motionPreference
        model.transparencyPreference = environment.transparencyPreference
    }

    // MARK: Diagnostics (used by tests)

    public var state: IslandState { machine.state }
    public var configuration: IslandConfiguration { machine.configuration }
    public var activeTimerCount: Int { timers.count }
    public var observerCount: Int { notificationObservers.count }
    public var observationCount: Int { observations.count }
    public var hasPanel: Bool { panel != nil }
    public var hasPendingTask: Bool { settleTask != nil || spaceRecheckTask != nil }
    public var startedWidgetIDs: [IslandWidgetID] { startedWidgets.map(\.id) }
    public var isActivityPresenter: Bool { isPresenterAttached }
    public var isEscapeMonitored: Bool { isEscapeMonitorActive }
    public var showsWidgets: Bool { !visibleWidgets.isEmpty }
    /// The user is driving the open Island (see `IslandStateMachine.isKeyboardEngaged`).
    public var isKeyboardEngaged: Bool { machine.isKeyboardEngaged }
    /// Some display can host the Island in the current mode.
    public var hasPlacement: Bool { machine.presence != .none }
    public var isHiddenByUser: Bool { machine.isUserDismissed }

    // MARK: Lifecycle

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        isAsleep = false
        isSessionAway = false
        // Settings may have changed since this controller was created.
        machine = IslandStateMachine(configuration: settings.configuration)

        model.onClick = { [weak self] in self?.send(.clicked) }
        model.onOpenSettings = { [weak self] in
            self?.send(.collapse)
            self?.onOpenSettings?()
        }
        model.onSetPinned = { [weak self] pinned in self?.setPinned(pinned) }
        model.onSelectDetail = { [weak self] id in self?.selectDetail(id) }
        model.onOpenContentAppeared = { [weak self] in self?.openContentDidAppear() }
        model.pager.onSelect = { [weak self] page in self?.showPage(page) }
        model.restingStyle = settings.restingStyle
        model.density = settings.density

        power.bind(environment.power)
        powerListener = power.addListener { [weak self] previous, current in
            self?.powerDidChange(from: previous, to: current)
        }
        syncPowerHold()
        arbiter.isSilenced = settings.isSilent

        observations = [
            observeContinuously { [settings] in
                _ = settings.displayMode
                _ = settings.screenPreference
                _ = settings.displayBehaviors
                _ = settings.openTrigger
                _ = settings.hoverDelayMilliseconds
                _ = settings.restingStyle
                _ = settings.density
                _ = settings.splitsIntoPages
                _ = settings.widgetOrder
                _ = settings.disabledWidgets
                _ = settings.optedInWidgets
                _ = settings.activityDuration
                _ = settings.isSilent
                _ = settings.showsPowerActivity
            } onChange: { [weak self] in
                self?.settingsDidChange()
            },
            // Widgets come and go (other modules register theirs at any
            // time), and what they report changes the composition.
            observeContinuously { [registry, settings] in
                for widget in registry.widgets {
                    _ = widget.span
                    _ = widget.compactPresence
                    _ = widget.idleMark
                    _ = widget.availability
                    _ = widget.expandedHeight(for: settings.density)
                    _ = widget.unfoldedHeight
                }
            } onChange: { [weak self] in
                self?.compositionDidChange()
            },
            observeContinuously { [arbiter] in
                _ = arbiter.current
            } onChange: { [weak self] in
                self?.activityDidChange()
            },
            observeContinuously { [focus] in
                _ = focus.holder
            } onChange: { [weak self] in
                self?.keyboardHolderDidChange()
            },
        ]

        if environment.observesSystemEvents { installSystemObservers() }
        environment.menus.start { [weak self] in self?.refreshPlacement() }

        syncWidgets()
        model.placement = currentPlacement()
        machine = IslandStateMachine(configuration: effectiveConfiguration)
        model.restingStyle = restingStyle
        syncPresenter()
        send(.enabled(model.placement?.presence ?? .none))
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false

        isMenuBarContentVisible = false
        clearOverlay()
        send(.disabled)
        for task in timers.values { task.cancel() }
        timers.removeAll()
        settleTask?.cancel()
        settleTask = nil
        spaceRecheckTask?.cancel()
        spaceRecheckTask = nil
        pendingEvents.removeAll()

        syncPresenter()
        syncKeyboardEngagement()
        syncWidgetVisibility()
        for widget in startedWidgets { widget.stop() }
        startedWidgets = []
        model.widgets = []

        if let powerListener { power.removeListener(powerListener) }
        powerListener = nil
        syncPowerHold()
        power.unbind()
        environment.menus.stop()

        for observation in observations { observation.cancel() }
        observations = []
        for observer in notificationObservers { observer.center.removeObserver(observer.token) }
        notificationObservers.removeAll()

        panel?.onMouseDown = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel?.close()
        panel = nil
        latency.cancel()
        model.onClick = nil
        model.onOpenSettings = nil
        model.onSetPinned = nil
        model.onSelectDetail = nil
        model.onOpenContentAppeared = nil
        model.pager.onSelect = nil
    }

    // MARK: Commands

    /// Shortcut, command, URL, menu bar: open (pinned) if closed, close if open.
    ///
    /// - Parameter engagingKeyboard: `true` only when the request came from
    ///   the keyboard (the Island's shortcut, a command run in a palette).
    ///   The Island then takes Escape until the user turns away. A request
    ///   that came from the pointer or from a URL leaves Escape alone.
    public func toggleExpanded(engagingKeyboard: Bool = false) {
        guard isRunning else { return }
        // "Display in use": a click from one window to another of the same
        // application is announced by nothing. Look again when called.
        if settings.screenPreference == .active, !machine.state.isOpen { refreshPlacement() }
        send(.toggleExpanded)
        if engagingKeyboard { send(.userEngaged) }
    }

    /// Open pinned. Does nothing when already pinned, apart from engaging
    /// the keyboard when asked to.
    public func open(engagingKeyboard: Bool = false) {
        guard isRunning else { return }
        if settings.screenPreference == .active, !machine.state.isOpen { refreshPlacement() }
        send(.summon)
        if engagingKeyboard { send(.userEngaged) }
    }

    /// Shows `overlay` in place of the open content, opening the Island for it
    /// if need be; `nil` takes it away, and closes the Island only if the
    /// overlay had opened it.
    public func present(_ overlay: IslandOverlay?) {
        guard isRunning, overlay == nil || model.placement != nil else { return }
        guard overlay != nil || model.overlay != nil else { return }
        if overlay != nil, model.overlay == nil { overlayOpenedIsland = !machine.state.isOpen }
        overlayIsLeaving = overlay == nil && overlayOpenedIsland && machine.state.isOpen
        // Leaving with the Island it opened: it stays until the surface has
        // closed, or the Island would first grow to the size of its widgets.
        if !overlayIsLeaving { model.overlay = overlay }
        if overlay != nil {
            if machine.state.isOpen { syncPresentation(detail: model.detailWidgetID) } else { send(.summon) }
        } else if overlayIsLeaving {
            send(.collapse)
        } else {
            syncPresentation(detail: model.detailWidgetID)
        }
    }

    private func clearOverlay() {
        if model.overlay != nil { model.overlay = nil }
        overlayOpenedIsland = false
        overlayIsLeaving = false
    }

    /// Wraps the Island's own view before it goes into its window, so that
    /// the app shell can receive drags there. Set before the Island opens.
    public var wrapContent: (@MainActor (NSView) -> NSView)?

    /// Gives Escape back without closing anything: the request that opened
    /// the Island turned out not to come from the keyboard.
    public func releaseKeyboard() {
        guard isRunning else { return }
        send(.userTurnedAway)
    }

    /// Close an open Island (Escape).
    public func close() {
        guard isRunning else { return }
        send(.collapse)
    }

    public func setPinned(_ pinned: Bool) {
        guard isRunning else { return }
        send(.setPinned(pinned))
    }

    public func dismiss() {
        guard isRunning else { return }
        send(.dismiss)
    }

    public func restore() {
        guard isRunning else { return }
        send(.restore)
    }

    /// The menu bar popover shows the widgets (menu-bar-only mode): they are
    /// visible while it is open, exactly as while the Island is.
    public func setMenuBarContentVisible(_ visible: Bool) {
        guard isRunning, isMenuBarContentVisible != visible else { return }
        isMenuBarContentVisible = visible
        syncWidgetVisibility()
    }

    /// Asks the arbiter to show an activity. Returns what it decided.
    @discardableResult
    public func submit(_ request: ActivityRequest) -> ActivityDisposition {
        guard isRunning else { return .dropped(.noPresenter) }
        let disposition = arbiter.submit(request)
        // Do not wait for the observation: show it in this turn.
        activityDidChange()
        return disposition
    }

    // MARK: Events

    /// Feeds one event to the state machine. Events raised while another is
    /// being handled (by an effect, by the presentation) queue behind it; the
    /// views are told about the state once per batch.
    func send(_ event: IslandEvent) {
        pendingEvents.append(event)
        guard !isDispatching else { return }
        isDispatching = true
        defer { isDispatching = false }
        let arrival = ContinuousClock.now
        repeat {
            let previous = machine.state
            while !pendingEvents.isEmpty {
                let next = pendingEvents.removeFirst()
                for effect in machine.handle(next) { apply(effect) }
            }
            if machine.state != previous { stateDidChange(from: previous, eventArrival: arrival) }
            // Engagement can change without a state change (a click inside an
            // open Island, the pointer leaving a pinned one).
            syncKeyboardEngagement()
        } while !pendingEvents.isEmpty
    }

    private func apply(_ effect: IslandEffect) {
        switch effect {
        case .cancelTimer(let timer):
            timers.removeValue(forKey: timer)?.cancel()
        case .startTimer(let timer, let delay):
            timers.removeValue(forKey: timer)?.cancel()
            timers[timer] = Task { [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self else { return }
                self.timers[timer] = nil
                self.send(.timerFired(timer))
            }
        case .finishActivity(let id):
            arbiter.finishCurrent(id)
            // The arbiter may have moved on to the next one: show it now.
            pendingEvents.append(.activityChanged(presentableActivity))
        }
    }

    private func stateDidChange(from previous: IslandState, eventArrival: ContinuousClock.Instant) {
        let state = machine.state
        MonoLog.island.debug("island \(previous.logDescription, privacy: .public) → \(state.logDescription, privacy: .public)")

        if overlayIsLeaving, state != .dismissing { clearOverlay() }
        syncWidgetVisibility()
        if state != .hover { pointerMotion.reset() }

        if state.isOpen, !previous.showsOpenSurface {
            latency.begin(at: eventArrival)
        } else if !state.isOpen {
            latency.cancel()
        }

        // The detail belongs to one opening.
        syncPresentation(detail: state.showsOpenSurface ? model.detailWidgetID : nil)
    }

    // MARK: Presentation

    /// Pushes the machine's state and the composition to the views and sizes
    /// the window for them.
    ///
    /// The window always covers the surface plus a small margin, never more
    /// at rest: it grows before the surface grows and gives the room back
    /// after the surface has settled.
    private func syncPresentation(detail requestedDetail: IslandWidgetID?) {
        let state = machine.state
        let placement = model.placement
        let widgets = startedWidgets
        let density = settings.density

        // A detail is shown only for an enabled widget that has one.
        var detail = requestedDetail
        if let id = detail {
            let context = IslandWidgetContext(density: density, width: IslandLayout.expandedWidth, isPinned: state == .pinned)
            let widget = widgets.first { $0.id == id }
            if widget == nil || widget?.availability.isAvailable != true || widget?.makeDetailView(context: context) == nil {
                detail = nil
            }
        }

        let items = composedItems
        let idleForm: IslandIdleForm = placement?.hasRoomBeside == true && model.idleMark != nil ? .beside : .edge
        let inPages = settings.splitsIntoPages
        let pageCount = IslandLayout.pages(items: items, density: density, inPages: inPages).count
        // Every opening starts on the first page, like a detail belongs to
        // one opening; a page that is gone gives way to the last one.
        let page = state.showsOpenSurface ? min(model.pager.page, pageCount - 1) : 0
        let body = model.overlay.map { IslandLayout.expandedHeaderSpacing + $0.height + IslandLayout.expandedBottomPadding }
            ?? IslandLayout.expandedBodyHeight(
                boardHeight: IslandLayout.boardHeight(items: items, density: density, showsDetail: detail != nil, inPages: inPages, page: page),
                placement: placement
            )
        let size = placement.map {
            IslandLayout.size(for: state, resting: restingStyle, placement: $0, idle: idleForm, expandedBodyHeight: body)
        } ?? .zero

        func commit() {
            if model.restingStyle != restingStyle { model.restingStyle = restingStyle }
            if model.idleForm != idleForm { model.idleForm = idleForm }
            if model.density != density { model.density = density }
            if model.splitsIntoPages != inPages { model.splitsIntoPages = inPages }
            // A swipe belongs to the pages it began on.
            if model.pager.count != pageCount || detail != nil || model.overlay != nil || !state.isOpen { endSwipe() }
            if model.pager.count != pageCount { model.pager.count = pageCount }
            // Asked again: the page may have been turned since.
            let page = state.showsOpenSurface ? min(model.pager.page, pageCount - 1) : 0
            if model.pager.page != page { model.pager.settle(on: page) }
            if model.detailWidgetID != detail { model.detailWidgetID = detail }
            if model.surfaceSize != size { model.surfaceSize = size }
            if model.isHiddenByUser != machine.isUserDismissed { model.isHiddenByUser = machine.isUserDismissed }
            if model.state != state { model.state = state }
            // The page or the detail on screen may have changed.
            syncWidgetVisibility()
        }

        let jump = placementDidJump
        placementDidJump = false

        guard environment.presentsPanel else {
            commit()
            return
        }

        guard state.isVisible, let placement else {
            commit()
            settleTask?.cancel()
            settleTask = nil
            guard let panel, panel.isVisible else { return }
            guard state == .hidden, !jump else {
                panel.orderOut(nil)
                return
            }
            // Let the surface retreat into the top edge, then remove the window.
            settleTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(MonoMotion.panel.settlingTime + 0.1))
                guard !Task.isCancelled, let self else { return }
                self.settleTask = nil
                if !self.machine.state.isVisible { self.panel?.orderOut(nil) }
            }
            return
        }

        let panel = ensurePanel()
        panel.apply(placement)
        let target = IslandLayout.panelFrame(
            for: size, margin: IslandLayout.panelMargin(for: state), placement: placement
        )

        // 1. Make room first, with the old content still on screen. The
        //    surface is pinned to the top centre, so growing the window moves
        //    nothing visible. Flushing layout here keeps the resize out of
        //    the animated transaction that follows.
        let plan = IslandLayout.panelTransition(
            from: (panel.isVisible && !jump) ? panel.frame : nil, to: target
        )
        if panel.frame != plan.immediate {
            panel.setFrame(plan.immediate, display: false)
            panel.contentView?.layoutSubtreeIfNeeded()
        }
        if !panel.isVisible { panel.orderFrontRegardless() }

        // 2. Change what is shown: SwiftUI animates the surface inside the window.
        commit()

        // 3. Once the animation has settled, give back the space so the
        //    window covers the surface and nothing else.
        settleTask?.cancel()
        if let settled = plan.settled {
            settleTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(MonoMotion.panel.settlingTime + 0.1))
                guard !Task.isCancelled, let self else { return }
                self.settleTask = nil
                self.panel?.setFrame(settled, display: true)
                self.reconcilePointer()
            }
        } else {
            settleTask = nil
            reconcilePointer()
        }
    }

    // MARK: Pages

    private var composedItems: [IslandComposer.Item] {
        startedWidgets.map {
            IslandComposer.Item(id: $0.id, span: $0.span, height: $0.expandedHeight(for: settings.density), unfolded: $0.unfoldedHeight)
        }
    }

    /// Goes to a page of the open Island. One that does not exist is the
    /// nearest that does.
    public func showPage(_ page: Int) {
        guard isRunning, machine.state.isOpen else { return }
        let target = min(max(page, 0), model.pager.count - 1)
        guard target != model.pager.page || model.pager.drag != 0 else { return }
        model.pager.settle(on: target)
        // The widgets that left stop reading; those that arrive start.
        syncWidgetVisibility()
        // A page where something is unfolded is taller than the others.
        if composedItems.contains(where: { $0.unfolded > 0 }) { syncPresentation(detail: model.detailWidgetID) }
    }

    private func endSwipe() {
        pageScroll.reset()
        if model.pager.drag != 0 { model.pager.settle(on: model.pager.page) }
    }

    /// A swipe or a wheel over the open Island. True when it was for the pages.
    func pageDidScroll(_ input: IslandPageScroll.Input) -> Bool {
        guard isRunning, machine.state.isOpen, model.detailWidgetID == nil, model.overlay == nil else { return false }
        let pager = model.pager
        switch pageScroll.handle(input, page: pager.page, count: pager.count, stride: model.surfaceSize.width) {
        case .ignored:
            return false
        case .dragged(let offset):
            let isNewDirection = (offset < 0) != (pager.drag < 0) || pager.drag == 0
            pager.pull(by: offset)
            // The page being uncovered wakes as it arrives, not after.
            if isNewDirection { syncWidgetVisibility() }
        case .settled(let page):
            showPage(page)
        }
        return true
    }

    private func selectDetail(_ id: IslandWidgetID?) {
        guard isRunning, machine.state.isOpen else { return }
        syncPresentation(detail: id)
    }

    private func openContentDidAppear() {
        latency.end(at: .now)
    }

    #if DEBUG
    /// For tests and off-screen renders, where no view reports its layout.
    public func debugNoteOpenContentAppeared() { openContentDidAppear() }
    /// Fingers that have pulled the pages this far and are still down.
    public func debugSwipe(_ distance: CGFloat) {
        _ = pageDidScroll(.init(phase: .began, deltaX: distance, deltaY: 0, time: 0))
    }
    /// Drives the state machine directly, for off-screen renders.
    public func debugSend(_ event: IslandEvent) { send(event) }
    #endif

    // MARK: Panel

    private func ensurePanel() -> IslandPanel {
        if let panel { return panel }
        let panel = IslandPanel()
        let host = IslandHostingView(rootView: IslandRootView(model: model))
        host.onPointerChange = { [weak self] inside in
            self?.pointerMotion.reset()
            self?.send(inside ? .pointerEntered : .pointerExited)
        }
        host.onPointerMove = { [weak self] location, time in
            self?.pointerDidMove(to: location, at: time)
        }
        host.onScroll = { [weak self] event in self?.pageDidScroll(IslandPageScroll.Input(event)) ?? false }
        panel.contentView = wrapContent?(host) ?? host
        panel.onMouseDown = { [weak self] point in self?.mouseDidGoDown(at: point) }
        self.panel = panel
        return panel
    }

    /// A button went down in the Island's window. On the surface of an open
    /// Island, that is the user working with it. In the transparent margin
    /// around the surface it is nothing: the window is larger than what is
    /// drawn only to leave room for the shadow.
    func mouseDidGoDown(at point: CGPoint) {
        guard isRunning, machine.state.isOpen, let placement = model.placement else { return }
        let surface = IslandLayout.frame(for: model.surfaceSize, placement: placement)
        if surface.contains(point) { send(.userEngaged) }
    }

    /// Only while hovering: is the pointer settling, or passing through?
    func pointerDidMove(to location: CGPoint, at time: TimeInterval) {
        guard machine.state == .hover else { return }
        if pointerMotion.record(location, at: time) { send(.pointerTravelling) }
    }

    /// Tracking areas only report crossings caused by pointer movement. After
    /// the window itself moved or resized, ask where the pointer really is.
    private func reconcilePointer() {
        guard let panel, panel.isVisible else { return }
        let inside = panel.frame.contains(NSEvent.mouseLocation)
        if inside != machine.isPointerInside {
            send(inside ? .pointerEntered : .pointerExited)
        }
    }

    // MARK: Placement

    private func currentPlacement() -> IslandPlacement? {
        IslandLayout.placement(
            screens: environment.screens().map { screen in
                var screen = screen
                // Menus are only known where they were read: another display
                // has its own copy of them, elsewhere.
                screen.menus = environment.menus.frames?.filter { screen.frame.contains(CGPoint(x: $0.midX, y: $0.midY)) }
                return screen
            },
            mode: settings.displayMode,
            preference: settings.screenPreference,
            behaviors: settings.displayBehaviors
        )
    }

    /// The user's resting style, unless the display calls for another.
    private var restingStyle: IslandRestingStyle { model.placement?.restingStyle ?? settings.restingStyle }

    private var effectiveConfiguration: IslandConfiguration {
        var configuration = settings.configuration
        configuration.restingStyle = restingStyle
        return configuration
    }

    /// The menus are elsewhere too: read again. Until then they are where
    /// they were, on a display that may have moved.
    func displaysDidChange() {
        refreshPlacement()
        if isRunning { environment.menus.refresh() }
    }

    /// Displays changed (resolution, arrangement, lid, external display,
    /// primary display), the menu bar appeared or disappeared (Space change),
    /// or the mode or screen preference changed.
    func refreshPlacement() {
        guard isRunning else { return }
        let placement = currentPlacement()
        guard placement != model.placement else { return }
        // A change of display or geometry is a jump, not something to animate
        // through with a window spanning both places.
        placementDidJump = placement?.screenFrame != model.placement?.screenFrame
            || placement?.anchor != model.placement?.anchor
        model.placement = placement
        // No display left for it: the drag that brought it is over too.
        if placement == nil { clearOverlay() }
        syncPresenter()
        if machine.configuration.restingStyle != restingStyle { send(.configurationChanged(effectiveConfiguration)) }
        send(.presenceChanged(placement?.presence ?? .none))
        // Same state on a different display or anchor: still a new frame.
        syncPresentation(detail: model.detailWidgetID)
        if machine.state.isVisible { panel?.orderFrontRegardless() }
    }

    private func settingsDidChange() {
        guard isRunning else { return }
        arbiter.isSilenced = settings.isSilent
        // Silencing may just have removed the activity on screen.
        activityDidChange()
        syncPowerHold()
        syncWidgets()
        send(.configurationChanged(effectiveConfiguration))
        refreshPlacement()
        // Resting style, density and the widget list change the size without
        // a state change.
        syncPresentation(detail: model.detailWidgetID)
    }

    // MARK: Widgets

    /// Starts the widgets the user enabled, stops the others, and keeps the
    /// user's order. Safe to call at any time.
    private func syncWidgets() {
        let resolved = isRunning
            ? registry.resolved(
                order: settings.widgetOrder, disabled: settings.disabledWidgets, optedIn: settings.optedInWidgets
            )
            : []
        for widget in startedWidgets where !resolved.contains(where: { $0 === widget }) {
            if visibleWidgets.remove(widget.id) != nil { widget.setVisible(false) }
            widget.stop()
        }
        for widget in resolved where !startedWidgets.contains(where: { $0 === widget }) {
            (widget as? IslandEnvironmentBound)?.bind(to: environment)
            widget.start()
        }
        startedWidgets = resolved
        syncWidgetVisibility()
        // An equal list would still wake the board and every tile, and this
        // runs whenever a setting or a mark at rest changes.
        if !model.widgets.elementsEqual(resolved, by: { $0 === $1 }) { model.widgets = resolved }
    }

    /// Widgets do periodic work only while something shows them: the open
    /// Island (until it has finished closing) or the menu bar popover. In an
    /// Island with pages, only those of the page on screen, and of the one a
    /// swipe is uncovering.
    private func syncWidgetVisibility() {
        // Not while asleep, whoever shows them: a menu bar popover left open
        // across sleep must not keep a widget sampling (QA-I5).
        var visible: Set<IslandWidgetID> = []
        if isRunning, !isAway {
            if isMenuBarContentVisible {
                visible = Set(startedWidgets.map(\.id))
            } else if machine.state.showsOpenSurface {
                let pages = IslandLayout.pages(
                    items: composedItems, density: settings.density, inPages: settings.splitsIntoPages
                )
                let page = min(model.pager.page, pages.count - 1)
                var shown = [page]
                if model.pager.drag != 0 { shown.append(page + (model.pager.drag < 0 ? 1 : -1)) }
                for index in shown where pages.indices.contains(index) {
                    visible.formUnion(pages[index].flatMap { $0 }.map(\.id))
                }
                // A detail stays on screen when its tile moves to another page.
                if let detail = model.detailWidgetID, startedWidgets.contains(where: { $0.id == detail }) { visible.insert(detail) }
            }
        }
        guard visible != visibleWidgets else { return }
        let previous = visibleWidgets
        visibleWidgets = visible
        for widget in startedWidgets where visible.contains(widget.id) != previous.contains(widget.id) {
            widget.setVisible(visible.contains(widget.id))
        }
    }

    private func compositionDidChange() {
        guard isRunning else { return }
        syncWidgets()
        syncPresentation(detail: model.detailWidgetID)
    }

    // MARK: Activities

    /// The Island presents activities exactly while it has somewhere to show
    /// them: running, awake, and with a placement (never in menu-bar-only mode).
    private func syncPresenter() {
        let shouldAttach = isRunning && !isAway && model.placement != nil
        guard shouldAttach != isPresenterAttached else { return }
        isPresenterAttached = shouldAttach
        if shouldAttach {
            arbiter.attachPresenter()
        } else {
            arbiter.detachPresenter()
            send(.activityChanged(nil))
        }
    }

    private var presentableActivity: ActivityRequest? {
        isPresenterAttached ? arbiter.current : nil
    }

    private func activityDidChange() {
        guard isRunning else { return }
        send(.activityChanged(presentableActivity))
    }

    // MARK: Power

    private func syncPowerHold() {
        let shouldHold = isRunning && settings.showsPowerActivity
        guard shouldHold != holdsPower else { return }
        holdsPower = shouldHold
        if shouldHold { power.acquire() } else { power.release() }
    }

    private func powerDidChange(from previous: BatteryState, to current: BatteryState) {
        guard isRunning, current.hasBattery else { return }
        if settings.showsPowerActivity, previous.isPluggedIn != current.isPluggedIn {
            submit(Self.powerActivity(for: current))
        }
        if let warning = Self.lowBatteryActivity(from: previous, to: current) {
            submit(warning)
        }
    }

    /// At or below this level, on battery, the Island warns once.
    public static let lowBatteryThreshold = 10

    /// A critical activity when the battery reaches the threshold while
    /// discharging, or when the charger is removed below it. Critical: it is
    /// shown even in silent mode. `nil` in every other case, so the warning
    /// is raised once per crossing, not at every percent.
    public static func lowBatteryActivity(from previous: BatteryState, to current: BatteryState) -> ActivityRequest? {
        guard current.hasBattery, !current.isPluggedIn,
              let level = current.level, level <= lowBatteryThreshold
        else { return nil }
        let wasAbove = (previous.level ?? 100) > lowBatteryThreshold
        guard wasAbove || previous.isPluggedIn else { return nil }
        return ActivityRequest(
            source: .island,
            kind: .power,
            priority: .critical,
            symbolName: "battery.25percent",
            title: "Battery low",
            value: "\(level)%",
            tone: .critical,
            coalescingKey: "power.low"
        )
    }

    /// The request the Island raises when the charger is connected or removed.
    public static func powerActivity(for battery: BatteryState) -> ActivityRequest {
        ActivityRequest(
            source: .island,
            kind: .power,
            symbolName: battery.isPluggedIn ? "bolt.fill" : "bolt.slash.fill",
            title: battery.isPluggedIn ? "Charging" : "On battery",
            value: battery.level.map { "\($0)%" },
            tone: battery.isPluggedIn ? .positive : .neutral,
            coalescingKey: "power"
        )
    }

    // MARK: Escape and keyboard engagement

    /// Holds Escape exactly while the user is driving the open Island.
    ///
    /// Escape reaches the Island through a system-wide hot key, which takes
    /// the key from every application while it is registered. So it is
    /// registered only while the state machine says the user is engaged
    /// (opened from the keyboard or clicked inside, and not turned away
    /// since), and given back the moment that stops being true. An Island
    /// that is merely open, by hover or pinned and left, holds nothing.
    ///
    /// The Island is then the keyboard holder among MONO's surfaces
    /// (`KeyboardFocusArbiter`). Told to yield, it gives Escape back at once
    /// and does nothing else: the user turning to another application must
    /// not close an Island they pinned. Closing when another MONO surface
    /// opens is a separate rule, `keyboardHolderDidChange`.
    private func syncKeyboardEngagement() {
        let shouldHold = isRunning && machine.isKeyboardEngaged
        guard shouldHold != isEscapeMonitorActive else { return }
        isEscapeMonitorActive = shouldHold
        if shouldHold {
            // First, so that a surface that still holds the keyboard has
            // closed before Escape changes hands.
            focus.acquire(.island, owner: .island) { [weak self] in self?.send(.userTurnedAway) }
            environment.escapeMonitor.activate { [weak self] in self?.close() }
            environment.attentionMonitor.activate { [weak self] in self?.send(.userTurnedAway) }
        } else {
            environment.attentionMonitor.deactivate()
            environment.escapeMonitor.deactivate()
            focus.release(.island)
        }
    }

    /// Another MONO surface took the keyboard: a palette, the history panel,
    /// the layout picker. An open Island closes, engaged or not, pinned or not.
    ///
    /// Those surfaces appear in the upper middle of the screen and the Island
    /// sits above them in window level (it has to be above the menu bar). An
    /// open Island is 430 pt wide with a body of 142 pt or more; the history
    /// panel is 440 pt wide, centred, its search field 16 % of the visible
    /// height below the menu bar. By those numbers (computed, not observed)
    /// an open Island can be drawn over the field the user is about to type
    /// in. Back at rest it covers nothing, and it still shows activities.
    ///
    /// Observed rather than done in the yield callback, for two reasons: an
    /// Island that is open without holding the keyboard is never told to
    /// yield, and a yield also happens when the user merely turns to another
    /// application, which must not close anything.
    private func keyboardHolderDidChange() {
        guard isRunning, let holder = focus.holder, holder != .island, machine.state.isOpen else { return }
        send(.collapse)
    }

    // MARK: System observers

    private func installSystemObservers() {
        func observe(_ center: NotificationCenter, _ name: Notification.Name, _ handler: @escaping @MainActor (IslandController) -> Void) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    handler(self)
                }
            }
            notificationObservers.append((center, token))
        }

        let workspace = NSWorkspace.shared.notificationCenter
        observe(.default, NSApplication.didChangeScreenParametersNotification) { $0.displaysDidChange() }
        observe(workspace, NSWorkspace.willSleepNotification) { $0.systemWillSleep() }
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.systemWillSleep() }
        observe(workspace, NSWorkspace.didWakeNotification) { $0.systemDidWake() }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.systemDidWake() }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.sessionDidResign() }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.sessionDidReturn() }
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification) { $0.activeSpaceDidChange() }
        // Another application in front: its menus can push status items
        // aside, and the display the user works on may have changed.
        observe(workspace, NSWorkspace.didActivateApplicationNotification) {
            $0.refreshPlacement()
            $0.environment.menus.refresh()
        }
    }

    /// Sleep: back to rest, no timer left, and nothing queued to flood the
    /// Island with on wake.
    func systemWillSleep() {
        guard isRunning, !isAsleep else { return }
        isAsleep = true
        rest()
    }

    /// Fast user switching: MONO goes on running behind another user's
    /// session, where an Island left open would go on reading for nobody.
    func sessionDidResign() {
        guard isRunning, !isSessionAway else { return }
        isSessionAway = true
        rest()
    }

    func sessionDidReturn() {
        guard isRunning, isSessionAway else { return }
        isSessionAway = false
        systemDidWake()
    }

    private func rest() {
        syncPresenter()
        send(.systemWillSleep)
        // The state may not have changed (menu-bar-only mode has none).
        syncWidgetVisibility()
    }

    func systemDidWake() {
        guard isRunning else { return }
        isAsleep = false
        // Displays can come back with different parameters, and the battery
        // moved while we were asleep.
        power.refresh()
        syncPresenter()
        displaysDidChange()
        // A menu bar popover that stayed open across sleep shows them again.
        syncWidgetVisibility()
        if machine.state.isVisible { panel?.orderFrontRegardless() }
    }

    func activeSpaceDidChange() {
        guard isRunning else { return }
        // A full-screen Space has no menu bar: a floating Island must not
        // rest over the app there. The screen's visible frame tells.
        refreshPlacement()
        // The panel joins every Space by itself; a Space switch can leave a
        // stale hover behind because no pointer event is delivered.
        reconcilePointer()
        // The visible frame can lag behind the notification while the Space
        // animates in. Look once more when it has landed; this is one check
        // per Space change, not a poll.
        spaceRecheckTask?.cancel()
        spaceRecheckTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, let self else { return }
            self.spaceRecheckTask = nil
            self.refreshPlacement()
            self.environment.menus.refresh()
            self.reconcilePointer()
        }
    }
}

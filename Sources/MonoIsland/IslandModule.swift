// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Carbon.HIToolbox
import MonoCore
import Observation

/// The app shell's window onto the Island: observable status, commands, and
/// the things that outlive the module instance (which only exists while the
/// Island runs): the widget registry, the power feed and the latency samples.
@MainActor
@Observable
public final class IslandHandle {
    /// The running controller's model, `nil` when the module is stopped.
    public private(set) var model: IslandModel?
    @ObservationIgnored private(set) weak var controller: IslandController?
    /// Called when the Island asks for MONO Control (its gear button).
    @ObservationIgnored public var onOpenSettings: (@MainActor () -> Void)?

    /// Every widget the Island can show. Other modules' adapters register
    /// theirs here once, at launch; the built-in ones are already in.
    public let widgets = IslandWidgetRegistry()
    /// Battery state, live while the Island runs and something reads it.
    public let power = IslandPowerFeed()
    /// Opening times of the Island, for diagnostics.
    public let latency = IslandLatencyRecorder()

    public init() {
        widgets.register(BatteryWidget(feed: power))
        let registry = widgets
        widgets.register(CompanionWidget(power: power, isMusicPlaying: { [weak registry] in
            (registry?.widget(.nowPlaying) as? NowPlayingWidget)?.isPlaying ?? false
        }))
        widgets.register(SystemGlanceWidget())
        // The playful ones: off until the user switches them on.
        widgets.register(YearWidget())
        widgets.register(ClockWidget())
        widgets.register(FlipCalendarWidget())
        widgets.register(CoinWidget())
        widgets.register(LookAwayWidget(present: { [weak self] in self?.controller?.submit($0) }))
    }

    public var isRunning: Bool { model != nil }
    public var state: IslandState { model?.state ?? .disabled }
    /// True after "Hide Island", until it is shown or summoned again.
    public var isHiddenByUser: Bool { model?.isHiddenByUser ?? false }
    /// `nil` when the Island is stopped.
    public var battery: BatteryState? { model == nil ? nil : power.state }

    /// Open (pinned) if closed, close if open: the shortcut's behaviour.
    /// `engagingKeyboard` is for requests that came from the keyboard: the
    /// Island then takes Escape until the user turns away. The menu bar and
    /// `mono://` leave it `false`, so Escape keeps reaching the app in front.
    public func toggleExpanded(engagingKeyboard: Bool = false) {
        controller?.toggleExpanded(engagingKeyboard: engagingKeyboard)
    }

    /// Open pinned. For the menu bar and `mono://`.
    public func open(engagingKeyboard: Bool = false) { controller?.open(engagingKeyboard: engagingKeyboard) }
    /// Close an open Island. This is what the Escape monitor triggers.
    public func close() { controller?.close() }
    /// Gives Escape back without closing the Island. The app shell calls it
    /// after running an Island action on behalf of a URL: a URL is not the
    /// user at the keyboard.
    public func releaseKeyboard() { controller?.releaseKeyboard() }
    /// True while the Island holds Escape (the user is driving it).
    public var holdsEscape: Bool { controller?.isEscapeMonitored ?? false }
    public func setPinned(_ pinned: Bool) { controller?.setPinned(pinned) }
    public func dismiss() { controller?.dismiss() }
    public func restore() { controller?.restore() }

    #if DEBUG
    /// Turns the pages of the open Island, for checks on the running app.
    public func debugShowPage(_ page: Int) { controller?.showPage(page) }
    #endif

    /// Called by `IslandMenuBarView` as it appears and disappears.
    public func setMenuBarContentVisible(_ visible: Bool) { controller?.setMenuBarContentVisible(visible) }

    #if DEBUG
    /// Raises an activity on demand, through the arbiter like any other, to
    /// exercise the animation without a charger.
    @discardableResult
    public func debugPresent(_ request: ActivityRequest) -> ActivityDisposition {
        controller?.submit(request) ?? .dropped(.noPresenter)
    }
    #endif

    /// See `IslandController.present`.
    public func present(_ overlay: IslandOverlay?) { controller?.present(overlay) }
    /// See `IslandController.wrapContent`. Kept across stops and starts.
    @ObservationIgnored public var wrapContent: (@MainActor (NSView) -> NSView)?

    func attach(_ controller: IslandController) {
        self.controller = controller
        controller.wrapContent = wrapContent
        model = controller.model
        controller.onOpenSettings = { [weak self] in self?.onOpenSettings?() }
    }

    func detach() {
        controller = nil
        model = nil
    }
}

public extension ShortcutID {
    static let toggleIsland = ShortcutID("island.toggle")
}

/// The Island as a MONO module. Starting it creates the controller and its
/// services; stopping it releases every one of them.
@MainActor
public final class IslandModule: MonoModule {
    private let settings: IslandSettings
    private let handle: IslandHandle
    private let makeEnvironment: @MainActor () -> IslandEnvironment
    private(set) var controller: IslandController?

    public static let toggleShortcut = ShortcutDefinition(
        id: .toggleIsland,
        title: "Toggle Island",
        owner: .island,
        defaultCombo: KeyCombo(keyCode: UInt32(kVK_ANSI_I), modifiers: [.control, .option])
    )

    /// Identifiers of the actions the Island exposes while it runs
    /// (`mono://action/<id>`).
    public enum ActionID {
        public static let toggle = "island.toggle"
        public static let open = "island.open"
        public static let close = "island.close"
        public static let hide = "island.hide"
        public static let show = "island.show"
    }

    public init(
        settings: IslandSettings,
        handle: IslandHandle,
        environment: @escaping @MainActor () -> IslandEnvironment = { .live() }
    ) {
        self.settings = settings
        self.handle = handle
        makeEnvironment = environment
    }

    public func start(context: ModuleContext) async throws {
        let controller = IslandController(
            settings: settings,
            environment: makeEnvironment(),
            widgets: handle.widgets,
            power: handle.power,
            activities: context.activities,
            focus: context.focus,
            latency: handle.latency
        )
        self.controller = controller
        handle.attach(controller)
        controller.start()

        // The shortcut is the keyboard: the Island it opens takes Escape.
        context.shortcuts.register(Self.toggleShortcut) { [weak controller] in
            controller?.toggleExpanded(engagingKeyboard: true)
        }
        registerActions(in: context.actions, controller: controller)

        // Belt and braces: even if `stop()` were skipped, the scope tears the
        // controller down when the manager cancels it.
        context.scope.onStop { [weak controller, weak handle] in
            controller?.stop()
            handle?.detach()
        }
    }

    /// The Island's actions. Each says whether it can run now, and answers
    /// with what happened: a palette shows a blocked command with its reason
    /// instead of running something that would do nothing.
    ///
    /// Run from the registry, `toggle` and `open` engage the keyboard: the
    /// registry is what a command palette calls, and a palette is driven
    /// from the keyboard. The app shell undoes that for `mono://` URLs.
    private func registerActions(in actions: ModuleActionRegistry, controller: IslandController) {
        let noDisplay = "The Island has no display to appear on in this mode"
        let stopped = ActionResult.unavailable(reason: "The Island is not running")

        func register(
            _ id: String, _ title: String, _ subtitle: String, _ symbol: String, keywords: [String],
            availability: @escaping @MainActor (IslandController) -> ActionAvailability,
            perform: @escaping @MainActor (IslandController) -> ActionResult
        ) {
            actions.register(
                ModuleAction(
                    id: id, title: title, subtitle: subtitle, symbolName: symbol, owner: .island,
                    category: .island, keywords: keywords
                ),
                availability: { [weak controller] in
                    guard let controller, controller.isRunning else { return .unavailable(reason: "The Island is not running") }
                    return availability(controller)
                },
                handler: { [weak controller] in
                    guard let controller, controller.isRunning else { return stopped }
                    return perform(controller)
                }
            )
        }

        register(
            ActionID.toggle, "Toggle Island", "Open the Island, or close it if it is open",
            "rectangle.topthird.inset.filled", keywords: ["notch", "open", "close", "expand", "collapse"],
            availability: { $0.hasPlacement ? .available : .unavailable(reason: noDisplay) },
            perform: {
                let wasOpen = $0.state.isOpen
                $0.toggleExpanded(engagingKeyboard: true)
                return .success(message: wasOpen ? "Island closed" : "Island opened")
            }
        )
        register(
            ActionID.open, "Open Island", "Open the Island and keep it open",
            "rectangle.expand.vertical", keywords: ["notch", "show", "expand", "pin"],
            availability: {
                guard $0.hasPlacement else { return .unavailable(reason: noDisplay) }
                return $0.state == .pinned ? .unavailable(reason: "The Island is already open") : .available
            },
            perform: {
                $0.open(engagingKeyboard: true)
                return .success(message: "Island opened")
            }
        )
        register(
            ActionID.close, "Close Island", "Close the Island if it is open",
            "rectangle.compress.vertical", keywords: ["notch", "collapse", "dismiss"],
            availability: { $0.state.isOpen ? .available : .unavailable(reason: "The Island is not open") },
            perform: {
                $0.close()
                return .success(message: "Island closed")
            }
        )
        register(
            ActionID.hide, "Hide Island", "Take the Island off the screen until you show it again",
            "eye.slash", keywords: ["notch", "remove", "disappear"],
            availability: {
                guard $0.hasPlacement else { return .unavailable(reason: noDisplay) }
                return $0.isHiddenByUser ? .unavailable(reason: "The Island is already hidden") : .available
            },
            perform: {
                $0.dismiss()
                return .success(message: "Island hidden")
            }
        )
        register(
            ActionID.show, "Show Island", "Bring back an Island you have hidden",
            "eye", keywords: ["notch", "restore", "unhide"],
            availability: { $0.isHiddenByUser ? .available : .unavailable(reason: "The Island is not hidden") },
            perform: {
                $0.restore()
                return .success(message: "Island shown")
            }
        )
    }

    public func stop() async {
        controller?.stop()
        controller = nil
        handle.detach()
    }

    /// System sleep: rest, no timer, no activity queue. The controller also
    /// hears the workspace notifications itself; both paths are idempotent.
    public func suspend() async {
        controller?.systemWillSleep()
    }

    public func resume() async {
        controller?.systemDidWake()
    }
}

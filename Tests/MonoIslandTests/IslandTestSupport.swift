// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import MonoCore
import Observation
import SwiftUI
@testable import MonoIsland

@MainActor
final class FakePower: PowerSourceProviding {
    var current: BatteryState
    private(set) var isStarted = false
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private var handler: (@MainActor (BatteryState) -> Void)?

    init(_ state: BatteryState) { current = state }

    func start(onChange: @escaping @MainActor (BatteryState) -> Void) {
        isStarted = true
        startCount += 1
        handler = onChange
    }

    func stop() {
        isStarted = false
        stopCount += 1
        handler = nil
    }

    /// Simulates the system pushing a new power state.
    func emit(_ state: BatteryState) {
        current = state
        handler?(state)
    }
}

@MainActor
final class FakeSampler: SystemSampling {
    private(set) var sampleCount = 0
    private(set) var resetCount = 0

    func sample() -> SystemSnapshot {
        sampleCount += 1
        return SystemSnapshot(
            cpuUsage: 0.25, memoryUsed: 4 << 30, memoryTotal: 8 << 30,
            storageAvailable: 100 << 30, storageTotal: 250 << 30
        )
    }

    func reset() { resetCount += 1 }
}

@MainActor
final class FakeEscapeMonitor: IslandEscapeKeyMonitoring {
    private(set) var isActive = false
    private(set) var activationCount = 0
    private(set) var deactivationCount = 0
    private var handler: (@MainActor () -> Void)?

    func activate(handler: @escaping @MainActor () -> Void) {
        isActive = true
        activationCount += 1
        self.handler = handler
    }

    func deactivate() {
        isActive = false
        deactivationCount += 1
        handler = nil
    }

    /// Simulates the user pressing Escape. Does nothing unless monitoring.
    func press() { handler?() }
}

@MainActor
final class FakeAttentionMonitor: IslandAttentionMonitoring {
    private(set) var isActive = false
    private(set) var activationCount = 0
    private(set) var deactivationCount = 0
    private var handler: (@MainActor () -> Void)?

    func activate(handler: @escaping @MainActor () -> Void) {
        isActive = true
        activationCount += 1
        self.handler = handler
    }

    func deactivate() {
        isActive = false
        deactivationCount += 1
        handler = nil
    }

    /// Simulates the user clicking elsewhere or switching application.
    /// Does nothing unless the Island is listening.
    func fire() { handler?() }
}

/// A widget that records what the Island does to it.
@MainActor
@Observable
final class ProbeWidget: IslandWidget {
    let id: IslandWidgetID
    let priority: Int
    var title: String { id.rawValue }
    var symbolName: String { "circle" }
    var availability: IslandWidgetAvailability = .available
    var span: IslandWidgetSpan
    var compactPresence: IslandCompactPresence
    var idleMark: IslandIdleMark? { IslandIdleMark(symbolName: "circle", hue: .media, label: id.rawValue) }
    var height: CGFloat?
    var unfoldedHeight: CGFloat = 0
    var hasDetail = false
    var unlockAction: IslandWidgetAction?

    @ObservationIgnored private(set) var isStarted = false
    @ObservationIgnored private(set) var isVisible = false
    /// "start", "stop", "visible", "hidden", in the order received.
    @ObservationIgnored private(set) var log: [String] = []

    init(
        _ id: String, priority: Int = 0, span: IslandWidgetSpan = .half,
        compact: IslandCompactPresence = .none
    ) {
        self.id = IslandWidgetID(rawValue: id)
        self.priority = priority
        self.span = span
        compactPresence = compact
    }

    func expandedHeight(for density: IslandDensity) -> CGFloat {
        if let height { return height + unfoldedHeight }
        switch density {
        case .compact: return 44
        case .regular: return 54
        case .comfortable: return 64
        }
    }

    /// Times its tile was drawn.
    @ObservationIgnored var expandedViews = 0
    func makeExpandedView(context: IslandWidgetContext) -> AnyView {
        expandedViews += 1
        return AnyView(EmptyView())
    }
    func makeDetailView(context: IslandWidgetContext) -> AnyView? { hasDetail ? AnyView(EmptyView()) : nil }

    func start() {
        isStarted = true
        log.append("start")
    }

    func stop() {
        isStarted = false
        log.append("stop")
    }

    func setVisible(_ visible: Bool) {
        isVisible = visible
        log.append(visible ? "visible" : "hidden")
    }
}

enum Screens {
    /// A 14-inch MacBook Pro panel at its default scaling.
    static let notched = ScreenDescriptor(
        id: 1,
        frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 944),
        safeAreaTop: 32,
        auxiliaryTopLeftWidth: 663,
        auxiliaryTopRightWidth: 664,
        backingScale: 2,
        isBuiltIn: true,
        isPrimary: true,
        uuid: "UUID-NOTCHED",
        name: "Built-in Retina Display"
    )

    /// A MacBook Air (M1): no camera housing.
    static let notchless = ScreenDescriptor(
        id: 2,
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 876),
        backingScale: 2,
        isBuiltIn: true,
        isPrimary: true,
        uuid: "UUID-NOTCHLESS",
        name: "Built-in Display"
    )

    /// The same Mac with nothing reserved at the top: the menu bar hides
    /// automatically, or the active Space is a full-screen app.
    static var notchlessMenuBarHidden: ScreenDescriptor {
        var screen = notchless
        screen.visibleFrame = screen.frame
        return screen
    }

    /// An external 4K display placed to the right of the built-in one.
    static func external(primary: Bool) -> ScreenDescriptor {
        ScreenDescriptor(
            id: 3,
            frame: CGRect(x: 1512, y: 0, width: 1920, height: 1080),
            visibleFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1055),
            backingScale: 2,
            isBuiltIn: false,
            isPrimary: primary,
            uuid: "UUID-EXTERNAL",
            name: "Studio Display"
        )
    }

    /// The notched built-in display as a secondary display.
    static var notchedSecondary: ScreenDescriptor {
        var screen = notched
        screen.isPrimary = false
        return screen
    }
}

extension BatteryState {
    static func battery(_ level: Int, pluggedIn: Bool, charging: Bool = false) -> BatteryState {
        BatteryState(hasBattery: true, level: level, isCharging: charging, isCharged: false, isPluggedIn: pluggedIn)
    }
}

func activity(
    _ title: String = "Activity",
    priority: ActivityPriority = .normal,
    duration: Duration? = nil,
    key: String? = nil,
    source: ModuleID? = .clipboard
) -> ActivityRequest {
    ActivityRequest(
        source: source, kind: .system, priority: priority, symbolName: "circle",
        title: title, isTitleVerbatim: true, duration: duration, coalescingKey: key
    )
}

/// Menus a test can move.
@MainActor
final class FakeMenus: IslandMenuLocating {
    var frames: [CGRect]?
    private(set) var refreshes = 0
    private var onChange: (@MainActor () -> Void)?
    var isStarted: Bool { onChange != nil }
    func start(onChange: @escaping @MainActor () -> Void) { self.onChange = onChange }
    func stop() { onChange = nil }
    func refresh() { refreshes += 1 }
    func move(to frames: [CGRect]?) {
        self.frames = frames
        onChange?()
    }
}

/// The displays a rig's Island sees. A class, so a test can change them.
@MainActor
final class ScreenBox {
    var screens: [ScreenDescriptor]
    init(_ screens: [ScreenDescriptor]) { self.screens = screens }
}

/// A controller with every dependency replaced by a double and no window.
@MainActor
struct IslandRig {
    let preferences = InMemoryPreferences()
    let power: FakePower
    let sampler = FakeSampler()
    let escape = FakeEscapeMonitor()
    let attention = FakeAttentionMonitor()
    let focus = KeyboardFocusArbiter()
    let registry = IslandWidgetRegistry()
    let feed = IslandPowerFeed()
    let arbiter = ActivityArbiter()
    let latency = IslandLatencyRecorder()
    let menus = FakeMenus()
    let display: ScreenBox
    let settings: IslandSettings
    let controller: IslandController

    /// `builtIns` registers the real battery and system widgets, as `IslandHandle` does.
    init(
        screens: [ScreenDescriptor] = [Screens.notchless],
        battery: BatteryState = .battery(60, pluggedIn: false),
        builtIns: Bool = true,
        configure: (IslandSettings) -> Void = { _ in }
    ) {
        power = FakePower(battery)
        let display = ScreenBox(screens)
        self.display = display
        settings = IslandSettings(store: preferences)
        configure(settings)
        if builtIns {
            registry.register(BatteryWidget(feed: feed))
            registry.register(SystemGlanceWidget())
        }
        var environment = IslandEnvironment(
            screens: { display.screens },
            power: power,
            sampler: sampler,
            presentsPanel: false,
            observesSystemEvents: false,
            samplingInterval: .milliseconds(20),
            escapeMonitor: escape,
            attentionMonitor: attention
        )
        environment.menus = menus
        controller = IslandController(
            settings: settings, environment: environment,
            widgets: registry, power: feed, activities: arbiter, focus: focus, latency: latency
        )
    }

    var systemWidget: SystemGlanceWidget? { registry.widget(.system) as? SystemGlanceWidget }
    var batteryWidget: BatteryWidget? { registry.widget(.battery) as? BatteryWidget }
}

/// Lets queued main-actor work (observation callbacks, tasks) run until `condition` holds.
@MainActor
func eventually(timeout: Duration = .seconds(20), _ condition: @MainActor () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        if ContinuousClock.now > deadline { return false }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}

/// Lets queued main-actor work run for a moment, to check that nothing happens.
@MainActor
func settle(_ duration: Duration = .milliseconds(60)) async {
    try? await Task.sleep(for: duration)
}

@MainActor
final class NoPermissions: PermissionProviding {
    func status(of kind: PermissionKind) -> PermissionStatus { .notDetermined }
}

@MainActor
final class NoShortcuts: ShortcutRegistering {
    private(set) var registered: [ShortcutID] = []
    func register(_ definition: ShortcutDefinition, handler: @escaping @MainActor () -> Void) {
        registered.append(definition.id)
    }

    func unregister(_ id: ShortcutID) { registered.removeAll { $0 == id } }
    func unregisterAll(ownedBy owner: ModuleID) { registered.removeAll() }
}

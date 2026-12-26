// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoApp
import MonoCore
import MonoDesignSystem
import MonoIsland
import MonoPermissions
import MonoShortcuts
import SwiftUI

// Scenes for: island.
//
// Each scene runs a real `IslandController` (no window, simulated display,
// a fixed battery state) and renders its surface. The data shown is demo
// data for these renders only; CPU, memory and storage are read from this Mac.
extension SnapshotScenes {
    static var island: [SnapshotScene] {
        rest + open + details + activities + states + [
            // Long enough for the second processor reading to arrive.
            SnapshotScene("island-menubar", schemes: [.dark, .light], settle: 1.4) {
                let services = SnapshotIsland.services(mode: .menuBarOnly)
                IslandMenuBarView(handle: services.island, width: 300)
                    .padding(MonoSpacing.md)
            },
        ]
    }

    // MARK: Rest and hover

    private static var rest: [SnapshotScene] {
        [
            SnapshotScene("island-idle-board", schemes: [.dark], backdrop: Color(red: 0.42, green: 0.45, blue: 0.5), settle: 1.1) { IdleBoard() },
            islandScene("island-compact-floating") { _ in },
            islandScene("island-compact-notch", display: .notched) { _ in },
            // Music playing: the level mark takes the leading side.
            islandScene("island-compact-playing-notch", display: .notched, widgets: SnapshotIsland.fiveWidgets) { _ in },
            islandScene("island-compact-playing-floating", widgets: SnapshotIsland.fiveWidgets) { _ in },
            // An event in twelve minutes takes the leading side, music the other.
            islandScene("island-compact-prominent", display: .notched, widgets: { SnapshotIsland.fiveWidgets(eventIn: 12) }) { _ in },
            islandScene("island-compact-low-battery", display: .notched, battery: SnapshotIsland.low) { _ in },
            islandScene("island-compact-charging", display: .notched, battery: SnapshotIsland.charging) { _ in },
            islandScene("island-idle-notch", display: .notched, configure: { $0.restingStyle = .minimal }) { _ in },
            islandScene("island-idle-floating", configure: { $0.restingStyle = .minimal }) { _ in },
            // With the hover trigger a resting pointer opens the Island; the
            // click trigger keeps the hover state on screen for the render.
            islandScene("island-hover-floating", configure: { $0.openTrigger = .click }) {
                $0.controller.debugSend(.pointerEntered)
            },
            islandScene("island-hover-notch", display: .notched, widgets: SnapshotIsland.fiveWidgets, configure: { $0.openTrigger = .click }) {
                $0.controller.debugSend(.pointerEntered)
            },
        ]
    }

    // MARK: Open

    private static var open: [SnapshotScene] {
        [
            islandScene("island-expanded-floating", widgets: SnapshotIsland.fiveWidgets) { $0.controller.debugSend(.clicked) },
            islandScene("island-expanded-notch", display: .notched, widgets: SnapshotIsland.fiveWidgets) { $0.controller.debugSend(.clicked) },
            islandScene("island-pinned-floating", widgets: SnapshotIsland.fiveWidgets) { $0.controller.toggleExpanded() },
            islandScene("island-pinned-notch", display: .notched, widgets: SnapshotIsland.fiveWidgets) { $0.controller.toggleExpanded() },
            // More rows than one page holds: the first page, the second, and
            // a swipe half way between them.
            islandScene("island-pages-first-notch", display: .notched, widgets: SnapshotIsland.manyWidgets) { $0.controller.toggleExpanded() },
            islandScene("island-pages-second-floating", widgets: SnapshotIsland.manyWidgets) {
                $0.controller.toggleExpanded()
                $0.controller.showPage(1)
            },
            islandScene("island-pages-swipe-notch", display: .notched, widgets: SnapshotIsland.manyWidgets) {
                $0.controller.toggleExpanded()
                $0.controller.debugSwipe(-200)
            },
            // Lyrics opened in place: the player stays on its page, which grows
            // alone. The words first, then none, then the page beside.
            islandScene("island-pages-lyrics-notch", display: .notched, widgets: { SnapshotIsland.withLyrics("First line\nSecond line\nThird line") }) {
                $0.controller.toggleExpanded()
            },
            islandScene("island-pages-lyrics-none-notch", display: .notched, widgets: { SnapshotIsland.withLyrics(nil) }) {
                $0.controller.toggleExpanded()
            },
            islandScene("island-pages-lyrics-beside-notch", display: .notched, widgets: { SnapshotIsland.withLyrics("First line\nSecond line\nThird line") }) {
                $0.controller.toggleExpanded()
                $0.controller.showPage(1)
            },
            islandScene("island-pages-off", widgets: SnapshotIsland.manyWidgets, configure: { $0.splitsIntoPages = false }) {
                $0.controller.toggleExpanded()
            },
            // The two widgets that need nothing from anyone.
            islandScene("island-expanded-builtin-floating") { $0.controller.debugSend(.clicked) },
            islandScene("island-expanded-builtin-notch", display: .notched) { $0.controller.debugSend(.clicked) },
            islandScene("island-density-compact", widgets: SnapshotIsland.fiveWidgets, configure: { $0.density = .compact }) { $0.controller.toggleExpanded() },
            islandScene("island-density-comfortable", widgets: SnapshotIsland.fiveWidgets, configure: { $0.density = .comfortable }) { $0.controller.toggleExpanded() },
            // Closing: the content has left, the shape has not closed yet.
            islandScene("island-dismissing-floating", widgets: SnapshotIsland.fiveWidgets) { $0.dismiss() },
            islandScene("island-dismissing-notch", display: .notched, widgets: SnapshotIsland.fiveWidgets) { $0.dismiss() },
            islandScene("island-charging-expanded", battery: SnapshotIsland.charging) { $0.controller.debugSend(.clicked) },
            islandScene("island-low-battery-expanded", battery: SnapshotIsland.low) { $0.controller.debugSend(.clicked) },
            islandScene("island-no-widgets", configure: {
                $0.setWidget(.battery, enabled: false)
                $0.setWidget(.system, enabled: false)
            }) { $0.controller.toggleExpanded() },
            islandScene("island-desktop-mac", battery: .desktop) { $0.controller.toggleExpanded() },
        ]
    }

    // MARK: Details

    private static var details: [SnapshotScene] {
        [
            islandScene("island-detail-battery") {
                $0.controller.toggleExpanded()
                $0.selectDetail(.battery)
            },
            islandScene("island-detail-battery-charging", display: .notched, battery: SnapshotIsland.chargingLowPower) {
                $0.controller.toggleExpanded()
                $0.selectDetail(.battery)
            },
            islandScene("island-detail-system", display: .notched) {
                $0.controller.toggleExpanded()
                $0.selectDetail(.system)
            },
            islandScene("island-detail-clipboard", widgets: SnapshotIsland.fiveWidgets) {
                $0.controller.toggleExpanded()
                $0.selectDetail(.clipboard)
            },
            islandScene("island-detail-clipboard-previews", display: .notched, widgets: { SnapshotIsland.fiveWidgets(showsClipboardPreview: true) }) {
                $0.controller.toggleExpanded()
                $0.selectDetail(.clipboard)
            },
        ]
    }

    // MARK: Activities

    private static var activities: [SnapshotScene] {
        let kinds: [(String, ActivityRequest)] = [
            ("power", IslandController.powerActivity(for: SnapshotIsland.charging)),
            ("unplugged", IslandController.powerActivity(for: SnapshotIsland.onBattery)),
            // As the Clipboard module raises it: no value, the kind's glyph.
            ("clipboard", ActivityRequest(
                source: .clipboard, kind: .clipboard, priority: .low, symbolName: "link", title: "Copied"
            )),
            ("media", ActivityRequest(
                source: .island, kind: .media, symbolName: "music.note", title: "Northern Lights",
                isTitleVerbatim: true, value: "The Example Band"
            )),
            ("calendar", ActivityRequest(
                source: .island, kind: .calendar, priority: .high, symbolName: "calendar",
                title: "Design review", isTitleVerbatim: true, value: "in 5 min"
            )),
            ("critical", ActivityRequest(
                source: .island, kind: .power, priority: .critical, symbolName: "battery.0percent",
                title: "Low battery", value: "4%", tone: .critical
            )),
        ]
        var scenes: [SnapshotScene] = []
        for (name, request) in kinds {
            scenes.append(islandScene("island-activity-\(name)-notch", display: .notched) { $0.controller.submit(request) })
            scenes.append(islandScene("island-activity-\(name)-floating") { $0.controller.submit(request) })
        }
        return scenes
    }

    // MARK: Widget states

    private static var states: [SnapshotScene] {
        [
            islandScene("island-widget-states", widgets: SnapshotIsland.stateWidgets) { $0.controller.toggleExpanded() },
            islandScene("island-widget-states-notch", display: .notched, widgets: SnapshotIsland.stateWidgets) {
                $0.controller.toggleExpanded()
            },
            islandScene("island-widget-states-compact", widgets: SnapshotIsland.stateWidgets, configure: { $0.density = .compact }) {
                $0.controller.toggleExpanded()
            },
            // What a new user sees: nothing playing, calendar not asked yet, nothing copied.
            islandScene("island-first-run", widgets: SnapshotIsland.firstRunWidgets) { $0.controller.toggleExpanded() },
        ]
    }

    private static func islandScene(
        _ name: String,
        display: SnapshotIsland.Display = .notchless,
        battery: BatteryState = SnapshotIsland.onBattery,
        widgets: @escaping @MainActor () -> [any IslandWidget] = { [] },
        configure: @escaping @MainActor (IslandSettings) -> Void = { _ in },
        drive: @escaping @MainActor (SnapshotIsland) -> Void
    ) -> SnapshotScene {
        // The Island is black in every appearance: one render is enough.
        SnapshotScene(name, schemes: [.dark], backdrop: Color(white: 0.42), settle: 1.1) {
            let island = SnapshotIsland(display: display, battery: battery, extraWidgets: widgets(), configure: configure)
            drive(island)
            return island.view
        }
    }
}

/// Menus that leave room beside the housing.
private final class SnapshotMenus: IslandMenuLocating {
    let frames: [CGRect]?
    init(frame: CGRect) { frames = [frame] }
    func refresh() {}
    func start(onChange: @escaping @MainActor () -> Void) {}
    func stop() {}
}

/// Every mark, in the four places it can stand (Figma, page 08).
private struct IdleBoard: View {
    static let marks: [(String, IslandIdleMark?)] = [
        ("presence", nil),
        ("charging", IslandIdleMark(symbolName: "bolt.fill", hue: .energy, label: "")),
        ("low", IslandIdleMark(symbolName: "battery.25percent", hue: .alert, label: "")),
        ("music", IslandIdleMark(symbolName: "music.note", hue: .media, label: "")),
        ("timer", IslandIdleMark(symbolName: "timer", hue: .focus, label: "")),
        ("event", IslandIdleMark(symbolName: "calendar", hue: .network, label: "")),
        ("shelf", IslandIdleMark(symbolName: "tray.and.arrow.down", hue: .shelf, label: "")),
        ("rest", IslandIdleMark(symbolName: "eye", hue: .companion, label: "")),
    ]
    private let islands: [[SnapshotIsland]]

    init() {
        islands = Self.marks.map { name, mark in
            [(SnapshotIsland.Display.notched, false), (.notched, true), (.notchless, false), (.notchless, true)].map { display, room in
                SnapshotIsland(
                    display: display, battery: SnapshotIsland.onBattery,
                    extraWidgets: [SnapshotWidget(name, title: name, symbol: "circle", priority: 99, compact: mark == nil ? .none : .prominent, mark: mark)],
                    roomBeside: room
                ) { _ in }
            }
        }
    }

    var body: some View {
        VStack(spacing: MonoSpacing.md) {
            ForEach(islands.indices, id: \.self) { row in
                HStack(alignment: .top, spacing: MonoSpacing.lg) {
                    ForEach(islands[row].indices, id: \.self) { column in
                        IslandSurface(model: islands[row][column].controller.model)
                            .overlay(alignment: .top) {
                                // The glass as photographed: 185 wide, 35 deep.
                                if column < 2 {
                                    UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10)
                                        .strokeBorder(Color.red.opacity(0.8), lineWidth: 0.5)
                                        .frame(width: 185, height: 35)
                                }
                            }
                            .frame(width: column < 2 ? 250 : 80, height: 42, alignment: .top)
                    }
                }
            }
        }
        .padding(MonoSpacing.lg)
    }
}

/// A running Island with no window, for renders.
@MainActor
final class SnapshotIsland {
    enum Display {
        case notchless, notched

        var descriptor: ScreenDescriptor {
            switch self {
            case .notchless:
                ScreenDescriptor(
                    id: 2, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                    visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 876),
                    isBuiltIn: true, isPrimary: true, uuid: "SNAPSHOT-NOTCHLESS", name: "Built-in Display"
                )
            case .notched:
                ScreenDescriptor(
                    id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                    visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 944),
                    safeAreaTop: 32, auxiliaryTopLeftWidth: 663, auxiliaryTopRightWidth: 664,
                    isBuiltIn: true, isPrimary: true, uuid: "SNAPSHOT-NOTCHED", name: "Built-in Retina Display"
                )
            }
        }
    }

    static let onBattery = BatteryState(
        hasBattery: true, level: 61, isCharging: false, isCharged: false, isPluggedIn: false,
        minutesRemaining: 215
    )
    static let charging = BatteryState(
        hasBattery: true, level: 61, isCharging: true, isCharged: false, isPluggedIn: true,
        minutesToFull: 48, adapterWatts: 67
    )
    static let chargingLowPower = BatteryState(
        hasBattery: true, level: 34, isCharging: true, isCharged: false, isPluggedIn: true,
        minutesToFull: 95, adapterWatts: 30, isLowPowerMode: true
    )
    static let low = BatteryState(
        hasBattery: true, level: 8, isCharging: false, isCharged: false, isPluggedIn: false,
        minutesRemaining: 19
    )

    /// Controllers stay alive for the life of the tool: their views observe them.
    private static var retained: [AnyObject] = []

    let controller: IslandController
    private let display: Display

    init(
        display: Display, battery: BatteryState, extraWidgets: [any IslandWidget], roomBeside: Bool = false,
        configure: (IslandSettings) -> Void
    ) {
        self.display = display
        let settings = IslandSettings(store: InMemoryPreferences())
        for widget in extraWidgets where widget.isOffByDefault { settings.setWidget(widget.id, enabled: true) }
        configure(settings)
        let feed = IslandPowerFeed()
        let registry = IslandWidgetRegistry()
        registry.register(BatteryWidget(feed: feed))
        registry.register(SystemGlanceWidget())
        for widget in extraWidgets { registry.register(widget) }
        var screen = display.descriptor
        screen.menuBar = .items(minX: 1200)
        var environment = IslandEnvironment(
            screens: { [screen] }, power: SnapshotPower(battery), sampler: SystemSampler(),
            presentsPanel: false, observesSystemEvents: false
        )
        if roomBeside { environment.menus = SnapshotMenus(frame: CGRect(x: 10, y: screen.frame.maxY - 24, width: 300, height: 22)) }
        controller = IslandController(
            settings: settings, environment: environment,
            widgets: registry, power: feed
        )
        controller.start()
        Self.retained.append(self)
    }

    func selectDetail(_ id: IslandWidgetID) {
        // What a click on the tile does.
        controller.model.debugSelectDetail(id)
    }

    /// Opens, then closes, and stays in `dismissing`: its timer is made long
    /// enough for the render.
    func dismiss() {
        var configuration = controller.configuration
        configuration.dismissDuration = .seconds(60)
        controller.debugSend(.configurationChanged(configuration))
        controller.toggleExpanded()
        controller.close()
    }

    /// The surface under a strip that stands for the top of the display,
    /// with the camera housing drawn where the hardware would be.
    var view: some View {
        let model = controller.model
        let notch = display == .notched ? display.descriptor.notchRect : nil
        return ZStack(alignment: .top) {
            IslandSurface(model: model)
            if let notch {
                // The hardware: nothing of the Island may show through it.
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(red: 0.16, green: 0.02, blue: 0.02))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.red.opacity(0.55), lineWidth: 1)
                    )
                    .frame(width: notch.width, height: notch.height)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: 520, alignment: .top)
        .padding(.bottom, 28)
        .frame(minHeight: 80, alignment: .top)
    }

    // MARK: Services for the menu bar view and the settings pane

    static func services(mode: IslandDisplayMode) -> AppServices {
        let preferences = InMemoryPreferences()
        let services = AppServices(
            info: AppInfo(),
            preferences: preferences,
            permissionProbe: SnapshotProbe(),
            hotKeyBackend: SnapshotHotKeys(),
            loginItem: SnapshotLoginItem(),
            islandEnvironment: {
                IslandEnvironment(
                    screens: { [Display.notchless.descriptor] }, power: SnapshotPower(onBattery),
                    sampler: SystemSampler(), presentsPanel: false, observesSystemEvents: false
                )
            }
        )
        services.islandSettings.displayMode = mode
        Task { await services.modules.startEnabledModules() }
        let deadline = Date().addingTimeInterval(3)
        while !services.island.isRunning, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        retained.append(services)
        return services
    }

    // MARK: Widgets in every state

    static func stateWidgets() -> [any IslandWidget] {
        [
            SnapshotWidget("empty", title: "Now Playing", symbol: "music.note", priority: 60, availability: .empty(message: "Nothing is playing")),
            SnapshotWidget(
                "locked", title: "Calendar", symbol: "calendar", priority: 50, span: .full,
                availability: .locked(message: "Calendar access is off"),
                unlock: IslandWidgetAction(id: "unlock", title: "Allow Access", symbolName: "lock.open") {}
            ),
            SnapshotWidget("unavailable", title: "Clipboard", symbol: "doc.on.clipboard", priority: 40, availability: .unavailable(message: "The Clipboard module is off")),
            SnapshotWidget("loading", title: "Shelf", symbol: "tray", priority: 30, availability: .loading),
            SnapshotWidget("error", title: "Monitor", symbol: "waveform.path.ecg", priority: 20, span: .full, availability: .error(message: "Could not read the sensors")),
        ]
    }

    /// The five widgets of iteration 02, each with something to show:
    /// synthetic music, a synthetic event, synthetic clipboard items.
    static func fiveWidgets() -> [any IslandWidget] { fiveWidgets(eventIn: 130) }

    static func fiveWidgets(eventIn minutes: Double = 130, showsClipboardPreview: Bool = false) -> [any IslandWidget] {
        [
            WidgetSamples.nowPlaying(WidgetSamples.playing()),
            WidgetSamples.calendar(.granted, [WidgetSamples.event("Design review", in: minutes)]),
            ClipboardIslandPreviewWidget(
                items: WidgetSamples.clipboardItems, itemCount: 48, showsPreview: showsClipboardPreview
            ),
        ]
    }

    static func manyWidgets() -> [any IslandWidget] {
        fiveWidgets() + [YearWidget(), ClockWidget(), FlipCalendarWidget(), CoinWidget()]
    }

    /// The same with the lyrics open; `nil`: the player gives none.
    static func withLyrics(_ words: String?) -> [any IslandWidget] {
        let player = NowPlayingWidget(
            source: FixedNowPlayingSource(state: WidgetSamples.playing(), words: words), openAutomationSettings: {}
        )
        player.start()
        player.toggleLyrics()
        return manyWidgets().map { $0 is NowPlayingWidget ? player : $0 }
    }

    /// The same widgets before the user has done anything.
    static func firstRunWidgets() -> [any IslandWidget] {
        [
            WidgetSamples.nowPlaying(.nothing),
            WidgetSamples.calendar(.notDetermined, []),
            ClipboardIslandPreviewWidget(items: []),
        ]
    }
}

@MainActor
final class SnapshotPower: PowerSourceProviding {
    let current: BatteryState
    init(_ state: BatteryState) { current = state }
    func start(onChange: @escaping @MainActor (BatteryState) -> Void) {}
    func stop() {}
}

private struct SnapshotProbe: PermissionProbing {
    func status(of kind: PermissionKind) -> PermissionStatus { .notDetermined }
}

@MainActor
private final class SnapshotHotKeys: HotKeyBackend {
    private var next: UInt32 = 1
    func register(_ combo: KeyCombo, handler: @escaping @MainActor () -> Void) -> HotKeyToken? {
        next += 1
        return HotKeyToken(rawValue: next)
    }

    func unregister(_ token: HotKeyToken) {}
}

@MainActor
private final class SnapshotLoginItem: LoginItemControlling {
    var status: LoginItemStatus = .disabled
    func setEnabled(_ enabled: Bool) throws {}
}

/// A stand-in for widgets other modules will provide. Demo content, used
/// only in these renders.
@MainActor
@Observable
private final class SnapshotWidget: IslandWidget {
    let id: IslandWidgetID
    let title: String
    let symbolName: String
    let priority: Int
    let span: IslandWidgetSpan
    let availability: IslandWidgetAvailability
    let compactPresence: IslandCompactPresence
    let idleMark: IslandIdleMark?
    let unlockAction: IslandWidgetAction?
    private let sample: (String, String)?

    init(
        _ id: String, title: String, symbol: String, priority: Int,
        span: IslandWidgetSpan = .half, availability: IslandWidgetAvailability = .available,
        compact: IslandCompactPresence = .none, mark: IslandIdleMark? = nil, unlock: IslandWidgetAction? = nil,
        sample: (String, String)? = nil
    ) {
        self.id = IslandWidgetID(rawValue: id)
        self.title = title
        symbolName = symbol
        self.priority = priority
        self.span = span
        self.availability = availability
        compactPresence = compact
        idleMark = mark
        unlockAction = unlock
        self.sample = sample
    }

    func makeExpandedView(context: IslandWidgetContext) -> AnyView {
        AnyView(HStack(spacing: MonoSpacing.sm + 2) {
            Image(systemName: symbolName)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(MonoColor.islandTextSecondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: sample?.0 ?? title)
                    .font(MonoFont.headline)
                    .foregroundStyle(MonoColor.islandTextPrimary)
                    .lineLimit(1)
                Text(verbatim: sample?.1 ?? "")
                    .font(MonoFont.caption)
                    .foregroundStyle(MonoColor.islandTextSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        })
    }

    func start() {}
    func stop() {}
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import MonoDesignSystem
import MonoMetrics

public extension FocusSurfaceID {
    static let monitor = FocusSurfaceID(rawValue: "monitor")
}

/// Shows Monitor's panel. An `NSPanel` in production, a recorder in tests.
@MainActor
public protocol MonitorPanelPresenting: AnyObject {
    var isVisible: Bool { get }
    /// The user clicked elsewhere, or another application came forward.
    var onResignKey: (@MainActor () -> Void)? { get set }
    /// A pinned panel was clicked again.
    var onBecomeKey: (@MainActor () -> Void)? { get set }
    /// The panel can be seen, or not: covered, on another Space, display asleep.
    var onVisibilityChange: (@MainActor (Bool) -> Void)? { get set }
    func show(_ model: MonitorPanelModel)
    /// - Parameter isDismissal: the user backed out; the panel may fade.
    func hide(isDismissal: Bool)
}

/// Shows the chosen figures in the menu bar.
@MainActor
public protocol MonitorMenuBarPresenting: AnyObject {
    var onClick: (@MainActor () -> Void)? { get set }
    /// The displays went to sleep (`true`) or woke up.
    var onDisplaySleep: (@MainActor (Bool) -> Void)? { get set }
    /// Shows these figures, or changes to them.
    func show(_ metrics: [MonitorMetric])
    func hide()
}

/// What the module needs from the system, replaceable in tests.
@MainActor
public struct MonitorEnvironment {
    public var makePanel: @MainActor () -> any MonitorPanelPresenting
    public var makeMenuBar: @MainActor (MetricsService) -> any MonitorMenuBarPresenting

    public init(
        makePanel: @escaping @MainActor () -> any MonitorPanelPresenting,
        makeMenuBar: @escaping @MainActor (MetricsService) -> any MonitorMenuBarPresenting
    ) {
        self.makePanel = makePanel
        self.makeMenuBar = makeMenuBar
    }

    public static func live(
        motion: @escaping @MainActor () -> MonoMotionPreference = { .system },
        transparency: @escaping @MainActor () -> MonoTransparencyPreference = { .system }
    ) -> MonitorEnvironment {
        MonitorEnvironment(
            makePanel: { MonitorPanelController(motion: motion, transparency: transparency) },
            makeMenuBar: { MonitorMenuBarController(metrics: $0) }
        )
    }
}

/// Monitor while it runs. It samples nothing itself: it holds one lease on
/// the shared service for the open panel, one for the menu bar, and none
/// when neither shows anything (D29, D30).
@MainActor
final class MonitorService {
    private struct Need: Equatable {
        var kinds: Set<MetricKind>
        var seconds: Int
    }

    private struct Holding {
        var need: Need
        var lease: MetricsLease
    }

    private let settings: MonitorSettings
    private let metrics: MetricsService
    private let focus: KeyboardFocusArbiter
    private let environment: MonitorEnvironment
    private weak var handle: MonitorHandle?

    private(set) var model: MonitorPanelModel?
    private var panel: (any MonitorPanelPresenting)?
    private var menuBar: (any MonitorMenuBarPresenting)?
    private var panelHolding: Holding?
    private var menuBarHolding: Holding?
    private var isSuspended = false
    private var displaysSleep = false
    /// A pinned panel nobody can see reads nothing.
    private var panelIsSeen = true

    init(
        settings: MonitorSettings, metrics: MetricsService, focus: KeyboardFocusArbiter,
        environment: MonitorEnvironment, handle: MonitorHandle
    ) {
        self.settings = settings
        self.metrics = metrics
        self.focus = focus
        self.environment = environment
        self.handle = handle
    }

    func start() {
        settings.onChange = { [weak self] in self?.settingsDidChange() }
        syncMenuBar()
    }

    /// Closes everything and gives every lease back.
    func halt() {
        settings.onChange = nil
        close(isDismissal: false)
        menuBar?.hide()
        menuBar = nil
        updateLeases()
    }

    // MARK: Panel

    var isPanelVisible: Bool { model != nil }

    func toggle() {
        if isPanelVisible { close(isDismissal: true) } else { show(nil) }
    }

    func show(_ metric: MonitorMetric?) {
        if let model {
            model.show(metric)
            takeKeyboard()
            panel?.show(model)
            return
        }
        let model = MonitorPanelModel(metrics: metrics, settings: settings, detail: metric)
        model.onClose = { [weak self] in self?.close(isDismissal: true) }
        model.onDetailChange = { [weak self] in self?.updateLeases() }
        if let handle, handle.openSettings != nil {
            model.openSettings = { [weak self, weak handle] in
                self?.close(isDismissal: false)
                handle?.openSettings?()
            }
        }
        self.model = model
        takeKeyboard()
        // Before the window: memory, storage and battery are then in its
        // first frame.
        updateLeases()
        let panel = environment.makePanel()
        panel.onResignKey = { [weak self] in self?.keyboardWentElsewhere(isDismissal: true) }
        panel.onBecomeKey = { [weak self] in self?.takeKeyboard() }
        panel.onVisibilityChange = { [weak self] isSeen in
            guard let self, self.panelIsSeen != isSeen else { return }
            self.panelIsSeen = isSeen
            self.updateLeases()
        }
        self.panel = panel
        panel.show(model)
        handle?.update(isPanelVisible: true)
    }

    func close(isDismissal: Bool) {
        guard let model else { return }
        // First: ordering the window out reports the loss of the keyboard,
        // which leads back here.
        self.model = nil
        model.freeze()
        panel?.onResignKey = nil
        panel?.onBecomeKey = nil
        panel?.onVisibilityChange = nil
        panelIsSeen = true
        panel?.hide(isDismissal: isDismissal)
        panel = nil
        focus.release(.monitor)
        updateLeases()
        handle?.update(isPanelVisible: false)
    }

    private func takeKeyboard() {
        guard !focus.holds(.monitor) else { return }
        focus.acquire(.monitor, owner: .monitor) { [weak self] in self?.keyboardWentElsewhere(isDismissal: false) }
    }

    /// A pinned panel stays, without the keyboard.
    private func keyboardWentElsewhere(isDismissal: Bool) {
        if model?.isPinned == true {
            focus.release(.monitor)
        } else {
            close(isDismissal: isDismissal)
        }
    }

    // MARK: Menu bar

    private func syncMenuBar() {
        if settings.showsInMenuBar {
            let menuBar = menuBar ?? makeMenuBar()
            self.menuBar = menuBar
            updateLeases()
            menuBar.show(settings.orderedMenuBarMetrics)
        } else {
            menuBar?.hide()
            menuBar = nil
            displaysSleep = false
            updateLeases()
        }
    }

    private func makeMenuBar() -> any MonitorMenuBarPresenting {
        let menuBar = environment.makeMenuBar(metrics)
        menuBar.onClick = { [weak self] in self?.toggle() }
        menuBar.onDisplaySleep = { [weak self] asleep in
            self?.displaysSleep = asleep
            self?.updateLeases()
        }
        return menuBar
    }

    private func settingsDidChange() { syncMenuBar() }

    // MARK: Leases

    func suspend() {
        isSuspended = true
        updateLeases()
    }

    func resume() {
        isSuspended = false
        updateLeases()
    }

    private func updateLeases() {
        let panelNeed = isSuspended || !panelIsSeen ? nil : model.map { Need(kinds: $0.kinds, seconds: settings.refresh) }
        let menuBarNeed = isSuspended || displaysSleep || menuBar == nil
            ? nil
            : Need(kinds: Set(settings.menuBarMetrics.map(\.kind)), seconds: settings.menuBarRefresh)
        hold(&panelHolding, panelNeed)
        hold(&menuBarHolding, menuBarNeed)
    }

    /// The new lease is taken before the old one goes, so that figures and
    /// histories wanted by both are not dropped in between.
    private func hold(_ holding: inout Holding?, _ need: Need?) {
        guard holding?.need != need else { return }
        let previous = holding
        holding = need.flatMap { need in
            need.kinds.isEmpty ? nil : Holding(need: need, lease: metrics.lease(need.kinds, every: .seconds(need.seconds)))
        }
        previous?.lease.release()
    }
}

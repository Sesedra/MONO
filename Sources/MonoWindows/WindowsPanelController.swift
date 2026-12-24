// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import Observation
import os
import SwiftUI

/// Where the Windows panel goes on a screen. Pure geometry, unit-tested.
public enum WindowsPanelLayout {
    /// Transparent margin around the surface, so its shadow is not clipped.
    public static let shadowMargin: CGFloat = 32

    /// Window frame for a panel of `contentSize`: centred horizontally, its
    /// top edge a little above the middle of `visibleFrame`, never outside it.
    /// The top edge does not move when the content grows.
    public static func windowFrame(contentSize: CGSize, in visibleFrame: CGRect) -> CGRect {
        let width = contentSize.width + shadowMargin * 2
        let height = contentSize.height + shadowMargin * 2
        var x = visibleFrame.midX - width / 2
        // AppKit coordinates: y grows upwards.
        var y = visibleFrame.maxY - visibleFrame.height * 0.22 - height + shadowMargin
        x = min(max(x, visibleFrame.minX - shadowMargin), visibleFrame.maxX - width + shadowMargin)
        y = min(max(y, visibleFrame.minY - shadowMargin), visibleFrame.maxY - height + shadowMargin)
        return CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
    }
}

/// The Windows panel: floating, non-activating, able to take keys without
/// making MONO the active application.
final class WindowsPanel: MonoFloatingPanel {
    /// Sees every key press first. Returns `true` when it was a panel command.
    var keyHandler: (@MainActor (NSEvent) -> Bool)?

    init() {
        super.init(contentRect: .zero)
        allowsKeyStatus = true
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isExcludedFromWindowsMenu = true
        setAccessibilityLabel(String(localized: "MONO Windows"))
        staysOnDisplay(shadowMargin: WindowsPanelLayout.shadowMargin)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let keyHandler, keyHandler(event) { return }
        super.sendEvent(event)
    }

    // ⌘-combinations are offered as key equivalents before `sendEvent`
    // sees them; the panel's own (⌘↩ and ⌘O in the explanation of the
    // permission) are taken here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, let keyHandler, keyHandler(event) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// Owns the panel window. The window exists only while something is shown.
@MainActor
final class WindowsPanelController: NSObject, WindowsPanelPresenting, NSWindowDelegate {
    var onResignKey: (@MainActor () -> Void)?
    var onApplicationChange: (@MainActor () -> Void)?
    var onDisplayChange: (@MainActor () -> Void)?

    private let motion: @MainActor () -> MonoMotionPreference
    private let transparency: @MainActor () -> MonoTransparencyPreference
    private var panel: WindowsPanel?
    private var content: WindowsPanelContent?
    /// The image of the panel that fades after the panel is gone.
    private let exitFade = MonoPanelExitFade()
    /// True while the controller passes on Escape or the loss of the
    /// keyboard: a `hide()` that arrives meanwhile is the user backing out,
    /// and fades. A panel that placed something, or that another surface
    /// replaces, is ordered out with no trace.
    private var isDismissing = false
    private var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []

    init(
        motion: @escaping @MainActor () -> MonoMotionPreference,
        transparency: @escaping @MainActor () -> MonoTransparencyPreference
    ) {
        self.motion = motion
        self.transparency = transparency
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    func show(_ content: WindowsPanelContent) {
        let panel = panel ?? makePanel()
        self.panel = panel
        self.content = content
        exitFade.cancel()
        // Rebuilt on each presentation so the user's motion and transparency
        // preferences are current. The surface is laid out at its final
        // size on the first frame, then fades in and rises
        // (`monoPanelPresence`); the panel has the keyboard from the moment
        // it is ordered in, not when that ends.
        panel.room.update(for: panel.usableArea)
        // A profile lists up to 24 windows: no display is sure to hold them.
        let isUnbounded = if case .profile = content { true } else { false }
        let root = FloatingPanelSurface(radius: MonoRadius.xl) {
            WindowsPanelView(content: content).monoScrollsOnShortDisplay(isUnbounded: isUnbounded)
        }
            .environment(\.monoPanelRoom, panel.room)
            .background(
                GeometryReader { proxy in
                    Color.clear.onChange(of: proxy.size) { _, size in
                        self.fit(contentSize: size)
                    }
                }
            )
            .monoPanelPresence(MonoPanelPresence())
            .padding(WindowsPanelLayout.shadowMargin)
            .monoEnvironment(motion: motion(), transparency: transparency())
        let (host, fitting) = MonoPanelHosting.measured(root)
        panel.contentView = host
        let margin = WindowsPanelLayout.shadowMargin * 2
        fit(contentSize: CGSize(width: max(fitting.width - margin, 1), height: max(fitting.height - margin, 1)))
        panel.makeKeyAndOrderFront(nil)
        startObserving()
    }

    /// Orders the panel out, now, for every reason. When the user backed
    /// out and motion is not reduced, its content first moves to a window
    /// that never takes the keyboard and fades there
    /// (`MonoPanelExitFade`): the application in front does not wait for it.
    func hide() {
        stopObserving()
        content = nil
        guard let panel else { return }
        let exit = MonoPanelExit.plan(isDismissal: isDismissing, reduceMotion: motion().reducesMotion)
        if case .fade(let duration) = exit { exitFade.run(from: panel, duration: duration) }
        panel.orderOut(nil)
        panel.contentView = nil
        panel.delegate = nil
        self.panel = nil
    }

    /// Sizes the window to its content. The top edge stays where it is.
    private func fit(contentSize: CGSize) {
        guard let panel else { return }
        let visibleFrame = panel.usableArea
        var frame = WindowsPanelLayout.windowFrame(contentSize: contentSize, in: visibleFrame)
        if panel.isVisible, panel.frame.width == frame.width {
            frame.origin.x = panel.frame.minX
            frame.origin.y = panel.frame.maxY - frame.height
            frame = MonoPanelPlacement.kept(frame, shadowMargin: WindowsPanelLayout.shadowMargin, in: visibleFrame)
        }
        guard frame != panel.frame else { return }
        panel.setFrame(frame, display: true)
    }

    private func makePanel() -> WindowsPanel {
        let panel = WindowsPanel()
        panel.delegate = self
        panel.keyHandler = { [weak self] event in
            guard let self, let content = self.content, let key = WindowsPanelKey(event: event) else { return false }
            self.isDismissing = key == .cancel
            defer { self.isDismissing = false }
            return content.handle(key)
        }
        return panel
    }

    /// Observers live only while the panel is visible.
    private func startObserving() {
        guard observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        let activation = workspace.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // Delivered on the main queue, as requested above.
            MainActor.assumeIsolated { self?.onApplicationChange?() }
        }
        observers.append((workspace, activation))
        let screens = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.onDisplayChange?() }
        }
        observers.append((NotificationCenter.default, screens))
    }

    private func stopObserving() {
        for observer in observers { observer.center.removeObserver(observer.token) }
        observers.removeAll()
    }

    // A click anywhere else, or another application coming forward.
    func windowDidResignKey(_ notification: Notification) {
        isDismissing = true
        defer { isDismissing = false }
        onResignKey?()
    }

    // Back from System Settings: the permission may have arrived.
    func windowDidBecomeKey(_ notification: Notification) {
        onApplicationChange?()
    }
}

// MARK: - Preview overlay

/// Where frames of the screen fall on the displays, for the overlay. Pure.
public enum WindowsOverlayLayout {
    /// One entry per display that holds a frame: the display's index in
    /// `screens` and its frames in the coordinates of a view covering that
    /// display (origin at the top left). A frame belongs to the display
    /// that holds its centre, else to the one it overlaps most; a frame on
    /// no display is dropped.
    public static func targets(for frames: [CGRect], screens: [CGRect]) -> [Int: [CGRect]] {
        var result: [Int: [CGRect]] = [:]
        for frame in frames where frame.width > 0 && frame.height > 0 {
            guard let index = screenIndex(holding: frame, in: screens) else { continue }
            result[index, default: []].append(
                MonoPlacementOverlay.rect(forScreenRect: frame, inScreenFrame: screens[index])
            )
        }
        return result
    }

    static func screenIndex(holding frame: CGRect, in screens: [CGRect]) -> Int? {
        let centre = CGPoint(x: frame.midX, y: frame.midY)
        if let index = screens.firstIndex(where: { $0.contains(centre) }) { return index }
        var best: (index: Int, area: CGFloat)?
        for (index, screen) in screens.enumerated() {
            let overlap = screen.intersection(frame)
            guard !overlap.isNull else { continue }
            let area = overlap.width * overlap.height
            if area > (best?.area ?? 0) { best = (index, area) }
        }
        return best?.index
    }
}

/// What one display's overlay draws. The window and its view stay while the
/// destination changes, so the region glides instead of being rebuilt.
@MainActor
@Observable
private final class WindowsOverlayState {
    var targets: [CGRect] = []
}

private struct WindowsOverlayRoot: View {
    let state: WindowsOverlayState

    var body: some View {
        MonoPlacementOverlay(targets: state.targets)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A transparent window that covers one display and draws the design
/// system's placement overlay. Never key, never main, transparent to the
/// pointer, and not an accessibility element: the destination is announced
/// by the picker.
private final class WindowsOverlayWindow: NSPanel {
    let state = WindowsOverlayState()

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        // Above ordinary windows, below the picker.
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        isExcludedFromWindowsMenu = true
        setAccessibilityElement(false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Shows preview rectangles on the real screen: one click-through window
/// per display that has a destination, each drawing `MonoPlacementOverlay`.
/// The windows are created when a preview starts and released when it ends.
@MainActor
final class WindowsOverlayController: WindowsOverlayPresenting {
    private let motion: @MainActor () -> MonoMotionPreference
    private let transparency: @MainActor () -> MonoTransparencyPreference
    /// By the display's frame: a display keeps its window while it has a
    /// destination, so a change of layout moves a layer, not a window.
    private var windows: [(screenFrame: CGRect, window: WindowsOverlayWindow)] = []

    init(
        motion: @escaping @MainActor () -> MonoMotionPreference = { .system },
        transparency: @escaping @MainActor () -> MonoTransparencyPreference = { .system }
    ) {
        self.motion = motion
        self.transparency = transparency
    }

    var isVisible: Bool { windows.contains { $0.window.isVisible } }

    func show(_ frames: [CGRect]) {
        let screens = NSScreen.screens.map(\.frame)
        let targets = WindowsOverlayLayout.targets(for: frames, screens: screens)
        // Displays that no longer hold a destination, or that are gone.
        windows.removeAll { entry in
            let keeps = screens.firstIndex(of: entry.screenFrame).map { targets[$0] != nil } ?? false
            if !keeps {
                entry.window.orderOut(nil)
                entry.window.contentView = nil
            }
            return !keeps
        }
        for (index, rects) in targets {
            let screenFrame = screens[index]
            if let existing = windows.first(where: { $0.screenFrame == screenFrame }) {
                existing.window.state.targets = rects
                continue
            }
            let window = WindowsOverlayWindow()
            window.state.targets = rects
            let host = NSHostingView(
                rootView: WindowsOverlayRoot(state: window.state)
                    .monoEnvironment(motion: motion(), transparency: transparency())
            )
            host.sizingOptions = []
            window.contentView = host
            window.setFrame(screenFrame, display: true)
            // Shown without becoming key and without activating MONO.
            window.orderFrontRegardless()
            windows.append((screenFrame, window))
        }
    }

    func hide() {
        for entry in windows {
            entry.window.orderOut(nil)
            entry.window.contentView = nil
        }
        windows.removeAll()
    }
}

// MARK: - Live environment

public extension WindowsEnvironment {
    /// The Accessibility list of System Settings.
    static let accessibilitySettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    )!

    /// The production environment. `openAccessibilitySettings` defaults to
    /// opening the Accessibility list directly; the app shell passes its
    /// permission centre's method instead.
    @MainActor
    static func live(
        motion: @escaping @MainActor () -> MonoMotionPreference = { .system },
        transparency: @escaping @MainActor () -> MonoTransparencyPreference = { .system },
        openAccessibilitySettings: (@MainActor () -> Void)? = nil
    ) -> WindowsEnvironment {
        WindowsEnvironment(
            system: AXWindowSystem(),
            makePanel: { WindowsPanelController(motion: motion, transparency: transparency) },
            makeOverlay: { WindowsOverlayController(motion: motion, transparency: transparency) },
            openAccessibilitySettings: openAccessibilitySettings ?? {
                NSWorkspace.shared.open(accessibilitySettingsURL)
            },
            applicationName: { WindowsApplicationNames.displayName(forBundleID: $0) },
            // The messages are fixed tokens and numbers written by this
            // module: no title, no application, no profile name.
            log: { message in MonoLog.windows.info("\(message, privacy: .public)") }
        )
    }
}

/// Names of applications, looked up when a list is drawn and never kept.
@MainActor
public enum WindowsApplicationNames {
    public static func displayName(forBundleID bundleID: String) -> String? {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return (FileManager.default.displayName(atPath: url.path) as NSString).deletingPathExtension
        }
        return NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == bundleID }?.localizedName
    }
}

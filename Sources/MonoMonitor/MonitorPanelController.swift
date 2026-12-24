// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import SwiftUI

/// Where the panel goes. Pure geometry.
enum MonitorPanelLayout {
    static let width: CGFloat = 560
    /// Room for the shadow around the surface.
    static let margin: CGFloat = 32

    /// Centred, its top a little below the menu bar, never outside
    /// `visible`. AppKit coordinates: y grows upwards.
    static func frame(content: CGSize, in visible: CGRect) -> CGRect {
        let size = CGSize(width: content.width + margin * 2, height: content.height + margin * 2)
        var y = visible.maxY - visible.height * 0.12 - size.height + margin
        y = max(y, visible.minY - margin)
        y = min(y, visible.maxY - size.height + margin)
        return CGRect(origin: CGPoint(x: (visible.midX - size.width / 2).rounded(), y: y.rounded()), size: size)
    }
}

/// Floating and non-activating: it takes keys without making MONO the
/// active application.
private final class MonitorPanel: MonoFloatingPanel {
    var keyHandler: (@MainActor (NSEvent) -> Bool)?

    init() {
        super.init(contentRect: .zero)
        allowsKeyStatus = true
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isExcludedFromWindowsMenu = true
        // A pinned panel is put where it does not get in the way.
        isMovable = true
        isMovableByWindowBackground = true
        setAccessibilityLabel(String(localized: "MONO Monitor"))
        staysOnDisplay(shadowMargin: MonitorPanelLayout.margin)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let keyHandler, keyHandler(event) { return }
        super.sendEvent(event)
    }

    // ⌘-combinations come here before `sendEvent` sees them.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, let keyHandler, keyHandler(event) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// Owns the panel's window, which exists only while it is shown.
@MainActor
final class MonitorPanelController: NSObject, MonitorPanelPresenting, NSWindowDelegate {
    var onResignKey: (@MainActor () -> Void)?
    var onBecomeKey: (@MainActor () -> Void)?
    var onVisibilityChange: (@MainActor (Bool) -> Void)?

    private let motion: @MainActor () -> MonoMotionPreference
    private let transparency: @MainActor () -> MonoTransparencyPreference
    private var panel: MonitorPanel?
    private let exitFade = MonoPanelExitFade()

    init(
        motion: @escaping @MainActor () -> MonoMotionPreference,
        transparency: @escaping @MainActor () -> MonoTransparencyPreference
    ) {
        self.motion = motion
        self.transparency = transparency
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    func show(_ model: MonitorPanelModel) {
        if let panel {
            panel.makeKeyAndOrderFront(nil)
            return
        }
        exitFade.cancel()
        let panel = MonitorPanel()
        self.panel = panel
        panel.delegate = self
        panel.keyHandler = { [weak model] event in
            guard let model, let key = MonitorPanelKey(keyCode: event.keyCode, modifiers: event.modifierFlags) else { return false }
            return model.handle(key)
        }
        panel.room.update(for: panel.usableArea)
        let root = MonitorPanelView(model: model)
            .environment(\.monoPanelRoom, panel.room)
            .background(
                GeometryReader { proxy in
                    Color.clear.onChange(of: proxy.size) { _, size in self.fit(size) }
                }
            )
            .monoPanelPresence(MonoPanelPresence())
            .padding(MonitorPanelLayout.margin)
            .monoEnvironment(motion: motion(), transparency: transparency())
        let (host, fitting) = MonoPanelHosting.measured(root)
        panel.contentView = host
        let margin = MonitorPanelLayout.margin * 2
        fit(CGSize(width: max(fitting.width - margin, 1), height: max(fitting.height - margin, 1)))
        panel.makeKeyAndOrderFront(nil)
    }

    /// The window goes now, whatever the reason; when the user backed out
    /// its image fades in a window that never takes the keyboard.
    func hide(isDismissal: Bool) {
        guard let panel else { return }
        self.panel = nil
        panel.delegate = nil
        panel.keyHandler = nil
        let exit = MonoPanelExit.plan(isDismissal: isDismissal, reduceMotion: motion().reducesMotion)
        if case .fade(let duration) = exit { exitFade.run(from: panel, duration: duration) }
        panel.orderOut(nil)
        panel.contentView = nil
    }

    /// Follows the content's height. The top edge stays where it is, which
    /// may be where the user moved it.
    private func fit(_ content: CGSize) {
        guard let panel else { return }
        let visible = panel.usableArea
        var frame = MonitorPanelLayout.frame(content: content, in: visible)
        if panel.isVisible {
            frame.origin = CGPoint(x: panel.frame.minX, y: panel.frame.maxY - frame.height)
            // Opening a detail makes it taller: not past the bottom of the display.
            frame = MonoPanelPlacement.kept(frame, shadowMargin: MonitorPanelLayout.margin, in: visible)
        }
        if frame != panel.frame { panel.setFrame(frame, display: true) }
    }

    func windowDidResignKey(_ notification: Notification) { onResignKey?() }
    func windowDidBecomeKey(_ notification: Notification) { onBecomeKey?() }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === panel else { return }
        onVisibilityChange?(window.occlusionState.contains(.visible))
    }
}

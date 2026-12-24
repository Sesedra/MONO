// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoDesignSystem
import SwiftUI

/// Where the panel goes on a screen. Pure geometry, unit-tested.
public enum ClipboardPanelLayout {
    /// Transparent margin around the surface, so its shadow is not clipped.
    public static let shadowMargin: CGFloat = 32

    /// Window frame for a panel of `contentSize`: centred horizontally, its
    /// top edge a little above the middle of `visibleFrame`, never outside it.
    public static func windowFrame(contentSize: CGSize, in visibleFrame: CGRect) -> CGRect {
        let width = contentSize.width + shadowMargin * 2
        let height = contentSize.height + shadowMargin * 2
        var x = visibleFrame.midX - width / 2
        // AppKit coordinates: y grows upwards.
        var y = visibleFrame.maxY - visibleFrame.height * 0.16 - height + shadowMargin
        x = min(max(x, visibleFrame.minX - shadowMargin), visibleFrame.maxX - width + shadowMargin)
        y = min(max(y, visibleFrame.minY - shadowMargin), visibleFrame.maxY - height + shadowMargin)
        return CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
    }
}

/// The history window: a floating, non-activating panel that may become key
/// (it has a search field) without making MONO the active application.
final class ClipboardPanel: MonoFloatingPanel {
    /// Sees every key press before the search field does. Returns `true`
    /// when the key was a panel command.
    var keyHandler: (@MainActor (NSEvent) -> Bool)?

    init() {
        super.init(contentRect: .zero)
        allowsKeyStatus = true
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isExcludedFromWindowsMenu = true
        setAccessibilityLabel(String(localized: "MONO Clipboard"))
        staysOnDisplay(shadowMargin: ClipboardPanelLayout.shadowMargin)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let keyHandler, keyHandler(event) { return }
        super.sendEvent(event)
    }
}

/// Owns the panel window. Created the first time the history is shown and
/// released when the module stops.
@MainActor
final class ClipboardPanelController: NSObject, ClipboardPanelPresenting, NSWindowDelegate {
    private let model: ClipboardPanelModel
    private let motion: @MainActor () -> MonoMotionPreference
    private let transparency: @MainActor () -> MonoTransparencyPreference
    private var panel: ClipboardPanel?

    init(
        model: ClipboardPanelModel,
        motion: @escaping @MainActor () -> MonoMotionPreference,
        transparency: @escaping @MainActor () -> MonoTransparencyPreference
    ) {
        self.model = model
        self.motion = motion
        self.transparency = transparency
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    func show() {
        let panel = panel ?? makePanel()
        self.panel = panel
        // Rebuilt on each presentation so the user's motion and transparency
        // preferences are current.
        let root = FloatingPanelSurface(radius: MonoRadius.xl) { ClipboardPanelView(model: model) }
            .padding(ClipboardPanelLayout.shadowMargin)
            .monoEnvironment(motion: motion(), transparency: transparency())
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        panel.contentView = host

        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        panel.setFrame(
            ClipboardPanelLayout.windowFrame(contentSize: ClipboardPanelMetrics.size, in: visibleFrame),
            display: true
        )
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
        panel.contentView = nil
        model.didDismiss()
    }

    private func makePanel() -> ClipboardPanel {
        let panel = ClipboardPanel()
        panel.delegate = self
        panel.keyHandler = { [weak self] event in
            guard let self, let key = ClipboardPanelKey(event: event) else { return false }
            return self.model.handle(key)
        }
        return panel
    }

    // A click anywhere else dismisses the palette.
    func windowDidResignKey(_ notification: Notification) {
        hide()
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import SwiftUI

/// Where the Creative panel goes. Pure.
enum CreativePanelLayout {
    /// Transparent margin around the surface, so its shadow is not clipped.
    static let shadowMargin: CGFloat = 32

    /// Centred, a little above the middle, inside `visibleFrame`.
    static func windowFrame(contentSize: CGSize, in visibleFrame: CGRect) -> CGRect {
        let size = CGSize(width: contentSize.width + shadowMargin * 2, height: contentSize.height + shadowMargin * 2)
        let y = visibleFrame.midY + visibleFrame.height * 0.06 - size.height / 2
        return kept(CGRect(x: visibleFrame.midX - size.width / 2, y: y, width: size.width, height: size.height), in: visibleFrame)
    }

    /// The content changed size: the top edge and the centre stay, so a panel
    /// the user moved does not jump.
    static func resized(_ frame: CGRect, contentSize: CGSize, in visibleFrame: CGRect) -> CGRect {
        let size = CGSize(width: contentSize.width + shadowMargin * 2, height: contentSize.height + shadowMargin * 2)
        return kept(
            CGRect(x: frame.midX - size.width / 2, y: frame.maxY - size.height, width: size.width, height: size.height),
            in: visibleFrame
        )
    }

    /// The surface (not its shadow) stays on the display, top edge first.
    private static func kept(_ frame: CGRect, in visibleFrame: CGRect) -> CGRect {
        let area = visibleFrame.insetBy(dx: -shadowMargin, dy: -shadowMargin)
        var frame = frame
        frame.origin.x = max(min(frame.minX, area.maxX - frame.width), area.minX).rounded()
        frame.origin.y = min(max(frame.minY, area.minY), area.maxY - frame.height).rounded()
        return frame
    }
}

final class CreativePanel: MonoFloatingPanel {
    var keyHandler: (@MainActor (NSEvent) -> Bool)?

    init() {
        super.init(contentRect: .zero)
        allowsKeyStatus = true
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        // The panel may stay while the user works elsewhere: it can be moved
        // out of the way, by any part that is not a control.
        isMovable = true
        isMovableByWindowBackground = true
        isExcludedFromWindowsMenu = true
        // Always dark, like every expressive surface.
        appearance = NSAppearance(named: .darkAqua)
        setAccessibilityLabel(String(localized: "MONO Creative"))
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let keyHandler, keyHandler(event) { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, let keyHandler, keyHandler(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    /// The caret is in a field or in the recognised text.
    var isEditingText: Bool { (firstResponder as? NSTextView)?.isEditable ?? false }
}

/// Owns the panel window, which exists only while something is shown.
@MainActor
final class CreativePanelController: NSObject, CreativePanelPresenting, NSWindowDelegate {
    var onResignKey: (@MainActor () -> Void)?
    var onBecomeKey: (@MainActor () -> Void)?
    var onApplicationChange: (@MainActor () -> Void)?

    private let motion: @MainActor () -> MonoMotionPreference
    private let transparency: @MainActor () -> MonoTransparencyPreference
    private var panel: CreativePanel?
    private var content: CreativePanelContent?
    private let exitFade = MonoPanelExitFade()
    /// The user is backing out: a `hide()` that arrives meanwhile fades.
    private var isDismissing = false
    private var activation: (any NSObjectProtocol)?

    init(
        motion: @escaping @MainActor () -> MonoMotionPreference,
        transparency: @escaping @MainActor () -> MonoTransparencyPreference
    ) {
        self.motion = motion
        self.transparency = transparency
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    func show(_ content: CreativePanelContent) {
        exitFade.cancel()
        let existing = panel
        let panel = existing ?? makePanel()
        self.panel = panel
        self.content = content
        let root = CreativePanelView(content: content)
            .background(GeometryReader { proxy in
                Color.clear.onChange(of: proxy.size) { _, size in self.fit(size) }
            })
            .monoPanelPresence(MonoPanelPresence())
            .padding(CreativePanelLayout.shadowMargin)
            .monoEnvironment(motion: motion(), transparency: transparency())
        let (host, fitting) = MonoPanelHosting.measured(root)
        panel.contentView = host
        let margin = CreativePanelLayout.shadowMargin * 2
        let size = CGSize(width: max(fitting.width - margin, 1), height: max(fitting.height - margin, 1))
        if existing == nil {
            let screen = NSScreen.main ?? NSScreen.screens.first
            panel.setFrame(CreativePanelLayout.windowFrame(contentSize: size, in: Self.area(of: screen)), display: true)
        } else {
            fit(size)
        }
        panel.makeKeyAndOrderFront(nil)
        // No field takes the caret by itself: ⌘C copies the colour, and the
        // letters of the launcher work at once.
        panel.makeFirstResponder(nil)
        observeActivation()
    }

    func hide() {
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        activation = nil
        content = nil
        guard let panel else { return }
        // Before anything else: ordering out resigns the key status, and
        // that is not the user turning elsewhere.
        panel.delegate = nil
        let exit = MonoPanelExit.plan(isDismissal: isDismissing, reduceMotion: motion().reducesMotion)
        if case .fade(let duration) = exit { exitFade.run(from: panel, duration: duration) }
        panel.orderOut(nil)
        panel.contentView = nil
        self.panel = nil
    }

    private static func area(of screen: NSScreen?) -> CGRect {
        screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
    }

    private func fit(_ size: CGSize) {
        guard let panel else { return }
        let frame = CreativePanelLayout.resized(panel.frame, contentSize: size, in: Self.area(of: panel.screen ?? NSScreen.main))
        if frame != panel.frame { panel.setFrame(frame, display: true) }
    }

    private func makePanel() -> CreativePanel {
        let panel = CreativePanel()
        panel.delegate = self
        panel.keyHandler = { [weak self, weak panel] event in
            guard let self, let panel, let content = self.content, let key = CreativePanelKey(
                keyCode: event.keyCode, modifiers: event.modifierFlags,
                characters: event.charactersIgnoringModifiers, isEditing: panel.isEditingText
            ) else { return false }
            self.isDismissing = key == .cancel
            defer { self.isDismissing = false }
            return content.handle(key)
        }
        return panel
    }

    /// While visible only: System Settings coming forward, or going away.
    private func observeActivation() {
        guard activation == nil else { return }
        activation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // Delivered on the main queue, as requested above.
            MainActor.assumeIsolated { self?.onApplicationChange?() }
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        isDismissing = true
        defer { isDismissing = false }
        onResignKey?()
    }

    func windowDidBecomeKey(_ notification: Notification) { onBecomeKey?() }
}

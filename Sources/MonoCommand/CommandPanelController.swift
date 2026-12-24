// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoDesignSystem
import Observation
import SwiftUI

/// A display, reduced to what placing the palette needs.
public struct CommandScreen: Equatable, Sendable {
    public var frame: CGRect
    /// The frame without the menu bar and the Dock.
    public var visibleFrame: CGRect

    public init(frame: CGRect, visibleFrame: CGRect) {
        self.frame = frame
        self.visibleFrame = visibleFrame
    }
}

/// Where the palette goes and how large it may be. Pure geometry in AppKit
/// coordinates (y grows upwards, secondary displays may have negative
/// origins), unit-tested.
public enum CommandPanelLayout {
    /// Transparent margin around the surface, so its shadow is not clipped.
    public static let shadowMargin: CGFloat = 32
    /// The palette at its best: wide enough for a file name and its folder.
    public static let idealSize = CGSize(width: 620, height: 468)
    /// Below this the palette stops being usable; it is never asked to be
    /// narrower unless the display itself is.
    public static let minimumSize = CGSize(width: 320, height: 160)
    /// Space kept between the palette and the edges of the usable area.
    public static let edgeInset: CGFloat = 16
    /// How far down the usable area the top of the palette sits.
    public static let topFraction: CGFloat = 0.2

    /// The display the palette opens on: the one that has the keyboard (the
    /// display of the window the user is typing in), else the one under the
    /// pointer, else the first.
    public static func screenIndex(screens: [CommandScreen], keyboardScreen: Int?, pointer: CGPoint) -> Int? {
        guard !screens.isEmpty else { return nil }
        if let keyboardScreen, screens.indices.contains(keyboardScreen) { return keyboardScreen }
        if let index = screens.firstIndex(where: { contains($0.frame, pointer) }) { return index }
        return 0
    }

    /// Half-open, like `NSMouseInRect`: a point on the shared edge of two
    /// displays belongs to exactly one of them.
    static func contains(_ rect: CGRect, _ point: CGPoint) -> Bool {
        point.x >= rect.minX && point.x < rect.maxX && point.y >= rect.minY && point.y < rect.maxY
    }

    /// The width of the palette and the most height it may take on a display
    /// with this usable area.
    public static func paletteSize(in visibleFrame: CGRect) -> CGSize {
        let availableWidth = max(visibleFrame.width - edgeInset * 2, 0)
        let availableHeight = max(visibleFrame.height - edgeInset * 2, 0)
        return CGSize(
            width: min(idealSize.width, max(availableWidth, min(minimumSize.width, visibleFrame.width))).rounded(.down),
            height: min(idealSize.height, max(availableHeight, min(minimumSize.height, visibleFrame.height))).rounded(.down)
        )
    }

    /// The rectangle the palette occupies when it is at its tallest: centred
    /// horizontally, its top edge a fifth of the way down, always inside
    /// `visibleFrame`. The palette grows downwards from that top edge.
    public static func paletteFrame(in visibleFrame: CGRect) -> CGRect {
        let size = paletteSize(in: visibleFrame)
        let x = visibleFrame.midX - size.width / 2
        let wantedTop = visibleFrame.maxY - visibleFrame.height * topFraction
        // Keep the usual inset on both sides when there is room for it,
        // otherwise share what room there is.
        let inset = min(edgeInset, max(visibleFrame.height - size.height, 0) / 2)
        let lowestTop = visibleFrame.minY + inset + size.height
        let highestTop = visibleFrame.maxY - inset
        let top = min(max(wantedTop, lowestTop), highestTop)
        return CGRect(x: x.rounded(), y: (top - size.height).rounded(), width: size.width, height: size.height)
    }

    /// The window: the palette's rectangle plus the shadow margin all around.
    public static func windowFrame(in visibleFrame: CGRect) -> CGRect {
        paletteFrame(in: visibleFrame).insetBy(dx: -shadowMargin, dy: -shadowMargin)
    }
}

/// The palette window: a floating, non-activating panel that becomes key
/// (it has a search field) without making MONO the active application.
final class CommandPanel: MonoFloatingPanel {
    /// Sees every key press before the search field does. Returns `true`
    /// when the key was a palette command.
    var keyHandler: (@MainActor (NSEvent) -> Bool)?

    init() {
        super.init(contentRect: .zero)
        allowsKeyStatus = true
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isExcludedFromWindowsMenu = true
        setAccessibilityLabel(String(localized: "MONO Command"))
        staysOnDisplay(shadowMargin: CommandPanelLayout.shadowMargin)
    }

    /// While an input method is composing (accents, Japanese, Chinese…),
    /// Return, Escape and the arrows belong to it, not to the palette.
    private var isComposingText: Bool {
        (firstResponder as? NSTextView)?.hasMarkedText() ?? false
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, !isComposingText, let keyHandler, keyHandler(event) { return }
        super.sendEvent(event)
    }

    // ⌘-combinations are offered as key equivalents before `sendEvent` sees
    // them; the palette's own (⌘K, ⌘D, ⌘1…) are taken here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, !isComposingText, let keyHandler, keyHandler(event) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// The palette as it was when it closed. Set once, when its image starts to
/// fade; released with the window that fades it.
@MainActor
@Observable
final class CommandPaletteExit {
    var frozen: CommandPaletteModel?
}

/// Owns the palette window. Created the first time the palette is shown and
/// released when the module stops.
@MainActor
final class CommandPanelController: NSObject, CommandPanelPresenting, NSWindowDelegate {
    private let model: CommandPaletteModel
    private let motion: @MainActor () -> MonoMotionPreference
    private let transparency: @MainActor () -> MonoTransparencyPreference
    private var panel: CommandPanel?
    /// True between `show()` and `hide()`: a resignation of key status
    /// outside that window is the panel being ordered out by `hide()` itself.
    private var isShown = false
    /// What this presentation shows once it is leaving. One per `show()`.
    private var leaving: CommandPaletteExit?
    /// The image of the surface that fades after the panel is gone.
    private let exitFade = MonoPanelExitFade()
    /// True while the controller is passing on something that dismisses the
    /// palette with nothing to follow it (Escape, a click elsewhere): a
    /// `hide()` that arrives meanwhile fades. Every other close (a result
    /// was launched, another surface took over, the shortcut, the module
    /// stopping) is ordered out with no trace.
    private var isDismissing = false

    init(
        model: CommandPaletteModel,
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

        let screens = NSScreen.screens
        let described = screens.map { CommandScreen(frame: $0.frame, visibleFrame: $0.visibleFrame) }
        // `NSScreen.main` is the display of the window that has the keyboard.
        let keyboardScreen = NSScreen.main.flatMap { main in screens.firstIndex { $0 === main } }
        let index = CommandPanelLayout.screenIndex(
            screens: described, keyboardScreen: keyboardScreen, pointer: NSEvent.mouseLocation
        )
        let visibleFrame = index.map { described[$0].visibleFrame } ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        model.paletteSize = CommandPanelLayout.paletteSize(in: visibleFrame)

        // A palette called back while its last image fades: the image goes.
        exitFade.cancel()
        // Rebuilt on each presentation so the user's motion and transparency
        // preferences are current.
        let presence = MonoPanelPresence()
        let leaving = CommandPaletteExit()
        self.leaving = leaving
        let root = CommandPaletteWindowContent(model: model, presence: presence, exit: leaving)
            .monoEnvironment(motion: motion(), transparency: transparency())
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        panel.contentView = host
        panel.setFrame(CommandPanelLayout.windowFrame(in: visibleFrame), display: true)
        isShown = true
        panel.makeKeyAndOrderFront(nil)
        // "Ready" means drawn once: the measurement of the opening ends here.
        panel.displayIfNeeded()
    }

    /// Orders the palette out, now, for every reason: the application the
    /// user came from has its keys back in this turn, fade or not.
    ///
    /// When the user backed out and motion is not reduced, the content is
    /// first handed to a window that never takes the keyboard, where it
    /// fades for `paletteClose.settlingTime`. The model empties the palette
    /// as soon as this returns, so the image draws a frozen copy of it,
    /// released with that window.
    func hide() {
        isShown = false
        guard let panel, panel.isVisible else { return }
        let exit = MonoPanelExit.plan(isDismissal: isDismissing, reduceMotion: motion().reducesMotion)
        if case .fade(let duration) = exit {
            leaving?.frozen = model.frozenForExit()
            exitFade.run(from: panel, duration: duration)
        }
        leaving = nil
        panel.orderOut(nil)
        panel.contentView = nil
    }

    private func makePanel() -> CommandPanel {
        let panel = CommandPanel()
        panel.delegate = self
        panel.keyHandler = { [weak self] event in
            guard let self, let key = CommandPaletteKey(event: event) else { return false }
            // Escape that leaves a level or a confirmation hides nothing;
            // Escape that closes the palette is the user backing out.
            self.isDismissing = key == .escape
            defer { self.isDismissing = false }
            return self.model.handle(key)
        }
        return panel
    }

    // A click anywhere else, or another application coming forward,
    // dismisses the palette.
    func windowDidResignKey(_ notification: Notification) {
        guard isShown else { return }
        isDismissing = true
        defer { isDismissing = false }
        model.close(.lostFocus)
    }
}

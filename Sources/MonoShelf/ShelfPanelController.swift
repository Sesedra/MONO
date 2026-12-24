// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoDesignSystem
import Quartz
import SwiftUI

@MainActor
protocol ShelfPanelPresenting: AnyObject {
    /// The panel took the keyboard, or lost it.
    var onKeyChange: (@MainActor (Bool) -> Void)? { get set }
    /// Shows the panel with the keyboard, or gives it back to one that is there.
    func show()
    func hide(isDismissal: Bool)
}

/// Where the Shelf goes on a screen. Pure geometry, unit-tested.
enum ShelfPanelLayout {
    static let shadowMargin: CGFloat = 32
    static let edgeInset: CGFloat = MonoSpacing.lg

    /// At the trailing edge, near the top: the Shelf stays while the user
    /// works in other windows, so it keeps out of the middle.
    static func windowFrame(contentSize: CGSize, in visibleFrame: CGRect) -> CGRect {
        let size = CGSize(width: contentSize.width + shadowMargin * 2, height: contentSize.height + shadowMargin * 2)
        let origin = CGPoint(
            x: visibleFrame.maxX - edgeInset - contentSize.width - shadowMargin,
            y: visibleFrame.maxY - edgeInset - contentSize.height - shadowMargin
        )
        return clamped(CGRect(origin: origin, size: size), in: visibleFrame)
    }

    /// The same top edge for another height, and never outside the screen.
    static func resized(_ frame: CGRect, contentSize: CGSize, in visibleFrame: CGRect) -> CGRect {
        let height = contentSize.height + shadowMargin * 2
        return clamped(
            CGRect(x: frame.minX, y: frame.maxY - height, width: contentSize.width + shadowMargin * 2, height: height),
            in: visibleFrame
        )
    }

    private static func clamped(_ frame: CGRect, in visibleFrame: CGRect) -> CGRect {
        MonoPanelPlacement.kept(frame, shadowMargin: shadowMargin, in: visibleFrame)
    }

    /// Where the Shelf was left, by its top trailing corner, if that place is
    /// still on a display. `nil` otherwise. It lies near an edge by default:
    /// its shadow reaches the next display, and that is not where it was.
    static func remembered(topRight: CGPoint, contentSize: CGSize, displays: [CGRect]) -> CGRect? {
        let size = CGSize(width: contentSize.width + shadowMargin * 2, height: contentSize.height + shadowMargin * 2)
        let frame = CGRect(origin: CGPoint(x: topRight.x - size.width, y: topRight.y - size.height), size: size)
        let surface = frame.insetBy(dx: shadowMargin, dy: shadowMargin)
        return MonoPanelPlacement.display(of: surface, among: displays).map { clamped(frame, in: displays[$0]) }
    }
}

/// The Shelf's window: floating, non-activating, able to take keys without
/// making MONO the active application.
final class ShelfPanel: MonoFloatingPanel {
    var keyHandler: (@MainActor (NSEvent) -> Bool)?
    /// What Quick Look shows. Empty: the panel does not control it.
    var previewURLs: [URL] = []

    init() {
        super.init(contentRect: .zero)
        allowsKeyStatus = true
        level = .floating
        // A file is often taken in one Space and left in another: the Shelf
        // follows, full-screen applications included, until it is closed.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isExcludedFromWindowsMenu = true
        setAccessibilityLabel(String(localized: "MONO Shelf"))
        staysOnDisplay(shadowMargin: ShelfPanelLayout.shadowMargin)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let keyHandler, keyHandler(event) { return }
        super.sendEvent(event)
    }

    // ⌘-combinations are offered as key equivalents before `sendEvent` sees them.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, let keyHandler, keyHandler(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    // MARK: Quick Look: the system asks the key window who controls it

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        // The three calls come from AppKit, on the main thread; the category
        // that declares them is not annotated.
        MainActor.assumeIsolated { !previewURLs.isEmpty }
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { QLPreviewPanel.shared().dataSource = self }
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { QLPreviewPanel.shared().dataSource = nil }
    }
}

extension ShelfPanel: @preconcurrency QLPreviewPanelDataSource {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewURLs.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        previewURLs.indices.contains(index) ? previewURLs[index] as NSURL : nil
    }
}

/// Owns the window. It exists only while the Shelf is on screen.
@MainActor
final class ShelfPanelController: NSObject, ShelfPanelPresenting, NSWindowDelegate {
    var onKeyChange: (@MainActor (Bool) -> Void)?

    private let model: ShelfPanelModel
    private let motion: @MainActor () -> MonoMotionPreference
    private let transparency: @MainActor () -> MonoTransparencyPreference
    private var panel: ShelfPanel?
    private let exitFade = MonoPanelExitFade()
    private var observers: [any NSObjectProtocol] = []
    /// Where the user moved it, until MONO quits.
    private var lastTopRight: CGPoint?

    init(
        model: ShelfPanelModel,
        motion: @escaping @MainActor () -> MonoMotionPreference,
        transparency: @escaping @MainActor () -> MonoTransparencyPreference
    ) {
        self.model = model
        self.motion = motion
        self.transparency = transparency
        super.init()
        model.onQuickLook = { [weak self] urls in self?.toggleQuickLook(urls) }
    }

    func show() {
        if let panel {
            panel.makeKeyAndOrderFront(nil)
            return
        }
        exitFade.cancel()
        let panel = ShelfPanel()
        self.panel = panel
        panel.delegate = self
        panel.keyHandler = { [weak self] event in
            guard let self, let key = ShelfPanelKey(event: event) else { return false }
            return self.model.handle(key)
        }
        panel.room.update(for: visibleFrame())
        let (host, size) = Self.makeHost(
            model: model, motion: motion(), transparency: transparency(), room: panel.room, onResize: { [weak self] in self?.fit($0) }
        )
        // The whole panel is a place to drop: the hosting view takes no drag
        // itself, so the system offers it to the view around.
        let receiver = ShelfDropReceiver(
            capacity: { [weak model] in model.map { (max(0, $0.limit - $0.items.count), $0.limit) } },
            accept: { [service = model.service] in service.accept($0) }
        )
        receiver.onStateChange = { [weak model] in model?.drop = $0 }
        receiver.onReport = { [weak model] in model?.note($0) }
        panel.contentView = ShelfDropTargetView(receiver: receiver, content: host)

        let frame = lastTopRight.flatMap {
            ShelfPanelLayout.remembered(topRight: $0, contentSize: size, displays: NSScreen.screens.map(\.visibleFrame))
        } ?? ShelfPanelLayout.windowFrame(contentSize: size, in: visibleFrame())
        panel.setFrame(frame, display: true)
        startObserving()
        panel.makeKeyAndOrderFront(nil)
    }

    /// The view of the panel and the size of its surface. Measured before the
    /// sizing options are cleared: a hosting view without them answers zero.
    static func makeHost(
        model: ShelfPanelModel, motion: MonoMotionPreference, transparency: MonoTransparencyPreference,
        room: MonoPanelRoom? = nil, onResize: @escaping @MainActor (CGSize) -> Void
    ) -> (host: NSView, size: CGSize) {
        let root = ShelfPanelView(model: model)
            .environment(\.monoPanelRoom, room)
            .background(GeometryReader { proxy in
                Color.clear.onChange(of: proxy.size) { _, size in onResize(size) }
            })
            .monoPanelPresence(MonoPanelPresence())
            .padding(ShelfPanelLayout.shadowMargin)
            .monoEnvironment(motion: motion, transparency: transparency)
        let (host, fitting) = MonoPanelHosting.measured(root)
        let margin = ShelfPanelLayout.shadowMargin * 2
        return (host, CGSize(width: max(fitting.width - margin, 1), height: max(fitting.height - margin, 1)))
    }

    func hide(isDismissal: Bool) {
        stopObserving()
        guard let panel else { return }
        closeQuickLook()
        lastTopRight = CGPoint(x: panel.frame.maxX, y: panel.frame.maxY)
        let exit = MonoPanelExit.plan(isDismissal: isDismissal, reduceMotion: motion().reducesMotion)
        if case .fade(let duration) = exit { exitFade.run(from: panel, duration: duration) }
        panel.orderOut(nil)
        panel.contentView = nil
        panel.delegate = nil
        self.panel = nil
    }

    private func visibleFrame() -> CGRect {
        let pointer = NSEvent.mouseLocation
        let screen = panel.flatMap { $0.isVisible ? $0.screen : nil }
            ?? NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
        return screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
    }

    private func fit(_ contentSize: CGSize) {
        guard let panel, panel.isVisible else { return }
        let frame = ShelfPanelLayout.resized(panel.frame, contentSize: contentSize, in: visibleFrame())
        if frame != panel.frame { panel.setFrame(frame, display: true) }
    }

    // MARK: While on screen

    /// Disks that come and go change what the items are worth. The system
    /// says when; nothing is polled, and nothing listens once it is closed.
    private func startObserving() {
        guard observers.isEmpty else { return }
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in
                // Delivered on the main queue, as requested above.
                MainActor.assumeIsolated { self?.model.service.refresh() }
            })
        }
    }

    private func stopObserving() {
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers = []
    }

    func windowDidBecomeKey(_ notification: Notification) { onKeyChange?(true) }
    func windowDidResignKey(_ notification: Notification) { onKeyChange?(false) }

    // MARK: Quick Look

    private func toggleQuickLook(_ urls: [URL]) {
        guard let panel else { return }
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible, panel.previewURLs == urls {
            closeQuickLook()
            return
        }
        panel.previewURLs = urls
        guard let preview = QLPreviewPanel.shared() else { return }
        preview.updateController()
        preview.makeKeyAndOrderFront(nil)
        if preview.dataSource != nil { preview.reloadData() }
    }

    private func closeQuickLook() {
        guard let panel, !panel.previewURLs.isEmpty else { return }
        panel.previewURLs = []
        if QLPreviewPanel.sharedPreviewPanelExists() { QLPreviewPanel.shared().orderOut(nil) }
    }
}

extension ShelfEnvironment {
    static func live(
        motion: @escaping @MainActor () -> MonoMotionPreference,
        transparency: @escaping @MainActor () -> MonoTransparencyPreference
    ) -> ShelfEnvironment {
        ShelfEnvironment(
            references: SystemShelfReferences(),
            thumbnails: QuickLookThumbnailer(),
            open: { urls in urls.reduce(true) { NSWorkspace.shared.open($1) && $0 } },
            reveal: { NSWorkspace.shared.activateFileViewerSelecting($0) },
            copyReferences: { copy($0, to: .general) },
            readPasteboard: { ShelfDropPayload.read(.general) },
            chooseFiles: { await choose(several: $0) },
            makePanel: { ShelfPanelController(model: $0, motion: motion, transparency: transparency) }
        )
    }

    /// References, as Finder writes them: pasting in Finder copies the files.
    static func copy(_ urls: [URL], to pasteboard: NSPasteboard) -> Bool {
        pasteboard.clearContents()
        return pasteboard.writeObjects(urls.map { $0 as NSURL })
    }

    private static func choose(several: Bool) async -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = several
        panel.prompt = String(localized: "Choose")
        // The open panel needs an active application, unlike the Shelf.
        NSApp.activate()
        return await withCheckedContinuation { continuation in
            panel.begin { response in
                continuation.resume(returning: response == .OK ? panel.urls : [])
            }
        }
    }
}

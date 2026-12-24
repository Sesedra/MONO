// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoDesignSystem
import SwiftUI

/// Covers one display while the user chooses what to capture.
private final class CaptureOverlayWindow: NSPanel {
    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        // Above the menu bar, the Dock and MONO's own panels.
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isExcludedFromWindowsMenu = true
        setAccessibilityLabel(String(localized: "Choose what to capture"))
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    /// The whole display, menu bar and notch included.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Draws the veil, the outline of the choice and its brackets with layers: a
/// drag moves three paths and lays nothing out.
final class CaptureOverlayView: NSView {
    private let model: CaptureSelectionModel
    private let screenFrame: CGRect
    /// Called after an event that may have changed the model.
    var onEvent: (@MainActor () -> Void)?
    private let pointer: @MainActor () -> CGPoint

    private let veil = CAShapeLayer()
    private let outline = CAShapeLayer()
    private let brackets = CAShapeLayer()
    private var label: NSHostingView<AnyView>?
    private var toolbar: NSHostingView<AnyView>?
    private let environment: (AnyView) -> AnyView

    init(
        model: CaptureSelectionModel, screenFrame: CGRect,
        pointer: @escaping @MainActor () -> CGPoint = { NSEvent.mouseLocation },
        environment: @escaping (AnyView) -> AnyView
    ) {
        self.pointer = pointer
        self.model = model
        self.screenFrame = screenFrame
        self.environment = environment
        super.init(frame: CGRect(origin: .zero, size: screenFrame.size))
        wantsLayer = true
        // `actions` empty: the paths follow the pointer, they do not animate.
        for shape in [veil, outline, brackets] {
            shape.actions = ["path": NSNull(), "hidden": NSNull()]
            shape.frame = bounds
            layer?.addSublayer(shape)
        }
        veil.fillRule = .evenOdd
        veil.fillColor = NSColor.black.withAlphaComponent(0.38).cgColor
        outline.fillColor = nil
        outline.strokeColor = NSColor.white.withAlphaComponent(0.9).cgColor
        outline.lineWidth = 1
        brackets.fillColor = nil
        brackets.strokeColor = NSColor(MonoHue.creative.accent).cgColor
        brackets.lineWidth = 4
        brackets.lineCap = .round
        brackets.lineJoin = .round
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// On the display with the pointer, out of the way while drawing.
    private func placeToolbar() {
        guard screenFrame.contains(pointer()), !model.isDragging else {
            toolbar?.isHidden = true
            return
        }
        if toolbar == nil {
            let view = NSHostingView(rootView: environment(AnyView(
                CaptureToolbar(model: model) { [weak self] in self?.onEvent?() }
            )))
            addSubview(view)
            toolbar = view
        }
        guard let toolbar else { return }
        toolbar.isHidden = false
        let size = toolbar.fittingSize
        toolbar.frame = CGRect(
            x: (bounds.midX - size.width / 2).rounded(), y: (bounds.height * 0.07).rounded(),
            width: size.width, height: size.height
        )
    }

    func refresh() {
        placeToolbar()
        let whole = CGPath(rect: bounds, transform: nil)
        let visible = model.highlight.map { $0.intersection(screenFrame) }.flatMap { $0.isEmpty ? nil : $0 }
        guard let visible, let highlight = model.highlight else {
            veil.path = whole
            outline.isHidden = true
            brackets.isHidden = true
            placeLabel(for: nil)
            return
        }
        let origin = CGPoint(x: -screenFrame.minX, y: -screenFrame.minY)
        let hole = visible.offsetBy(dx: origin.x, dy: origin.y)
        let path = CGMutablePath()
        path.addRect(bounds)
        path.addRect(hole)
        veil.path = path
        outline.isHidden = false
        brackets.isHidden = false
        let full = highlight.offsetBy(dx: origin.x, dy: origin.y)
        outline.path = CGPath(rect: full.insetBy(dx: -0.5, dy: -0.5), transform: nil)
        brackets.path = Self.brackets(around: full)
        placeLabel(for: hole)
    }

    /// The four corners of a viewfinder.
    static func brackets(around rect: CGRect) -> CGPath {
        let arm = min(22, rect.width / 3, rect.height / 3)
        let path = CGMutablePath()
        for (x, dx) in [(rect.minX, arm), (rect.maxX, -arm)] {
            for (y, dy) in [(rect.minY, arm), (rect.maxY, -arm)] {
                path.move(to: CGPoint(x: x + dx, y: y))
                path.addLine(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x, y: y + dy))
            }
        }
        return path
    }

    /// The pill with the dimensions: under the choice, or inside it when
    /// there is no room. With nothing chosen, the instructions, on the
    /// display that has the pointer.
    private func placeLabel(for hole: CGRect?) {
        let holdsPointer = screenFrame.contains(pointer())
        let ownsChoice = model.highlight.map { screenFrame.contains(CGPoint(x: $0.midX, y: max($0.minY, screenFrame.minY))) } ?? false
        guard hole != nil ? ownsChoice : holdsPointer else {
            label?.isHidden = true
            return
        }
        let view = environment(AnyView(CaptureSelectionPill(model: model)))
        if let label {
            label.rootView = view
        } else {
            let label = NSHostingView(rootView: view)
            addSubview(label)
            self.label = label
        }
        guard let label else { return }
        label.isHidden = false
        let size = label.fittingSize
        let gap: CGFloat = 12
        var origin: CGPoint
        if let hole {
            origin = CGPoint(x: hole.midX - size.width / 2, y: hole.minY - size.height - gap)
            if origin.y < gap { origin.y = hole.minY + gap }
        } else {
            origin = CGPoint(x: bounds.midX - size.width / 2, y: bounds.height * 0.07 + 56)
        }
        origin.x = min(max(origin.x, gap), max(bounds.width - size.width - gap, gap))
        label.frame = CGRect(origin: CGPoint(x: origin.x.rounded(), y: origin.y.rounded()), size: size)
    }

    // MARK: Events

    /// In AppKit's global coordinates: a drag that leaves this display keeps
    /// arriving here, with the position on the other one.
    private func location(_ event: NSEvent) -> CGPoint { window?.convertPoint(toScreen: event.locationInWindow) ?? .zero }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: bounds, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .cursorUpdate], owner: self
        ))
    }

    override func cursorUpdate(with event: NSEvent) {
        (model.target == .area ? NSCursor.crosshair : .pointingHand).set()
    }

    override func mouseEntered(with event: NSEvent) {
        window?.makeKey()
        onEvent?()
    }

    override func mouseMoved(with event: NSEvent) {
        cursorUpdate(with: event)
        guard model.target != .area else { return }
        let before = model.highlight
        model.pointerMoved(to: location(event))
        if model.highlight != before { onEvent?() }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        model.pointerDown(at: location(event), clickCount: event.clickCount)
        onEvent?()
    }

    override func mouseDragged(with event: NSEvent) {
        model.pointerDragged(to: location(event))
        onEvent?()
    }

    override func mouseUp(with event: NSEvent) {
        guard model.isDragging else { return }
        model.pointerUp(at: location(event))
        onEvent?()
    }

    override func rightMouseDown(with event: NSEvent) { model.cancel() }

    override func keyDown(with event: NSEvent) {
        // Every key ends here: nothing typed during the selection goes on.
        if event.keyCode == 49 {
            model.isSpaceHeld = true
            return
        }
        guard let key = CaptureKey(
            keyCode: event.keyCode, modifiers: event.modifierFlags, characters: event.charactersIgnoringModifiers
        ) else { return }
        model.handle(key)
        onEvent?()
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { model.isSpaceHeld = false }
    }
}

/// What the selection says of itself: its size, in points then in pixels.
struct CaptureSelectionPill: View {
    let model: CaptureSelectionModel

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.sm) {
            if let dimensions = model.dimensions {
                if model.target != .area, let name = model.window?.applicationName ?? model.display?.name {
                    Text(verbatim: name).monoText(.callout, .secondary).lineLimit(1)
                }
                Text(verbatim: dimensions)
                    .font(MonoFont.metric(size: 17, weight: .semibold)).contentTransition(.identity)
                if let pixels = model.pixelDimensions {
                    Text(verbatim: pixels).font(MonoFont.metric(size: 11)).foregroundStyle(MonoColor.islandTextSecondary)
                }
            } else {
                Text(prompt).font(MonoFont.bodyEmphasised)
            }
        }
        .fixedSize()
        .padding(.horizontal, MonoSpacing.lg)
        .padding(.vertical, MonoSpacing.sm)
        .modifier(CaptureOverlayChrome())
        .accessibilityElement(children: .combine)
    }

    private var prompt: LocalizedStringKey {
        switch model.target {
        case .area: "Drag over what you want to capture"
        case .window: model.windows == nil ? "Looking for windows…" : "No window to capture here"
        case .display: "Point at what you want to capture"
        }
    }
}

/// What can be chosen, and the keys that work. At the bottom of the display
/// that has the pointer.
struct CaptureToolbar: View {
    let model: CaptureSelectionModel
    let onEvent: @MainActor () -> Void

    var body: some View {
        HStack(spacing: MonoSpacing.xs) {
            ForEach(CaptureTarget.allCases, id: \.self) { target in
                let isOn = model.target == target
                Button {
                    model.choose(target)
                    onEvent()
                } label: {
                    HStack(spacing: MonoSpacing.tight) {
                        MonoIcon(target.symbolName, scale: .small)
                        Text(LocalizedStringKey(target.title)).font(MonoFont.bodyEmphasised)
                    }
                    .foregroundStyle(isOn ? MonoPalette.void : MonoColor.islandTextPrimary)
                    .padding(.horizontal, MonoSpacing.md)
                    .frame(height: 32)
                    .background(isOn ? MonoHue.creative.accent : .clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
            MonoSeparator(.vertical).frame(height: 18).padding(.horizontal, MonoSpacing.xs)
            hint(["↩"], "Capture")
            if model.target == .area { hint([Bundle.main.localizedString(forKey: "Space", value: nil, table: nil)], "Move") }
            hint(["esc"], "Cancel")
        }
        .fixedSize()
        .padding(MonoSpacing.tight)
        .padding(.trailing, MonoSpacing.sm)
        .modifier(CaptureOverlayChrome())
    }

    private func hint(_ keys: [String], _ label: LocalizedStringKey) -> some View {
        HStack(spacing: MonoSpacing.xs) {
            ShortcutBadge(keys)
            Text(label).monoText(.caption, .secondary)
        }
        .padding(.trailing, MonoSpacing.xs)
    }
}

/// Black, over anything: it floats on the user's own screen.
private struct CaptureOverlayChrome: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(MonoColor.islandBackground, in: Capsule())
            .overlay(Capsule().strokeBorder(MonoColor.islandSeparator, lineWidth: 1))
            .foregroundStyle(MonoColor.islandTextPrimary)
            .monoSurfaceContext(.island)
            .environment(\.colorScheme, .dark)
    }
}

/// One window per display, created when a selection starts and released when
/// it ends.
@MainActor
final class CaptureOverlayController: CaptureSelecting {
    var onDisplayChange: (@MainActor () -> Void)?

    private let motion: @MainActor () -> MonoMotionPreference
    private let transparency: @MainActor () -> MonoTransparencyPreference
    private var windows: [CaptureOverlayWindow] = []
    private let release = CaptureShutter()
    private var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []

    init(
        motion: @escaping @MainActor () -> MonoMotionPreference,
        transparency: @escaping @MainActor () -> MonoTransparencyPreference
    ) {
        self.motion = motion
        self.transparency = transparency
    }

    func show(_ model: CaptureSelectionModel) {
        hide()
        let pointer = NSEvent.mouseLocation
        model.onChoiceSupplied = { [weak self] in self?.refresh() }
        for display in model.displays {
            let window = CaptureOverlayWindow(frame: display.frame)
            let view = CaptureOverlayView(model: model, screenFrame: display.frame) { [motion, transparency] content in
                AnyView(content.monoEnvironment(motion: motion(), transparency: transparency()))
            }
            view.onEvent = { [weak self] in self?.refresh() }
            window.contentView = view
            window.setFrame(display.frame, display: true)
            window.orderFrontRegardless()
            window.makeFirstResponder(view)
            windows.append(window)
        }
        // The keyboard goes to the display with the pointer, without making
        // MONO the active application.
        (windows.first { $0.frame.contains(pointer) } ?? windows.first)?.makeKey()
        MonoAnnouncement.post(key: "Choose what to capture", priority: .high)

        observe(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification)
        // Another application came forward: the keys no longer arrive here.
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didActivateApplicationNotification)
    }

    func shutter(over rect: CGRect) { release.fire(over: rect, reduceMotion: motion().reducesMotion) }
    func cancelShutter() { release.cancel() }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            // Delivered on the main queue, as requested here.
            MainActor.assumeIsolated { self?.onDisplayChange?() }
        }
        observers.append((center, token))
    }

    private func refresh() {
        for window in windows { (window.contentView as? CaptureOverlayView)?.refresh() }
    }

    func hide() {
        for observer in observers { observer.center.removeObserver(observer.token) }
        observers = []
        for window in windows {
            window.orderOut(nil)
            window.contentView = nil
        }
        windows = []
    }
}

/// The selection as it covers a display, in a view: for off-screen renders.
public struct CaptureSelectionPreview: NSViewRepresentable {
    let model: CaptureSelectionModel
    let frame: CGRect

    public init(model: CaptureSelectionModel, frame: CGRect) {
        self.model = model
        self.frame = frame
    }

    public func makeNSView(context: Context) -> NSView {
        CaptureOverlayView(model: model, screenFrame: frame, pointer: { CGPoint(x: frame.midX, y: frame.midY) }) {
            AnyView($0.monoEnvironment())
        }
    }

    public func updateNSView(_ view: NSView, context: Context) {}
}

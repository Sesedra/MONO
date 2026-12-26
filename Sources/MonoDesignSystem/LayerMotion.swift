// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

// Movement that costs the Island nothing per frame. SwiftUI updates the whole
// tree of a window at each frame of an animation, and the Island is one large
// tree. Three tools keep a small movement small:
//
// - `MonoLeaf`: content in a tree of its own, so that what changes inside it
//   (a clock, a drag) updates that tree alone;
// - `MonoSpringView`: a view whose content swells and gives as one layer;
// - `MonoLoopingView`: layers that loop or count, only while they are seen.

// MARK: - A tree of its own

/// Hosts `content` in its own SwiftUI tree, with the environment around it.
/// It takes the space it is offered.
///
/// Worth its price (one more hosting view) for something that changes often
/// inside a large tree. Preferences and accessibility traits set outside do
/// not reach the content: set them on it.
public struct MonoLeaf<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) { self.content = content() }

    public var body: some View {
        // The exact size: a hosted view is cut to whole pixels, and a row laid
        // out in the cut width would stand half a point beside its place.
        GeometryReader { proxy in LeafRepresentable(content: content, size: proxy.size) }
    }
}

private struct LeafRepresentable<Content: View>: NSViewRepresentable {
    let content: Content
    let size: CGSize

    func makeNSView(context: Context) -> MonoLeafHost<MonoLeafRoot<Content>> { MonoLeafHost(rootView: root(context)) }

    func updateNSView(_ view: MonoLeafHost<MonoLeafRoot<Content>>, context: Context) { view.rootView = root(context) }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MonoLeafHost<MonoLeafRoot<Content>>, context: Context) -> CGSize? {
        size
    }

    private func root(_ context: Context) -> MonoLeafRoot<Content> {
        MonoLeafRoot(content: content, environment: context.environment, size: size)
    }
}

struct MonoLeafRoot<Content: View>: View {
    let content: Content
    let environment: EnvironmentValues
    /// The exact place, before it is cut to whole pixels.
    let size: CGSize
    var scale: CGFloat = 1

    var body: some View {
        content
            .frame(width: size.width, height: size.height)
            .scaleEffect(scale)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.self, environment)
    }
}

final class MonoLeafHost<Root: View>: NSHostingView<Root> {
    required init(rootView: Root) {
        super.init(rootView: rootView)
        // It is told its size and sets no constraint: Auto Layout solved a
        // system of its own at each question.
        sizingOptions = []
        // A part of a panel has no business with the display's safe areas, and
        // AppKit keeps a record of each question about them, for good.
        safeAreaRegions = []
        clipsToBounds = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var safeAreaInsets: NSEdgeInsets { NSEdgeInsetsZero }
    override var safeAreaRect: NSRect { bounds }

    /// Like the Island's own host: a click counts although the panel is not key.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // The pointer's news is for this tree. A hosting view also passes it to
    // what is around it, and the Island would take the pointer leaving a
    // button for the pointer leaving the Island, and close.
    override func mouseEntered(with event: NSEvent) { keepingToItself { super.mouseEntered(with: event) } }
    override func mouseExited(with event: NSEvent) { keepingToItself { super.mouseExited(with: event) } }
    override func mouseMoved(with event: NSEvent) { keepingToItself { super.mouseMoved(with: event) } }

    private func keepingToItself(_ handle: () -> Void) {
        let next = nextResponder
        nextResponder = nil
        handle()
        nextResponder = next
    }
}

// MARK: - Swelling and giving

/// The movement of a spring that can be sent elsewhere on its way: where it is
/// and how fast it goes, at any time, without asking the render server.
struct MonoSpringTrack: Equatable {
    let spring: MonoSpring
    private(set) var origin: Double
    private(set) var target: Double
    private(set) var push: Double = 0
    private(set) var start: TimeInterval = 0

    init(spring: MonoSpring, at value: Double) {
        self.spring = spring
        origin = value
        target = value
    }

    /// Value and speed (per second) at `time`.
    func state(at time: TimeInterval) -> (value: Double, speed: Double) {
        let t = max(0, time - start)
        let omega = 2 * Double.pi / spring.response
        let zeta = min(spring.dampingFraction, 1)
        let gap = origin - target
        if zeta >= 1 {
            let slope = push + omega * gap
            let decay = exp(-omega * t)
            return (target + (gap + slope * t) * decay, (slope - omega * (gap + slope * t)) * decay)
        }
        let damped = omega * (1 - zeta * zeta).squareRoot()
        let side = (push + zeta * omega * gap) / damped
        let decay = exp(-zeta * omega * t)
        let wave = gap * cos(damped * t) + side * sin(damped * t)
        let turn = damped * (side * cos(damped * t) - gap * sin(damped * t))
        return (target + wave * decay, (turn - zeta * omega * wave) * decay)
    }

    /// Leaves for `target` from where it is, at the speed it has.
    mutating func retarget(to target: Double, at time: TimeInterval) {
        let now = state(at: time)
        origin = now.value
        push = now.speed
        self.target = target
        start = time
    }

    mutating func settle(at target: Double) {
        self = MonoSpringTrack(spring: spring, at: target)
    }
}

/// A view whose content swells under the pointer as one layer. The spring is
/// a Core Animation one with the token's own parameters; nothing in the app
/// runs while it moves.
open class MonoSpringView: NSView {
    /// How large under the pointer. 1: it does not swell.
    public var hoverScale: CGFloat = 1
    public var reduceMotion = false { didSet { if reduceMotion != oldValue { settle() } } }
    /// Held hovered by the environment (galleries, tests).
    public var isHeldHovered = false { didSet { if isHeldHovered != oldValue { move() } } }
    private var isUnderPointer = false
    private(set) var swell = MonoSpringTrack(spring: MonoMotion.activity.parameters, at: 1)

    static let key = "mono.swell"

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        clipsToBounds = false
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self
        ))
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// The scale it has or is heading to.
    public var restingScale: CGFloat { (isUnderPointer || isHeldHovered) && !reduceMotion ? hoverScale : 1 }

    // Not passed on (no `super`): up the chain, the Island would take the
    // pointer leaving this control for the pointer leaving the Island.
    open override func mouseEntered(with event: NSEvent) {
        isUnderPointer = true
        move()
    }

    open override func mouseExited(with event: NSEvent) {
        isUnderPointer = false
        move()
    }

    open override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // No exit is announced to a view that is taken away.
        if window == nil { isUnderPointer = false }
        settle()
    }

    /// Draws the content at `scale` itself, when it can. What it returns is
    /// the scale it is now drawn at; the layer makes up the rest. Text and
    /// glyphs are then sharp once the spring has settled.
    open func drawContent(at scale: CGFloat) -> CGFloat { 1 }

    private func settle() {
        swell.settle(at: restingScale)
        apply(drawn: drawContent(at: restingScale))
        layer?.removeAnimation(forKey: Self.key)
    }

    private func move() {
        let target = Double(restingScale)
        guard target != swell.target else { return }
        guard window != nil, !reduceMotion else { return settle() }
        let now = CACurrentMediaTime()
        swell.retarget(to: target, at: now)
        let drawn = drawContent(at: restingScale)
        apply(drawn: drawn)
        let motion = MonoLayerMotion(.activity, reduceMotion: false)
        let animation = motion.animation(
            keyPath: "sublayerTransform",
            from: NSValue(caTransform3D: transform(swell.origin / drawn)),
            to: NSValue(caTransform3D: transform(target / drawn))
        )
        let distance = target - swell.origin
        if let spring = animation as? CASpringAnimation, abs(distance) > 0.0001 {
            spring.initialVelocity = swell.push / distance
        }
        layer?.add(animation, forKey: Self.key)
    }

    private func apply(drawn: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.sublayerTransform = transform(swell.target / drawn)
        CATransaction.commit()
    }

    /// Around the middle, whatever the anchor AppKit gives the layer.
    private func transform(_ scale: Double) -> CATransform3D {
        guard let layer, scale != 1 else { return CATransform3DIdentity }
        let x = bounds.width * (0.5 - layer.anchorPoint.x), y = bounds.height * (0.5 - layer.anchorPoint.y)
        return CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), scale, scale, 1), -x, -y, 0)
    }

    open override func layout() {
        super.layout()
        // The middle moves with the size.
        apply(drawn: drawContent(at: restingScale))
    }
}

/// SwiftUI content that swells: `monoSpringy`.
struct MonoSpringBox<Content: View>: NSViewRepresentable {
    let hover: CGFloat
    let size: CGSize
    let content: Content

    func makeNSView(context: Context) -> MonoSpringBoxView<Content> { MonoSpringBoxView(root: root(context)) }

    func updateNSView(_ view: MonoSpringBoxView<Content>, context: Context) {
        view.show(root(context))
        view.hoverScale = hover
        view.reduceMotion = context.environment.monoReduceMotion
        view.isHeldHovered = context.environment.monoInteractionOverride.contains(.hovered)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MonoSpringBoxView<Content>, context: Context) -> CGSize? {
        size
    }

    private func root(_ context: Context) -> MonoLeafRoot<Content> {
        MonoLeafRoot(content: content, environment: context.environment, size: size)
    }
}

final class MonoSpringBoxView<Content: View>: MonoSpringView {
    let host: MonoLeafHost<MonoLeafRoot<Content>>
    private var root: MonoLeafRoot<Content>
    private var drawnScale: CGFloat = 1

    init(root: MonoLeafRoot<Content>) {
        self.root = root
        host = MonoLeafHost(rootView: root)
        super.init(frame: .zero)
        host.autoresizingMask = [.width, .height]
        addSubview(host)
    }

    func show(_ root: MonoLeafRoot<Content>) {
        self.root = root
        self.root.scale = drawnScale
        host.rootView = self.root
    }

    override func drawContent(at scale: CGFloat) -> CGFloat {
        guard scale != drawnScale else { return scale }
        drawnScale = scale
        root.scale = scale
        host.rootView = root
        // In the same transaction as the layer's own change: otherwise one
        // frame would show the content at the wrong size.
        host.layoutSubtreeIfNeeded()
        return scale
    }
}

public extension NSView {
    /// `length` on the nearest whole pixel, where SwiftUI puts the edges of
    /// what it draws at rest.
    func monoSnapped(_ length: CGFloat) -> CGFloat {
        let scale = window?.backingScaleFactor ?? 2
        return (length * scale).rounded() / scale
    }

    func monoSnapped(_ rect: CGRect) -> CGRect {
        let x = monoSnapped(rect.minX), y = monoSnapped(rect.minY)
        return CGRect(x: x, y: y, width: monoSnapped(rect.maxX) - x, height: monoSnapped(rect.maxY) - y)
    }
}

// MARK: - Only while seen

private struct MonoIsLiveKey: EnvironmentKey {
    static let defaultValue = true
}

public extension EnvironmentValues {
    /// False where a drawing is on a page that is not shown, or on its way
    /// out: what loops there stops, and goes on from the same place later.
    var monoIsLive: Bool {
        get { self[MonoIsLiveKey.self] }
        set { self[MonoIsLiveKey.self] = newValue }
    }
}

/// A view with layers that loop or count. It knows whether anybody can see
/// them (in a window, the window not hidden nor covered) and when the time of
/// day jumped under them (wake, clock set by hand).
open class MonoLoopingView: NSView {
    /// Set from `monoIsLive` by who hosts the view.
    public var isLive = true { didSet { if isLive != oldValue { visibilityDidChange() } } }
    /// Whether a window can be seen. Replaced in tests, which show none.
    var seesWindow: (NSWindow) -> Bool = { $0.occlusionState.contains(.visible) }

    /// Whether movement may run at all.
    public final var isSeen: Bool { isLive && (window.map(seesWindow) ?? false) }

    /// Start or stop what moves, according to `isSeen`.
    open func visibilityDidChange() {}
    /// What was computed from the time of day is wrong: compute it again.
    open func clockDidJump() {}

    open override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default, workspace = NSWorkspace.shared.notificationCenter
        // By name: AppKit may observe through this view too.
        center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        center.removeObserver(self, name: .NSSystemClockDidChange, object: nil)
        workspace.removeObserver(self, name: NSWorkspace.didWakeNotification, object: nil)
        if let window {
            center.addObserver(self, selector: #selector(windowChanged), name: NSWindow.didChangeOcclusionStateNotification, object: window)
            center.addObserver(self, selector: #selector(clockChanged), name: .NSSystemClockDidChange, object: nil)
            workspace.addObserver(self, selector: #selector(clockChanged), name: NSWorkspace.didWakeNotification, object: nil)
        }
        visibilityDidChange()
    }

    @objc private func windowChanged() { visibilityDidChange() }

    // The system clock's notification may come on another thread.
    @objc private nonisolated func clockChanged() {
        Task { @MainActor [weak self] in self?.clockDidJump() }
    }
}

/// Tells SwiftUI whether its window can be seen, for what has to tick in
/// SwiftUI itself (a clock in words). `false` until it is known.
public struct MonoSeenReader: NSViewRepresentable {
    @Binding private var isSeen: Bool

    public init(_ isSeen: Binding<Bool>) { _isSeen = isSeen }

    public func makeNSView(context: Context) -> MonoSeenView { MonoSeenView() }

    public func updateNSView(_ view: MonoSeenView, context: Context) {
        view.onChange = { isSeen = $0 }
        view.isLive = context.environment.monoIsLive
    }
}

public final class MonoSeenView: MonoLoopingView {
    var onChange: ((Bool) -> Void)?
    private var told = false

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public override func visibilityDidChange() {
        guard isSeen != told else { return }
        told = isSeen
        // Not during the update of the views that called.
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.onChange?(self.told)
        }
    }
}

/// One endless animation of a layer that can stop where it is and go on from
/// there. While stopped the layer holds no animation, only the picture it had.
@MainActor
final class MonoLoop {
    let layer: CALayer
    let key: String
    private let now: () -> TimeInterval
    private var played: TimeInterval = 0
    private var startedAt: TimeInterval?

    init(_ layer: CALayer, key: String, now: @escaping () -> TimeInterval = CACurrentMediaTime) {
        self.layer = layer
        self.key = key
        self.now = now
    }

    var isRunning: Bool { startedAt != nil }
    /// Seconds played so far, stops left out.
    var position: TimeInterval { played + (startedAt.map { now() - $0 } ?? 0) }

    /// - Parameter animation: from the beginning of the loop.
    func run(_ animation: CAPropertyAnimation) {
        guard !isRunning, animation.duration > 0 else { return }
        animation.repeatCount = .infinity
        animation.timeOffset = played.truncatingRemainder(dividingBy: animation.duration)
        layer.add(animation, forKey: key)
        startedAt = now()
    }

    func stop() {
        guard isRunning else { return }
        played = position
        startedAt = nil
        if let path = (layer.animation(forKey: key) as? CAPropertyAnimation)?.keyPath, let shown = layer.presentation() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.setValue(shown.value(forKeyPath: path), forKeyPath: path)
            CATransaction.commit()
        }
        layer.removeAnimation(forKey: key)
    }

    /// Forgets where it was: the drawing is another one.
    func rewind() {
        layer.removeAnimation(forKey: key)
        startedAt = nil
        played = 0
    }
}

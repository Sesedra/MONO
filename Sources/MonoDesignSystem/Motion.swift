// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// The user's in-app motion preference. `system` follows the macOS
/// Accessibility setting; `reduced` forces reduced motion inside MONO only.
public enum MonoMotionPreference: String, CaseIterable, Sendable {
    case system
    case reduced
}

public enum MonoTransparencyPreference: String, CaseIterable, Sendable {
    case system
    case reduced
}

/// The parameters of a spring: how long it takes and how much it overshoots.
public struct MonoSpring: Equatable, Sendable {
    /// Perceptual duration in seconds: the time in which most of the change
    /// happens. A spring keeps settling a little longer (see `settlingTime`).
    public let response: Double
    /// 1 is critically damped (no overshoot). MONO never goes below 0.74.
    public let dampingFraction: Double

    public init(response: Double, dampingFraction: Double) {
        self.response = response
        self.dampingFraction = dampingFraction
    }

    public var animation: Animation {
        .spring(response: response, dampingFraction: dampingFraction)
    }
}

/// Shared motion vocabulary. Every animation in MONO is one of these, chosen
/// by intent. See docs/motion.md for the reasoning behind each value.
///
/// All are springs: they are interruptible and keep their velocity when
/// retargeted, so reversing a gesture mid-flight never snaps. With reduced
/// motion they resolve to a short ease, and the shared transitions and
/// modifiers stop moving and scaling (see `monoReduceMotion`).
public enum MonoMotion: Sendable, CaseIterable {
    // Feedback: the control answers the hand.

    /// Press and release. About 100 ms: felt, not watched.
    case feedback
    /// Pointer entering or leaving. About 150 ms.
    case hover
    /// A selection moving, a chip or a toggle changing. About 200 ms.
    case selection
    /// General control feedback (iteration 01). Between `hover` and `selection`.
    case snappy
    /// A value following the pointer during a drag (scrubbing).
    case scrub

    // Transitions: one thing becomes another.

    /// Content swaps inside a surface that is already on screen.
    case content
    /// The main transition between two views or two states of a surface.
    case transition
    /// Panels and the Island opening and closing.
    case panel
    /// Something leaving. Shorter than its arrival and without overshoot.
    case dismiss
    /// Siblings making room: reorder, insert, resize.
    case layout

    // Events: something happened that deserves a glance.

    /// A live activity arriving (slightly more life, still short).
    case activity
    /// The largest gesture MONO makes: an event announcing itself.
    case event

    // Values.

    /// A gauge or a meter moving to a new value. No overshoot: a reading
    /// must never pass the value it reports.
    case gauge
    /// One step of the "now playing" indicator. Used only while it is on
    /// screen and playing.
    case ambient

    public var parameters: MonoSpring {
        switch self {
        case .feedback: MonoSpring(response: 0.10, dampingFraction: 1.00)
        case .hover: MonoSpring(response: 0.15, dampingFraction: 1.00)
        case .selection: MonoSpring(response: 0.20, dampingFraction: 0.92)
        case .snappy: MonoSpring(response: 0.22, dampingFraction: 0.90)
        case .scrub: MonoSpring(response: 0.12, dampingFraction: 1.00)
        case .content: MonoSpring(response: 0.28, dampingFraction: 0.95)
        case .transition: MonoSpring(response: 0.32, dampingFraction: 0.86)
        case .panel: MonoSpring(response: 0.34, dampingFraction: 0.82)
        case .dismiss: MonoSpring(response: 0.24, dampingFraction: 1.00)
        case .layout: MonoSpring(response: 0.30, dampingFraction: 0.90)
        case .activity: MonoSpring(response: 0.40, dampingFraction: 0.74)
        case .event: MonoSpring(response: 0.55, dampingFraction: 0.78)
        case .gauge: MonoSpring(response: 0.50, dampingFraction: 1.00)
        case .ambient: MonoSpring(response: 0.30, dampingFraction: 1.00)
        }
    }

    public var spring: Animation { parameters.animation }

    /// Nominal settling time, for the rare case where code must wait for an
    /// animation without a completion callback.
    public var settlingTime: TimeInterval {
        switch self {
        case .feedback: 0.12
        case .hover: 0.18
        case .selection: 0.24
        case .snappy: 0.25
        case .scrub: 0.14
        case .content: 0.32
        case .transition: 0.42
        case .panel: 0.45
        case .dismiss: 0.26
        case .layout: 0.36
        case .activity: 0.55
        case .event: 0.75
        case .gauge: 0.55
        case .ambient: 0.32
        }
    }

    /// The ease used for control feedback when motion is reduced.
    public static let reducedAnimation = Animation.easeOut(duration: 0.12)

    /// Duration of the fade a token becomes when motion is reduced.
    public var reducedDuration: TimeInterval {
        switch self {
        case .feedback, .hover, .scrub: 0.08
        case .selection, .snappy, .content, .dismiss, .layout, .gauge, .ambient: 0.12
        case .transition, .panel, .activity, .event: 0.18
        }
    }

    public func animation(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: reducedDuration) : spring
    }
}

/// Durations that are not animations: how long something waits or stays.
public enum MonoTiming {
    /// How long the pointer must rest before a hover opens something. Short
    /// enough to feel immediate, long enough to ignore a pointer passing by.
    public static let hoverIntent: TimeInterval = 0.12
    /// How long a transient confirmation ("Copied") stays before it leaves.
    public static let confirmation: TimeInterval = 1.4
}

/// Runs `body` in a transaction animated with a motion token.
@MainActor
public func withMonoAnimation<Result>(
    _ motion: MonoMotion, reduceMotion: Bool, _ body: () throws -> Result
) rethrows -> Result {
    try withAnimation(motion.animation(reduceMotion: reduceMotion), body)
}

private struct MonoReduceMotionKey: EnvironmentKey {
    static let defaultValue = false
}

private struct MonoReduceTransparencyKey: EnvironmentKey {
    static let defaultValue = false
}

public extension EnvironmentValues {
    /// True when the system setting or MONO's own preference asks for less motion.
    var monoReduceMotion: Bool {
        get { self[MonoReduceMotionKey.self] }
        set { self[MonoReduceMotionKey.self] = newValue }
    }

    /// True when materials must be replaced by opaque surfaces.
    var monoReduceTransparency: Bool {
        get { self[MonoReduceTransparencyKey.self] }
        set { self[MonoReduceTransparencyKey.self] = newValue }
    }
}

private struct MonoEnvironmentModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    let motion: MonoMotionPreference
    let transparency: MonoTransparencyPreference

    func body(content: Content) -> some View {
        content
            .environment(\.monoReduceMotion, systemReduceMotion || motion == .reduced)
            .environment(\.monoReduceTransparency, systemReduceTransparency || transparency == .reduced)
            // Resolved here rather than through a dynamic NSColor so controls
            // get the right tint in every rendering path.
            .tint(colorScheme == .dark ? MonoPalette.silver : MonoPalette.graphite)
    }
}

public extension View {
    /// Install once at the root of every MONO window. Merges the system
    /// accessibility settings with the user's in-app preferences and applies
    /// the monochrome tint.
    func monoEnvironment(
        motion: MonoMotionPreference = .system,
        transparency: MonoTransparencyPreference = .system
    ) -> some View {
        modifier(MonoEnvironmentModifier(motion: motion, transparency: transparency))
    }
}

private struct MonoAnimationModifier<Value: Equatable>: ViewModifier {
    @Environment(\.monoReduceMotion) private var reduceMotion
    let motion: MonoMotion
    let value: Value

    func body(content: Content) -> some View {
        content.animation(motion.animation(reduceMotion: reduceMotion), value: value)
    }
}

public extension View {
    /// Animates changes of `value` with a shared motion token, honouring reduced motion.
    func monoAnimation<Value: Equatable>(_ motion: MonoMotion, value: Value) -> some View {
        modifier(MonoAnimationModifier(motion: motion, value: value))
    }
}

// MARK: - Shared transitions

// Four transitions cover every insertion and removal in MONO. They read
// `monoReduceMotion` themselves: with reduced motion each one is a plain
// fade, with no movement and no scale. Pair them with a motion token:
//
//     if isOpen { Detail().transition(.monoReveal(from: .top)) }
//     ...
//     .monoAnimation(.transition, value: isOpen)

private struct MonoTransitionEffect: ViewModifier {
    @Environment(\.monoReduceMotion) private var reduceMotion
    let isIdentity: Bool
    var scale: CGFloat = 1
    var anchor: UnitPoint = .center
    var offset: CGSize = .zero

    func body(content: Content) -> some View {
        let moves = !reduceMotion && !isIdentity
        content
            .scaleEffect(moves ? scale : 1, anchor: anchor)
            .offset(moves ? offset : .zero)
            .opacity(isIdentity ? 1 : 0)
    }
}

private extension Edge {
    /// The offset of a view displaced by `distance` towards this edge.
    func offset(_ distance: CGFloat) -> CGSize {
        switch self {
        case .top: CGSize(width: 0, height: -distance)
        case .bottom: CGSize(width: 0, height: distance)
        case .leading: CGSize(width: -distance, height: 0)
        case .trailing: CGSize(width: distance, height: 0)
        }
    }

    var opposite: Edge {
        switch self {
        case .top: .bottom
        case .bottom: .top
        case .leading: .trailing
        case .trailing: .leading
        }
    }
}

/// One piece of content replaces another in the same place: both fade.
/// Nothing scales: content is nearly always text, and text that changes size
/// is rasterised again at every size it passes through.
public struct MonoContentSwapTransition: Transition {
    public init() {}

    public func body(content: Content, phase: TransitionPhase) -> some View {
        content.modifier(MonoTransitionEffect(isIdentity: phase.isIdentity))
    }
}

/// Something appears from under an edge: a detail under its header, a banner
/// under a toolbar. It travels a few points, not its own height.
public struct MonoRevealTransition: Transition {
    let edge: Edge
    let distance: CGFloat

    public init(from edge: Edge = .top, distance: CGFloat = 8) {
        self.edge = edge
        self.distance = distance
    }

    public func body(content: Content, phase: TransitionPhase) -> some View {
        content.modifier(MonoTransitionEffect(isIdentity: phase.isIdentity, offset: edge.offset(distance)))
    }
}

/// Something grows out of a point: a dot, a knob, the background of a badge.
/// For plain shapes only. Never apply it to a subtree that contains text or
/// symbols: put those in a sibling that fades (`monoContentSwap`,
/// `monoReveal`).
public struct MonoScaleFadeTransition: Transition {
    let anchor: UnitPoint
    let scale: CGFloat

    public init(anchor: UnitPoint = .center, scale: CGFloat = 0.88) {
        self.anchor = anchor
        self.scale = scale
    }

    public func body(content: Content, phase: TransitionPhase) -> some View {
        content.modifier(MonoTransitionEffect(isIdentity: phase.isIdentity, scale: scale, anchor: anchor))
    }
}

/// Moving through a sequence: the newcomer enters from `edge`, the previous
/// view leaves towards the opposite edge. Reverse `edge` to go back.
public struct MonoSlideTransition: Transition {
    let edge: Edge
    let distance: CGFloat

    public init(from edge: Edge = .trailing, distance: CGFloat = 16) {
        self.edge = edge
        self.distance = distance
    }

    public func body(content: Content, phase: TransitionPhase) -> some View {
        let towards = phase == .didDisappear ? edge.opposite : edge
        content.modifier(MonoTransitionEffect(isIdentity: phase.isIdentity, offset: towards.offset(distance)))
    }
}

public extension Transition where Self == MonoContentSwapTransition {
    /// Content replaced in place. Fade only with reduced motion.
    static var monoContentSwap: MonoContentSwapTransition { MonoContentSwapTransition() }
}

public extension Transition where Self == MonoRevealTransition {
    /// Appears from under an edge. Fade only with reduced motion.
    static func monoReveal(from edge: Edge = .top, distance: CGFloat = 8) -> MonoRevealTransition {
        MonoRevealTransition(from: edge, distance: distance)
    }
}

public extension Transition where Self == MonoScaleFadeTransition {
    /// Grows out of a point. For plain shapes, never for text. Fade only with
    /// reduced motion.
    static func monoScaleFade(anchor: UnitPoint = .center, scale: CGFloat = 0.88) -> MonoScaleFadeTransition {
        MonoScaleFadeTransition(anchor: anchor, scale: scale)
    }
}

public extension Transition where Self == MonoSlideTransition {
    /// One step of a sequence. Fade only with reduced motion.
    static func monoSlide(from edge: Edge = .trailing, distance: CGFloat = 16) -> MonoSlideTransition {
        MonoSlideTransition(from: edge, distance: distance)
    }
}

// MARK: - Stagger

/// Children of a small group arriving one after the other.
public enum MonoStagger {
    /// Delay between two consecutive children.
    public static let step: TimeInterval = 0.035
    /// Children past this index arrive together with it, so a long list never
    /// takes longer than a short one (6 × 35 ms = 210 ms at most).
    public static let maximumSteps = 6

    public static func delay(index: Int) -> TimeInterval {
        Double(min(max(index, 0), maximumSteps)) * step
    }
}

private struct MonoStaggerModifier: ViewModifier {
    @Environment(\.monoReduceMotion) private var reduceMotion
    let index: Int
    let isVisible: Bool
    let edge: Edge
    let distance: CGFloat

    func body(content: Content) -> some View {
        let animation = MonoMotion.transition.animation(reduceMotion: reduceMotion)
        content
            .opacity(isVisible ? 1 : 0)
            .offset(isVisible || reduceMotion ? .zero : edge.offset(distance))
            // With reduced motion the group fades in as one: no cascade.
            .animation(reduceMotion ? animation : animation.delay(MonoStagger.delay(index: index)), value: isVisible)
    }
}

private struct MonoStaggerOnAppearModifier: ViewModifier {
    @ViewState private var isVisible = false
    let index: Int
    let edge: Edge
    let distance: CGFloat

    func body(content: Content) -> some View {
        content
            .modifier(MonoStaggerModifier(index: index, isVisible: isVisible, edge: edge, distance: distance))
            .onAppear { isVisible = true }
    }
}

public extension View {
    /// Shows or hides this child of a small group with a delay that grows
    /// with its index. Apply to each child with its position:
    ///
    ///     ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
    ///         Row(item).monoStagger(index: index, isVisible: isOpen)
    ///     }
    ///
    /// With reduced motion the children fade together and do not move.
    func monoStagger(index: Int, isVisible: Bool, from edge: Edge = .bottom, distance: CGFloat = 6) -> some View {
        modifier(MonoStaggerModifier(index: index, isVisible: isVisible, edge: edge, distance: distance))
    }

    /// The same cascade, played once when the view appears.
    func monoStaggerOnAppear(index: Int, from edge: Edge = .bottom, distance: CGFloat = 6) -> some View {
        modifier(MonoStaggerOnAppearModifier(index: index, edge: edge, distance: distance))
    }
}

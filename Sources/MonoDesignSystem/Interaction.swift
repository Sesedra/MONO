// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

// Interaction states. Every interactive component in MONO has the same six:
// rest, hover, pressed, selected, focused, disabled. They are resolved here,
// once, so a button, a tile and a row answer the hand in the same way, in a
// window and on the Island.
//
// For a custom view, wrap it in a Button and give it the shared feel:
//
//     Button(action: open) { MyLabel() }
//         .buttonStyle(.monoPressable(radius: MonoRadius.md))
//
// or compose the modifiers: `monoHoverHighlight`, `monoPressFeedback`,
// `monoSelection`, `monoFocusRing`.

/// What the user is doing to a control right now.
public struct MonoInteractionState: Equatable, Sendable {
    public var isHovered: Bool
    public var isPressed: Bool
    public var isSelected: Bool
    public var isFocused: Bool
    public var isEnabled: Bool

    public init(
        isHovered: Bool = false, isPressed: Bool = false, isSelected: Bool = false,
        isFocused: Bool = false, isEnabled: Bool = true
    ) {
        self.isHovered = isHovered
        self.isPressed = isPressed
        self.isSelected = isSelected
        self.isFocused = isFocused
        self.isEnabled = isEnabled
    }
}

/// What a control looks like at rest, which decides how it reacts.
public enum MonoFillRole: Sendable {
    /// Nothing at rest: rows, quiet buttons, icon buttons.
    case plain
    /// A quiet fill at rest: secondary buttons, chips, key caps.
    case subtle
    /// A surface at rest: tiles.
    case raised
    /// The inverted fill of the one primary action.
    case prominent
}

public extension MonoTheme {
    /// The background of a control in a given state.
    func fill(_ role: MonoFillRole, _ state: MonoInteractionState) -> Color {
        switch role {
        case .prominent:
            return prominentFill.opacity(state.isPressed ? 0.72 : (state.isHovered ? 0.86 : 1))
        case .raised:
            if state.isPressed { return surfaceRaisedPressed }
            if state.isSelected { return state.isHovered ? fillSelectedHover : fillSelected }
            return state.isHovered ? surfaceRaisedHover : surfaceRaised
        case .subtle:
            if state.isPressed { return fillPressed }
            if state.isSelected { return state.isHovered ? fillSelectedHover : fillSelected }
            return state.isHovered ? fillHover : fillSubtle
        case .plain:
            // Hover on nothing is the quietest fill, so that hovered,
            // pressed and selected stay three different greys.
            if state.isPressed { return fillPressed }
            if state.isSelected { return state.isHovered ? fillSelectedHover : fillSelected }
            return state.isHovered ? fillSubtle : .clear
        }
    }
}

/// How far a control gives under the pointer. Larger things move less.
public enum MonoPressScale {
    /// Icon buttons and transport controls.
    public static let icon: CGFloat = 0.92
    /// Buttons, chips, pills.
    public static let control: CGFloat = 0.97
    /// Rows and tiles.
    public static let surface: CGFloat = 0.985
}

/// Opacity of a disabled control.
public enum MonoOpacity {
    public static let disabled: Double = 0.4
    /// Pressed feedback when motion is reduced and nothing may scale.
    public static let pressedReduced: Double = 0.82
}

// MARK: - Forcing a state (galleries, documentation, tests)

/// States that cannot be produced off screen. Set through
/// `monoInteractionOverride(_:)` to draw a control as if the pointer or the
/// keyboard were on it. Never set it in the product.
public struct MonoInteractionOverride: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let hovered = MonoInteractionOverride(rawValue: 1 << 0)
    public static let pressed = MonoInteractionOverride(rawValue: 1 << 1)
    public static let focused = MonoInteractionOverride(rawValue: 1 << 2)
}

private struct MonoInteractionOverrideKey: EnvironmentKey {
    static let defaultValue: MonoInteractionOverride = []
}

public extension EnvironmentValues {
    var monoInteractionOverride: MonoInteractionOverride {
        get { self[MonoInteractionOverrideKey.self] }
        set { self[MonoInteractionOverrideKey.self] = newValue }
    }
}

public extension View {
    /// Draws the MONO controls below as hovered, pressed or focused. For
    /// galleries and tests only.
    func monoInteractionOverride(_ override: MonoInteractionOverride) -> some View {
        environment(\.monoInteractionOverride, override)
    }
}

/// Collects hover, the environment and any override into one state and hands
/// it to `content`. The building block of every interactive component.
struct MonoInteractionReader<Content: View>: View {
    var isPressed = false
    var isSelected = false
    var isFocused = false
    @ViewBuilder let content: (MonoInteractionState) -> Content

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.monoInteractionOverride) private var override
    @ViewState private var isHovered = false

    var body: some View {
        content(MonoInteractionState(
            isHovered: isEnabled && (isHovered || override.contains(.hovered)),
            isPressed: isEnabled && (isPressed || override.contains(.pressed)),
            isSelected: isSelected,
            isFocused: isEnabled && (isFocused || override.contains(.focused)),
            isEnabled: isEnabled
        ))
        .onHover { isHovered = $0 }
    }
}

// MARK: - Modifiers

private struct MonoFocusRingModifier<S: InsettableShape>: ViewModifier {
    @Environment(\.monoTheme) private var theme
    let isFocused: Bool
    let shape: S

    func body(content: Content) -> some View {
        let isOn = isFocused
        content.overlay(
            // Drawn outside the control, like the system ring: the control
            // keeps its size and its neighbours do not move.
            shape
                .inset(by: -MonoStroke.focusRing)
                .strokeBorder(theme.focusRing, lineWidth: MonoStroke.focusRing)
                .opacity(isOn ? 1 : 0)
                .allowsHitTesting(false)
        )
        .monoAnimation(.hover, value: isOn)
    }
}

private struct MonoPressFeedbackModifier: ViewModifier {
    @Environment(\.monoReduceMotion) private var reduceMotion
    let isPressed: Bool
    let scale: CGFloat

    func body(content: Content) -> some View {
        content
            .scaleEffect(isPressed && !reduceMotion ? scale : 1)
            .opacity(isPressed && reduceMotion ? MonoOpacity.pressedReduced : 1)
            .monoAnimation(.feedback, value: isPressed)
    }
}

private struct MonoHoverHighlightModifier<S: InsettableShape>: ViewModifier {
    @Environment(\.monoTheme) private var theme
    let shape: S
    let role: MonoFillRole
    let isSelected: Bool

    func body(content: Content) -> some View {
        MonoInteractionReader(isSelected: isSelected) { state in
            content
                .background(theme.fill(role, state), in: shape)
                .contentShape(shape)
                .monoAnimation(.hover, value: state.isHovered)
        }
    }
}

private struct MonoSelectionModifier<S: InsettableShape>: ViewModifier {
    @Environment(\.monoTheme) private var theme
    let isSelected: Bool
    let shape: S
    let isOutlined: Bool

    func body(content: Content) -> some View {
        content
            .background(isSelected ? theme.fillSelected : .clear, in: shape)
            .overlay(
                shape
                    .strokeBorder(theme.selectionStroke, lineWidth: MonoStroke.selection)
                    .opacity(isSelected && isOutlined ? 1 : 0)
                    .allowsHitTesting(false)
            )
            .monoAnimation(.selection, value: isSelected)
    }
}

public extension View {
    /// The keyboard focus ring: the system's colour and width, drawn outside
    /// `shape`. Use it on views you make focusable yourself, together with
    /// `.focusable()` and `.focusEffectDisabled()`. Buttons with a MONO style
    /// get the system's own ring.
    func monoFocusRing(_ isFocused: Bool, in shape: some InsettableShape) -> some View {
        modifier(MonoFocusRingModifier(isFocused: isFocused, shape: shape))
    }

    func monoFocusRing(_ isFocused: Bool, radius: CGFloat = MonoRadius.sm) -> some View {
        monoFocusRing(isFocused, in: MonoRadius.shape(radius))
    }

    /// Press feedback for a plain shape: a restrained scale on a short
    /// spring. With reduced motion nothing scales; the view dims slightly
    /// instead. Do not apply it to text or symbols: MONO's own controls scale
    /// their fill and leave the label alone (`monoPressableFill`).
    func monoPressFeedback(_ isPressed: Bool, scale: CGFloat = MonoPressScale.control) -> some View {
        modifier(MonoPressFeedbackModifier(isPressed: isPressed, scale: scale))
    }

    /// Tracks the pointer and paints the hover fill of `role` behind the
    /// view. Disabled views do not react.
    func monoHoverHighlight(
        in shape: some InsettableShape,
        role: MonoFillRole = .plain,
        isSelected: Bool = false
    ) -> some View {
        modifier(MonoHoverHighlightModifier(shape: shape, role: role, isSelected: isSelected))
    }

    func monoHoverHighlight(
        radius: CGFloat = MonoRadius.sm, role: MonoFillRole = .plain, isSelected: Bool = false
    ) -> some View {
        monoHoverHighlight(in: MonoRadius.shape(radius), role: role, isSelected: isSelected)
    }

    /// Marks the view as selected: a fill, and an outline when `outlined`
    /// (surfaces that already have a fill, such as tiles). The outline makes
    /// selection readable without relying on a difference of grey.
    func monoSelection(_ isSelected: Bool, in shape: some InsettableShape, outlined: Bool = false) -> some View {
        modifier(MonoSelectionModifier(isSelected: isSelected, shape: shape, isOutlined: outlined))
    }

    /// Dims a control that cannot be used.
    func monoDisabledAppearance(_ isDisabled: Bool) -> some View {
        opacity(isDisabled ? MonoOpacity.disabled : 1)
    }
}

// MARK: - A button style for custom views

/// Gives any label the full set of MONO states: hover and pressed fills,
/// press scale, selection, focus, disabled.
public struct MonoPressableButtonStyle: ButtonStyle {
    let radius: CGFloat
    let role: MonoFillRole
    let isSelected: Bool
    let pressScale: CGFloat

    public init(
        radius: CGFloat = MonoRadius.md,
        role: MonoFillRole = .plain,
        isSelected: Bool = false,
        pressScale: CGFloat = MonoPressScale.control
    ) {
        self.radius = radius
        self.role = role
        self.isSelected = isSelected
        self.pressScale = pressScale
    }

    public func makeBody(configuration: Configuration) -> some View {
        MonoPressableBody(
            configuration: configuration, shape: MonoRadius.shape(radius),
            role: role, isSelected: isSelected, isOutlined: role == .raised, pressScale: pressScale
        )
    }
}

public extension ButtonStyle where Self == MonoPressableButtonStyle {
    static func monoPressable(
        radius: CGFloat = MonoRadius.md,
        role: MonoFillRole = .plain,
        isSelected: Bool = false,
        pressScale: CGFloat = MonoPressScale.control
    ) -> MonoPressableButtonStyle {
        MonoPressableButtonStyle(radius: radius, role: role, isSelected: isSelected, pressScale: pressScale)
    }
}

/// The shared body behind every MONO button style.
struct MonoPressableBody<S: InsettableShape>: View {
    let configuration: ButtonStyle.Configuration
    let shape: S
    let role: MonoFillRole
    var isSelected = false
    var isOutlined = false
    var pressScale: CGFloat = MonoPressScale.control
    @Environment(\.monoTheme) private var theme

    var body: some View {
        MonoInteractionReader(isPressed: configuration.isPressed, isSelected: isSelected) { state in
            configuration.label
                .monoPressableFill(theme.fill(role, state), state, in: shape, pressScale: pressScale) {
                    shape
                        .strokeBorder(theme.selectionStroke, lineWidth: MonoStroke.selection)
                        .opacity(isSelected && isOutlined ? 1 : 0)
                }
                .monoInteractiveChrome(state, in: shape)
        }
    }
}

/// The fill of an interactive control, and anything drawn on its edge. This
/// is the part that gives under a press: a plain shape, which scales for
/// free. The label above it never scales, because text that changes size is
/// rasterised again at every size it passes through.
private struct MonoPressableFill<S: InsettableShape, Edge: View>: View {
    let color: Color
    let shape: S
    let isPressed: Bool
    let scale: CGFloat
    let edge: Edge
    @Environment(\.monoReduceMotion) private var reduceMotion
    @Environment(\.monoSurfaceContext) private var surface

    var body: some View {
        fill
            .overlay(edge)
            .scaleEffect(isPressed && !reduceMotion ? scale : 1)
            .monoAnimation(.feedback, value: isPressed)
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private var fill: some View {
        if surface == .island {
            MonoLayerFill(color: color, shape: shape, duration: reduceMotion ? 0.08 : 0.15)
        } else {
            shape.fill(color)
        }
    }
}

/// A fill whose colour is faded by Core Animation.
///
/// On the Island only. A fade made by SwiftUI updates the whole tree of the
/// window at each of its frames, and the Island is one large tree: 46 ms of
/// processor time for each control the pointer enters or leaves, against 3 ms
/// for the change alone (0.9 s for one passage of the pointer; measured
/// 2026-12-24). The same fade in a layer costs the change alone.
private struct MonoLayerFill<S: Shape>: NSViewRepresentable {
    let color: Color
    let shape: S
    let duration: TimeInterval

    func makeNSView(context: Context) -> MonoLayerFillView { MonoLayerFillView() }

    func updateNSView(_ view: MonoLayerFillView, context: Context) {
        let shape = shape
        view.path = { shape.path(in: $0).cgPath }
        view.show(NSColor(color).cgColor, over: duration)
    }
}

final class MonoLayerFillView: NSView {
    let fill = CAShapeLayer()
    private var hasColor = false
    var path: ((CGRect) -> CGPath)? { didSet { needsLayout = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(fill)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    /// Clicks go to the control above it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.frame = bounds
        fill.path = path?(bounds)
        CATransaction.commit()
    }

    func show(_ color: CGColor, over duration: TimeInterval) {
        guard fill.fillColor != color || !hasColor else { return }
        CATransaction.begin()
        // The first colour is simply there.
        if hasColor { CATransaction.setAnimationDuration(duration) } else { CATransaction.setDisableActions(true) }
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        fill.fillColor = color
        CATransaction.commit()
        hasColor = true
    }
}

/// Colours a glyph (or words) and fades from one colour to the next.
///
/// On the Island the colour is a layer seen through the glyph: the glyph is
/// drawn once, by SwiftUI, and Core Animation fades what is behind it.
struct MonoGlyphTint: ViewModifier {
    @Environment(\.monoSurfaceContext) private var surface
    @Environment(\.monoReduceMotion) private var reduceMotion
    let color: Color

    @ViewBuilder
    func body(content: Content) -> some View {
        if surface == .island {
            content
                .hidden()
                .overlay {
                    MonoLayerFill(color: color, shape: Rectangle(), duration: reduceMotion ? 0.08 : 0.15)
                        .mask { content.foregroundStyle(.black) }
                }
        } else {
            content.foregroundStyle(color)
        }
    }
}

/// The fade of what else changes under the pointer, in a window. None on the
/// Island, where layers fade: see `MonoLayerFill` and `MonoGlyphTint`.
private struct MonoHoverFade: ViewModifier {
    @Environment(\.monoSurfaceContext) private var surface
    let isHovered: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if surface == .island { content } else { content.monoAnimation(.hover, value: isHovered) }
    }
}

private struct MonoPressDimModifier: ViewModifier {
    @Environment(\.monoReduceMotion) private var reduceMotion
    let isPressed: Bool

    func body(content: Content) -> some View {
        content
            .opacity(isPressed && reduceMotion ? MonoOpacity.pressedReduced : 1)
            .monoAnimation(.feedback, value: isPressed)
    }
}

extension View {
    /// Draws the control's fill behind the view. The fill (and `edge`, drawn
    /// over it) shrinks a little while pressed; the view itself, usually
    /// text or a symbol, keeps its size.
    func monoPressableFill(
        _ color: Color,
        _ state: MonoInteractionState,
        in shape: some InsettableShape,
        pressScale: CGFloat = MonoPressScale.control,
        @ViewBuilder edge: () -> some View = { EmptyView() }
    ) -> some View {
        background(MonoPressableFill(
            color: color, shape: shape, isPressed: state.isPressed, scale: pressScale, edge: edge()
        ))
    }

    /// What every MONO button adds around its label once the fill is drawn
    /// (`monoPressableFill`): hit and focus shapes, focus ring, the dimming
    /// that replaces the press scale with reduced motion, disabled dimming
    /// and the animations of each state.
    func monoInteractiveChrome(_ state: MonoInteractionState, in shape: some InsettableShape) -> some View {
        self
            .contentShape(shape)
            // The system draws the real keyboard focus ring of a button; this
            // makes it follow the control's shape.
            .contentShape(.focusEffect, shape)
            .monoFocusRing(state.isFocused, in: shape)
            .modifier(MonoPressDimModifier(isPressed: state.isPressed))
            .monoDisabledAppearance(!state.isEnabled)
            .modifier(MonoHoverFade(isHovered: state.isHovered))
            .monoAnimation(.selection, value: state.isSelected)
    }
}

// MARK: - Shapes

/// The three outlines of MONO controls behind one type, so a component can
/// choose its shape at run time and still inset, stroke and clip it.
public struct MonoShape: InsettableShape {
    enum Kind: Equatable, Sendable {
        case rounded(CGFloat)
        case capsule
        case circle
    }

    let kind: Kind
    var insetAmount: CGFloat = 0

    /// A rectangle with continuous corners.
    public static func rounded(_ radius: CGFloat) -> MonoShape { MonoShape(kind: .rounded(radius)) }
    public static let capsule = MonoShape(kind: .capsule)
    public static let circle = MonoShape(kind: .circle)

    public func path(in rect: CGRect) -> Path {
        let rect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        guard rect.width > 0, rect.height > 0 else { return Path() }
        switch kind {
        case .rounded(let radius):
            let limit = min(rect.width, rect.height) / 2
            return Path(
                roundedRect: rect,
                cornerRadius: min(max(radius - insetAmount, 0), limit),
                style: .continuous
            )
        case .capsule:
            // Circular ends: the continuous capsule leaves spurs when it
            // is stroked at small sizes.
            return Path(roundedRect: rect, cornerRadius: min(rect.width, rect.height) / 2, style: .circular)
        case .circle:
            let side = min(rect.width, rect.height)
            return Path(ellipseIn: CGRect(
                x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side
            ))
        }
    }

    public func inset(by amount: CGFloat) -> MonoShape {
        var shape = self
        shape.insetAmount += amount
        return shape
    }
}

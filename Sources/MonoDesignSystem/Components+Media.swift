// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

// Media: progress and scrubbing, artwork, transport controls and the "now
// playing" level indicator.

// MARK: - Progress bar

/// A progress bar that is either display-only or scrubbable.
///
/// Display-only: `MonoProgressBar(value: 0.4)`.
/// Scrubbable: `MonoProgressBar(value: $position) { isEditing in … }`. Drag
/// anywhere on the bar to seek; with keyboard focus the arrow keys move by
/// `step`. `onEditingChanged` brackets a drag, so playback can seek once at
/// the end rather than at every point on the way.
///
/// The bar never animates its own value when it is scrubbable: the owner
/// knows the cadence of its updates and animates them if it wants to.
public struct MonoProgressBar: View {
    private let value: Double
    private let binding: Binding<Double>?
    private let step: Double
    private let tone: MonoTone
    private let onEditingChanged: (Bool) -> Void

    @Environment(\.monoTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.monoInteractionOverride) private var override
    @Environment(\.monoReduceMotion) private var reduceMotion
    @ViewState private var isHovered = false
    @ViewState private var isDragging = false
    @FocusState private var isFocused: Bool

    /// A display-only bar. `value` is 0…1.
    public init(value: Double, tone: MonoTone = .neutral) {
        self.value = value
        binding = nil
        step = 0
        self.tone = tone
        onEditingChanged = { _ in }
    }

    /// A scrubbable bar. `value` is 0…1.
    public init(
        value: Binding<Double>,
        step: Double = 0.05,
        tone: MonoTone = .neutral,
        onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) {
        self.value = value.wrappedValue
        binding = value
        self.step = step
        self.tone = tone
        self.onEditingChanged = onEditingChanged
    }

    private var isScrubbable: Bool { binding != nil && isEnabled }

    public var body: some View {
        let fraction = value.isFinite ? min(max(value, 0), 1) : 0
        let isRinged = isScrubbable && (isFocused || override.contains(.focused))
        let isActive = isScrubbable
            && (isHovered || isDragging || isRinged || !override.isDisjoint(with: [.hovered, .pressed]))
        let thickness: CGFloat = isActive ? 6 : 4
        let knob: CGFloat = isDragging || override.contains(.pressed) ? 14 : 12
        let color = theme.color(tone)

        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(theme.surfaceSunken).frame(height: thickness)
                Capsule()
                    .fill(color)
                    .frame(width: fraction > 0 ? max(thickness, width * fraction) : 0, height: thickness)
                if binding != nil {
                    Circle()
                        .fill(color)
                        .frame(width: knob, height: knob)
                        .offset(x: (width - knob) * fraction)
                        .opacity(isActive ? 1 : 0)
                        // With Reduce Motion the knob fades in at its size (QA3-20).
                        .scaleEffect(isActive || reduceMotion ? 1 : 0.5)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(scrub(width: width), including: isScrubbable ? .all : .subviews)
        }
        .frame(height: binding == nil ? 4 : 16)
        .opacity(isEnabled ? 1 : MonoOpacity.disabled)
        .onHover { isHovered = $0 }
        .monoAnimation(.hover, value: isActive)
        .monoAnimation(.feedback, value: knob)
        // Like a native slider: reachable with Tab only when the user has
        // turned on keyboard navigation, and never the default focus of a
        // panel that opens.
        .focusable(isScrubbable, interactions: .activate)
        .focused($isFocused)
        .focusEffectDisabled()
        .monoFocusRing(isRinged, in: MonoShape.capsule.inset(by: -2))
        .onKeyPress(.leftArrow) { nudge(-step) }
        .onKeyPress(.rightArrow) { nudge(step) }
        .accessibilityElement(children: .ignore)
        .accessibilityValue(Text(fraction, format: .percent.precision(.fractionLength(0))))
        .modifier(MonoAdjustable(isAdjustable: binding != nil) { delta in _ = nudge(delta * step) })
    }

    private func scrub(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { gesture in
                guard let binding, width > 0 else { return }
                if !isDragging {
                    isDragging = true
                    onEditingChanged(true)
                }
                binding.wrappedValue = min(max(gesture.location.x / width, 0), 1)
            }
            .onEnded { _ in
                guard isDragging else { return }
                isDragging = false
                onEditingChanged(false)
            }
    }

    private func nudge(_ delta: Double) -> KeyPress.Result {
        guard let binding, isScrubbable else { return .ignored }
        onEditingChanged(true)
        binding.wrappedValue = min(max(binding.wrappedValue + delta, 0), 1)
        onEditingChanged(false)
        return .handled
    }
}

// MARK: - Artwork

/// A square image with continuous corners: album artwork, a clipboard
/// thumbnail, an app icon. Without an image it shows a quiet placeholder of
/// the same size, so the layout never jumps when the artwork arrives.
public struct MonoArtwork: View {
    let image: Image?
    let size: CGFloat
    let radius: CGFloat
    let placeholderSymbol: String
    @Environment(\.monoTheme) private var theme
    @Environment(\.displayScale) private var displayScale

    /// - Parameter radius: defaults to a fifth of the side, between 4 and 12.
    public init(
        image: Image?,
        size: CGFloat = 44,
        radius: CGFloat? = nil,
        placeholderSymbol: String = "music.note"
    ) {
        self.image = image
        self.size = size
        self.radius = radius ?? min(max((size * 0.2).rounded(), 4), 12)
        self.placeholderSymbol = placeholderSymbol
    }

    public init(
        nsImage: NSImage?,
        size: CGFloat = 44,
        radius: CGFloat? = nil,
        placeholderSymbol: String = "music.note"
    ) {
        self.init(
            image: nsImage.map { Image(nsImage: $0) },
            size: size, radius: radius, placeholderSymbol: placeholderSymbol
        )
    }

    public var body: some View {
        let shape = MonoRadius.shape(radius)
        ZStack {
            if let image {
                image
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .transition(.monoContentSwap)
            } else {
                theme.fillSubtle
                Image(systemName: placeholderSymbol)
                    .font(.system(size: max(9, (size * 0.38).rounded()), weight: .regular))
                    .foregroundStyle(theme.textTertiary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        // Keeps a dark cover distinct from the Island and a white one from a
        // light window.
        .overlay(shape.strokeBorder(theme.hairline, lineWidth: max(0.5, MonoStroke.hairline(scale: displayScale))))
        .monoAnimation(.content, value: image != nil)
        .accessibilityHidden(true)
    }
}

// MARK: - Transport controls

public enum MonoTransportSize: Sendable {
    /// For one line of the compact Island or a row.
    case compact
    case regular
    /// The main controls of a player tile.
    case large

    var skipSide: CGFloat {
        switch self {
        case .compact: 22
        case .regular: 28
        case .large: 34
        }
    }

    var playSide: CGFloat {
        switch self {
        case .compact: 24
        case .regular: 32
        case .large: 40
        }
    }

    var skipGlyph: CGFloat {
        switch self {
        case .compact: 10
        case .regular: 13
        case .large: 16
        }
    }

    var playGlyph: CGFloat {
        switch self {
        case .compact: 13
        case .regular: 17
        case .large: 22
        }
    }

    var spacing: CGFloat {
        switch self {
        case .compact: MonoSpacing.xxs
        case .regular: MonoSpacing.xs
        case .large: MonoSpacing.sm
        }
    }
}

/// Previous, play or pause, next: one group, one rhythm. The middle control
/// is larger because it is the one reached for most.
public struct MonoTransportControls: View {
    let isPlaying: Bool
    let size: MonoTransportSize
    let canSkipBackward: Bool
    let canSkipForward: Bool
    let onPrevious: () -> Void
    let onPlayPause: () -> Void
    let onNext: () -> Void
    @Environment(\.monoReduceMotion) private var reduceMotion

    public init(
        isPlaying: Bool,
        size: MonoTransportSize = .regular,
        canSkipBackward: Bool = true,
        canSkipForward: Bool = true,
        onPrevious: @escaping () -> Void,
        onPlayPause: @escaping () -> Void,
        onNext: @escaping () -> Void
    ) {
        self.isPlaying = isPlaying
        self.size = size
        self.canSkipBackward = canSkipBackward
        self.canSkipForward = canSkipForward
        self.onPrevious = onPrevious
        self.onPlayPause = onPlayPause
        self.onNext = onNext
    }

    public var body: some View {
        HStack(spacing: size.spacing) {
            control("backward.fill", label: "Previous", glyph: size.skipGlyph, side: size.skipSide, action: onPrevious)
                .disabled(!canSkipBackward)
            Button(action: onPlayPause) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: size.playGlyph, weight: .semibold))
                    // A cross-fade: the glyph is replaced, never scaled.
                    .contentTransition(reduceMotion ? .identity : .opacity)
                    // The play triangle is centred by its box and looks left
                    // of centre; nudge it to where the eye puts it.
                    .offset(x: isPlaying ? 0 : size.playGlyph * 0.06)
                    .frame(width: size.playSide, height: size.playSide)
            }
            .buttonStyle(MonoTransportButtonStyle())
            .help(isPlaying ? Text("Pause") : Text("Play"))
            .accessibilityLabel(isPlaying ? Text("Pause") : Text("Play"))
            control("forward.fill", label: "Next", glyph: size.skipGlyph, side: size.skipSide, action: onNext)
                .disabled(!canSkipForward)
        }
        .accessibilityElement(children: .contain)
    }

    private func control(
        _ symbol: String, label: LocalizedStringKey, glyph: CGFloat, side: CGFloat,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: glyph, weight: .semibold))
                .frame(width: side, height: side)
        }
        .buttonStyle(MonoTransportButtonStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct MonoTransportButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        TransportBody(configuration: configuration)
    }

    private struct TransportBody: View {
        let configuration: ButtonStyle.Configuration
        @Environment(\.monoTheme) private var theme

        var body: some View {
            MonoInteractionReader(isPressed: configuration.isPressed) { state in
                configuration.label
                    .foregroundStyle(theme.textPrimary)
                    .monoPressableFill(
                        theme.fill(.plain, state), state, in: MonoShape.circle, pressScale: MonoPressScale.icon
                    )
                    .monoInteractiveChrome(state, in: MonoShape.circle)
            }
        }
    }
}

// MARK: - Level indicator

/// The "now playing" mark: a few bars that move while something plays and
/// rest as dots when it is paused.
///
/// It is the one looping animation in MONO, so it is strict about when it
/// runs: only while `isPlaying` is true, the view is on screen, and motion is
/// not reduced. In every other case it is a still image and schedules
/// nothing. It does not show the audio signal; it shows that there is one.
public struct MonoLevelIndicator: View {
    let isPlaying: Bool
    let barCount: Int
    let height: CGFloat
    let tone: MonoTone
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoReduceMotion) private var reduceMotion
    @ViewState private var isOnScreen = false

    /// Seconds between two steps. Slow enough to be calm and cheap: about
    /// three updates per second, each a short spring.
    static let stepInterval: TimeInterval = 0.32

    public init(isPlaying: Bool, barCount: Int = 4, height: CGFloat = 12, tone: MonoTone = .neutral) {
        self.isPlaying = isPlaying
        self.barCount = min(max(barCount, 3), 6)
        self.height = height
        self.tone = tone
    }

    public var body: some View {
        Group {
            if isPlaying && isOnScreen && !reduceMotion {
                // The moving bars are Core Animation layers: the animation
                // runs in the system's render server and costs the app
                // nothing per frame. The first version stepped SwiftUI frames
                // from a timeline; measured on the real app with music
                // playing, that kept about 11 % of a core busy for as long
                // as the Island was open.
                LevelBarsRepresentable(
                    frames: Self.frames.map { Array($0.prefix(barCount)) },
                    stepInterval: Self.stepInterval,
                    barWidth: barWidth,
                    spacing: barSpacing,
                    height: height,
                    color: NSColor(theme.color(tone))
                )
                .frame(
                    width: CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * barSpacing,
                    height: height
                )
            } else {
                bars(step: nil)
            }
        }
        .onAppear { isOnScreen = true }
        .onDisappear { isOnScreen = false }
        .accessibilityHidden(true)
    }

    private var barWidth: CGFloat { max(2, (height * 0.2).rounded()) }
    private var barSpacing: CGFloat { max(1.5, barWidth * 0.75) }

    private func bars(step: Int?) -> some View {
        HStack(alignment: .center, spacing: barSpacing) {
            ForEach(0..<barCount, id: \.self) { index in
                Capsule()
                    .fill(theme.color(tone))
                    .frame(width: barWidth, height: max(barWidth, height * level(index: index, step: step)))
            }
        }
        .frame(height: height)
        .opacity(isPlaying ? 1 : 0.55)
        .monoAnimation(.selection, value: isPlaying)
    }

    /// Height of a bar as a fraction of the total. Paused: dots. Playing and
    /// still (reduced motion, off screen): a fixed uneven shape. Playing and
    /// moving: a repeatable pattern derived from the step, so two indicators
    /// on screen move together and nothing is random.
    private func level(index: Int, step: Int?) -> CGFloat {
        guard isPlaying else { return 0 }
        let resting: [CGFloat] = [0.55, 1.0, 0.7, 0.4, 0.85, 0.5]
        guard let step else { return resting[index % resting.count] }
        let frame = Self.frames[abs(step % Self.frames.count)]
        return frame[index % frame.count]
    }

    /// The loop: eight frames, each uneven by construction, so the bars never
    /// line up flat and never look random. One loop lasts about 2.5 seconds.
    private static let frames: [[CGFloat]] = [
        [0.45, 1.00, 0.60, 0.35, 0.80, 0.50],
        [0.90, 0.50, 0.85, 0.60, 0.40, 0.95],
        [0.35, 0.80, 0.40, 1.00, 0.65, 0.30],
        [0.70, 0.40, 0.95, 0.45, 0.90, 0.60],
        [1.00, 0.65, 0.35, 0.75, 0.45, 0.85],
        [0.50, 0.95, 0.70, 0.30, 1.00, 0.40],
        [0.80, 0.35, 0.55, 0.90, 0.35, 0.70],
        [0.40, 0.75, 1.00, 0.55, 0.75, 0.35],
    ]
}

// MARK: Level indicator, moving

/// Hosts the moving bars as Core Animation layers.
private struct LevelBarsRepresentable: NSViewRepresentable {
    let frames: [[CGFloat]]
    let stepInterval: TimeInterval
    let barWidth: CGFloat
    let spacing: CGFloat
    let height: CGFloat
    let color: NSColor

    func makeNSView(context: Context) -> LevelBarsView { LevelBarsView() }

    func updateNSView(_ view: LevelBarsView, context: Context) {
        view.configure(
            frames: frames, stepInterval: stepInterval,
            barWidth: barWidth, spacing: spacing, height: height, color: color
        )
    }
}

/// A row of capsule layers whose vertical scale follows a keyframe loop.
/// Each bar is a plain layer with a `transform.scale.y` animation: no
/// layout, no drawing and no timer in the app while it runs. The animation
/// exists only while the view is in a window.
final class LevelBarsView: NSView {
    private static let animationKey = "mono.level"
    private var bars: [CALayer] = []
    private var frames: [[CGFloat]] = []
    private var stepInterval: TimeInterval = 0.32
    private var color = NSColor.white

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func configure(
        frames: [[CGFloat]], stepInterval: TimeInterval,
        barWidth: CGFloat, spacing: CGFloat, height: CGFloat, color: NSColor
    ) {
        let count = frames.first?.count ?? 0
        let changed = frames != self.frames || stepInterval != self.stepInterval || bars.count != count
        self.frames = frames
        self.stepInterval = stepInterval
        self.color = color

        if bars.count != count {
            bars.forEach { $0.removeFromSuperlayer() }
            bars = (0..<count).map { _ in
                let bar = CALayer()
                layer?.addSublayer(bar)
                return bar
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, bar) in bars.enumerated() {
            // Full height, centred; the animation scales it down from there.
            bar.bounds = CGRect(x: 0, y: 0, width: barWidth, height: height)
            bar.position = CGPoint(x: CGFloat(index) * (barWidth + spacing) + barWidth / 2, y: height / 2)
            bar.cornerRadius = barWidth / 2
        }
        applyColor()
        CATransaction.commit()
        if changed { restartAnimations() } else { startAnimationsIfNeeded() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Layers lose their animations when they leave a window.
        if window == nil {
            bars.forEach { $0.removeAnimation(forKey: Self.animationKey) }
        } else {
            startAnimationsIfNeeded()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColor()
    }

    private func applyColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let resolved = color.cgColor
            bars.forEach { $0.backgroundColor = resolved }
        }
    }

    private func restartAnimations() {
        bars.forEach { $0.removeAnimation(forKey: Self.animationKey) }
        startAnimationsIfNeeded()
    }

    private func startAnimationsIfNeeded() {
        guard window != nil, !frames.isEmpty else { return }
        for (index, bar) in bars.enumerated() where bar.animation(forKey: Self.animationKey) == nil {
            let levels = frames.map { $0[index] }
            let animation = CAKeyframeAnimation(keyPath: "transform.scale.y")
            // Close the loop on its first value so the repeat is seamless.
            animation.values = levels + [levels[0]]
            animation.duration = stepInterval * Double(levels.count)
            animation.calculationMode = .cubic
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            bar.add(animation, forKey: Self.animationKey)
        }
    }
}

/// Offers increment and decrement to VoiceOver only on a bar that can be
/// moved. A display-only bar announced as adjustable would do nothing
/// (QA3-17). Whether a bar has a binding never changes for a given bar, so
/// the branch does not change the view's identity.
private struct MonoAdjustable: ViewModifier {
    let isAdjustable: Bool
    let adjust: (Double) -> Void

    func body(content: Content) -> some View {
        if isAdjustable {
            content.accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: adjust(1)
                case .decrement: adjust(-1)
                @unknown default: break
                }
            }
        } else {
            content
        }
    }
}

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
/// A value that follows the time (a track that plays) is given as a `clock`:
/// a layer then moves to the end by itself, and nobody has to say where it is.
/// The bar never animates a change of `value`.
public struct MonoProgressBar: View {
    private let value: Double
    private let binding: Binding<Double>?
    private let step: Double
    private let tone: MonoTone
    private let clock: MonoProgressClock?
    private let onEditingChanged: (Bool) -> Void

    @Environment(\.monoTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.monoInteractionOverride) private var override
    @Environment(\.monoReduceMotion) private var reduceMotion
    @ViewState private var isDragging = false
    @FocusState private var isFocused: Bool

    /// A display-only bar. `value` is 0…1.
    /// - Parameter clock: draws the position of the moment instead of `value`,
    ///   which VoiceOver still reads.
    public init(value: Double, tone: MonoTone = .neutral, clock: MonoProgressClock? = nil) {
        self.value = value
        binding = nil
        step = 0
        self.tone = tone
        self.clock = clock
        onEditingChanged = { _ in }
    }

    /// A scrubbable bar. `value` is 0…1.
    public init(
        value: Binding<Double>,
        step: Double = 0.05,
        tone: MonoTone = .neutral,
        clock: MonoProgressClock? = nil,
        onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) {
        self.value = value.wrappedValue
        binding = value
        self.step = step
        self.tone = tone
        self.clock = clock
        self.onEditingChanged = onEditingChanged
    }

    private var isScrubbable: Bool { binding != nil && isEnabled }

    public var body: some View {
        let fraction = value.isFinite ? min(max(value, 0), 1) : 0
        let isRinged = isScrubbable && (isFocused || override.contains(.focused))
        let isPressed = isDragging || override.contains(.pressed)

        GeometryReader { proxy in
            let width = proxy.size.width
            // Layers: the hover, the knob and the way to the end of a track
            // cost nothing per frame, and the pointer updates no view.
            MonoScrubberBar(
                setting: MonoScrubberView.Setting(
                    fraction: fraction, clock: clock, hasKnob: binding != nil,
                    isHeld: isScrubbable && (isDragging || isRinged || !override.isDisjoint(with: [.hovered, .pressed])),
                    isPressed: isPressed, followsPointer: isScrubbable, reduceMotion: reduceMotion
                ),
                // Part by part: the track shows through the part that is done.
                fill: theme.color(tone).opacity(isEnabled ? 1 : MonoOpacity.disabled),
                track: theme.surfaceSunken.opacity(isEnabled ? 1 : MonoOpacity.disabled)
            )
            .allowsHitTesting(false)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(scrub(width: width), including: isScrubbable ? .all : .subviews)
        }
        .frame(height: binding == nil ? 4 : 16)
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

/// Where something that lasts is, at any time: a track that plays.
public struct MonoProgressClock: Equatable, Sendable {
    /// When it was (or would have been) at its very beginning.
    public let start: Date
    public let duration: TimeInterval

    public init(start: Date, duration: TimeInterval) {
        self.start = start
        self.duration = max(duration, 0.1)
    }

    /// 0…1.
    public func fraction(at date: Date) -> Double {
        min(max(date.timeIntervalSince(start) / duration, 0), 1)
    }
}

private struct MonoScrubberBar: NSViewRepresentable {
    let setting: MonoScrubberView.Setting
    let fill: Color
    let track: Color

    func makeNSView(context: Context) -> MonoScrubberView { MonoScrubberView() }

    func updateNSView(_ view: MonoScrubberView, context: Context) {
        view.isLive = context.environment.monoIsLive
        view.configure(setting, fill: NSColor(fill), track: NSColor(track))
    }
}

/// The track, the part that is done and the knob, as layers.
final class MonoScrubberView: MonoLoopingView {
    struct Setting: Equatable {
        var fraction = 0.0
        var clock: MonoProgressClock?
        var hasKnob = false
        /// Drawn as under the pointer: dragged, or holding the keyboard.
        var isHeld = false
        var isPressed = false
        var followsPointer = false
        var reduceMotion = false
    }

    static let clockKey = "mono.clock"
    let track = CALayer()
    let done = CALayer()
    let knob = CALayer()
    private var setting = Setting()
    private var fillColor = NSColor.white
    private var trackColor = NSColor.gray
    private var isUnderPointer = false
    /// The number of times the way to the end was handed over, for tests.
    private(set) var clockRuns = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        clipsToBounds = false
        done.anchorPoint = CGPoint(x: 0, y: 0.5)
        knob.opacity = 0
        for part in [track, done, knob] {
            part.cornerCurve = .continuous
            layer?.addSublayer(part)
        }
        knob.cornerCurve = .circular
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self
        ))
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// The gestures are SwiftUI's, around it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var isActive: Bool { setting.isHeld || (setting.followsPointer && isUnderPointer) }
    var isClockRunning: Bool { done.animation(forKey: Self.clockKey) != nil }

    func configure(_ setting: Setting, fill: NSColor, track: NSColor) {
        if fill != fillColor || track != trackColor {
            fillColor = fill
            trackColor = track
            applyColors()
        }
        guard setting != self.setting else { return }
        // While a clock runs, the value is only what VoiceOver reads.
        var unspoken = setting
        if setting.clock != nil { unspoken.fraction = self.setting.fraction }
        let changes = unspoken != self.setting
        self.setting = setting
        if changes { place(animated: true) }
    }

    override func mouseEntered(with event: NSEvent) {
        isUnderPointer = true
        if setting.followsPointer { place(animated: true) }
    }

    override func mouseExited(with event: NSEvent) {
        isUnderPointer = false
        if setting.followsPointer { place(animated: true) }
    }

    override func layout() {
        super.layout()
        applyColors()
        place(animated: false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    override func visibilityDidChange() {
        if window == nil { isUnderPointer = false }
        place(animated: false)
    }

    override func clockDidJump() { place(animated: false) }

    private func applyColors() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            track.backgroundColor = trackColor.cgColor
            done.backgroundColor = fillColor.cgColor
            knob.backgroundColor = fillColor.cgColor
        }
        CATransaction.commit()
    }

    /// Never shorter than it is thick, once there is something to show.
    static func doneWidth(_ fraction: Double, in width: CGFloat, thickness: CGFloat) -> CGFloat {
        fraction > 0 ? max(thickness, width * fraction) : 0
    }

    private func place(animated: Bool) {
        let size = bounds.size
        guard size.width > 0, size.height > 0 else { return }
        let isActive = isActive
        let thickness: CGFloat = isActive ? 6 : 4
        let side: CGFloat = setting.isPressed ? 14 : 12
        let canMove = animated && isSeen
        let hover = canMove ? MonoLayerMotion(.hover, reduceMotion: setting.reduceMotion) : nil
        let feedback = canMove ? MonoLayerMotion(.feedback, reduceMotion: setting.reduceMotion) : nil
        let now = Date()
        let shown = setting.clock?.fraction(at: now) ?? setting.fraction
        let isRunning = setting.clock != nil && isSeen && shown < 1
        let resting = isRunning ? 1 : shown

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.position = CGPoint(x: size.width / 2, y: size.height / 2)
        track.bounds.size.width = size.width
        done.position = CGPoint(x: 0, y: size.height / 2)
        done.bounds.size.width = monoSnapped(Self.doneWidth(resting, in: size.width, thickness: thickness))
        for bar in [track, done] {
            set(bar, "bounds.size.height", thickness, hover)
            set(bar, "cornerRadius", thickness / 2, hover)
        }
        knob.isHidden = !setting.hasKnob
        knob.position = CGPoint(x: monoSnapped((size.width - side) * resting) + side / 2, y: size.height / 2)
        set(knob, "bounds.size.width", side, feedback)
        set(knob, "bounds.size.height", side, feedback)
        set(knob, "cornerRadius", side / 2, feedback)
        set(knob, "opacity", isActive ? 1 : 0, hover)
        // With Reduce Motion the knob fades in at its size (QA3-20).
        set(knob, "transform.scale", isActive || setting.reduceMotion ? 1 : 0.5, hover)
        CATransaction.commit()

        done.removeAnimation(forKey: Self.clockKey)
        knob.removeAnimation(forKey: Self.clockKey)
        guard isRunning, let clock = setting.clock else { return }
        run(clock, from: shown, left: clock.duration * (1 - shown), width: size.width, thickness: thickness, side: side)
    }

    /// One animation to the end of the track. Exact by construction: it is
    /// made again from the time of day at each event, when the Mac wakes and
    /// when the view comes back.
    private func run(
        _ clock: MonoProgressClock, from shown: Double, left: TimeInterval, width: CGFloat, thickness: CGFloat, side: CGFloat
    ) {
        clockRuns += 1
        let grow = CAKeyframeAnimation(keyPath: "bounds.size.width")
        // It stands as a dot until the position passes the dot's own width.
        let dot = min(max(Double(thickness / width), shown), 1)
        grow.values = [shown, dot, 1].map { max(thickness, width * $0) }
        grow.keyTimes = [0, NSNumber(value: (dot - shown) / (1 - shown)), 1]
        let slide = CABasicAnimation(keyPath: "position.x")
        slide.fromValue = (width - side) * shown + side / 2
        slide.toValue = width - side / 2
        for (part, animation) in [(done, grow as CAAnimation), (knob, slide)] {
            animation.duration = left
            // A few pixels a second: no display has to run fast for it.
            animation.monoFrameRate(.countdown(points: width * (1 - shown), over: left))
            part.add(animation, forKey: Self.clockKey)
        }
    }

    /// Sets a value, from where it is on screen when it may move.
    private func set(_ layer: CALayer, _ path: String, _ value: CGFloat, _ motion: MonoLayerMotion?) {
        let shown = layer.animation(forKey: path) != nil ? layer.presentation() ?? layer : layer
        let old = (shown.value(forKeyPath: path) as? NSNumber)?.doubleValue ?? Double(value)
        let target = (layer.value(forKeyPath: path) as? NSNumber)?.doubleValue
        guard target != Double(value) else { return }
        layer.setValue(value, forKeyPath: path)
        if let motion {
            layer.add(motion.animation(keyPath: path, from: old, to: value), forKey: path)
        } else {
            layer.removeAnimation(forKey: path)
        }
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
        view.isLive = context.environment.monoIsLive
        view.configure(
            frames: frames, stepInterval: stepInterval,
            barWidth: barWidth, spacing: spacing, height: height, color: color
        )
    }
}

/// A row of capsule layers whose vertical scale follows a keyframe loop.
/// Each bar is a plain layer with a `transform.scale.y` animation: no
/// layout, no drawing and no timer in the app while it runs. The animation
/// exists only while the view can be seen, and goes on where it stopped.
final class LevelBarsView: MonoLoopingView {
    private static let animationKey = "mono.level"
    private var loops: [MonoLoop] = []
    private var bars: [CALayer] { loops.map(\.layer) }
    private var frames: [[CGFloat]] = []
    private var stepInterval: TimeInterval = 0.32
    private var color = NSColor.white
    private var barWidth: CGFloat = 2
    private var spacing: CGFloat = 1.5
    private var height: CGFloat = 12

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
        let changed = frames != self.frames || stepInterval != self.stepInterval || loops.count != count
        self.frames = frames
        self.stepInterval = stepInterval
        self.color = color
        self.barWidth = barWidth
        self.spacing = spacing
        self.height = height

        if loops.count != count {
            bars.forEach { $0.removeFromSuperlayer() }
            loops = (0..<count).map { _ in
                let bar = CALayer()
                layer?.addSublayer(bar)
                return MonoLoop(bar, key: Self.animationKey)
            }
        }
        placeBars()
        if changed { loops.forEach { $0.rewind() } }
        play()
    }

    /// Each bar starts on a whole pixel: with a gap of a point and a half,
    /// every other bar was blurred over three pixels of a 1x display.
    private func placeBars() {
        let scale = window?.backingScaleFactor ?? 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, bar) in bars.enumerated() {
            // Full height, centred; the animation scales it down from there.
            bar.bounds = CGRect(x: 0, y: 0, width: barWidth, height: height)
            let x = (CGFloat(index) * (barWidth + spacing) * scale).rounded(.down) / scale
            bar.position = CGPoint(x: x + barWidth / 2, y: height / 2)
            bar.cornerRadius = barWidth / 2
        }
        applyColor()
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        placeBars()
    }

    var isMoving: Bool { !loops.isEmpty && loops.allSatisfy(\.isRunning) }

    override func visibilityDidChange() {
        placeBars()
        play()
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

    private func play() {
        guard isSeen, !frames.isEmpty else { return loops.forEach { $0.stop() } }
        for (index, loop) in loops.enumerated() where !loop.isRunning {
            let levels = frames.map { $0[index] }
            let animation = CAKeyframeAnimation(keyPath: "transform.scale.y")
            // Close the loop on its first value so the repeat is seamless.
            animation.values = levels + [levels[0]]
            animation.duration = stepInterval * Double(levels.count)
            animation.calculationMode = .cubic
            animation.monoFrameRate(.loop)
            loop.run(animation)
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

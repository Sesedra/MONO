// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoCore
import MonoDesignSystem
import SwiftUI

/// The outline of the Island: square against the top edge with small concave
/// shoulders, rounded below — the silhouette of the hardware housing.
struct IslandShape: InsettableShape {
    var shoulderRadius: CGFloat
    var bottomRadius: CGFloat
    var inset: CGFloat = 0

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(shoulderRadius, bottomRadius) }
        set {
            shoulderRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    func inset(by amount: CGFloat) -> IslandShape {
        var shape = self
        shape.inset += amount
        return shape
    }

    func path(in rect: CGRect) -> Path {
        let rect = rect.insetBy(dx: inset, dy: 0)
        guard rect.width > 0, rect.height > 0 else { return Path() }
        let shoulder = max(0, min(shoulderRadius, rect.height / 2, rect.width / 4))
        let bottom = max(0, min(bottomRadius, rect.height - shoulder, (rect.width - 2 * shoulder) / 2))
        let left = rect.minX + shoulder
        let right = rect.maxX - shoulder

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: left, y: rect.minY + shoulder), control: CGPoint(x: left, y: rect.minY))
        path.addLine(to: CGPoint(x: left, y: rect.maxY - bottom))
        path.addQuadCurve(to: CGPoint(x: left + bottom, y: rect.maxY), control: CGPoint(x: left, y: rect.maxY))
        path.addLine(to: CGPoint(x: right - bottom, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: right, y: rect.maxY - bottom), control: CGPoint(x: right, y: rect.maxY))
        path.addLine(to: CGPoint(x: right, y: rect.minY + shoulder))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: right, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Shared presentation values

extension IslandDensity {
    /// The design system's density of the same name: its components read
    /// their paddings, radii and row heights from it.
    var mono: MonoDensity { MonoDensity(rawValue: rawValue) ?? .regular }
}

/// Type and sizes the resting Island's two sides share, so that whatever
/// widgets sit there read as one line.
enum IslandCompactStyle {
    /// Values: the time, a percentage, a countdown.
    static let valueFont = MonoFont.metric(size: 12, weight: .medium)
    /// Words: a track title, an activity's label.
    static let labelFont = MonoFont.captionEmphasised
    /// Between a glyph and its value.
    static let glyphSpacing: CGFloat = 5
    /// Height of drawn glyphs (battery, level bars) next to 12-point digits:
    /// the cap height of the digits plus the optical overshoot of a rounded shape.
    static let glyphHeight: CGFloat = 11
}

private struct IslandIsLiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False while the Island is at rest or on its way out: content shows its
    /// still image and schedules nothing. True under the pointer, while open,
    /// and in the menu bar popover.
    var islandIsLive: Bool {
        get { self[IslandIsLiveKey.self] }
        set { self[IslandIsLiveKey.self] = newValue }
    }
}

// MARK: - Choreography

/// Which motion token carries the surface from one state to the next. One
/// place, so the whole journey can be read (and tuned) at a glance. Content
/// inside the surface has its own, shorter tokens; see `docs/motion.md`.
enum IslandChoreography {
    static func surfaceMotion(from old: IslandState, to new: IslandState) -> MonoMotion {
        if old == new { return .layout }
        switch (old, new) {
        // Leaving first: the content fades while the shape stays.
        case (_, .dismissing): return .dismiss
        // Changed its mind mid-way: the content returns.
        case (.dismissing, .expanded), (.dismissing, .pinned): return .content
        // Pin and unpin change one control, not the surface.
        case (.expanded, .pinned), (.pinned, .expanded): return .selection
        // Opening: the largest surface change, with the panel's spring.
        case (_, .expanded), (_, .pinned): return .panel
        // One activity replaces another in place.
        case (.activity, .activity): return .content
        // An activity arrives.
        case (_, .activity): return .activity
        // The shape closes once its content is gone.
        case (.dismissing, _): return .panel
        // After an activity: a calm return, no overshoot.
        case (.activity, _): return .dismiss
        // The pointer arrives or leaves without opening anything.
        case (_, .hover), (.hover, _): return .hover
        default: return .transition
        }
    }
}

/// Remembers the state the surface was last drawn in. A reference on
/// purpose: updating it must not invalidate the view.
@MainActor
private final class IslandMotionMemory {
    var state: IslandState = .disabled
}

// MARK: - Surface

/// Fills the panel and pins the surface to the top centre.
struct IslandRootView: View {
    let model: IslandModel

    var body: some View {
        IslandSurfaceView(model: model)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .monoSurfaceContext(.island)
            .monoEnvironment(motion: model.motionPreference(), transparency: model.transparencyPreference())
    }
}

/// The Island's surface on its own, for off-screen renders and embedding in
/// tools. The running Island hosts the same view in its panel.
public struct IslandSurface: View {
    private let model: IslandModel

    public init(model: IslandModel) {
        self.model = model
    }

    public var body: some View {
        IslandSurfaceView(model: model)
            .monoSurfaceContext(.island)
    }
}

struct IslandSurfaceView: View {
    let model: IslandModel
    @Environment(\.monoReduceMotion) private var reduceMotion
    @Environment(\.monoTheme) private var theme
    @ViewState private var memory = IslandMotionMemory()

    private var isOpen: Bool { model.state.showsOpenSurface }

    private var shape: IslandShape {
        IslandShape(shoulderRadius: isOpen ? 10 : 6, bottomRadius: isOpen ? 26 : 11)
    }

    var body: some View {
        let _ = MonoProbe.hit("body.IslandSurfaceView")
        let state = model.state
        let size = model.surfaceSize
        // `memory` still holds the state of the previous render here: it is
        // updated after this one, in `onChange`.
        let animation = IslandChoreography.surfaceMotion(from: memory.state, to: state)
            .animation(reduceMotion: reduceMotion)
        content
            .frame(width: size.width, height: size.height)
            .background(theme.background, in: shape)
            .clipShape(shape)
            .contentShape(shape)
            .shadow(color: .black.opacity(isOpen ? 0.32 : 0), radius: 14, x: 0, y: 8)
            .onTapGesture { model.onClick?() }
            // No text interpolation anywhere on the Island: a text that
            // changes while the surface animates (a metric arriving, a time
            // ticking) is replaced, not morphed. Morphing draws glyphs at
            // fractional positions on every frame and fills the glyph cache
            // for good (measured: about 1 MB per open/close cycle with it,
            // none without).
            .contentTransition(.identity)
            .animation(animation, value: state)
            .animation(animation, value: size)
            .onAppear { memory.state = model.state }
            .onChange(of: state) { _, new in memory.state = new }
            .monoDensity(model.density.mono)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("MONO Island")
            // At rest the whole surface is what a click opens: VoiceOver
            // gets the same thing to activate (QA-D2). Once open it is a
            // plain group of tiles.
            .accessibilityAddTraits(isOpen ? [] : .isButton)
            .accessibilityHint(isOpen ? Text(verbatim: "") : Text("Opens the Island"))
            .accessibilityAction { if !isOpen { model.onClick?() } }
    }

    /// One branch per kind of content, each keeping its identity across the
    /// states that show it: the resting sides do not blink when the pointer
    /// arrives, and the open content is the same view while it leaves and if
    /// it comes back.
    ///
    /// Every branch is laid out once, at the size of the state it belongs
    /// to, and never at the surface's size of the moment: while the surface
    /// animates, the black shape grows or shrinks around content that keeps
    /// its size and only fades. Text is therefore never rasterised at
    /// intermediate sizes or widths.
    @ViewBuilder
    private var content: some View {
        if let placement = model.placement {
            let state = model.state
            ZStack(alignment: .top) {
                if state == .compact || (state == .hover && model.restingStyle == .compact) {
                    IslandCompactView(
                        model: model, placement: placement,
                        size: IslandLayout.size(for: .compact, resting: .compact, placement: placement)
                    )
                    .environment(\.islandIsLive, state == .hover)
                    .transition(.opacity)
                }
                if case .activity(let request) = state {
                    IslandActivityView(request: request, placement: placement, size: model.surfaceSize)
                        .id(request.id)
                        .transition(.opacity)
                }
                if state.showsOpenSurface, let overlay = model.overlay {
                    overlay.view
                        .padding(.horizontal, IslandLayout.expandedHorizontalPadding)
                        .padding(.bottom, IslandLayout.expandedBottomPadding)
                        .padding(.top, IslandLayout.expandedTopInset(for: placement) + IslandLayout.expandedHeaderSpacing)
                        .frame(width: model.surfaceSize.width, height: model.surfaceSize.height)
                        .transition(.opacity)
                } else if state.showsOpenSurface {
                    IslandExpandedView(model: model, placement: placement, size: model.surfaceSize)
                        .environment(\.islandIsLive, state.isOpen)
                        .allowsHitTesting(state.isOpen)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}

// MARK: - Compact

/// The resting Island: one widget on each side of the housing. Which ones is
/// decided by `IslandComposer.compactSlots`.
struct IslandCompactView: View {
    let model: IslandModel
    let placement: IslandPlacement
    /// The resting size. Under the pointer the surface is a little larger;
    /// the content stays where it is.
    let size: CGSize

    var body: some View {
        let _ = MonoProbe.hit("body.IslandCompactView")
        let slots = model.compactSlots
        let sides = IslandLayout.sideFrames(for: size, placement: placement)
        HStack(spacing: 0) {
            if let leading = model.widget(slots.leading) {
                leading.makeCompactView(context: context(width: sides.leading.width - housingGap))
                    .frame(maxWidth: .infinity)
                    .padding(.trailing, housingGap)
            } else if placement.mode == .notch {
                Color.clear.frame(maxWidth: .infinity)
            }

            if placement.mode == .notch {
                // Nothing is drawn behind the camera housing.
                Color.clear.frame(width: placement.anchor.width)
            }

            Group {
                if let trailing = model.widget(slots.trailing) {
                    trailing.makeCompactView(context: context(width: sides.trailing.width - housingGap))
                } else {
                    // Until a widget claims this side, it tells the time.
                    IslandCompactClock()
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.leading, housingGap)
        }
        .padding(.horizontal, IslandLayout.compactSidePadding)
        .frame(width: size.width, height: placement.anchor.height)
        .fixedSize()
    }

    /// A little air between the content and the housing.
    private var housingGap: CGFloat { placement.mode == .notch ? IslandLayout.housingGap : 0 }

    private func context(width: CGFloat) -> IslandWidgetContext {
        IslandWidgetContext(density: model.density, width: width, isPinned: false)
    }
}

struct IslandCompactClock: View {
    var body: some View {
        // A clock that changes once a minute is not an animation: nothing is
        // scheduled between two minutes.
        TimelineView(.everyMinute) { context in
            Text(context.date, format: .dateTime.hour().minute())
                .font(IslandCompactStyle.valueFont)
                .monoTextColor(.primary)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

// MARK: - Activity

/// A transient activity: a mark and a few words on one side of the housing,
/// a value on the other. What the mark and the value look like depends on
/// the kind, so each one is recognised before it is read.
struct IslandActivityView: View {
    let request: ActivityRequest
    let placement: IslandPlacement
    /// The activity's own size: laid out once, while the surface catches up.
    let size: CGSize
    @Environment(\.monoReduceMotion) private var reduceMotion
    @Environment(\.monoTheme) private var theme
    @ViewState private var hasArrived = false

    private var isNotch: Bool { placement.mode == .notch }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: IslandCompactStyle.glyphSpacing + 1) {
                mark
                    // The announcement: the mark arrives a little after the
                    // surface, on the event token, once. It fades and travels
                    // a few points; nothing scales and nothing loops.
                    .opacity(hasArrived ? 1 : 0)
                    .offset(x: hasArrived || reduceMotion ? 0 : -MonoSpacing.tight)
                title
                    .font(IslandCompactStyle.labelFont)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: isNotch ? .center : .leading)
            .padding(.trailing, isNotch ? IslandLayout.housingGap : MonoSpacing.sm)

            if isNotch {
                Color.clear.frame(width: placement.anchor.width)
            }

            trailing
                .frame(maxWidth: isNotch ? .infinity : nil, alignment: .center)
                .padding(.leading, isNotch ? IslandLayout.housingGap : 0)
                .opacity(hasArrived ? 1 : 0)
                .offset(x: hasArrived || reduceMotion ? 0 : MonoSpacing.tight)
        }
        .padding(.horizontal, isNotch ? IslandLayout.compactSidePadding + 4 : MonoSpacing.md)
        .frame(width: size.width, height: placement.anchor.height + 2)
        .fixedSize()
        .monoAnimation(.event, value: hasArrived)
        .onAppear {
            hasArrived = true
            announce()
        }
        // An activity that replaces another keeps this view: said again.
        .onChange(of: request.id) { _, _ in announce() }
        .accessibilityElement(children: .combine)
    }

    /// An activity arrives without the keyboard moving: VoiceOver is told
    /// what the Island now shows (QA-D3).
    private func announce() {
        MonoAnnouncement.post(IslandActivityView.announcement(for: request) {
            Bundle.main.localizedString(forKey: $0, value: nil, table: nil)
        })
    }

    /// The title, in the user's language, then the value when there is one.
    static func announcement(for request: ActivityRequest, localize: (String) -> String) -> String {
        let title = request.isTitleVerbatim ? request.title : localize(request.title)
        guard let value = request.value, !value.isEmpty else { return title }
        return "\(title), \(value)"
    }

    private var title: Text {
        request.isTitleVerbatim ? Text(verbatim: request.title) : Text(LocalizedStringKey(request.title))
    }

    private var tone: MonoTone {
        switch request.tone {
        case .neutral: .neutral
        case .positive: .positive
        case .warning: .caution
        case .critical: .critical
        }
    }

    /// The colour of the activity: its domain's hue while all is well, a tone
    /// when it asks for attention.
    private var accent: Color {
        Self.hue(for: request).map(\.accent) ?? theme.color(tone, neutral: theme.textSecondary)
    }

    static func hue(for request: ActivityRequest) -> MonoHue? {
        guard request.tone == .neutral || request.tone == .positive else { return nil }
        return switch request.kind {
        case .power: .energy
        case .media: .media
        case .transfer: .shelf
        case .timer: .focus
        default: nil
        }
    }

    /// The leading mark.
    @ViewBuilder
    private var mark: some View {
        if request.kind == .media {
            // A track changed while playing: the level mark, alive for the
            // few seconds the activity lasts.
            MonoLevelIndicator(isPlaying: true, height: IslandCompactStyle.glyphHeight)
        } else {
            MonoIcon(request.symbolName, scale: .small)
                .foregroundStyle(accent)
        }
    }

    /// The trailing value.
    @ViewBuilder
    private var trailing: some View {
        switch request.kind {
        case .calendar:
            if let value = request.value {
                // Time-bound: the countdown is the message.
                MonoStatusPill(verbatim: value, tone: tone == .neutral ? .caution : tone, symbol: "clock")
            }
        case .clipboard:
            if let value = request.value {
                valueText(value, color: .secondary)
            } else {
                MonoIcon("checkmark", scale: .small).foregroundStyle(theme.textSecondary)
            }
        case .media:
            if let value = request.value {
                Text(verbatim: value)
                    .font(IslandCompactStyle.labelFont)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        default:
            if let value = request.value {
                if Self.hue(for: request) != nil {
                    Text(verbatim: value).font(IslandCompactStyle.valueFont).foregroundStyle(accent).lineLimit(1)
                } else {
                    valueText(value, color: tone == .critical ? .tone(.critical) : .primary)
                }
            }
        }
    }

    private func valueText(_ value: String, color: MonoTextColor) -> some View {
        Text(verbatim: value)
            .font(IslandCompactStyle.valueFont)
            .monoTextColor(color)
            .lineLimit(1)
    }
}

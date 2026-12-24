// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

// Panels that float above other apps, and what they say while the user
// works: elevation, how surfaces stack or replace each other, entrance and
// exit, a transient confirmation, a contextual error, and a destructive
// confirmation that fits in a row. The rules are in docs/design-system.md,
// "Stacked panels"; the motion is in docs/motion.md, "Palettes and panels".

// MARK: - Motion: intents for keyboard surfaces

// No new spring. A palette needs four intents that the vocabulary did not
// name; each one is an existing token, chosen for a stated reason. If the
// values ever need to differ, these become cases of `MonoMotion`.
public extension MonoMotion {
    /// A keyboard surface appearing. `hover` (150 ms, no overshoot): the
    /// surface must be ready before the second keystroke, and a field the
    /// user is already typing in must not bounce. `panel` (340 ms, sprung)
    /// stays the Island's: it grows from the notch and is watched.
    static let paletteOpen: MonoMotion = .hover
    /// A keyboard surface leaving. `feedback` (100 ms): the user's attention
    /// is already on what they launched.
    static let paletteClose: MonoMotion = .feedback
    /// The selection highlight following the arrow keys. `scrub` (120 ms, no
    /// overshoot): a value that follows the hand, at the rate of a held key.
    static let cursor: MonoMotion = .scrub
    /// A layout preview moving to another region. `selection` (200 ms): a
    /// choice changing, long enough to see where the region went.
    static let preview: MonoMotion = .selection
}

public extension MonoTiming {
    /// How long a contextual error stays when nothing dismisses it. Longer
    /// than a confirmation: it has a reason to read and an action to reach.
    static let notice: TimeInterval = 6
}

// MARK: - Elevation

/// How far a MONO surface stands above what is under it. Three levels, no
/// more: a utility has no need for a deeper stack.
public enum MonoElevation: Int, Sendable, CaseIterable, Comparable {
    /// Ambient surfaces that never take the keyboard: the Island, the
    /// placement overlay.
    case ambient
    /// A keyboard surface: the palette, the layout picker, the history
    /// panel. One at a time.
    case panel
    /// A level inside a panel, in the panel's own window: the actions menu.
    case popover

    public static func < (lhs: MonoElevation, rhs: MonoElevation) -> Bool { lhs.rawValue < rhs.rawValue }

    /// Corner radius of a surface at this level.
    public var radius: CGFloat {
        switch self {
        case .ambient: MonoRadius.lg
        case .panel: MonoRadius.xl
        case .popover: MonoRadius.md + 2
        }
    }

    var shadowOpacity: Double {
        switch self {
        case .ambient: 0
        case .panel: 0.22
        case .popover: 0.28
        }
    }

    var shadowRadius: CGFloat {
        switch self {
        case .ambient: 0
        case .panel: 14
        case .popover: 10
        }
    }

    var shadowOffset: CGFloat {
        switch self {
        case .ambient: 0
        case .panel: 6
        case .popover: 4
        }
    }
}

private struct MonoElevatedModifier: ViewModifier {
    @Environment(\.monoTheme) private var theme
    @Environment(\.displayScale) private var displayScale
    let level: MonoElevation
    let radius: CGFloat

    func body(content: Content) -> some View {
        let shape = MonoRadius.shape(radius)
        switch level {
        case .ambient:
            content.monoSurfaceLevel(.raised, in: shape)
        case .panel:
            // The system material (glass on macOS 26), opaque with Reduce
            // Transparency. The host window draws no shadow of its own.
            content
                .monoSurface(.floating, in: shape)
                .clipShape(shape)
                .shadow(color: .black.opacity(level.shadowOpacity), radius: level.shadowRadius, x: 0, y: level.shadowOffset)
        case .popover:
            // Opaque: a level inside a panel must hide the rows under it,
            // and glass on glass is not a material MONO draws.
            content
                .background(theme.surfaceLifted, in: shape)
                .overlay(shape.strokeBorder(theme.separator, lineWidth: max(0.5, MonoStroke.hairline(scale: displayScale))))
                .clipShape(shape)
                .shadow(color: .black.opacity(level.shadowOpacity), radius: level.shadowRadius, x: 0, y: level.shadowOffset)
        }
    }
}

public extension View {
    /// Gives the view the surface, the edge and the shadow of an elevation.
    func monoElevated(_ level: MonoElevation, radius: CGFloat? = nil) -> some View {
        modifier(MonoElevatedModifier(level: level, radius: radius ?? level.radius))
    }
}

// MARK: - Stacking rules

/// The surfaces MONO can put on screen.
public enum MonoSurfaceKind: String, Sendable, CaseIterable {
    case island
    case placementOverlay
    case palette
    case layoutPicker
    case historyPanel
    case actionMenu
}

/// What happens when a surface is asked for while another is on screen.
public enum MonoSurfaceRelation: Sendable, Equatable {
    /// Both stay. The newcomer is above; the other keeps what it shows and
    /// gives up the keyboard if it had it.
    case coexist
    /// The newcomer takes the place of the other: the other is ordered out
    /// without an exit animation, in the same turn the newcomer enters.
    case replace
    /// The newcomer lives inside the other, in the same window; the other's
    /// content recedes (`monoReceded`).
    case nest
    /// Not shown: this pair has no meaning.
    case refuse
}

/// The rules for overlapping MONO surfaces, as code, so that the modules and
/// the tests read the same table as the documentation.
public enum MonoPanelStacking {
    public static func elevation(of kind: MonoSurfaceKind) -> MonoElevation {
        switch kind {
        case .island, .placementOverlay: .ambient
        case .palette, .layoutPicker, .historyPanel: .panel
        case .actionMenu: .popover
        }
    }

    /// True for the surfaces that hold the keyboard while they are open.
    /// There is one at a time (`KeyboardFocusArbiter` in MonoCore).
    public static func takesKeyboard(_ kind: MonoSurfaceKind) -> Bool {
        elevation(of: kind) != .ambient
    }

    /// MONO never dims the screen behind a surface: the user's work stays as
    /// it is. Only the content of a panel recedes under its own popover.
    public static func dimsWhatIsBehind(_ kind: MonoSurfaceKind) -> Bool {
        kind == .actionMenu
    }

    public static func relation(presenting new: MonoSurfaceKind, over current: MonoSurfaceKind) -> MonoSurfaceRelation {
        switch (elevation(of: new), elevation(of: current)) {
        case (.popover, .panel):
            // The actions menu belongs to the palette and to the history
            // panel; the layout picker has no secondary actions.
            return current == .layoutPicker ? .refuse : .nest
        case (.popover, _):
            return .refuse
        case (.panel, .panel):
            return .replace
        case (.panel, .popover):
            // Replacing the panel replaces what is nested in it.
            return .replace
        case (.panel, .ambient), (.ambient, _):
            return .coexist
        }
    }
}

private struct MonoRecededModifier: ViewModifier {
    let isReceded: Bool

    func body(content: Content) -> some View {
        content
            .opacity(isReceded ? 0.42 : 1)
            .allowsHitTesting(!isReceded)
            .accessibilityHidden(isReceded)
            .monoAnimation(isReceded ? .paletteOpen : .paletteClose, value: isReceded)
    }
}

private struct MonoPanelPresenceModifier: ViewModifier {
    @Environment(\.monoReduceMotion) private var reduceMotion
    let isPresented: Bool
    let distance: CGFloat

    func body(content: Content) -> some View {
        content
            .opacity(isPresented ? 1 : 0)
            // In: a few points of travel. Out: a fade where it is.
            .offset(y: isPresented || reduceMotion ? 0 : distance)
            .animation(
                (isPresented ? MonoMotion.paletteOpen : MonoMotion.paletteClose).animation(reduceMotion: reduceMotion),
                value: isPresented
            )
    }
}

public extension View {
    /// The content of a panel while a popover of the same panel is open:
    /// it fades back, stops answering the pointer and leaves the
    /// accessibility tree. This is the only "scrim" MONO has.
    func monoReceded(_ isReceded: Bool) -> some View {
        modifier(MonoRecededModifier(isReceded: isReceded))
    }

    /// Entrance and exit of a keyboard surface. The host orders its window
    /// in, then sets `isPresented`; to close, it clears `isPresented` and
    /// orders the window out after `MonoMotion.paletteClose.settlingTime`,
    /// or at once when the surface has just launched something.
    ///
    /// The surface is laid out at its final size from the first frame: it
    /// fades in and rises a few points, it never scales (it contains text).
    /// With Reduce Motion it only fades.
    func monoPanelPresence(_ isPresented: Bool, distance: CGFloat = 6) -> some View {
        modifier(MonoPanelPresenceModifier(isPresented: isPresented, distance: distance))
    }

    /// Clears `item` after `delay` seconds, with one one-shot task that is
    /// cancelled if the item changes first. For transient confirmations and
    /// contextual errors.
    func monoExpires<Item: Equatable>(_ item: Binding<Item?>, after delay: TimeInterval) -> some View {
        task(id: item.wrappedValue) {
            guard item.wrappedValue != nil else { return }
            try? await Task.sleep(for: .seconds(delay))
            if !Task.isCancelled { item.wrappedValue = nil }
        }
    }
}

// MARK: - Panel header

/// The first row of a keyboard panel that has no text field: MONO's mark,
/// what the panel is for, and what it applies to. (A palette's first row is
/// its field.)
public struct MonoPanelHeader<Trailing: View>: View {
    let title: LocalizedStringKey
    let trailing: Trailing
    @Environment(\.monoTheme) private var theme

    /// Same height as a large palette field, so a palette replaced by a
    /// picker keeps its first row where it was.
    public static var height: CGFloat { MonoPaletteFieldSize.large.height }

    public init(_ title: LocalizedStringKey, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: MonoSpacing.md) {
            MonoMarkGlyph(size: 20)
                .foregroundStyle(theme.textPrimary)
                .frame(width: 22)
            Text(title)
                .monoText(.title)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: MonoSpacing.sm)
            trailing
        }
        .padding(.horizontal, MonoSpacing.lg + 2)
        .frame(height: Self.height)
    }
}

public extension MonoPanelHeader where Trailing == EmptyView {
    init(_ title: LocalizedStringKey) {
        self.init(title) { EmptyView() }
    }
}

/// What a panel applies to: an application and its icon, a profile.
public struct MonoSubjectChip: View {
    let title: String
    let icon: NSImage?
    @Environment(\.monoTheme) private var theme

    public init(_ title: String, icon: NSImage? = nil) {
        self.title = title
        self.icon = icon
    }

    public var body: some View {
        HStack(spacing: MonoSpacing.tight) {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)
            }
            Text(verbatim: title)
                .font(MonoFont.callout.weight(.medium))
                .foregroundStyle(theme.textPrimary)
                .lineLimit(1)
        }
        .padding(.leading, icon == nil ? MonoSpacing.snug : MonoSpacing.tight)
        .padding(.trailing, MonoSpacing.snug)
        .frame(height: 24)
        .background(theme.fillSubtle, in: Capsule())
    }
}

// MARK: - Transient confirmation

/// What a transient confirmation says: "Copied", "Placed left half",
/// "Profile applied: 3 of 4".
public struct MonoConfirmation: Hashable, Sendable {
    public enum Outcome: Sendable {
        /// Everything asked for was done.
        case done
        /// Done in part. Never shown as a success.
        case partial
    }

    public let text: String
    public let outcome: Outcome

    /// - Parameter text: final text, already localised.
    public init(_ text: String, outcome: Outcome = .done) {
        self.text = text
        self.outcome = outcome
    }

    /// "Profile applied: 3 of 4". Partial unless every application was placed.
    public static func profileApplied(placed: Int, of total: Int) -> MonoConfirmation {
        MonoConfirmation(
            String(localized: "Profile applied: \(placed) of \(total)"),
            outcome: placed >= total && total > 0 ? .done : .partial
        )
    }
}

/// The mark of a transient confirmation. `done` is the inverted capsule with
/// a check, like `MonoCopiedMark`; `partial` is a caution capsule with a
/// triangle, so that a partial result never looks like a success.
public struct MonoConfirmationMark: View {
    let confirmation: MonoConfirmation
    @Environment(\.monoTheme) private var theme

    public init(_ confirmation: MonoConfirmation) {
        self.confirmation = confirmation
    }

    public var body: some View {
        let isDone = confirmation.outcome == .done
        HStack(spacing: MonoSpacing.xs) {
            Image(systemName: isDone ? "checkmark" : "exclamationmark.triangle.fill")
                .font(.system(size: MonoIconSize.micro, weight: .bold))
                .foregroundStyle(isDone ? theme.onProminentFill : theme.textColor(.caution))
                .accessibilityHidden(true)
            Text(verbatim: confirmation.text)
                .font(MonoFont.captionEmphasised)
                .monospacedDigit()
                .foregroundStyle(isDone ? theme.onProminentFill : theme.textPrimary)
                .lineLimit(1)
                .contentTransition(.identity)
        }
        .padding(.leading, MonoSpacing.tight + 1)
        .padding(.trailing, MonoSpacing.sm)
        .frame(height: 22)
        .background(isDone ? theme.prominentFill : theme.wash(.caution), in: MonoShape.capsule)
        .overlay(MonoShape.capsule.strokeBorder(theme.color(.caution).opacity(isDone ? 0 : 0.4), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

/// A confirmation that shows itself and leaves: set the binding, it clears
/// itself after `dwell`. It takes no room when empty and blocks nothing: put
/// it in the trailing slot of a palette footer, or over the bottom of a
/// surface.
///
/// It is visual. The code that performs the action also posts the
/// accessibility announcement.
public struct MonoTransientConfirmation: View {
    @Binding var confirmation: MonoConfirmation?
    let dwell: TimeInterval
    let announces: Bool

    /// - Parameter announces: speaks the confirmation to VoiceOver when it
    ///   appears. Pass false when the code that acts announces it itself.
    public init(
        _ confirmation: Binding<MonoConfirmation?>, dwell: TimeInterval = MonoTiming.confirmation,
        announces: Bool = true
    ) {
        _confirmation = confirmation
        self.dwell = dwell
        self.announces = announces
    }

    public var body: some View {
        ZStack {
            if let confirmation {
                MonoConfirmationMark(confirmation)
                    // Text: it fades and travels a few points; it never scales.
                    .transition(.monoReveal(from: .bottom, distance: 4))
                    .id(confirmation)
            }
        }
        .monoAnimation(.selection, value: confirmation)
        .onChange(of: confirmation) { _, shown in
            if announces, let shown { MonoAnnouncement.post(shown.text) }
        }
        .monoExpires($confirmation, after: dwell)
    }
}

// MARK: - Contextual error

/// A failure said next to what failed: the reason, and at most one action.
/// One line, 28 points, so that showing it under a control or in a footer
/// moves as little as possible. Not a dialog: it blocks nothing and goes
/// away with `monoExpires(_:after:)` or the next thing the user does.
///
/// In a result list, prefer `MonoResultRow(availability: .failed(…))`, which
/// says the same thing inside the row without changing its height.
public struct MonoInlineError: View {
    let reason: Text
    let actionTitle: LocalizedStringKey?
    let action: (() -> Void)?
    @Environment(\.monoTheme) private var theme

    public init(_ reason: Text, actionTitle: LocalizedStringKey? = nil, action: (() -> Void)? = nil) {
        self.reason = reason
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        let shape = MonoRadius.shape(MonoRadius.sm + 1)
        HStack(spacing: MonoSpacing.tight) {
            MonoIcon(MonoTone.critical.symbol, scale: .small)
                .foregroundStyle(theme.critical)
            reason
                .font(MonoFont.caption)
                .foregroundStyle(theme.textPrimary)
                .lineLimit(1)
                .help(reason)
            Spacer(minLength: MonoSpacing.sm)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(MonoInlineActionButtonStyle())
            }
        }
        .padding(.leading, MonoSpacing.sm)
        .padding(.trailing, action == nil ? MonoSpacing.sm : MonoSpacing.xs)
        .frame(height: 28)
        .background(theme.wash(.critical), in: shape)
        .overlay(shape.strokeBorder(theme.critical.opacity(0.35), lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}

/// A small text button that lives inside a notice or a row: 20 points high.
struct MonoInlineActionButtonStyle: ButtonStyle {
    var isDestructive = false
    var isDefault = false
    /// The keyboard is on this answer (a destructive one): drawn with the
    /// selection outline, so it does not rest on a stronger red alone.
    var isChosen = false

    func makeBody(configuration: Configuration) -> some View {
        InlineBody(
            configuration: configuration, isDestructive: isDestructive, isDefault: isDefault, isChosen: isChosen
        )
    }

    private struct InlineBody: View {
        let configuration: ButtonStyle.Configuration
        let isDestructive: Bool
        let isDefault: Bool
        let isChosen: Bool
        @Environment(\.monoTheme) private var theme

        var body: some View {
            let shape = MonoRadius.shape(MonoRadius.xs + 1)
            MonoInteractionReader(isPressed: configuration.isPressed) { state in
                configuration.label
                    .font(MonoFont.captionEmphasised)
                    .foregroundStyle(isDefault ? theme.onProminentFill : theme.textPrimary)
                    .lineLimit(1)
                    .padding(.horizontal, MonoSpacing.sm)
                    .frame(height: 20)
                    .monoPressableFill(fill(state), state, in: shape) {
                        // Destructive is a red edge and a red wash around a
                        // label in the text colour: red text on a wash
                        // computes to about 3:1 in dark, too little to read.
                        shape.strokeBorder(theme.critical.opacity(isDestructive ? 0.55 : 0), lineWidth: 1)
                        shape.strokeBorder(
                            theme.selectionStroke.opacity(isChosen ? 1 : 0), lineWidth: MonoStroke.selection
                        )
                    }
                    .monoInteractiveChrome(state, in: shape)
            }
        }

        private func fill(_ state: MonoInteractionState) -> Color {
            if isDefault { return theme.fill(.prominent, state) }
            guard isDestructive else { return theme.fill(.subtle, state) }
            let rest = isChosen ? 0.26 : theme.toneWashOpacity
            return theme.critical.opacity(state.isPressed ? 0.34 : (state.isHovered ? 0.26 : rest))
        }
    }
}

// MARK: - Destructive confirmation, in place

/// The confirmation of a destructive command, in the place of the row that
/// asked for it: same height as a two-line result row, so nothing moves.
///
/// Cancel is the default: Return cancels, Escape cancels, and so does any
/// other key or a move of the selection. Only the confirm chord (⌘↩ by
/// default) or a click on the destructive button goes through. The host
/// wires the keys; this view shows them.
public struct MonoDestructiveConfirmation: View {
    /// The two answers.
    public enum Answer: Sendable, Equatable {
        case cancel, confirm
    }

    let question: Text
    let consequence: Text?
    let symbol: String
    let confirmTitle: LocalizedStringKey
    let confirmKeys: [String]
    let cancelKeys: [String]
    let defaultAnswer: Answer
    let drawsSelection: Bool
    let onConfirm: () -> Void
    let onCancel: () -> Void
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoMetrics) private var metrics

    /// - Parameters:
    ///   - question: what will be destroyed, as a question: "Clear the
    ///     clipboard history?".
    ///   - consequence: what cannot be undone, in a few words.
    ///   - confirmTitle: the verb of the destruction ("Clear"), never "OK".
    ///   - confirmKeys, cancelKeys: the keys that give each answer, as
    ///     caps. Empty hides the caps of that answer.
    ///   - defaultAnswer: the answer the keyboard is on, for a host whose
    ///     arrows move between the two. It is the inverted button for
    ///     Cancel; for the destruction it is the red button with a full
    ///     edge and the selection outline, never an inverted red.
    ///   - drawsSelection: false (the default) in a list with the moving
    ///     highlight: the confirmation keeps the row's identifier and its
    ///     selection, and the highlight stays where it was. True draws the
    ///     selected fill itself, for a confirmation used on its own.
    public init(
        _ question: Text,
        consequence: Text? = nil,
        symbol: String = "trash",
        confirmTitle: LocalizedStringKey,
        confirmKeys: [String] = ["⌘", "↩"],
        cancelKeys: [String] = ["↩"],
        defaultAnswer: Answer = .cancel,
        drawsSelection: Bool = false,
        onConfirm: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.question = question
        self.consequence = consequence
        self.symbol = symbol
        self.confirmTitle = confirmTitle
        self.confirmKeys = confirmKeys
        self.cancelKeys = cancelKeys
        self.defaultAnswer = defaultAnswer
        self.drawsSelection = drawsSelection
        self.onConfirm = onConfirm
        self.onCancel = onCancel
    }

    public var body: some View {
        let shape = MonoRadius.shape(metrics.rowRadius)
        let side = MonoRowIcon.side(for: metrics)
        HStack(spacing: metrics.itemSpacing + 2) {
            MonoIcon(symbol, scale: metrics.density == .compact ? .small : .regular)
                .foregroundStyle(theme.critical)
                .frame(width: side, height: side)
                .background(theme.wash(.critical), in: MonoRadius.shape(MonoRadius.sm + 1))
            VStack(alignment: .leading, spacing: 1) {
                // Without its second line the question may take two: a
                // narrow palette drops the consequence, not the question.
                question
                    .font(MonoFont.bodyEmphasised)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(consequence == nil && metrics.density != .compact ? 2 : 1)
                    .fixedSize(horizontal: false, vertical: true)
                if let consequence, metrics.density != .compact {
                    consequence
                        .font(MonoFont.caption)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: MonoSpacing.sm)
            // The two answers never truncate: the question gives way.
            HStack(spacing: MonoSpacing.sm) {
                HStack(spacing: MonoSpacing.xs) {
                    Button("Cancel", action: onCancel)
                        .buttonStyle(MonoInlineActionButtonStyle(isDefault: defaultAnswer == .cancel))
                        .accessibilityAddTraits(defaultAnswer == .cancel ? .isSelected : [])
                    if !cancelKeys.isEmpty { ShortcutBadge(cancelKeys) }
                }
                HStack(spacing: MonoSpacing.xs) {
                    Button(confirmTitle, action: onConfirm)
                        .buttonStyle(MonoInlineActionButtonStyle(
                            isDestructive: true, isChosen: defaultAnswer == .confirm
                        ))
                        .accessibilityAddTraits(defaultAnswer == .confirm ? .isSelected : [])
                    if !confirmKeys.isEmpty { ShortcutBadge(confirmKeys) }
                }
            }
            .fixedSize()
        }
        .padding(.horizontal, metrics.rowPadding)
        .frame(height: metrics.density == .compact ? metrics.rowHeight : metrics.rowHeightTwoLine)
        .frame(maxWidth: .infinity, alignment: .leading)
        // This is the selected row, asking: the selected fill (drawn by the
        // list's highlight, or here) with a red edge. Red stays on the
        // edge, the glyph and the one button that destroys.
        .background(drawsSelection ? theme.fillSelected : .clear, in: shape)
        .overlay(shape.strokeBorder(theme.critical.opacity(0.55), lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}

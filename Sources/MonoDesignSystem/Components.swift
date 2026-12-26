// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

// The components MONO has had since iteration 01. Their public names and
// initialisers are unchanged; they now read the surface context and the
// density from the environment and share the interaction states of
// Interaction.swift.

// MARK: - Buttons

public enum MonoButtonKind: Sendable {
    /// The one main action of a surface.
    case primary
    case secondary
    /// No resting fill. Toolbars, inline actions.
    case quiet
    /// An action that removes or cannot be undone. The label says so; the
    /// colour only confirms it.
    case destructive
}

public struct MonoButtonStyle: ButtonStyle {
    let kind: MonoButtonKind
    let isLarge: Bool

    public init(_ kind: MonoButtonKind = .secondary, large: Bool = false) {
        self.kind = kind
        isLarge = large
    }

    public func makeBody(configuration: Configuration) -> some View {
        MonoButtonBody(configuration: configuration, kind: kind, isLarge: isLarge)
    }
}

private struct MonoButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let kind: MonoButtonKind
    let isLarge: Bool
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoMetrics) private var metrics

    var body: some View {
        let shape = MonoRadius.shape(isLarge ? MonoRadius.md : MonoRadius.sm)
        MonoInteractionReader(isPressed: configuration.isPressed) { state in
            configuration.label
                .font(isLarge ? MonoFont.bodyEmphasised : MonoFont.callout.weight(.medium))
                .foregroundStyle(foreground)
                .lineLimit(1)
                .padding(.horizontal, isLarge ? metrics.controlPadding + MonoSpacing.xs : metrics.controlPadding)
                .frame(minHeight: isLarge ? metrics.controlHeightLarge : metrics.controlHeight)
                .monoPressableFill(fill(state), state, in: shape) {
                    shape.strokeBorder(theme.critical.opacity(kind == .destructive ? 0.55 : 0), lineWidth: 1)
                }
                .monoInteractiveChrome(state, in: shape)
        }
    }

    /// Destructive is a red wash and a red edge around a label in the text
    /// colour. Red text on the neutral fill computed to 3.8:1 in dark, and
    /// to about 3:1 on a red wash: under what text needs. The label says
    /// what is destroyed; the red confirms it.
    private func fill(_ state: MonoInteractionState) -> Color {
        guard kind == .destructive, state.isEnabled else { return theme.fill(role, state) }
        return theme.critical.opacity(state.isPressed ? 0.34 : (state.isHovered ? 0.26 : theme.toneWashOpacity))
    }

    private var role: MonoFillRole {
        switch kind {
        case .primary: .prominent
        case .secondary, .destructive: .subtle
        case .quiet: .plain
        }
    }

    private var foreground: Color {
        switch kind {
        case .primary: theme.onProminentFill
        case .secondary, .quiet, .destructive: theme.textPrimary
        }
    }
}

public extension ButtonStyle where Self == MonoButtonStyle {
    static func mono(_ kind: MonoButtonKind = .secondary, large: Bool = false) -> MonoButtonStyle {
        MonoButtonStyle(kind, large: large)
    }
}

public enum MonoIconButtonSize: Sendable {
    /// 22 pt target. Inside rows and dense toolbars.
    case small
    /// 26 pt target.
    case regular
    /// 32 pt target. The main control of a tile or a header.
    case large

    var side: CGFloat {
        switch self {
        case .small: 22
        case .regular: 26
        case .large: 32
        }
    }

    var scale: MonoIconScale {
        switch self {
        case .small: .small
        case .regular: .regular
        case .large: .medium
        }
    }
}

public enum MonoIconButtonVariant: Sendable {
    /// Nothing at rest, a rounded fill on hover.
    case plain
    /// A round resting fill: a control standing alone on a surface.
    case filled
    /// A round inverted fill: the one action of a small surface, or a
    /// filled control that is on (the Island's pin while pinned).
    case prominent
}

/// A symbol-only button with a mandatory label for VoiceOver and the tooltip.
public struct MonoIconButton: View {
    let symbol: String
    let label: LocalizedStringKey
    let size: MonoIconButtonSize
    let variant: MonoIconButtonVariant
    let isActive: Bool
    let action: () -> Void

    /// - Parameter isActive: the button stands for something that is on
    ///   (a pinned panel, an enabled filter). Drawn selected and announced so.
    public init(
        symbol: String,
        label: LocalizedStringKey,
        size: MonoIconButtonSize = .regular,
        variant: MonoIconButtonVariant = .plain,
        isActive: Bool = false,
        action: @escaping () -> Void
    ) {
        self.symbol = symbol
        self.label = label
        self.size = size
        self.variant = variant
        self.isActive = isActive
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            MonoIcon(symbol, scale: size.scale)
                // On is the filled glyph, as in a macOS toolbar: a shape, not
                // only a shade.
                .symbolVariant(isActive ? .fill : .none)
                .frame(width: size.side, height: size.side)
        }
        .buttonStyle(MonoIconButtonStyle(variant: variant, isActive: isActive))
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

private struct MonoIconButtonStyle: ButtonStyle {
    let variant: MonoIconButtonVariant
    let isActive: Bool

    func makeBody(configuration: Configuration) -> some View {
        IconBody(configuration: configuration, variant: variant, isActive: isActive)
    }

    private struct IconBody: View {
        let configuration: ButtonStyle.Configuration
        let variant: MonoIconButtonVariant
        let isActive: Bool
        @Environment(\.monoTheme) private var theme

        var body: some View {
            let shape: MonoShape = variant == .plain ? .rounded(MonoRadius.sm) : .circle
            MonoInteractionReader(isPressed: configuration.isPressed, isSelected: isActive) { state in
                configuration.label
                    .modifier(MonoGlyphTint(color: foreground(state)))
                    .monoPressableFill(theme.fill(role, state), state, in: shape, pressScale: MonoPressScale.icon)
                    .monoInteractiveChrome(state, in: shape)
            }
        }

        private var role: MonoFillRole {
            switch variant {
            case .plain: .plain
            case .filled: .subtle
            case .prominent: .prominent
            }
        }

        private func foreground(_ state: MonoInteractionState) -> Color {
            if variant == .prominent { return theme.onProminentFill }
            return state.isHovered || state.isSelected ? theme.textPrimary : theme.textSecondary
        }
    }
}

// MARK: - Toggles and segmented controls

/// The native switch, sized and tinted for MONO. Always pair with a visible
/// label in the surrounding row; `label` is what VoiceOver reads.
public struct MonoToggle: View {
    let label: LocalizedStringKey
    @Binding var isOn: Bool

    public init(_ label: LocalizedStringKey, isOn: Binding<Bool>) {
        self.label = label
        _isOn = isOn
    }

    public var body: some View {
        Toggle(label, isOn: $isOn)
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
    }
}

/// The native segmented control for a small set of mutually exclusive options.
public struct MonoSegmentedControl<Value: Hashable>: View {
    let label: LocalizedStringKey
    let options: [(value: Value, title: LocalizedStringKey)]
    @Binding var selection: Value

    public init(
        _ label: LocalizedStringKey,
        selection: Binding<Value>,
        options: [(value: Value, title: LocalizedStringKey)]
    ) {
        self.label = label
        self.options = options
        _selection = selection
    }

    public var body: some View {
        Picker(label, selection: $selection) {
            ForEach(options, id: \.value) { option in
                Text(option.title).tag(option.value)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

// MARK: - Settings rows

/// One line of a settings form: what it is, optionally why, and its control.
/// Designed to sit inside a grouped `Form` section or a `MonoSection`.
public struct SettingsRow<Trailing: View>: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey?
    let symbol: String?
    let trailing: Trailing
    /// `nil`: decided by what the row holds (see `separatesControls`).
    var keepsControlsSeparate: Bool?
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoMetrics) private var metrics

    /// A row with trailing content keeps it apart from its texts: the
    /// content is a switch, a menu or a button in every pane, and a row
    /// merged into one element may leave it out of reach or unread
    /// (QA-U5, QA3-74). A row with no trailing content is one element.
    private var separatesControls: Bool {
        keepsControlsSeparate ?? (Trailing.self != EmptyView.self)
    }

    public init(
        _ title: LocalizedStringKey,
        subtitle: LocalizedStringKey? = nil,
        symbol: String? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(alignment: .center, spacing: MonoSpacing.md) {
            if let symbol {
                MonoIcon(symbol, scale: .regular)
                    .foregroundStyle(theme.textSecondary)
                    .frame(width: 20)
            }
            VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                Text(title).font(MonoFont.body).foregroundStyle(theme.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(MonoFont.caption)
                        .foregroundStyle(theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: separatesControls ? .combine : .contain)
            Spacer(minLength: MonoSpacing.lg)
            trailing
        }
        .accessibilityElement(children: separatesControls ? .contain : .combine)
    }

    /// The texts are one element and each control of the trailing content
    /// stays its own. This is what a row with trailing content does by
    /// default; `separateControls(false)` makes the whole row one element,
    /// for a trailing content that is only a value to read
    /// (`SettingsValueRow`). Give each control a label that names the row.
    public func separateControls(_ separate: Bool = true) -> SettingsRow {
        var copy = self
        copy.keepsControlsSeparate = separate
        return copy
    }
}

public extension SettingsRow where Trailing == EmptyView {
    init(_ title: LocalizedStringKey, subtitle: LocalizedStringKey? = nil, symbol: String? = nil) {
        self.init(title, subtitle: subtitle, symbol: symbol) { EmptyView() }
    }
}

/// A read-only value in a settings form (version, path, identifier).
public struct SettingsValueRow: View {
    let title: LocalizedStringKey
    let value: String
    let isTechnical: Bool
    @Environment(\.monoTheme) private var theme

    public init(_ title: LocalizedStringKey, value: String, technical: Bool = false) {
        self.title = title
        self.value = value
        isTechnical = technical
    }

    public var body: some View {
        SettingsRow(title) {
            Text(value)
                .font(isTechnical ? MonoFont.mono : MonoFont.body)
                .foregroundStyle(theme.textSecondary)
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        // A title and its value: read together.
        .separateControls(false)
    }
}

// MARK: - Sidebar

public struct SidebarItem: View {
    let title: LocalizedStringKey
    let symbol: String
    let isDimmed: Bool
    let count: Int?

    /// - Parameters:
    ///   - isDimmed: for destinations that exist but are not available yet.
    ///   - count: a number shown at the trailing edge (items, pending things).
    public init(_ title: LocalizedStringKey, symbol: String, isDimmed: Bool = false, count: Int? = nil) {
        self.title = title
        self.symbol = symbol
        self.isDimmed = isDimmed
        self.count = count
    }

    public var body: some View {
        HStack(spacing: 0) {
            Label {
                Text(title).font(MonoFont.body)
            } icon: {
                Image(systemName: symbol)
                    .font(.system(size: MonoIconSize.regular, weight: .regular))
                    .frame(width: 18)
            }
            .opacity(isDimmed ? 0.5 : 1)
            if let count {
                Spacer(minLength: MonoSpacing.sm)
                MonoCountBadge(count)
            }
        }
    }
}

// MARK: - Search field

public struct MonoSearchField: View {
    let prompt: LocalizedStringKey
    @Binding var text: String
    @FocusState private var isFocused: Bool
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoMetrics) private var metrics
    @Environment(\.monoInteractionOverride) private var override
    @Environment(\.isEnabled) private var isEnabled

    public init(_ prompt: LocalizedStringKey = "Search", text: Binding<String>) {
        self.prompt = prompt
        _text = text
    }

    public var body: some View {
        let shape = MonoRadius.shape(MonoRadius.sm + 1)
        let isRinged = isEnabled && (isFocused || override.contains(.focused))
        HStack(spacing: MonoSpacing.tight) {
            MonoIcon("magnifyingglass", scale: .small)
                .foregroundStyle(isRinged ? theme.textPrimary : theme.textSecondary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(MonoFont.body)
                .foregroundStyle(theme.textPrimary)
                .focused($isFocused)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    MonoIcon("xmark.circle.fill", scale: .small)
                        .foregroundStyle(theme.textSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, MonoSpacing.sm - 1)
        .frame(height: metrics.controlHeight + 4)
        .background(isRinged ? theme.fillHover : theme.fillSubtle, in: shape)
        .overlay(shape.strokeBorder(theme.hairline, lineWidth: 1))
        .monoFocusRing(isRinged, in: shape)
        .contentShape(shape)
        .onTapGesture { isFocused = true }
        .monoDisabledAppearance(!isEnabled)
    }
}

// MARK: - States

/// Nothing to show yet, for a whole pane. One symbol, one sentence, at most
/// one action. Inside a tile or a widget, use `MonoStateView` instead.
public struct EmptyStateView: View {
    let symbol: String
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    let actionTitle: LocalizedStringKey?
    let action: (() -> Void)?
    @Environment(\.monoTheme) private var theme

    public init(
        symbol: String,
        title: LocalizedStringKey,
        message: LocalizedStringKey,
        actionTitle: LocalizedStringKey? = nil,
        action: (() -> Void)? = nil
    ) {
        self.symbol = symbol
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        VStack(spacing: MonoSpacing.lg) {
            MonoIcon(symbol, scale: .hero)
                .foregroundStyle(theme.textTertiary)
            VStack(spacing: MonoSpacing.tight) {
                Text(title).font(MonoFont.title).foregroundStyle(theme.textPrimary)
                Text(message)
                    .font(MonoFont.body)
                    .foregroundStyle(theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.mono(.secondary, large: true))
                    .padding(.top, MonoSpacing.xs)
            }
        }
        .frame(maxWidth: 340)
        .padding(MonoSpacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Something went wrong and the user can see what and, if possible, retry.
public struct ErrorStateView: View {
    let title: LocalizedStringKey
    let message: String
    let retryTitle: LocalizedStringKey?
    let retry: (() -> Void)?
    @Environment(\.monoTheme) private var theme

    public init(
        title: LocalizedStringKey,
        message: String,
        retryTitle: LocalizedStringKey? = nil,
        retry: (() -> Void)? = nil
    ) {
        self.title = title
        self.message = message
        self.retryTitle = retryTitle
        self.retry = retry
    }

    public var body: some View {
        HStack(alignment: .top, spacing: MonoSpacing.md) {
            MonoIcon(MonoTone.critical.symbol, scale: .regular)
                .foregroundStyle(theme.critical)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                Text(title).font(MonoFont.headline).foregroundStyle(theme.textPrimary)
                // Looked up as a key: a failure whose text is one of MONO's
                // own sentences is shown in the interface language (QA3-09).
                // Anything else (a system error) is shown as it came.
                Text(verbatim: Bundle.main.localizedString(forKey: message, value: message, table: nil))
                    .font(MonoFont.caption)
                    .foregroundStyle(theme.textPrimary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // The words are one element; the button stays a button (QA-U5).
            .accessibilityElement(children: .combine)
            Spacer(minLength: MonoSpacing.md)
            if let retryTitle, let retry {
                Button(retryTitle, action: retry).buttonStyle(.mono(.secondary))
            }
        }
        .accessibilityElement(children: .contain)
    }
}

public enum MonoStatusKind: Sendable {
    case positive, warning, critical, neutral

    public var tone: MonoTone {
        switch self {
        case .positive: .positive
        case .warning: .caution
        case .critical: .critical
        case .neutral: .neutral
        }
    }
}

/// A small status indicator. Never the only carrier of meaning: always
/// accompanied by text.
public struct StatusDot: View {
    let tone: MonoTone
    @Environment(\.monoTheme) private var theme

    public init(_ kind: MonoStatusKind) { tone = kind.tone }

    public init(tone: MonoTone) { self.tone = tone }

    public var body: some View {
        Circle()
            .fill(theme.color(tone, neutral: theme.textTertiary))
            .frame(width: 7, height: 7)
            .accessibilityHidden(true)
    }
}

/// A quiet label for a state such as "In development".
public struct MonoTag: View {
    let text: LocalizedStringKey
    let symbol: String?
    @Environment(\.monoTheme) private var theme

    public init(_ text: LocalizedStringKey, symbol: String? = nil) {
        self.text = text
        self.symbol = symbol
    }

    public var body: some View {
        HStack(spacing: MonoSpacing.xs) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: MonoIconSize.micro, weight: .semibold))
                    .accessibilityHidden(true)
            }
            Text(text).font(MonoFont.captionEmphasised)
        }
        .foregroundStyle(theme.textSecondary)
        .padding(.horizontal, MonoSpacing.tight + 1)
        .frame(height: 18)
        .background(theme.fillSubtle, in: Capsule())
    }
}

public enum MonoPermissionDisplayState: Sendable {
    case granted
    case denied
    case notGranted
    case notDetermined

    var kind: MonoStatusKind {
        switch self {
        case .granted: .positive
        case .denied: .critical
        case .notGranted, .notDetermined: .neutral
        }
    }

    var label: LocalizedStringKey {
        switch self {
        case .granted: "Granted"
        case .denied: "Denied"
        case .notGranted: "Not granted"
        case .notDetermined: "Not requested"
        }
    }

    /// The glyph that says the same thing as the colour.
    var symbol: String {
        switch self {
        case .granted: "checkmark"
        case .denied: "xmark"
        case .notGranted: "minus"
        case .notDetermined: "questionmark"
        }
    }
}

/// A permission: its real state, why it matters, and where to change it.
public struct PermissionStateRow: View {
    let title: LocalizedStringKey
    let rationale: LocalizedStringKey
    let symbol: String
    let state: MonoPermissionDisplayState
    let actionTitle: LocalizedStringKey
    let action: () -> Void
    @Environment(\.monoTheme) private var theme

    public init(
        title: LocalizedStringKey,
        rationale: LocalizedStringKey,
        symbol: String,
        state: MonoPermissionDisplayState,
        actionTitle: LocalizedStringKey = "Open System Settings",
        action: @escaping () -> Void
    ) {
        self.title = title
        self.rationale = rationale
        self.symbol = symbol
        self.state = state
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        HStack(alignment: .top, spacing: MonoSpacing.md) {
            MonoIcon(symbol, scale: .regular)
                .foregroundStyle(theme.textSecondary)
                .frame(width: 20)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: MonoSpacing.xs) {
                HStack(spacing: MonoSpacing.sm) {
                    Text(title).font(MonoFont.body).foregroundStyle(theme.textPrimary)
                    MonoStatusPill(state.label, tone: state.kind.tone, symbol: state.symbol)
                }
                Text(rationale)
                    .font(MonoFont.caption)
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: MonoSpacing.md)
            Button(actionTitle, action: action)
                .buttonStyle(.mono(.secondary))
                // Four of these on one pane read alike: name the permission
                // the button is for (QA3-15).
                .accessibilityLabel(Text("\(Text(actionTitle)), \(Text(title))"))
        }
    }
}

// MARK: - Keyboard shortcut badge

/// Key caps for a shortcut, e.g. ⌃ ⌥ I. Pass the glyphs in display order.
public struct ShortcutBadge: View {
    let symbols: [String]
    let onDark: Bool
    @Environment(\.monoTheme) private var environmentTheme

    /// - Parameter onDark: forces the Island colours. Prefer setting
    ///   `monoSurfaceContext(.island)` on the surface, which this view follows.
    public init(_ symbols: [String], onDark: Bool = false) {
        self.symbols = symbols
        self.onDark = onDark
    }

    public var body: some View {
        let theme = onDark ? MonoTheme.island : environmentTheme
        HStack(spacing: 3) {
            ForEach(Array(symbols.enumerated()), id: \.offset) { _, symbol in
                Text(symbol)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(theme.textSecondary)
                    .frame(minWidth: 11)
                    .padding(.horizontal, MonoSpacing.xs)
                    .frame(height: 19)
                    .background(theme.fillSubtle, in: MonoRadius.shape(MonoRadius.xs + 1))
                    .overlay(MonoRadius.shape(MonoRadius.xs + 1).strokeBorder(theme.hairline, lineWidth: 1))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: Self.spokenLabel(for: symbols)))
    }

    /// The keys as words: "Control Option Left Arrow". A screen reader has
    /// no dependable name for ⌃ or ⌥ (QA3-78). English keys; a key that is
    /// already a word or a letter is read as it is.
    public nonisolated static func spokenLabel(
        for symbols: [String],
        localize: (String) -> String = { Bundle.main.localizedString(forKey: $0, value: nil, table: nil) }
    ) -> String {
        symbols.map { symbol in keyNames[symbol].map(localize) ?? symbol }.joined(separator: " ")
    }

    /// Names of the glyphs MONO shows on key caps.
    public nonisolated static let keyNames: [String: String] = [
        // "Command" and "Delete" alone are a module and an action in the
        // strings table: the keys have names of their own.
        "⌃": "Control", "⌥": "Option", "⇧": "Shift", "⌘": "Command key",
        "↩": "Return", "⌤": "Enter", "⎋": "Escape", "esc": "Escape", "⇥": "Tab", "⌫": "Delete key",
        "⌦": "Forward Delete", "←": "Left Arrow", "→": "Right Arrow", "↑": "Up Arrow", "↓": "Down Arrow",
        "⇞": "Page Up", "⇟": "Page Down", "↖": "Home", "↘": "End", "␣": "Space", "Space": "Space",
    ]
}

// MARK: - Floating panel surface

/// The SwiftUI side of a floating panel: material, shape and shadow in one place.
public struct FloatingPanelSurface<Content: View>: View {
    let radius: CGFloat
    let content: Content

    public init(radius: CGFloat = MonoRadius.xl, @ViewBuilder content: () -> Content) {
        self.radius = radius
        self.content = content()
    }

    public var body: some View {
        content
            .monoSurface(.floating, radius: radius)
            .monoShadow(.floating)
    }
}

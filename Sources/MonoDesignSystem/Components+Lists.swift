// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

// Rows and the small labels that live in and around them: list rows, chips,
// pills, badges, key hints, the reorderable row, time text, colour swatches
// and the transient confirmation mark.

// MARK: - List row

/// A symbol in a quiet rounded square: the leading mark of a row when the
/// item has no image of its own.
public struct MonoRowIcon: View {
    let symbol: String
    let tone: MonoTone
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoMetrics) private var metrics

    public init(_ symbol: String, tone: MonoTone = .neutral) {
        self.symbol = symbol
        self.tone = tone
    }

    public var body: some View {
        let side = MonoRowIcon.side(for: metrics)
        MonoIcon(symbol, scale: metrics.density == .compact ? .small : .regular)
            .foregroundStyle(theme.color(tone, neutral: theme.textSecondary))
            .frame(width: side, height: side)
            .background(theme.fillSubtle, in: MonoRadius.shape(metrics.density == .compact ? MonoRadius.xs + 1 : MonoRadius.sm + 1))
    }

    /// Side of the leading mark of a row at a density. Size thumbnails with
    /// it (`MonoArtwork(image:size:)`) so icons and images share a column.
    public static func side(for metrics: MonoMetrics) -> CGFloat {
        metrics.density == .compact ? 20 : metrics.rowLeadingSize
    }
}

/// A row of a history or result list: leading icon or thumbnail, title,
/// subtitle, trailing metadata, favourite marker.
///
/// At compact density the row is one line (the subtitle follows the title);
/// at regular and comfortable density the subtitle sits under the title.
///
/// `isSelected` is the list's selection. `isFocused` is the keyboard cursor,
/// for lists driven by arrow keys while the text focus stays in a search
/// field: it draws the focus ring. With an `action` the row is a button and
/// also reacts to hover and press.
public struct MonoListRow<Leading: View, Trailing: View>: View {
    let title: Text
    let subtitle: Text?
    let metadata: Text?
    let isFavourite: Bool
    let isSelected: Bool
    let isFocused: Bool
    let action: (() -> Void)?
    let leading: Leading
    let trailing: Trailing
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoMetrics) private var metrics

    public init(
        title: Text,
        subtitle: Text? = nil,
        metadata: Text? = nil,
        isFavourite: Bool = false,
        isSelected: Bool = false,
        isFocused: Bool = false,
        action: (() -> Void)? = nil,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.metadata = metadata
        self.isFavourite = isFavourite
        self.isSelected = isSelected
        self.isFocused = isFocused
        self.action = action
        self.leading = leading()
        self.trailing = trailing()
    }

    public var body: some View {
        let shape = MonoRadius.shape(metrics.rowRadius)
        if let action {
            Button(action: action) { row }
                .buttonStyle(MonoListRowButtonStyle(isSelected: isSelected, isFocused: isFocused, shape: shape))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
        } else {
            row
                .background(isSelected ? theme.fillSelected : .clear, in: shape)
                .monoFocusRing(isFocused, in: shape)
                .monoAnimation(.selection, value: isSelected)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }

    private var isOneLine: Bool { metrics.density == .compact || subtitle == nil }

    private var row: some View {
        HStack(spacing: metrics.itemSpacing + 2) {
            leading
            if metrics.density == .compact {
                title
                    .font(MonoFont.body)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                    .layoutPriority(1)
                if let subtitle {
                    subtitle
                        .font(MonoFont.caption)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                }
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    title
                        .font(MonoFont.body)
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                    if let subtitle {
                        subtitle
                            .font(MonoFont.caption)
                            .foregroundStyle(theme.textSecondary)
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: MonoSpacing.sm)
            if isFavourite {
                Image(systemName: "star.fill")
                    .font(.system(size: MonoIconSize.micro, weight: .semibold))
                    .foregroundStyle(theme.textSecondary)
                    .accessibilityLabel("Favourite")
            }
            if let metadata {
                metadata
                    .font(MonoFont.metric(size: 11, weight: .regular))
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
            }
            trailing
        }
        .padding(.horizontal, metrics.rowPadding)
        .frame(minHeight: isOneLine ? metrics.rowHeight : metrics.rowHeightTwoLine)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

public extension MonoListRow where Trailing == EmptyView {
    init(
        title: Text,
        subtitle: Text? = nil,
        metadata: Text? = nil,
        isFavourite: Bool = false,
        isSelected: Bool = false,
        isFocused: Bool = false,
        action: (() -> Void)? = nil,
        @ViewBuilder leading: () -> Leading
    ) {
        self.init(
            title: title, subtitle: subtitle, metadata: metadata,
            isFavourite: isFavourite, isSelected: isSelected, isFocused: isFocused,
            action: action, leading: leading
        ) { EmptyView() }
    }
}

public extension MonoListRow where Leading == EmptyView, Trailing == EmptyView {
    init(
        title: Text,
        subtitle: Text? = nil,
        metadata: Text? = nil,
        isFavourite: Bool = false,
        isSelected: Bool = false,
        isFocused: Bool = false,
        action: (() -> Void)? = nil
    ) {
        self.init(
            title: title, subtitle: subtitle, metadata: metadata,
            isFavourite: isFavourite, isSelected: isSelected, isFocused: isFocused,
            action: action, leading: { EmptyView() }, trailing: { EmptyView() }
        )
    }
}

private struct MonoListRowButtonStyle: ButtonStyle {
    let isSelected: Bool
    let isFocused: Bool
    let shape: RoundedRectangle

    func makeBody(configuration: Configuration) -> some View {
        RowBody(configuration: configuration, isSelected: isSelected, isFocused: isFocused, shape: shape)
    }

    private struct RowBody: View {
        let configuration: ButtonStyle.Configuration
        let isSelected: Bool
        let isFocused: Bool
        let shape: RoundedRectangle
        @Environment(\.monoTheme) private var theme

        var body: some View {
            MonoInteractionReader(
                isPressed: configuration.isPressed, isSelected: isSelected, isFocused: isFocused
            ) { state in
                configuration.label
                    .monoPressableFill(
                        theme.fill(.plain, state), state, in: shape, pressScale: MonoPressScale.surface
                    )
                    .monoInteractiveChrome(state, in: shape)
            }
        }
    }
}

// MARK: - Chip

/// A selectable pill: a filter above a list, a choice among a few. Selected
/// is the inverted fill, so it reads without relying on a shade of grey.
public struct MonoChip: View {
    let title: LocalizedStringKey
    let symbol: String?
    let count: Int?
    let isSelected: Bool
    let action: () -> Void
    @Environment(\.monoMetrics) private var metrics

    public init(
        _ title: LocalizedStringKey,
        symbol: String? = nil,
        count: Int? = nil,
        isSelected: Bool,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.symbol = symbol
        self.count = count
        self.isSelected = isSelected
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: MonoSpacing.xs + 1) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: MonoIconSize.small, weight: .semibold))
                        .accessibilityHidden(true)
                }
                Text(title).font(MonoFont.callout.weight(.medium))
                if let count {
                    Text(verbatim: "\(count)")
                        .font(MonoFont.metric(size: 11, weight: .medium))
                        .opacity(0.62)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, metrics.controlPadding - 1)
            .frame(height: metrics.controlHeight)
        }
        .buttonStyle(MonoChipButtonStyle(isSelected: isSelected))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct MonoChipButtonStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        ChipBody(configuration: configuration, isSelected: isSelected)
    }

    private struct ChipBody: View {
        let configuration: ButtonStyle.Configuration
        let isSelected: Bool
        @Environment(\.monoTheme) private var theme

        var body: some View {
            // Selection is the inverted fill itself, so the state handed to
            // the fill carries hover and press only.
            MonoInteractionReader(isPressed: configuration.isPressed) { state in
                configuration.label
                    .foregroundStyle(isSelected ? theme.onProminentFill : theme.textPrimary)
                    .monoPressableFill(
                        theme.fill(isSelected ? .prominent : .subtle, state), state, in: MonoShape.capsule
                    )
                    .monoInteractiveChrome(state, in: MonoShape.capsule)
                    .monoAnimation(.selection, value: isSelected)
            }
        }
    }
}

// MARK: - Status pill, count badge, key hint

/// A state in one word with its tone: "Running", "Denied", "Low". The glyph
/// or the dot carries the tone, the word carries the meaning.
public struct MonoStatusPill: View {
    let text: Text
    let tone: MonoTone
    let symbol: String?
    @Environment(\.monoTheme) private var theme

    /// - Parameter symbol: a glyph that says the same as the tone
    ///   ("checkmark", "xmark"). Without one the pill shows a dot.
    public init(_ text: LocalizedStringKey, tone: MonoTone = .neutral, symbol: String? = nil) {
        self.text = Text(text)
        self.tone = tone
        self.symbol = symbol
    }

    /// For text that is already final: a countdown, a formatted value.
    public init(verbatim text: String, tone: MonoTone = .neutral, symbol: String? = nil) {
        self.text = Text(verbatim: text)
        self.tone = tone
        self.symbol = symbol
    }

    public var body: some View {
        HStack(spacing: MonoSpacing.xs) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: MonoIconSize.micro, weight: .bold))
                    .foregroundStyle(theme.textColor(tone, neutral: theme.textSecondary))
                    .accessibilityHidden(true)
            } else {
                Circle()
                    .fill(theme.color(tone, neutral: theme.textTertiary))
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
            }
            text
                .font(MonoFont.captionEmphasised)
                .monospacedDigit()
                .foregroundStyle(tone == .neutral ? theme.textSecondary : theme.textPrimary)
                .lineLimit(1)
        }
        .padding(.leading, MonoSpacing.tight)
        .padding(.trailing, MonoSpacing.tight + 2)
        .frame(height: 20)
        .background(theme.wash(tone), in: Capsule())
    }
}

/// A count next to a label: unread items, results, pending things.
public struct MonoCountBadge: View {
    let count: Int
    let maximum: Int
    let isProminent: Bool
    @Environment(\.monoTheme) private var theme

    /// - Parameters:
    ///   - maximum: larger counts are shown as "99+".
    ///   - isProminent: inverted fill, for the one count that needs attention.
    public init(_ count: Int, maximum: Int = 99, isProminent: Bool = false) {
        self.count = count
        self.maximum = maximum
        self.isProminent = isProminent
    }

    public var body: some View {
        Text(verbatim: count > maximum ? "\(maximum)+" : "\(count)")
            .font(.system(size: 10, weight: .semibold).monospacedDigit())
            // Primary, not secondary: a count is read, and on the fill of a
            // tile that is hovered or pressed the secondary colour fell to
            // 3.4:1 (QA3-10).
            .foregroundStyle(isProminent ? theme.onProminentFill : theme.textPrimary)
            .padding(.horizontal, 5)
            .frame(minWidth: 16, minHeight: 16)
            .background(isProminent ? theme.prominentFill : theme.fillHover, in: Capsule())
            .accessibilityLabel(Text(verbatim: "\(count)"))
    }
}

/// Keys and what they do, for the footer of a palette or a panel: ↩ Open.
public struct MonoKeyHint: View {
    let keys: [String]
    let label: LocalizedStringKey

    public init(_ keys: [String], label: LocalizedStringKey) {
        self.keys = keys
        self.label = label
    }

    public var body: some View {
        HStack(spacing: MonoSpacing.tight) {
            ShortcutBadge(keys)
            Text(label).monoText(.caption, .secondary).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Reorderable row

/// The grip of a row that can be dragged to a new position.
public struct MonoDragHandle: View {
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoInteractionOverride) private var override
    @ViewState private var isHovered = false

    public init() {}

    public var body: some View {
        let isLit = isHovered || override.contains(.hovered)
        Image(systemName: "line.3.horizontal")
            .font(.system(size: MonoIconSize.small, weight: .medium))
            .foregroundStyle(isLit ? theme.textSecondary : theme.textTertiary)
            .frame(width: 16, height: 22)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .monoAnimation(.hover, value: isLit)
            .accessibilityHidden(true)
    }
}

/// One entry of an ordered list the user arranges, such as the widgets of the
/// Island: a grip, what it is, and whether it is on.
///
/// The row draws the affordance and the lifted state; the list that owns the
/// rows moves them (`onMove`, or a drag gesture that sets `isLifted`) and
/// animates the others with `MonoMotion.layout`.
public struct MonoReorderableRow<Accessory: View>: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey?
    let symbol: String
    @Binding var isOn: Bool
    let isLifted: Bool
    let accessory: Accessory
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoMetrics) private var metrics

    /// - Parameter accessory: controls placed before the switch, such as the
    ///   arrows that move the row for people who do not drag.
    public init(
        _ title: LocalizedStringKey,
        subtitle: LocalizedStringKey? = nil,
        symbol: String,
        isOn: Binding<Bool>,
        isLifted: Bool = false,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        _isOn = isOn
        self.isLifted = isLifted
        self.accessory = accessory()
    }

    public var body: some View {
        let shape = MonoRadius.shape(metrics.rowRadius)
        HStack(spacing: metrics.itemSpacing) {
            MonoDragHandle()
            MonoIcon(symbol, scale: .regular)
                .foregroundStyle(isOn ? theme.textPrimary : theme.textTertiary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(MonoFont.body)
                    .foregroundStyle(isOn ? theme.textPrimary : theme.textSecondary)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(MonoFont.caption)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: MonoSpacing.sm)
            accessory
            MonoToggle(title, isOn: $isOn)
        }
        .padding(.leading, metrics.rowPadding - 4)
        .padding(.trailing, metrics.rowPadding)
        .frame(minHeight: subtitle == nil ? metrics.rowHeight : metrics.rowHeightTwoLine)
        // Lifted is a surface, an edge and a shadow. The row does not scale:
        // its text would be drawn again at every size on the way.
        .background(isLifted ? theme.surfaceLifted : .clear, in: shape)
        .overlay(shape.strokeBorder(theme.hairline, lineWidth: 1).opacity(isLifted ? 1 : 0))
        .shadow(color: .black.opacity(isLifted ? 0.24 : 0), radius: 10, x: 0, y: 4)
        .zIndex(isLifted ? 1 : 0)
        .monoAnimation(.feedback, value: isLifted)
    }

}

/// Measurements of `MonoReorderableRow` that its list needs.
public enum MonoReorderableRowLayout {
    /// Where the title starts, for the `MonoSeparator(inset:)` between rows.
    public static func textInset(for metrics: MonoMetrics) -> CGFloat {
        (metrics.rowPadding - 4) + 16 + metrics.itemSpacing + 20 + metrics.itemSpacing
    }
}

public extension MonoReorderableRow where Accessory == EmptyView {
    init(
        _ title: LocalizedStringKey,
        subtitle: LocalizedStringKey? = nil,
        symbol: String,
        isOn: Binding<Bool>,
        isLifted: Bool = false
    ) {
        self.init(title, subtitle: subtitle, symbol: symbol, isOn: isOn, isLifted: isLifted) { EmptyView() }
    }
}

// MARK: - Time text

/// Time as MONO writes it: tabular digits, quiet by default, and kept current
/// by the system rather than by a timer of ours.
public struct MonoTimeText: View {
    public enum Kind: Equatable, Sendable {
        /// Counts down to a date: "12:04". Shows zero once the date has passed.
        case countdown(to: Date)
        /// Counts up from a date: "0:42".
        case elapsed(since: Date)
        /// Distance to a date in words: "5 min ago", "in 2 hr". Redrawn once
        /// a minute.
        case relative(to: Date)
        /// A fixed length, such as a track position: "3:07".
        case duration(TimeInterval)
    }

    let kind: Kind
    let style: MonoTextStyle
    let color: MonoTextColor

    public init(_ kind: Kind, style: MonoTextStyle = .metricMicro, color: MonoTextColor = .secondary) {
        self.kind = kind
        self.style = style
        self.color = color
    }

    public var body: some View {
        if case .relative(let date) = kind {
            // In words, a minute is the finest grain worth drawing: the text
            // is laid out again once a minute, not once a second.
            TimelineView(.everyMinute) { context in
                Text(verbatim: Self.relative(date, to: context.date))
                    .monoText(style, color)
                    .lineLimit(1)
            }
        } else {
            text.monoText(style, color).lineLimit(1)
        }
    }

    /// "5 min. ago", "in 2 hr.". Under a minute reads as the system's "now".
    public static func relative(_ date: Date, to now: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        // "2 min. ago", "il y a 2 min": short, and still a phrase in every
        // language (the abbreviated style gives "-2 min" in French).
        formatter.unitsStyle = .short
        // "now" rather than "in 0 sec.".
        formatter.dateTimeStyle = .named
        formatter.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        // Whole minutes, so the label does not start with seconds.
        let seconds = (date.timeIntervalSince(now) / 60).rounded(.towardZero) * 60
        return formatter.localizedString(fromTimeInterval: seconds)
    }

    private var text: Text {
        switch kind {
        case .countdown(let date):
            let now = Date.now
            return Text(timerInterval: now...max(date, now), countsDown: true)
        case .elapsed(let date):
            return Text(date, style: .timer)
        case .relative(let date):
            return Text(verbatim: Self.relative(date, to: .now))
        case .duration(let seconds):
            return Text(verbatim: Self.clock(seconds))
        }
    }

    /// "3:07", "1:02:45". Negative and non-finite values read as "0:00".
    ///
    /// Total: any `Double` gives a text. Durations reach this function from
    /// player notifications, which any local process can post, and
    /// `Int(_:)` traps on a value that does not fit. Anything beyond
    /// `longestClock` is shown as that bound.
    public static func clock(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(min(seconds, longestClock).rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let rest = total % 60
        let padded = rest < 10 ? "0\(rest)" : "\(rest)"
        if hours > 0 {
            return "\(hours):" + (minutes < 10 ? "0\(minutes)" : "\(minutes)") + ":" + padded
        }
        return "\(minutes):" + padded
    }
}

extension MonoTimeText {
    /// 9 999 hours: far beyond any track or timer, far below `Int.max`.
    static let longestClock: TimeInterval = 9_999 * 3_600 + 59 * 60 + 59
}

// MARK: - Colour swatch

/// A colour and its value: what a copied colour looks like in a list. The
/// outline keeps white, black and anything close to the canvas visible.
public struct MonoColorSwatch: View {
    let color: Color
    let hex: String
    let size: CGFloat
    let showsValue: Bool
    @Environment(\.monoTheme) private var theme

    /// - Parameter hex: the value as text ("#1C1C1E"). Shown in SF Mono.
    public init(color: Color, hex: String, size: CGFloat = 20, showsValue: Bool = true) {
        self.color = color
        self.hex = hex
        self.size = size
        self.showsValue = showsValue
    }

    /// Builds the swatch from "#RRGGBB" or "#RRGGBBAA". Fails when the text
    /// is not a colour.
    public init?(hex: String, size: CGFloat = 20, showsValue: Bool = true) {
        guard let color = Color(monoHex: hex) else { return nil }
        self.init(color: color, hex: hex, size: size, showsValue: showsValue)
    }

    public var body: some View {
        let shape = MonoRadius.shape(min(max((size * 0.28).rounded(), 3), 8))
        HStack(spacing: MonoSpacing.sm) {
            shape
                .fill(color)
                .frame(width: size, height: size)
                .overlay(shape.strokeBorder(theme.textPrimary.opacity(0.22), lineWidth: 1))
            if showsValue {
                Text(verbatim: hex.uppercased())
                    .font(size >= 28 ? MonoFont.mono : MonoFont.monoSmall)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: hex.uppercased()))
    }
}

public extension Color {
    /// A colour from "#RGB", "#RRGGBB" or "#RRGGBBAA" (the "#" is optional).
    init?(monoHex text: String) {
        var digits = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if digits.hasPrefix("#") { digits.removeFirst() }
        // Checked byte by byte: `UInt64(_:radix:)` alone would also take a
        // leading "+" or "-" for a digit and read "#+12345" as #012345.
        guard digits.utf8.allSatisfy({ byte in
            (0x30...0x39).contains(byte) || (0x41...0x46).contains(byte) || (0x61...0x66).contains(byte)
        }) else { return nil }
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        guard digits.count == 6 || digits.count == 8, let value = UInt64(digits, radix: 16) else { return nil }
        let hasAlpha = digits.count == 8
        let red = Double((value >> (hasAlpha ? 24 : 16)) & 0xFF) / 255
        let green = Double((value >> (hasAlpha ? 16 : 8)) & 0xFF) / 255
        let blue = Double((value >> (hasAlpha ? 8 : 0)) & 0xFF) / 255
        let alpha = hasAlpha ? Double(value & 0xFF) / 255 : 1
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}

// MARK: - Confirmation mark

/// A transient confirmation next to the thing that was acted on: "Copied".
/// It grows in, stays `dwell` seconds, and takes itself away by setting
/// `isPresented` back to false. One timer, one shot.
public struct MonoCopiedMark: View {
    let label: LocalizedStringKey
    let announcement: String?
    @Binding var isPresented: Bool
    let dwell: TimeInterval
    @Environment(\.monoTheme) private var theme

    /// - Parameter announcement: the English key spoken to VoiceOver when
    ///   the mark appears; `nil` when the code that acts announces itself.
    public init(
        _ label: LocalizedStringKey = "Copied",
        announcement: String? = "Copied",
        isPresented: Binding<Bool>,
        dwell: TimeInterval = MonoTiming.confirmation
    ) {
        self.label = label
        self.announcement = announcement
        _isPresented = isPresented
        self.dwell = dwell
    }

    public var body: some View {
        ZStack {
            if isPresented {
                HStack(spacing: MonoSpacing.xs) {
                    Image(systemName: "checkmark")
                        .font(.system(size: MonoIconSize.micro, weight: .bold))
                        .accessibilityHidden(true)
                    Text(label).font(MonoFont.captionEmphasised)
                }
                .foregroundStyle(theme.onProminentFill)
                .padding(.leading, MonoSpacing.tight + 1)
                .padding(.trailing, MonoSpacing.sm)
                .frame(height: 20)
                .background(theme.prominentFill, in: Capsule())
                // Text: it fades and travels a few points; it never scales.
                .transition(.monoReveal(from: .bottom, distance: 4))
            }
        }
        .monoAnimation(.selection, value: isPresented)
        .task(id: isPresented) {
            guard isPresented else { return }
            // The mark is seen, not read: say it once, when it appears.
            if let announcement { MonoAnnouncement.post(key: announcement) }
            try? await Task.sleep(for: .seconds(dwell))
            if !Task.isCancelled { isPresented = false }
        }
    }
}

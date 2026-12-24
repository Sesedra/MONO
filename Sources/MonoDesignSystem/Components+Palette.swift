// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

// The keyboard palette: a field, results, a footer of key hints. Built for
// Command and usable by the Clipboard history panel.
//
// What makes it MONO's: the half-filled circle in front of the field, one
// monochrome highlight that travels between rows, matched characters set in
// a heavier weight rather than a colour, key caps instead of words for what
// the keyboard does, and a blocked command that stays in the list and says
// why.

// MARK: - The mark

/// MONO's mark, a circle half filled, in the current foreground style. The
/// leading mark of the palette field and of MONO's own commands.
public struct MonoMarkGlyph: View {
    let size: CGFloat

    public init(size: CGFloat = 18) { self.size = size }

    public var body: some View {
        let line = max(1.5, size / 12)
        ZStack {
            Circle().strokeBorder(lineWidth: line)
            Circle()
                .inset(by: line / 2)
                .trim(from: 0.25, to: 0.75)
                .fill()
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Sizes

/// Sizes of a palette, and how its height follows the screen. Pure: the host
/// of the window calls these; they are covered by unit tests.
public enum MonoPaletteLayout {
    /// Width of a palette on a display that has room for it.
    public static let width: CGFloat = 640
    public static let footerHeight: CGFloat = 36
    /// Height of every state view of the results area (loading, no result,
    /// error, permission), so that one state replacing another moves nothing.
    public static let stateHeight: CGFloat = 176
    /// Height of a calculator result.
    public static let calculatorHeight: CGFloat = 84
    /// Height of a section header in the results.
    public static let sectionHeaderHeight: CGFloat = 28
    /// Margin kept between a palette and the edges of the usable area.
    public static let screenMargin: CGFloat = 24

    /// The width of a palette on a display whose usable area is `usableWidth`.
    public static func width(forUsableWidth usableWidth: CGFloat) -> CGFloat {
        max(min(width, usableWidth - 2 * screenMargin), 320)
    }

    /// The tallest a whole palette may be on a display: 60 % of the usable
    /// height, and never more than 560 points.
    public static func maximumHeight(forUsableHeight usableHeight: CGFloat) -> CGFloat {
        max(min(560, (usableHeight * 0.6).rounded(.down)), 240)
    }

    /// The heights between which the results area may vary, once the field,
    /// the accessory row and the footer (`chromeHeight`) are counted.
    public static func resultsHeightRange(usableHeight: CGFloat, chromeHeight: CGFloat) -> ClosedRange<CGFloat> {
        let maximum = max(maximumHeight(forUsableHeight: usableHeight) - chromeHeight, stateHeight)
        return stateHeight...maximum
    }

    /// The height of the results area for a content of `contentHeight`.
    public static func resultsHeight(forContentHeight contentHeight: CGFloat, in range: ClosedRange<CGFloat>) -> CGFloat {
        min(max(contentHeight.rounded(.up), range.lowerBound), range.upperBound)
    }

    /// Where the palette's window goes, in AppKit screen coordinates (origin
    /// at the bottom left). The top edge depends only on the display, never
    /// on the current height: the field stays where it is while the results
    /// grow and shrink under it.
    ///
    /// - Parameters:
    ///   - usableFrame: `NSScreen.visibleFrame` of the display.
    ///   - height: the palette's current height.
    public static func frame(inUsableFrame usableFrame: CGRect, height: CGFloat) -> CGRect {
        let width = width(forUsableWidth: usableFrame.width)
        let tallest = maximumHeight(forUsableHeight: usableFrame.height)
        // At its tallest the palette sits a little above the centre: two
        // fifths of the free room above it, three fifths under.
        let top = usableFrame.maxY - ((usableFrame.height - tallest) * 0.4).rounded()
        return CGRect(
            x: (usableFrame.midX - width / 2).rounded(),
            y: top - height,
            width: width,
            height: height
        )
    }
}

/// The two sizes of a palette field.
public enum MonoPaletteFieldSize: Sendable {
    /// 36 points high, 14-point text: a panel with a list (Clipboard).
    case regular
    /// 56 points high, 20-point text: a palette whose field is the surface
    /// (Command).
    case large

    public var height: CGFloat {
        switch self {
        case .regular: 36
        case .large: 56
        }
    }

    public var fontSize: CGFloat {
        switch self {
        case .regular: 14
        case .large: 20
        }
    }

    var markSize: CGFloat {
        switch self {
        case .regular: 14
        case .large: 20
        }
    }

    var iconScale: MonoIconScale {
        switch self {
        case .regular: .regular
        case .large: .large
        }
    }

    var horizontalPadding: CGFloat {
        switch self {
        case .regular: MonoSpacing.md
        case .large: MonoSpacing.lg + 2
        }
    }
}

// MARK: - Text input

/// What the keyboard asked for while the text focus is in a palette field.
public enum MonoPaletteFieldCommand: Sendable, CaseIterable {
    case moveUp, moveDown
    case pageUp, pageDown
    case moveToStart, moveToEnd
    /// Return.
    case confirm
    /// Escape.
    case cancel
    /// Tab and Shift-Tab.
    case nextField, previousField
    /// Delete in an empty field: leave the current scope.
    case deleteAtStart
}

/// The text input of a palette field: an AppKit text field, so that the host
/// can give it the keyboard deterministically each time the palette opens
/// (bump `focusRequest`), with the navigation keys handed to `onCommand`
/// while the insertion point stays in the field.
///
/// `onCommand` returns true when it handled the key. Keys are not
/// intercepted while an input method is composing text.
public struct MonoPaletteTextInput: NSViewRepresentable {
    @Binding var text: String
    let prompt: String
    let fontSize: CGFloat
    let focusRequest: Int
    let onCommand: ((MonoPaletteFieldCommand) -> Bool)?
    let onFocusChange: ((Bool) -> Void)?

    /// - Parameters:
    ///   - prompt: an English key, looked up in the app's strings.
    ///   - onFocusChange: the field took or gave up the keyboard. The field
    ///     draws no focus ring of its own (it has no frame): a host that
    ///     puts it in a box draws `monoFocusRing` on that box with this.
    public init(
        text: Binding<String>, prompt: String, fontSize: CGFloat = MonoPaletteFieldSize.large.fontSize,
        focusRequest: Int = 0, onCommand: ((MonoPaletteFieldCommand) -> Bool)? = nil,
        onFocusChange: ((Bool) -> Void)? = nil
    ) {
        _text = text
        self.prompt = prompt
        self.fontSize = fontSize
        self.focusRequest = focusRequest
        self.onCommand = onCommand
        self.onFocusChange = onFocusChange
    }

    public func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    public func makeNSView(context: Context) -> NSTextField {
        let field = FocusReportingField()
        field.onFocusChange = { [weak coordinator = context.coordinator] focused in
            coordinator?.onFocusChange?(focused)
        }
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.cell?.usesSingleLineMode = true
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    public func updateNSView(_ field: NSTextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.text = $text
        coordinator.onCommand = onCommand
        coordinator.onFocusChange = onFocusChange
        let localisedPrompt = Bundle.main.localizedString(forKey: prompt, value: nil, table: nil)
        if field.placeholderString != localisedPrompt {
            field.placeholderString = localisedPrompt
            field.setAccessibilityLabel(localisedPrompt)
        }
        if field.font?.pointSize != fontSize { field.font = .systemFont(ofSize: fontSize) }
        if field.stringValue != text { field.stringValue = text }
        if coordinator.lastFocusRequest != focusRequest {
            coordinator.lastFocusRequest = focusRequest
            // After this update pass: the field must be in its window first.
            DispatchQueue.main.async { [weak field] in
                guard let field, let window = field.window else { return }
                window.makeFirstResponder(field)
            }
        }
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        var onCommand: ((MonoPaletteFieldCommand) -> Bool)?
        var onFocusChange: ((Bool) -> Void)?
        var lastFocusRequest = 0

        init(text: Binding<String>) { self.text = text }

        public func controlTextDidEndEditing(_ notification: Notification) {
            onFocusChange?(false)
        }

        public func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            text.wrappedValue = field.stringValue
        }

        public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            // An input method that is composing owns the arrows and Return.
            guard let onCommand, !textView.hasMarkedText() else { return false }
            guard let command = Self.command(for: selector, isEmpty: textView.string.isEmpty) else { return false }
            return onCommand(command)
        }

        static func command(for selector: Selector, isEmpty: Bool) -> MonoPaletteFieldCommand? {
            switch selector {
            case #selector(NSResponder.moveUp(_:)): .moveUp
            case #selector(NSResponder.moveDown(_:)): .moveDown
            case #selector(NSResponder.pageUp(_:)), #selector(NSResponder.scrollPageUp(_:)): .pageUp
            case #selector(NSResponder.pageDown(_:)), #selector(NSResponder.scrollPageDown(_:)): .pageDown
            case #selector(NSResponder.moveToBeginningOfDocument(_:)),
                 #selector(NSResponder.scrollToBeginningOfDocument(_:)): .moveToStart
            case #selector(NSResponder.moveToEndOfDocument(_:)),
                 #selector(NSResponder.scrollToEndOfDocument(_:)): .moveToEnd
            case #selector(NSResponder.insertNewline(_:)): .confirm
            case #selector(NSResponder.cancelOperation(_:)): .cancel
            case #selector(NSResponder.insertTab(_:)): .nextField
            case #selector(NSResponder.insertBacktab(_:)): .previousField
            case #selector(NSResponder.deleteBackward(_:)): isEmpty ? .deleteAtStart : nil
            default: nil
            }
        }
    }
}

/// A text field that says when it takes the keyboard. (It gives it up when
/// its editing ends, which the delegate hears.)
private final class FocusReportingField: NSTextField {
    var onFocusChange: ((Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became {
            // After this turn: the caller may be in the middle of a view update.
            DispatchQueue.main.async { [weak self] in self?.onFocusChange?(true) }
        }
        return became
    }
}

// MARK: - Field

/// What the trailing slot of a palette field usually says.
public enum MonoPaletteStatus: Equatable, Sendable {
    case idle
    /// Results are on their way: the system's small progress indicator,
    /// which exists only while this is the status.
    case searching
    /// How many results are listed.
    case count(Int)
    /// The palette is reading the query as something else than a search.
    case mode(title: String, symbol: String)
}

/// The trailing state of a palette field. Fixed height; the text does not
/// animate when it changes.
public struct MonoPaletteStatusView: View {
    let status: MonoPaletteStatus
    @Environment(\.monoTheme) private var theme

    public init(_ status: MonoPaletteStatus) {
        self.status = status
    }

    public var body: some View {
        Group {
            switch status {
            case .idle:
                EmptyView()
            case .searching:
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Searching")
            case .count(let count):
                Text(count == 1 ? "1 result" : "\(count) results")
                    .font(MonoFont.metric(size: 11, weight: .regular))
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
                    .contentTransition(.identity)
            case .mode(let title, let symbol):
                HStack(spacing: MonoSpacing.xs) {
                    Image(systemName: symbol)
                        .font(.system(size: MonoIconSize.micro, weight: .bold))
                        .accessibilityHidden(true)
                    Text(verbatim: title).font(MonoFont.captionEmphasised)
                }
                .foregroundStyle(theme.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, MonoSpacing.sm)
                .frame(height: 22)
                .background(theme.fillHover, in: Capsule())
                .contentTransition(.identity)
            }
        }
        .frame(height: 22)
    }
}

/// One level of a palette's scope: "Windows", "Profiles". Shown between the
/// mark and the text; Escape, or Delete in an empty field, leaves the level.
public struct MonoPaletteScopeChip: View {
    let title: String
    let symbol: String?
    @Environment(\.monoTheme) private var theme

    /// - Parameter title: final text, already localised.
    public init(_ title: String, symbol: String? = nil) {
        self.title = title
        self.symbol = symbol
    }

    public var body: some View {
        HStack(spacing: MonoSpacing.tight) {
            HStack(spacing: MonoSpacing.xs) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: MonoIconSize.small, weight: .semibold))
                        .accessibilityHidden(true)
                }
                Text(verbatim: title).font(MonoFont.bodyEmphasised)
            }
            .foregroundStyle(theme.textPrimary)
            .lineLimit(1)
            .padding(.horizontal, MonoSpacing.sm)
            .frame(height: 24)
            .background(theme.fillHover, in: MonoRadius.shape(MonoRadius.sm))
            Image(systemName: "chevron.right")
                .font(.system(size: MonoIconSize.micro, weight: .bold))
                .foregroundStyle(theme.textTertiary)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The frame of a palette field: the mark (or a symbol), the scope, the
/// input, a clear button and a trailing state. Use `MonoPaletteField`, which
/// puts `MonoPaletteTextInput` in it, unless the input must be your own.
public struct MonoPaletteFieldChrome<Input: View, Trailing: View>: View {
    let size: MonoPaletteFieldSize
    let symbol: String?
    let scope: [MonoPaletteScopeChip]
    let showsClear: Bool
    let onClear: () -> Void
    let input: Input
    let trailing: Trailing
    @Environment(\.monoTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    /// - Parameters:
    ///   - symbol: an SF Symbol in place of MONO's mark (the history panel
    ///     uses the magnifying glass). `nil` draws the mark.
    ///   - scope: the nested levels, outermost first.
    public init(
        size: MonoPaletteFieldSize = .large,
        symbol: String? = nil,
        scope: [MonoPaletteScopeChip] = [],
        showsClear: Bool = false,
        onClear: @escaping () -> Void = {},
        @ViewBuilder input: () -> Input,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.size = size
        self.symbol = symbol
        self.scope = scope
        self.showsClear = showsClear
        self.onClear = onClear
        self.input = input()
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: size == .large ? MonoSpacing.md : MonoSpacing.sm) {
            Group {
                if let symbol {
                    MonoIcon(symbol, scale: size.iconScale)
                } else {
                    MonoMarkGlyph(size: size.markSize)
                }
            }
            .foregroundStyle(theme.textPrimary)
            .frame(width: size.markSize + 2)
            ForEach(Array(scope.enumerated()), id: \.offset) { _, chip in chip }
            input
                .frame(maxWidth: .infinity)
            // The clear button keeps its place when it is hidden, so the
            // trailing state does not move when the first character arrives.
            Button(action: onClear) {
                MonoIcon("xmark.circle.fill", scale: size == .large ? .regular : .small)
                    .foregroundStyle(theme.textSecondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Clear search")
            .opacity(showsClear ? 1 : 0)
            .allowsHitTesting(showsClear)
            .accessibilityHidden(!showsClear)
            trailing
        }
        .padding(.horizontal, size.horizontalPadding)
        .frame(height: size.height)
        .monoDisabledAppearance(!isEnabled)
    }
}

/// The field of a palette: immediately readable, with MONO's mark in front,
/// the nested scope, a clear button and a trailing state.
///
///     MonoPaletteField(text: $query, prompt: "Search or type a command",
///                      focusRequest: model.focusRequest, onCommand: model.handle) {
///         MonoPaletteStatusView(model.status)
///     }
public struct MonoPaletteField<Trailing: View>: View {
    @Binding var text: String
    let prompt: String
    let size: MonoPaletteFieldSize
    let symbol: String?
    let scope: [MonoPaletteScopeChip]
    let focusRequest: Int
    let onCommand: ((MonoPaletteFieldCommand) -> Bool)?
    let trailing: Trailing

    /// - Parameters:
    ///   - prompt: an English key, looked up in the app's strings.
    ///   - focusRequest: bump it to give the field the keyboard.
    ///   - onCommand: navigation keys while the text focus is in the field;
    ///     return true when handled.
    public init(
        text: Binding<String>,
        prompt: String,
        size: MonoPaletteFieldSize = .large,
        symbol: String? = nil,
        scope: [MonoPaletteScopeChip] = [],
        focusRequest: Int = 0,
        onCommand: ((MonoPaletteFieldCommand) -> Bool)? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        _text = text
        self.prompt = prompt
        self.size = size
        self.symbol = symbol
        self.scope = scope
        self.focusRequest = focusRequest
        self.onCommand = onCommand
        self.trailing = trailing()
    }

    public var body: some View {
        MonoPaletteFieldChrome(
            size: size, symbol: symbol, scope: scope,
            showsClear: !text.isEmpty, onClear: { text = "" }
        ) {
            MonoPaletteTextInput(
                text: $text, prompt: prompt, fontSize: size.fontSize,
                focusRequest: focusRequest, onCommand: onCommand
            )
            .frame(height: (size.fontSize * 1.3).rounded(.up))
        } trailing: {
            trailing
        }
    }
}

public extension MonoPaletteField where Trailing == EmptyView {
    init(
        text: Binding<String>,
        prompt: String,
        size: MonoPaletteFieldSize = .large,
        symbol: String? = nil,
        scope: [MonoPaletteScopeChip] = [],
        focusRequest: Int = 0,
        onCommand: ((MonoPaletteFieldCommand) -> Bool)? = nil
    ) {
        self.init(
            text: text, prompt: prompt, size: size, symbol: symbol, scope: scope,
            focusRequest: focusRequest, onCommand: onCommand
        ) { EmptyView() }
    }
}

// MARK: - Container

private struct MonoPaletteCoveredKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True while a popover of the palette is open over its results.
    var monoPaletteIsCovered: Bool {
        get { self[MonoPaletteCoveredKey.self] }
        set { self[MonoPaletteCoveredKey.self] = newValue }
    }
}

/// The container of a palette: field, an optional accessory row (filters),
/// results, footer.
///
/// The results area is sized by its content between the bounds of
/// `resultsHeight`, which the host derives from the display
/// (`MonoPaletteLayout.resultsHeightRange`). The container scrolls the
/// selection into view and draws the moving highlight behind the rows that
/// declared `monoSelectionAnchor(_:)` with the same identifier.
///
/// - The content is a plain `VStack` of rows (a result list is capped by the
///   module): a lazy stack does not know its height, and the panel would
///   change height while scrolling. A panel with a fixed height (pass
///   `h...h`) may use a lazy stack.
/// - The height changes at once, never as an animation: rows contain text.
///   Keep the previous results on screen while new ones are computed (the
///   field's trailing slot shows the spinner); use `MonoPaletteStateView`
///   for the states, which all have one height.
public struct MonoPalettePanel<ID: Hashable, Field: View, Accessory: View, Content: View, Footer: View>: View {
    let selection: ID?
    let generation: Int
    let resultsHeight: ClosedRange<CGFloat>
    let field: Field
    let accessory: Accessory
    let content: Content
    let footer: Footer
    @Environment(\.monoPaletteIsCovered) private var isCovered
    @ViewState private var contentHeight: CGFloat = 0

    /// - Parameters:
    ///   - selection: the identifier of the selected row, as given to
    ///     `monoSelectionAnchor(_:)` and `id(_:)` on the rows.
    ///   - generation: bump it when the results are replaced.
    public init(
        selection: ID?,
        generation: Int = 0,
        resultsHeight: ClosedRange<CGFloat>,
        @ViewBuilder field: () -> Field,
        @ViewBuilder accessory: () -> Accessory,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.selection = selection
        self.generation = generation
        self.resultsHeight = resultsHeight
        self.field = field()
        self.accessory = accessory()
        self.content = content()
        self.footer = footer()
    }

    public var body: some View {
        VStack(spacing: 0) {
            field
            accessory
            MonoSeparator()
            results
            MonoSeparator()
            footer
        }
        .accessibilityElement(children: .contain)
    }

    private var results: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                content
                    .padding(.horizontal, MonoSpacing.sm)
                    .padding(.vertical, MonoSpacing.tight)
                    .monoSelectionHighlight(selection, generation: generation)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.height
                    } action: { height in
                        contentHeight = height
                    }
            }
            .frame(height: MonoPaletteLayout.resultsHeight(forContentHeight: contentHeight, in: resultsHeight))
            .onChange(of: selection) { _, selected in
                // The least scrolling that shows the row; not animated, the
                // highlight is what moves.
                if let selected { proxy.scrollTo(selected) }
            }
        }
        .monoReceded(isCovered)
    }
}

public extension MonoPalettePanel where Accessory == EmptyView {
    init(
        selection: ID?,
        generation: Int = 0,
        resultsHeight: ClosedRange<CGFloat>,
        @ViewBuilder field: () -> Field,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.init(
            selection: selection, generation: generation, resultsHeight: resultsHeight,
            field: field, accessory: { EmptyView() }, content: content, footer: footer
        )
    }
}

private struct MonoPalettePopoverModifier<Popover: View>: ViewModifier {
    let isPresented: Bool
    let bottomInset: CGFloat
    let popover: Popover

    func body(content: Content) -> some View {
        content
            .environment(\.monoPaletteIsCovered, isPresented)
            .overlay(alignment: .bottomTrailing) {
                ZStack {
                    if isPresented {
                        popover
                            .transition(.monoReveal(from: .bottom, distance: 6))
                    }
                }
                .padding(.trailing, MonoSpacing.sm)
                .padding(.bottom, bottomInset)
                .monoAnimation(isPresented ? .paletteOpen : .paletteClose, value: isPresented)
            }
    }
}

public extension View {
    /// Shows a popover of a palette (the actions menu) above its footer, in
    /// the palette's own window. While it is open the results recede and
    /// the popover has the keys; Escape closes it and returns to the list.
    func monoPalettePopover(
        isPresented: Bool,
        bottomInset: CGFloat = MonoPaletteLayout.footerHeight + MonoSpacing.sm,
        @ViewBuilder content: () -> some View
    ) -> some View {
        modifier(MonoPalettePopoverModifier(isPresented: isPresented, bottomInset: bottomInset, popover: content()))
    }

    /// One call for a row of a palette: its scroll identity and the place
    /// where the selection highlight rests.
    func monoPaletteItem<ID: Hashable>(_ id: ID) -> some View {
        self.id(id).monoSelectionAnchor(id)
    }
}

/// The footer of a palette: key hints for what the selection offers, and a
/// trailing slot (a transient confirmation, Escape).
public struct MonoPaletteFooter<Hints: View, Trailing: View>: View {
    let hints: Hints
    let trailing: Trailing

    public init(@ViewBuilder hints: () -> Hints, @ViewBuilder trailing: () -> Trailing) {
        self.hints = hints()
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: MonoSpacing.lg) {
            // The same actions are on each row for VoiceOver; the caps are
            // a reminder for the eyes.
            HStack(spacing: MonoSpacing.lg) { hints }
                .accessibilityHidden(true)
            Spacer(minLength: MonoSpacing.sm)
            trailing
        }
        .lineLimit(1)
        .padding(.horizontal, MonoSpacing.lg)
        .frame(height: MonoPaletteLayout.footerHeight)
    }
}

public extension MonoPaletteFooter where Trailing == EmptyView {
    init(@ViewBuilder hints: () -> Hints) {
        self.init(hints: hints) { EmptyView() }
    }
}

// MARK: - Matched text

/// A title whose matched characters are emphasised: semibold against
/// regular, in the same colour. Weight, not hue, carries the match, so it
/// reads the same in light, in dark, on the Island and without colour.
public struct MonoMatchedText: View {
    let text: String
    let matches: [Range<String.Index>]
    let style: MonoTextStyle
    let color: MonoTextColor
    @Environment(\.monoTheme) private var theme

    public init(
        _ text: String, matches: [Range<String.Index>] = [],
        style: MonoTextStyle = .body, color: MonoTextColor = .primary
    ) {
        self.text = text
        self.matches = matches
        self.style = style
        self.color = color
    }

    /// Ranges as character offsets, for matchers that count characters.
    public init(
        _ text: String, offsets: [Range<Int>],
        style: MonoTextStyle = .body, color: MonoTextColor = .primary
    ) {
        self.init(text, matches: Self.ranges(in: text, offsets: offsets), style: style, color: color)
    }

    public var body: some View {
        Text(Self.attributed(text, matches: matches, font: style.font, emphasis: style.font.weight(.semibold)))
            .foregroundStyle(theme.textColor(color))
    }

    /// Character offsets as string ranges. Offsets outside the text are
    /// clamped; empty ranges are dropped.
    public nonisolated static func ranges(in text: String, offsets: [Range<Int>]) -> [Range<String.Index>] {
        let count = text.count
        return offsets.compactMap { range in
            let lower = min(max(range.lowerBound, 0), count)
            let upper = min(max(range.upperBound, lower), count)
            guard upper > lower else { return nil }
            return text.index(text.startIndex, offsetBy: lower)..<text.index(text.startIndex, offsetBy: upper)
        }
    }

    /// The text with `emphasis` on the matched ranges and `font` elsewhere.
    /// Ranges that do not belong to the text are ignored.
    public nonisolated static func attributed(
        _ text: String, matches: [Range<String.Index>], font: Font, emphasis: Font
    ) -> AttributedString {
        var attributed = AttributedString(text)
        attributed.font = font
        for match in matches where match.lowerBound >= text.startIndex && match.upperBound <= text.endIndex {
            guard let lower = AttributedString.Index(match.lowerBound, within: attributed),
                  let upper = AttributedString.Index(match.upperBound, within: attributed),
                  lower < upper
            else { continue }
            attributed[lower..<upper].font = emphasis
        }
        return attributed
    }
}

// MARK: - Result row

/// The leading icon of a result: an application's or a file's own icon, a
/// symbol in a quiet tile, or MONO's mark for MONO's own commands.
public struct MonoResultIcon: View {
    private enum Source {
        case image(NSImage?, placeholder: String)
        case symbol(String, MonoTone)
        case mark
    }

    private let source: Source
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoMetrics) private var metrics

    /// An icon that has its own shape: an application, a file, a folder.
    /// Drawn as it is, without a tile. `nil` draws a placeholder of the same
    /// size, so nothing moves when the icon arrives.
    public init(image: NSImage?, placeholderSymbol: String = "app.dashed") {
        source = .image(image, placeholder: placeholderSymbol)
    }

    /// A symbol in a quiet tile: a command, a calculation, a setting.
    public init(symbol: String, tone: MonoTone = .neutral) {
        source = .symbol(symbol, tone)
    }

    private init(source: Source) {
        self.source = source
    }

    /// MONO's mark in a tile: a command of MONO itself.
    public static var mono: MonoResultIcon { MonoResultIcon(source: .mark) }

    public var body: some View {
        let side = MonoRowIcon.side(for: metrics)
        let tile = MonoRadius.shape(metrics.density == .compact ? MonoRadius.xs + 1 : MonoRadius.sm + 1)
        Group {
            switch source {
            case .image(let image, let placeholder):
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                } else {
                    MonoIcon(placeholder, scale: .large)
                        .foregroundStyle(theme.textTertiary)
                }
            case .symbol(let symbol, let tone):
                MonoIcon(symbol, scale: metrics.density == .compact ? .small : .regular)
                    .foregroundStyle(theme.color(tone, neutral: theme.textSecondary))
                    .frame(width: side, height: side)
                    .background(theme.fillSubtle, in: tile)
            case .mark:
                MonoMarkGlyph(size: metrics.density == .compact ? 11 : 14)
                    .foregroundStyle(theme.textPrimary)
                    .frame(width: side, height: side)
                    .background(theme.fillSubtle, in: tile)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

/// Whether a result can be run, and what the row says when it cannot.
public struct MonoResultAvailability {
    public enum Kind: Sendable {
        case available
        /// Cannot run now. The row stays, readable, and says why.
        case blocked
        /// Needs a permission. Return offers to grant it.
        case needsPermission
        /// Was run and failed. The row says why, where it happened.
        case failed
        /// Cannot be chosen and needs no explanation.
        case disabled
    }

    public let kind: Kind
    public let reason: Text?

    public static var available: MonoResultAvailability { MonoResultAvailability(kind: .available, reason: nil) }
    public static var disabled: MonoResultAvailability { MonoResultAvailability(kind: .disabled, reason: nil) }

    /// - Parameter reason: one short sentence: what is in the way and what
    ///   lifts it ("Clipboard is off. Turn it on in MONO Control.").
    public static func blocked(_ reason: Text) -> MonoResultAvailability {
        MonoResultAvailability(kind: .blocked, reason: reason)
    }

    public static func needsPermission(_ reason: Text) -> MonoResultAvailability {
        MonoResultAvailability(kind: .needsPermission, reason: reason)
    }

    public static func failed(_ reason: Text) -> MonoResultAvailability {
        MonoResultAvailability(kind: .failed, reason: reason)
    }

    var symbol: String? {
        switch kind {
        case .available, .disabled: nil
        case .blocked: "nosign"
        case .needsPermission: "lock.fill"
        case .failed: MonoTone.critical.symbol
        }
    }

    var tone: MonoTone {
        switch kind {
        case .available, .disabled, .blocked: .neutral
        case .needsPermission: .caution
        case .failed: .critical
        }
    }

    var canRun: Bool { kind == .available || kind == .needsPermission }
}

/// A quiet word at the trailing edge of a result: what kind of thing it is.
public struct MonoResultKindLabel: View {
    let title: LocalizedStringKey

    public init(_ title: LocalizedStringKey) {
        self.title = title
    }

    public var body: some View {
        Text(title).monoText(.caption, .secondary).lineLimit(1)
    }
}

/// A row of a result list: icon, title with its matched characters, a
/// second line, a favourite mark, a trailing slot.
///
/// - `isSelected` is the keyboard cursor. The row does not draw it: the
///   list's moving highlight does (`monoSelectionHighlight`). The row adds
///   the Return cap at its trailing edge, which is how the selection reads
///   without relying on a shade of grey. Pass `drawsSelection: true` for a
///   row used without the moving highlight.
/// - A result that cannot be run stays in the list. `availability` replaces
///   the second line with the reason and the trailing slot with the state;
///   the row can still be selected, so the reason can be read and, for a
///   missing permission, acted on.
/// - The row has one height per density, selected or not, available or not.
public struct MonoResultRow<Leading: View, Trailing: View>: View {
    let title: String
    let matches: [Range<String.Index>]
    let subtitle: String?
    let subtitleTruncation: Text.TruncationMode
    let isFavourite: Bool
    let isSelected: Bool
    let drawsSelection: Bool
    let availability: MonoResultAvailability
    let action: (() -> Void)?
    let leading: Leading
    let trailing: Trailing
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoMetrics) private var metrics

    /// - Parameters:
    ///   - title: final text. `matches` are ranges of this string.
    ///   - subtitle: a path, a kind, a context. Paths truncate in the middle.
    public init(
        title: String,
        matches: [Range<String.Index>] = [],
        subtitle: String? = nil,
        subtitleTruncation: Text.TruncationMode = .middle,
        isFavourite: Bool = false,
        isSelected: Bool = false,
        drawsSelection: Bool = false,
        availability: MonoResultAvailability = .available,
        action: (() -> Void)? = nil,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.matches = matches
        self.subtitle = subtitle
        self.subtitleTruncation = subtitleTruncation
        self.isFavourite = isFavourite
        self.isSelected = isSelected
        self.drawsSelection = drawsSelection
        self.availability = availability
        self.action = action
        self.leading = leading()
        self.trailing = trailing()
    }

    public var body: some View {
        let shape = MonoRadius.shape(metrics.rowRadius)
        Button(action: { action?() }) { row }
            .buttonStyle(MonoResultRowButtonStyle(isSelected: isSelected && drawsSelection, shape: shape))
            .disabled(availability.kind == .disabled)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var hasSecondLine: Bool {
        metrics.density != .compact && (subtitle != nil || availability.reason != nil)
    }

    private var isDimmed: Bool {
        availability.kind == .blocked || availability.kind == .needsPermission
    }

    private var row: some View {
        HStack(spacing: metrics.itemSpacing + 2) {
            leading
                .opacity(isDimmed ? 0.5 : 1)
            VStack(alignment: .leading, spacing: 1) {
                // The title keeps the primary colour when the result is
                // blocked: the icon steps back, the second line and the
                // pill say why. What must be read is never dimmed.
                MonoMatchedText(title, matches: matches, style: .body)
                    .lineLimit(1)
                if metrics.density != .compact { secondLine }
            }
            Spacer(minLength: MonoSpacing.sm)
            if isFavourite {
                Image(systemName: "star.fill")
                    .font(.system(size: MonoIconSize.micro, weight: .semibold))
                    .foregroundStyle(theme.textSecondary)
                    .accessibilityLabel("Favourite")
            }
            trailingContent
            // The Return cap of the selected row. It keeps its place on
            // every row, so selecting a row moves nothing.
            ShortcutBadge(["↩"])
                .opacity(isSelected && availability.canRun ? 1 : 0)
                .accessibilityHidden(true)
                .monoAnimation(.hover, value: isSelected)
        }
        .padding(.horizontal, metrics.rowPadding)
        .frame(height: hasSecondLine ? metrics.rowHeightTwoLine : metrics.rowHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var secondLine: some View {
        if let reason = availability.reason {
            HStack(spacing: MonoSpacing.xs) {
                if let symbol = availability.symbol {
                    Image(systemName: symbol)
                        .font(.system(size: MonoIconSize.micro, weight: .bold))
                        .foregroundStyle(theme.color(availability.tone, neutral: theme.textSecondary))
                        .accessibilityHidden(true)
                }
                // The glyph carries the tone; the words of a failure are
                // in the primary colour, which stays readable on the
                // selection highlight in every appearance.
                reason
                    .font(MonoFont.caption)
                    .foregroundStyle(availability.kind == .failed ? theme.textPrimary : theme.textSecondary)
                    .lineLimit(1)
                    .help(reason)
            }
        } else if let subtitle {
            Text(verbatim: subtitle)
                .font(MonoFont.caption)
                .foregroundStyle(theme.textSecondary)
                .lineLimit(1)
                .truncationMode(subtitleTruncation)
        }
    }

    @ViewBuilder
    private var trailingContent: some View {
        switch availability.kind {
        case .available, .disabled:
            trailing
        case .blocked:
            MonoStatusPill("Blocked", symbol: "nosign").fixedSize()
        case .needsPermission:
            MonoStatusPill("Locked", tone: .caution, symbol: "lock.fill").fixedSize()
        case .failed:
            MonoStatusPill("Failed", tone: .critical, symbol: "xmark").fixedSize()
        }
    }
}

public extension MonoResultRow where Trailing == EmptyView {
    init(
        title: String,
        matches: [Range<String.Index>] = [],
        subtitle: String? = nil,
        subtitleTruncation: Text.TruncationMode = .middle,
        isFavourite: Bool = false,
        isSelected: Bool = false,
        drawsSelection: Bool = false,
        availability: MonoResultAvailability = .available,
        action: (() -> Void)? = nil,
        @ViewBuilder leading: () -> Leading
    ) {
        self.init(
            title: title, matches: matches, subtitle: subtitle, subtitleTruncation: subtitleTruncation,
            isFavourite: isFavourite, isSelected: isSelected, drawsSelection: drawsSelection,
            availability: availability, action: action, leading: leading
        ) { EmptyView() }
    }
}

/// Hover and press of a row whose selection is drawn by the moving
/// highlight. The fill gives under a press; the text does not.
struct MonoResultRowButtonStyle: ButtonStyle {
    let isSelected: Bool
    let shape: RoundedRectangle

    func makeBody(configuration: Configuration) -> some View {
        RowBody(configuration: configuration, isSelected: isSelected, shape: shape)
    }

    private struct RowBody: View {
        let configuration: ButtonStyle.Configuration
        let isSelected: Bool
        let shape: RoundedRectangle
        @Environment(\.monoTheme) private var theme

        var body: some View {
            MonoInteractionReader(isPressed: configuration.isPressed, isSelected: isSelected) { state in
                configuration.label
                    .monoPressableFill(
                        theme.fill(.plain, state), state, in: shape, pressScale: MonoPressScale.surface
                    )
                    .monoInteractiveChrome(state, in: shape)
            }
        }
    }
}

// MARK: - Section header

/// The label above a group of results: "Top hit", "Applications", "Recent".
public struct MonoResultSectionHeader: View {
    let title: LocalizedStringKey
    let count: Int?
    @Environment(\.monoMetrics) private var metrics

    public init(_ title: LocalizedStringKey, count: Int? = nil) {
        self.title = title
        self.count = count
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.tight) {
            Text(title).monoText(.overline, .secondary)
            if let count {
                Text(verbatim: "\(count)")
                    .monoText(.metricMicro, .secondary)
                    .contentTransition(.identity)
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .padding(.horizontal, metrics.rowPadding)
        .padding(.top, MonoSpacing.xs)
        .frame(height: MonoPaletteLayout.sectionHeaderHeight)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Calculator

/// The result of a calculation in a palette: the expression as typed, the
/// result in large tabular digits, and a way to copy it.
///
/// An expression that cannot be evaluated is not an error of the product:
/// it is usually unfinished. It is shown calmly (no red, no alarm), with
/// what is wrong said precisely, at the same height as a result so that
/// nothing jumps while the user types.
public struct MonoCalculatorResult: View {
    public enum Outcome {
        /// The value, already formatted for the user's locale.
        case value(String)
        /// Why the expression has no value, and optionally where.
        case invalid(reason: Text, at: Range<String.Index>?)
    }

    let expression: String
    let outcome: Outcome
    let isSelected: Bool
    @Binding var isCopied: Bool
    let onCopy: (() -> Void)?
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoMetrics) private var metrics

    /// - Parameters:
    ///   - isSelected: the keyboard cursor is on the result (Return copies).
    ///     Drawn by the list's moving highlight, like a row.
    ///   - isCopied: shows the transient "Copied" mark; it clears itself.
    public init(
        expression: String,
        outcome: Outcome,
        isSelected: Bool = false,
        isCopied: Binding<Bool> = .constant(false),
        onCopy: (() -> Void)? = nil
    ) {
        self.expression = expression
        self.outcome = outcome
        self.isSelected = isSelected
        _isCopied = isCopied
        self.onCopy = onCopy
    }

    public var body: some View {
        HStack(spacing: metrics.itemSpacing + 2) {
            MonoResultIcon(symbol: "plus.forwardslash.minus")
                .opacity(isValid ? 1 : 0.5)
            VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                expressionLine
                resultLine
            }
            Spacer(minLength: MonoSpacing.sm)
            if isValid {
                ZStack(alignment: .trailing) {
                    MonoCopiedMark(isPresented: $isCopied)
                    if let onCopy {
                        MonoIconButton(symbol: "doc.on.doc", label: "Copy result", action: onCopy)
                            .opacity(isCopied ? 0 : 1)
                    }
                }
                .monoAnimation(.selection, value: isCopied)
                ShortcutBadge(["↩"])
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
                    .monoAnimation(.hover, value: isSelected)
            }
        }
        .padding(.horizontal, metrics.rowPadding)
        .frame(height: MonoPaletteLayout.calculatorHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var isValid: Bool {
        if case .value = outcome { return true }
        return false
    }

    private var expressionLine: some View {
        var attributed = AttributedString(expression)
        if case .invalid(_, let range?) = outcome,
           range.lowerBound >= expression.startIndex, range.upperBound <= expression.endIndex,
           let lower = AttributedString.Index(range.lowerBound, within: attributed),
           let upper = AttributedString.Index(range.upperBound, within: attributed), lower < upper {
            // Where it stops making sense: underlined and in the primary
            // colour. A mark and a weight of ink, not a hue.
            attributed[lower..<upper].underlineStyle = .single
            attributed[lower..<upper].foregroundColor = theme.textPrimary
        }
        return Text(attributed)
            .font(MonoFont.mono)
            .foregroundStyle(theme.textSecondary)
            .lineLimit(1)
            .truncationMode(.head)
            .accessibilityLabel(Text(verbatim: expression))
    }

    @ViewBuilder
    private var resultLine: some View {
        switch outcome {
        case .value(let value):
            HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.tight) {
                Text(verbatim: "=")
                    .font(MonoFont.metric(size: 20, weight: .regular))
                    .foregroundStyle(theme.textSecondary)
                    .accessibilityHidden(true)
                Text(verbatim: value)
                    .monoText(.metricLarge)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .contentTransition(.identity)
            }
            .frame(height: 32, alignment: .bottomLeading)
        case .invalid(let reason, _):
            HStack(spacing: MonoSpacing.tight) {
                MonoIcon("ellipsis.circle", scale: .regular)
                    .foregroundStyle(theme.textSecondary)
                reason
                    .font(MonoFont.body)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
            }
            .frame(height: 32, alignment: .leading)
        }
    }
}

// MARK: - Secondary actions

/// One entry of the actions menu of a result.
public struct MonoActionMenuItem: Identifiable {
    public let id: String
    public let title: Text
    public let symbol: String
    public let keys: [String]
    public let isDestructive: Bool
    public let isEnabled: Bool
    public let startsGroup: Bool

    /// - Parameters:
    ///   - keys: the shortcut of the action, as key caps.
    ///   - isDestructive: the title must say what is destroyed; the red
    ///     glyph only confirms it.
    ///   - startsGroup: draws a separator above the entry.
    public init(
        id: String, title: LocalizedStringKey, symbol: String, keys: [String] = [],
        isDestructive: Bool = false, isEnabled: Bool = true, startsGroup: Bool = false
    ) {
        self.id = id
        self.title = Text(title)
        self.symbol = symbol
        self.keys = keys
        self.isDestructive = isDestructive
        self.isEnabled = isEnabled
        self.startsGroup = startsGroup
    }
}

/// The secondary actions of the selected result: Open, Show in Finder, Copy
/// path, Add to favourites… A level inside the palette (see
/// `monoPalettePopover`): while it is open it has the arrow keys and Return,
/// and Escape goes back to the list.
public struct MonoActionMenu: View {
    let subject: String?
    let items: [MonoActionMenuItem]
    let selection: String?
    let width: CGFloat
    let onActivate: (MonoActionMenuItem) -> Void
    @Environment(\.monoTheme) private var theme

    /// - Parameters:
    ///   - subject: what the actions apply to (the result's title).
    ///   - selection: the identifier of the entry under the keyboard cursor.
    public init(
        subject: String? = nil,
        items: [MonoActionMenuItem],
        selection: String?,
        width: CGFloat = 288,
        onActivate: @escaping (MonoActionMenuItem) -> Void
    ) {
        self.subject = subject
        self.items = items
        self.selection = selection
        self.width = width
        self.onActivate = onActivate
    }

    /// The entry reached from `selection` with the arrow keys. Entries that
    /// are not enabled are skipped; the cursor stops at both ends.
    public nonisolated static func selection(
        from selection: String?, moving direction: MonoMoveDirection, in items: [MonoActionMenuItem]
    ) -> String? {
        let index = MonoGridNavigation.index(
            from: items.firstIndex { $0.id == selection }, moving: direction,
            count: items.count, columns: 1, isEnabled: { items[$0].isEnabled }
        )
        return index.map { items[$0].id }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: MonoSpacing.tight) {
                Text("Actions").monoText(.overline, .secondary)
                if let subject {
                    Text(verbatim: subject)
                        .monoText(.caption, .secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, MonoSpacing.md)
            .frame(height: 30)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            MonoSeparator()
            VStack(alignment: .leading, spacing: 0) {
                ForEach(items) { item in
                    if item.startsGroup {
                        MonoSeparator()
                            .padding(.horizontal, MonoSpacing.sm)
                            .padding(.vertical, MonoSpacing.xs)
                    }
                    Button { onActivate(item) } label: { row(item) }
                        .buttonStyle(MonoResultRowButtonStyle(isSelected: false, shape: MonoRadius.shape(MonoRadius.sm)))
                        .disabled(!item.isEnabled)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(item.id == selection ? .isSelected : [])
                        .monoSelectionAnchor(item.id)
                }
            }
            .monoSelectionHighlight(selection, radius: MonoRadius.sm)
            .padding(MonoSpacing.xs + 1)
        }
        .frame(width: width)
        .monoElevated(.popover)
        .monoDensity(.regular)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Actions")
    }

    private func row(_ item: MonoActionMenuItem) -> some View {
        HStack(spacing: MonoSpacing.sm) {
            MonoIcon(item.symbol, scale: .regular)
                .foregroundStyle(item.isDestructive ? theme.critical : theme.textSecondary)
                .frame(width: 20)
            // The glyph is red; the title, which says what is destroyed,
            // stays in the text colour so it reads on the highlight too.
            item.title
                .font(MonoFont.body)
                .foregroundStyle(theme.textPrimary)
                .lineLimit(1)
            Spacer(minLength: MonoSpacing.sm)
            if !item.keys.isEmpty { ShortcutBadge(item.keys) }
        }
        .padding(.horizontal, MonoSpacing.sm)
        .frame(height: 30)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - States

/// What the results area of a palette shows when it has no result to list.
public enum MonoPaletteState {
    /// Nothing to list before a query: no recent item, no favourite yet.
    case empty(title: LocalizedStringKey, message: LocalizedStringKey, symbol: String)
    /// A first search is running and there is nothing to keep on screen.
    case loading
    /// The query matched nothing.
    case noResults(query: String)
    /// The search could not run. `detail` says what failed.
    case error(detail: String, retry: (() -> Void)?)
    /// A source needs a permission. One action, which asks for it.
    case permissionNeeded(
        title: LocalizedStringKey, message: LocalizedStringKey,
        actionTitle: LocalizedStringKey, action: () -> Void
    )
}

/// The states of a palette's results area, all drawn by `MonoStateView` at
/// one height (`MonoPaletteLayout.stateHeight`): a state that replaces
/// another, or a list, never moves the field or the footer by surprise.
public struct MonoPaletteStateView: View {
    let state: MonoPaletteState

    public init(_ state: MonoPaletteState) {
        self.state = state
    }

    public var body: some View {
        Group {
            switch state {
            case .empty(let title, let message, let symbol):
                MonoStateView(.empty, title: title, message: message, symbol: symbol, layout: .stacked)
            case .loading:
                MonoStateView(.loading, title: "Searching", layout: .stacked)
            case .noResults(let query):
                MonoStateView(
                    .empty, title: "No results",
                    detail: String(localized: "Nothing matches “\(Self.shortened(query))”."),
                    symbol: "magnifyingglass", layout: .stacked
                )
            case .error(let detail, let retry):
                MonoStateView(
                    .error, title: "The search could not run", detail: detail, layout: .stacked,
                    actionTitle: retry == nil ? nil : "Try Again", action: retry
                )
            case .permissionNeeded(let title, let message, let actionTitle, let action):
                MonoStateView(
                    .locked, title: title, message: message, layout: .stacked,
                    actionTitle: actionTitle, action: action
                )
            }
        }
        .padding(.horizontal, MonoSpacing.xxl)
        .frame(maxWidth: .infinity)
        .frame(height: MonoPaletteLayout.stateHeight - 2 * MonoSpacing.tight)
    }

    /// A long query is not repeated in full.
    nonisolated static func shortened(_ query: String, limit: Int = 32) -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > limit ? String(trimmed.prefix(limit)) + "…" : trimmed
    }
}

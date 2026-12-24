// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import SwiftUI

// The palette's views. They draw what `CommandPaletteModel` says and send it
// clicks; they decide nothing. The keys are the panel's: it hands them to the
// model before the search field sees them.
//
// Built from the design system's palette: the field with MONO's mark, rows
// under one highlight that travels, the actions menu as a level inside the
// panel, a confirmation that takes the place of its row. What a view shows
// for a given state of the model is decided in `CommandPalettePresentation`
// (CommandPalettePresentation.swift), which is plain data and is tested.

/// Sizes of the palette. One place, so a restyle touches one file.
public enum CommandPaletteMetrics {
    /// The field, the footer and the two lines between them and the results.
    public static let chromeHeight: CGFloat = MonoPaletteFieldSize.large.height + MonoPaletteLayout.footerHeight + 2
    /// The note under the results about a file search that could not run.
    public static let noteHeight: CGFloat = 28
    /// Under this width the palette keeps one key hint and drops the ⌘-digits.
    public static let compactWidth: CGFloat = 480
    static let listPadding: CGFloat = MonoSpacing.tight
    /// Height of a state inside the results area, whose padding makes it 176.
    static let stateAreaHeight: CGFloat = MonoPaletteLayout.stateHeight - 2 * listPadding

    /// Height of the list for these sections: what the results area takes
    /// before it is clamped to `resultsHeightRange`.
    public static func listHeight(
        sections: [(hasHeader: Bool, rows: Int)], rowHeight: CGFloat, showsNote: Bool
    ) -> CGFloat {
        var height = listPadding * 2
        for section in sections where section.rows > 0 {
            if section.hasHeader { height += MonoPaletteLayout.sectionHeaderHeight }
            height += CGFloat(section.rows) * rowHeight
        }
        if showsNote { height += noteHeight }
        return height
    }

    /// The most height the area under the search field may take.
    public static func maximumContentHeight(paletteHeight: CGFloat) -> CGFloat {
        max(paletteHeight - chromeHeight, 60)
    }

    /// The heights between which the results area varies. It never goes
    /// under the height of a state (176 points) while the display allows
    /// it, so typing does not make the palette jump between "nothing yet",
    /// "no result" and "two results".
    public static func resultsHeightRange(paletteHeight: CGFloat) -> ClosedRange<CGFloat> {
        let maximum = maximumContentHeight(paletteHeight: paletteHeight)
        return min(MonoPaletteLayout.stateHeight, maximum)...maximum
    }
}

// MARK: - Window content

/// What the panel hosts: the palette at the top of a transparent area as
/// tall as the palette may become. A click in the empty part closes it.
struct CommandPaletteWindowContent: View {
    let model: CommandPaletteModel
    /// Held by the panel's controller, one per presentation.
    let presence: MonoPanelPresence
    /// What the palette showed when it closed, while its image fades.
    let exit: CommandPaletteExit

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { model.close(.lostFocus) }
                .accessibilityHidden(true)
            // While it leaves, the same view draws the frozen copy: the
            // model is being emptied, and what fades is what was there.
            CommandPaletteSurface(model: exit.frozen ?? model)
                // Laid out at its final size on the first frame; it fades in
                // and rises six points. The field has the keyboard from the
                // moment the window is ordered in, not when this ends.
                .monoPanelPresence(presence)
                .accessibilityHidden(exit.frozen != nil)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// The palette on its floating surface, with the margin its shadow needs and
/// the actions menu above its footer.
public struct CommandPaletteSurface: View {
    let model: CommandPaletteModel

    public init(model: CommandPaletteModel) {
        self.model = model
    }

    public var body: some View {
        CommandPaletteView(model: model)
            .monoElevated(.panel)
            .monoPalettePopover(isPresented: model.level == .actions) {
                CommandActionsMenu(model: model)
            }
            .padding(CommandPanelLayout.shadowMargin)
    }
}

// MARK: - Palette

/// Search field, then whatever the current level shows, then the key hints.
public struct CommandPaletteView: View {
    let model: CommandPaletteModel

    public init(model: CommandPaletteModel) {
        self.model = model
    }

    public var body: some View {
        let isCompact = model.paletteSize.width < CommandPaletteMetrics.compactWidth
        MonoPalettePanel(
            selection: CommandPalettePresentation.highlight(level: model.level, selectedID: model.selectedID),
            generation: CommandPalettePresentation.generation(forQuery: model.query),
            resultsHeight: CommandPaletteMetrics.resultsHeightRange(paletteHeight: model.paletteSize.height)
        ) {
            CommandFieldRow(model: model)
        } content: {
            CommandContent(model: model, isCompact: isCompact)
        } footer: {
            CommandFooter(model: model, isCompact: isCompact)
        }
        .frame(width: model.paletteSize.width)
        .accessibilityLabel("Command palette")
    }
}

// MARK: - Field

/// The field: MONO's mark, the text, and at its trailing edge what the
/// palette is doing with it. The keys are taken by the panel before the
/// field sees them, so the field passes none on.
struct CommandFieldRow: View {
    @Bindable var model: CommandPaletteModel

    var body: some View {
        MonoPaletteField(
            text: $model.query, prompt: "Search or calculate", focusRequest: model.focusRequest
        ) {
            CommandFieldStatusView(status: CommandPalettePresentation.fieldStatus(
                isRunningAction: model.isRunningAction, query: model.query,
                sections: model.sections, fileSearch: model.fileSearch
            ))
        }
    }
}

struct CommandFieldStatusView: View {
    let status: CommandFieldStatus

    var body: some View {
        switch status {
        case .idle:
            MonoPaletteStatusView(.idle)
        case .running:
            // The system's indicator, which exists only while a command runs.
            ProgressView()
                .controlSize(.small)
                .frame(height: 22)
                // Its own key: "Running" is the state of a module, and reads
                // as that in French (QA3-77).
                .accessibilityLabel("Running the command")
        case .searchingFiles:
            MonoPaletteStatusView(.searching)
        case .calculator:
            MonoPaletteStatusView(.mode(title: String(localized: "Calculator"), symbol: "equal"))
        case .count(let count):
            MonoPaletteStatusView(.count(count))
        }
    }
}

// MARK: - Content

/// The area under the field: the list, a state that explains why there is
/// none, or what happened to the command that was just run.
struct CommandContent: View {
    let model: CommandPaletteModel
    let isCompact: Bool

    var body: some View {
        VStack(spacing: 0) {
            switch CommandPalettePresentation.area(level: model.level, state: model.state) {
            case .list:
                CommandResultsList(model: model, isCompact: isCompact)
            case .notice:
                CommandNoticeView(model: model)
            case .blank:
                // A first search is in flight and is not slow yet: nothing
                // is said, and nothing moves.
                Color.clear.frame(height: CommandPaletteMetrics.stateAreaHeight)
            case .hint:
                CommandStateArea(MonoPaletteStateView(.empty(
                    title: "Search or calculate",
                    message: "Applications, MONO commands and files by name. Type 12 * 4 for a result.",
                    symbol: "command"
                )))
            case .searching:
                CommandStateArea(MonoPaletteStateView(.loading))
            case .noResults:
                CommandStateArea(MonoPaletteStateView(.noResults(query: model.query)))
            case .filesUnavailable:
                CommandStateArea(MonoStateView(
                    .error, title: "Files cannot be searched",
                    message: "No application or command matches, and the Spotlight index of this Mac is not available.",
                    layout: .stacked
                ))
            }
        }
        .frame(maxWidth: .infinity)
        // Said once the list has stopped changing, not at every keystroke:
        // one task per state of the list, cancelled by the next.
        .task(id: CommandPalettePresentation.settledKey(
            query: model.query, count: model.results.count, state: model.state
        )) {
            // With the row the cursor rests on: it is selected without an
            // arrow key, so nothing else would ever say it (QA3-73).
            guard let summary = CommandPalettePresentation.settledAnnouncement(
                query: model.query, count: model.results.count, state: model.state,
                selected: model.selectedResult.map { result in
                    CommandFormat.accessibilityLabel(of: result) {
                        Bundle.main.localizedString(forKey: $0, value: nil, table: nil)
                    }
                }
            ) else { return }
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { MonoAnnouncement.post(summary, priority: .low) }
        }
    }
}

/// A state of the results area, at the one height every state has.
struct CommandStateArea<Content: View>: View {
    let content: Content

    init(_ content: Content) {
        self.content = content
    }

    var body: some View {
        content
            .padding(.horizontal, MonoSpacing.xxl)
            .frame(maxWidth: .infinity)
            .frame(height: CommandPaletteMetrics.stateAreaHeight)
    }
}

// MARK: - Results

struct CommandResultsList: View {
    let model: CommandPaletteModel
    let isCompact: Bool

    var body: some View {
        let sections = model.sections
        ForEach(sections) { section in
            CommandSectionView(
                section: section,
                firstIndex: CommandPalettePresentation.firstIndex(of: section.id, in: sections),
                model: model, isCompact: isCompact
            )
        }
        if model.fileSearch == .unavailable { CommandFileNoteView() }
    }
}

struct CommandSectionView: View {
    let section: CommandSection
    let firstIndex: Int
    let model: CommandPaletteModel
    let isCompact: Bool

    var body: some View {
        MonoResultSectionHeader(
            LocalizedStringKey(CommandPalettePresentation.headerTitle(of: section.id)),
            count: CommandPalettePresentation.headerCount(of: section)
        )
        ForEach(Array(section.results.enumerated()), id: \.element.id) { offset, result in
            row(result, index: firstIndex + offset)
                .monoPaletteItem(result.id)
        }
    }

    @ViewBuilder
    private func row(_ result: CommandResult, index: Int) -> some View {
        let isSelected = result.id == model.selectedID
        if let pending = model.confirmation, pending.result.id == result.id {
            CommandConfirmationRow(model: model, pending: pending, isCompact: isCompact)
        } else if result.kind == .calculation {
            CommandCalculatorRow(result: result, isSelected: isSelected) { model.activate(result) }
        } else {
            CommandRowView(
                result: result, index: index, isSelected: isSelected, icons: model.icons,
                showsQuickPick: !isCompact, action: { model.activate(result) }
            )
            .contextMenu {
                ForEach(CommandSecondaryAction.actions(for: result)) { action in
                    Button(LocalizedStringKey(action.title)) { model.perform(action, on: result) }
                }
            }
            .commandRowActions(result: result, model: model)
        }
    }
}

private extension View {
    /// What ⌘K offers, as VoiceOver actions of the row.
    func commandRowActions(result: CommandResult, model: CommandPaletteModel) -> some View {
        let secondary = CommandSecondaryAction.actions(for: result).dropFirst()
        return accessibilityAction { model.activate(result) }
            .accessibilityActions {
                ForEach(Array(secondary)) { action in
                    Button(LocalizedStringKey(action.title)) { model.perform(action, on: result) }
                }
            }
    }
}

/// One result: an application's or a file's own icon, or the symbol of a
/// command; the title with what matched set heavier; a second line; and at
/// the trailing edge the ⌘-digit that runs it.
///
/// `isSelected` is the list's cursor, moved by the arrow keys while the text
/// focus stays in the search field. The row does not draw it: the list's
/// highlight does, and the row adds the Return cap. A command that cannot
/// run stays in the list with its reason and a pill.
public struct CommandRowView: View {
    let result: CommandResult
    let index: Int
    let isSelected: Bool
    let icons: CommandIconCache
    let showsQuickPick: Bool
    var action: (() -> Void)?

    public init(
        result: CommandResult, index: Int, isSelected: Bool, icons: CommandIconCache,
        showsQuickPick: Bool = true, action: (() -> Void)? = nil
    ) {
        self.result = result
        self.index = index
        self.isSelected = isSelected
        self.icons = icons
        self.showsQuickPick = showsQuickPick
        self.action = action
    }

    public var body: some View {
        let description = CommandRowDescription(result: result, isSelected: isSelected) {
            Bundle.main.localizedString(forKey: $0, value: nil, table: nil)
        }
        MonoResultRow(
            title: result.title,
            matches: MonoMatchedText.ranges(in: result.title, offsets: result.titleRanges),
            subtitle: result.block == nil ? result.subtitle : nil,
            subtitleTruncation: result.kind == .file ? .middle : .tail,
            isFavourite: result.isFavourite,
            isSelected: isSelected,
            availability: availability,
            action: action,
            leading: { CommandResultIcon(result: result, icons: icons) },
            trailing: { quickPick }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: description.label))
        .accessibilityHint(Text(verbatim: description.hint))
        .accessibilityAddTraits(description.isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// The reason is the row's own second line, already in the user's
    /// language: the row says why before Return is pressed.
    private var availability: MonoResultAvailability {
        let reason = Text(verbatim: result.subtitle ?? "")
        switch result.block {
        case .unavailable: return .blocked(reason)
        case .permissionRequired: return .needsPermission(reason)
        case nil: return .available
        }
    }

    @ViewBuilder
    private var quickPick: some View {
        if showsQuickPick, let keys = CommandPalettePresentation.quickPickKeys(index: index, result: result) {
            Text(verbatim: keys)
                .font(MonoFont.metric(size: 11, weight: .regular))
                .monoTextColor(.secondary)
                .lineLimit(1)
                .accessibilityHidden(true)
        }
    }
}

/// The leading square of a row: an application's or a file type's own icon,
/// MONO's mark for a command of MONO itself, or the symbol of a command.
struct CommandResultIcon: View {
    let result: CommandResult
    let icons: CommandIconCache
    @ViewState private var image: NSImage?

    var body: some View {
        Group {
            switch result.icon {
            case .symbol(let name):
                if CommandPalettePresentation.isMonoCommand(result) {
                    MonoResultIcon.mono
                } else {
                    MonoResultIcon(symbol: name)
                }
            case .application:
                // A placeholder of the same size: nothing jumps when it arrives.
                MonoResultIcon(image: image ?? icons.cached(result.icon))
            case .file(_, let isFolder):
                MonoResultIcon(image: image ?? icons.cached(result.icon), placeholderSymbol: isFolder ? "folder" : "doc")
            }
        }
        .task(id: result.icon) { image = await icons.image(for: result.icon) }
    }
}

/// The calculation, as a result: the expression as typed, the value in
/// large tabular digits, a button that copies it. An expression that has no
/// value yet is shown calmly, with the reason.
struct CommandCalculatorRow: View {
    let result: CommandResult
    let isSelected: Bool
    let onCopy: () -> Void

    var body: some View {
        switch result.payload {
        case .calculation(let expression, let value):
            MonoCalculatorResult(
                expression: expression, outcome: .value(value.formatted), isSelected: isSelected, onCopy: onCopy
            )
        case .calculationError(let expression, _):
            MonoCalculatorResult(
                expression: expression, outcome: .invalid(reason: Text(verbatim: result.title), at: nil)
            )
        default:
            EmptyView()
        }
    }
}

/// Under the results: files were not searched, and why. The only place this
/// is said, so it is in the primary colour with a glyph, not a quiet aside.
struct CommandFileNoteView: View {
    var body: some View {
        HStack(spacing: MonoSpacing.tight) {
            MonoIcon(MonoTone.caution.symbol, scale: .small).monoTextColor(.tone(.caution))
            Text("Files cannot be searched: the Spotlight index is not available.")
                .monoText(.caption, .primary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, MonoSpacing.snug)
        .frame(height: CommandPaletteMetrics.noteHeight)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Secondary actions

/// The actions of the selected result, in the design system's menu: a level
/// inside the palette, above the footer. Reached with ⌘K or Tab; Escape goes
/// back to the list, which recedes meanwhile.
struct CommandActionsMenu: View {
    let model: CommandPaletteModel

    var body: some View {
        let actions = model.secondaryActions
        MonoActionMenu(
            subject: model.selectedResult?.title,
            items: CommandPalettePresentation.menuItems(for: actions),
            selection: actions.indices.contains(model.selectedActionIndex)
                ? actions[model.selectedActionIndex].id : nil,
            width: min(288, model.paletteSize.width - 2 * MonoSpacing.sm)
        ) { item in
            guard let result = model.selectedResult, let action = actions.first(where: { $0.id == item.id }) else { return }
            model.perform(action, on: result)
        }
    }
}

// MARK: - Confirmation

/// Asked before a destructive command runs, in the place of its row: same
/// height, same position, the highlight stays where it was. Cancel has the
/// keyboard first: pressing Return twice by reflex cancels. The arrows move
/// to the other answer, and the Return cap moves with them.
struct CommandConfirmationRow: View {
    let model: CommandPaletteModel
    let pending: CommandConfirmation
    let isCompact: Bool

    var body: some View {
        MonoDestructiveConfirmation(
            Text("Run “\(CommandPalettePresentation.confirmationSubject(pending.result.title))”?"),
            // A narrow palette keeps the question whole and says the
            // consequence in the tooltip and to VoiceOver.
            consequence: isCompact ? nil : Text(Self.consequence),
            symbol: CommandPalettePresentation.symbol(of: pending.result) ?? "exclamationmark.triangle",
            confirmTitle: "Run",
            confirmKeys: pending.choice == .confirm && !isCompact ? ["↩"] : [],
            cancelKeys: pending.choice == .cancel && !isCompact ? ["↩"] : [],
            defaultAnswer: pending.choice == .confirm ? .confirm : .cancel,
            onConfirm: { model.confirmPending() },
            onCancel: { model.backToResults() }
        )
        .help(Self.consequence)
        .accessibilityLabel("Confirmation")
        .accessibilityHint(Text(Self.consequence))
        // The question, the command's name and what it costs, then the
        // answer under the keyboard: the model says only "Cancel" (QA3-73).
        .onAppear {
            MonoAnnouncement.post(
                CommandPalettePresentation.confirmationAnnouncement(
                    title: pending.result.title, isCancelSelected: pending.choice == .cancel
                ) { Bundle.main.localizedString(forKey: $0, value: nil, table: nil) },
                priority: .high
            )
        }
    }

    private static let consequence: LocalizedStringKey =
        "It deletes or discards something and cannot be undone from here."
}

// MARK: - Notice

/// Why a command did not run, or what went wrong when it did: the command
/// itself at the top, as the row it was, and under it the reason in full
/// and the one thing that can be done about it.
struct CommandNoticeView: View {
    let model: CommandPaletteModel

    var body: some View {
        if let notice = model.notice {
            let kind = CommandNoticePresentation(notice.kind)
            VStack(alignment: .leading, spacing: 0) {
                MonoResultSectionHeader(LocalizedStringKey(kind.heading))
                MonoResultRow(
                    title: notice.title,
                    subtitle: subject?.block == nil ? subject?.subtitle : nil,
                    isSelected: false, drawsSelection: false, availability: .available, action: nil,
                    leading: {
                        if let subject {
                            CommandResultIcon(result: subject, icons: model.icons)
                        } else {
                            MonoResultIcon(symbol: kind.symbol, tone: kind.tone)
                        }
                    },
                    trailing: { MonoStatusPill(LocalizedStringKey(kind.pill), tone: kind.tone, symbol: kind.pillSymbol) }
                )
                .allowsHitTesting(false)
                CommandNoticeBody(
                    message: notice.message, kind: kind,
                    actionTitle: model.noticeActionTitle ?? "Open System Settings"
                ) { model.performNoticeAction() }
            }
            .frame(maxWidth: .infinity, minHeight: CommandPaletteMetrics.stateAreaHeight, alignment: .topLeading)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(LocalizedStringKey(kind.heading)))
            .onAppear {
                MonoAnnouncement.post(
                    CommandPalettePresentation.announcement(for: notice) {
                        Bundle.main.localizedString(forKey: $0, value: nil, table: nil)
                    },
                    priority: .high
                )
            }
        }
    }

    /// The row the notice is about, when it is still listed.
    private var subject: CommandResult? {
        guard let selected = model.selectedResult, selected.title == model.notice?.title else { return nil }
        return selected
    }
}

/// The reason of a notice, in full, aligned with the title above it, and
/// its action when it has one.
struct CommandNoticeBody: View {
    let message: String
    let kind: CommandNoticePresentation
    /// English key of what the button does: "Open System Settings", or the
    /// step the app shell offers instead (Windows' own explanation).
    var actionTitle: String = "Open System Settings"
    let action: () -> Void
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoMetrics) private var metrics

    var body: some View {
        HStack(alignment: .top, spacing: metrics.itemSpacing + 2) {
            MonoIcon(kind.symbol, scale: .regular)
                .foregroundStyle(theme.color(kind.tone, neutral: theme.textSecondary))
                .frame(width: MonoRowIcon.side(for: metrics))
            VStack(alignment: .leading, spacing: MonoSpacing.snug) {
                // What must be read to act is in the primary colour.
                Text(verbatim: message)
                    .font(MonoFont.body)
                    .foregroundStyle(theme.textPrimary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if kind.hasAction {
                    HStack(spacing: MonoSpacing.sm) {
                        Button(LocalizedStringKey(actionTitle), action: action)
                            .buttonStyle(.mono(.primary))
                        ShortcutBadge(["↩"]).accessibilityHidden(true)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, metrics.rowPadding)
        .padding(.top, MonoSpacing.xs)
        .padding(.bottom, MonoSpacing.md)
    }
}

// MARK: - Footer

/// The keys of the current level, and Escape at the trailing edge. The same
/// actions are on each row for VoiceOver; the caps are a reminder for the
/// eyes. On a narrow display only the first hint is kept.
struct CommandFooter: View {
    let model: CommandPaletteModel
    let isCompact: Bool

    var body: some View {
        let hints = CommandPalettePresentation.hints(
            level: model.level, selected: model.selectedResult,
            confirmation: model.confirmation?.choice, notice: model.notice?.kind,
            noticeActionTitle: model.noticeActionTitle
        )
        MonoPaletteFooter {
            ForEach(isCompact ? Array(hints.prefix(1)) : hints) { hint in
                MonoKeyHint(hint.keys, label: LocalizedStringKey(hint.label))
            }
        } trailing: {
            MonoKeyHint(["esc"], label: model.level == .results ? "Close" : "Back")
                .accessibilityHidden(true)
        }
    }

    /// What Return does on a result, in a few words (an English key).
    static func verb(for result: CommandResult) -> String {
        CommandPalettePresentation.verb(for: result)
    }
}

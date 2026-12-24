// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import MonoDesignSystem
import SwiftUI

// What the palette's views show for a given state of the model, as plain
// values. Nothing here draws and nothing here changes the model: the views
// ask, and the tests ask the same questions.

/// What the trailing edge of the search field says.
public enum CommandFieldStatus: Equatable, Sendable {
    case idle
    /// A command is running; Return waits for it.
    case running
    /// Results are listed and files are still being looked for.
    case searchingFiles
    /// The text is read as a calculation.
    case calculator
    /// How many results are listed.
    case count(Int)
}

/// What the area under the field holds.
public enum CommandContentArea: Equatable, Sendable {
    case list
    /// The command that was run, and why it did not go through.
    case notice
    /// A first search is in flight and not slow yet: nothing is said.
    case blank
    case hint
    case searching
    case noResults
    case filesUnavailable
}

/// A key and what it does, for the footer.
public struct CommandKeyHint: Identifiable, Equatable, Sendable {
    public let keys: [String]
    /// English key.
    public let label: String

    public var id: String { keys.joined() + label }

    public init(_ keys: [String], _ label: String) {
        self.keys = keys
        self.label = label
    }
}

/// How a notice is worded and marked, by kind. Three kinds, three glyphs,
/// three words: none is told from another by its colour.
public struct CommandNoticePresentation: Equatable, Sendable {
    /// English key of the heading above the command.
    public let heading: String
    /// English key of the pill on the command's row.
    public let pill: String
    public let pillSymbol: String
    /// The glyph in front of the reason.
    public let symbol: String
    public let tone: MonoTone
    /// Return, or the button, opens System Settings.
    public let hasAction: Bool

    public init(_ kind: CommandNotice.Kind) {
        switch kind {
        case .permission:
            heading = "Permission needed"
            pill = "Locked"
            pillSymbol = "lock.fill"
            symbol = "lock.fill"
            tone = .caution
            hasAction = true
        case .unavailable:
            heading = "Not available now"
            pill = "Blocked"
            pillSymbol = "nosign"
            symbol = "nosign"
            tone = .neutral
            hasAction = false
        case .failure:
            heading = "It did not work"
            pill = "Failed"
            pillSymbol = "xmark"
            symbol = MonoTone.critical.symbol
            tone = .critical
            hasAction = false
        }
    }
}

/// What VoiceOver is given for a row. The views apply it; the tests read it.
public struct CommandRowDescription: Equatable, Sendable {
    /// Title, second line or reason, "Favourite", "Not available now".
    public let label: String
    /// What Return does, or how to learn why it does nothing.
    public let hint: String
    public let isSelected: Bool
    /// English keys of the actions offered besides Return.
    public let actions: [String]

    @MainActor
    public init(result: CommandResult, isSelected: Bool, localize: @MainActor (String) -> String) {
        label = CommandFormat.accessibilityLabel(of: result, localize: localize)
        switch result.block {
        case .permissionRequired: hint = localize("Press Return to see how to allow it")
        case .unavailable: hint = localize("Press Return to see why")
        case nil: hint = result.isActionable ? localize(CommandPalettePresentation.verb(for: result)) : ""
        }
        self.isSelected = isSelected
        actions = CommandSecondaryAction.actions(for: result).dropFirst().map(\.title)
    }
}

@MainActor
public enum CommandPalettePresentation {
    // MARK: Selection

    /// The row the highlight rests on. A notice takes the place of the
    /// list, so nothing is highlighted under it; a confirmation keeps the
    /// identifier of its row, so the highlight stays where it was.
    public static func highlight(level: CommandLevel, selectedID: String?) -> String? {
        level == .notice ? nil : selectedID
    }

    /// Changes when the list is replaced, which is when the text changes:
    /// the highlight then jumps to the selection instead of crossing rows
    /// that have nothing to do with each other. Results that arrive for the
    /// same text (files) keep it, and so does a favourite being toggled.
    public nonisolated static func generation(forQuery query: String) -> Int {
        // A plain hash, the same from one launch to the next.
        var hash: UInt64 = 5381
        for byte in query.utf8 { hash = hash &* 33 &+ UInt64(byte) }
        return Int(truncatingIfNeeded: hash)
    }

    /// Position of a section's first row among all rows, for the ⌘-digits.
    public nonisolated static func firstIndex(of id: CommandSectionID, in sections: [CommandSection]) -> Int {
        var index = 0
        for section in sections {
            if section.id == id { break }
            index += section.results.count
        }
        return index
    }

    /// "⌘3" for the rows ⌘-digits reach. Nothing for a row Return does
    /// nothing on, and nothing past the ninth.
    public nonisolated static func quickPickKeys(index: Int, result: CommandResult) -> String? {
        guard index >= 0, index < 9, result.isActionable else { return nil }
        return "⌘\(index + 1)"
    }

    // MARK: Field and area

    public nonisolated static func fieldStatus(
        isRunningAction: Bool, query: String, sections: [CommandSection], fileSearch: CommandFileSearchState
    ) -> CommandFieldStatus {
        if isRunningAction { return .running }
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .idle }
        if sections.contains(where: { $0.id == .calculator }) { return .calculator }
        let count = sections.reduce(0) { $0 + $1.results.count }
        guard count > 0 else { return .idle }
        // What is listed stays while files are looked for: the field says
        // that more may come.
        return fileSearch == .slow ? .searchingFiles : .count(count)
    }

    public nonisolated static func area(level: CommandLevel, state: CommandPaletteState) -> CommandContentArea {
        if level == .notice { return .notice }
        switch state {
        case .results: return .list
        case .hint: return .hint
        case .pending: return .blank
        case .searching: return .searching
        case .noResults: return .noResults
        case .filesUnavailable: return .filesUnavailable
        }
    }

    // MARK: Sections and rows

    /// English key of a section's header. The ranked results, which the
    /// model leaves untitled, are "Results".
    public nonisolated static func headerTitle(of id: CommandSectionID) -> String {
        switch id {
        case .calculator: "Calculator"
        case .favourites: "Favourites"
        case .recents: "Recently Used"
        case .results: "Results"
        case .commands: "Commands"
        case .files: "Files"
        }
    }

    /// The count next to a header, where it tells something: not for one
    /// calculation, not for a single row.
    public nonisolated static func headerCount(of section: CommandSection) -> Int? {
        section.id == .calculator || section.results.count < 2 ? nil : section.results.count
    }

    /// A command of MONO itself, not of one of its modules: it carries the mark.
    public nonisolated static func isMonoCommand(_ result: CommandResult) -> Bool {
        if case .action(let action) = result.payload { return action.category == .general }
        return false
    }

    public nonisolated static func symbol(of result: CommandResult) -> String? {
        if case .symbol(let name) = result.icon { return name }
        return nil
    }

    /// What Return does on a result, in a few words (an English key).
    public nonisolated static func verb(for result: CommandResult) -> String {
        switch result.payload {
        case .application: "Open Application"
        case .file(let hit) where hit.runsWhenOpened: "Show in Finder"
        case .file: "Open File"
        case .action: "Run"
        case .calculation, .calculationError: "Copy Result"
        }
    }

    public static func menuItems(for actions: [CommandSecondaryAction]) -> [MonoActionMenuItem] {
        actions.enumerated().map { index, action in
            MonoActionMenuItem(
                id: action.id, title: LocalizedStringKey(action.title), symbol: action.symbolName,
                keys: index < 9 ? ["⌘", "\(index + 1)"] : [],
                startsGroup: index > 0 && (action == .addFavourite || action == .removeFavourite)
            )
        }
    }

    /// The command's title as it goes in "Run “…”?": without the ellipsis
    /// that says a confirmation follows.
    public nonisolated static func confirmationSubject(_ title: String) -> String {
        var subject = title.trimmingCharacters(in: .whitespacesAndNewlines)
        while subject.hasSuffix("…") || subject.hasSuffix(".") {
            subject = String(subject.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        return subject
    }

    // MARK: Footer

    public nonisolated static func hints(
        level: CommandLevel, selected: CommandResult?,
        confirmation: CommandConfirmationChoice?, notice: CommandNotice.Kind?,
        noticeActionTitle: String? = nil
    ) -> [CommandKeyHint] {
        switch level {
        case .results:
            guard let selected, selected.isActionable else { return [] }
            if selected.block != nil {
                // Return does not run it: it says why, and what lifts it.
                return [CommandKeyHint(["↩"], "Show Why"), CommandKeyHint(["⌘", "K"], "Actions")]
            }
            var hints = [CommandKeyHint(["↩"], verb(for: selected)), CommandKeyHint(["⌘", "K"], "Actions")]
            if selected.isRememberable {
                hints.append(CommandKeyHint(["⌘", "D"], selected.isFavourite ? "Unfavourite" : "Favourite"))
            }
            return hints
        case .actions:
            return [CommandKeyHint(["↩"], "Choose"), CommandKeyHint(["↑", "↓"], "Navigate")]
        case .confirmation:
            return [
                CommandKeyHint(["↩"], confirmation == .confirm ? "Run" : "Cancel"),
                CommandKeyHint(["↑", "↓"], "Choose"),
            ]
        case .notice:
            if case .permission = notice { return [CommandKeyHint(["↩"], noticeActionTitle ?? "Open System Settings")] }
            return []
        }
    }

    // MARK: Announcements

    /// Identifies a state of the list worth saying aloud once it holds.
    public nonisolated static func settledKey(query: String, count: Int, state: CommandPaletteState) -> String {
        "\(generation(forQuery: query)):\(count):\(state)"
    }

    /// "4 results", "No results", or nothing when nothing was typed or the
    /// search has not answered yet.
    ///
    /// - Parameter selected: what the row under the cursor reads as. The
    ///   first row (a result, a calculation) is selected without a key
    ///   press, so it is said with the count.
    public nonisolated static func settledAnnouncement(
        query: String, count: Int, state: CommandPaletteState, selected: String? = nil,
        localize: (String) -> String = { Bundle.main.localizedString(forKey: $0, value: nil, table: nil) }
    ) -> String? {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        switch state {
        case .results:
            let total = count == 1 ? localize("1 result") : String(format: localize("%lld results"), count)
            guard let selected, !selected.isEmpty else { return total }
            return "\(total). \(selected)"
        case .noResults:
            return localize("No results")
        case .filesUnavailable:
            return localize("Files cannot be searched")
        case .hint, .pending, .searching:
            return nil
        }
    }

    /// What is said when a destructive command asks before it runs: the
    /// question with the command's name, what it costs, and which answer
    /// Return would give.
    public static func confirmationAnnouncement(
        title: String, isCancelSelected: Bool, localize: (String) -> String
    ) -> String {
        let question = String(format: localize("Run “%@”?"), confirmationSubject(title))
        let consequence = localize("It deletes or discards something and cannot be undone from here.")
        let answer = localize(isCancelSelected ? "Cancel" : "Run")
        return "\(question) \(consequence) \(answer)"
    }

    /// What is said when a notice takes the place of the list.
    public static func announcement(for notice: CommandNotice, localize: @MainActor (String) -> String) -> String {
        let heading = localize(CommandNoticePresentation(notice.kind).heading)
        return "\(heading). \(notice.title). \(notice.message)"
    }
}

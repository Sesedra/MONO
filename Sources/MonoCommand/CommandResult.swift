// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore

public enum CommandResultKind: String, Sendable {
    case application, command, file, calculation
}

/// What a row shows in its leading square.
public enum CommandIcon: Equatable, Sendable {
    case symbol(String)
    /// The icon of the application bundle at this path.
    case application(path: String)
    /// The system icon for a file of this name. The file is not touched.
    case file(name: String, isFolder: Bool)
}

/// Why a command cannot run right now.
public enum CommandBlock: Equatable, Sendable {
    /// `reason` is an English key.
    case unavailable(reason: String)
    case permissionRequired(PermissionKind)
}

public enum CommandPayload: Equatable, Sendable {
    case application(CommandApplication)
    case action(ModuleAction)
    case file(CommandFileHit)
    case calculation(expression: String, result: CalculatorResult)
    case calculationError(expression: String, error: CalculatorError)
}

/// One row of the palette. Texts are already in the user's language.
public struct CommandResult: Identifiable, Equatable, Sendable {
    /// `app:<identifier>`, `action:<identifier>`, `file:<path>` or `calculation`.
    public let id: String
    public let kind: CommandResultKind
    public let title: String
    public let subtitle: String?
    /// Character offsets of the title that matched the query.
    public let titleRanges: [Range<Int>]
    public let icon: CommandIcon
    public let payload: CommandPayload
    /// Set for a command that is shown but cannot run.
    public var block: CommandBlock?
    public var isFavourite: Bool
    /// Text score plus usage. Zero for rows that were not searched for.
    public let score: Int

    public init(
        id: String, kind: CommandResultKind, title: String, subtitle: String? = nil,
        titleRanges: [Range<Int>] = [], icon: CommandIcon, payload: CommandPayload,
        block: CommandBlock? = nil, isFavourite: Bool = false, score: Int = 0
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.titleRanges = titleRanges
        self.icon = icon
        self.payload = payload
        self.block = block
        self.isFavourite = isFavourite
        self.score = score
    }

    public var isDestructive: Bool {
        if case .action(let action) = payload { return action.isDestructive }
        return false
    }

    /// Applications and commands can be favourites and are remembered when
    /// used. Files and calculations never are.
    /// An application known only by its path (a bundle without a bundle
    /// identifier) is not: a path is never stored (`CommandUsageStore.canRemember`).
    public var isRememberable: Bool { (kind == .application || kind == .command) && !id.contains("/") }

    /// Whether Return does anything on this row.
    public var isActionable: Bool {
        if case .calculationError = payload { return false }
        return true
    }

    public static func identifier(forApplication id: String) -> String { "app:\(id)" }
    public static func identifier(forAction id: String) -> String { "action:\(id)" }
    public static func identifier(forFile path: String) -> String { "file:\(path)" }
    public static let calculationIdentifier = "calculation"
}

public enum CommandSectionID: String, Sendable {
    case calculator, favourites, recents, results, commands, files
}

public struct CommandSection: Identifiable, Equatable, Sendable {
    public let id: CommandSectionID
    public var results: [CommandResult]

    public init(id: CommandSectionID, results: [CommandResult]) {
        self.id = id
        self.results = results
    }

    /// English key of the header. `nil`: no header.
    public var title: String? {
        switch id {
        case .calculator: "Calculator"
        case .favourites: "Favourites"
        case .recents: "Recently Used"
        case .results: nil
        case .commands: "Commands"
        case .files: "Files"
        }
    }
}

/// What can be done with a result besides Return.
public enum CommandSecondaryAction: String, CaseIterable, Sendable, Identifiable {
    case openApplication, openFile, run, copyResult, copyPlainNumber, revealInFinder, copyPath, addFavourite, removeFavourite

    public var id: String { rawValue }

    /// English key.
    public var title: String {
        switch self {
        case .openApplication: "Open Application"
        case .openFile: "Open File"
        case .run: "Run"
        case .copyResult: "Copy Result"
        case .copyPlainNumber: "Copy as Plain Number"
        case .revealInFinder: "Show in Finder"
        case .copyPath: "Copy Path"
        case .addFavourite: "Add to Favourites"
        case .removeFavourite: "Remove from Favourites"
        }
    }

    public var symbolName: String {
        switch self {
        case .openApplication: "arrow.up.forward.app"
        case .openFile: "arrow.up.doc"
        case .run: "play"
        case .copyResult: "doc.on.doc"
        case .copyPlainNumber: "number"
        case .revealInFinder: "folder"
        case .copyPath: "link"
        case .addFavourite: "star"
        case .removeFavourite: "star.slash"
        }
    }

    /// The actions offered for `result`, the one Return performs first.
    public static func actions(for result: CommandResult) -> [CommandSecondaryAction] {
        // A favourite that could not be kept is not offered.
        let favourite: [CommandSecondaryAction] = result.isRememberable
            ? [result.isFavourite ? .removeFavourite : .addFavourite] : []
        switch result.payload {
        case .application: return [.openApplication, .revealInFinder, .copyPath] + favourite
        case .action: return [.run] + favourite
        case .file(let hit) where hit.runsWhenOpened: return [.revealInFinder, .copyPath]
        case .file: return [.openFile, .revealInFinder, .copyPath]
        case .calculation: return [.copyResult, .copyPlainNumber]
        case .calculationError: return []
        }
    }
}

/// Which part of the palette the arrow keys and Return act on.
public enum CommandLevel: Equatable, Sendable {
    /// The list of results.
    case results
    /// The secondary actions of the selected result.
    case actions
    /// "Are you sure?" for a destructive command.
    case confirmation
    /// The outcome of a command that did not run or failed.
    case notice
}

public enum CommandConfirmationChoice: Equatable, Sendable {
    case cancel, confirm
}

public struct CommandConfirmation: Equatable, Sendable {
    public let result: CommandResult
    /// Cancel, until the user moves to the other choice.
    public var choice: CommandConfirmationChoice = .cancel
}

/// A message about a command, shown in the palette in place of the list.
public struct CommandNotice: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case unavailable
        case permission(PermissionKind)
        case failure
    }

    public let kind: Kind
    /// What it is about: the command's title.
    public let title: String
    public let message: String
}

public enum CommandFileSearchState: Equatable, Sendable {
    /// No file search for this query.
    case idle
    /// Started, not slow yet: nothing is shown.
    case waiting
    /// Slow enough to say so.
    case slow
    case finished(isComplete: Bool)
    /// The system index cannot be queried.
    case unavailable
}

/// What the area under the search field shows.
public enum CommandPaletteState: Equatable, Sendable {
    /// Nothing typed, nothing to suggest yet.
    case hint
    case results
    /// Nothing found yet and files are still being searched: stays blank.
    case pending
    /// Nothing found yet and the file search is slow.
    case searching
    case noResults
    /// Nothing found, and files could not be searched.
    case filesUnavailable
}

/// Why the palette closes. Decides whether the keyboard is handed back.
public enum CommandCloseReason: Equatable, Sendable {
    /// Escape.
    case escape
    /// The shortcut pressed again, or `hide()` from the app.
    case toggled
    /// The user clicked elsewhere or switched application.
    case lostFocus
    /// Another MONO surface took the keyboard.
    case yielded
    /// Something was copied: the user goes on where they were.
    case completedInPlace
    /// An application, a file or a command was started: it decides where the
    /// keyboard goes next.
    case handedOff
    /// The module stops or the Mac goes to sleep.
    case stopped
}

public enum CommandFocusPolicy {
    /// The application to activate again when the palette closes, if any.
    ///
    /// The palette is a non-activating panel: while it is key, the
    /// application the user came from is still the active one, and macOS
    /// gives its key window the keyboard back as soon as the panel is
    /// ordered out. Nothing has to be done in that case, and nothing is.
    /// The one case that needs an explicit hand-back is MONO itself having
    /// become the active application while the palette was open: then the
    /// application remembered at opening is activated again, but only when
    /// the user simply dismissed the palette or copied something. When they
    /// launched something, ran a command, clicked elsewhere or another MONO
    /// surface took over, where the keyboard goes is not Command's decision.
    public static func applicationToReactivate(
        reason: CommandCloseReason,
        remembered: CommandAppReference?,
        frontmost: CommandAppReference?,
        ownProcessIdentifier: Int32
    ) -> CommandAppReference? {
        switch reason {
        case .escape, .toggled, .completedInPlace: break
        case .lostFocus, .yielded, .handedOff, .stopped: return nil
        }
        guard let remembered, remembered.processIdentifier != ownProcessIdentifier,
              frontmost?.processIdentifier == ownProcessIdentifier
        else { return nil }
        return remembered
    }
}

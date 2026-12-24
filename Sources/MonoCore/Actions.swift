// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Observation

/// What an action reports when it has run. Every action answers explicitly:
/// the caller (Command, a shortcut, a `mono://` URL) never has to guess.
public enum ActionResult: Equatable, Sendable {
    /// Done. `message` is an optional short confirmation (a localisation key).
    case success(message: String? = nil)
    /// Cannot run now, and why (a localisation key): module off, nothing to act on…
    case unavailable(reason: String)
    /// Needs a permission the user has not granted.
    case permissionRequired(PermissionKind)
    /// The user backed out (a confirmation was declined, a picker was dismissed).
    case cancelled
    /// Tried and failed. `message` is for the user; never put private content in it.
    case failed(message: String)

    public var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }
}

/// Whether an action can run right now, without running it. Lets a palette
/// show a blocked command with its explanation instead of hiding it.
public enum ActionAvailability: Equatable, Sendable {
    case available
    case unavailable(reason: String)
    case permissionRequired(PermissionKind)
}

public struct ActionCategory: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let general = ActionCategory(rawValue: "general")
    public static let settings = ActionCategory(rawValue: "settings")
    public static let island = ActionCategory(rawValue: "island")
    public static let clipboard = ActionCategory(rawValue: "clipboard")
    public static let windows = ActionCategory(rawValue: "windows")
    public static let command = ActionCategory(rawValue: "command")

    /// The heading a palette files the category's actions under: an English
    /// localisation key, like every title in MONO ("MONO", "MONO Control",
    /// "Island"…). A category declared by a module MonoCore has never heard
    /// of is headed by its own word, capitalised.
    public var title: String {
        switch self {
        case .general: "MONO"
        case .settings: "MONO Control"
        case .island: "Island"
        case .clipboard: "Clipboard"
        case .windows: "Windows"
        case .command: "Command"
        default: rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }
}

/// Something a module can do on request: "toggle the Island", "open clipboard
/// history", "left half". Actions are how the app shell, shortcuts, the
/// `mono://` scheme and Command reach into modules without knowing them.
public struct ModuleAction: Identifiable, Equatable, Sendable {
    /// Stable, dotted identifier: `island.toggle`, `windows.leftHalf`.
    public let id: String
    /// Localisation key.
    public let title: String
    /// Optional second line (a localisation key).
    public let subtitle: String?
    public let symbolName: String
    /// `nil` for the application shell.
    public let owner: ModuleID?
    public let category: ActionCategory
    /// Extra words a search should match (English; localised by the searcher).
    public let keywords: [String]
    /// Deletes or discards something.
    ///
    /// **Who confirms.** The caller does: whatever runs a destructive action
    /// on the user's behalf (a palette, a menu) asks first, unless it is the
    /// dedicated control the user just pressed. The one exception is an
    /// action that `confirmsItself`. A `mono://` URL never runs a
    /// destructive action, confirmed or not.
    public let isDestructive: Bool
    /// The action shows its own confirmation when it runs and answers
    /// `.cancelled` when the user declines. A caller must not confirm it a
    /// second time. Meaningful only with `isDestructive`.
    public let confirmsItself: Bool
    /// Starts or resumes the recording of personal data (clipboard capture…).
    /// Never run from a `mono://` URL without the user being present.
    public let affectsPrivacy: Bool
    /// Raises a MONO surface that takes the keyboard from the application in
    /// front (the palette, the history, a picker). Whatever the user types
    /// next goes to that surface, and Return acts there: only the user may
    /// ask for it. Never run from a `mono://` URL without the user being
    /// present (QA3-60).
    public let takesKeyboard: Bool

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        symbolName: String,
        owner: ModuleID?,
        category: ActionCategory = .general,
        keywords: [String] = [],
        isDestructive: Bool = false,
        confirmsItself: Bool = false,
        affectsPrivacy: Bool = false,
        takesKeyboard: Bool = false
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.symbolName = symbolName
        self.owner = owner
        self.category = category
        self.keywords = keywords
        self.isDestructive = isDestructive
        self.confirmsItself = confirmsItself
        self.affectsPrivacy = affectsPrivacy
        self.takesKeyboard = takesKeyboard
    }
}

/// The actions currently offered by MONO. Observable, so a command palette
/// stays in sync as modules start and stop.
@MainActor
@Observable
public final class ModuleActionRegistry {
    public typealias Handler = @MainActor () async -> ActionResult

    public private(set) var actions: [ModuleAction] = []
    @ObservationIgnored private var handlers: [String: Handler] = [:]
    @ObservationIgnored private var availabilities: [String: @MainActor () -> ActionAvailability] = [:]
    /// Handlers registered in their plain, synchronous form. `perform` runs
    /// these immediately, as it always did.
    @ObservationIgnored private var immediateHandlers: [String: @MainActor () -> Void] = [:]

    public init() {}

    /// Registers an action. Registering an existing identifier replaces it.
    /// - Parameter availability: asked before running and by palettes that
    ///   list the action. Omitted: always available.
    public func register(
        _ action: ModuleAction,
        availability: (@MainActor () -> ActionAvailability)? = nil,
        handler: @escaping Handler
    ) {
        actions.removeAll { $0.id == action.id }
        actions.append(action)
        handlers[action.id] = handler
        availabilities[action.id] = availability
        immediateHandlers[action.id] = nil
    }

    /// Convenience for actions that cannot fail: reports `.success`.
    public func register(_ action: ModuleAction, handler: @escaping @MainActor () -> Void) {
        register(action, availability: nil) {
            handler()
            return .success()
        }
        immediateHandlers[action.id] = handler
    }

    public func unregister(_ id: String) {
        actions.removeAll { $0.id == id }
        handlers[id] = nil
        availabilities[id] = nil
        immediateHandlers[id] = nil
    }

    public func unregisterAll(ownedBy owner: ModuleID) {
        for action in actions where action.owner == owner {
            handlers[action.id] = nil
            availabilities[action.id] = nil
            immediateHandlers[action.id] = nil
        }
        actions.removeAll { $0.owner == owner }
    }

    public func action(_ id: String) -> ModuleAction? { actions.first { $0.id == id } }

    /// Whether `id` could run now. An unknown identifier is unavailable.
    public func availability(of id: String) -> ActionAvailability {
        guard handlers[id] != nil else { return .unavailable(reason: "This action is not available") }
        return availabilities[id]?() ?? .available
    }

    /// Runs the action and returns what happened. An action that is not
    /// registered (unknown, or its module is off) or not available answers
    /// without running anything.
    public func run(_ id: String) async -> ActionResult {
        guard let handler = handlers[id] else { return .unavailable(reason: "This action is not available") }
        switch availability(of: id) {
        case .available: return await handler()
        case .unavailable(let reason): return .unavailable(reason: reason)
        case .permissionRequired(let kind): return .permissionRequired(kind)
        }
    }

    /// Form kept for callers that cannot await. Returns `false` when no such
    /// action is registered. An action registered in its plain form runs
    /// before this returns; an asynchronous one is started and its result is
    /// dropped. Prefer `run(_:)`.
    @discardableResult
    public func perform(_ id: String) -> Bool {
        guard handlers[id] != nil else { return false }
        if let immediate = immediateHandlers[id] {
            if availability(of: id) == .available { immediate() }
        } else {
            Task { @MainActor in _ = await self.run(id) }
        }
        return true
    }
}

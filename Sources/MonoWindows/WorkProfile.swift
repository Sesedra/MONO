// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation

/// Which display an assignment of a profile targets.
public enum DisplayReference: Equatable, Hashable, Sendable {
    /// Wherever the window already is.
    case current
    /// The display that carries the menu bar.
    case primary
    case builtIn
    /// The first display, in reading order, that is not built in.
    case external
    /// One display, by its stable identifier.
    case specific(uuid: String)
}

extension DisplayReference: Codable {
    private static let displayPrefix = "display:"

    var token: String {
        switch self {
        case .current: "current"
        case .primary: "primary"
        case .builtIn: "builtIn"
        case .external: "external"
        case .specific(let uuid): Self.displayPrefix + uuid
        }
    }

    init(token: String) {
        switch token {
        case "primary": self = .primary
        case "builtIn": self = .builtIn
        case "external": self = .external
        default:
            if token.hasPrefix(Self.displayPrefix), token.count > Self.displayPrefix.count {
                self = .specific(uuid: String(token.dropFirst(Self.displayPrefix.count)))
            } else {
                self = .current
            }
        }
    }

    public init(from decoder: any Decoder) throws {
        self.init(token: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(token)
    }
}

/// What to do when the display an assignment names is not connected.
public enum DisplayFallback: String, Codable, Sendable, CaseIterable {
    /// Use the display the window is on.
    case current
    /// Use the primary display.
    case primary
    /// Leave the window alone and say so in the report.
    case skip

    /// Localisation key.
    public var title: String {
        switch self {
        case .current: "Stay on the current display"
        case .primary: "Use the main display"
        case .skip: "Leave the window alone"
        }
    }
}

public extension DisplayArrangement {
    /// The display an assignment resolves to now, or `nil` when its display
    /// is absent and the rule is to skip. `current` is the display the
    /// window is on.
    func resolve(_ reference: DisplayReference, fallback: DisplayFallback, current: WindowDisplay?) -> WindowDisplay? {
        let named: WindowDisplay? = switch reference {
        case .current: current ?? primary
        case .primary: primary
        case .builtIn: ordered.first(where: \.isBuiltIn)
        case .external: ordered.first { !$0.isBuiltIn }
        case .specific(let uuid): display(uuid: uuid)
        }
        if let named { return named }
        switch fallback {
        case .current: return current ?? primary
        case .primary: return primary
        case .skip: return nil
        }
    }
}

/// One line of a profile: this application's window goes there.
///
/// The application is identified by its bundle identifier. Nothing else
/// about it is stored: no name, no window title, no document.
public struct ProfileAssignment: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var bundleID: String
    public var placement: WindowPlacement
    public var display: DisplayReference
    public var fallback: DisplayFallback

    public init(
        id: UUID = UUID(),
        bundleID: String,
        placement: WindowPlacement,
        display: DisplayReference = .current,
        fallback: DisplayFallback = .current
    ) {
        self.id = id
        self.bundleID = bundleID
        self.placement = placement
        self.display = display
        self.fallback = fallback
    }

    private enum CodingKeys: String, CodingKey { case id, bundleID, placement, display, fallback }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        bundleID = try container.decode(String.self, forKey: .bundleID)
        placement = try container.decodeIfPresent(WindowPlacement.self, forKey: .placement) ?? .layout(.maximise)
        display = try container.decodeIfPresent(DisplayReference.self, forKey: .display) ?? .current
        let rawFallback = try container.decodeIfPresent(String.self, forKey: .fallback) ?? ""
        fallback = DisplayFallback(rawValue: rawFallback) ?? .current
    }
}

/// A named arrangement the user created: which application goes where.
public struct WorkProfile: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    /// The user's own name for it.
    public var name: String
    public var assignments: [ProfileAssignment]

    public init(id: UUID = UUID(), name: String, assignments: [ProfileAssignment] = []) {
        self.id = id
        self.name = name
        self.assignments = assignments
    }

    /// Reads what a previous run stored without letting one bad value take
    /// the rest with it: a profile without an identifier or without its
    /// list of lines is still a profile, and a line that cannot be read is
    /// left out while the others are kept (registry, QA3-58).
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        assignments = (try container.decodeIfPresent([LossyElement<ProfileAssignment>].self, forKey: .assignments) ?? [])
            .compactMap(\.value)
    }

    public var actionID: String { Self.actionID(for: id) }

    public static let actionPrefix = "windows.profile."

    public static func actionID(for id: UUID) -> String {
        actionPrefix + id.uuidString.lowercased()
    }

    /// Longest name kept, in characters.
    public static let maximumNameLength = 60
    /// Most assignments one profile holds.
    public static let maximumAssignments = 24
    /// Most profiles kept.
    public static let maximumCount = 32

    /// A name as it is stored: one line, trimmed, bounded.
    public static func sanitisedName(_ name: String) -> String {
        let singleLine = name.components(separatedBy: .newlines).joined(separator: " ")
        return String(singleLine.trimmingCharacters(in: .whitespaces).prefix(maximumNameLength))
    }
}

/// One element of a stored list, read on its own: `nil` when it cannot be
/// decoded, so that the list around it survives.
struct LossyElement<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

// Shared event contracts. A module publishes these on the `ModuleEventBus`;
// any other module may subscribe. Declaring them here is what lets modules
// cooperate without importing each other.
//
// Privacy rule for every event: carry identifiers and coarse facts, never the
// user's content. A subscriber that needs the content asks the owning module,
// which applies its own privacy settings.

// MARK: Clipboard → Island, Creative

public enum ClipboardContentKind: String, Sendable, Codable, CaseIterable {
    case text, link, image, file, color
}

/// Clipboard stored a new item. Sent only for items that passed the privacy
/// filters; nothing is published for content that was skipped.
public struct ClipboardDidCaptureEvent: ModuleEvent, Equatable {
    public let itemID: Int64
    public let kind: ClipboardContentKind

    public init(itemID: Int64, kind: ClipboardContentKind) {
        self.itemID = itemID
        self.kind = kind
    }
}

/// A copied text turned out to be a colour. Consumed by Creative, later.
public struct ClipboardDidDetectColorEvent: ModuleEvent, Equatable {
    /// `#RRGGBB` or `#RRGGBBAA`, upper case.
    public let hex: String

    public init(hex: String) { self.hex = hex }
}

// MARK: Windows → Island

/// Windows placed (or failed to place) a window. Carries the layout's name
/// and the outcome, never a window title or an application's content.
public struct WindowDidPlaceEvent: ModuleEvent, Equatable {
    public enum Outcome: String, Sendable {
        /// The window is where the layout asked.
        case placed
        /// The application limited the size: the window is close, not exact.
        case constrained
        case failed
    }

    /// Localisation key of the layout ("Left Half", "Centre"…).
    public let layoutTitle: String
    public let outcome: Outcome

    public init(layoutTitle: String, outcome: Outcome) {
        self.layoutTitle = layoutTitle
        self.outcome = outcome
    }
}

// MARK: Monitor → Island

public struct SystemMetricsEvent: ModuleEvent, Equatable {
    /// 0…1, all cores.
    public let cpuUsage: Double?
    /// 0…1.
    public let memoryPressure: Double?

    public init(cpuUsage: Double?, memoryPressure: Double?) {
        self.cpuUsage = cpuUsage
        self.memoryPressure = memoryPressure
    }
}

// MARK: Shelf → Island

/// The Shelf's content changed. Counts only: no name, no path.
public struct ShelfDidChangeEvent: ModuleEvent, Equatable {
    public enum Change: String, Sendable { case added, removed, cleared, restored }

    public let change: Change
    /// How many items the change concerned.
    public let changedCount: Int
    /// How many items the Shelf holds now.
    public let itemCount: Int

    public init(change: Change, changedCount: Int, itemCount: Int) {
        self.change = change
        self.changedCount = changedCount
        self.itemCount = itemCount
    }
}

// MARK: Creative → Island

/// Creative finished something the user asked for. The result itself is asked
/// from Creative: the event never carries a colour, an image or a text.
public struct CreativeDidFinishEvent: ModuleEvent, Equatable {
    public enum Operation: String, Sendable { case pickedColor, captured, recognisedText }

    public let operation: Operation

    public init(operation: Operation) { self.operation = operation }
}

// MARK: Shelf transfers

public struct TransferActivityEvent: ModuleEvent, Equatable {
    public enum Phase: String, Sendable { case began, ended }

    public let phase: Phase
    public let itemCount: Int

    public init(phase: Phase, itemCount: Int) {
        self.phase = phase
        self.itemCount = itemCount
    }
}

// MARK: App shell → modules

/// The Mac is about to sleep, or MONO was asked to go quiet. Modules stop
/// timers and sampling; they are told to resume with `SystemDidResumeEvent`.
public struct SystemWillSuspendEvent: ModuleEvent, Equatable {
    public init() {}
}

public struct SystemDidResumeEvent: ModuleEvent, Equatable {
    public init() {}
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import MonoCore

/// The layouts MONO Windows offers. The raw value is stable: it names the
/// action (`windows.leftHalf`), the shortcut and what a profile stores.
public enum WindowLayout: String, CaseIterable, Sendable, Codable, Identifiable {
    case leftHalf, rightHalf, topHalf, bottomHalf
    case leftThird, centreThird, rightThird
    case leftTwoThirds, rightTwoThirds
    case topLeft, topRight, bottomLeft, bottomRight
    case maximise, centre
    case nextDisplay, previousDisplay

    public var id: String { rawValue }

    /// Localisation key.
    public var title: String {
        switch self {
        case .leftHalf: "Left Half"
        case .rightHalf: "Right Half"
        case .topHalf: "Top Half"
        case .bottomHalf: "Bottom Half"
        case .leftThird: "Left Third"
        case .centreThird: "Centre Third"
        case .rightThird: "Right Third"
        case .leftTwoThirds: "Left Two Thirds"
        case .rightTwoThirds: "Right Two Thirds"
        case .topLeft: "Top Left Quarter"
        case .topRight: "Top Right Quarter"
        case .bottomLeft: "Bottom Left Quarter"
        case .bottomRight: "Bottom Right Quarter"
        case .maximise: "Maximise"
        case .centre: "Centre"
        case .nextDisplay: "Next Display"
        case .previousDisplay: "Previous Display"
        }
    }

    /// SF Symbol for menus and palettes. The picker draws its own glyph from
    /// `unitRect`.
    public var symbolName: String {
        switch self {
        case .leftHalf: "rectangle.lefthalf.filled"
        case .rightHalf: "rectangle.righthalf.filled"
        case .topHalf: "rectangle.tophalf.filled"
        case .bottomHalf: "rectangle.bottomhalf.filled"
        case .leftThird: "rectangle.leadingthird.inset.filled"
        case .centreThird: "rectangle.center.inset.filled"
        case .rightThird: "rectangle.trailingthird.inset.filled"
        case .leftTwoThirds: "rectangle.leadinghalf.inset.filled"
        case .rightTwoThirds: "rectangle.trailinghalf.inset.filled"
        case .topLeft: "rectangle.inset.topleft.filled"
        case .topRight: "rectangle.inset.topright.filled"
        case .bottomLeft: "rectangle.inset.bottomleft.filled"
        case .bottomRight: "rectangle.inset.bottomright.filled"
        case .maximise: "rectangle.inset.filled"
        case .centre: "rectangle.center.inset.filled"
        case .nextDisplay: "arrow.right.square"
        case .previousDisplay: "arrow.left.square"
        }
    }

    /// Extra English words a search should match.
    public var keywords: [String] {
        let common = ["window", "snap", "tile", "layout", "resize", "move"]
        let own: [String] = switch self {
        case .leftHalf: ["left", "half", "side"]
        case .rightHalf: ["right", "half", "side"]
        case .topHalf: ["top", "upper", "half"]
        case .bottomHalf: ["bottom", "lower", "half"]
        case .leftThird: ["left", "third", "column"]
        case .centreThird: ["centre", "center", "middle", "third", "column"]
        case .rightThird: ["right", "third", "column"]
        case .leftTwoThirds: ["left", "two thirds", "wide"]
        case .rightTwoThirds: ["right", "two thirds", "wide"]
        case .topLeft: ["top", "left", "quarter", "corner"]
        case .topRight: ["top", "right", "quarter", "corner"]
        case .bottomLeft: ["bottom", "left", "quarter", "corner"]
        case .bottomRight: ["bottom", "right", "quarter", "corner"]
        case .maximise: ["maximise", "maximize", "fill", "full", "zoom"]
        case .centre: ["centre", "center", "middle"]
        case .nextDisplay: ["next", "display", "screen", "monitor"]
        case .previousDisplay: ["previous", "display", "screen", "monitor"]
        }
        return common + own
    }

    /// The rectangle the layout fills, in fractions of the usable area.
    /// `nil` for layouts that depend on the window: centre keeps its size,
    /// the display moves keep its proportions.
    public var unitRect: UnitRect? {
        let third = 1.0 / 3.0
        return switch self {
        case .leftHalf: UnitRect(x: 0, y: 0, width: 0.5, height: 1)
        case .rightHalf: UnitRect(x: 0.5, y: 0, width: 0.5, height: 1)
        case .topHalf: UnitRect(x: 0, y: 0, width: 1, height: 0.5)
        case .bottomHalf: UnitRect(x: 0, y: 0.5, width: 1, height: 0.5)
        case .leftThird: UnitRect(x: 0, y: 0, width: third, height: 1)
        case .centreThird: UnitRect(x: third, y: 0, width: third, height: 1)
        case .rightThird: UnitRect(x: 2 * third, y: 0, width: third, height: 1)
        case .leftTwoThirds: UnitRect(x: 0, y: 0, width: 2 * third, height: 1)
        case .rightTwoThirds: UnitRect(x: third, y: 0, width: 2 * third, height: 1)
        case .topLeft: UnitRect(x: 0, y: 0, width: 0.5, height: 0.5)
        case .topRight: UnitRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        case .bottomLeft: UnitRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        case .bottomRight: UnitRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        case .maximise: .full
        case .centre, .nextDisplay, .previousDisplay: nil
        }
    }

    /// What the picker and the profile editor draw for the layout. For the
    /// layouts without a fixed rectangle this is only an illustration.
    public var glyphRect: UnitRect {
        switch self {
        case .centre: UnitRect(x: 0.25, y: 0.2, width: 0.5, height: 0.6)
        case .nextDisplay: UnitRect(x: 0.55, y: 0.15, width: 0.4, height: 0.7)
        case .previousDisplay: UnitRect(x: 0.05, y: 0.15, width: 0.4, height: 0.7)
        default: unitRect ?? .full
        }
    }

    /// Layouts that keep the window on its display and can therefore be an
    /// assignment in a profile.
    public static let assignable: [WindowLayout] = allCases.filter { $0 != .nextDisplay && $0 != .previousDisplay }

    public var actionID: String { "windows.\(rawValue)" }
    public var shortcutID: ShortcutID { ShortcutID("windows.\(rawValue)") }

    /// The small conventional set bound by default. Thirds and quarters are
    /// left for the user to assign. Key codes are the `kVK_*` values.
    public var defaultCombo: KeyCombo? {
        let controlOption: KeyCombo.Modifiers = [.control, .option]
        return switch self {
        case .leftHalf: KeyCombo(keyCode: 123, modifiers: controlOption)
        case .rightHalf: KeyCombo(keyCode: 124, modifiers: controlOption)
        case .bottomHalf: KeyCombo(keyCode: 125, modifiers: controlOption)
        case .topHalf: KeyCombo(keyCode: 126, modifiers: controlOption)
        case .maximise: KeyCombo(keyCode: 36, modifiers: controlOption)
        case .centre: KeyCombo(keyCode: 8, modifiers: controlOption)
        case .nextDisplay: KeyCombo(keyCode: 124, modifiers: [.control, .option, .command])
        case .previousDisplay: KeyCombo(keyCode: 123, modifiers: [.control, .option, .command])
        default: nil
        }
    }

    public var shortcut: ShortcutDefinition {
        ShortcutDefinition(id: shortcutID, title: title, owner: .windows, defaultCombo: defaultCombo)
    }
}

/// Where a window should go: a named layout, or a rectangle of the usable
/// area that a profile captured.
public enum WindowPlacement: Equatable, Hashable, Sendable {
    case layout(WindowLayout)
    case custom(UnitRect)

    /// Localisation key.
    public var title: String {
        switch self {
        case .layout(let layout): layout.title
        case .custom: "Custom Position"
        }
    }

    public var glyphRect: UnitRect {
        switch self {
        case .layout(let layout): layout.glyphRect
        case .custom(let rect): rect.clamped
        }
    }
}

extension WindowPlacement: Codable {
    private enum CodingKeys: String, CodingKey { case layout, rect }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let rect = try container.decodeIfPresent(UnitRect.self, forKey: .rect) {
            self = .custom(rect.clamped)
        } else {
            // A layout written by a newer build reads as "maximise" rather
            // than making the whole profile unreadable.
            let raw = try container.decodeIfPresent(String.self, forKey: .layout) ?? ""
            let layout = WindowLayout(rawValue: raw).flatMap { WindowLayout.assignable.contains($0) ? $0 : nil }
            self = .layout(layout ?? .maximise)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .layout(let layout): try container.encode(layout.rawValue, forKey: .layout)
        case .custom(let rect): try container.encode(rect, forKey: .rect)
        }
    }
}

/// Why MONO did not place a window. Each case has one sentence for the user.
public enum WindowsIssue: Error, Equatable, Hashable, Sendable {
    /// Accessibility is not granted, or was revoked.
    case permissionMissing
    /// Nothing in front that has a window.
    case noWindow
    /// The window in front belongs to MONO.
    case ownWindow
    /// The application in front is a background or menu bar application.
    case notRegularApplication
    /// The element in front is a sheet, a system dialog or not a window.
    case notAWindow
    /// The window was closed between its selection and its placement.
    case windowClosed
    /// The process that owned the window is no longer the same application.
    case targetChanged
    case minimised
    /// Native full screen: the window lives in its own Space.
    case fullScreen
    /// The application runs, but shows no window on the current Space: its
    /// windows are on another Space, or it has none open. The public API
    /// cannot tell the two apart.
    case otherSpace
    case applicationHidden
    case applicationNotRunning
    /// The application did not answer within the timeout.
    case notResponding
    /// The application does not let its window be moved.
    case notMovable
    /// The application accepted the request and left the window where it was.
    case refused
    case noDisplay
    case noOtherDisplay
    /// A profile names a display that is absent, and its rule is to skip.
    case displayMissing
    case nothingToRestore
    case nothingToUndo
    /// Any other Accessibility error, by its `AXError` code.
    case system(code: Int32)

    /// Localisation key.
    public var reason: String {
        switch self {
        case .permissionMissing: "MONO needs the Accessibility permission to move windows"
        case .noWindow: "No window to place"
        case .ownWindow: "MONO does not move its own windows"
        case .notRegularApplication: "The application in front has no window to place"
        case .notAWindow: "This is not a window that can be placed"
        case .windowClosed: "The window was closed before it could be placed"
        case .targetChanged: "The window changed before it could be placed"
        case .minimised: "The window is minimised"
        case .fullScreen: "The window is in full screen"
        case .otherSpace: "No window on the current Space"
        case .applicationHidden: "The application is hidden"
        case .applicationNotRunning: "The application is not running"
        case .notResponding: "The application did not answer"
        case .notMovable: "The application does not let this window be moved"
        case .refused: "The application left the window where it was"
        case .noDisplay: "No display is available"
        case .noOtherDisplay: "There is no other display"
        case .displayMissing: "The display of this assignment is not connected"
        case .nothingToRestore: "MONO has not moved this window"
        case .nothingToUndo: "Nothing to undo"
        case .system: "The system refused the request"
        }
    }

    /// Nothing was wrong with the request: there was simply nothing to do or
    /// nothing it could apply to. Reported as "unavailable", not as a failure.
    public var isUnavailability: Bool {
        switch self {
        case .noWindow, .ownWindow, .notRegularApplication, .notAWindow, .minimised, .fullScreen, .otherSpace,
             .applicationHidden, .applicationNotRunning, .noDisplay, .noOtherDisplay, .displayMissing,
             .nothingToRestore, .nothingToUndo:
            true
        case .permissionMissing, .windowClosed, .targetChanged, .notResponding, .notMovable, .refused, .system:
            false
        }
    }
}

/// A dimension on which the application, not MONO, had the last word.
public enum PlacementLimit: String, Sendable, Hashable, CaseIterable, Comparable {
    /// The window stayed wider than the layout: a minimum width.
    case minimumWidth
    /// The window stayed taller than the layout: a minimum height.
    case minimumHeight
    /// The window stayed narrower: a maximum width, or a size that moves in steps.
    case maximumWidth
    case maximumHeight
    /// The window cannot be resized at all.
    case fixedSize
    /// The size is right, the application put the window elsewhere.
    case position

    public static func < (left: PlacementLimit, right: PlacementLimit) -> Bool {
        allCases.firstIndex(of: left)! < allCases.firstIndex(of: right)!
    }

    /// Localisation key.
    public var explanation: String {
        switch self {
        case .minimumWidth: "The application keeps this window wider than the layout"
        case .minimumHeight: "The application keeps this window taller than the layout"
        case .maximumWidth: "The application keeps this window narrower than the layout"
        case .maximumHeight: "The application keeps this window shorter than the layout"
        case .fixedSize: "This window cannot be resized"
        case .position: "The application placed this window elsewhere"
        }
    }
}

/// What happened to one window, established by reading its frame back.
public enum PlacementOutcome: Equatable, Sendable {
    /// The window is where the layout asked, within one point.
    case placed
    /// The window moved, and the application limited it.
    case constrained(Set<PlacementLimit>)
    case failed(WindowsIssue)

    public var isPlacedOrConstrained: Bool {
        if case .failed = self { return false }
        return true
    }

    /// The first limit, in a stable order, for a one-line explanation.
    public var mainLimit: PlacementLimit? {
        if case .constrained(let limits) = self { return limits.min() }
        return nil
    }

    /// The outcome for `WindowDidPlaceEvent`.
    public var eventOutcome: WindowDidPlaceEvent.Outcome {
        switch self {
        case .placed: .placed
        case .constrained: .constrained
        case .failed: .failed
        }
    }

    /// The outcome for the caller of an action.
    public var actionResult: ActionResult {
        switch self {
        case .placed:
            return .success()
        case .constrained(let limits):
            return .success(message: (limits.min() ?? .position).explanation)
        case .failed(.permissionMissing):
            return .permissionRequired(.accessibility)
        case .failed(let issue):
            return issue.isUnavailability ? .unavailable(reason: issue.reason) : .failed(message: issue.reason)
        }
    }

    /// Decides the outcome from the frames alone. All frames are in the same
    /// coordinate system.
    ///
    /// - Parameters:
    ///   - target: what the layout asked for.
    ///   - settled: where MONO finally asked the window to sit once it knew
    ///     the size the application kept (`target` when the size was accepted).
    ///   - before: the frame before MONO touched the window.
    ///   - actual: the frame read back at the end.
    ///   - canResize: whether the application declares the size settable.
    public static func classify(
        target: CGRect,
        settled: CGRect,
        before: CGRect,
        actual: CGRect,
        canResize: Bool
    ) -> PlacementOutcome {
        if FrameComparison.same(actual, target) { return .placed }

        var limits: Set<PlacementLimit> = []
        let widthMatches = FrameComparison.same(actual.width, target.width)
        let heightMatches = FrameComparison.same(actual.height, target.height)
        if !canResize, !(widthMatches && heightMatches) {
            limits.insert(.fixedSize)
        } else {
            if !widthMatches { limits.insert(actual.width > target.width ? .minimumWidth : .maximumWidth) }
            if !heightMatches { limits.insert(actual.height > target.height ? .minimumHeight : .maximumHeight) }
        }
        let inPlace = FrameComparison.sameOrigin(actual.origin, settled.origin)
        if !inPlace { limits.insert(.position) }

        // Nothing moved and the window is not where it should be: the
        // application ignored the request altogether.
        if FrameComparison.same(actual, before), !inPlace { return .failed(.refused) }
        return .constrained(limits)
    }
}

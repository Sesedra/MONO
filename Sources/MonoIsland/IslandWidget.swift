// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import MonoCore
import MonoDesignSystem
import Observation
import SwiftUI

// The Island's widget contract. Everything the Island shows beyond its own
// chrome is a widget: battery, music, calendar, system glance, clipboard.
// Widgets from other modules are adapted in MonoApp, so MonoIsland never
// imports another feature module.

public struct IslandWidgetID: RawRepresentable, Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public var description: String { rawValue }

    public static let battery = IslandWidgetID(rawValue: "battery")
    public static let nowPlaying = IslandWidgetID(rawValue: "nowPlaying")
    public static let calendar = IslandWidgetID(rawValue: "calendar")
    public static let system = IslandWidgetID(rawValue: "system")
    public static let clipboard = IslandWidgetID(rawValue: "clipboard")
    public static let focusTimer = IslandWidgetID(rawValue: "focusTimer")
    public static let companion = IslandWidgetID(rawValue: "companion")
    public static let year = IslandWidgetID(rawValue: "year")
    public static let clock = IslandWidgetID(rawValue: "clock")
    public static let flipCalendar = IslandWidgetID(rawValue: "flipCalendar")
    public static let coin = IslandWidgetID(rawValue: "coin")
    public static let lookAway = IslandWidgetID(rawValue: "lookAway")
    public static let weather = IslandWidgetID(rawValue: "weather")
}

/// What a widget can show right now. The Island renders the non-available
/// cases itself, so every widget fails the same, honest way.
public enum IslandWidgetAvailability: Equatable, Sendable {
    case available
    /// Data is on its way (first read after start).
    case loading
    /// Works, and has nothing to show (nothing playing, no event today).
    /// `message` is a localisation key.
    case empty(message: String)
    /// Needs something from the user first, usually a permission.
    /// The widget's `unlockAction` offers it. No personal data is shown.
    case locked(message: String)
    /// Cannot work in this situation (its module is off, no battery…).
    case unavailable(message: String)
    case error(message: String)

    public var isAvailable: Bool { self == .available }
}

/// How much room a widget takes in the expanded Island.
public enum IslandWidgetSpan: Sendable, Equatable {
    case half
    case full
}

/// Whether a widget has something to say on the resting Island.
public enum IslandCompactPresence: Int, Sendable, Comparable {
    /// Nothing to say at rest.
    case none = 0
    /// Worth a glance: charging, files waiting.
    case standard = 1
    /// Something is happening now (music playing, an event about to start).
    case prominent = 2

    public static func < (lhs: IslandCompactPresence, rhs: IslandCompactPresence) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// The user's density preference for the expanded Island.
public enum IslandDensity: String, CaseIterable, Sendable, PreferenceValue {
    case compact
    case regular
    case comfortable
}

/// What a widget is told about where it is being drawn.
public struct IslandWidgetContext: Equatable, Sendable {
    public var density: IslandDensity
    /// Width available to the widget, in points.
    public var width: CGFloat
    /// True when the Island is pinned open (the user is interacting at leisure).
    public var isPinned: Bool

    public init(density: IslandDensity, width: CGFloat, isPinned: Bool = false) {
        self.density = density
        self.width = width
        self.isPinned = isPinned
    }
}

/// Something the user can do from a widget.
@MainActor
public struct IslandWidgetAction: Identifiable {
    public enum Role: Sendable { case normal, destructive }

    public let id: String
    /// Localisation key.
    public let title: String
    public let symbolName: String
    public var isEnabled: Bool
    public var role: Role
    public let perform: @MainActor () -> Void

    public init(
        id: String, title: String, symbolName: String,
        isEnabled: Bool = true, role: Role = .normal,
        perform: @escaping @MainActor () -> Void
    ) {
        self.id = id
        self.title = title
        self.symbolName = symbolName
        self.isEnabled = isEnabled
        self.role = role
        self.perform = perform
    }
}

/// A unit of Island content with its own data source and lifetime.
///
/// Implementations are `@Observable` classes: the Island's views read
/// `availability`, `span`, `compactPresence` and `idleMark` and update when they change.
///
/// Lifetime, driven by the Island:
/// - `start()` when the widget is enabled and the Island is running. Begin
///   event-driven observation here. Nothing may poll.
/// - `setVisible(true)` while the expanded Island is on screen. Periodic or
///   expensive reads belong here, and stop on `setVisible(false)`.
/// - `stop()` when the widget is disabled or the Island stops. After it,
///   the widget holds no observer, timer or task.
@MainActor
public protocol IslandWidget: AnyObject {
    var id: IslandWidgetID { get }
    /// Localisation key.
    var title: String { get }
    var symbolName: String { get }
    /// Default position: higher comes first. The user's order overrides it.
    var priority: Int { get }

    var availability: IslandWidgetAvailability { get }
    var span: IslandWidgetSpan { get }
    var compactPresence: IslandCompactPresence { get }
    /// The mark of what is under way. Shown while `compactPresence` is not
    /// `.none` and no other widget is more pressing.
    var idleMark: IslandIdleMark? { get }
    /// The hue of the widget's tile when it has something to show (decision
    /// D36). `nil`: the sober monochrome tile. The other states are always sober.
    var hue: MonoHue? { get }
    /// Replaces the canvas of the hue: the tile of a colour is that colour.
    var tileFill: Color? { get }
    /// The widget draws its own surface, edge to edge, and handles its own
    /// click: the Island only gives it its place.
    var drawsOwnTile: Bool { get }
    /// The widget is not on the Island until the user switches it on in
    /// MONO Control. A new widget must not rearrange an Island in use.
    var isOffByDefault: Bool { get }

    /// Height of the expanded tile for a density, in points.
    func expandedHeight(for density: IslandDensity) -> CGFloat
    /// The part of that height the user opened in place (lyrics). It makes
    /// the page on screen taller, and moves no widget to another page.
    var unfoldedHeight: CGFloat { get }

    /// The tile shown in the expanded Island. Called only when `availability`
    /// is `.available`; the Island draws the other states.
    func makeExpandedView(context: IslandWidgetContext) -> AnyView
    /// More detail, shown when the tile is clicked. `nil`: the tile is not expandable.
    func makeDetailView(context: IslandWidgetContext) -> AnyView?

    var actions: [IslandWidgetAction] { get }
    /// Offered in the `.locked` state ("Allow Calendar Access").
    var unlockAction: IslandWidgetAction? { get }

    func start()
    func stop()
    func setVisible(_ visible: Bool)
}

public extension IslandWidget {
    var span: IslandWidgetSpan { .half }
    var compactPresence: IslandCompactPresence { .none }
    var idleMark: IslandIdleMark? { nil }
    var hue: MonoHue? { nil }
    var tileFill: Color? { nil }
    var drawsOwnTile: Bool { false }
    var isOffByDefault: Bool { false }
    var actions: [IslandWidgetAction] { [] }
    var unlockAction: IslandWidgetAction? { nil }
    func makeDetailView(context: IslandWidgetContext) -> AnyView? { nil }
    func setVisible(_ visible: Bool) {}
    var unfoldedHeight: CGFloat { 0 }

    func expandedHeight(for density: IslandDensity) -> CGFloat {
        switch density {
        case .compact: 44
        case .regular: 54
        case .comfortable: 64
        }
    }
}

/// When the Island opens, drawing comes first. A widget that already has
/// something to show reads its source again this long after, once the surface
/// is on its way: done before, two such reads held the first frame for 20 ms.
public enum IslandOpening {
    public static let dataDelay: Duration = .milliseconds(80)
}

/// Heights of a tile that draws its value.
public enum IslandExpressiveTile {
    public static let radius: CGFloat = 22

    public static func height(for density: IslandDensity) -> CGFloat {
        switch density {
        case .compact: 76
        case .regular: 98
        case .comfortable: 116
        }
    }
}

/// The widgets the Island can show. It outlives the Island module, so other
/// modules' adapters can register once at launch.
@MainActor
@Observable
public final class IslandWidgetRegistry {
    public private(set) var widgets: [any IslandWidget] = []

    public init() {}

    /// Adds a widget. Registering an existing identifier replaces it.
    public func register(_ widget: any IslandWidget) {
        widgets.removeAll { $0.id == widget.id }
        widgets.append(widget)
    }

    public func unregister(_ id: IslandWidgetID) {
        widgets.removeAll { $0.id == id }
    }

    public func widget(_ id: IslandWidgetID) -> (any IslandWidget)? {
        widgets.first { $0.id == id }
    }

    /// The widgets to show, in the user's order. Widgets missing from `order`
    /// (newly added) follow, by descending priority. Widgets that are off by
    /// default are left out unless `optedIn` names them; `nil` lists them all,
    /// for the settings.
    public func resolved(
        order: [IslandWidgetID], disabled: Set<IslandWidgetID>, optedIn: Set<IslandWidgetID>? = nil
    ) -> [any IslandWidget] {
        let enabled = widgets.filter { widget in
            Self.isShown(widget, disabled: disabled, optedIn: optedIn ?? [widget.id])
        }
        let ranked = order.compactMap { id in enabled.first { $0.id == id } }
        let rest = enabled
            .filter { widget in !order.contains(widget.id) }
            .sorted { $0.priority > $1.priority }
        return ranked + rest
    }

    /// The one rule: a refusal always wins; without one, a widget shows
    /// unless it is off by default and was never switched on.
    static func isShown(
        _ widget: any IslandWidget, disabled: Set<IslandWidgetID>, optedIn: Set<IslandWidgetID>
    ) -> Bool {
        !disabled.contains(widget.id) && (!widget.isOffByDefault || optedIn.contains(widget.id))
    }
}

/// Pure layout rules for arranging widgets. No views, no state: testable.
public enum IslandComposer {
    public struct Item: Equatable, Sendable {
        public let id: IslandWidgetID
        public let span: IslandWidgetSpan
        public let height: CGFloat
        /// The part of `height` that is open for now: see `IslandWidget.unfoldedHeight`.
        public let unfolded: CGFloat

        public init(id: IslandWidgetID, span: IslandWidgetSpan, height: CGFloat, unfolded: CGFloat = 0) {
            self.id = id
            self.span = span
            self.height = height
            self.unfolded = unfolded
        }

        /// The same, closed.
        var folded: Item { Item(id: id, span: span, height: height - unfolded) }
    }

    public struct CompactCandidate: Equatable, Sendable {
        public let id: IslandWidgetID
        public let presence: IslandCompactPresence

        public init(id: IslandWidgetID, presence: IslandCompactPresence) {
            self.id = id
            self.presence = presence
        }
    }

    /// Packs items into rows, keeping their order: a full item takes a row,
    /// two consecutive halves share one, and a half left alone takes the row.
    public static func rows(for items: [Item]) -> [[Item]] {
        var rows: [[Item]] = []
        var waitingHalf: Item?
        for item in items {
            switch item.span {
            case .full:
                if let half = waitingHalf {
                    rows.append([half])
                    waitingHalf = nil
                }
                rows.append([item])
            case .half:
                if let half = waitingHalf {
                    rows.append([half, item])
                    waitingHalf = nil
                } else {
                    waitingHalf = item
                }
            }
        }
        if let half = waitingHalf { rows.append([half]) }
        return rows
    }

    /// Total height of the rows, each as tall as its tallest item.
    public static func height(of rows: [[Item]], spacing: CGFloat) -> CGFloat {
        guard !rows.isEmpty else { return 0 }
        let content = rows.reduce(CGFloat(0)) { $0 + ($1.map(\.height).max() ?? 0) }
        return content + spacing * CGFloat(rows.count - 1)
    }

    /// Shares rows out between pages no taller than `limit`, keeping their
    /// order. As few pages as possible, then as even as possible: four rows
    /// where three fit make two and two, not three and one. A row taller
    /// than the limit has a page to itself.
    public static func pages(of rows: [[Item]], spacing: CGFloat, limit: CGFloat) -> [[[Item]]] {
        guard rows.count > 1, height(of: rows, spacing: spacing) > limit else { return [rows] }
        func filled(upTo limit: CGFloat) -> [[[Item]]] {
            var pages: [[[Item]]] = []
            for row in rows {
                if let last = pages.last, height(of: last + [row], spacing: spacing) <= limit {
                    pages[pages.count - 1].append(row)
                } else {
                    pages.append([row])
                }
            }
            return pages
        }
        let fewest = filled(upTo: limit)
        // The lowest height that still needs no more pages is the height of
        // some run of rows.
        let heights = rows.indices.flatMap { first in
            (first..<rows.count).map { height(of: Array(rows[first...$0]), spacing: spacing) }
        }
        for candidate in heights.filter({ $0 < limit }).sorted() {
            let pages = filled(upTo: candidate)
            if pages.count <= fewest.count { return pages }
        }
        return fewest
    }

    /// The one widget whose mark the resting Island shows: the most prominent,
    /// the first in the user's order when two are equal.
    public static func idleWidget(_ candidates: [CompactCandidate]) -> IslandWidgetID? {
        var best: CompactCandidate?
        for candidate in candidates where candidate.presence > (best?.presence ?? .none) { best = candidate }
        return best?.id
    }
}

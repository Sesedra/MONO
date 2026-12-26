// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import CoreGraphics
import MonoCore

/// Everything the Island needs to know about a display, detached from
/// `NSScreen` so geometry can be computed and tested as plain values.
/// All rectangles are in global AppKit coordinates (points, origin bottom-left).
public struct ScreenDescriptor: Equatable, Sendable {
    public var id: UInt32
    public var frame: CGRect
    public var visibleFrame: CGRect
    /// `NSScreen.safeAreaInsets.top`. Non-zero only on displays with a camera housing.
    public var safeAreaTop: CGFloat
    /// Width of the usable strip left of the housing, `nil` when there is none.
    public var auxiliaryTopLeftWidth: CGFloat?
    public var auxiliaryTopRightWidth: CGFloat?
    public var backingScale: CGFloat
    public var isBuiltIn: Bool
    /// The display that carries the menu bar (`NSScreen.screens[0]`).
    public var isPrimary: Bool
    /// Stable identifier of the display (`CGDisplayCreateUUIDFromDisplayID`).
    /// Unlike `id`, it survives reconnection and restarts.
    public var uuid: String?
    /// The display's name, for the screen picker.
    public var name: String
    /// The display that has the keyboard, where the user is working.
    public var isActive: Bool
    /// What the menu bar shows on this display (see `MenuBarReading`).
    public var menuBar: MenuBarReading
    /// The menu titles of the application in front, in AppKit coordinates.
    /// `nil`: not known (see `IslandMenuLocating`).
    public var menus: [CGRect]?

    public init(
        id: UInt32,
        frame: CGRect,
        visibleFrame: CGRect,
        safeAreaTop: CGFloat = 0,
        auxiliaryTopLeftWidth: CGFloat? = nil,
        auxiliaryTopRightWidth: CGFloat? = nil,
        backingScale: CGFloat = 2,
        isBuiltIn: Bool = false,
        isPrimary: Bool = false,
        uuid: String? = nil,
        name: String = "",
        isActive: Bool = false,
        menuBar: MenuBarReading = .unknown,
        menus: [CGRect]? = nil
    ) {
        self.id = id
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.safeAreaTop = safeAreaTop
        self.auxiliaryTopLeftWidth = auxiliaryTopLeftWidth
        self.auxiliaryTopRightWidth = auxiliaryTopRightWidth
        self.backingScale = backingScale
        self.isBuiltIn = isBuiltIn
        self.isPrimary = isPrimary
        self.uuid = uuid
        self.name = name
        self.isActive = isActive
        self.menuBar = menuBar
        self.menus = menus
    }

    /// What this display is, from what the system reports about it. Never
    /// from a model name: a new Mac needs no new code.
    public var kind: IslandDisplayKind {
        if hasNotch { return .housing }
        return isBuiltIn ? .builtIn : .external
    }

    /// The camera housing, derived from the safe area and the two auxiliary
    /// strips. `nil` on displays without one, and when the system reports
    /// values that do not describe a real cut-out.
    public var notchRect: CGRect? {
        guard safeAreaTop > 0,
              let left = auxiliaryTopLeftWidth,
              let right = auxiliaryTopRightWidth
        else { return nil }
        let width = frame.width - left - right
        guard width > 0, width < frame.width else { return nil }
        return CGRect(x: frame.minX + left, y: frame.maxY - safeAreaTop, width: width, height: safeAreaTop)
    }

    public var hasNotch: Bool { notchRect != nil }

    /// True when nothing is reserved at the top of this display: the menu bar
    /// hides automatically, or the active Space is a full-screen app. Whatever
    /// rests against the top edge then covers app content, not the menu bar.
    ///
    /// The frames alone are not enough: on macOS 26.7 with a camera housing,
    /// `visibleFrame` is the same in and out of a full-screen Space (measured
    /// on a MacBook Pro, 2026-12-23). The status items do disappear.
    public var isMenuBarHidden: Bool { visibleFrame.maxY >= frame.maxY || menuBar == .hidden }

    /// Height of the menu bar strip. Falls back to the standard height when
    /// the menu bar is hidden (full screen, auto-hide).
    public var menuBarHeight: CGFloat {
        let measured = frame.maxY - visibleFrame.maxY
        return measured >= 20 ? min(measured, 40) : 24
    }
}

public extension ScreenDescriptor {
    /// Snapshot of the displays currently attached.
    @MainActor
    static func current() -> [ScreenDescriptor] {
        let screens = NSScreen.screens
        // Window server coordinates have their origin at the top left of the
        // primary display.
        let primaryTop = screens.first?.frame.maxY ?? 0
        let items = MenuBarReading.trusted(MenuBarReading.statusItemFrames())
        let active = NSScreen.main
        return screens.enumerated().map { index, screen in
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            let id = number?.uint32Value ?? 0
            return ScreenDescriptor(
                id: id,
                frame: screen.frame,
                visibleFrame: screen.visibleFrame,
                safeAreaTop: screen.safeAreaInsets.top,
                auxiliaryTopLeftWidth: screen.auxiliaryTopLeftArea?.width,
                auxiliaryTopRightWidth: screen.auxiliaryTopRightArea?.width,
                backingScale: screen.backingScaleFactor,
                isBuiltIn: CGDisplayIsBuiltin(id) != 0,
                isPrimary: index == 0,
                uuid: CGDisplayCreateUUIDFromDisplayID(id).map {
                    CFUUIDCreateString(nil, $0.takeRetainedValue()) as String
                },
                name: screen.localizedName,
                isActive: screen == active,
                menuBar: .reading(items: items, displayFrame: screen.frame, primaryTop: primaryTop)
            )
        }
    }
}

/// What the menu bar of a display shows, read from the positions of the
/// status items' windows. Positions only: which application owns an item, or
/// its title, is never read, and no permission is involved.
public enum MenuBarReading: Equatable, Sendable {
    /// Nothing can be said: the status items are on another display, or the
    /// window list was not available.
    case unknown
    /// There is no status item anywhere: a full-screen Space, or a menu bar
    /// that hides automatically.
    case hidden
    /// The leading edge of the leftmost status item, in AppKit coordinates.
    case items(minX: CGFloat)

    /// The leading edge the Island must stay clear of.
    public var statusItemsMinX: CGFloat? {
        if case .items(let minX) = self { minX } else { nil }
    }

    /// - Parameters:
    ///   - items: frames in window server coordinates; `nil` when unavailable.
    ///   - primaryTop: top of the primary display in AppKit coordinates.
    public static func reading(items: [CGRect]?, displayFrame: CGRect, primaryTop: CGFloat) -> MenuBarReading {
        guard let items else { return .unknown }
        guard !items.isEmpty else { return .hidden }
        let top = primaryTop - displayFrame.maxY
        let here = items.filter {
            abs($0.minY - top) < 8 && $0.midX >= displayFrame.minX && $0.midX < displayFrame.maxX
        }
        guard let minX = here.map(\.minX).min() else { return .unknown }
        return .items(minX: minX)
    }

    /// "No status item anywhere" says that the menu bar is hidden only on a
    /// system where MONO has seen one before. A macOS that keeps them
    /// elsewhere would otherwise look like full screen for ever, and the
    /// Island would never rest on a display without a housing (reported on a
    /// second Mac, 2026-12-24).
    @MainActor private static var hasSeenItems = false

    @MainActor
    static func trusted(_ items: [CGRect]?) -> [CGRect]? {
        trusted(items, hasSeenItems: &hasSeenItems)
    }

    static func trusted(_ items: [CGRect]?, hasSeenItems: inout Bool) -> [CGRect]? {
        guard let items else { return nil }
        if !items.isEmpty { hasSeenItems = true }
        return items.isEmpty && !hasSeenItems ? nil : items
    }

    /// One read of the window list, a few milliseconds at the most. Called
    /// when something changed (display, Space, application in front), never
    /// on a timer.
    @MainActor
    static func statusItemFrames() -> [CGRect]? {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return nil }
        let level = Int(CGWindowLevelForKey(.statusWindow))
        return windows.compactMap { window in
            guard window[kCGWindowLayer as String] as? Int == level,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.height > 0, frame.height < 60
            else { return nil }
            return frame
        }
    }
}

/// The kinds of display the Island behaves differently on.
public enum IslandDisplayKind: String, CaseIterable, Sendable {
    /// With a camera housing, whatever the Mac.
    case housing
    /// The Mac's own display, without a housing.
    case builtIn
    case external
}

/// What the Island does on one kind of display while the mode is `auto`.
public enum IslandDisplayBehavior: String, CaseIterable, Sendable, PreferenceValue {
    /// The user's resting style, except where it would be in the way: next to
    /// status items that need the room, or when the menu bar is hidden.
    case automatic
    /// Always the two widgets at rest.
    case compact
    /// Nothing beside the housing, or a thin tab.
    case quiet
    /// Nothing at rest.
    case onDemand
    /// Never on this kind of display.
    case off
}

/// How the user wants the Island to exist. Turning the Island off altogether
/// is the module switch, not a mode.
public enum IslandDisplayMode: String, CaseIterable, Sendable, PreferenceValue {
    /// Around the camera housing when a display has one, a floating tab otherwise.
    case auto
    /// Only on a display with a camera housing; hidden everywhere else.
    case notch
    /// A tab on the top edge of the main display.
    case floating
    /// Nothing at rest: it appears for activities and when summoned.
    case onDemand
    /// No panel at all. The widgets live in the menu bar popover.
    case menuBarOnly
}

/// Which display hosts the Island.
public enum IslandScreenPreference: Hashable, Sendable, PreferenceValue {
    case automatic
    /// The display the user is working on: the Island follows the keyboard.
    case active
    /// A specific display, by its stable identifier. Falls back to
    /// `automatic` while that display is not connected.
    case display(uuid: String)

    private static let automaticToken = "automatic"
    private static let activeToken = "active"
    private static let displayPrefix = "display:"

    @MainActor
    public static func read(from store: any PreferencesStoring, key: String) -> IslandScreenPreference? {
        guard let raw = store.string(forKey: key) else { return nil }
        if raw == automaticToken { return .automatic }
        if raw == activeToken { return .active }
        guard raw.hasPrefix(displayPrefix), raw.count > displayPrefix.count else { return nil }
        return .display(uuid: String(raw.dropFirst(displayPrefix.count)))
    }

    @MainActor
    public func write(to store: any PreferencesStoring, key: String) {
        switch self {
        case .automatic: store.set(Self.automaticToken, forKey: key)
        case .active: store.set(Self.activeToken, forKey: key)
        case .display(let uuid): store.set(Self.displayPrefix + uuid, forKey: key)
        }
    }
}

/// How the Island is attached to its display.
public enum IslandMode: Equatable, Sendable {
    /// Wrapped around a hardware camera housing.
    case notch
    /// On a display without a housing: a tab attached to the top edge.
    case floating
}

/// Where the Island lives right now.
public struct IslandPlacement: Equatable, Sendable {
    public let screenID: UInt32
    public let mode: IslandMode
    public let screenFrame: CGRect
    /// The hardware housing (notch mode) or the virtual anchor (floating mode).
    public let anchor: CGRect
    public let backingScale: CGFloat
    /// `.resting` when the Island may stay on screen, `.onDemand` when it may
    /// only appear for activities and when summoned.
    public let presence: IslandPresence
    /// The resting style this display calls for. `nil`: the user's own.
    public var restingStyle: IslandRestingStyle?
    /// The menus and the status items are known, and leave the room a resting
    /// Island needs beside its anchor. Never a guess: not knowing is `false`.
    public var hasRoomBeside = false
}

/// Pure layout rules for the Island.
public enum IslandLayout {
    // Notch mode
    /// On each side of the housing at rest: one glyph.
    public static let earWidth: CGFloat = 28
    /// The glass goes a little lower than macOS says: 34 to 35 points for a
    /// reported 32, on a photograph of a MacBook Pro 14-inch (2026-12-24).
    /// What stands beside the housing is this much taller, so that the two
    /// end on the same line.
    public static let housingExcess: CGFloat = 3
    /// What the resting Island adds under the housing: the line has to clear
    /// the excess above. (At 4 points it was hidden by the glass.)
    public static let idleEdgeHeight: CGFloat = 9
    public static let idleLineHeight: CGFloat = 3
    /// The open Island is at least this much wider than its housing.
    static let openWidthBesideHousing: CGFloat = 208
    public static let activityWingWidth: CGFloat = 116
    // Floating mode
    public static let floatingIdleWidth: CGFloat = 116
    public static let floatingTabWidth: CGFloat = 64
    /// At the very top of a display without a housing: over the menu bar's
    /// own margin, never over a title.
    public static let floatingEdge = CGSize(width: 44, height: 5)
    /// Kept clear between the resting Island and what stands in the menu bar.
    public static let idleClearance: CGFloat = 8
    public static let floatingActivityWidth: CGFloat = 236
    public static let floatingExpandedTopInset: CGFloat = 12
    // Shared
    public static let hoverGrowth = CGSize(width: 10, height: 3)
    public static let compactSidePadding: CGFloat = 6
    /// Kept clear between content and the camera housing.
    public static let housingGap: CGFloat = 4
    public static let expandedWidth: CGFloat = 460
    /// Body height used when the caller does not know the composition.
    public static let expandedBodyHeight: CGFloat = 142
    public static let screenEdgeMargin: CGFloat = 8
    /// Transparent room around the Island inside its panel: spring overshoot
    /// when collapsed, the drop shadow when expanded.
    public static let collapsedPanelMargin = CGSize(width: 6, height: 6)
    public static let expandedPanelMargin = CGSize(width: 26, height: 32)

    // Expanded content
    public static let expandedHorizontalPadding: CGFloat = 18
    public static let expandedTopPadding: CGFloat = 4
    public static let expandedBottomPadding: CGFloat = 16
    public static let expandedHeaderHeight: CGFloat = 32
    /// Between the header and the widgets.
    public static let expandedHeaderSpacing: CGFloat = 12
    /// Height of the line shown when no widget is enabled.
    public static let emptyBoardHeight: CGFloat = 44
    public static let detailBarHeight: CGFloat = 24
    public static let detailBarSpacing: CGFloat = 8

    /// The row of dots under the pages, and the room above it.
    public static let pageDotsHeight: CGFloat = 16
    public static let pageDotsSpacing: CGFloat = 8

    // MARK: Placement

    /// Chooses the display and the way the Island attaches to it.
    ///
    /// The display:
    /// - a specific display, when the user chose one and it is connected;
    /// - otherwise, `auto` and `onDemand` prefer a display with a camera
    ///   housing (the built-in one first) and fall back to the primary
    ///   display; `notch` accepts only a display with a housing; `floating`
    ///   takes the primary display.
    ///
    /// On that display the Island wraps the housing when there is one —
    /// whatever the mode, nothing is ever drawn behind hardware — and is a
    /// tab inside the menu bar strip otherwise.
    ///
    /// It rests on screen unless the mode is `onDemand`, or it is a floating
    /// tab on a display whose menu bar is hidden (it would cover app content).
    ///
    /// `nil`: no panel. `menuBarOnly`, `notch` without a housing, no display.
    ///
    /// `behaviors` applies in `auto` only: the other modes are the user
    /// saying the same thing for every display. A kind of display that is off
    /// is as good as not connected.
    public static func placement(
        screens attached: [ScreenDescriptor],
        mode: IslandDisplayMode,
        preference: IslandScreenPreference = .automatic,
        behaviors: [IslandDisplayKind: IslandDisplayBehavior] = [:]
    ) -> IslandPlacement? {
        func behavior(_ screen: ScreenDescriptor) -> IslandDisplayBehavior {
            mode == .auto ? behaviors[screen.kind] ?? .automatic : .automatic
        }
        let screens = attached.filter { behavior($0) != .off }
        guard mode != .menuBarOnly, !screens.isEmpty else { return nil }

        var preferred: ScreenDescriptor?
        switch preference {
        case .automatic: break
        case .active: preferred = screens.first(where: \.isActive)
        case .display(let uuid): preferred = screens.first { $0.uuid == uuid }
        }
        let notched = screens.filter(\.hasNotch)
        let bestNotched = notched.first(where: \.isBuiltIn) ?? notched.first
        let primary = screens.first(where: \.isPrimary) ?? screens.first

        let chosen: ScreenDescriptor?
        switch mode {
        case .auto, .onDemand: chosen = preferred ?? bestNotched ?? primary
        case .notch:
            // A chosen display without a housing means hidden, not "elsewhere".
            if let preferred {
                chosen = preferred.hasNotch ? preferred : nil
            } else {
                chosen = bestNotched
            }
        case .floating: chosen = preferred ?? primary
        case .menuBarOnly: chosen = nil
        }
        guard let screen = chosen else { return nil }

        let chosenBehavior = behavior(screen)
        let onDemand = mode == .onDemand || chosenBehavior == .onDemand

        if let notch = screen.notchRect {
            let style = restingStyle(for: chosenBehavior, isMenuBarHidden: screen.isMenuBarHidden)
            return IslandPlacement(
                screenID: screen.id, mode: .notch, screenFrame: screen.frame,
                anchor: notch, backingScale: screen.backingScale,
                presence: onDemand ? .onDemand : .resting, restingStyle: style,
                hasRoomBeside: hasRoom(for: notch.insetBy(dx: -earWidth, dy: 0), on: screen)
            )
        }
        guard mode != .notch else { return nil }

        let height = screen.menuBarHeight
        let anchor = CGRect(
            x: screen.frame.midX - floatingIdleWidth / 2,
            y: screen.frame.maxY - height,
            width: floatingIdleWidth,
            height: height
        )
        return IslandPlacement(
            screenID: screen.id, mode: .floating, screenFrame: screen.frame,
            anchor: anchor, backingScale: screen.backingScale,
            presence: (onDemand || screen.isMenuBarHidden || isOverMenuBarContent(floatingEdge, on: screen)) ? .onDemand : .resting,
            restingStyle: restingStyle(for: chosenBehavior, isMenuBarHidden: false),
            hasRoomBeside: hasRoom(
                for: anchor.insetBy(dx: (floatingIdleWidth - floatingTabWidth) / 2, dy: 0), on: screen
            )
        )
    }

    /// Whether `surface` hides nothing of the menu bar. Both kinds of thing
    /// that stand there have to be known. An application with many menus
    /// continues them on the other side of the housing, so every title counts,
    /// whichever side it is on.
    static func hasRoom(for surface: CGRect, on screen: ScreenDescriptor) -> Bool {
        guard !screen.isMenuBarHidden, let menus = screen.menus, !menus.isEmpty,
              let statusMinX = screen.menuBar.statusItemsMinX
        else { return false }
        let left = surface.minX - idleClearance, right = surface.maxX + idleClearance
        return statusMinX >= right && !menus.contains { $0.maxX > left && $0.minX < right }
    }

    /// Without a housing even the thin edge gives way where a title or a
    /// status item is known to be: it would take the pointer on its way there,
    /// and open over it. Where nothing is known the edge stays, being the only
    /// way in with a pointer.
    static func isOverMenuBarContent(_ edge: CGSize, on screen: ScreenDescriptor) -> Bool {
        let left = screen.frame.midX - edge.width / 2, right = screen.frame.midX + edge.width / 2
        if let items = screen.menuBar.statusItemsMinX, items < right { return true }
        return screen.menus?.contains { $0.maxX > left && $0.minX < right } ?? false
    }

    /// What a display asks of the resting Island. `nil` leaves the choice to
    /// the user's "At rest" setting.
    static func restingStyle(
        for behavior: IslandDisplayBehavior, isMenuBarHidden: Bool
    ) -> IslandRestingStyle? {
        switch behavior {
        case .compact: return .compact
        case .quiet: return .minimal
        case .automatic, .onDemand, .off:
            return isMenuBarHidden ? .minimal : nil
        }
    }

    // MARK: Sizes

    /// Size of the Island's surface in a given state. Zero when it is not shown.
    /// `expandedBodyHeight` is the height of the open content below the top
    /// inset (see `expandedBodyHeight(boardHeight:)`).
    public static func size(
        for state: IslandState,
        resting: IslandRestingStyle,
        placement: IslandPlacement,
        idle: IslandIdleForm = .edge,
        expandedBodyHeight: CGFloat = IslandLayout.expandedBodyHeight
    ) -> CGSize {
        let anchor = placement.anchor
        let raw: CGSize
        switch (state, placement.mode) {
        case (.disabled, _), (.hidden, _):
            return .zero
        case (.idle, .notch):
            raw = anchor.size
        case (.idle, .floating):
            raw = floatingEdge
        case (.compact, .notch):
            raw = idle == .beside
                ? CGSize(width: anchor.width + 2 * earWidth, height: anchor.height + housingExcess)
                : CGSize(width: anchor.width, height: anchor.height + idleEdgeHeight)
        case (.compact, .floating):
            raw = idle == .beside ? CGSize(width: floatingTabWidth, height: anchor.height) : floatingEdge
        case (.hover, _):
            let base = size(for: resting == .compact ? .compact : .idle, resting: resting, placement: placement, idle: idle)
            raw = CGSize(width: base.width + hoverGrowth.width, height: base.height + hoverGrowth.height)
        case (.activity, .notch):
            raw = CGSize(width: anchor.width + 2 * activityWingWidth, height: anchor.height + housingExcess)
        case (.activity, .floating):
            raw = CGSize(width: floatingActivityWidth, height: anchor.height + 2)
        case (.expanded, .notch), (.pinned, .notch), (.dismissing, .notch):
            raw = CGSize(
                width: expandedSurfaceWidth(for: placement),
                height: anchor.height + expandedBodyHeight
            )
        case (.expanded, .floating), (.pinned, .floating), (.dismissing, .floating):
            raw = CGSize(width: expandedWidth, height: floatingExpandedTopInset + expandedBodyHeight)
        }
        // No surface, and so no control inside it, is larger than the display.
        let maxWidth = max(anchor.width, placement.screenFrame.width - 2 * screenEdgeMargin)
        let maxHeight = max(anchor.height, placement.screenFrame.height - 2 * screenEdgeMargin)
        let clamped = CGSize(width: min(raw.width, maxWidth), height: min(raw.height, maxHeight))
        return pixelAligned(clamped, scale: placement.backingScale)
    }

    /// The concave corners against the top edge, in a closed state. On a
    /// housing the sides of the shape never stand inside those of the glass:
    /// a surface as wide as the housing has straight sides, or the glass would
    /// show as a step (seen on the same photograph).
    static func restingShoulder(for size: CGSize, placement: IslandPlacement?) -> CGFloat {
        guard let placement, placement.mode == .notch else { return 6 }
        return min(6, max(0, (size.width - placement.anchor.width) / 2))
    }

    // MARK: Expanded composition

    public static func rowSpacing(for density: IslandDensity) -> CGFloat {
        switch density {
        case .compact: 6
        case .regular: 8
        case .comfortable: 10
        }
    }

    /// Height given to a widget's detail view.
    public static func detailHeight(for density: IslandDensity) -> CGFloat {
        switch density {
        case .compact: 104
        case .regular: 118
        case .comfortable: 134
        }
    }

    /// Height of the widget area: the composed rows, the detail of one
    /// widget, or the line that says no widget is enabled.
    ///
    /// With several pages, that of the tallest: turning a page does not resize
    /// the Island. What a widget unfolds counts only while its page (`page`)
    /// is on screen: the others would have a hole at their foot.
    public static func boardHeight(
        items: [IslandComposer.Item], density: IslandDensity, showsDetail: Bool, inPages: Bool = false, page: Int = 0
    ) -> CGFloat {
        if showsDetail { return detailBarHeight + detailBarSpacing + detailHeight(for: density) }
        guard !items.isEmpty else { return emptyBoardHeight }
        let spacing = rowSpacing(for: density)
        let pages = pages(items: items, density: density, inPages: inPages)
        var tallest = pages.map { IslandComposer.height(of: folded($0), spacing: spacing) }.max() ?? 0
        if pages.indices.contains(page) { tallest = max(tallest, IslandComposer.height(of: pages[page], spacing: spacing)) }
        return tallest + (pages.count > 1 ? pageDotsSpacing + pageDotsHeight : 0)
    }

    /// Three rows of drawn tiles: past that the Island is split into pages.
    public static func pageHeightLimit(for density: IslandDensity) -> CGFloat {
        3 * IslandExpressiveTile.height(for: density) + 2 * rowSpacing(for: density)
    }

    /// The widgets as pages of rows: a single page unless `inPages`.
    public static func pages(
        items: [IslandComposer.Item], density: IslandDensity, inPages: Bool
    ) -> [[[IslandComposer.Item]]] {
        // Shared out as if nothing were unfolded: what the user opens must
        // not leave from under the pointer for another page.
        let rows = IslandComposer.rows(for: items)
        let counts = IslandComposer.pages(
            of: folded(rows), spacing: rowSpacing(for: density), limit: inPages ? pageHeightLimit(for: density) : .infinity
        ).map(\.count)
        var first = 0
        return counts.map { count in
            defer { first += count }
            return Array(rows[first..<first + count])
        }
    }

    private static func folded(_ rows: [[IslandComposer.Item]]) -> [[IslandComposer.Item]] {
        rows.map { $0.map(\.folded) }
    }

    /// The time and the controls stand on either side of the housing when it
    /// leaves them the room: that strip is black anyway. A housing too low or
    /// too wide for them puts the header back below it.
    public static func headerSitsBesideHousing(_ placement: IslandPlacement) -> Bool {
        placement.mode == .notch && placement.anchor.height >= 28
            && (expandedSurfaceWidth(for: placement) - placement.anchor.width) / 2 - expandedHorizontalPadding >= 100
    }

    static func expandedSurfaceWidth(for placement: IslandPlacement) -> CGFloat {
        guard placement.mode == .notch else { return expandedWidth }
        return max(expandedWidth, placement.anchor.width + openWidthBesideHousing)
    }

    /// Height of the open content below the top inset: header, widget area and padding.
    public static func expandedBodyHeight(boardHeight: CGFloat, placement: IslandPlacement? = nil) -> CGFloat {
        if let placement, headerSitsBesideHousing(placement) {
            return expandedHeaderSpacing + boardHeight + expandedBottomPadding
        }
        return expandedTopPadding + expandedHeaderHeight + expandedHeaderSpacing + boardHeight + expandedBottomPadding
    }

    /// Top inset of the expanded content: below the housing in notch mode.
    public static func expandedTopInset(for placement: IslandPlacement) -> CGFloat {
        placement.mode == .notch ? placement.anchor.height : floatingExpandedTopInset
    }

    // MARK: Frames

    /// Screen rectangle of the Island's surface: centred on the anchor,
    /// attached to the top edge, kept on its display.
    public static func frame(for size: CGSize, placement: IslandPlacement) -> CGRect {
        guard size != .zero else { return .zero }
        let screen = placement.screenFrame
        var x = placement.anchor.midX - size.width / 2
        x = min(max(x, screen.minX), screen.maxX - size.width)
        let scale = max(placement.backingScale, 1)
        x = (x * scale).rounded() / scale
        return CGRect(x: x, y: screen.maxY - size.height, width: size.width, height: size.height)
    }

    /// Window rectangle for a surface of `size`: the surface plus a margin on
    /// the sides and below. The top stays on the screen edge.
    public static func panelFrame(for size: CGSize, margin: CGSize, placement: IslandPlacement) -> CGRect {
        let surface = frame(for: size, placement: placement)
        guard surface != .zero else { return .zero }
        return CGRect(
            x: surface.minX - margin.width,
            y: surface.minY - margin.height,
            width: surface.width + 2 * margin.width,
            height: surface.height + margin.height
        )
    }

    /// How the window gets from the frame it has to the frame it needs
    /// without ever clipping the surface mid-animation, and without staying
    /// larger than needed afterwards.
    ///
    /// - `immediate`: set before the state changes. It contains both frames,
    ///   so a surface that grows has its room first.
    /// - `settled`: set once the animation has ended, when the window is then
    ///   larger than the surface needs. `nil` when there is nothing to give back.
    ///
    /// `current` is `nil` when the window is not on screen (or is moving to
    /// another display): it goes straight to the target.
    public static func panelTransition(
        from current: CGRect?, to target: CGRect
    ) -> (immediate: CGRect, settled: CGRect?) {
        guard let current else { return (target, nil) }
        let roomy = current.union(target)
        return (roomy, roomy == target ? nil : target)
    }

    public static func panelMargin(for state: IslandState) -> CGSize {
        state.showsOpenSurface ? expandedPanelMargin : collapsedPanelMargin
    }

    // MARK: Where content goes

    /// The two strips of a collapsed surface that carry content, in screen coordinates. In notch mode they lie on either side
    /// of the housing and never under it; in floating mode they are the two
    /// halves of the tab.
    public static func sideFrames(
        for size: CGSize, placement: IslandPlacement
    ) -> (leading: CGRect, trailing: CGRect) {
        let surface = frame(for: size, placement: placement)
        guard surface != .zero else { return (.zero, .zero) }
        let inner = surface.insetBy(dx: compactSidePadding, dy: 0)
        let gap = placement.mode == .notch ? placement.anchor : CGRect(x: inner.midX, y: inner.minY, width: 0, height: 0)
        let leading = CGRect(
            x: inner.minX, y: inner.minY, width: max(0, gap.minX - inner.minX), height: inner.height
        )
        let trailing = CGRect(
            x: gap.maxX, y: inner.minY, width: max(0, inner.maxX - gap.maxX), height: inner.height
        )
        return (leading, trailing)
    }

    /// Where the open Island lays out its controls, in screen coordinates:
    /// inside the surface, below the housing in notch mode.
    public static func expandedContentFrame(for size: CGSize, placement: IslandPlacement) -> CGRect {
        let surface = frame(for: size, placement: placement)
        guard surface != .zero else { return .zero }
        let top = expandedTopInset(for: placement) + expandedTopPadding
        return CGRect(
            x: surface.minX + expandedHorizontalPadding,
            y: surface.minY + expandedBottomPadding,
            width: max(0, surface.width - 2 * expandedHorizontalPadding),
            height: max(0, surface.height - top - expandedBottomPadding)
        )
    }

    static func pixelAligned(_ size: CGSize, scale: CGFloat) -> CGSize {
        let scale = max(scale, 1)
        return CGSize(
            width: (size.width * scale).rounded() / scale,
            height: (size.height * scale).rounded() / scale
        )
    }
}

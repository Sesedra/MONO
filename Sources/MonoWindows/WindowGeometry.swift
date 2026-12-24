// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation

// Pure geometry for MONO Windows. Nothing here calls AppKit or the
// Accessibility API: displays come in as plain values, frames go out as plain
// values, and every rule is unit-tested.
//
// Two coordinate systems meet in this file, and only here:
//
// - AppKit (`NSScreen.frame`, `NSWindow.frame`): origin at the bottom-left
//   corner of the primary display, y grows upwards. Displays left of or below
//   the primary one have negative coordinates.
// - Accessibility / Quartz (`kAXPositionAttribute`): origin at the top-left
//   corner of the primary display, y grows downwards. A window's position is
//   its top-left corner.
//
// Everything is in points. The scale factor of a display never enters the
// arithmetic: a point is a point on every display.

/// A display, detached from `NSScreen`. Rectangles are in global AppKit
/// coordinates.
public struct WindowDisplay: Equatable, Sendable, Identifiable {
    /// `CGDirectDisplayID`. Changes across reconnections.
    public var id: UInt32
    /// `CGDisplayCreateUUIDFromDisplayID`. Stable across reconnections.
    public var uuid: String?
    public var frame: CGRect
    /// `NSScreen.visibleFrame`: without the menu bar and without the Dock,
    /// wherever the Dock is. With a hidden Dock or menu bar, the system
    /// reports the space as available and so does MONO.
    public var visibleFrame: CGRect
    /// `NSScreen.safeAreaInsets.top`: the height of the camera housing.
    public var safeAreaTop: CGFloat
    public var backingScale: CGFloat
    /// The display that carries the origin of both coordinate systems.
    public var isPrimary: Bool
    public var isBuiltIn: Bool
    /// The display's name, for pickers. Never persisted.
    public var name: String

    public init(
        id: UInt32,
        uuid: String? = nil,
        frame: CGRect,
        visibleFrame: CGRect,
        safeAreaTop: CGFloat = 0,
        backingScale: CGFloat = 2,
        isPrimary: Bool = false,
        isBuiltIn: Bool = false,
        name: String = ""
    ) {
        self.id = id
        self.uuid = uuid
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.safeAreaTop = safeAreaTop
        self.backingScale = backingScale
        self.isPrimary = isPrimary
        self.isBuiltIn = isBuiltIn
        self.name = name
    }

    /// Where a window may be placed on this display: the visible frame,
    /// never above the bottom of the camera housing and never outside the
    /// display, whatever the system reported.
    public var usableArea: CGRect {
        var area = visibleFrame.intersection(frame)
        if area.isNull || area.isEmpty { area = frame }
        let ceiling = frame.maxY - max(safeAreaTop, 0)
        if area.maxY > ceiling {
            area.size.height = max(ceiling - area.minY, 0)
        }
        return area
    }
}

/// The displays attached at one moment, and the conversions that depend on
/// which one is the primary.
public struct DisplayArrangement: Equatable, Sendable {
    public var displays: [WindowDisplay]

    public init(_ displays: [WindowDisplay]) {
        self.displays = displays
    }

    public var isEmpty: Bool { displays.isEmpty }

    /// The display whose top-left corner is the Accessibility origin.
    public var primary: WindowDisplay? {
        displays.first(where: \.isPrimary) ?? displays.first
    }

    public func display(id: UInt32) -> WindowDisplay? {
        displays.first { $0.id == id }
    }

    public func display(uuid: String) -> WindowDisplay? {
        displays.first { $0.uuid == uuid }
    }

    // MARK: Coordinate conversion

    /// The y of the top edge of the primary display, in AppKit coordinates.
    /// Zero-height arrangements (no display) flip around zero.
    private var flipLine: CGFloat { primary?.frame.maxY ?? 0 }

    /// AppKit rectangle → Accessibility rectangle (top-left origin, y down).
    public func accessibilityRect(fromAppKit rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: flipLine - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Accessibility rectangle → AppKit rectangle. The exact inverse of
    /// `accessibilityRect(fromAppKit:)`.
    public func appKitRect(fromAccessibility rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: flipLine - rect.maxY, width: rect.width, height: rect.height)
    }

    // MARK: Which display

    /// The display a window is on: the one it overlaps most. Equal overlaps
    /// go to the display containing the window's centre, then to the first
    /// in the list. A window that touches no display belongs to the nearest
    /// one. `frame` is in AppKit coordinates.
    public func display(containing frame: CGRect) -> WindowDisplay? {
        guard !displays.isEmpty else { return nil }
        let centre = CGPoint(x: frame.midX, y: frame.midY)
        var best: (display: WindowDisplay, area: CGFloat)?
        for display in displays {
            let overlap = display.frame.intersection(frame)
            let area = overlap.isNull ? 0 : overlap.width * overlap.height
            guard area > 0 else { continue }
            if let current = best {
                if area > current.area + 0.5 {
                    best = (display, area)
                } else if abs(area - current.area) <= 0.5,
                          display.frame.contains(centre), !current.display.frame.contains(centre) {
                    best = (display, area)
                }
            } else {
                best = (display, area)
            }
        }
        if let best { return best.display }
        return displays.min { Self.distance(from: centre, to: $0.frame) < Self.distance(from: centre, to: $1.frame) }
    }

    private static func distance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }

    // MARK: Order

    /// Displays in reading order: left to right, then top to bottom. This is
    /// the order "next display" walks through.
    public var ordered: [WindowDisplay] {
        displays.sorted { left, right in
            if left.frame.minX != right.frame.minX { return left.frame.minX < right.frame.minX }
            if left.frame.maxY != right.frame.maxY { return left.frame.maxY > right.frame.maxY }
            return left.id < right.id
        }
    }

    /// The display `offset` steps after `display` in reading order, wrapping
    /// around. `nil` when there is no other display.
    public func display(after display: WindowDisplay, offset: Int) -> WindowDisplay? {
        let order = ordered
        guard order.count > 1, let index = order.firstIndex(where: { $0.id == display.id }) else { return nil }
        let next = ((index + offset) % order.count + order.count) % order.count
        return next == index ? nil : order[next]
    }
}

/// A rectangle inside a usable area, in fractions of it. The origin is the
/// top-left corner and y grows downwards, as one reads a screen.
public struct UnitRect: Equatable, Hashable, Sendable, Codable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public static let full = UnitRect(x: 0, y: 0, width: 1, height: 1)

    /// Smallest fraction a custom rectangle may have on either axis.
    public static let minimumSide = 0.05

    /// The same rectangle, forced inside the unit square: non-finite values
    /// are replaced, the size is brought to `minimumSide…1`, then the origin
    /// is moved so that nothing sticks out.
    public var clamped: UnitRect {
        func finite(_ value: Double, _ fallback: Double) -> Double { value.isFinite ? value : fallback }
        let width = min(max(finite(self.width, 1), Self.minimumSide), 1)
        let height = min(max(finite(self.height, 1), Self.minimumSide), 1)
        // A rectangle that already fits is returned bit for bit: what a
        // profile stored must read back equal to itself.
        func origin(_ value: Double, _ length: Double) -> Double {
            let value = max(finite(value, 0), 0)
            return value + length > 1 + 1e-9 ? 1 - length : value
        }
        return UnitRect(x: origin(x, width), y: origin(y, height), width: width, height: height)
    }
}

/// Frames for layouts. Inputs and outputs are in AppKit coordinates.
public enum WindowLayoutGeometry {
    /// Largest gap the setting accepts, in points.
    public static let maximumGap: CGFloat = 32

    /// The frame of `unit` inside `usable`, on whole points.
    ///
    /// Edges are rounded, not sizes: two layouts that share an edge (left and
    /// right half) meet exactly, without a seam or an overlap, whatever the
    /// width of the display.
    ///
    /// `gap` leaves that many points between the window and the edges of the
    /// usable area, and the same distance between two neighbouring windows
    /// (each gives up half of it).
    public static func frame(for unit: UnitRect, in usable: CGRect, gap: CGFloat = 0) -> CGRect {
        let unit = unit.clamped
        let gap = min(max(gap, 0), maximumGap)
        let epsilon = 0.0005

        func edge(_ fraction: Double, origin: CGFloat, length: CGFloat) -> CGFloat {
            (origin + CGFloat(fraction) * length).rounded()
        }
        func inset(_ fraction: Double) -> CGFloat {
            // An edge on the border of the usable area gets the whole gap;
            // an inner edge gets half, its neighbour the other half.
            fraction <= epsilon || fraction >= 1 - epsilon ? gap : gap / 2
        }

        var minX = edge(unit.x, origin: usable.minX, length: usable.width) + inset(unit.x)
        var maxX = edge(unit.x + unit.width, origin: usable.minX, length: usable.width) - inset(unit.x + unit.width)
        // Unit y runs downwards from the top of the usable area.
        var maxY = edge(1 - unit.y, origin: usable.minY, length: usable.height) - inset(unit.y)
        var minY = edge(1 - unit.y - unit.height, origin: usable.minY, length: usable.height) + inset(unit.y + unit.height)

        minX = minX.rounded()
        maxX = maxX.rounded()
        minY = minY.rounded()
        maxY = maxY.rounded()
        // A gap larger than the tile (tiny display) must not invert it.
        if maxX - minX < 1 {
            minX = edge(unit.x, origin: usable.minX, length: usable.width)
            maxX = max(edge(unit.x + unit.width, origin: usable.minX, length: usable.width), minX + 1)
        }
        if maxY - minY < 1 {
            maxY = edge(1 - unit.y, origin: usable.minY, length: usable.height)
            minY = min(edge(1 - unit.y - unit.height, origin: usable.minY, length: usable.height), maxY - 1)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// `frame` as fractions of `usable`. The inverse of `frame(for:in:)` up
    /// to rounding; a frame that sticks out of the area is brought inside.
    public static func unitRect(of frame: CGRect, in usable: CGRect) -> UnitRect {
        guard usable.width > 0, usable.height > 0 else { return .full }
        return UnitRect(
            x: Double((frame.minX - usable.minX) / usable.width),
            y: Double((usable.maxY - frame.maxY) / usable.height),
            width: Double(frame.width / usable.width),
            height: Double(frame.height / usable.height)
        ).clamped
    }

    /// `frame` moved, and shrunk only if it must be, so that it lies inside
    /// `usable`. On whole points.
    public static func clamp(_ frame: CGRect, to usable: CGRect) -> CGRect {
        let area = usable.integralInside
        let width = min(frame.width.rounded(), area.width)
        let height = min(frame.height.rounded(), area.height)
        let x = min(max(frame.minX.rounded(), area.minX), area.maxX - width)
        let y = min(max(frame.minY.rounded(), area.minY), area.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// A window of `size` centred in `usable`, clamped to it.
    public static func centred(size: CGSize, in usable: CGRect) -> CGRect {
        let origin = CGPoint(x: usable.midX - size.width / 2, y: usable.midY - size.height / 2)
        return clamp(CGRect(origin: origin, size: size), to: usable)
    }

    /// Where a window that kept `actualSize` should sit when the layout asked
    /// for `target`: anchored to the target's top-left corner, then pushed
    /// back inside `usable`. A right half whose application insists on being
    /// wider therefore ends against the right edge instead of hanging off it;
    /// a window larger than the area keeps its top-left corner visible.
    public static func settled(target: CGRect, actualSize: CGSize, in usable: CGRect) -> CGRect {
        let size = CGSize(width: actualSize.width.rounded(), height: actualSize.height.rounded())
        var x = target.minX
        // Top-left anchored: in AppKit coordinates the top edge is `maxY`.
        var y = target.maxY - size.height
        if x + size.width > usable.maxX { x = usable.maxX - size.width }
        if x < usable.minX { x = usable.minX }
        if y < usable.minY { y = usable.minY }
        if y + size.height > usable.maxY { y = usable.maxY - size.height }
        return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }

    /// The frame on `destination` that keeps a window's relative position and
    /// proportion from `source`. A window that stuck out of the source area
    /// is brought inside the destination.
    public static func transposed(_ frame: CGRect, from source: CGRect, to destination: CGRect) -> CGRect {
        self.frame(for: unitRect(of: frame, in: source), in: destination, gap: 0)
    }
}

private extension CGRect {
    /// The largest rectangle on whole points inside the receiver.
    var integralInside: CGRect {
        let minX = self.minX.rounded(.up)
        let minY = self.minY.rounded(.up)
        let maxX = self.maxX.rounded(.down)
        let maxY = self.maxY.rounded(.down)
        return CGRect(x: minX, y: minY, width: max(maxX - minX, 0), height: max(maxY - minY, 0))
    }
}

/// Compares frames read back from an application with the frames MONO asked
/// for. Applications answer in points that are not always whole.
public enum FrameComparison {
    /// One point: below this, two edges are the same edge.
    public static let tolerance: CGFloat = 1

    public static func same(_ left: CGFloat, _ right: CGFloat) -> Bool {
        abs(left - right) <= tolerance
    }

    public static func sameSize(_ left: CGSize, _ right: CGSize) -> Bool {
        same(left.width, right.width) && same(left.height, right.height)
    }

    public static func sameOrigin(_ left: CGPoint, _ right: CGPoint) -> Bool {
        same(left.x, right.x) && same(left.y, right.y)
    }

    public static func same(_ left: CGRect, _ right: CGRect) -> Bool {
        sameOrigin(left.origin, right.origin) && sameSize(left.size, right.size)
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation

// Where a capture falls on the displays. Pure geometry: no window, no screen
// is read here.
//
// Everything is in AppKit's global coordinates (points, origin at the bottom
// left of the primary display, y upwards) until the last step, which speaks
// ScreenCaptureKit's: points from the top left of one display, and pixels.

/// A display as a capture sees it.
public struct CaptureDisplay: Identifiable, Equatable, Sendable {
    public let id: UInt32
    public let name: String
    public let frame: CGRect
    /// Pixels per point.
    public let scale: CGFloat

    public init(id: UInt32, name: String, frame: CGRect, scale: CGFloat) {
        self.id = id
        self.name = name
        self.frame = frame
        self.scale = max(scale, 1)
    }

    public var pixelSize: CGSize {
        CGSize(width: (frame.width * scale).rounded(), height: (frame.height * scale).rounded())
    }
}

/// A window that can be captured. The application's name is shown to the
/// user while choosing; it is never logged or kept. No title is read.
public struct CaptureWindow: Identifiable, Equatable, Sendable {
    public let id: UInt32
    public let applicationName: String
    /// AppKit global coordinates.
    public let frame: CGRect

    public init(id: UInt32, applicationName: String, frame: CGRect) {
        self.id = id
        self.applicationName = applicationName
        self.frame = frame
    }
}

/// What to read of one display, and where it goes in the final image.
public struct CapturePiece: Equatable, Sendable {
    public let displayID: UInt32
    /// Points, from the top left of the display, on its pixel grid.
    public let sourceRect: CGRect
    /// Exact size of what is read, in the display's own pixels.
    public let pixelSize: CGSize
    /// In the final image, in pixels, origin at the bottom left.
    public let destination: CGRect
}

public struct CapturePlan: Equatable, Sendable {
    public let pieces: [CapturePiece]
    /// Pixels.
    public let size: CGSize
    /// Pixels per point of the final image: that of the sharpest display
    /// touched, so that nothing is lost on the Retina side.
    public let scale: CGFloat
}

public enum CaptureGeometry {
    /// How an area is read, display by display. `nil` when it touches none.
    ///
    /// An area across two displays gives one piece per display, each read at
    /// that display's own resolution; the pieces are then drawn side by side
    /// at the higher scale. A part of the area on no display stays transparent.
    public static func plan(for area: CGRect, on displays: [CaptureDisplay]) -> CapturePlan? {
        let cuts: [(display: CaptureDisplay, rect: CGRect)] = displays.compactMap { display in
            let cut = area.standardized.intersection(display.frame)
            guard !cut.isNull, cut.width > 0, cut.height > 0 else { return nil }
            let snapped = snap(cut, to: display)
            return snapped.isEmpty ? nil : (display, snapped)
        }
        guard let first = cuts.first else { return nil }
        let bounds = cuts.dropFirst().reduce(first.rect) { $0.union($1.rect) }
        let scale = cuts.map(\.display.scale).max() ?? 1
        let pieces = cuts.map { display, rect in
            CapturePiece(
                displayID: display.id,
                sourceRect: CGRect(
                    x: rect.minX - display.frame.minX, y: display.frame.maxY - rect.maxY,
                    width: rect.width, height: rect.height
                ),
                pixelSize: CGSize(
                    width: (rect.width * display.scale).rounded(), height: (rect.height * display.scale).rounded()
                ),
                destination: CGRect(
                    x: ((rect.minX - bounds.minX) * scale).rounded(), y: ((rect.minY - bounds.minY) * scale).rounded(),
                    width: (rect.width * scale).rounded(), height: (rect.height * scale).rounded()
                )
            )
        }
        return CapturePlan(
            pieces: pieces,
            size: CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded()),
            scale: scale
        )
    }

    /// The nearest rectangle whose edges fall between two pixels, at least
    /// one pixel wide and high and inside the display.
    static func snap(_ rect: CGRect, to display: CaptureDisplay) -> CGRect {
        let scale = display.scale
        func edges(_ low: CGFloat, _ high: CGFloat, _ origin: CGFloat, _ length: CGFloat) -> (CGFloat, CGFloat) {
            let limit = (length * scale).rounded()
            var start = min(max(((low - origin) * scale).rounded(), 0), limit)
            var end = min(max(((high - origin) * scale).rounded(), 0), limit)
            if end <= start {
                start = min(start, limit - 1)
                end = start + 1
            }
            return (origin + start / scale, origin + end / scale)
        }
        let x = edges(rect.minX, rect.maxX, display.frame.minX, display.frame.width)
        let y = edges(rect.minY, rect.maxY, display.frame.minY, display.frame.height)
        return CGRect(x: x.0, y: y.0, width: x.1 - x.0, height: y.1 - y.0)
    }

    /// Between AppKit's global coordinates and Core Graphics' (origin at the
    /// top left of the primary display, y downwards). Its own inverse.
    public static func flipped(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// The display that holds a point, else the nearest one.
    public static func display(at point: CGPoint, in displays: [CaptureDisplay]) -> CaptureDisplay? {
        if let holder = displays.first(where: { $0.frame.contains(point) }) { return holder }
        func distance(_ frame: CGRect) -> CGFloat {
            hypot(max(frame.minX - point.x, 0, point.x - frame.maxX), max(frame.minY - point.y, 0, point.y - frame.maxY))
        }
        return displays.min { distance($0.frame) < distance($1.frame) }
    }

    /// "640 × 400", in points. The pixel size is told apart when it differs.
    public static func dimensions(_ size: CGSize) -> String {
        "\(Int(size.width.rounded())) × \(Int(size.height.rounded()))"
    }
}

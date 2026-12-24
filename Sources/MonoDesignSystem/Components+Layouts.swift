// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

// Window layouts, drawn: the glyph of a layout, a picker of glyphs, the
// schematic of the displays with the destination on it, the overlay that
// shows the destination on the real screen, and what profiles look like.
//
// Geometry only. MONO does not capture windows, so nothing here is a
// thumbnail: a layout is a region of a screen, and that is what is drawn.

// MARK: - Layout shape

/// Where a window goes on a screen, as one or more unit rectangles of the
/// usable area. The origin is the **top left** and y grows downwards, as in
/// SwiftUI; use `init(appKitUnitRect:)` for a rectangle whose origin is at
/// the bottom left.
public struct MonoLayoutShape: Hashable, Sendable {
    public let regions: [CGRect]

    public init(_ regions: [CGRect]) {
        self.regions = regions.map(Self.clamped)
    }

    public init(_ region: CGRect) {
        self.init([region])
    }

    public init(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        self.init([CGRect(x: x, y: y, width: width, height: height)])
    }

    /// A unit rectangle in AppKit's orientation (origin at the bottom left).
    public init(appKitUnitRect rect: CGRect) {
        self.init([CGRect(x: rect.minX, y: 1 - rect.maxY, width: rect.width, height: rect.height)])
    }

    private static func clamped(_ rect: CGRect) -> CGRect {
        let rect = rect.standardized
        let x = min(max(rect.minX, 0), 1)
        let y = min(max(rect.minY, 0), 1)
        return CGRect(x: x, y: y, width: min(max(rect.width, 0), 1 - x), height: min(max(rect.height, 0), 1 - y))
    }

    public static let maximise = MonoLayoutShape(x: 0, y: 0, width: 1, height: 1)
    public static let leftHalf = MonoLayoutShape(x: 0, y: 0, width: 0.5, height: 1)
    public static let rightHalf = MonoLayoutShape(x: 0.5, y: 0, width: 0.5, height: 1)
    public static let topHalf = MonoLayoutShape(x: 0, y: 0, width: 1, height: 0.5)
    public static let bottomHalf = MonoLayoutShape(x: 0, y: 0.5, width: 1, height: 0.5)
    public static let leftThird = MonoLayoutShape(x: 0, y: 0, width: 1.0 / 3, height: 1)
    public static let centreThird = MonoLayoutShape(x: 1.0 / 3, y: 0, width: 1.0 / 3, height: 1)
    public static let rightThird = MonoLayoutShape(x: 2.0 / 3, y: 0, width: 1.0 / 3, height: 1)
    public static let leftTwoThirds = MonoLayoutShape(x: 0, y: 0, width: 2.0 / 3, height: 1)
    public static let rightTwoThirds = MonoLayoutShape(x: 1.0 / 3, y: 0, width: 2.0 / 3, height: 1)
    public static let topLeft = MonoLayoutShape(x: 0, y: 0, width: 0.5, height: 0.5)
    public static let topRight = MonoLayoutShape(x: 0.5, y: 0, width: 0.5, height: 0.5)
    public static let bottomLeft = MonoLayoutShape(x: 0, y: 0.5, width: 0.5, height: 0.5)
    public static let bottomRight = MonoLayoutShape(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
    /// A window centred without filling the screen. The drawn proportion is
    /// a convention: centring keeps the window's own size.
    public static let centre = MonoLayoutShape(x: 0.2, y: 0.16, width: 0.6, height: 0.68)
}

// MARK: - Layout glyph

/// How strongly a layout glyph is drawn.
public enum MonoLayoutGlyphEmphasis: Sendable {
    case rest
    case hover
    case selected
    /// On an inverted fill (a selected chip, a primary button).
    case onProminent
}

/// The drawing of a layout: the outline of a screen with the destination
/// filled. Legible from 16 to 64 points and beyond; lines and gaps are
/// snapped to device pixels. Disabled follows `\.isEnabled`.
///
/// The glyph is decoration next to a title: it is hidden from VoiceOver.
public struct MonoLayoutGlyph: View {
    let shape: MonoLayoutShape
    let size: CGFloat
    let emphasis: MonoLayoutGlyphEmphasis
    @Environment(\.monoTheme) private var theme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.isEnabled) private var isEnabled

    /// - Parameter size: the width. The height is 72 % of it.
    public init(_ shape: MonoLayoutShape, size: CGFloat = 20, emphasis: MonoLayoutGlyphEmphasis = .rest) {
        self.shape = shape
        self.size = size
        self.emphasis = emphasis
    }

    public var body: some View {
        let geometry = MonoLayoutGlyphGeometry(size: size, scale: displayScale)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: geometry.radius, style: .continuous)
                .strokeBorder(outline, lineWidth: geometry.lineWidth)
            ForEach(Array(geometry.regionRects(for: shape).enumerated()), id: \.offset) { _, rect in
                RoundedRectangle(cornerRadius: geometry.regionRadius, style: .continuous)
                    .fill(fill)
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
            }
        }
        .frame(width: geometry.size.width, height: geometry.size.height)
        .opacity(isEnabled ? 1 : MonoOpacity.disabled)
        .accessibilityHidden(true)
    }

    private var outline: Color {
        switch emphasis {
        case .rest, .hover: theme.textSecondary
        case .selected: theme.textPrimary
        case .onProminent: theme.onProminentFill.opacity(0.7)
        }
    }

    private var fill: Color {
        switch emphasis {
        case .rest: theme.textPrimary.opacity(0.72)
        case .hover, .selected: theme.textPrimary
        case .onProminent: theme.onProminentFill
        }
    }
}

/// The measurements of a layout glyph at a size. Internal, and tested: the
/// region must stay inside the outline and at least a pixel wide.
struct MonoLayoutGlyphGeometry {
    let size: CGSize
    let lineWidth: CGFloat
    let radius: CGFloat
    /// Between the outline and the regions, and between two regions.
    let gap: CGFloat
    let regionRadius: CGFloat
    private let pixel: CGFloat

    init(size width: CGFloat, scale: CGFloat) {
        pixel = 1 / max(scale, 1)
        let snappedWidth = (width / pixel).rounded() * pixel
        size = CGSize(width: snappedWidth, height: ((width * 0.72) / pixel).rounded() * pixel)
        lineWidth = width < 24 ? 1 : (width < 48 ? 1.25 : 1.5)
        gap = max(1, ((width * 0.055) / pixel).rounded() * pixel)
        radius = min(max((width * 0.14).rounded(), 2), 8)
        regionRadius = max(radius - lineWidth - gap, 1)
    }

    /// The area the regions share: inside the outline and its gap.
    var inner: CGRect {
        CGRect(origin: .zero, size: size).insetBy(dx: lineWidth + gap, dy: lineWidth + gap)
    }

    func regionRects(for shape: MonoLayoutShape) -> [CGRect] {
        let inner = inner
        let half = gap / 2
        return shape.regions.map { unit in
            // An edge on the border of the screen touches the inner area; an
            // edge inside the screen steps back half a gap, so two regions
            // side by side are a gap apart.
            let minX = inner.minX + unit.minX * inner.width + (unit.minX > 0.001 ? half : 0)
            let maxX = inner.minX + unit.maxX * inner.width - (unit.maxX < 0.999 ? half : 0)
            let minY = inner.minY + unit.minY * inner.height + (unit.minY > 0.001 ? half : 0)
            let maxY = inner.minY + unit.maxY * inner.height - (unit.maxY < 0.999 ? half : 0)
            let x = snap(minX)
            let y = snap(minY)
            return CGRect(x: x, y: y, width: max(snap(maxX) - x, pixel), height: max(snap(maxY) - y, pixel))
        }
    }

    private func snap(_ value: CGFloat) -> CGFloat {
        (value / pixel).rounded() * pixel
    }
}

// MARK: - Layout picker

/// One choice of a layout picker.
public struct MonoLayoutPickerItem<ID: Hashable>: Identifiable {
    public let id: ID
    public let title: Text
    public let shape: MonoLayoutShape
    public let keys: [String]
    public let isEnabled: Bool

    /// - Parameter keys: the layout's shortcut, as key caps.
    public init(id: ID, title: LocalizedStringKey, shape: MonoLayoutShape, keys: [String] = [], isEnabled: Bool = true) {
        self.id = id
        self.title = Text(title)
        self.shape = shape
        self.keys = keys
        self.isEnabled = isEnabled
    }
}

/// A grid of layouts: glyph, title and shortcut for each. The selection is
/// one highlight that glides from cell to cell.
///
/// The picker draws; the host owns the keys. For the arrows, call
/// `MonoLayoutPicker.selection(from:moving:in:columns:)` and store the
/// result; Return calls what `onActivate` calls.
public struct MonoLayoutPicker<ID: Hashable>: View {
    let items: [MonoLayoutPickerItem<ID>]
    let selection: ID?
    let columns: Int
    let titleLines: Int
    let onHover: ((ID?) -> Void)?
    let onActivate: (ID) -> Void
    @Environment(\.monoTheme) private var theme

    /// - Parameters:
    ///   - titleLines: lines every title may take, and reserves: two when
    ///     the names are long ("Bottom Right Quarter") or translated.
    ///   - onHover: the cell under the pointer, for a host that previews
    ///     what the pointer is on. `nil` when the pointer leaves.
    public init(
        items: [MonoLayoutPickerItem<ID>],
        selection: ID?,
        columns: Int = 5,
        titleLines: Int = 1,
        onHover: ((ID?) -> Void)? = nil,
        onActivate: @escaping (ID) -> Void
    ) {
        self.items = items
        self.selection = selection
        self.columns = max(columns, 1)
        self.titleLines = max(titleLines, 1)
        self.onHover = onHover
        self.onActivate = onActivate
    }

    /// The cell reached from `selection` with an arrow key. The cursor stops
    /// at the edges and skips layouts that are not enabled.
    public nonisolated static func selection(
        from selection: ID?, moving direction: MonoMoveDirection,
        in items: [MonoLayoutPickerItem<ID>], columns: Int
    ) -> ID? {
        let index = MonoGridNavigation.index(
            from: items.firstIndex { $0.id == selection }, moving: direction,
            count: items.count, columns: max(columns, 1), isEnabled: { items[$0].isEnabled }
        )
        return index.map { items[$0].id }
    }

    public var body: some View {
        let rows = stride(from: 0, to: items.count, by: columns).map {
            Array(items[$0..<min($0 + columns, items.count)])
        }
        // The row of key caps exists when at least one layout has a shortcut.
        let showsKeys = items.contains { !$0.keys.isEmpty }
        VStack(spacing: MonoSpacing.xs) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: MonoSpacing.xs) {
                    ForEach(row) { item in
                        MonoLayoutPickerCell(
                            item: item, isSelected: item.id == selection,
                            titleLines: titleLines, showsKeys: showsKeys,
                            onHover: onHover, onActivate: onActivate
                        )
                        .monoSelectionAnchor(item.id)
                    }
                    // A shorter last row keeps the width of its cells.
                    ForEach(0..<(columns - row.count), id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity).frame(height: 1)
                    }
                }
            }
        }
        // The cursor of the grid is the keyboard focus: a fill and the
        // selection outline, which is what reads at 3:1 and more.
        .monoSelectionHighlight(selection, radius: MonoRadius.md, isOutlined: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Layouts")
    }
}

private struct MonoLayoutPickerCell<ID: Hashable>: View {
    let item: MonoLayoutPickerItem<ID>
    let isSelected: Bool
    let titleLines: Int
    let showsKeys: Bool
    let onHover: ((ID?) -> Void)?
    let onActivate: (ID) -> Void

    var body: some View {
        Button { onActivate(item.id) } label: {
            MonoLayoutPickerCellLabel(item: item, isSelected: isSelected, titleLines: titleLines, showsKeys: showsKeys)
        }
        .buttonStyle(MonoResultRowButtonStyle(isSelected: false, shape: MonoRadius.shape(MonoRadius.md)))
        .disabled(!item.isEnabled)
        .onHover { inside in onHover?(inside ? item.id : nil) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct MonoLayoutPickerCellLabel<ID: Hashable>: View {
    let item: MonoLayoutPickerItem<ID>
    let isSelected: Bool
    let titleLines: Int
    let showsKeys: Bool
    @Environment(\.monoTheme) private var theme

    var body: some View {
        VStack(spacing: MonoSpacing.tight) {
            MonoLayoutGlyph(item.shape, size: 44, emphasis: isSelected ? .selected : .rest)
            item.title
                .font(isSelected ? MonoFont.captionEmphasised : MonoFont.caption)
                .foregroundStyle(isSelected ? theme.textPrimary : theme.textSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(titleLines)
                // Every title takes the room of `titleLines` lines, so the
                // glyphs of a row share one line whatever their names.
                .frame(height: titleLines > 1 ? CGFloat(titleLines) * 14 : nil, alignment: .top)
                .contentTransition(.identity)
            if showsKeys {
                // The row of caps keeps its height when a layout has no shortcut.
                ZStack {
                    if item.keys.isEmpty {
                        Color.clear
                    } else {
                        ShortcutBadge(item.keys)
                    }
                }
                .frame(height: 19)
            }
        }
        .padding(.horizontal, MonoSpacing.xs)
        .padding(.vertical, MonoSpacing.snug)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Displays

/// A display, as the schematic needs it: its frame and its usable area, in
/// AppKit's global coordinates (origin at the bottom left of the main
/// display, y upwards), exactly as `NSScreen.frame` and
/// `NSScreen.visibleFrame` give them.
public struct MonoDisplayDescriptor: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let frame: CGRect
    public let visibleFrame: CGRect

    public init(id: String, name: String, frame: CGRect, visibleFrame: CGRect) {
        self.id = id
        self.name = name
        self.frame = frame
        self.visibleFrame = visibleFrame
    }
}

/// A destination on a display: a layout of its usable area.
public struct MonoDisplayTarget: Hashable, Sendable {
    public let displayID: String
    public let shape: MonoLayoutShape

    public init(displayID: String, shape: MonoLayoutShape) {
        self.displayID = displayID
        self.shape = shape
    }
}

/// Where each display, its usable area and the destinations fall when the
/// arrangement is drawn in a given size. Pure, and tested.
public struct MonoDisplayArrangementLayout: Equatable, Sendable {
    public struct Placement: Equatable, Sendable {
        public let id: String
        /// The display, in the drawing (origin at the top left).
        public let frame: CGRect
        /// Its usable area: the frame without the menu bar and the Dock.
        public let usable: CGRect
    }

    public let placements: [Placement]
    /// Points of the drawing per point of screen.
    public let scale: CGFloat

    public init(displays: [MonoDisplayDescriptor], in size: CGSize) {
        guard let first = displays.first, size.width > 0, size.height > 0 else {
            placements = []
            scale = 0
            return
        }
        let union = displays.dropFirst().reduce(first.frame) { $0.union($1.frame) }
        guard union.width > 0, union.height > 0 else {
            placements = []
            scale = 0
            return
        }
        let scale = min(size.width / union.width, size.height / union.height)
        let offset = CGPoint(
            x: (size.width - union.width * scale) / 2,
            y: (size.height - union.height * scale) / 2
        )
        func convert(_ rect: CGRect) -> CGRect {
            // AppKit's y grows upwards; the drawing's grows downwards.
            CGRect(
                x: offset.x + (rect.minX - union.minX) * scale,
                y: offset.y + (union.maxY - rect.maxY) * scale,
                width: rect.width * scale,
                height: rect.height * scale
            )
        }
        self.scale = scale
        placements = displays.map { display in
            Placement(
                id: display.id, frame: convert(display.frame),
                usable: convert(display.visibleFrame.intersection(display.frame))
            )
        }
    }

    /// The rectangles of a destination, in the drawing.
    public func rects(for target: MonoDisplayTarget, inset: CGFloat = 0) -> [CGRect] {
        guard let placement = placements.first(where: { $0.id == target.displayID }) else { return [] }
        let usable = placement.usable
        return target.shape.regions.map { unit in
            CGRect(
                x: usable.minX + unit.minX * usable.width,
                y: usable.minY + unit.minY * usable.height,
                width: unit.width * usable.width,
                height: unit.height * usable.height
            ).insetBy(dx: inset, dy: inset)
        }
    }
}

/// The schematic of the displays, arranged as they are, with the menu bar
/// and Dock insets of each usable area and the destination of the selected
/// layout. The larger preview of a layout picker, and the map of a profile.
///
/// When the destination changes, the region glides to its new place: it
/// does not flash and nothing else is drawn again. With Reduce Motion it
/// jumps.
public struct MonoDisplayArrangement: View {
    let displays: [MonoDisplayDescriptor]
    let targets: [MonoDisplayTarget]
    let height: CGFloat
    @Environment(\.monoTheme) private var theme
    @Environment(\.displayScale) private var displayScale

    /// - Parameters:
    ///   - targets: usually one destination; several for a profile.
    ///   - height: the height of the drawing. It takes the width it is given.
    public init(displays: [MonoDisplayDescriptor], targets: [MonoDisplayTarget] = [], height: CGFloat = 132) {
        self.displays = displays
        self.targets = targets
        self.height = height
    }

    public var body: some View {
        GeometryReader { proxy in
            let layout = MonoDisplayArrangementLayout(displays: displays, in: proxy.size)
            let targeted = Set(targets.map(\.displayID))
            ZStack(alignment: .topLeading) {
                ForEach(layout.placements, id: \.id) { placement in
                    display(placement, isTargeted: targeted.contains(placement.id) || targets.isEmpty)
                }
                MonoGlideLayers(
                    rects: targets.flatMap { layout.rects(for: $0, inset: 2) },
                    style: MonoGlideStyle(
                        fill: theme.textPrimary.opacity(0.2),
                        stroke: theme.textPrimary.opacity(0.85), lineWidth: 1.5, radius: 4
                    ),
                    motion: .preview
                )
                .allowsHitTesting(false)
                ForEach(layout.placements, id: \.id) { placement in
                    if let name = displays.first(where: { $0.id == placement.id })?.name,
                       placement.usable.width >= 56, placement.usable.height >= 30 {
                        // On an opaque chip, above the regions: the edge of a
                        // region may pass behind a name, never through it.
                        Text(verbatim: name)
                            .font(MonoFont.footnote)
                            .foregroundStyle(theme.textSecondary)
                            .lineLimit(1)
                            .padding(.horizontal, MonoSpacing.xs)
                            .frame(height: 14)
                            .background(theme.surfaceOpaque, in: MonoRadius.shape(3))
                            .frame(maxWidth: max(placement.usable.width - 10, 0), alignment: .leading)
                            .offset(x: placement.usable.minX + 5, y: placement.usable.maxY - 19)
                    }
                }
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: displays.map(\.name).joined(separator: ", ")))
    }

    private func display(_ placement: MonoDisplayArrangementLayout.Placement, isTargeted: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        let frame = placement.frame.insetBy(dx: 1.5, dy: 1.5)
        let usable = placement.usable
        // What the usable area leaves out, edge by edge: the menu bar at
        // the top, the Dock on the edge where it sits.
        let top = usable.minY - placement.frame.minY
        let bottom = placement.frame.maxY - usable.maxY
        let left = usable.minX - placement.frame.minX
        let right = placement.frame.maxX - usable.maxX
        return ZStack(alignment: .topLeading) {
            shape.fill(theme.surfaceRaised)
            if top > 0.5 {
                // The menu bar: a band across the top.
                Rectangle()
                    .fill(theme.textPrimary.opacity(0.3))
                    .frame(width: frame.width, height: max(top - 1.5, 2))
            }
            if bottom > 0.5 {
                dock(length: frame.width * 0.5, thickness: max(bottom - 3.5, 2), isHorizontal: true)
                    .offset(x: frame.width * 0.25, y: frame.height - max(bottom - 3.5, 2) - 2)
            }
            if left > 0.5 {
                dock(length: frame.height * 0.5, thickness: max(left - 3.5, 2), isHorizontal: false)
                    .offset(x: 2, y: frame.height * 0.25)
            }
            if right > 0.5 {
                dock(length: frame.height * 0.5, thickness: max(right - 3.5, 2), isHorizontal: false)
                    .offset(x: frame.width - max(right - 3.5, 2) - 2, y: frame.height * 0.25)
            }
        }
        .frame(width: frame.width, height: frame.height, alignment: .topLeading)
        .clipShape(shape)
        .overlay(shape.strokeBorder(isTargeted ? theme.textSecondary : theme.separator, lineWidth: 1))
        .opacity(isTargeted ? 1 : 0.6)
        .offset(x: frame.minX, y: frame.minY)
    }
}

private extension MonoDisplayArrangement {
    /// The Dock: a short bar on its edge.
    func dock(length: CGFloat, thickness: CGFloat, isHorizontal: Bool) -> some View {
        Capsule()
            .fill(theme.textPrimary.opacity(0.38))
            .frame(width: isHorizontal ? length : thickness, height: isHorizontal ? thickness : length)
    }
}

// MARK: - Placement overlay

/// The rectangle that shows, on the real screen, where the window would go.
/// The host puts it in a borderless, click-through window that covers the
/// display, and gives it the destination in the view's coordinates
/// (`MonoPlacementOverlay.rect(forScreenRect:inScreenFrame:)`).
///
/// It is unobtrusive: a grey veil and a thin line, legible on any content
/// because the line is doubled (light inside, dark outside). It appears and
/// goes in 90 ms, and glides when the destination changes.
///
/// - Reduce Transparency: no veil; the doubled line alone, opaque.
/// - Reduce Motion: it fades in and out and jumps between destinations.
public struct MonoPlacementOverlay: View {
    let targets: [CGRect]
    let generation: Int
    @Environment(\.monoReduceTransparency) private var reduceTransparency

    /// Inset of the drawn rectangle inside the destination, so that it reads
    /// as a preview and not as the window's own edge.
    public nonisolated static let inset: CGFloat = 5
    public nonisolated static let radius: CGFloat = 12

    /// - Parameters:
    ///   - target: the destination, or `nil` to hide the overlay.
    ///   - generation: bump it when the overlay moves to another display, so
    ///     it jumps there.
    public init(target: CGRect?, generation: Int = 0) {
        targets = target.map { [$0] } ?? []
        self.generation = generation
    }

    /// Several destinations on one display: what a work profile would do.
    /// - Parameter targets: in the view's coordinates; empty hides the overlay.
    public init(targets: [CGRect], generation: Int = 0) {
        self.targets = targets
        self.generation = generation
    }

    /// A rectangle of AppKit's global screen coordinates, in the coordinates
    /// of a view that covers `screenFrame` (origin at the top left).
    public nonisolated static func rect(forScreenRect rect: CGRect, inScreenFrame screenFrame: CGRect) -> CGRect {
        CGRect(
            x: rect.minX - screenFrame.minX,
            y: screenFrame.maxY - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    public var body: some View {
        MonoGlideLayers(
            rects: targets.map { $0.insetBy(dx: Self.inset, dy: Self.inset) },
            style: MonoGlideStyle(
                // A mid grey veil lightens dark content and darkens light
                // content, so the region shows on both.
                fill: reduceTransparency ? .clear : Color(white: 0.5).opacity(0.26),
                stroke: Color.white.opacity(reduceTransparency ? 1 : 0.9),
                lineWidth: reduceTransparency ? 2 : 1.5,
                radius: Self.radius,
                outerStroke: Color.black.opacity(reduceTransparency ? 1 : 0.45),
                outerLineWidth: 1
            ),
            motion: .preview,
            generation: generation
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Profiles

/// One line of a work profile: an application, a layout, a display.
public struct MonoProfileAssignment: Identifiable {
    public let id: String
    public let appName: String
    public let icon: NSImage?
    public let shape: MonoLayoutShape
    public let layoutTitle: Text
    public let displayName: String

    public init(
        id: String, appName: String, icon: NSImage?, shape: MonoLayoutShape,
        layoutTitle: LocalizedStringKey, displayName: String
    ) {
        self.id = id
        self.appName = appName
        self.icon = icon
        self.shape = shape
        self.layoutTitle = Text(layoutTitle)
        self.displayName = displayName
    }
}

/// An application icon at a small size, with a placeholder of the same size.
struct MonoAppIcon: View {
    let image: NSImage?
    let size: CGFloat
    @Environment(\.monoTheme) private var theme

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .fill(theme.fillHover)
                    .padding(size * 0.08)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A work profile in a list: its name, what it places and where, as a strip
/// of application icons paired with layout glyphs, and the displays it
/// targets. With an `action` it is a button; `isSelected` is the keyboard
/// cursor, drawn by the list's moving highlight.
public struct MonoProfileRow<Trailing: View>: View {
    let name: String
    let assignments: [MonoProfileAssignment]
    let isSelected: Bool
    let action: (() -> Void)?
    let trailing: Trailing
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoMetrics) private var metrics

    /// How many assignments the strip draws before it says "+n".
    public nonisolated static var stripLimit: Int { 5 }

    public init(
        name: String,
        assignments: [MonoProfileAssignment],
        isSelected: Bool = false,
        action: (() -> Void)? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.name = name
        self.assignments = assignments
        self.isSelected = isSelected
        self.action = action
        self.trailing = trailing()
    }

    public var body: some View {
        Button(action: { action?() }) { content }
            .buttonStyle(MonoResultRowButtonStyle(isSelected: false, shape: MonoRadius.shape(metrics.rowRadius)))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(verbatim: name))
            .accessibilityValue(Text(verbatim: accessibilitySummary))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var displayNames: [String] {
        var seen = Set<String>()
        return assignments.map(\.displayName).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private var accessibilitySummary: String {
        assignments.map(\.appName).joined(separator: ", ") + ". " + displayNames.joined(separator: ", ")
    }

    private var content: some View {
        HStack(spacing: metrics.itemSpacing + 2) {
            VStack(alignment: .leading, spacing: MonoSpacing.tight) {
                HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.sm) {
                    Text(verbatim: name)
                        .font(MonoFont.bodyEmphasised)
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                    HStack(spacing: MonoSpacing.xs) {
                        Image(systemName: displayNames.count > 1 ? "rectangle.on.rectangle" : "display")
                            .font(.system(size: MonoIconSize.micro, weight: .semibold))
                            .accessibilityHidden(true)
                        Text(verbatim: displayNames.joined(separator: " · "))
                            .font(MonoFont.caption)
                            .lineLimit(1)
                    }
                    .foregroundStyle(theme.textSecondary)
                }
                strip
            }
            Spacer(minLength: MonoSpacing.sm)
            trailing
        }
        .padding(.horizontal, metrics.rowPadding)
        .frame(height: 60)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var strip: some View {
        HStack(spacing: MonoSpacing.tight) {
            ForEach(assignments.prefix(Self.stripLimit)) { assignment in
                HStack(spacing: MonoSpacing.xs) {
                    MonoAppIcon(image: assignment.icon, size: 16)
                    MonoLayoutGlyph(assignment.shape, size: 16)
                }
                .padding(.leading, MonoSpacing.xs)
                .padding(.trailing, MonoSpacing.xs + 1)
                .frame(height: 22)
                .background(theme.fillSubtle, in: MonoRadius.shape(MonoRadius.sm))
            }
            if assignments.count > Self.stripLimit {
                Text(verbatim: "+\(assignments.count - Self.stripLimit)")
                    .monoText(.metricMicro, .secondary)
            }
        }
    }
}

public extension MonoProfileRow where Trailing == EmptyView {
    init(
        name: String,
        assignments: [MonoProfileAssignment],
        isSelected: Bool = false,
        action: (() -> Void)? = nil
    ) {
        self.init(name: name, assignments: assignments, isSelected: isSelected, action: action) { EmptyView() }
    }
}

/// A button that shows a current value and opens a choice: the layout or
/// the display of a profile assignment. The host presents the menu.
struct MonoValueButton<Leading: View>: View {
    let title: Text
    let accessibilityName: LocalizedStringKey
    let action: () -> Void
    @ViewBuilder let leading: Leading
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoMetrics) private var metrics

    var body: some View {
        Button(action: action) {
            HStack(spacing: MonoSpacing.tight) {
                leading
                title
                    .font(MonoFont.callout)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: MonoSpacing.xs)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: MonoIconSize.micro, weight: .semibold))
                    .foregroundStyle(theme.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, MonoSpacing.sm)
            .frame(height: metrics.controlHeight + 2)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.monoPressable(radius: MonoRadius.sm, role: .subtle))
        .accessibilityLabel(accessibilityName)
        .accessibilityValue(title)
    }
}

/// The measurements shared by the header and the rows of a profile editor.
public enum MonoProfileEditorLayout {
    public static let layoutColumnWidth: CGFloat = 176
    public static let displayColumnWidth: CGFloat = 156
    public static let removeColumnWidth: CGFloat = 26
    public static let rowHeight: CGFloat = 40
}

/// One assignment of a profile being edited: the application, the layout it
/// takes, the display it goes to, and a way to remove it. The two value
/// buttons call the host, which presents the choice (a menu, the layout
/// picker).
public struct MonoProfileAssignmentRow: View {
    let assignment: MonoProfileAssignment
    let onPickLayout: () -> Void
    let onPickDisplay: () -> Void
    let onRemove: () -> Void
    @Environment(\.monoTheme) private var theme

    public init(
        _ assignment: MonoProfileAssignment,
        onPickLayout: @escaping () -> Void,
        onPickDisplay: @escaping () -> Void,
        onRemove: @escaping () -> Void
    ) {
        self.assignment = assignment
        self.onPickLayout = onPickLayout
        self.onPickDisplay = onPickDisplay
        self.onRemove = onRemove
    }

    public var body: some View {
        HStack(spacing: MonoSpacing.sm) {
            HStack(spacing: MonoSpacing.sm) {
                MonoAppIcon(image: assignment.icon, size: 22)
                Text(verbatim: assignment.appName)
                    .font(MonoFont.body)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            MonoValueButton(title: assignment.layoutTitle, accessibilityName: "Layout", action: onPickLayout) {
                MonoLayoutGlyph(assignment.shape, size: 16)
            }
            .frame(width: MonoProfileEditorLayout.layoutColumnWidth)
            MonoValueButton(
                title: Text(verbatim: assignment.displayName), accessibilityName: "Display", action: onPickDisplay
            ) {
                MonoIcon("display", scale: .small).foregroundStyle(theme.textSecondary)
            }
            .frame(width: MonoProfileEditorLayout.displayColumnWidth)
            MonoIconButton(symbol: "minus.circle", label: "Remove from profile", action: onRemove)
                .frame(width: MonoProfileEditorLayout.removeColumnWidth)
        }
        .padding(.horizontal, MonoSpacing.md)
        .frame(height: MonoProfileEditorLayout.rowHeight)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: assignment.appName))
    }
}

/// The list of a profile being edited: column titles, one row per
/// assignment, and the row that adds an application. Empty, it says what a
/// profile is for and offers the same action.
public struct MonoProfileEditor: View {
    let assignments: [MonoProfileAssignment]
    let onPickLayout: (MonoProfileAssignment) -> Void
    let onPickDisplay: (MonoProfileAssignment) -> Void
    let onRemove: (MonoProfileAssignment) -> Void
    let onAdd: () -> Void
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoMetrics) private var metrics

    public init(
        assignments: [MonoProfileAssignment],
        onPickLayout: @escaping (MonoProfileAssignment) -> Void,
        onPickDisplay: @escaping (MonoProfileAssignment) -> Void,
        onRemove: @escaping (MonoProfileAssignment) -> Void,
        onAdd: @escaping () -> Void
    ) {
        self.assignments = assignments
        self.onPickLayout = onPickLayout
        self.onPickDisplay = onPickDisplay
        self.onRemove = onRemove
        self.onAdd = onAdd
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if assignments.isEmpty {
                MonoStateView(
                    .empty, title: "No application yet",
                    message: "Add the applications this profile places, each with a layout and a display.",
                    symbol: "rectangle.3.group", layout: .stacked,
                    actionTitle: "Add Application", action: onAdd
                )
                .padding(MonoSpacing.xl)
            } else {
                header
                MonoSeparator()
                ForEach(assignments) { assignment in
                    MonoProfileAssignmentRow(
                        assignment,
                        onPickLayout: { onPickLayout(assignment) },
                        onPickDisplay: { onPickDisplay(assignment) },
                        onRemove: { onRemove(assignment) }
                    )
                    MonoSeparator(inset: MonoSpacing.md)
                }
                Button(action: onAdd) {
                    HStack(spacing: MonoSpacing.sm) {
                        MonoIcon("plus", scale: .regular).frame(width: 22)
                        Text("Add Application").font(MonoFont.body)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, MonoSpacing.md)
                    .frame(height: MonoProfileEditorLayout.rowHeight)
                }
                .buttonStyle(.monoPressable(radius: MonoRadius.sm, role: .plain, pressScale: MonoPressScale.surface))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .monoSurfaceLevel(.raised, radius: metrics.tileRadius)
    }

    private var header: some View {
        HStack(spacing: MonoSpacing.sm) {
            Text("Application").frame(maxWidth: .infinity, alignment: .leading)
            Text("Layout").frame(width: MonoProfileEditorLayout.layoutColumnWidth, alignment: .leading)
            Text("Display").frame(width: MonoProfileEditorLayout.displayColumnWidth, alignment: .leading)
            Color.clear.frame(width: MonoProfileEditorLayout.removeColumnWidth, height: 1)
        }
        .monoText(.overline, .secondary)
        .padding(.horizontal, MonoSpacing.md)
        .frame(height: 30)
        .accessibilityHidden(true)
    }
}

// MARK: - Placement report

/// What happened to one application when a profile was applied.
public enum MonoPlacementOutcome: String, Sendable, CaseIterable {
    /// The window is where the profile wants it.
    case placed
    /// The window moved, but the application refused part of the size or
    /// the position.
    case constrained
    /// The application is running and has no window to place.
    case windowNotFound
    /// The application is not running. MONO does not launch it.
    case notRunning
    /// There is a window, and it is not one that can be placed as it is:
    /// full screen, minimised, or meant for a display that is not connected.
    case incompatible
    /// The placement was tried and failed.
    case failed

    public var title: LocalizedStringKey {
        switch self {
        case .placed: "Placed"
        case .constrained: "Limited by the app"
        case .windowNotFound: "No window"
        case .notRunning: "Not running"
        case .incompatible: "Cannot be placed"
        case .failed: "Failed"
        }
    }

    public var tone: MonoTone {
        switch self {
        case .placed: .positive
        case .constrained: .caution
        case .windowNotFound, .notRunning, .incompatible: .neutral
        case .failed: .critical
        }
    }

    /// The glyph that says the same as the word, whatever the colour.
    public var symbol: String {
        switch self {
        case .placed: "checkmark"
        case .constrained: "exclamationmark"
        case .windowNotFound: "questionmark"
        case .notRunning: "minus"
        case .incompatible: "nosign"
        case .failed: "xmark"
        }
    }

    /// The window ended up placed, fully or within the app's limits.
    public var didPlace: Bool { self == .placed || self == .constrained }
}

/// One line of a placement report.
public struct MonoPlacementReportEntry: Identifiable {
    public let id: String
    public let appName: String
    public let icon: NSImage?
    public let outcome: MonoPlacementOutcome
    public let detail: Text?

    /// - Parameter detail: what the outcome means here, in a few words
    ///   ("Its window cannot be narrower than 800 points").
    public init(id: String, appName: String, icon: NSImage?, outcome: MonoPlacementOutcome, detail: Text? = nil) {
        self.id = id
        self.appName = appName
        self.icon = icon
        self.outcome = outcome
        self.detail = detail
    }
}

/// The counts of a placement report. A partial result is never a success.
public struct MonoPlacementSummary: Equatable, Sendable {
    public let total: Int
    /// Placed exactly as asked.
    public let placed: Int
    public let constrained: Int
    public let windowNotFound: Int
    public let notRunning: Int
    public let incompatible: Int
    public let failed: Int

    public init(outcomes: [MonoPlacementOutcome]) {
        total = outcomes.count
        placed = outcomes.count { $0 == .placed }
        constrained = outcomes.count { $0 == .constrained }
        windowNotFound = outcomes.count { $0 == .windowNotFound }
        notRunning = outcomes.count { $0 == .notRunning }
        incompatible = outcomes.count { $0 == .incompatible }
        failed = outcomes.count { $0 == .failed }
    }

    /// Windows that are now where the profile wants them, or as close as
    /// their application allows.
    public var moved: Int { placed + constrained }
    public var isComplete: Bool { total > 0 && placed == total }

    /// Positive only when everything was placed as asked. Critical when
    /// nothing moved and something failed; caution for every other case
    /// (an application that is not running is not a failure of MONO).
    public var tone: MonoTone {
        if isComplete { return .positive }
        return moved == 0 && failed > 0 ? .critical : .caution
    }

    /// The transient confirmation of the same result.
    public var confirmation: MonoConfirmation {
        MonoConfirmation(
            String(localized: "Profile applied: \(moved) of \(total)"),
            outcome: isComplete ? .done : .partial
        )
    }
}

/// What applying a profile did, application by application. Every line has
/// a word and a glyph; the heading counts what was placed out of the whole,
/// and the lines that did not go as asked are said, never folded away.
public struct MonoPlacementReport: View {
    let profileName: String?
    let entries: [MonoPlacementReportEntry]
    let isGrouped: Bool
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoMetrics) private var metrics

    /// - Parameter isGrouped: draws the report as a raised group, for a
    ///   pane. Pass false inside a floating panel, which is already a
    ///   surface: MONO does not put a card in a card.
    public init(profileName: String? = nil, entries: [MonoPlacementReportEntry], isGrouped: Bool = true) {
        self.profileName = profileName
        self.entries = entries
        self.isGrouped = isGrouped
    }

    public var body: some View {
        let summary = MonoPlacementSummary(outcomes: entries.map(\.outcome))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: MonoSpacing.snug) {
                MonoIcon(summary.tone.symbol, scale: .large)
                    .foregroundStyle(theme.color(summary.tone))
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(summary.moved) of \(summary.total) windows placed")
                        .font(MonoFont.headline)
                        .monospacedDigit()
                        .foregroundStyle(theme.textPrimary)
                        .contentTransition(.identity)
                    if let breakdown = Self.breakdown(summary, profileName: profileName) {
                        Text(verbatim: breakdown)
                            .font(MonoFont.caption)
                            .foregroundStyle(theme.textSecondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, MonoSpacing.md)
            .padding(.vertical, MonoSpacing.snug)
            MonoSeparator()
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                if index > 0 { MonoSeparator(inset: MonoSpacing.md + 22 + MonoSpacing.sm) }
                row(entry)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .monoSurfaceLevel(isGrouped ? .raised : .base, radius: metrics.tileRadius)
    }

    /// The second line of the heading: the profile, then every outcome that
    /// is not "placed", counted. `nil` when there is nothing to add.
    nonisolated static func breakdown(_ summary: MonoPlacementSummary, profileName: String?) -> String? {
        var parts: [String] = []
        if let profileName, !profileName.isEmpty { parts.append(profileName) }
        if summary.constrained > 0 { parts.append(String(localized: "\(summary.constrained) limited by the app")) }
        if summary.windowNotFound > 0 { parts.append(String(localized: "\(summary.windowNotFound) without a window")) }
        if summary.notRunning > 0 { parts.append(String(localized: "\(summary.notRunning) not running")) }
        if summary.incompatible > 0 { parts.append(String(localized: "\(summary.incompatible) that cannot be placed")) }
        if summary.failed > 0 { parts.append(String(localized: "\(summary.failed) failed")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func row(_ entry: MonoPlacementReportEntry) -> some View {
        HStack(spacing: MonoSpacing.sm) {
            MonoAppIcon(image: entry.icon, size: 22)
                .opacity(entry.outcome.didPlace ? 1 : 0.55)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: entry.appName)
                    .font(MonoFont.body)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                if let detail = entry.detail {
                    detail
                        .font(MonoFont.caption)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: MonoSpacing.sm)
            MonoStatusPill(entry.outcome.title, tone: entry.outcome.tone, symbol: entry.outcome.symbol)
                .fixedSize()
        }
        .padding(.horizontal, MonoSpacing.md)
        .padding(.vertical, MonoSpacing.tight)
        .frame(minHeight: entry.detail == nil ? 36 : 46)
        .accessibilityElement(children: .combine)
    }
}

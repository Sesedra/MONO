// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// Keeps a panel whole on its display, whatever the display. Pure geometry,
/// AppKit coordinates: y grows upwards, a display may have a negative origin.
public enum MonoPanelPlacement {
    /// `frame` moved as little as it takes for its surface (the window less
    /// the margin its shadow needs) to be inside `visible`. A surface larger
    /// than the display keeps its top and leading edges there.
    public static func kept(_ frame: CGRect, shadowMargin: CGFloat, in visible: CGRect) -> CGRect {
        let area = visible.insetBy(dx: -shadowMargin, dy: -shadowMargin)
        var frame = frame
        frame.origin.x = max(min(frame.minX, area.maxX - frame.width), area.minX).rounded()
        frame.origin.y = min(max(frame.minY, area.minY), area.maxY - frame.height).rounded()
        return frame
    }

    /// The display that holds most of `surface`, `nil` when none holds any:
    /// the display it was on is gone. The surface, not the window: a shadow
    /// that reaches over the edge is not on the next display.
    public static func display(of surface: CGRect, among displays: [CGRect]) -> Int? {
        func shared(_ display: CGRect) -> CGFloat {
            let common = display.intersection(surface)
            return common.isNull ? 0 : common.width * common.height
        }
        guard let best = displays.indices.max(by: { shared(displays[$0]) < shared(displays[$1]) }), shared(displays[best]) > 0
        else { return nil }
        return best
    }
}

/// The height a panel may take on the display it is on.
@MainActor
@Observable
public final class MonoPanelRoom {
    /// Every panel fits in this much with all it can show at once.
    static let ample: CGFloat = 760
    static let edge: CGFloat = 8

    public private(set) var height = CGFloat.infinity
    public init() {}

    public func update(for visible: CGRect) {
        let height = max(visible.height - Self.edge * 2, 200)
        if height != self.height { self.height = height }
    }
}

private struct MonoPanelRoomKey: EnvironmentKey {
    // Read by views, on the main actor, as the class requires.
    static var defaultValue: MonoPanelRoom? { nil }
}

public extension EnvironmentValues {
    /// Set by the controller of a panel. `nil`: no limit (previews, renders).
    var monoPanelRoom: MonoPanelRoom? {
        get { self[MonoPanelRoomKey.self] }
        set { self[MonoPanelRoomKey.self] = newValue }
    }
}

/// On a small display, or a large one set to "Larger Text", a tall panel
/// scrolls instead of leaving its last rows under the edge. Elsewhere the
/// content is left exactly as it is.
private struct MonoScrollsOnShortDisplay: ViewModifier {
    @Environment(\.monoPanelRoom) private var room
    @ViewState private var natural: CGFloat?
    /// The content has no bound of its own: any display may be too short.
    let isUnbounded: Bool

    func body(content: Content) -> some View {
        if let height = room?.height, isUnbounded ? height.isFinite : height < MonoPanelRoom.ample {
            ScrollView(.vertical) {
                content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { natural = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: natural.map { min($0, height) })
        } else {
            content
        }
    }
}

public extension View {
    /// Put it inside the panel's surface, on what has the size of the surface.
    func monoScrollsOnShortDisplay(isUnbounded: Bool = false) -> some View {
        modifier(MonoScrollsOnShortDisplay(isUnbounded: isUnbounded))
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoCore
import MonoDesignSystem
import SwiftUI

// The Island at rest (decision D55): the housing, and one quiet mark for what
// is under way. Never a time, never a percentage, and nothing that moves.

/// What a widget puts on the resting Island: a glyph in its colour.
public struct IslandIdleMark: Equatable, Sendable {
    public let symbolName: String
    public let hue: MonoHue
    /// Localisation key, for VoiceOver.
    public let label: String

    public init(symbolName: String, hue: MonoHue, label: String) {
        self.symbolName = symbolName
        self.hue = hue
        self.label = label
    }
}

/// How the resting Island shows its mark.
public enum IslandIdleForm: Equatable, Sendable {
    /// A thin line of colour under the housing, or at the very top of a
    /// display without one. No menu title is ever drawn there.
    case edge
    /// A glyph beside the housing, or in a small tab. Only where the menus
    /// and the status items are known to leave the room.
    case beside
}

/// Where the menus of the application in front are. Positions only: never a
/// title, and never by asking for a permission.
@MainActor
public protocol IslandMenuLocating: AnyObject {
    /// Frames of the menu titles in AppKit coordinates. `nil`: not known.
    var frames: [CGRect]? { get }
    /// Reads again; `onChange` is called if the answer differs.
    func refresh()
    func start(onChange: @escaping @MainActor () -> Void)
    func stop()
}

/// Nothing is known about the menus: the Island never goes beside the housing.
public final class UnknownMenus: IslandMenuLocating {
    public nonisolated init() {}
    public var frames: [CGRect]? { nil }
    public func refresh() {}
    public func start(onChange: @escaping @MainActor () -> Void) {}
    public func stop() {}
}

struct IslandIdleView: View {
    let mark: IslandIdleMark?
    let form: IslandIdleForm
    let placement: IslandPlacement
    /// The resting size. Under the pointer the surface is a little larger;
    /// the content stays where it is.
    let size: CGSize
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoReduceMotion) private var reduceMotion

    private var isNotch: Bool { placement.mode == .notch }

    var body: some View {
        let _ = MonoProbe.hit("body.IslandIdleView")
        ZStack(alignment: .top) {
            if form == .edge {
                Capsule()
                    .fill(mark?.hue.accent ?? theme.textSecondary)
                    .frame(width: mark == nil ? 24 : 36, height: IslandLayout.idleLineHeight)
                    .padding(.top, size.height - IslandLayout.idleLineHeight - 1)
                    .transition(.opacity)
            } else if let mark {
                // The colour through the symbol's shape: a symbol drawn in
                // several layers keeps its own white here otherwise.
                mark.hue.accent
                    .mask { MonoIcon(mark.symbolName, scale: .small) }
                    .frame(width: glyphWidth, height: size.height)
                    .frame(maxWidth: .infinity, alignment: isNotch ? .trailing : .center)
                    .padding(.trailing, isNotch ? IslandLayout.compactSidePadding : 0)
                    // Out of the housing, after the shape has made the room.
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(x: isNotch ? -MonoSpacing.sm : 0)))
                    .id(mark.symbolName)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .fixedSize()
        .monoAnimation(.transition, value: mark)
        .monoAnimation(.transition, value: form)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(mark.map { Text(LocalizedStringKey($0.label)) } ?? Text("Nothing under way"))
    }

    private var glyphWidth: CGFloat {
        isNotch ? IslandLayout.sideFrames(for: size, placement: placement).trailing.width : IslandLayout.floatingTabWidth
    }
}

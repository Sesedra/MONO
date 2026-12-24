// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoCore
import MonoCreative
import MonoDesignSystem
import MonoIsland
import Observation
import SwiftUI

public extension IslandWidgetID {
    static let creative = IslandWidgetID(rawValue: "creative")
}

/// Creative on the Island: the last colour picked, as a colour. An adapter
/// between two modules that do not know each other. Register it only while
/// Creative runs, like the Clipboard widget.
///
/// It shows a colour the user picked. It never shows a capture or a text.
@MainActor
@Observable
public final class CreativeIslandWidget: IslandWidget {
    public let id = IslandWidgetID.creative
    public let title = "Creative"
    public let symbolName = "paintpalette"
    public let priority = 10

    @ObservationIgnored private let creative: CreativeHandle
    /// An off-screen render has no running module behind its handle.
    @ObservationIgnored private let isPreview: Bool

    public init(creative: CreativeHandle) {
        self.creative = creative
        isPreview = false
    }

    #if DEBUG
    public init(preview creative: CreativeHandle) {
        self.creative = creative
        isPreview = true
    }
    #endif

    public var availability: IslandWidgetAvailability {
        isPreview || creative.isRunning ? .available : .unavailable(message: "Creative is off")
    }

    public var actions: [IslandWidgetAction] {
        [CreativeCommand.pickColor, .captureArea, .recogniseText].map { command in
            IslandWidgetAction(
                id: CreativeModule.ActionID.command(command), title: command.title, symbolName: command.symbolName
            ) { [creative] in Task { await creative.run(command) } }
        }
    }

    public var hue: MonoHue? { .creative }
    public var tileFill: Color? { creative.library.latest.map { Color(creative: $0) } }

    public func expandedHeight(for density: IslandDensity) -> CGFloat {
        availability.isAvailable ? IslandExpressiveTile.height(for: density) : (density == .compact ? 44 : 64)
    }

    public func makeCompactView(context: IslandWidgetContext) -> AnyView {
        AnyView(CreativeCompactView(color: creative.library.latest))
    }

    public func makeExpandedView(context: IslandWidgetContext) -> AnyView {
        AnyView(CreativeTileView(color: creative.library.latest))
    }

    public func makeDetailView(context: IslandWidgetContext) -> AnyView? {
        AnyView(CreativeDetailView(colors: Array(creative.library.history.prefix(8))) { [creative] in creative.copy($0) })
    }

    public func start() {}
    public func stop() {}
}

private struct CreativeCompactView: View {
    let color: CreativeColor?

    var body: some View {
        Group {
            if let color {
                MonoColorSwatch(color: Color(creative: color), hex: color.hexDigits, size: 14, showsValue: false)
            } else {
                MonoIcon("paintpalette", scale: .small).foregroundStyle(MonoHue.creative.accent)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Creative"))
        .accessibilityValue(Text(verbatim: color?.hexDigits ?? ""))
    }
}

/// The tile is the last colour picked, written in the ink that reads on it.
private struct CreativeTileView: View {
    let color: CreativeColor?

    var body: some View {
        let ink = color.map { Color(ink: $0) }
        VStack(alignment: .leading, spacing: 0) {
            MonoIcon("eyedropper", scale: .medium).foregroundStyle(ink ?? MonoHue.creative.accent)
            Spacer(minLength: 0)
            if let color {
                Text(verbatim: color.hexDigits).monoHero(.medium)
                Text(verbatim: color.glanceHSL).font(MonoFont.metric(size: 11)).contentTransition(.identity).lineLimit(1)
            } else {
                Text("Creative").monoText(.title2).lineLimit(1)
                Text("Pick, capture, read").monoTextStyle(.caption).foregroundStyle(MonoHue.creative.label).lineLimit(1)
            }
        }
        .foregroundStyle(ink ?? MonoPalette.snow)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct CreativeDetailView: View {
    let colors: [CreativeColor]
    let copy: (CreativeColor) -> Void

    var body: some View {
        Group {
            if colors.isEmpty {
                Text("Pick a colour, capture an area or read a text with the buttons above.")
                    .monoText(.callout, .secondary)
            } else {
                HStack(spacing: MonoSpacing.sm) {
                    ForEach(colors, id: \.self) { color in
                        Button { copy(color) } label: {
                            VStack(spacing: MonoSpacing.xs) {
                                MonoRadius.shape(MonoRadius.md).fill(Color(creative: color))
                                    .overlay(MonoRadius.shape(MonoRadius.md).strokeBorder(MonoColor.islandSeparator, lineWidth: 1))
                                    .frame(maxWidth: 48, maxHeight: 40)
                                Text(verbatim: color.hexDigits).font(MonoFont.footnote.monospacedDigit())
                                    .foregroundStyle(MonoColor.islandTextSecondary).lineLimit(1).minimumScaleFactor(0.7)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(MonoPressableButtonStyle())
                        .accessibilityLabel(Text(verbatim: color.hexDigits))
                        .accessibilityHint(Text("Copies this colour"))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

private extension Color {
    init(creative color: CreativeColor) {
        let c = color.components
        self.init(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: c.alpha)
    }

    init(ink color: CreativeColor) { self = color.ink == .black ? MonoPalette.void : MonoPalette.snow }
}

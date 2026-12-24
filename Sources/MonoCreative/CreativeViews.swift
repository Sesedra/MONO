// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoCore
import MonoDesignSystem
import SwiftUI

// The Creative panel, in the expressive style (D36): black in every
// appearance, one hue, and the colour itself as a surface. Figma: "Creative".

enum CreativeMetrics {
    static let width: CGFloat = 480
    static let textWidth: CGFloat = 680
    static let panelRadius: CGFloat = 32
    static let inset: CGFloat = 12
    static let tileRadius: CGFloat = 22
    static let gap: CGFloat = 12
    static let headerHeight: CGFloat = 48
}

public struct CreativePanelView: View {
    let content: CreativePanelContent

    public init(content: CreativePanelContent) { self.content = content }

    public var body: some View {
        let shape = MonoRadius.shape(CreativeMetrics.panelRadius)
        Group {
            switch content {
            case .launcher(let model): CreativeLauncherView(model: model)
            case .studio(let model): CreativeStudioView(model: model)
            case .preview(let model): CreativePreviewView(model: model)
            case .text(let model): CreativeTextView(model: model)
            case .permission(let model): CreativePermissionView(model: model)
            case .failure(let model): CreativeFailureView(model: model)
            }
        }
        .monoScrollsOnShortDisplay()
        .background(MonoColor.islandBackground, in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(MonoColor.islandSeparator, lineWidth: 1).allowsHitTesting(false))
        .monoShadow(.floating)
        .monoSurfaceContext(.island)
        .environment(\.colorScheme, .dark)
        .foregroundStyle(MonoColor.islandTextPrimary)
    }
}

extension CreativeColor {
    var swiftUI: Color { Color(components) }
}

extension Color {
    init(_ rgba: MonoRGBA) {
        self.init(.sRGB, red: rgba.red, green: rgba.green, blue: rgba.blue, opacity: rgba.alpha)
    }
}

// MARK: - Shared parts

/// The first row: where one is, the way back, and what applies to the whole.
struct CreativeHeader<Trailing: View>: View {
    let title: LocalizedStringKey
    var symbol: String?
    var hue: MonoHue = .creative
    var onBack: (() -> Void)?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: MonoSpacing.snug) {
            if let onBack {
                CreativeRoundButton(symbol: "chevron.left", label: "Back", action: onBack)
            } else if let symbol {
                MonoIcon(symbol, scale: .medium).foregroundStyle(hue.accent)
            }
            Text(title).monoText(.title).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: MonoSpacing.sm)
            trailing
        }
        .padding(.horizontal, MonoSpacing.sm)
        .frame(height: CreativeMetrics.headerHeight)
    }
}

struct CreativeRoundButton: View {
    let symbol: String
    let label: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        MonoIconButton(symbol: symbol, label: label, variant: .filled, action: action)
    }
}

struct CreativeGear: View {
    let action: (@MainActor () -> Void)?

    var body: some View {
        if let action { CreativeRoundButton(symbol: "gearshape", label: "Creative settings") { action() } }
    }
}

/// The squares that show through a translucent colour.
struct CreativeChecker: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(CreativeColor.checkerLight)))
            let side: CGFloat = 8
            var dark = Path()
            for row in 0..<Int((size.height / side).rounded(.up)) {
                for column in stride(from: row % 2, to: Int((size.width / side).rounded(.up)), by: 2) {
                    dark.addRect(CGRect(x: CGFloat(column) * side, y: CGFloat(row) * side, width: side, height: side))
                }
            }
            context.fill(dark, with: .color(Color(CreativeColor.checkerDark)))
        }
        .accessibilityHidden(true)
    }
}

/// A colour as a surface: the tile is the colour.
struct CreativeColorFill: View {
    let color: CreativeColor

    var body: some View {
        ZStack {
            if !color.isOpaque { CreativeChecker() }
            color.swiftUI
        }
    }
}

/// Under the finger: brighter, and a shape without text gives a little.
struct CreativePressStyle: ButtonStyle {
    var scales = false
    @Environment(\.monoReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? 0.06 : 0)
            .scaleEffect(configuration.isPressed && scales && !reduceMotion ? 0.92 : 1)
            .animation(MonoMotion.feedback.animation(reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}

/// One colour of the history: a click shows it, a double click copies it.
/// It swells under the pointer, and its neighbours a little with it.
struct CreativeSwatch: View {
    let color: CreativeColor
    var isCurrent = false
    var isCopied = false
    var swell: CGFloat = 1
    let show: () -> Void
    let copy: () -> Void

    var body: some View {
        let shape = MonoRadius.shape(MonoRadius.lg)
        Button(action: show) {
            CreativeColorFill(color: color)
                .clipShape(shape)
                // Black and near-black stay visible on the panel.
                .overlay(shape.strokeBorder(MonoColor.islandSeparator, lineWidth: 1))
                .overlay(shape.strokeBorder(MonoPalette.snow, lineWidth: isCurrent ? 2 : 0))
                .overlay {
                    if isCopied {
                        Image(systemName: "checkmark").font(.system(size: MonoIconSize.medium, weight: .bold))
                            .foregroundStyle(Color(color.ink)).transition(.monoScaleFade())
                    }
                }
                .monoAnimation(.activity, value: isCopied)
                .frame(height: 44)
        }
        .buttonStyle(CreativePressStyle(scales: true))
        .scaleEffect(swell)
        .monoAnimation(.activity, value: swell)
        .zIndex(swell)
        .contentShape(.focusEffect, shape)
        .simultaneousGesture(TapGesture(count: 2).onEnded(copy))
        .help(Text(verbatim: color.hexDigits))
        .accessibilityLabel(Text(verbatim: color.hexDigits))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .accessibilityAction(named: Text("Copy"), copy)
        .contextMenu { Button("Copy", action: copy) }
    }
}

struct CreativeSwatchGrid: View {
    static let columns = 9
    static let spacing: CGFloat = 7

    let colors: [CreativeColor]
    var current: CreativeColor?
    var copied: CreativeColor?
    let show: (CreativeColor) -> Void
    let copy: (CreativeColor) -> Void
    @Environment(\.monoReduceMotion) private var reduceMotion
    @ViewState private var hovered: Int?

    var body: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: Self.spacing), count: Self.columns),
            spacing: Self.spacing
        ) {
            ForEach(Array(colors.enumerated()), id: \.element) { index, color in
                CreativeSwatch(color: color, isCurrent: color == current, isCopied: color == copied, swell: swell(of: index)) {
                    show(color)
                } copy: { copy(color) }
                    .onHover { inside in
                        if inside { hovered = index } else if hovered == index { hovered = nil }
                    }
                    .monoStaggerOnAppear(index: index)
                    .transition(.monoScaleFade())
            }
        }
        // A colour that arrives pushes the others along.
        .monoAnimation(.layout, value: colors)
    }

    private func swell(of index: Int) -> CGFloat {
        guard let hovered, !reduceMotion else { return 1 }
        if hovered == index { return 1.14 }
        return abs(hovered - index) == 1 && hovered / Self.columns == index / Self.columns ? 1.05 : 1
    }
}

struct CreativeSectionTitle<Trailing: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack {
            Text(title).font(MonoFont.headline).accessibilityAddTraits(.isHeader)
            Spacer()
            trailing
        }
        .padding(.horizontal, MonoSpacing.sm)
        .frame(height: 24)
    }
}

struct CreativeLinkButton: View {
    let title: LocalizedStringKey
    var symbol: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: MonoSpacing.xs) {
                if let symbol { Image(systemName: symbol).font(.system(size: MonoIconSize.micro, weight: .bold)) }
                Text(title)
            }
            .font(MonoFont.captionEmphasised)
            .foregroundStyle(MonoHue.creative.label)
            .contentShape(Rectangle())
        }
        .buttonStyle(CreativePressStyle())
    }
}

/// The colour is not shown before the user asks for it: MONO looks into the
/// clipboard history when Import is pressed, not to draw this row.
struct CreativeClipboardRow: View {
    let onImport: () -> Void

    var body: some View {
        HStack(spacing: MonoSpacing.md) {
            MonoIcon("doc.on.clipboard", scale: .regular).foregroundStyle(MonoColor.islandTextSecondary).frame(width: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text("Last colour you copied").font(MonoFont.bodyEmphasised)
                Text("From the clipboard history, when you press Import").monoText(.caption, .secondary)
            }
            Spacer(minLength: MonoSpacing.sm)
            Button("Import", action: onImport).buttonStyle(.mono(.secondary))
        }
        .padding(.horizontal, MonoSpacing.md)
        .frame(height: 50)
        .background(MonoHue.neutral.canvas, in: MonoRadius.shape(MonoRadius.lg + 2))
    }
}

struct CreativeNotice: View {
    let text: LocalizedStringKey
    var isError = false

    var body: some View {
        HStack(spacing: MonoSpacing.tight) {
            Image(systemName: isError ? "exclamationmark.circle" : "info.circle")
                .font(.system(size: MonoIconSize.small, weight: .semibold))
                .foregroundStyle(isError ? MonoHue.alert.accent : MonoHue.creative.label)
                .accessibilityHidden(true)
            Text(text).monoText(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, MonoSpacing.sm)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Launcher

struct CreativeLauncherView: View {
    let model: CreativeLauncherModel
    @ViewState private var hovered: CreativeCommand?

    var body: some View {
        VStack(spacing: CreativeMetrics.gap) {
            CreativeHeader(title: "Creative", symbol: "paintpalette") { CreativeGear(action: model.onSettings) }
            HStack(spacing: CreativeMetrics.gap) {
                colourTile.monoStaggerOnAppear(index: 0)
                VStack(spacing: CreativeMetrics.gap) {
                    actTile(.captureArea, hue: .neutral, title: "Capture", subtitle: "Area, window or display", key: "C")
                        .monoStaggerOnAppear(index: 1)
                    actTile(.recogniseText, hue: .network, title: "Text", subtitle: "From an area or an image", key: "T")
                        .monoStaggerOnAppear(index: 2)
                }
            }
            .frame(height: 204)
            if !model.recent.isEmpty {
                CreativeSectionTitle(title: "Recent colours") {
                    CreativeLinkButton(title: "Show all") { model.onShowColor?(nil) }
                }
                .padding(.bottom, -MonoSpacing.xs)
                CreativeSwatchGrid(colors: Array(model.recent.prefix(CreativeSwatchGrid.columns))) { color in
                    model.onShowColor?(color)
                } copy: { model.onShowColor?($0) }
            }
            if model.offersClipboard {
                CreativeClipboardRow { Task { await model.importFromClipboard() } }
                if let notice = model.notice { CreativeNotice(text: LocalizedStringKey(notice)) }
            }
        }
        .padding([.horizontal, .bottom], CreativeMetrics.inset)
        .padding(.top, MonoSpacing.tight)
        .frame(width: CreativeMetrics.width)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Creative")
    }

    private func ring(_ command: CreativeCommand) -> some View {
        MonoRadius.shape(CreativeMetrics.tileRadius)
            .strokeBorder(MonoPalette.snow, lineWidth: 2)
            .opacity(model.selection == command ? 1 : 0)
            .monoAnimation(.selection, value: model.selection)
            .allowsHitTesting(false)
    }

    /// The last colour fills the tile; before the first one, Creative's hue.
    private var colourTile: some View {
        let last = model.recent.first
        let ink = last.map { Color($0.ink) } ?? MonoPalette.snow
        return Button { model.run(.pickColor) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    MonoIcon("eyedropper", scale: .medium)
                        .modifier(CreativeHoverBounce(isHovered: hovered == .pickColor))
                    Spacer()
                    keyCap("P", ink: ink)
                }
                .foregroundStyle(last == nil ? MonoHue.creative.accent : ink)
                Spacer()
                if let last {
                    Text("Colour").font(MonoFont.bodyEmphasised)
                    Text(verbatim: last.hexDigits).monoHero(.large)
                    Text("Last picked").font(MonoFont.caption)
                } else {
                    Text("Colour").font(MonoFont.title)
                    Text("Pick one anywhere on screen").font(MonoFont.caption).foregroundStyle(MonoHue.creative.label)
                }
            }
            .foregroundStyle(ink)
            .padding(MonoSpacing.lg)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                if let last { CreativeColorFill(color: last) } else { MonoHue.creative.canvas }
            }
            .clipShape(MonoRadius.shape(CreativeMetrics.tileRadius))
            .overlay(ring(.pickColor))
            .contentShape(MonoRadius.shape(CreativeMetrics.tileRadius))
        }
        .buttonStyle(CreativePressStyle())
        .onHover { hovered = $0 ? .pickColor : nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pick a Colour")
        .accessibilityValue(Text(verbatim: last?.hexDigits ?? ""))
        .accessibilityHint(Text("Key P"))
        .accessibilityAddTraits(.isButton)
    }

    private func actTile(
        _ command: CreativeCommand, hue: MonoHue, title: LocalizedStringKey, subtitle: LocalizedStringKey, key: String
    ) -> some View {
        MonoExpressiveTile(hue, radius: CreativeMetrics.tileRadius, action: { model.run(command) }) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    MonoIcon(command.symbolName, scale: .medium).foregroundStyle(hue.accent)
                        .modifier(CreativeHoverBounce(isHovered: hovered == command))
                    Spacer()
                    keyCap(key, ink: MonoPalette.snow)
                }
                Spacer()
                Text(title).font(MonoFont.title)
                Text(subtitle).font(MonoFont.caption).foregroundStyle(hue.label).lineLimit(1)
            }
        }
        .overlay(ring(command))
        .onHover { hovered = $0 ? command : nil }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func keyCap(_ key: String, ink: Color) -> some View {
        Text(verbatim: key)
            .font(MonoFont.captionEmphasised)
            .foregroundStyle(ink)
            .frame(width: 20, height: 18)
            .overlay(MonoRadius.shape(MonoRadius.xs).strokeBorder(ink.opacity(0.7), lineWidth: 1))
            .accessibilityHidden(true)
    }
}

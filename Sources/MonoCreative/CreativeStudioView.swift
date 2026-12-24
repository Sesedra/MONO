// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoCore
import MonoDesignSystem
import SwiftUI
import UniformTypeIdentifiers

/// The colour, its forms, the colours picked before and the palettes.
struct CreativeStudioView: View {
    @Bindable var model: CreativeStudioModel
    @FocusState private var focus: CreativeColorFormat?
    @ViewState private var pointer = CreativePointer()

    var body: some View {
        VStack(spacing: CreativeMetrics.gap) {
            CreativeHeader(title: model.isEditing ? "Edit Colour" : "Colour", onBack: { model.handle(.back) }) {
                if model.isEditing {
                    Button("Cancel") { model.cancelEditing() }.buttonStyle(.mono(.secondary))
                    Button("Save") { model.saveEditing() }
                        .buttonStyle(.mono(.primary))
                        .disabled(model.issue != nil)
                } else {
                    CreativeGear(action: model.onSettings)
                }
            }
            hero
            HStack(spacing: CreativeMetrics.gap) {
                ForEach(CreativeColorFormat.allCases, id: \.self) { CreativeValueField(model: model, format: $0, focus: $focus) }
            }
            if let issue = model.issue {
                CreativeNotice(text: "\(Text(LocalizedStringKey(issue.message))). The colour has not changed.", isError: true)
            } else if let notice = model.notice {
                CreativeNotice(text: LocalizedStringKey(notice))
            }
            if model.isEditing {
                VStack(spacing: MonoSpacing.snug) {
                    ForEach(CreativeStudioModel.Slider.allCases, id: \.self) { CreativeColorSlider(model: model, slider: $0) }
                }
                .padding(.horizontal, MonoSpacing.sm)
                .padding(.vertical, MonoSpacing.xs)
            } else {
                ScrollView {
                    VStack(spacing: CreativeMetrics.gap) {
                        if !model.library.history.isEmpty { history }
                        palettes
                    }
                }
                .scrollIndicators(.automatic)
                .frame(height: min(listsHeight, Self.maximumLists))
                if model.library.lastRemoval != nil {
                    CreativeUndoBar(model: model).modifier(CreativeArrival())
                }
                if model.offersClipboard {
                    CreativeClipboardRow { Task { await model.importFromClipboard() } }
                }
            }
        }
        .padding([.horizontal, .bottom], CreativeMetrics.inset)
        .padding(.top, MonoSpacing.tight)
        .frame(width: CreativeMetrics.width)
        .creativeTracksPointer(pointer)
        .monoExpires($model.copied, after: MonoTiming.confirmation)
        .onChange(of: model.isEditing) { _, isEditing in if !isEditing { focus = nil } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Colour studio")
    }

    static let maximumLists: CGFloat = 330

    /// Known without laying the lists out: the window is sized once.
    private var listsHeight: CGFloat {
        let count = model.library.history.count
        let rows = CGFloat((count + CreativeSwatchGrid.columns - 1) / CreativeSwatchGrid.columns)
        let historyHeight = count == 0 ? 0 : 24 + rows * (44 + CreativeSwatchGrid.spacing) + CreativeMetrics.gap
        let palettes = CGFloat(model.library.palettes.count) * (CreativePaletteStrip.height + CreativeMetrics.gap)
        return historyHeight + 24 + max(palettes, 40)
    }

    private var hero: some View {
        let ink = Color(model.color.ink)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                    if model.color.isOpaque {
                        contrast("%@:1 on black", .black)
                        contrast("%@:1 on white", .white)
                    }
                    if model.wasClipped {
                        Text("Outside sRGB: this is the nearest colour").fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(MonoFont.caption)
                Spacer()
                if !model.isEditing {
                    Button { model.beginEditing() } label: {
                        MonoIcon("slider.horizontal.3", scale: .medium).frame(width: 28, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(CreativePressStyle())
                    .help("Edit Colour")
                    .accessibilityLabel("Edit Colour")
                }
                Button { model.onPick?() } label: {
                    MonoIcon("eyedropper", scale: .medium).frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(CreativePressStyle())
                .help("Pick a Colour")
                .accessibilityLabel("Pick a Colour")
            }
            Spacer(minLength: 0)
            HStack(alignment: .bottom) {
                Text(verbatim: model.color.hexDigits)
                    .monoHero(.extraLarge)
                    .accessibilityLabel(Text(verbatim: model.color.hexDigits))
                Spacer()
                MonoTransientConfirmation($model.confirmation).padding(.bottom, MonoSpacing.sm)
            }
        }
        .foregroundStyle(ink)
        .padding(MonoSpacing.lg)
        .frame(height: 196)
        .background(CreativeFlood(
            color: model.color, generation: model.arrival, arrivingOver: model.arrivingOver, pointer: pointer
        ))
        .clipShape(MonoRadius.shape(CreativeMetrics.tileRadius))
        .overlay(MonoRadius.shape(CreativeMetrics.tileRadius).strokeBorder(MonoColor.islandSeparator, lineWidth: 1))
    }

    private func contrast(_ key: String, _ other: MonoRGBA) -> some View {
        // Cut, not rounded: 4.49 must not read as 4.5.
        let ratio = (MonoContrast.ratio(model.color.components, other) * 10).rounded(.down) / 10
        let text = ratio.formatted(.number.precision(.fractionLength(1)))
        return Text(verbatim: String(format: Bundle.main.localizedString(forKey: key, value: nil, table: nil), text))
    }

    // MARK: Lists

    private var copiedSwatch: CreativeColor? {
        if case .swatch(let color) = model.copied { color } else { nil }
    }

    private var history: some View {
        VStack(spacing: MonoSpacing.sm) {
            CreativeSectionTitle(title: "History") {
                HStack(spacing: MonoSpacing.md) {
                    Text("\(model.library.history.count) of \(model.settings.historyLimit)").monoText(.caption, .secondary)
                    CreativeLinkButton(title: "Clear") { model.library.clearHistory() }
                }
            }
            CreativeSwatchGrid(colors: model.library.history, current: model.color, copied: copiedSwatch) { model.show($0) } copy: { model.copy($0) }
        }
    }

    private var palettes: some View {
        VStack(spacing: MonoSpacing.sm) {
            CreativeSectionTitle(title: "Palettes") {
                CreativeLinkButton(title: "New Palette", symbol: "plus") { model.newPalette() }
            }
            if model.library.palettes.isEmpty {
                Text("A palette keeps colours together, under a name.")
                    .monoText(.callout, .secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, MonoSpacing.sm)
            }
            ForEach(model.library.palettes) {
                CreativePaletteStrip(model: model, palette: $0).transition(.monoReveal(from: .bottom))
            }
        }
        .monoAnimation(.layout, value: model.library.palettes.map(\.id))
    }
}

// MARK: - Fields

/// One written form: read, copied with its button, or typed over.
struct CreativeValueField: View {
    let model: CreativeStudioModel
    let format: CreativeColorFormat
    let focus: FocusState<CreativeColorFormat?>.Binding
    @Environment(\.monoReduceMotion) private var reduceMotion

    var body: some View {
        let issue = model.issues[format]
        let isFocused = focus.wrappedValue == format
        let isCopied = model.copied == .format(format)
        let shape = MonoRadius.shape(MonoRadius.lg + 2)
        VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
            HStack {
                Text(verbatim: format.name)
                    .font(MonoFont.footnote.weight(.semibold))
                    .foregroundStyle(issue == nil ? MonoHue.creative.label : MonoHue.alert.label)
                Spacer()
                if issue != nil {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(MonoHue.alert.accent).frame(height: 18)
                        .accessibilityHidden(true)
                } else {
                    Button { model.copy(format) } label: {
                        // The value answers where it was copied.
                        MonoIcon(isCopied ? "checkmark" : "doc.on.doc", scale: .small)
                            .foregroundStyle(isCopied ? MonoPalette.snow : MonoHue.creative.label)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 18, height: 18).contentShape(Rectangle())
                    }
                    .buttonStyle(CreativePressStyle())
                    .help("Copy")
                    .accessibilityLabel(Text("\(Text("Copy")) \(Text(verbatim: format.name))"))
                }
            }
            TextField(
                "", text: Binding { model.fields[format] ?? "" } set: { model.type($0, in: format) }
            )
            .textFieldStyle(.plain)
            .font(MonoFont.bodyEmphasised.monospacedDigit())
            .focused(focus, equals: format)
            .onSubmit { model.saveEditing() }
            .accessibilityLabel(Text(verbatim: format.name))
            .accessibilityHint(issue.map { Text(LocalizedStringKey($0.message)) } ?? Text(verbatim: ""))
        }
        .padding(.horizontal, MonoSpacing.md)
        .padding(.vertical, MonoSpacing.snug)
        .background(MonoHue.creative.accent.opacity(isCopied ? 0.55 : 0.22), in: shape)
        .monoAnimation(.selection, value: isCopied)
        .modifier(CreativeShake(animatableData: issue == nil || reduceMotion ? 0 : CGFloat(model.refusals)))
        .animation(issue == nil ? nil : .linear(duration: 0.32), value: model.refusals)
        .overlay(shape.strokeBorder(
            issue != nil ? MonoHue.alert.accent : MonoHue.creative.accent, lineWidth: issue != nil || isFocused ? 2 : 0
        ))
    }
}

/// A track that shows what each position would give.
struct CreativeColorSlider: View {
    let model: CreativeStudioModel
    let slider: CreativeStudioModel.Slider
    @FocusState private var isFocused: Bool
    @GestureState private var isHeld = false

    private let knob: CGFloat = 20

    var body: some View {
        let value = model.value(of: slider)
        let fraction = value / slider.range.upperBound
        HStack(spacing: MonoSpacing.md) {
            Text(verbatim: String(slider.rawValue.prefix(1)).uppercased())
                .font(MonoFont.bodyEmphasised).foregroundStyle(MonoHue.creative.label).frame(width: 14)
            GeometryReader { proxy in
                let travel = proxy.size.width - knob
                ZStack(alignment: .leading) {
                    Capsule().fill(LinearGradient(colors: stops, startPoint: .leading, endPoint: .trailing)).frame(height: 14)
                    Circle().fill(.white)
                        .overlay(Circle().strokeBorder(MonoPalette.void, lineWidth: 2))
                        .frame(width: knob, height: knob)
                        .scaleEffect(isHeld ? 1.25 : 1)
                        .monoAnimation(.activity, value: isHeld)
                        .offset(x: travel * fraction)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).updating($isHeld) { _, held, _ in held = true }.onChanged { drag in
                    guard travel > 0 else { return }
                    model.slide(slider, to: (drag.location.x - knob / 2) / travel * slider.range.upperBound)
                })
            }
            .frame(height: 24)
            .padding(.horizontal, MonoSpacing.xs)
            .monoFocusRing(isFocused, radius: MonoRadius.md)
            Text(verbatim: "\(Int(value.rounded()))" + (slider == .hue ? "°" : ""))
                .font(MonoFont.metric(size: 13)).contentTransition(.identity).frame(width: 40, alignment: .trailing)
        }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            let step: Double = press.modifiers.contains(.shift) ? 10 : 1
            model.slide(slider, to: value.rounded() + (press.key == .leftArrow ? -step : step))
            return .handled
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(LocalizedStringKey(slider.title)))
        .accessibilityValue(Text(verbatim: "\(Int(value.rounded()))"))
        .accessibilityAdjustableAction { direction in
            model.slide(slider, to: value.rounded() + (direction == .increment ? 5 : -5))
        }
    }

    private var stops: [Color] {
        let hsl = model.hsl
        func color(_ h: Double, _ s: Double, _ l: Double) -> Color {
            CreativeColor(.init(hue: h, saturation: s, lightness: l)).swiftUI
        }
        return switch slider {
        case .hue: stride(from: 0.0, through: 360, by: 30).map { color($0, 100, 50) }
        case .saturation: [color(hsl.hue, 0, hsl.lightness), color(hsl.hue, 100, hsl.lightness)]
        case .lightness: [.black, color(hsl.hue, hsl.saturation, 50), .white]
        }
    }
}

// MARK: - Palettes

/// A palette: its name, what can be done with it, and its colours edge to
/// edge. A drag reorders them; the menu does it from the keyboard.
struct CreativePaletteStrip: View {
    static let height: CGFloat = 92

    let model: CreativeStudioModel
    let palette: CreativePalette
    @ViewState private var name = ""
    @ViewState private var dragged: CreativeColor?
    @ViewState private var hovered: CreativeColor?
    @Environment(\.monoReduceMotion) private var reduceMotion
    @FocusState private var isNaming: Bool

    var body: some View {
        VStack(spacing: MonoSpacing.sm) {
            HStack(spacing: MonoSpacing.xxs) {
                if model.renaming == palette.id {
                    TextField("Name of the palette", text: $name)
                        .textFieldStyle(.plain)
                        .font(MonoFont.bodyEmphasised)
                        .focused($isNaming)
                        .onSubmit { model.rename(palette.id, to: name) }
                        .onAppear {
                            name = palette.name
                            isNaming = true
                        }
                } else {
                    Text(verbatim: palette.name).font(MonoFont.bodyEmphasised).lineLimit(1)
                    Text("\(palette.colors.count) colours").monoText(.caption, .secondary).padding(.leading, MonoSpacing.xs)
                }
                Spacer(minLength: MonoSpacing.sm)
                MonoIconButton(symbol: "plus", label: "Add this colour", size: .small) { model.addToPalette(palette.id) }
                MonoIconButton(symbol: "pencil", label: "Rename", size: .small) { model.renaming = palette.id }
                MonoIconButton(
                    symbol: model.copied == .palette(palette.id) ? "checkmark" : "doc.on.doc", label: "Copy the palette", size: .small
                ) { model.copyPalette(palette.id) }
                    .disabled(palette.colors.isEmpty)
                MonoIconButton(symbol: "trash", label: "Delete the palette", size: .small) {
                    model.library.deletePalette(palette.id)
                }
            }
            .frame(height: 24)
            strip
        }
        .padding(.horizontal, MonoSpacing.snug)
        .padding(.vertical, MonoSpacing.sm)
        .frame(height: Self.height)
        .background(MonoHue.creative.accent.opacity(0.1), in: MonoRadius.shape(MonoRadius.lg + 2))
        .contextMenu {
            Button("Move Up") { move(-1) }.disabled(index == 0)
            Button("Move Down") { move(1) }.disabled(index == model.library.palettes.count - 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: palette.name))
        .accessibilityAction(named: Text("Move Up")) { move(-1) }
        .accessibilityAction(named: Text("Move Down")) { move(1) }
    }

    /// The swatch may leave without the pointer leaving it.
    private func remove(_ color: CreativeColor) {
        if hovered == color { hovered = nil }
        model.library.remove(color, from: palette.id)
    }

    private var index: Int { model.library.palettes.firstIndex { $0.id == palette.id } ?? 0 }
    private func move(_ offset: Int) { model.library.movePalette(palette.id, to: index + offset) }

    @ViewBuilder
    private var strip: some View {
        let shape = MonoRadius.shape(MonoRadius.md)
        if palette.colors.isEmpty {
            Text("Empty. Add the colour above with +").monoText(.caption, .secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(shape.strokeBorder(MonoColor.islandSeparator, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
        } else {
            GeometryReader { proxy in
                // The colour under the pointer takes more room.
                let share: CGFloat = hovered != nil && palette.colors.count > 1 && !reduceMotion ? 0.6 : 0
                let unit = proxy.size.width / (CGFloat(palette.colors.count) + share)
                HStack(spacing: 0) {
                    ForEach(Array(palette.colors.enumerated()), id: \.element) { position, color in
                        swatch(color, at: position).frame(width: unit * (hovered == color ? 1 + share : 1))
                    }
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(MonoColor.islandSeparator, lineWidth: 1).allowsHitTesting(false))
            .monoAnimation(.layout, value: palette.colors)
            .monoAnimation(.selection, value: hovered)
        }
    }

    private func swatch(_ color: CreativeColor, at position: Int) -> some View {
        let library = model.library
        return Button { model.show(color) } label: {
            CreativeColorFill(color: color).overlay(alignment: .bottom) {
                if color == model.color {
                    Capsule().fill(Color(color.ink)).frame(width: 12, height: 3).padding(.bottom, MonoSpacing.xs)
                }
            }
            .overlay {
                if model.copied == .swatch(color) {
                    Image(systemName: "checkmark").font(.system(size: MonoIconSize.small, weight: .bold))
                        .foregroundStyle(Color(color.ink)).transition(.monoScaleFade())
                }
            }
            .monoAnimation(.activity, value: model.copied)
        }
        .buttonStyle(CreativePressStyle())
        .simultaneousGesture(TapGesture(count: 2).onEnded { model.copy(color) })
        .onHover { inside in
            if inside { hovered = color } else if hovered == color { hovered = nil }
        }
        .onDrag {
            dragged = color
            return NSItemProvider(object: ("#" + color.hexDigits) as NSString)
        }
        .onDrop(of: [.text], delegate: CreativeReorder(dragged: $dragged) { moving in
            // The others make room while the swatch is over them.
            if moving != color { library.move(moving, to: position, in: palette.id) }
        })
        .help(Text(verbatim: color.hexDigits))
        .contextMenu {
            Button("Copy") { model.copy(color) }
            Button("Edit…") { model.editSwatch(color, in: palette.id) }
            Button("Move Left") { library.move(color, to: position - 1, in: palette.id) }.disabled(position == 0)
            Button("Move Right") { library.move(color, to: position + 1, in: palette.id) }
                .disabled(position == palette.colors.count - 1)
            Divider()
            Button("Remove") { remove(color) }
        }
        .accessibilityLabel(Text(verbatim: color.hexDigits))
        .accessibilityAddTraits(color == model.color ? .isSelected : [])
        .accessibilityAction(named: Text("Copy")) { model.copy(color) }
        .accessibilityAction(named: Text("Edit…")) { model.editSwatch(color, in: palette.id) }
        .accessibilityAction(named: Text("Move Left")) { library.move(color, to: position - 1, in: palette.id) }
        .accessibilityAction(named: Text("Move Right")) { library.move(color, to: position + 1, in: palette.id) }
        .accessibilityAction(named: Text("Remove")) { remove(color) }
    }
}

/// Reorders as the drag passes. Only a swatch dragged from the same strip
/// moves: anything else (a text of another application) is refused.
private struct CreativeReorder: DropDelegate {
    @Binding var dragged: CreativeColor?
    let enter: @MainActor (CreativeColor) -> Void

    func validateDrop(info: DropInfo) -> Bool { dragged != nil }
    func dropEntered(info: DropInfo) { if let dragged { enter(dragged) } }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        dragged = nil
        return true
    }
}

/// Comes up a few points and fades in, when it is added to the panel.
struct CreativeArrival: ViewModifier {
    @Environment(\.monoReduceMotion) private var reduceMotion
    @ViewState private var isShown = false

    func body(content: Content) -> some View {
        content
            .offset(y: isShown || reduceMotion ? 0 : 10)
            .opacity(isShown ? 1 : 0)
            .onAppear { withAnimation(MonoMotion.activity.animation(reduceMotion: reduceMotion)) { isShown = true } }
    }
}

/// What was just deleted, and the way back.
struct CreativeUndoBar: View {
    let model: CreativeStudioModel

    var body: some View {
        HStack(spacing: MonoSpacing.snug) {
            MonoIcon("trash", scale: .small).foregroundStyle(MonoHue.creative.accent)
            Text(message).font(MonoFont.bodyEmphasised).lineLimit(1)
            Spacer(minLength: MonoSpacing.sm)
            Button { model.undo() } label: {
                HStack(spacing: MonoSpacing.xs) {
                    Image(systemName: "arrow.uturn.backward").font(.system(size: MonoIconSize.micro, weight: .bold))
                    Text("Undo")
                }
                .font(MonoFont.callout.weight(.semibold))
                .foregroundStyle(MonoPalette.void)
                .padding(.horizontal, MonoSpacing.md)
                .frame(height: 26)
                .background(MonoHue.creative.accent, in: Capsule())
            }
            .buttonStyle(CreativePressStyle())
            .accessibilityHint(Text("Command Z"))
        }
        .padding(.leading, MonoSpacing.md)
        .padding(.trailing, MonoSpacing.sm)
        .frame(height: 42)
        .background(MonoHue.creative.accent.opacity(0.3), in: MonoRadius.shape(MonoRadius.lg + 2))
    }

    private var message: LocalizedStringKey {
        switch model.library.lastRemoval {
        case .palette(let name): "“\(name)” deleted"
        case .color(let color): "\(color.hexDigits) removed"
        case .history, nil: "History cleared"
        }
    }
}

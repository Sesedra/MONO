// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoDesignSystem
import SwiftUI

/// The Shelf's panel: what it holds, the items, and what can be done to the
/// chosen ones. Black in every appearance, like the Island it answers to.
struct ShelfPanelView: View {
    @Bindable var model: ShelfPanelModel
    @Environment(\.monoReduceMotion) private var reduceMotion

    var body: some View {
        let shape = MonoRadius.shape(ShelfMetrics.radius)
        VStack(spacing: ShelfMetrics.gap) {
            header
            top
            if !model.items.isEmpty { ShelfItemsView(model: model) }
            bottom
            if model.service.pendingDeliveries > 0 { delivering }
            if let notice = model.notice { ShelfNoticeRow(text: notice) }
            if model.offersUndo, let undo = model.service.undo {
                ShelfUndoRow(count: undo.entries.count) { model.undo() }
            }
        }
        .padding(ShelfMetrics.inset)
        .frame(width: ShelfMetrics.width)
        .background { shape.fill(MonoColor.islandBackground) }
        .overlay { shape.strokeBorder(MonoColor.islandSeparator, lineWidth: 1).allowsHitTesting(false) }
        .clipShape(shape)
        .monoShadow(.floating)
        .monoSurfaceContext(.island)
        .monoExpires($model.notice, after: MonoTiming.notice)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Shelf"))
    }

    private var header: some View {
        HStack(spacing: MonoSpacing.sm) {
            HStack(spacing: MonoSpacing.sm) {
                Image(systemName: "tray")
                    .font(.system(size: MonoIconSize.medium, weight: .semibold))
                    .foregroundStyle(MonoHue.shelf.accent)
                    // The tray takes the weight of what lands in it.
                    .symbolEffect(.bounce.down, value: reduceMotion ? 0 : model.items.count)
                    .accessibilityHidden(true)
                Text("Shelf").monoText(.title2).accessibilityAddTraits(.isHeader)
                Spacer(minLength: MonoSpacing.sm)
            }
            // The panel is moved by its title, like a window.
            .overlay { ShelfWindowHandle().accessibilityHidden(true) }
            MonoIconButton(symbol: "plus", label: "Add Files to the Shelf…", variant: .filled) { model.addFiles() }
                .disabled(model.isFull)
            MonoIconButton(symbol: "trash", label: "Clear the Shelf", variant: .filled) { model.askToClear() }
                .disabled(model.items.isEmpty)
            MonoIconButton(symbol: "gearshape", label: "Shelf Settings", variant: .filled) {
                model.service.environment.openSettings?()
            }
            MonoIconButton(symbol: "xmark", label: "Close", variant: .filled) { model.onClose?() }
        }
        .padding(.leading, MonoSpacing.xs)
        .frame(height: 30)
    }

    // MARK: Above the items

    @ViewBuilder private var top: some View {
        if model.items.isEmpty {
            ShelfDropZone(model.drop)
                .frame(height: model.offersUndo ? ShelfMetrics.zoneHeight : ShelfMetrics.emptyHeight)
            if model.drop.isIdle, !model.offersUndo {
                Button("Choose Files…") { model.addFiles() }.buttonStyle(.mono(.secondary))
            }
        } else if model.drop.isIdle {
            ShelfSummary(model: model)
        } else {
            ShelfDropZone(model.drop).frame(height: ShelfMetrics.zoneHeight)
        }
    }

    // MARK: Under the items: one thing at a time

    @ViewBuilder private var bottom: some View {
        if model.isConfirmingClear {
            ShelfMessageCard(
                title: ShelfCopy.clearQuestion(model.items.count),
                message: String(localized: "They leave the Shelf. The files stay where they are, untouched.")
            ) {
                Button("Remove All") { model.confirmClear() }.buttonStyle(.mono(.primary))
                Button("Cancel") { model.cancelClear() }.buttonStyle(.mono(.secondary))
            }
        } else if let problem = model.problem, let text = ShelfCopy.explanation(problem.status, name: problem.item.name) {
            ShelfMessageCard(title: text.title, message: text.message) {
                if problem.status != .volumeUnavailable, !problem.item.isOwned {
                    Button("Locate…") { model.locate(problem.item.id) }.buttonStyle(.mono(.primary))
                }
                Button("Remove from Shelf") { model.remove([problem.item.id]) }.buttonStyle(.mono(.secondary))
            }
        } else if !model.selection.ids.isEmpty {
            ShelfActionBar(model: model)
        } else if !model.items.isEmpty, model.items.count <= ShelfPanelModel.Layout.columns, model.drop.isIdle, !model.isFull {
            ShelfDropZone(.idle, invitation: .more).frame(height: ShelfMetrics.moreHeight)
        }
    }

    private var delivering: some View {
        // Another application is writing: how long is not known, so no bar.
        HStack(spacing: MonoSpacing.sm) {
            MonoIcon("arrow.down.circle", scale: .small).foregroundStyle(MonoHue.shelf.accent)
            Text("Receiving files…").monoText(.caption, .secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, MonoSpacing.sm)
        .frame(height: 24)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Summary

/// How many there are, and the pile: dragging it takes them all.
private struct ShelfSummary: View {
    let model: ShelfPanelModel

    var body: some View {
        let count = model.items.count
        MonoExpressiveTile(.shelf, radius: ShelfMetrics.blockRadius, padding: MonoSpacing.lg) {
            HStack(alignment: .center, spacing: MonoSpacing.md) {
                VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                    Text(verbatim: count.formatted()).monoHero(.large)
                    Group {
                        if model.isFull { Text("Shelf full") }
                        else if count == 1 { Text("Item on the Shelf") }
                        else { Text("Items on the Shelf") }
                    }
                    .monoTextStyle(.overline)
                    .foregroundStyle(MonoHue.shelf.label)
                    Group {
                        if model.isFull { Text("Remove an item to add another") }
                        else if count == 1 { Text("Drag it out") }
                        else { Text("Drag the pile to take them all") }
                    }
                    .monoTextStyle(.caption)
                    .foregroundStyle(MonoHue.shelf.accent)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                ShelfPile(entries: model.items.prefix(3).map {
                    ShelfPile.Entry(
                        id: $0.id, kind: $0.kind, image: model.thumbnails.cached($0), arrival: model.service.arrivals[$0.id]
                    )
                })
                    .overlay {
                        ShelfPointerArea(
                            dragEntries: { model.dragEntries(Set(model.items.map(\.id)), frame: $0) },
                            onDragBegin: { _ in model.dragBegan(Set(model.items.map(\.id))) },
                            onDragEnd: { model.dragEnded($0, isAccepted: $1) }
                        )
                    }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: ShelfMetrics.summaryHeight)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Items

private struct ShelfItemsView: View {
    let model: ShelfPanelModel
    @Environment(\.monoPanelRoom) private var room
    @Environment(\.monoReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                Group {
                    switch model.layout {
                    case .grid:
                        LazyVGrid(
                            columns: Array(
                                repeating: GridItem(.flexible(), spacing: ShelfMetrics.gap),
                                count: ShelfPanelModel.Layout.columns
                            ),
                            spacing: ShelfMetrics.gap
                        ) {
                            ForEach(model.items) {
                                ShelfTile(model: model, item: $0).transition(.shelfCard(reduceMotion: reduceMotion))
                            }
                        }
                        // Cards make room, and close the gap, by sliding.
                        .animation(MonoMotion.layout.animation(reduceMotion: reduceMotion), value: model.items.map(\.id))
                    case .list:
                        LazyVStack(spacing: 0) {
                            ForEach(model.items) { ShelfRow(model: model, item: $0) }
                        }
                    }
                }
            }
            .scrollIndicators(isScrollable ? .automatic : .never)
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: height)
            .task(id: model.items.map(\.id)) {
                // Cards scrolled to later are not news.
                try? await Task.sleep(for: .milliseconds(600))
                if !Task.isCancelled { model.service.forgetArrivals() }
            }
            .onChange(of: model.selection.cursor) { _, cursor in
                if let cursor { proxy.scrollTo(cursor) }
            }
        }
    }

    private var lines: Int {
        model.layout == .grid
            ? (model.items.count + ShelfPanelModel.Layout.columns - 1) / ShelfPanelModel.Layout.columns
            : model.items.count
    }

    private var isScrollable: Bool { model.layout == .list || lines > ShelfMetrics.visibleRows || height < natural }

    /// On a small display the items scroll sooner: what is above and under
    /// them stays in view.
    private var height: CGFloat {
        min(natural, max((room?.height ?? .infinity) - ShelfMetrics.aroundItems, ShelfMetrics.cellHeight))
    }

    private var natural: CGFloat {
        switch model.layout {
        case .grid:
            let shown = CGFloat(min(lines, ShelfMetrics.visibleRows))
            return shown * ShelfMetrics.cellHeight + (shown - 1) * ShelfMetrics.gap
        // A row cut in half says that there are more.
        case .list: return ShelfMetrics.rowHeight * 8.5
        }
    }
}

/// What a tile and a row have in common: the image, asked for while the item
/// is on screen, the pointer, and what VoiceOver says and offers.
private struct ShelfItemBehaviour: ViewModifier {
    let model: ShelfPanelModel
    let item: ShelfItem
    let isVertical: Bool
    @Binding var image: NSImage?
    @Environment(\.displayScale) private var scale

    func body(content: Content) -> some View {
        let resolution = model.service.resolution(of: item.id)
        content
            .opacity(model.draggedIDs.contains(item.id) ? 0.35 : 1)
            .contentShape(Rectangle())
            .overlay { pointer }
            .task(id: ShelfThumbnailCache.key(item) + "\(resolution.status)") {
                if let cached = model.thumbnails.cached(item), resolution.status.isUsable {
                    image = cached
                    return
                }
                guard resolution.status.isUsable, let url = resolution.url, item.kind != .folder else {
                    image = nil
                    return
                }
                image = await model.thumbnails.image(for: item, url: url, scale: scale)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: ShelfCopy.spoken(item, status: resolution.status)))
            .accessibilityAddTraits(model.isSelected(item.id) ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { model.click(item.id, modifiers: [], isDown: false) }
            .accessibilityAction(named: Text("Open")) { model.open([item.id]) }
            .accessibilityAction(named: Text("Quick Look")) { model.quickLook([item.id]) }
            .accessibilityAction(named: Text("Show in Finder")) { model.reveal([item.id]) }
            .accessibilityAction(named: Text("Copy")) { model.copy([item.id]) }
            .accessibilityAction(named: Text("Move Earlier")) { model.shift([item.id], .left) }
            .accessibilityAction(named: Text("Move Later")) { model.shift([item.id], .right) }
            .accessibilityAction(named: Text("Remove from Shelf")) { model.remove([item.id]) }
    }

    private var pointer: some View {
        var area = ShelfPointerArea(
            dragEntries: { model.dragEntries(model.targets(of: item.id), frame: $0) }
        )
        area.isVertical = isVertical
        area.onClick = { model.click(item.id, modifiers: $0, isDown: $1) }
        area.onHold = { model.heldID = $0 ? item.id : nil }
        area.onDoubleClick = { model.open([item.id]) }
        area.menu = { model.contextMenu(for: item.id) }
        area.onDragBegin = { _ in model.dragBegan(model.targets(of: item.id)) }
        area.onDragEnd = { model.dragEnded($0, isAccepted: $1) }
        area.onRowsOver = { model.insertionChanged(item.id, $0) }
        area.onRowsDrop = { model.dropRows($0, on: item.id, $1) }
        return area
    }
}

private struct ShelfTile: View {
    let model: ShelfPanelModel
    let item: ShelfItem
    @ViewState private var image: NSImage?
    @ViewState private var isHovered = false
    @Environment(\.monoTheme) private var theme
    @Environment(\.monoReduceMotion) private var reduceMotion

    var body: some View {
        let status = model.service.resolution(of: item.id).status
        let isSelected = model.isSelected(item.id)
        VStack(alignment: .leading, spacing: 1) {
            picture(status)
                .frame(height: ShelfMetrics.tileHeight)
                .overlay {
                    if isSelected {
                        // Inside the tile (the scroll view clips), with a dark
                        // line under it: a folder is of the same green.
                        MonoRadius.shape(MonoRadius.lg).strokeBorder(MonoPalette.void, lineWidth: 5)
                        MonoRadius.shape(MonoRadius.lg).strokeBorder(MonoHue.shelf.accent, lineWidth: 2.5)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    // A shape too, not only a colour.
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: MonoIconSize.large, weight: .semibold))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(MonoPalette.void, MonoHue.shelf.accent)
                            .background(MonoPalette.void, in: Circle().inset(by: -2))
                            .padding(MonoSpacing.snug)
                            .transition(reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity))
                    }
                }
                .animation(MonoMotion.transition.animation(reduceMotion: reduceMotion), value: isSelected)
                .modifier(ShelfCardPosture(isHovered: isHovered, isHeld: model.heldID == item.id))
                .modifier(ShelfLanding(model.service.arrivals[item.id]))
                .padding(.bottom, MonoSpacing.xs)
            Text(verbatim: item.name)
                .font(MonoFont.captionEmphasised)
                .foregroundStyle(theme.textPrimary)
                .truncationMode(.middle)
            if let problem = ShelfCopy.problem(status) {
                Label { Text(verbatim: problem) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                    .labelStyle(ShelfProblemLabelStyle())
            } else {
                Text(verbatim: ShelfCopy.detail(item)).monoText(.footnote, .secondary)
            }
        }
        .lineLimit(1)
        .padding(.top, MonoSpacing.xxs)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: ShelfMetrics.cellHeight, alignment: .top)
        .modifier(ShelfItemBehaviour(model: model, item: item, isVertical: false, image: $image))
        .overlay { ShelfHoverArea { isHovered = $0 }.allowsHitTesting(false) }
        .overlay(alignment: edge == .after ? .trailing : .leading) {
            if let edge {
                Capsule().fill(MonoHue.shelf.accent).frame(width: 3, height: ShelfMetrics.tileHeight)
                    .offset(x: edge == .after ? ShelfMetrics.gap / 2 + 1 : -ShelfMetrics.gap / 2 - 1, y: -16)
                    .allowsHitTesting(false)
            }
        }
    }

    private var edge: ShelfPointerArea.Edge? { model.insertion?.id == item.id ? model.insertion?.edge : nil }

    @ViewBuilder private func picture(_ status: ShelfItemStatus) -> some View {
        if status.isProblem {
            ZStack {
                MonoRadius.shape(MonoRadius.lg).fill(MonoPalette.void)
                MonoRadius.shape(MonoRadius.lg)
                    .strokeBorder(theme.caution, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                Image(systemName: status == .volumeUnavailable ? "externaldrive.badge.xmark" : "questionmark.folder")
                    .font(.system(size: MonoIconSize.xlarge, weight: .medium))
                    .foregroundStyle(theme.caution)
            }
        } else {
            ShelfCard(kind: item.kind, image: image)
        }
    }
}

private struct ShelfProblemLabelStyle: LabelStyle {
    @Environment(\.monoTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: MonoSpacing.xxs) {
            configuration.icon.font(.system(size: MonoIconSize.micro - 1))
            configuration.title.font(MonoFont.footnote)
        }
        .foregroundStyle(theme.cautionText)
    }
}

/// An item of a long Shelf: a plain row, no hue.
private struct ShelfRow: View {
    let model: ShelfPanelModel
    let item: ShelfItem
    @ViewState private var image: NSImage?
    @Environment(\.monoTheme) private var theme

    var body: some View {
        let status = model.service.resolution(of: item.id).status
        HStack(spacing: MonoSpacing.snug) {
            Group {
                if let image, !status.isProblem {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
                        .frame(width: 28, height: 28).clipShape(MonoRadius.shape(MonoRadius.sm))
                } else {
                    MonoRowIcon(status.isProblem ? "questionmark.folder" : item.kind.symbolName)
                }
            }
            .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: item.name).monoText(.body).truncationMode(.middle)
                if let problem = ShelfCopy.problem(status) {
                    Label { Text(verbatim: problem) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                        .labelStyle(ShelfProblemLabelStyle())
                } else {
                    Text(verbatim: ShelfCopy.detail(item)).monoText(.caption, .secondary)
                }
            }
            .lineLimit(1)
            Spacer(minLength: MonoSpacing.sm)
            if model.isSelected(item.id) {
                Image(systemName: "checkmark").font(.system(size: MonoIconSize.small, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
            }
        }
        .padding(.horizontal, MonoSpacing.sm)
        .frame(height: ShelfMetrics.rowHeight)
        .background(model.isSelected(item.id) ? theme.fillSelected : .clear, in: MonoRadius.shape(MonoRadius.md))
        .modifier(ShelfItemBehaviour(model: model, item: item, isVertical: true, image: $image))
        .overlay(alignment: model.insertion?.edge == .after ? .bottom : .top) {
            if model.insertion?.id == item.id {
                Capsule().fill(theme.textPrimary).frame(height: 2).allowsHitTesting(false)
            }
        }
    }
}

// MARK: - Under the items

private struct ShelfActionBar: View {
    let model: ShelfPanelModel
    @ViewState private var presses: [String: Int] = [:]
    @Environment(\.monoReduceMotion) private var reduceMotion

    var body: some View {
        let ids = model.selection.ids
        HStack(alignment: .top, spacing: 0) {
            action("eye", "Quick Look") { model.quickLook(ids) }
            action("folder", "Finder") { model.reveal(ids) }
            action("doc.on.doc", "Copy") { model.copy(ids) }
            if model.canRecogniseText(ids) {
                action("text.viewfinder", "Read Text") { model.recogniseText(ids) }
            }
            action("minus.circle", "Remove") { model.remove(ids) }
        }
        .padding(.vertical, MonoSpacing.snug)
        .frame(maxWidth: .infinity)
        .background(MonoHue.shelf.canvas, in: MonoRadius.shape(ShelfMetrics.blockRadius))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: ShelfCopy.selected(ids.count)))
    }

    private func action(_ symbol: String, _ title: LocalizedStringKey, _ perform: @escaping () -> Void) -> some View {
        Button {
            presses[symbol, default: 0] += 1
            perform()
        } label: {
            VStack(spacing: MonoSpacing.xs) {
                Image(systemName: symbol)
                    .symbolEffect(.bounce, value: reduceMotion ? 0 : presses[symbol, default: 0])
                    .font(.system(size: MonoIconSize.regular, weight: .medium))
                    .foregroundStyle(MonoHue.shelf.accent)
                    .frame(width: 34, height: 34)
                    .background(MonoHue.shelf.track, in: Circle())
                    .accessibilityHidden(true)
                Text(title).monoText(.footnote).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(ShelfPressStyle())
    }
}

private struct ShelfPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Pressable(configuration: configuration) }

    private struct Pressable: View {
        let configuration: ButtonStyle.Configuration
        @ViewState private var isHovered = false

        var body: some View {
            configuration.label
                .brightness(configuration.isPressed ? 0.16 : (isHovered ? 0.08 : 0))
                .onHover { isHovered = $0 }
        }
    }
}

/// A question, or what is wrong with an item, with its ways out.
private struct ShelfMessageCard<Actions: View>: View {
    let title: String
    let message: String
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: MonoSpacing.xs) {
            Text(verbatim: title).monoText(.headline).lineLimit(2).truncationMode(.middle)
            Text(verbatim: message).monoText(.caption, .secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: MonoSpacing.sm) { actions }.padding(.top, MonoSpacing.tight)
        }
        .padding(MonoSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MonoHue.neutral.canvas, in: MonoRadius.shape(ShelfMetrics.blockRadius))
        .accessibilityElement(children: .contain)
    }
}

private struct ShelfNoticeRow: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.sm) {
            Image(systemName: "nosign").font(.system(size: MonoIconSize.small, weight: .semibold)).accessibilityHidden(true)
            Text(verbatim: text).monoText(.caption).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, MonoSpacing.md)
        .padding(.vertical, MonoSpacing.sm)
        .background(MonoHue.neutral.canvas, in: MonoRadius.shape(MonoRadius.lg))
        .accessibilityElement(children: .combine)
    }
}

private struct ShelfUndoRow: View {
    let count: Int
    let undo: () -> Void

    var body: some View {
        HStack(spacing: MonoSpacing.sm) {
            Image(systemName: "checkmark").font(.system(size: MonoIconSize.small, weight: .semibold))
                .foregroundStyle(MonoHue.shelf.accent).accessibilityHidden(true)
            Text(verbatim: ShelfCopy.removed(count)).monoText(.callout).lineLimit(1)
            Spacer(minLength: MonoSpacing.sm)
            Button(action: undo) {
                Label("Undo", systemImage: "arrow.uturn.backward")
                    .font(MonoFont.captionEmphasised)
                    .foregroundStyle(MonoPalette.void)
                    .padding(.horizontal, MonoSpacing.md)
                    .frame(height: 26)
                    .background(MonoHue.shelf.accent, in: Capsule())
            }
            .buttonStyle(ShelfPressStyle())
        }
        .padding(.leading, MonoSpacing.lg)
        .padding(.trailing, MonoSpacing.tight)
        .frame(height: 38)
        .background(MonoHue.shelf.canvas, in: Capsule())
        .accessibilityElement(children: .contain)
    }
}

// MARK: - AppKit pieces

/// Moves the panel by its title.
private struct ShelfWindowHandle: NSViewRepresentable {
    final class Handle: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}
}

/// A menu item that runs a closure.
private final class ShelfMenuItem: NSMenuItem {
    private let perform: @MainActor () -> Void

    init(_ title: String, symbol: String, key: String = "", modifiers: NSEvent.ModifierFlags = [], perform: @escaping @MainActor () -> Void) {
        self.perform = perform
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        keyEquivalentModifierMask = modifiers
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @MainActor @objc private func run() { perform() }
}

extension ShelfPanelModel {
    func contextMenu(for id: ShelfItem.ID) -> NSMenu {
        if !isSelected(id) { click(id, modifiers: [], isDown: false) }
        let ids = targets(of: id)
        let menu = NSMenu()
        menu.addItem(ShelfMenuItem(String(localized: "Open"), symbol: "arrow.up.forward.app", key: "\r") { self.open(ids) })
        menu.addItem(ShelfMenuItem(String(localized: "Quick Look"), symbol: "eye", key: " ") { self.quickLook(ids) })
        menu.addItem(ShelfMenuItem(String(localized: "Show in Finder"), symbol: "folder", key: "r", modifiers: .command) { self.reveal(ids) })
        menu.addItem(ShelfMenuItem(String(localized: "Copy"), symbol: "doc.on.doc", key: "c", modifiers: .command) { self.copy(ids) })
        if canRecogniseText(ids) {
            menu.addItem(ShelfMenuItem(String(localized: "Read Text"), symbol: "text.viewfinder") { self.recogniseText(ids) })
        }
        menu.addItem(.separator())
        menu.addItem(ShelfMenuItem(String(localized: "Remove from Shelf"), symbol: "minus.circle", key: "\u{8}", modifiers: .command) { self.remove(ids) })
        return menu
    }

    /// What a drag carries: the usable items, each a little further down, so
    /// that several read as several.
    func dragEntries(_ ids: Set<ShelfItem.ID>, frame: CGRect) -> [ShelfDragSource.Entry] {
        items.filter { ids.contains($0.id) }.enumerated().compactMap { offset, item in
            let resolution = service.resolution(of: item.id)
            guard resolution.status.isUsable, let url = resolution.url else { return nil }
            let side = min(64, max(frame.height, 32))
            let step = CGFloat(min(offset, 6)) * 4
            return ShelfDragSource.Entry(
                id: item.id, url: url, image: thumbnails.cached(item),
                frame: CGRect(x: frame.midX - side / 2 + step, y: frame.midY - side / 2 + step, width: side, height: side)
            )
        }
    }
}

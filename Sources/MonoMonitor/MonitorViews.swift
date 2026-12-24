// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoDesignSystem
import SwiftUI

// The panel, in the expressive style (the design is
// page "Monitor" of the Figma file). Always dark. Every view is a function
// of the values it is given; only `LiveTile` and `LiveDetail` read the
// model, so a new figure redraws one tile and nothing around it. Nothing
// here animates: figures and drawings change in place.

private enum Metrics {
    static let padding: CGFloat = 12
    static let gap: CGFloat = 12
    static let radius: CGFloat = 32
    static let tileRadius: CGFloat = 24
    static let tilePadding: CGFloat = 18
    static let tileHeight: CGFloat = 176
    static let wideStorageHeight: CGFloat = 128
    static let detailHeight: CGFloat = 232
}

// MARK: - Panel

public struct MonitorPanelView: View {
    private let model: MonitorPanelModel

    public init(model: MonitorPanelModel) { self.model = model }

    public var body: some View {
        VStack(spacing: Metrics.gap) {
            header
            if let detail = model.detail {
                LiveDetail(model: model, metric: detail)
            } else {
                tiles
            }
        }
        .padding(Metrics.padding)
        .frame(width: MonitorPanelLayout.width)
        .monoScrollsOnShortDisplay()
        .background(MonoColor.islandBackground, in: MonoRadius.shape(Metrics.radius))
        .overlay(MonoRadius.shape(Metrics.radius).strokeBorder(MonoColor.islandSeparator, lineWidth: 1))
        .monoShadow(.floating)
        .monoSurfaceContext(.island)
    }

    private var header: some View {
        HStack(spacing: MonoSpacing.sm) {
            if model.detail != nil {
                MonoIconButton(symbol: "chevron.left", label: "Back", variant: .filled) { model.show(nil) }
            } else {
                MonoIcon("chart.bar.fill", scale: .medium).padding(.leading, MonoSpacing.sm)
            }
            Text(LocalizedStringKey(model.detail?.title ?? "Monitor"))
                .monoText(.title)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            MonoIconButton(
                symbol: "pin", label: model.isPinned ? "Unpin Monitor" : "Keep Monitor open",
                variant: model.isPinned ? .prominent : .filled, isActive: model.isPinned
            ) { model.isPinned.toggle() }
            if let openSettings = model.openSettings {
                MonoIconButton(symbol: "gearshape", label: "Monitor Settings", variant: .filled, action: openSettings)
            }
        }
        .foregroundStyle(MonoPalette.snow)
        .frame(height: 32)
        .padding(.trailing, MonoSpacing.xs)
    }

    @ViewBuilder
    private var tiles: some View {
        let rows = model.rows
        if rows.isEmpty {
            MonoStateView(
                .empty, title: "Nothing to show", message: "Choose the metrics in Monitor Settings.",
                symbol: "chart.bar", layout: .stacked
            )
            .frame(height: Metrics.tileHeight)
        }
        ForEach(rows, id: \.self) { row in
            HStack(spacing: Metrics.gap) {
                ForEach(row) { LiveTile(model: model, metric: $0, isWide: row.count == 1) }
            }
        }
    }
}

private struct LiveTile: View {
    let model: MonitorPanelModel
    let metric: MonitorMetric
    let isWide: Bool

    var body: some View {
        let reading = model.reading(metric)
        MonitorTile(reading: reading, isWide: isWide) { model.show(metric) }
            .monoFocusRing(model.cursor == metric, radius: Metrics.tileRadius)
    }
}

private struct LiveDetail: View {
    let model: MonitorPanelModel
    let metric: MonitorMetric

    var body: some View { MonitorDetailView(detail: model.detail(metric)) }
}

// MARK: - Parts

private struct Hero: View {
    let reading: MonitorReading
    var size: MonoHeroSize = .large

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.tight) {
            if reading.metric == .network, reading.state == .ready {
                Image(systemName: "arrow.down").font(MonoFont.title).foregroundStyle(reading.hue.accent)
            }
            Text(verbatim: reading.value).monoHero(size)
            if let unit = reading.unit {
                Text(verbatim: unit).font(MonoFont.title2).foregroundStyle(reading.hue.label)
            }
        }
    }
}

private struct Caption: View {
    let text: String
    let hue: MonoHue

    init(_ text: String, _ hue: MonoHue) {
        self.text = text
        self.hue = hue
    }

    var body: some View {
        Text(verbatim: text).monoTextStyle(.overline).foregroundStyle(hue.label).lineLimit(1).contentTransition(.identity)
    }
}

/// Both ends of a history.
private struct TimeAxis: View {
    let span: String?
    let hue: MonoHue

    var body: some View {
        HStack {
            if let span { Caption(span, hue) }
            Spacer()
            Caption(String(localized: "Now"), hue)
        }
    }
}

/// A state in a word: always a glyph and text, never a colour alone.
private struct StatusChip: View {
    let text: String
    let symbol: String
    let isCritical: Bool

    init(_ text: String, _ reading: MonitorReading) {
        self.text = text
        symbol = reading.statusSymbol
        isCritical = reading.isCritical
    }

    var body: some View {
        HStack(spacing: MonoSpacing.xs) {
            Image(systemName: symbol)
                .font(MonoFont.captionEmphasised)
            Text(verbatim: text).font(MonoFont.captionEmphasised)
        }
        .padding(.horizontal, MonoSpacing.snug)
        .padding(.vertical, MonoSpacing.xs)
        .background(MonoColor.islandBackground, in: Capsule())
        .foregroundStyle(isCritical ? MonoHue.alert.label : MonoPalette.snow)
    }
}

private struct SentRate: View {
    let text: String
    let hue: MonoHue

    var body: some View {
        HStack(spacing: MonoSpacing.xs) {
            Image(systemName: "arrow.up").foregroundStyle(hue.accent)
            Text(verbatim: text)
        }
        .font(MonoFont.captionEmphasised.monospacedDigit())
    }
}

/// Every core, in the kernel's order: its share of time in use.
public struct MonitorCoreBars: View {
    private let cores: [Double]
    private let hue: MonoHue

    public init(_ cores: [Double], hue: MonoHue = .cpu) {
        self.cores = cores
        self.hue = hue
    }

    public var body: some View {
        Canvas { context, size in
            guard !cores.isEmpty else { return }
            let step = size.width / CGFloat(cores.count)
            let width = min(max(2, step * 0.6), 12)
            for (index, core) in cores.enumerated() {
                let x = CGFloat(index) * step + (step - width) / 2
                func bar(_ height: CGFloat) -> Path {
                    Path(roundedRect: CGRect(x: x, y: size.height - height, width: width, height: height), cornerRadius: width / 2)
                }
                context.fill(bar(size.height), with: .color(hue.track))
                if core > 0 { context.fill(bar(max(width, size.height * min(core, 1))), with: .color(hue.accent)) }
            }
        }
        .accessibilityHidden(true)
    }
}

/// The drawing of a metric, alone. Also used on the Island.
public struct MonitorDrawingView: View {
    /// Below this, traffic is noise: a scale fitted to it would show a few
    /// kilobytes as a mountain.
    private static let quietNetwork = 100_000.0

    private let drawing: MonitorDrawing
    private let hue: MonoHue
    private let lineWidth: CGFloat
    private let blockColumns: Int
    private let cornerRadius: CGFloat

    /// - Parameter cornerRadius: of the bottom corners, for a drawing that runs
    ///   to the edge of a tile that does not clip.
    public init(
        _ drawing: MonitorDrawing, hue: MonoHue, lineWidth: CGFloat = 9, blockColumns: Int = 10, cornerRadius: CGFloat = 0
    ) {
        self.cornerRadius = cornerRadius
        self.drawing = drawing
        self.hue = hue
        self.lineWidth = lineWidth
        self.blockColumns = blockColumns
    }

    public var body: some View {
        switch drawing {
        case .activity(let values, let capacity): MonoCapsuleHistory(values, capacity: capacity, hue: hue)
        case .level(let value): MonoLevelFill(value: value, hue: hue, cornerRadius: cornerRadius)
        case .blocks(let value): MonoBlockMeter(value: value, hue: hue, columns: blockColumns)
        case .flow(let received, let sent, let capacity):
            MonoFlowChart(
                primary: received, secondary: sent,
                peak: max(received.max() ?? 0, sent.max() ?? 0, Self.quietNetwork), capacity: capacity, hue: hue,
                cornerRadius: cornerRadius
            )
        case .charge(let value): MonoArcMeter(value: value, hue: hue, lineWidth: lineWidth)
        }
    }
}

// MARK: - Tile

/// One metric of the panel. A button that opens its detail.
public struct MonitorTile: View {
    private let reading: MonitorReading
    private let isWide: Bool
    private let action: () -> Void

    public init(reading: MonitorReading, isWide: Bool = false, action: @escaping () -> Void) {
        self.reading = reading
        self.isWide = isWide
        self.action = action
    }

    private var hue: MonoHue { reading.hue }
    private var showsVolumesSideBySide: Bool { isWide && reading.metric == .storage && reading.state == .ready }

    public var body: some View {
        MonoExpressiveTile(hue, radius: Metrics.tileRadius, padding: 0, action: action) { content }
            .frame(height: showsVolumesSideBySide ? Metrics.wideStorageHeight : Metrics.tileHeight)
            .accessibilityLabel(Text(LocalizedStringKey(reading.metric.title)))
            .accessibilityValue(Text(verbatim: reading.spoken))
            .accessibilityHint(Text("Show details"))
    }

    @ViewBuilder
    private var content: some View {
        if reading.state != .ready {
            WithoutFigure(reading: reading)
        } else {
            switch reading.metric {
            case .cpu: processor
            case .memory: memory
            case .network: network
            case .storage: if showsVolumesSideBySide { volumesSideBySide } else { storage }
            case .battery: battery
            }
        }
    }

    private var processor: some View {
        HStack(alignment: .bottom, spacing: MonoSpacing.xxxl) {
            VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                Hero(reading: reading)
                Spacer(minLength: 0)
                drawing.frame(height: 62)
                TimeAxis(span: reading.span, hue: hue)
            }
            VStack(alignment: .trailing, spacing: MonoSpacing.sm) {
                VStack(alignment: .trailing, spacing: MonoSpacing.xxs) {
                    Text(verbatim: reading.caption).font(MonoFont.title2).foregroundStyle(hue.accent)
                    if let note = reading.note { Caption(note, hue) }
                }
                MonitorCoreBars(reading.cores, hue: hue)
                Caption(String(localized: "Per core"), hue)
            }
            .frame(width: 150)
        }
        .padding(Metrics.tilePadding)
    }

    private var memory: some View {
        ZStack(alignment: .topLeading) {
            drawing.padding(.top, 82)
            VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                Hero(reading: reading)
                Caption(reading.caption, hue)
                Spacer(minLength: 0)
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                        if let note = reading.note {
                            Text(verbatim: note).font(MonoFont.headline.monospacedDigit())
                            Caption(String(localized: "Available"), hue)
                        }
                    }
                    Spacer()
                    MemoryStatus(reading: reading)
                }
            }
            .padding(Metrics.tilePadding)
        }
    }

    private var network: some View {
        ZStack(alignment: .topLeading) {
            drawing.padding(.top, 66)
            VStack(alignment: .leading) {
                Hero(reading: reading)
                Spacer(minLength: 0)
                HStack {
                    if let note = reading.note { SentRate(text: note, hue: hue) }
                    Spacer()
                    Text(verbatim: reading.caption).font(MonoFont.captionEmphasised).lineLimit(1)
                }
            }
            .padding(Metrics.tilePadding)
        }
    }

    private var storage: some View {
        VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
            HStack(alignment: .top) {
                Hero(reading: reading)
                Spacer()
                if let note = reading.note { StatusChip(note, reading) }
            }
            Caption(reading.caption, hue)
            Spacer(minLength: 0)
            VStack(spacing: MonoSpacing.sm) {
                if reading.volumes.count > 1 {
                    ForEach(reading.volumes.prefix(2)) { volume in
                        HStack(spacing: MonoSpacing.sm) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(verbatim: volume.name).font(MonoFont.captionEmphasised).lineLimit(1)
                                Text("\(volume.value) \(volume.unit) free")
                                    .font(MonoFont.footnote.monospacedDigit()).foregroundStyle(hue.label).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            MonoBlockMeter(value: volume.fraction, hue: hue, columns: 10).frame(width: 116, height: 8)
                        }
                    }
                } else {
                    drawing.frame(height: 18)
                    if let volume = reading.volumes.first {
                        Text(verbatim: volume.name).font(MonoFont.captionEmphasised).lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(Metrics.tilePadding)
    }

    private var volumesSideBySide: some View {
        HStack(alignment: .top, spacing: MonoSpacing.xl) {
            ForEach(reading.volumes.prefix(3)) { volume in
                VStack(alignment: .leading, spacing: MonoSpacing.xs) {
                    HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.xs) {
                        Text(verbatim: volume.value).monoHero(.medium)
                        Text(verbatim: volume.unit).font(MonoFont.captionEmphasised).foregroundStyle(hue.label)
                    }
                    Caption(String(localized: "free of \(volume.total)"), hue)
                    MonoBlockMeter(value: volume.fraction, hue: hue, columns: 10).frame(maxWidth: 200).frame(height: 14)
                    Text(verbatim: volume.name).font(MonoFont.captionEmphasised).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let note = reading.note { StatusChip(note, reading) }
        }
        .padding(Metrics.tilePadding)
    }

    private var battery: some View {
        VStack(alignment: .leading, spacing: MonoSpacing.xs) {
            HStack(alignment: .top) {
                Hero(reading: reading)
                Spacer()
                BatteryMark(reading: reading)
            }
            drawing.frame(maxWidth: isWide ? 360 : .infinity).frame(maxWidth: .infinity)
            HStack(alignment: .firstTextBaseline) {
                if let note = reading.note {
                    Text(verbatim: note).font(MonoFont.headline.monospacedDigit()).foregroundStyle(hue.accent).lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer()
                Caption(reading.caption, hue)
            }
        }
        .padding(Metrics.tilePadding)
    }

    @ViewBuilder
    private var drawing: some View {
        if let drawing = reading.drawing { MonitorDrawingView(drawing, hue: hue) }
    }
}

private struct MemoryStatus: View {
    let reading: MonitorReading

    var body: some View {
        if let status = reading.status {
            StatusChip(status, reading)
        }
    }
}

private struct BatteryMark: View {
    let reading: MonitorReading

    var body: some View {
        if let status = reading.status {
            StatusChip(status, reading)
        } else {
            MonoIcon(reading.symbol, scale: .medium).foregroundStyle(reading.hue.accent)
        }
    }
}

/// Waiting for a figure, or without one, and why.
private struct WithoutFigure: View {
    let reading: MonitorReading

    var body: some View {
        VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
            HStack(alignment: .top) {
                Text(verbatim: reading.value).monoHero()
                Spacer()
                MonoIcon(reading.symbol, scale: .medium)
                    .foregroundStyle(reading.state == .collecting ? reading.hue.accent : reading.hue.label)
            }
            Spacer(minLength: 0)
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                    if reading.state == .collecting {
                        Text(verbatim: reading.caption).font(MonoFont.captionEmphasised).foregroundStyle(reading.hue.label)
                    } else {
                        Text(verbatim: reading.caption).font(MonoFont.headline)
                        if let note = reading.note {
                            Text(verbatim: note).font(MonoFont.caption).foregroundStyle(MonoPalette.silver)
                        }
                    }
                }
                Spacer(minLength: 0)
                if !reading.cores.isEmpty {
                    MonitorCoreBars(reading.cores, hue: reading.hue).frame(width: 150, height: 74)
                }
            }
        }
        .padding(Metrics.tilePadding)
    }
}

// MARK: - Detail

/// A metric at leisure: its drawing large, then the facts around it.
public struct MonitorDetailView: View {
    private let detail: MonitorDetail

    public init(detail: MonitorDetail) { self.detail = detail }

    private var reading: MonitorReading { detail.reading }
    private var hue: MonoHue { reading.hue }

    public var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            MonoExpressiveTile(hue, radius: Metrics.tileRadius, padding: 0) {
                if reading.state == .ready { main } else { WithoutFigure(reading: reading) }
            }
            .frame(height: Metrics.detailHeight)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(LocalizedStringKey(reading.metric.title)))
            .accessibilityValue(Text(verbatim: reading.spoken))

            if reading.state == .ready {
                if reading.metric == .cpu { cores }
                if !detail.history.isEmpty { history }
                if reading.metric == .storage { volumes }
                if !detail.facts.isEmpty { facts }
            }
            if let footnote = detail.footnote {
                Text(verbatim: footnote)
                    .font(MonoFont.caption)
                    .foregroundStyle(MonoPalette.silver)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, MonoSpacing.sm)
                    .padding(.bottom, MonoSpacing.xs)
            }
        }
    }

    private var main: some View {
        ZStack(alignment: .topLeading) {
            if reading.metric == .memory || reading.metric == .network { drawing.padding(.top, 98) }
            VStack(alignment: .leading, spacing: MonoSpacing.xs) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                        Hero(reading: reading, size: .extraLarge)
                        if reading.metric == .memory || reading.metric == .storage { Caption(reading.caption, hue) }
                    }
                    Spacer()
                    aside
                }
                switch reading.metric {
                case .cpu:
                    drawing.padding(.top, MonoSpacing.xs)
                    TimeAxis(span: reading.span, hue: hue)
                case .network:
                    Spacer(minLength: 0)
                    TimeAxis(span: reading.span, hue: hue)
                case .memory: Spacer(minLength: 0)
                case .storage:
                    Spacer(minLength: 0)
                    drawing.frame(height: 42)
                case .battery:
                    drawing.frame(maxWidth: 380).frame(maxWidth: .infinity)
                }
            }
            .padding(Metrics.tilePadding)
        }
    }

    @ViewBuilder
    private var aside: some View {
        switch reading.metric {
        case .cpu:
            VStack(alignment: .trailing, spacing: MonoSpacing.xxs) {
                if let note = reading.note { Text(verbatim: note).font(MonoFont.title2).foregroundStyle(hue.accent) }
                Caption(reading.caption, hue)
            }
        case .memory: MemoryStatus(reading: reading)
        case .network: if let note = reading.note { SentRate(text: note, hue: hue) }
        case .storage: if let note = reading.note { StatusChip(note, reading) }
        case .battery: BatteryMark(reading: reading)
        }
    }

    @ViewBuilder
    private var drawing: some View {
        if let drawing = reading.drawing { MonitorDrawingView(drawing, hue: hue, lineWidth: 12) }
    }

    /// The numbers under the bars, when there is room for them.
    private var cores: some View {
        MonoExpressiveTile(hue, radius: Metrics.tileRadius, padding: Metrics.tilePadding) {
            VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                HStack {
                    Text("Per core").font(MonoFont.headline)
                    Spacer()
                    Caption(String(localized: "Now"), hue)
                }
                MonitorCoreBars(reading.cores, hue: hue)
                if reading.cores.count <= 16 {
                    HStack(spacing: 0) {
                        ForEach(Array(reading.cores.enumerated()), id: \.offset) { _, core in
                            Text(verbatim: "\(Int((core * 100).rounded()))")
                                .font(MonoFont.captionEmphasised.monospacedDigit())
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
        .frame(height: 164)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Per core"))
        .accessibilityValue(Text(verbatim: reading.cores.map(MonitorFormat.percent).joined(separator: ", ")))
    }

    private var history: some View {
        MonoExpressiveTile(hue, radius: Metrics.tileRadius, padding: Metrics.tilePadding) {
            VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                Text("Share in use").font(MonoFont.headline)
                MonoCapsuleHistory(detail.history, capacity: 60, hue: hue)
                TimeAxis(span: detail.historySpan, hue: hue)
            }
        }
        .frame(height: 140)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Share in use"))
        .accessibilityValue(Text(verbatim: spokenHistory))
    }

    private var spokenHistory: String {
        let low = MonitorFormat.percent(detail.history.min() ?? 0)
        let high = MonitorFormat.percent(detail.history.max() ?? 0)
        return String(localized: "between \(low) and \(high)")
    }

    private var volumes: some View {
        rows(reading.volumes) { volume in
            HStack(spacing: MonoSpacing.lg) {
                Text(verbatim: volume.name).font(MonoFont.bodyEmphasised).lineLimit(1)
                Spacer()
                MonoBlockMeter(value: volume.fraction, hue: hue, columns: 10).frame(width: 146, height: 11)
                Text("\(volume.value) \(volume.unit) free of \(volume.total)")
                    .font(MonoFont.callout.monospacedDigit())
                    .frame(width: 170, alignment: .trailing)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: volume.name))
            .accessibilityValue(Text(verbatim: volume.spoken))
        }
    }

    private var facts: some View {
        rows(detail.facts) { fact in
            HStack(spacing: MonoSpacing.sm) {
                Text(verbatim: fact.title).font(MonoFont.bodyEmphasised)
                if let detail = fact.detail { Text(verbatim: detail).font(MonoFont.caption).foregroundStyle(MonoPalette.silver) }
                Spacer()
                if let second = fact.second {
                    rate("arrow.down", fact.value)
                    rate("arrow.up", second)
                } else {
                    Text(verbatim: fact.value).font(MonoFont.callout.monospacedDigit())
                }
            }
            .foregroundStyle(fact.isDimmed ? MonoPalette.silver : MonoPalette.snow)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: [fact.title, fact.detail].compactMap { $0 }.joined(separator: ", ")))
            .accessibilityValue(Text(verbatim: fact.spoken ?? fact.value))
        }
    }

    private func rate(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: MonoSpacing.sm) {
            Image(systemName: symbol).foregroundStyle(hue.accent)
            Text(verbatim: text).frame(width: 72, alignment: .leading)
        }
        .font(MonoFont.callout.monospacedDigit())
    }

    private func rows<Item: Identifiable>(_ items: [Item], @ViewBuilder row: @escaping (Item) -> some View) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 { MonoSeparator() }
                row(item).frame(height: 36)
            }
        }
        .foregroundStyle(MonoPalette.snow)
        .padding(.horizontal, MonoSpacing.sm)
    }
}

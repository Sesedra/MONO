// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoMetrics
import SwiftUI

/// The figures of the menu bar as one template image: the system gives it
/// the colour of the menu bar, as it does for its own icons.
@MainActor
enum MonitorMenuBarImage {
    struct Segment: Equatable {
        var symbol: String
        var text: String
        /// The widest text this figure can take: the width does not change
        /// with the value, so nothing beside it shifts.
        var widest: String
    }

    static func segment(_ reading: MonitorReading) -> Segment {
        let decimal = Locale.current.decimalSeparator ?? "."
        let widest = switch reading.metric {
        case .cpu, .battery: MonitorFormat.percent(1)
        case .memory: "999\(decimal)9"
        case .network: "99\(decimal)9\u{00A0}M"
        case .storage: "99\(decimal)9\u{00A0}\(reading.unit ?? "GB")"
        }
        let symbol = switch reading.metric {
        case .network: "arrow.down"
        case .battery: reading.symbol
        default: reading.metric.symbol
        }
        return Segment(symbol: symbol, text: MonitorReader.short(reading), widest: widest)
    }

    private static let gap: CGFloat = 10
    private static let symbolWidth: CGFloat = 16
    private static let height: CGFloat = 18

    static func image(_ segments: [Segment]) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        func width(_ text: String) -> CGFloat { (text as NSString).size(withAttributes: attributes).width.rounded(.up) }
        let widths = segments.map { symbolWidth + max(width($0.widest), width($0.text)) }
        let total = widths.reduce(0, +) + gap * CGFloat(max(segments.count - 1, 0))
        let image = NSImage(size: NSSize(width: max(total, 1), height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for (segment, width) in zip(segments, widths) {
                let configuration = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
                if let glyph = NSImage(systemSymbolName: segment.symbol, accessibilityDescription: nil)?
                    .withSymbolConfiguration(configuration) {
                    let size = glyph.size
                    glyph.draw(in: NSRect(
                        x: x + (symbolWidth - 3 - size.width) / 2, y: (height - size.height) / 2,
                        width: size.width, height: size.height
                    ))
                }
                let text = segment.text as NSString
                let size = text.size(withAttributes: attributes)
                text.draw(at: NSPoint(x: x + symbolWidth, y: (height - size.height) / 2), withAttributes: attributes)
                x += width + gap
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// A status item of Monitor's own, beside MONO's icon. It exists only while
/// the user wants figures in the menu bar.
@MainActor
final class MonitorMenuBarController: NSObject, MonitorMenuBarPresenting {
    var onClick: (@MainActor () -> Void)?
    var onDisplaySleep: (@MainActor (Bool) -> Void)?

    private let metrics: MetricsService
    private var item: NSStatusItem?
    private var shown: [MonitorMetric] = []
    private var segments: [MonitorMenuBarImage.Segment] = []
    private var observation: ObservationToken?
    private var observers: [any NSObjectProtocol] = []

    init(metrics: MetricsService) { self.metrics = metrics }

    func show(_ metrics: [MonitorMetric]) {
        if item == nil { makeItem() }
        guard shown != metrics else { return }
        shown = metrics
        observation?.cancel()
        observation = observeContinuously({ [weak self] in _ = self?.readings }, onChange: { [weak self] in self?.update() })
        update()
    }

    func hide() {
        observation?.cancel()
        observation = nil
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers = []
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
        shown = []
        segments = []
    }

    private var readings: [MonitorReading] { shown.map { MonitorReader.reading($0, from: metrics) } }

    private func update() {
        guard let button = item?.button else { return }
        let readings = readings
        let segments = readings.map(MonitorMenuBarImage.segment)
        guard segments != self.segments else { return }
        self.segments = segments
        button.image = MonitorMenuBarImage.image(segments)
        button.setAccessibilityLabel(
            (["MONO Monitor"] + readings.map { "\($0.metric.localizedTitle): \($0.spoken)" }).joined(separator: ". ")
        )
    }

    private func makeItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // Where the user puts it is remembered.
        item.autosaveName = "MONOMonitorStatusItem"
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.toolTip = "MONO Monitor"
        self.item = item
        let center = NSWorkspace.shared.notificationCenter
        for (name, asleep) in [
            (NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false),
        ] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // Delivered on the main queue, as requested above.
                MainActor.assumeIsolated { self?.onDisplaySleep?(asleep) }
            })
        }
    }

    @objc private func clicked() { onClick?() }
}

/// The menu bar's figures on a strip, for renders.
public struct MonitorMenuBarPreview: View {
    private let readings: [MonitorReading]

    public init(_ readings: [MonitorReading]) { self.readings = readings }

    public var body: some View {
        Image(nsImage: MonitorMenuBarImage.image(readings.map(MonitorMenuBarImage.segment)))
            .renderingMode(.template)
            .accessibilityHidden(true)
    }
}

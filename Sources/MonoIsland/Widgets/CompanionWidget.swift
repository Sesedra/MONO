// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import Observation
import SwiftUI

/// What the companion lives through. Read from facts the Mac already pushes:
/// the battery, the thermal state, whether music plays. Nothing is polled.
public enum CompanionMood: String, CaseIterable, Sendable {
    case calm, dancing, sleepy, hot, charging

    static func mood(battery: BatteryState?, thermal: ProcessInfo.ThermalState, isMusicPlaying: Bool) -> CompanionMood {
        if thermal == .serious || thermal == .critical { return .hot }
        if let battery, battery.hasBattery, !battery.isPluggedIn, (battery.level ?? 100) <= 20 { return .sleepy }
        if isMusicPlaying { return .dancing }
        if battery?.isCharging == true { return .charging }
        return .calm
    }

    var sentence: LocalizedStringKey {
        switch self {
        case .calm: "All is well"
        case .dancing: "Loves this song"
        case .sleepy: "Needs the charger"
        case .hot: "It is warm in here"
        case .charging: "Having a snack"
        }
    }
}

/// A small pixel cat that lives in the Island and answers to a click.
@MainActor
@Observable
public final class CompanionWidget: IslandWidget {
    public let id = IslandWidgetID.companion
    public let title = "Companion"
    public let symbolName = "pawprint.fill"
    public let priority = 95

    public private(set) var thermal = ProcessInfo.ThermalState.nominal
    /// Grows at each stroke: what the hearts follow.
    public private(set) var strokes = 0

    @ObservationIgnored private let power: IslandPowerFeed
    @ObservationIgnored private let isMusicPlaying: @MainActor () -> Bool
    @ObservationIgnored private let readThermal: @MainActor () -> ProcessInfo.ThermalState
    @ObservationIgnored private var observer: (any NSObjectProtocol)?
    public private(set) var isStarted = false

    /// - Parameter isMusicPlaying: read inside view bodies, so it must be an
    ///   observable fact.
    public init(
        power: IslandPowerFeed,
        isMusicPlaying: @escaping @MainActor () -> Bool = { false },
        readThermal: @escaping @MainActor () -> ProcessInfo.ThermalState = { ProcessInfo.processInfo.thermalState }
    ) {
        self.power = power
        self.isMusicPlaying = isMusicPlaying
        self.readThermal = readThermal
    }

    public var mood: CompanionMood {
        .mood(battery: power.isLive ? power.state : nil, thermal: thermal, isMusicPlaying: isMusicPlaying())
    }

    public var hue: MonoHue? { .companion }
    public var availability: IslandWidgetAvailability { .available }
    public func expandedHeight(for density: IslandDensity) -> CGFloat { IslandExpressiveTile.height(for: density) }
    public func makeCompactView(context: IslandWidgetContext) -> AnyView { AnyView(EmptyView()) }
    public func makeExpandedView(context: IslandWidgetContext) -> AnyView { AnyView(CompanionTileView(widget: self)) }

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        power.acquire()
        thermal = readThermal()
        observer = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // Delivered on the main queue, as asked.
            MainActor.assumeIsolated {
                guard let self else { return }
                self.thermal = self.readThermal()
            }
        }
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false
        power.release()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    public func stroke() { strokes += 1 }
}

private struct CompanionTileView: View {
    let widget: CompanionWidget
    @Environment(\.islandIsLive) private var isLive

    var body: some View {
        let mood = widget.mood
        Button { widget.stroke() } label: {
            HStack(spacing: MonoSpacing.sm) {
                MonoPixelSprite(
                    CompanionSprites.frames(for: mood), palette: CompanionSprites.palette,
                    isPlaying: isLive, hop: mood == .dancing ? 5 : 0
                )
                .aspectRatio(CompanionSprites.aspect, contentMode: .fit)
                .overlay { MonoBurst(trigger: widget.strokes, particle: .hearts, colors: [MonoHue.creative.accent]) }
                Text(mood.sentence)
                    .monoTextStyle(.captionEmphasised)
                    .foregroundStyle(MonoHue.companion.label)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Companion"))
        .accessibilityValue(Text(mood.sentence))
        .accessibilityHint(Text("Strokes it"))
    }
}

/// The cat, drawn for MONO. `x` fur, `e` eye, `n` nose, `t` tongue, `z` sleep.
enum CompanionSprites {
    static let palette: [Character: Color] = [
        "x": MonoHue.companion.accent, "e": MonoPalette.void, "n": MonoHue.creative.accent,
        "t": MonoHue.alert.accent, "z": MonoPalette.snow, "d": MonoHue.companion.accent.opacity(0.45),
        "b": MonoHue.energy.accent,
    ]

    private static let ears = ["...x.......x......", "...xx.....xx......", "...xxxxxxxxx......"]
    private static let body = [
        "...xxxxxxxxx...xx.", "....xxxxxxx.....xx", "...xxxxxxxxx....xx", "...xxxxxxxxxx..xx.",
        "...xxxxxxxxxxxxx..", "...xxxxxxxxxxxx...", "...xx.xx..xx.xx...",
    ]
    private static let bodyTailDown = [
        "...xxxxxxxxx......", "....xxxxxxx.......", "...xxxxxxxxx......", "...xxxxxxxxxx.....",
        "...xxxxxxxxxxx..xx", "...xxxxxxxxxxxxxx.", "...xx.xx..xx.xx...",
    ]

    private static func face(eyes: String, mouth: String) -> [String] { ["..xxxxxxxxxxx.....", eyes, mouth] }
    private static let open = "..xxexxxxxexx....."
    private static let shut = "..xxdxxxxxdxx....."
    private static let nose = "..xxxxxnxxxxx....."
    private static let tongue = "..xxxxxtxxxxx....."

    private static func cat(_ eyes: String, _ mouth: String, tailUp: Bool, above: String = "..................") -> [String] {
        [above] + ears + face(eyes: eyes, mouth: mouth) + (tailUp ? body : bodyTailDown)
    }

    /// The head leans by one pixel.
    private static func leaning(_ rows: [String], by offset: Int) -> [String] {
        rows.enumerated().map { index, row in
            guard index < 7 else { return row }
            return offset > 0 ? String("." + row.dropLast()) : String(row.dropFirst() + ".")
        }
    }

    static var aspect: CGFloat {
        let frame = frames(for: .calm)[0]
        return CGFloat(frame.width) / CGFloat(frame.height)
    }

    static func frames(for mood: CompanionMood) -> [MonoPixelFrame] {
        switch mood {
        case .calm:
            [MonoPixelFrame(cat(open, nose, tailUp: true), duration: 2.2),
             MonoPixelFrame(cat(shut, nose, tailUp: true), duration: 0.14),
             MonoPixelFrame(cat(open, nose, tailUp: false), duration: 1.4),
             MonoPixelFrame(cat(shut, nose, tailUp: false), duration: 0.14)]
        case .dancing:
            [MonoPixelFrame(leaning(cat(shut, nose, tailUp: true), by: 1), duration: 0.28),
             MonoPixelFrame(cat(open, nose, tailUp: false), duration: 0.14),
             MonoPixelFrame(leaning(cat(shut, nose, tailUp: true), by: -1), duration: 0.28),
             MonoPixelFrame(cat(open, nose, tailUp: false), duration: 0.14)]
        case .sleepy:
            [MonoPixelFrame(cat(shut, nose, tailUp: false), duration: 1.0),
             MonoPixelFrame(cat(shut, nose, tailUp: false, above: "..............z..."), duration: 1.0),
             MonoPixelFrame(cat(shut, nose, tailUp: false, above: "..............z.z."), duration: 1.0)]
        case .hot:
            [MonoPixelFrame(cat(open, tongue, tailUp: false), duration: 0.35),
             MonoPixelFrame(cat(open, nose, tailUp: false), duration: 0.25)]
        case .charging:
            [MonoPixelFrame(cat(open, nose, tailUp: true, above: ".............b...."), duration: 0.5),
             MonoPixelFrame(cat(shut, tongue, tailUp: true), duration: 0.3)]
        }
    }
}

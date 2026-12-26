// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoApp
import MonoCore
import MonoDesignSystem
import MonoIsland
import MonoMetrics
import MonoMonitor
import Observation
import SwiftUI

// The interactions measured. This file uses only what MONO's modules make
// public, so that the same bench compiles on top of another commit
// (scripts/dev/motion.sh lays it over the tree it compares).

@MainActor
struct BenchStep {
    let name: String
    /// Milliseconds from the change to the end of the measure: longer than
    /// what the change sets in motion.
    let window: Int
    /// Nothing is changed: time passes, and latency means nothing.
    var isWatch = false
    let change: @MainActor (BenchStage) -> Void
}

@MainActor
struct BenchCase {
    let name: String
    var subject: BenchSubject.Kind = .none
    var isPlaying = false
    /// Turned off, to bring what is measured onto the first page.
    var without: Set<IslandWidgetID> = []
    var prepare: @MainActor (BenchStage) async -> Void = { _ in }
    let steps: [BenchStep]

    static var all: [BenchCase] {
        [
            // What the windows below hold when nothing is asked of the Island.
            BenchCase(name: "nothing", steps: [BenchStep(name: "nothing", window: 700, isWatch: true) { _ in }]),
            BenchCase(name: "open-close", steps: [
                BenchStep(name: "close", window: 1_000) { $0.controller.toggleExpanded() },
                BenchStep(name: "open", window: 1_100) { $0.controller.toggleExpanded() },
            ]),
            BenchCase(name: "page", steps: [
                BenchStep(name: "page turn", window: 800) { $0.controller.showPage($0.controller.model.pager.page == 0 ? 1 : 0) },
            ]),
            hover("hover icon button", .iconButton),
            hover("hover transport", .transport),
            hover("hover lyrics", .lyrics),
            hover("hover coin", .coin),
            hover("hover progress bar", .progress),
            // Every control of the real tile at once: the check that the
            // controls above, taken alone, stand for the real ones.
            hover("hover whole player", .player),
            BenchCase(name: "toss coin", subject: .coin, steps: [
                BenchStep(name: "toss coin", window: 1_500) { $0.subject.coin.toss() },
            ]),
            BenchCase(name: "tile", steps: [
                BenchStep(name: "tile appears", window: 900) { $0.settings.setWidget(BenchStage.lateTile, enabled: true) },
                BenchStep(name: "tile leaves", window: 900) { $0.settings.setWidget(BenchStage.lateTile, enabled: false) },
            ]),
            BenchCase(name: "sample", without: [.battery, .calendar], prepare: { $0.requireFourMeters() }, steps: [
                BenchStep(name: "system sample (4 meters)", window: 900) { $0.metrics.advance() },
            ]),
            BenchCase(name: "music", isPlaying: true, steps: [
                BenchStep(name: "one second of music", window: 1_000, isWatch: true) { _ in },
            ]),
            // A line begins each second, in the middle of the measure.
            BenchCase(name: "words", subject: .words, isPlaying: true, steps: [
                BenchStep(name: "one line of lyrics", window: 1_000, isWatch: true) { _ in },
            ]),
            // Words that follow the song, a pointer that comes and goes, a coin
            // in the air and a page that turns, all within the same second.
            BenchCase(name: "all at once", subject: .words, isPlaying: true, steps: [
                BenchStep(name: "all at once, going", window: 1_200) { $0.everything(1) },
                BenchStep(name: "all at once, coming back", window: 1_200) { $0.everything(0) },
            ]),
            BenchCase(name: "detail", steps: [
                BenchStep(name: "detail opens", window: 900) { $0.controller.model.debugSelectDetail(.battery) },
                BenchStep(name: "detail closes", window: 900) { $0.controller.model.debugSelectDetail(nil) },
            ]),
        ]
    }

    /// In and out alternate and count alike: one change each.
    private static func hover(_ name: String, _ subject: BenchSubject.Kind) -> BenchCase {
        BenchCase(name: name, subject: subject, steps: [
            BenchStep(name: name, window: 700) { $0.subject.hover.isOn.toggle() },
        ])
    }
}

// MARK: - The stage

/// A full, open Island in a window of the tool.
@MainActor
final class BenchStage {
    static let lateTile = IslandWidgetID(rawValue: "bench.late")

    let settings = IslandSettings(store: InMemoryPreferences())
    let controller: IslandController
    let subject: BenchSubject
    let metrics = BenchMetrics()
    private let window: NSWindow
    private let watch = BenchPointerWatch()
    var view: NSView { window.contentView! }
    var isVisible: Bool { window.occlusionState.contains(.visible) }

    /// Forgets what disturbed the previous round.
    func beginRound() { watch.sawPointer = false }
    /// Something came: let it go before the next round.
    var wasDisturbed = false

    /// Drawn, and nobody's pointer came over it: the controls of the window
    /// react to a real pointer even though its clicks go through.
    var isUndisturbed: Bool { isVisible && !hasPointer }
    var hasPointer: Bool { watch.sawPointer || window.frame.contains(NSEvent.mouseLocation) }

    init(_ one: BenchCase) {
        subject = BenchSubject(one.subject)
        let display = SnapshotIsland.Display.notchless.descriptor
        let registry = IslandWidgetRegistry()
        let feed = IslandPowerFeed()
        var widgets: [any IslandWidget] = [BatteryWidget(feed: feed), SystemGlanceWidget()]
        if one.subject != .none { widgets.append(subject) }
        let track = WidgetSamples.playing()
        let state = one.isPlaying ? track : NowPlayingState(
            player: track.player, status: .paused, track: track.track,
            position: track.position, artwork: track.artwork, controlAccess: track.controlAccess
        )
        subject.player = one.subject == .words ? BenchSinger.widget(state) : WidgetSamples.nowPlaying(state)
        if !one.subject.isPlayer { widgets.append(WidgetSamples.nowPlaying(state)) }
        widgets += [
            WidgetSamples.calendar(.granted, [WidgetSamples.event("Design review", in: 130)]),
            YearWidget(), ClockWidget(), FlipCalendarWidget(), CoinWidget(announce: { _ in }),
            BenchLateTile(id: Self.lateTile),
        ]
        widgets += MonitorIslandWidget.all(service: metrics.service, monitor: nil) as [any IslandWidget]
        for widget in widgets {
            registry.register(widget)
            settings.setWidget(widget.id, enabled: widget.id != Self.lateTile && !one.without.contains(widget.id))
        }
        controller = IslandController(
            settings: settings,
            environment: IslandEnvironment(
                screens: { [display] }, power: SnapshotPower(SnapshotIsland.onBattery), sampler: SystemSampler(),
                presentsPanel: false, observesSystemEvents: false,
                // Its two readings at each opening remain; the bench asks for the others.
                samplingInterval: .seconds(3_600)
            ),
            widgets: registry, power: feed
        )
        controller.start()
        controller.toggleExpanded()
        // Two readings: the meters have a figure to show.
        metrics.advance()
        metrics.advance()

        let host = NSHostingView(rootView: IslandSurface(model: controller.model).padding(26).monoEnvironment())
        host.sizingOptions = []
        window = NSWindow(
            contentRect: CGRect(origin: NSScreen.main?.visibleFrame.origin ?? .zero, size: CGSize(width: 560, height: 560)), styleMask: .borderless,
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = host
        window.alphaValue = 0.02
        window.ignoresMouseEvents = true
        // Above the windows of the person at work: a covered window is not drawn.
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        host.addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: watch
        ))
        window.orderFrontRegardless()
    }

    func requireFourMeters() {
        guard metrics.readCount == 4 else {
            fatalError("\(metrics.readCount) meters are read on this page, not 4: the measure would be of something else")
        }
    }

    /// For checking the bench itself: what stands on the stage.
    /// (`MONO_BENCH_LOG=/folder`), with a picture of it. Figures taken with
    /// this on are worth nothing.
    func describe(into folder: String) -> String {
        let model = controller.model
        if folder.hasPrefix("/"),
           let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: picture)
            pictures += 1
            try? picture.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("stage-\(pictures).png"))
        }
        return "visible \(isVisible), pointer \(hasPointer), \(controller.state.logDescription), \(model.widgets.count) widgets, page \(model.pager.page + 1) of \(model.pager.count), \(model.surfaceSize)"
    }

    func everything(_ page: Int) {
        subject.hover.isOn.toggle()
        subject.coin.toss()
        for case let coin as CoinWidget in controller.model.widgets { coin.toss() }
        metrics.advance()
        controller.showPage(page)
    }

    private var pictures = 0

    func close() {
        controller.stop()
        window.orderOut(nil)
        window.contentView = nil
        window.close()
    }
}

/// Notes that a real pointer came over the stage. It is only heard, on the
/// tool's own window; its place is not kept.
@MainActor
private final class BenchPointerWatch: NSView {
    var sawPointer = false
    override func mouseEntered(with event: NSEvent) { sawPointer = true }
    override func mouseMoved(with event: NSEvent) { sawPointer = true }
    override func mouseExited(with event: NSEvent) { sawPointer = true }
}

// MARK: - What is hovered

@MainActor @Observable
final class BenchHover { var isOn = false }

/// First tile of the first page: the control under the simulated pointer.
@MainActor
final class BenchSubject: IslandWidget {
    enum Kind { case none, iconButton, transport, lyrics, coin, progress, player, words }

    let id = IslandWidgetID(rawValue: "bench.subject")
    /// Opened in place, like the real player's.
    var unfoldedHeight: CGFloat { 0 }
    let title = "Bench"
    let symbolName = "circle"
    let priority = 1_000
    let kind: Kind
    let hover = BenchHover()
    let coin: CoinWidget
    var player: NowPlayingWidget?

    init(_ kind: Kind) {
        self.kind = kind
        // Fair and the same for every build.
        var next = false
        coin = CoinWidget(draw: { next.toggle(); return next }, announce: { _ in })
    }

    var availability: IslandWidgetAvailability { .available }
    var span: IslandWidgetSpan { kind.isPlayer ? .full : .half }
    var hue: MonoHue? { kind.isPlayer ? .media : nil }
    var drawsOwnTile: Bool { kind == .coin }
    func expandedHeight(for density: IslandDensity) -> CGFloat {
        kind.isPlayer ? player?.expandedHeight(for: density) ?? 98 : IslandExpressiveTile.height(for: density)
    }

    func makeExpandedView(context: IslandWidgetContext) -> AnyView {
        let real: AnyView? = switch kind {
        case .coin: coin.makeExpandedView(context: context)
        case .player, .words: player?.makeExpandedView(context: context)
        default: nil
        }
        return AnyView(BenchSubjectView(kind: kind, hover: hover, real: real))
    }

    func start() {}
    func stop() {}
}

private struct BenchSubjectView: View {
    let kind: BenchSubject.Kind
    let hover: BenchHover
    let real: AnyView?

    var body: some View {
        content.monoInteractionOverride(hover.isOn ? .hovered : [])
    }

    @ViewBuilder
    private var content: some View {
        switch kind {
        case .none: Color.clear
        case .coin, .player, .words: real
        case .iconButton: MonoIconButton(symbol: "gearshape", label: "Open MONO Control", variant: .filled) {}
        case .transport:
            // The skip buttons are off, so that one control answers.
            MonoTransportControls(
                isPlaying: true, canSkipBackward: false, canSkipForward: false, onPrevious: {}, onPlayPause: {}, onNext: {}
            )
        case .progress: MonoProgressBar(value: .constant(0.35), tone: .custom(MonoHue.media.accent))
        case .lyrics:
            // As in NowPlayingViews: the button is not a component of its own.
            Button {} label: {
                HStack(spacing: MonoSpacing.xs) {
                    MonoIcon("quote.bubble", scale: .micro)
                    Text("Lyrics").monoTextStyle(.captionEmphasised)
                }
                .foregroundStyle(MonoHue.media.label)
                .padding(.horizontal, MonoSpacing.sm)
                .frame(height: 20)
                .background(MonoHue.media.track, in: Capsule())
            }
            .buttonStyle(.plain)
            .monoSpringy(hover: 1.05)
        }
    }
}

/// The tile that appears. Off until the bench turns it on.
@MainActor
private final class BenchLateTile: IslandWidget {
    let id: IslandWidgetID
    let title = "Late"
    let symbolName = "circle"
    let priority = 900
    let availability = IslandWidgetAvailability.available
    init(id: IslandWidgetID) { self.id = id }
    func makeExpandedView(context: IslandWidgetContext) -> AnyView { AnyView(Text(verbatim: "Late").monoText(.title2)) }
    func start() {}
    func stop() {}
}

// MARK: - Figures

/// The same figures at every reading. scripts/dev/pictures.sh puts it in the
/// place of this Mac's own in the scenes it compares.
@MainActor
final class BenchFixedSampler: SystemSampling {
    func sample() -> SystemSnapshot {
        SystemSnapshot(
            cpuUsage: 0.26, memoryUsed: 10_200_547_328, memoryTotal: 17_179_869_184,
            storageAvailable: 393_000_000_000, storageTotal: 494_000_000_000
        )
    }
    func reset() {}
}

/// Scripted readings through the real service. Not this Mac's.
@MainActor
final class BenchMetrics: MetricsSource {
    private(set) var service: MetricsService!
    private var time: Duration = .zero
    private var step = 0
    private var ticks = Array(repeating: ProcessorTicks(busy: 0, idle: 0), count: 8)
    private var counters = InterfaceCounters(name: "en0", received: 0, sent: 0)

    init() {
        service = MetricsService(source: self, now: { [unowned self] in time }, runsTimer: false)
    }

    /// How many metrics something on screen is reading.
    var readCount: Int { MetricKind.allCases.count { service.interval(for: $0) != nil } }

    func advance() {
        step += 1
        time += .seconds(4)
        // Between two far values, so that every meter moves at each sample.
        let level = step.isMultiple(of: 2) ? 0.75 : 0.25
        for core in ticks.indices {
            ticks[core].busy += UInt64(1_000 * level)
            ticks[core].idle += UInt64(1_000 * (1 - level))
        }
        counters.received += UInt64(40_000_000 * level)
        counters.sent += UInt64(8_000_000 * level)
        service.sampleDue()
    }

    func processorTicks() -> [ProcessorTicks] { ticks }
    func memory() -> (used: UInt64, total: UInt64)? { (step.isMultiple(of: 2) ? 13_000_000_000 : 9_000_000_000, 17_179_869_184) }
    func volumes() -> [VolumeReading] {
        [VolumeReading(id: "/", name: "Macintosh HD", available: 393_000_000_000, total: 494_000_000_000, isStartup: true)]
    }
    func interfaces() -> [InterfaceCounters] { [counters] }
    func startPressure(_ handler: @escaping @MainActor (MemoryPressure) -> Void) {}
    func stopPressure() {}
    func primaryInterface() -> String? { "en0" }
}

extension BenchSubject.Kind {
    var isPlayer: Bool { self == .player || self == .words }
}

/// A player whose song has a line each second.
@MainActor
private final class BenchSinger: NowPlayingSource {
    let state: NowPlayingState
    init(_ state: NowPlayingState) { self.state = state }

    static func widget(_ state: NowPlayingState) -> NowPlayingWidget {
        let widget = NowPlayingWidget(source: BenchSinger(state), openAutomationSettings: {})
        widget.start()
        widget.toggleLyrics()
        return widget
    }

    func start(onChange: @escaping @MainActor (NowPlayingState, NowPlayingChange) -> Void) {}
    func stop() {}
    func setVisible(_ visible: Bool) {}
    func send(_ command: MediaCommand) {}
    func requestControlAccess() {}
    func lyrics() async -> String? {
        (0..<240).map { String(format: "[%02d:%02d.00]Hold the light a little longer %d", $0 / 60, $0 % 60, $0) }.joined(separator: "\n")
    }
}

extension InteractionBench {
    /// `--endure <rounds> [pace]`: the rounds of the endurance run
    /// (`IslandController.exercise`) on the bench's window, to look for what
    /// makes the memory grow. Prints its process id, then the footprint.
    static func endure(_ arguments: [String]) -> Never {
        NSApplication.shared.setActivationPolicy(.accessory)
        let rounds = arguments.first.flatMap(Int.init) ?? 100, pace = arguments.dropFirst().first.flatMap(Double.init) ?? 0.25
        Task { @MainActor in
            let stage = BenchStage(BenchCase(name: "endure", subject: .words, isPlaying: true, steps: []))
            stage.controller.close()
            try? await Task.sleep(for: .seconds(2))
            print("pid \(getpid())")
            for round in 1...rounds {
                await stage.controller.exercise(sleeps: false, pace: pace)
                if round.isMultiple(of: 10) { print("round \(round) footprint \(BenchProbe.usage().footprint)") }
                fflush(stdout)
            }
            exit(0)
        }
        NSApplication.shared.run()
        exit(0)
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import MonoDesignSystem
import Observation
import Testing
@testable import MonoIsland

// Performance, iteration 03. A widget publishes its data in pieces so that a
// local change redraws a leaf and not the Island. Measured on the real app:
// when a system sample was published whole, each one re-evaluated the board
// and every tile, because the Island's composition reads `availability`.
//
// These tests check the rule itself: who is told when what changes.

/// Returns a sample of the machine, one after the other.
@MainActor
private final class ScriptedSampler: SystemSampling {
    var next: SystemSnapshot
    private(set) var sampleCount = 0

    init(_ first: SystemSnapshot) { next = first }

    func sample() -> SystemSnapshot {
        sampleCount += 1
        return next
    }

    func reset() {}
}

/// Counts how often something observable that `read` touches has changed.
/// Re-arms itself, like a view body does.
@MainActor
private final class ChangeCounter {
    private(set) var count = 0
    private let read: @MainActor () -> Void

    init(_ read: @escaping @MainActor () -> Void) {
        self.read = read
        arm()
    }

    private func arm() {
        withObservationTracking {
            read()
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.count += 1
                self.arm()
            }
        }
    }
}

private let gigabyte: UInt64 = 1 << 30

private func sample(cpu: Double?, memoryUsed: UInt64 = 4 * gigabyte) -> SystemSnapshot {
    SystemSnapshot(
        cpuUsage: cpu, memoryUsed: memoryUsed, memoryTotal: 8 * gigabyte,
        storageAvailable: 100_000_000_000, storageTotal: 250_000_000_000
    )
}

@MainActor
@Suite("Performance · What a widget's change wakes")
struct WidgetObservationTests {
    // MARK: System: what the tile displays

    @Test("tile readings: the processor in whole percents, the others in half percents, tones on the exact figure")
    func tileReadings() {
        let readings = SystemTileReading.readings(for: sample(cpu: 0.2349, memoryUsed: 6_657_199_309))
        #expect(readings.cpu.value == "23")
        #expect(readings.cpu.fraction == 0.23)
        #expect(readings.memory.value == "6.2")
        #expect(readings.memory.total == "8")
        // 6 657 199 309 / 8 GiB = 0.77500…: a multiple of the step.
        #expect(abs((readings.memory.fraction ?? 0) - 0.775) < 1e-9)
        #expect(readings.storage.value == "100")
        #expect(abs((readings.storage.fraction ?? 0) - 0.6) < 1e-9)
        #expect(readings.cpu.tone == .neutral)

        // Rounded for the meter, not for the colour: 69.6 % reads "70" and is not yet busy.
        let almostBusy = SystemTileReading.readings(for: sample(cpu: 0.696)).cpu
        #expect(almostBusy.value == "70")
        #expect(almostBusy.fraction == 0.70)
        #expect(almostBusy.tone == SystemLoadTone.cpu(0.696))
        #expect(SystemTileReading.readings(for: sample(cpu: 0.70)).cpu.tone == SystemLoadTone.cpu(0.70))

        // Nothing known: dashes and empty meters.
        let unknown = SystemTileReading.readings(for: nil)
        #expect(unknown.cpu == .unknown && unknown.memory == .unknown && unknown.storage == .unknown)
        let first = SystemTileReading.readings(for: sample(cpu: nil)).cpu
        #expect(first.value == "—")
        #expect(first.fraction == nil)
    }

    @Test("meter steps: clamped, finite, half a percent")
    func steps() {
        #expect(SystemTileReading.stepped(nil) == nil)
        #expect(SystemTileReading.stepped(.nan) == nil)
        #expect(SystemTileReading.stepped(-1) == 0)
        #expect(SystemTileReading.stepped(7) == 1)
        #expect(abs((SystemTileReading.stepped(0.5012) ?? 0) - 0.5) < 1e-9)
        #expect(abs((SystemTileReading.stepped(0.5038) ?? 0) - 0.505) < 1e-9)
    }

    // MARK: System: who is told

    @Test("a sample that changes the processor figure wakes the processor's reading and nothing else")
    func systemSampleWakesOneLeaf() async {
        let sampler = ScriptedSampler(sample(cpu: 0.20))
        let widget = SystemGlanceWidget(sampler: sampler, interval: .milliseconds(15))
        widget.start()
        widget.setVisible(true)
        #expect(widget.availability == .available)
        #expect(widget.reading(.cpu).value == "20")

        // What the Island's composition reads (IslandController, the board, the tile).
        let composition = ChangeCounter {
            _ = widget.availability
            _ = widget.span
            _ = widget.compactPresence
            _ = widget.expandedHeight(for: .regular)
        }
        let cpu = ChangeCounter { _ = widget.reading(.cpu) }
        let memory = ChangeCounter { _ = widget.reading(.memory) }
        let storage = ChangeCounter { _ = widget.reading(.storage) }
        let exact = ChangeCounter { _ = widget.snapshot }

        sampler.next = sample(cpu: 0.31)
        #expect(await eventually { widget.reading(.cpu).value == "31" })
        await settle(.milliseconds(20))
        #expect(cpu.count == 1)
        #expect(memory.count == 0)
        #expect(storage.count == 0)
        #expect(composition.count == 0)
        // The exact figures did change: the detail view reads those.
        #expect(exact.count == 1)

        widget.stop()
    }

    @Test("samples that display the same wake no reading, however many arrive")
    func equalSamplesWakeNothing() async {
        let sampler = ScriptedSampler(sample(cpu: 0.20))
        let widget = SystemGlanceWidget(sampler: sampler, interval: .milliseconds(10))
        widget.start()
        widget.setVisible(true)
        let tile = ChangeCounter {
            _ = widget.reading(.cpu)
            _ = widget.reading(.memory)
            _ = widget.reading(.storage)
            _ = widget.availability
        }
        let before = sampler.sampleCount
        // 20.3 % still reads "20"; 3 MB more memory moves no half percent of 8 GB.
        sampler.next = sample(cpu: 0.203, memoryUsed: 4 * gigabyte + 3_000_000)
        #expect(await eventually { sampler.sampleCount >= before + 4 })
        await settle(.milliseconds(20))
        #expect(tile.count == 0)
        #expect(widget.snapshot?.cpuUsage == 0.203)

        widget.stop()
    }

    @Test("the first opening changes the availability, once; the figures stay for the next one")
    func availabilityChangesWithVisibilityOnly() async {
        let sampler = ScriptedSampler(sample(cpu: 0.20))
        let widget = SystemGlanceWidget(sampler: sampler, interval: .milliseconds(10))
        widget.start()
        #expect(widget.availability == .loading)
        #expect(!widget.hasReading)
        let composition = ChangeCounter { _ = widget.availability }

        widget.setVisible(true)
        #expect(widget.hasReading)
        sampler.next = sample(cpu: 0.55)
        #expect(await eventually { widget.reading(.cpu).value == "55" })
        await settle(.milliseconds(20))
        #expect(composition.count == 1)

        widget.setVisible(false)
        await settle(.milliseconds(20))
        #expect(widget.availability == .available)
        #expect(widget.reading(.cpu).value == "55", "shown by the first frame of the next opening")
        #expect(composition.count == 1)
        // Not visible: nothing is sampled any more.
        let frozen = sampler.sampleCount
        await settle(.milliseconds(40))
        #expect(sampler.sampleCount == frozen)
    }

    // MARK: Now Playing: who is told

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func playing(at seconds: TimeInterval) -> NowPlayingState {
        NowPlayingState(
            player: .music, status: .playing, track: Tracks.song,
            position: PlaybackPosition(seconds: seconds, measuredAt: now), controlAccess: .granted
        )
    }

    @Test("a position that moves wakes the tile's state, not the Island's composition")
    func positionDoesNotWakeComposition() async {
        let source = FakeNowPlayingSource()
        let widget = NowPlayingWidget(source: source, arbiter: nil)
        widget.start()
        source.emit(playing(at: 10), .trackStarted)
        #expect(widget.availability == .available)
        #expect(widget.span == .full)
        #expect(widget.compactPresence == .prominent)

        let composition = ChangeCounter {
            _ = widget.availability
            _ = widget.span
            _ = widget.compactPresence
            _ = widget.expandedHeight(for: .regular)
        }
        let state = ChangeCounter { _ = widget.state }

        // What the position timer does every two seconds while the tile is on screen.
        source.emit(playing(at: 12))
        source.emit(playing(at: 14))
        await settle(.milliseconds(20))
        #expect(widget.state.position?.seconds(at: now, isPlaying: false, duration: 240) == 14)
        #expect(state.count >= 1)
        #expect(composition.count == 0)

        // Pausing does change the composition: the resting Island gives up the side.
        var paused = playing(at: 14)
        paused.status = .paused
        source.emit(paused)
        await settle(.milliseconds(20))
        #expect(widget.compactPresence == .none)
        #expect(composition.count == 1)

        // And so does the track going away.
        source.emit(.nothing)
        await settle(.milliseconds(20))
        #expect(widget.availability == .empty(message: "Nothing playing"))
        #expect(widget.span == .half)
        #expect(composition.count == 2)

        widget.stop()
    }

    @Test("stopping the widget clears the composition's facts with the state")
    func stopClears() {
        let source = FakeNowPlayingSource()
        let widget = NowPlayingWidget(source: source, arbiter: nil)
        widget.start()
        source.emit(playing(at: 10), .trackStarted)
        #expect(widget.hasTrack && widget.isPlaying)
        widget.stop()
        #expect(!widget.hasTrack && !widget.isPlaying)
        #expect(widget.state == .nothing)
        #expect(widget.compactPresence == .none)
    }
}

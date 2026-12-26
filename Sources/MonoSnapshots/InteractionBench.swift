// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoIsland
import SwiftUI

// `MonoSnapshots --bench [filter] [--json file] [--label name] [--reps n]`:
// what one interaction with a full Island costs, in a real run loop.
// Normally run by scripts/dev/motion.sh, on an optimised build.
//
// SIMULATED: the views, the run loop and the display are real; the hand is
// not. A pointer cannot be synthesised for SwiftUI, so a control is told that
// it is hovered, and the Island stands in a window of the tool, not in its
// panel. The window is almost transparent, lets every click through and never
// takes the keyboard. No permission is used and the pointer is not moved.
//
// Two passes for each case, because a display link running at 120 Hz costs
// processor time itself:
// - "cost": processor time, longest main-thread block, energy, footprint;
// - "frames": with the link: frames and latency.
//
// What "frames" means here: the calls the main thread received from a
// `CADisplayLink`, against the refreshes that passed. A call missed is a
// refresh for which the main thread had no chance to draw. It is NOT the
// number of frames the render server showed: an animation made by a layer
// goes on when the main thread is busy, and this count does not see it.

struct BenchOptions {
    var filter: String?
    var json: String?
    var label = "this build"
    var repetitions = 20

    init(_ arguments: [String]) {
        var rest = arguments[...]
        while let argument = rest.popFirst() {
            switch argument {
            case "--json": json = rest.popFirst()
            case "--label": label = rest.popFirst() ?? label
            case "--reps": repetitions = max(2, rest.popFirst().flatMap(Int.init) ?? repetitions)
            default: filter = argument
            }
        }
    }
}

/// One kind of change, repeated. Raw values: the summary is made from them.
struct BenchSeries: Codable {
    var name: String
    var windowMilliseconds: Double
    var processorMilliseconds: [Double] = []
    var longestBlockMilliseconds: [Double] = []
    var energyMillijoules: [Double] = []
    var blockMegaInstructions: [Double] = []
    /// The first stretches of each change, in order.
    var firstBlocks: [[Double]] = []
    var totalMegaInstructions: [Double] = []
    var framesReceived: [Int] = []
    var framesExpected: [Int] = []
    var latencyMilliseconds: [Double] = []
}

struct BenchCaseResult: Codable {
    var name: String
    var footprintBeforeMegabytes: Double
    var footprintAfterMegabytes: Double
    /// Changes made between the two readings of the footprint.
    var changes: Int
    /// False when too many measures had to be thrown away: not valid.
    var wasVisible: Bool
    /// Rounds thrown away and made again: the window was covered, the display
    /// asleep, or the pointer of the person at work came over it.
    var discarded: Int
    /// Of these, the rounds a pointer came into.
    var discardedForPointer: Int
    var series: [BenchSeries]
}

struct BenchReport: Codable {
    var kind = "simulated: real run loop and display, no hand"
    var label: String
    var date: String
    var isOptimised: Bool
    var system: String
    var displayMaximumFramesPerSecond: Int
    var isLowPowerMode: Bool
    var reducesMotion: Bool
    var loadBefore: [Double]
    var loadAfter: [Double]
    var isEnergyUsable: Bool
    var cases: [BenchCaseResult]
}

@MainActor
enum InteractionBench {
    static func run(_ arguments: [String]) -> Never {
        let options = BenchOptions(arguments)
        NSApplication.shared.setActivationPolicy(.accessory)
        Task { @MainActor in
            let report = await measure(options)
            print(BenchTable.text(report))
            if let path = options.json {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                do {
                    try encoder.encode(report).write(to: URL(fileURLWithPath: path))
                } catch {
                    print("could not write \(path): \(error.localizedDescription)")
                    exit(1)
                }
            }
            exit(report.cases.isEmpty ? 1 : 0)
        }
        NSApplication.shared.run()
        exit(0)
    }

    private static func measure(_ options: BenchOptions) async -> BenchReport {
        let loadBefore = BenchProbe.loadAverage()
        var results: [BenchCaseResult] = []
        for one in BenchCase.all where options.filter.map({ one.name.contains($0) }) ?? true {
            FileHandle.standardError.write(Data("  \(options.label): \(one.name)\n".utf8))
            results.append(await measure(one, repetitions: options.repetitions))
        }
        return BenchReport(
            label: options.label, date: ISO8601DateFormatter().string(from: Date()),
            isOptimised: !_isDebugAssertConfiguration(),
            system: ProcessInfo.processInfo.operatingSystemVersionString,
            displayMaximumFramesPerSecond: NSScreen.main?.maximumFramesPerSecond ?? 0,
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            reducesMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            loadBefore: loadBefore, loadAfter: BenchProbe.loadAverage(),
            isEnergyUsable: results.contains { $0.series.contains { $0.energyMillijoules.contains { $0 > 0 } } },
            cases: results
        )
    }

    private static func measure(_ one: BenchCase, repetitions: Int) async -> BenchCaseResult {
        let stage = BenchStage(one)
        await pause(2_000)
        await one.prepare(stage)
        await pause(600)
        // The first round builds what the others find built: not counted.
        for step in one.steps {
            step.change(stage)
            await pause(step.window)
        }

        var series = one.steps.map { BenchSeries(name: $0.name, windowMilliseconds: Double($0.window)) }
        let footprintBefore = BenchProbe.usage().footprint
        let loop = BenchRunLoop()
        var discarded = 0, forPointer = 0, changes = 0
        let patience = max(10, repetitions * 2)
        func discard() {
            discarded += 1
            if stage.hasPointer { forPointer += 1 }
        }
        // A round holds every step once, in order; it is made again whole.
        func round(_ body: (Int, BenchStep) async -> Void) async {
            for (index, step) in one.steps.enumerated() {
                await body(index, step)
                changes += 1
                if let folder = ProcessInfo.processInfo.environment["MONO_BENCH_LOG"] {
                    FileHandle.standardError.write(Data("    \(step.name): \(stage.describe(into: folder))\n".utf8))
                }
            }
        }
        var kept = 0
        while kept < repetitions, discarded <= patience {
            var measures: [(processor: Double, energy: Double, block: Double, work: Double, blocks: [Double], total: Double)] = []
            await calm(stage)
            var isValid = stage.isUndisturbed
            await round { _, step in
                loop.begin()
                let before = BenchProbe.usage(), workBefore = BenchProbe.megaInstructions()
                step.change(stage)
                await pause(step.window)
                let after = BenchProbe.usage()
                measures.append((after.processor - before.processor, after.energy - before.energy, loop.longestBlock * 1_000, loop.heaviestBlock, loop.blocks, BenchProbe.megaInstructions() - workBefore))
                isValid = isValid && stage.isUndisturbed
            }
            guard isValid else { discard(); continue }
            kept += 1
            for (index, measure) in measures.enumerated() {
                series[index].processorMilliseconds.append(measure.processor)
                series[index].energyMillijoules.append(measure.energy)
                series[index].longestBlockMilliseconds.append(measure.block)
                series[index].blockMegaInstructions.append(measure.work)
                series[index].firstBlocks.append(measure.blocks)
                series[index].totalMegaInstructions.append(measure.total)
            }
        }
        let changesOfFirstPass = changes
        let footprintAfter = BenchProbe.usage().footprint

        let frames = BenchFrames(view: stage.view)
        await pause(300)
        kept = 0
        let wanted = max(2, repetitions / 2)
        while kept < wanted, discarded <= patience {
            var measures: [(received: Int, expected: Int, latency: Double?)] = []
            await calm(stage)
            var isValid = stage.isUndisturbed
            await round { _, step in
                loop.begin()
                frames.begin()
                let start = CACurrentMediaTime()
                step.change(stage)
                await pause(step.window)
                let count = frames.count(from: start, to: CACurrentMediaTime())
                let shown = loop.firstCommit.flatMap { frames.firstFrame(after: $0) }
                measures.append((count.received, count.expected, step.isWatch ? nil : shown.map { ($0 - start) * 1_000 }))
                isValid = isValid && stage.isUndisturbed
            }
            guard isValid else { discard(); continue }
            kept += 1
            for (index, measure) in measures.enumerated() {
                series[index].framesReceived.append(measure.received)
                series[index].framesExpected.append(measure.expected)
                if let latency = measure.latency { series[index].latencyMilliseconds.append(latency) }
            }
        }
        frames.stop()
        loop.stop()
        stage.close()
        await pause(300)
        return BenchCaseResult(
            name: one.name, footprintBeforeMegabytes: footprintBefore, footprintAfterMegabytes: footprintAfter,
            changes: changesOfFirstPass, wasVisible: discarded <= patience, discarded: discarded, discardedForPointer: forPointer, series: series
        )
    }

    /// Waits, a minute at most, until nothing covers the stage and no pointer
    /// has been over it for a moment.
    private static func calm(_ stage: BenchStage) async {
        for _ in 0..<100 {
            stage.beginRound()
            if stage.isUndisturbed {
                guard stage.wasDisturbed else { return }
                await pause(600)
                if stage.isUndisturbed { stage.wasDisturbed = false; return }
            } else {
                stage.wasDisturbed = true
                await pause(600)
            }
        }
    }

    private static func pause(_ milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds), tolerance: .zero)
    }
}

// MARK: - The table of one run

enum BenchTable {
    static func text(_ report: BenchReport) -> String {
        var lines = [
            "\(report.label): \(report.isOptimised ? "optimised" : "NOT OPTIMISED"), \(report.system), "
                + "\(report.displayMaximumFramesPerSecond) Hz, load \(report.loadBefore[0]) to \(report.loadAfter[0]). SIMULATED.",
            column("change", 26) + ["cpu ms (min-max)", "block ms", "energy mJ", "frames", "latency ms"].map { column($0, 20) }.joined(),
        ]
        for one in report.cases {
            for series in one.series {
                let received = series.framesReceived.reduce(0, +), expected = series.framesExpected.reduce(0, +)
                lines.append(column(series.name, 26) + [
                    spread(series.processorMilliseconds), spread(series.longestBlockMilliseconds),
                    report.isEnergyUsable ? spread(series.energyMillijoules) : "not usable",
                    "\(received)/\(expected)", spread(series.latencyMilliseconds),
                ].map { column($0, 20) }.joined() + (one.wasVisible ? "" : "  NOT VALID: disturbed too often"))
            }
            lines.append(column("", 26) + String(
                format: "footprint %.1f to %.1f MB over %d changes, %d round(s) made again",
                one.footprintBeforeMegabytes, one.footprintAfterMegabytes, one.changes, one.discarded
            ))
        }
        return lines.joined(separator: "\n")
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted(), middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    private static func spread(_ values: [Double]) -> String {
        guard let low = values.min(), let high = values.max() else { return "none" }
        return String(format: "%.1f (%.1f-%.1f)", median(values), low, high)
    }

    private static func column(_ text: String, _ width: Int) -> String {
        text.padding(toLength: max(width, text.count + 1), withPad: " ", startingAt: 0)
    }
}

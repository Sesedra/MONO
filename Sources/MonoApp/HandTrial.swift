// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Darwin

/// `mono://diagnostics/hand?seconds=60`: what the Island costs while a person
/// uses it, in the measurement copy only (scripts/dev/hand.sh).
///
/// Figures and nothing else: processor time, energy, memory, and how long the
/// main thread kept the display waiting. Not where the pointer was, what was
/// clicked, or which application was in front.
///
/// The recorder adds next to nothing: it looks at the clock when the run loop
/// wakes and when it waits again, and reads the kernel's account once a
/// second. No display link: it would hold the display at its highest rate and
/// cost more than what is measured. So a "missed refresh" is one that went by
/// while the main thread was busy. What the render server really showed is
/// not known to a process.
struct HandTrialFigures: Equatable {
    static let secondsRange = 5...300
    static let defaultSeconds = 60

    var seconds = 0.0
    var refreshesPerSecond = 60
    var processorMilliseconds = 0.0
    /// Processor share of each second, in percent of one core.
    var shares: [Double] = []
    var energyMillijoules = 0.0
    var footprintBefore = 0.0
    var footprintAfter = 0.0
    var longestBlock = 0.0
    /// Stretches of the main thread longer than one refresh.
    var longBlocks = 0
    var missedRefreshes = 0

    /// A stretch of `duration` seconds without a return to the run loop's wait.
    mutating func note(block duration: Double) {
        longestBlock = max(longestBlock, duration)
        let refreshes = Int((duration * Double(refreshesPerSecond)).rounded(.down))
        guard refreshes > 0 else { return }
        longBlocks += 1
        missedRefreshes += refreshes
    }

    var line: String {
        func text(_ value: Double, _ digits: Int = 1) -> String { String(format: "%.\(digits)f", value) }
        let mean = seconds > 0 ? processorMilliseconds / seconds / 10 : 0
        return "hand trial: \(text(seconds, 0)) s at \(refreshesPerSecond) Hz; "
            + "processor \(text(processorMilliseconds, 0)) ms, mean \(text(mean, 2)) %, highest second \(text(shares.max() ?? 0)) %; "
            + "main thread longest \(text(longestBlock * 1_000)) ms, \(longBlocks) longer than a refresh, "
            + "\(missedRefreshes) refreshes missed of \(Int(seconds * Double(refreshesPerSecond))); "
            + "energy \(energyMillijoules > 0 ? text(energyMillijoules, 0) + " mJ" : "not given"); "
            + "footprint \(text(footprintBefore)) to \(text(footprintAfter)) MB"
    }
}

@MainActor
enum HandTrial {
    private static var isRunning = false

    /// `nil` when a trial is under way already.
    static func record(seconds: Int) async -> HandTrialFigures? {
        guard !isRunning else { return nil }
        isRunning = true
        defer { isRunning = false }

        let watch = HandTrialWatch(refreshesPerSecond: islandScreen?.maximumFramesPerSecond ?? 60)
        let first = usage(), start = CACurrentMediaTime()
        var last = first, lastTime = start
        for _ in 0..<seconds {
            try? await Task.sleep(for: .seconds(1))
            let now = usage(), time = CACurrentMediaTime()
            watch.figures.shares.append((now.processor - last.processor) / max(time - lastTime, 0.001) / 10)
            last = now
            lastTime = time
        }
        watch.stop()
        var figures = watch.figures
        figures.seconds = lastTime - start
        figures.processorMilliseconds = last.processor - first.processor
        figures.energyMillijoules = last.energy - first.energy
        figures.footprintBefore = first.footprint
        figures.footprintAfter = last.footprint
        return figures
    }

    /// The Island is the highest of MONO's windows. (No application: a test.)
    private static var islandScreen: NSScreen? {
        (NSApp?.windows ?? []).filter(\.isVisible).max { $0.level.rawValue < $1.level.rawValue }?.screen ?? .main
    }

    private static func usage() -> (processor: Double, energy: Double, footprint: Double) {
        var info = rusage_info_v6()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0) }
        }
        let processor = Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e6
        guard status == 0 else { return (processor, 0, 0) }
        return (processor, Double(info.ri_energy_nj) / 1e6, Double(info.ri_phys_footprint) / 1_048_576)
    }
}

@MainActor
private final class HandTrialWatch {
    var figures = HandTrialFigures()
    private var busySince: CFTimeInterval?
    private var observer: CFRunLoopObserver?

    init(refreshesPerSecond: Int) {
        figures.refreshesPerSecond = max(refreshesPerSecond, 1)
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        // Last of all: Core Animation commits in an observer of the same moment.
        observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, .max) { [weak self] _, activity in
            // An observer of the main run loop is called on the main thread.
            MainActor.assumeIsolated { self?.note(activity) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    private func note(_ activity: CFRunLoopActivity) {
        let now = CACurrentMediaTime()
        if activity == .afterWaiting {
            busySince = now
        } else if let since = busySince {
            figures.note(block: now - since)
            busySince = nil
        }
    }

    func stop() {
        if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        observer = nil
    }
}

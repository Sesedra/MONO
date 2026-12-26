// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Darwin

/// What the kernel accounts to this process. No privilege.
enum BenchProbe {
    struct Usage {
        /// Milliseconds, all threads.
        var processor = 0.0
        /// Millijoules, as the kernel estimates them. 0 when it does not.
        var energy = 0.0
        /// Megabytes: the "Memory" of Activity Monitor.
        var footprint = 0.0
    }

    static func usage() -> Usage {
        var info = rusage_info_v6()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0)
            }
        }
        var usage = Usage()
        usage.processor = Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e6
        guard status == 0 else { return usage }
        usage.energy = Double(info.ri_energy_nj) / 1e6
        usage.footprint = Double(info.ri_phys_footprint) / 1_048_576
        return usage
    }

    /// Millions of instructions retired by this process, all threads. Unlike
    /// a time, it hardly depends on what else the Mac does.
    static func megaInstructions() -> Double {
        var info = rusage_info_v6()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0) }
        }
        return status == 0 ? Double(info.ri_instructions) / 1e6 : 0
    }

    static func loadAverage() -> [Double] {
        var values = [Double](repeating: 0, count: 3)
        getloadavg(&values, 3)
        return values.map { ($0 * 100).rounded() / 100 }
    }
}

/// Watches the main run loop: how long it stays away from its wait, and when
/// a change has been handed to Core Animation (which commits just before the
/// wait, in an observer of order 2 000 000).
@MainActor
final class BenchRunLoop {
    private(set) var longestBlock: CFTimeInterval = 0
    private(set) var firstCommit: CFTimeInterval?
    /// The heaviest stretch, in millions of instructions.
    private(set) var heaviestBlock = 0.0
    private(set) var blocks: [Double] = []
    private var instructionsAtStart = 0.0
    private var busySince: CFTimeInterval?
    private var observers: [CFRunLoopObserver] = []

    init() {
        observe(.afterWaiting, order: .min) { $0.busySince = CACurrentMediaTime(); $0.instructionsAtStart = BenchProbe.megaInstructions() }
        observe(.beforeWaiting, order: .max) { loop in
            let now = CACurrentMediaTime()
            if let since = loop.busySince {
                loop.longestBlock = max(loop.longestBlock, now - since)
                let work = BenchProbe.megaInstructions() - loop.instructionsAtStart
                loop.heaviestBlock = max(loop.heaviestBlock, work)
                if loop.blocks.count < 12 { loop.blocks.append(work) }
            }
            loop.busySince = nil
            if loop.firstCommit == nil { loop.firstCommit = now }
        }
    }

    /// Called from the main thread, which is busy from now on.
    func begin() {
        longestBlock = 0
        heaviestBlock = 0
        blocks = []
        instructionsAtStart = BenchProbe.megaInstructions()
        firstCommit = nil
        busySince = CACurrentMediaTime()
    }

    func stop() {
        for observer in observers { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        observers = []
    }

    private func observe(_ activity: CFRunLoopActivity, order: CFIndex, _ body: @escaping @MainActor (BenchRunLoop) -> Void) {
        let observer = CFRunLoopObserverCreateWithHandler(nil, activity.rawValue, true, order) { [weak self] _, _ in
            // An observer of the main run loop is called on the main thread.
            MainActor.assumeIsolated { if let self { body(self) } }
        }
        guard let observer else { return }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        observers.append(observer)
    }
}

/// The main thread's chances to draw, one per refresh of the window's display.
@MainActor
final class BenchFrames: NSObject {
    private var link: CADisplayLink?
    /// When each refresh the main thread was told of begins, and when what is
    /// drawn for it is shown.
    private var calls: [(refresh: CFTimeInterval, shown: CFTimeInterval)] = []
    private let period: CFTimeInterval

    init(view: NSView) {
        let rate = view.window?.screen?.maximumFramesPerSecond ?? 60
        period = 1 / Double(max(rate, 1))
        super.init()
        let link = view.displayLink(target: self, selector: #selector(tick))
        // The bench asks for every refresh, to count them. MONO does not.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: Float(rate), maximum: Float(rate), preferred: Float(rate))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) { calls.append((link.timestamp, link.targetTimestamp)) }

    func begin() { calls.removeAll(keepingCapacity: true) }

    func count(from start: CFTimeInterval, to end: CFTimeInterval) -> (received: Int, expected: Int) {
        let expected = Int(((end - start) / period).rounded(.down))
        // A late call keeps the refresh it was made for: counted once each.
        let refreshes = Set(calls.filter { $0.refresh >= start - period }.map { Int(($0.refresh / period).rounded()) })
        return (min(refreshes.count, expected), expected)
    }

    func firstFrame(after commit: CFTimeInterval) -> CFTimeInterval? {
        calls.first { $0.shown > commit }?.shown
    }

    func stop() {
        link?.invalidate()
        link = nil
    }
}

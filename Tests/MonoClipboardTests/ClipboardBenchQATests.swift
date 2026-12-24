// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCore
import Testing
@testable import MonoClipboard

// QA, iteration 02. Micro-benchmarks, without the application.
//
//     MONO_BENCH=1 scripts/test.sh -j 3 --filter BenchQATests 2>&1 | grep BENCH
//
// They run only when MONO_BENCH=1, print one line each, and assert nothing
// about speed: a test build is unoptimised and the machine is shared. The
// figures are orders of magnitude, to be read with the conditions noted in
// the project's measurements.

enum QABench {
    static var isEnabled: Bool { ProcessInfo.processInfo.environment["MONO_BENCH"] == "1" }

    static func nanoseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1e9 + Double(duration.components.attoseconds) / 1e9
    }

    static func report(_ name: String, _ samples: [Duration]) {
        let sorted = samples.map(nanoseconds).sorted()
        guard !sorted.isEmpty else { return }
        func pick(_ fraction: Double) -> Double { sorted[min(sorted.count - 1, Int(Double(sorted.count) * fraction))] }
        func text(_ ns: Double) -> String {
            ns >= 1e6 ? String(format: "%.2f ms", ns / 1e6) : ns >= 1e3 ? String(format: "%.2f µs", ns / 1e3) : String(format: "%.0f ns", ns)
        }
        let mean = sorted.reduce(0, +) / Double(sorted.count)
        print("BENCH \(name): mean \(text(mean)), p50 \(text(pick(0.5))), p95 \(text(pick(0.95))), max \(text(sorted.last!)) (n=\(sorted.count))")
    }
}

@MainActor
@Suite("QA · Clipboard micro-benchmarks", .enabled(if: QABench.isEnabled), .serialized)
struct ClipboardBenchQATests {
    @Test("one poll tick when nothing changed: real change count on a private pasteboard, real idle probe")
    func pollTick() {
        // A private, uniquely named pasteboard: never the user's clipboard.
        let private_ = NSPasteboard(name: NSPasteboard.Name("studio.sedra.mono.qa.bench.\(UUID().uuidString)"))
        defer { private_.releaseGlobally() }
        let scheduler = ManualScheduler()
        let monitor = ClipboardMonitor(
            pasteboard: SystemPasteboard(private_), scheduler: scheduler,
            secondsSinceUserInput: { ClipboardSystemProbe.secondsSinceUserInput() }
        )
        var changes = 0
        monitor.onChange = { changes += 1 }
        monitor.start(adoptCurrentContent: true)
        let clock = ContinuousClock()
        var samples: [Duration] = []
        for _ in 0..<50 {
            samples.append(clock.measure { for _ in 0..<1_000 { scheduler.tick() } } / 1_000)
        }
        monitor.stop()
        #expect(changes == 0)
        QABench.report("clipboard poll tick, nothing changed (per tick, real NSPasteboard.changeCount + idle probe)", samples)

        // The same with a fake pasteboard: the cost of MONO's own code alone.
        let harnessScheduler = ManualScheduler()
        let fake = ClipboardMonitor(pasteboard: FakePasteboard(), scheduler: harnessScheduler, secondsSinceUserInput: { 0 })
        fake.start(adoptCurrentContent: true)
        var own: [Duration] = []
        for _ in 0..<50 {
            own.append(clock.measure { for _ in 0..<1_000 { harnessScheduler.tick() } } / 1_000)
        }
        fake.stop()
        QABench.report("clipboard poll tick, MONO's code alone (fake pasteboard)", own)
    }

    @Test("one capture, from the tick that notices it to the item being stored and announced")
    func capture() async throws {
        let harness = ClipboardHarness()
        try await harness.start()
        let clock = ContinuousClock()
        var text: [Duration] = []
        for index in 0..<300 {
            harness.pasteboard.copy("Benchmark note number \(index): the quick brown fox jumps over the lazy dog, twice. " + String(repeating: "lorem ipsum ", count: 12))
            let start = clock.now
            await harness.tick()
            text.append(clock.now - start)
        }
        QABench.report("clipboard capture, 250-character text (read, filters, insert, prune, summary, event)", text)

        var reads: [Duration] = []
        let policy = harness.settings.capturePolicy
        for _ in 0..<300 {
            reads.append(clock.measure { _ = PasteboardReader.read(harness.pasteboard, policy: policy, frontmostApp: nil) })
        }
        QABench.report("clipboard capture, main-thread part only (read + privacy filters)", reads)

        var large: [Duration] = []
        let big = String(repeating: "A line of ordinary prose with a few numbers 12345 and a URL https://example.com/path.\n", count: 6_000)
        #expect(big.utf8.count > 500_000 && big.utf8.count <= 512 * 1024)
        for _ in 0..<10 {
            large.append(clock.measure { _ = SensitiveContentDetector.reason(for: big) })
        }
        QABench.report("secret detection on a 510 KB text (main thread)", large)

        var images: [Duration] = []
        for seed in 1...20 {
            harness.pasteboard.put([PasteboardTypeName.png: TestImage.data(width: 640, height: 400, seed: UInt8(seed))])
            let start = clock.now
            await harness.tick()
            images.append(clock.now - start)
        }
        QABench.report("clipboard capture, 640×400 PNG (with thumbnail)", images)
        await harness.stop()
    }

    @Test("search and first page at 100, 1 000 and 10 000 items", arguments: [100, 1_000, 10_000])
    func search(count: Int) async throws {
        let directory = TemporaryDirectory()
        let store = try await ClipboardStore(directory: directory.url)
        var random = QARandom(seed: UInt64(count))
        let words = ["meeting", "invoice", "project", "design", "review", "budget", "client", "release", "island", "clipboard",
                     "réunion", "facture", "notes", "draft", "final", "address", "phone", "order", "ticket", "summary"]
        let clock = ContinuousClock()
        let seeding = clock.now
        for index in 0..<count {
            let length = 4 + Int(random.next() % 30)
            let text = (0..<length).map { _ in words[Int(random.next() % 20)] }.joined(separator: " ") + " #\(index)"
            _ = try await store.insert(ClipboardContent(kind: .text, body: .text(text)), at: Date(timeIntervalSince1970: 1_800_000_000 + Double(index)))
        }
        let seeded = clock.now - seeding
        print("BENCH clipboard seed \(count) items: \(String(format: "%.2f", QABench.nanoseconds(seeded) / 1e9)) s (\(String(format: "%.2f", QABench.nanoseconds(seeded) / 1e6 / Double(count))) ms each)")

        var first: [Duration] = []
        for _ in 0..<100 {
            let start = clock.now
            _ = try await store.page(limit: 50)
            first.append(clock.now - start)
        }
        QABench.report("clipboard first page (50 rows) at \(count) items", first)

        let queries = ["me", "inv", "proj", "release island", "réu", "fac no", "#\(count / 2)", "zzz", "cli bud ord", "s"]
        var search: [Duration] = []
        for round in 0..<30 {
            let query = queries[round % queries.count]
            let start = clock.now
            _ = try await store.page(ClipboardQuery(text: query), limit: 50)
            search.append(clock.now - start)
        }
        QABench.report("clipboard search (10 queries × 3) at \(count) items", search)
        await store.close()
    }
}

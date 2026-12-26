// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
@testable import MonoApp
import Testing

// Evidence class: simulated. The recorder's arithmetic and its gate; that a
// real use is well measured needs a person.
@Suite("Hand trial")
struct HandTrialTests {
    private func parse(_ text: String) -> MonoURLCommand? { URL(string: text).flatMap(MonoURLCommand.parse) }

    @Test("a stretch shorter than a refresh misses nothing; a longer one misses each whole refresh it covers")
    func missedRefreshes() {
        var figures = HandTrialFigures()
        figures.refreshesPerSecond = 120
        figures.note(block: 0.008)
        #expect(figures.longBlocks == 0 && figures.missedRefreshes == 0)
        figures.note(block: 0.030)
        #expect(figures.longBlocks == 1 && figures.missedRefreshes == 3)
        #expect(figures.longestBlock == 0.030)
        // The same stretch on a 60 Hz display.
        figures.refreshesPerSecond = 60
        figures.note(block: 0.030)
        #expect(figures.missedRefreshes == 4)
    }

    @Test("the line holds figures, and says when energy is not given")
    func line() {
        var figures = HandTrialFigures()
        figures.seconds = 60
        figures.refreshesPerSecond = 120
        figures.processorMilliseconds = 1_200
        figures.shares = [1, 14.4, 0]
        #expect(figures.line.contains("mean 2.00 %, highest second 14.4 %"))
        #expect(figures.line.contains("0 refreshes missed of 7200"))
        #expect(figures.line.contains("energy not given"))
        figures.energyMillijoules = 950
        #expect(figures.line.contains("energy 950 mJ"))
    }

    @Test("only a copy launched for automation obeys, and the duration is clamped")
    func gate() {
        #expect(parse("mono://diagnostics/hand") == .handDiagnostics(seconds: 60))
        #expect(parse("mono://diagnostics/exercise") == .exercise(sleeps: false))
        #expect(parse("mono://diagnostics/exercise?sleep=1") == .exercise(sleeps: true))
        #expect(MonoURLCommand.exercise(sleeps: true).isMeasurement)
        #expect(parse("mono://diagnostics/hand?seconds=99999") == .handDiagnostics(seconds: 300))
        #expect(parse("mono://diagnostics/hand?seconds=-4") == .handDiagnostics(seconds: 5))
        #expect(parse("mono://diagnostics/hand?seconds=x") == .handDiagnostics(seconds: 60))
        #expect(parse("mono://diagnostics/hand")?.isMeasurement == true)
    }

    @MainActor
    @Test("a trial ends, and two never run together")
    func oneAtATime() async {
        async let first = HandTrial.record(seconds: 1)
        try? await Task.sleep(for: .milliseconds(200))
        #expect(await HandTrial.record(seconds: 1) == nil)
        let figures = await first
        #expect((figures?.seconds ?? 0) >= 1)
        #expect(figures?.shares.count == 1)
    }
}

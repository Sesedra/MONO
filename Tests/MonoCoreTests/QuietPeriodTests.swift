// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoCore
import Testing

@Suite struct QuietPeriodTests {
    @Test func oneReasonSuspendsOnceAndResumesOnce() {
        var quiet = QuietPeriod()
        let answer1 = quiet.begin(.systemSleep)
        #expect(answer1)
        let answer2 = quiet.begin(.systemSleep)
        #expect(!answer2)
        let answer3 = quiet.end(.systemSleep)
        #expect(answer3)
        let answer4 = quiet.end(.systemSleep)
        #expect(!answer4)
        #expect(!quiet.isQuiet)
    }

    @Test("a Mac that wakes on another user's session stays quiet here")
    func overlappingReasons() {
        var quiet = QuietPeriod()
        let answer5 = quiet.begin(.anotherSession)
        #expect(answer5)
        let answer6 = quiet.begin(.systemSleep)
        #expect(!answer6)
        let answer7 = quiet.end(.systemSleep)
        #expect(!answer7)
        #expect(quiet.isQuiet)
        let answer8 = quiet.end(.anotherSession)
        #expect(answer8)
    }
}

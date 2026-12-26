// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import Testing
@testable import MonoDesignSystem
@testable import MonoIsland

@MainActor
@Suite("The coin and the music bar in layers")
struct LayerMotionWidgetTests {
    private func coin(side: CoinWidget.Side? = nil) -> (CoinView, NSWindow) {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 136, height: 114), styleMask: .borderless, backing: .buffered, defer: true
        )
        window.isReleasedWhenClosed = false
        let view = CoinView(side: side, tosses: 0)
        view.frame = CGRect(x: 0, y: 0, width: 136, height: 114)
        window.contentView?.addSubview(view)
        view.layoutSubtreeIfNeeded()
        return (view, window)
    }

    @Test("the flight is SwiftUI's spring: it leaves at 0, passes 1 a little, and has settled when it is cut")
    func flight() {
        #expect(CoinFlight.progress(at: 0) == 0)
        let peak = (0...130).map { CoinFlight.progress(at: Double($0) / 100) }.max() ?? 0
        #expect(peak > 1.01 && peak < 1.05)
        let end = CoinFlight.progress(at: CoinFlight.duration)
        let last = CoinFlight(progress: end, departure: nil, landing: .never)
        #expect(last.side == .never && last.height > 0.999)
        #expect(CoinFlight.jump(at: 0.5) == 1 && CoinFlight.jump(at: 1.02) < 1e-9)
    }

    @Test("a toss is played once by layers; at rest there is no animation")
    func toss() {
        let (view, window) = coin()
        defer { window.close() }
        #expect(!view.isFlying)
        view.show(.now, tosses: 1)
        #expect(view.isFlying && view.side == .now)
        // The same answer twice is still a toss.
        view.show(.now, tosses: 2)
        #expect(view.isFlying)
        // The page is left: the coin forgets, and nothing flies.
        view.show(nil, tosses: 2)
        #expect(!view.isFlying && view.side == nil)
    }

    @Test("Reduce Motion, or no window: the answer is simply there")
    func still() {
        let (view, window) = coin()
        defer { window.close() }
        view.reduceMotion = true
        view.show(.never, tosses: 1)
        #expect(!view.isFlying && view.side == .never)
        let alone = CoinView(side: nil, tosses: 0)
        alone.show(.now, tosses: 1)
        #expect(!alone.isFlying)
    }

    @Test("the clock of a track agrees with its position, and exists only while it plays")
    func progressClock() throws {
        let measured = Date(timeIntervalSinceReferenceDate: 1000)
        var state = NowPlayingState(
            player: .music, status: .playing,
            track: NowPlayingTrack(identity: "a", title: "A", artist: nil, album: nil, duration: 200),
            position: PlaybackPosition(seconds: 30, measuredAt: measured), controlAccess: .granted
        )
        let clock = try #require(state.progressClock)
        for later in [0.0, 10, 90, 400] {
            let date = measured.addingTimeInterval(later)
            #expect(abs(clock.fraction(at: date) - (try #require(state.progress(at: date)))) < 1e-9)
        }
        state.status = .paused
        #expect(state.progressClock == nil)
        state.status = .playing
        state.position = nil
        #expect(state.progressClock == nil)
    }
}

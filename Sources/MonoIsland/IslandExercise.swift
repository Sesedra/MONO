// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore

/// One round of ordinary use, without a hand: for the endurance run of a
/// measurement copy (`mono://diagnostics/exercise`, scripts/dev/endurance.sh).
/// It presses what a person presses, through the same functions, and leaves
/// the Island at rest.
extension IslandController {
    /// - Parameter sleeps: also what the system's notifications do when the
    ///   Mac sleeps, wakes, and when displays change. Simulated: nothing sleeps.
    /// - Parameter pace: 0.25 plays it four times faster.
    public func exercise(sleeps: Bool, pace: Double = 1) async {
        func wait(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(Double(milliseconds) * pace)) }
        guard !machine.state.isOpen else { return }
        // Opened, changed its mind on the way, opened again.
        open()
        await wait(120)
        close()
        await wait(120)
        open()
        await wait(900)

        let player = startedWidgets.compactMap { $0 as? NowPlayingWidget }.first
        let coin = startedWidgets.compactMap { $0 as? CoinWidget }.first
        if player?.showsLyrics == false { player?.toggleLyrics() }
        // Everything at once: words that follow, a coin in the air, pages turning.
        for page in Array(0..<model.pager.count) + [0] {
            coin?.toss()
            showPage(page)
            await wait(450)
        }
        for widget in startedWidgets where widget.availability.isAvailable {
            model.onSelectDetail?(widget.id)
            await wait(250)
            model.onSelectDetail?(nil)
            await wait(150)
        }
        if player?.showsLyrics == true { player?.toggleLyrics() }
        if sleeps {
            systemWillSleep()
            await wait(300)
            systemDidWake()
            displaysDidChange()
            await wait(300)
            open()
            await wait(700)
        }
        close()
        await wait(1_200)
    }

    /// What is left at rest, as counts. All of it must stay where it was.
    var census: String {
        "widgets started \(startedWidgets.count), awake \(visibleWidgets.count), layers \(Self.layers(of: panel?.contentView?.layer))"
    }

    private static func layers(of layer: CALayer?) -> Int {
        guard let layer else { return 0 }
        return 1 + (layer.sublayers ?? []).reduce(0) { $0 + layers(of: $1) }
    }
}

public extension IslandHandle {
    /// See `IslandController.exercise`. `nil` when the Island is off.
    func exercise(sleeps: Bool) async -> String? {
        guard let controller else { return nil }
        await controller.exercise(sleeps: sleeps)
        return controller.census
    }
}

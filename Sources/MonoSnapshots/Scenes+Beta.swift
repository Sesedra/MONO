// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoApp
import MonoCore
import MonoDesignSystem
import MonoIsland
import MonoUpdates
import Observation
import SwiftUI

// Scenes for the public beta: the update pane in every phase and with every
// problem, and the welcome tour in the states the plain scenes do not reach.
// Versions, dates and notes are invented for the drawing.
extension SnapshotScenes {
    static var beta: [SnapshotScene] { updatePhases + tour }

    private static let offer = UpdateOffer(
        version: "0.5.0-beta.2", build: "2", publishedAt: Date(timeIntervalSince1970: 1_800_000_000),
        notes: """
        ## Example notes
        Text written for this **render**. It is not the notes of a real version.

        - A bullet with `code` and a [link](https://example.com)
        - A longer bullet, to see how a sentence that does not fit on one line of the pane goes on to the next one

        ### A second heading
        A paragraph after it.
        """,
        bytes: 14_200_000, isBeta: true
    )

    private static var updatePhases: [SnapshotScene] {
        var phases: [(String, UpdatePhase, Bool)] = [
            ("off", .idle, false), ("idle", .idle, true), ("checking", .checking, true), ("up-to-date", .upToDate, true),
            ("available", .available(offer), true),
            ("available-no-notes", .available(UpdateOffer(version: "0.6.0", build: "9")), true),
            ("downloading", .downloading(offer, progress: 0.42), true),
            ("downloading-unknown", .downloading(offer, progress: nil), true),
            ("preparing", .preparing(offer, progress: 0.7), true), ("ready", .ready(offer), true),
            ("installing", .installing(offer), true),
        ]
        phases += UpdateProblem.allCases.map { problem in
            let beforeOffer = problem == .offline || problem == .lowData || problem == .feedUnreadable
            return ("failed-\(problem.rawValue)", .failed(problem, beforeOffer ? nil : offer), true)
        }
        return phases.map { name, phase, isAllowed in
            SnapshotScene("beta-update-\(name)", size: CGSize(width: 620, height: 800), settle: 0.8) {
                UpdateCenterPreview(updates: SnapshotUpdates(phase, isAllowed: isAllowed))
            }
        }
    }

    private static var tour: [SnapshotScene] {
        [
            SnapshotScene("beta-tour-home-menubar", settle: 0.8) {
                OnboardingPreview(services: SnapshotApp(mode: .menuBarOnly).services, step: 1)
            },
            SnapshotScene("beta-tour-connections-on", settle: 1) {
                let services = SnapshotApp().services
                services.connectedConsent.allow(ConnectedCatalog.weather)
                services.connectedConsent.allow(ConnectedCatalog.updates)
                return OnboardingPreview(services: services, step: 3)
            },
            SnapshotScene("beta-tour-ready-menubar", settle: 0.8) {
                OnboardingPreview(services: SnapshotApp(mode: .menuBarOnly).services, step: 4)
            },
        ]
    }
}

/// A phase, held still.
@MainActor
@Observable
private final class SnapshotUpdates: UpdateServing {
    let phase: UpdatePhase
    let lastCheck: Date? = Date(timeIntervalSince1970: 1_800_000_000)
    let isAllowed: Bool
    var checksAutomatically = true
    var channel = UpdateChannel.beta

    init(_ phase: UpdatePhase, isAllowed: Bool) {
        self.phase = phase
        self.isAllowed = isAllowed
    }

    func check() {}
    func download() {}
    func cancel() {}
    func installAndRelaunch() {}
    func skip() {}
}

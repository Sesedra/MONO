// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCore
import MonoWindows
import Testing
@testable import MonoApp

// Iteration 03, wave 2. Windows tells the Island what it did, through the
// event bus and the activity arbiter, by an adapter of `MonoApp`.

@MainActor
@Suite("Integration · Windows → Island")
struct WindowsIslandIntegrationTests {
    /// Every text an activity about a placement may show.
    static let allowedTitles: Set<String> =
        Set(WindowLayout.allCases.map(\.title)).union([WindowsEngine.restoreTitle, WindowsEngine.undoTitle, "Work Profile"])

    @Test("a placement becomes one low-priority, short, coalesced activity named after the layout")
    func placementBecomesActivity() async {
        let rig = WiringRig()
        await rig.start(windows: true, accessibility: true)
        let arbiter = rig.modules.activities
        #expect(arbiter.hasPresenter, "the Island is running and can present")
        #expect(arbiter.current == nil)
        #expect(rig.services.windowsSettings.showsIslandFeedback, "on by default")

        #expect(rig.services.windows.place(.leftHalf).isSuccess)
        let request = arbiter.current
        #expect(request?.title == "Left Half" && request?.isTitleVerbatim == false)
        #expect(request?.source == .windows && request?.kind == .windows)
        #expect(request?.priority == .low)
        #expect(request?.tone == .positive && request?.value == nil)
        #expect(request?.coalescingKey == WindowsIslandFeedback.coalescingKey)
        #expect((request?.duration ?? .seconds(60)) <= .seconds(3))

        // Ten placements in a row are one line, not a queue.
        for layout in [WindowLayout.rightHalf, .topHalf, .maximise, .centre] {
            #expect(rig.services.windows.place(layout).isSuccess)
        }
        #expect(arbiter.current?.title == "Centre")
        #expect(arbiter.pending.isEmpty)
        await rig.finish()
    }

    @Test("with the setting off nothing reaches the Island, and the setting acts at the next placement")
    func settingActs() async {
        let rig = WiringRig()
        await rig.start(windows: true, accessibility: true)
        let arbiter = rig.modules.activities
        var events: [WindowDidPlaceEvent] = []
        rig.modules.events.subscribe(WindowDidPlaceEvent.self) { events.append($0) }

        rig.services.windowsSettings.showsIslandFeedback = false
        #expect(rig.services.windows.place(.leftHalf).isSuccess)
        #expect(arbiter.current == nil && arbiter.pending.isEmpty)
        #expect(events.count == 1, "Windows publishes either way; only the Island's part is the user's choice")

        rig.services.windowsSettings.showsIslandFeedback = true
        #expect(rig.services.windows.place(.rightHalf).isSuccess)
        #expect(arbiter.current?.title == "Right Half")
        await rig.finish()
    }

    @Test("the outcome is said by the symbol, the tone and, when it is not a plain success, a word")
    func outcomes() {
        let placed = WindowsIslandFeedback.request(for: WindowDidPlaceEvent(layoutTitle: "Left Half", outcome: .placed))
        let limited = WindowsIslandFeedback.request(for: WindowDidPlaceEvent(layoutTitle: "Left Third", outcome: .constrained))
        let failed = WindowsIslandFeedback.request(for: WindowDidPlaceEvent(layoutTitle: "Maximise", outcome: .failed))
        #expect(placed.tone == .positive && placed.value == nil)
        #expect(limited.tone == .neutral && limited.value == "Limited")
        #expect(failed.tone == .warning && failed.value == "Not placed")
        #expect(Set([placed.symbolName, limited.symbolName, failed.symbolName]).count == 3, "a shape each, not a colour each")
        for request in [placed, limited, failed] {
            #expect(NSImage(systemSymbolName: request.symbolName, accessibilityDescription: nil) != nil, "\(request.symbolName)")
            #expect(request.priority == .low && request.coalescingKey == WindowsIslandFeedback.coalescingKey)
            #expect(request.source == .windows)
        }
        // The word is translated by the adapter (the value is shown as is).
        let french = WindowsIslandFeedback.request(
            for: WindowDidPlaceEvent(layoutTitle: "Left Third", outcome: .constrained)
        ) { $0 == "Limited" ? "Limité" : $0 }
        #expect(french.value == "Limité" && french.title == "Left Third")
    }

    @Test("no window title and no application name: the activity holds the layout's own name and nothing else")
    func nothingPersonal() async throws {
        let rig = WiringRig()
        await rig.start(windows: true, accessibility: true)
        let arbiter = rig.modules.activities
        let profile = try #require(rig.services.windowsSettings.addProfile(named: "Secret client project"))
        rig.services.windowsSettings.addAssignment(to: profile.id, bundleID: "com.example.editor", placement: .layout(.rightHalf))

        var requests: [ActivityRequest] = []
        func note() { if let current = arbiter.current { requests.append(current) } }
        _ = rig.services.windows.place(.leftHalf); note()
        _ = rig.services.windows.restore(); note()
        _ = rig.services.windows.place(.topLeft); note()
        _ = rig.services.windows.undo(); note()

        // A whole profile, confirmed in its preview.
        let run = Task { await rig.services.windows.runProfile(profile.id) }
        #expect(await rig.wait { rig.windowsPanel.showsProfile })
        if case .profile(let preview) = rig.windowsPanel.content { _ = preview.handle(.confirm) }
        _ = await run.value
        note()

        #expect(requests.count == 5)
        #expect(requests.map(\.title).contains("Work Profile"))
        for request in requests {
            #expect(Self.allowedTitles.contains(request.title), "\(request.title)")
            let text = [request.title, request.value ?? "", request.symbolName, request.coalescingKey ?? ""].joined(separator: " ")
            for forbidden in ["Editor", "Browser", "com.example", "Secret", "client", "200", "300"] {
                #expect(!text.contains(forbidden), "\(forbidden) in \(text)")
            }
        }
        await rig.finish()
    }

    @Test("a refusal before any window was reached is an answer to the caller, not an activity")
    func refusalsAreNotAnnounced() async {
        let rig = WiringRig()
        await rig.start(windows: true)
        let arbiter = rig.modules.activities
        // No permission.
        #expect(rig.services.windows.place(.leftHalf) == .permissionRequired(.accessibility))
        #expect(arbiter.current == nil)
        rig.services.windows.dismissSurface()
        // Permission, and nothing in front.
        rig.probe.set(.accessibility, .granted)
        rig.bringToFront(nil)
        if case .unavailable = rig.services.windows.place(.leftHalf) {} else { Issue.record("expected unavailable") }
        #expect(arbiter.current == nil)
        await rig.finish()
    }

    @Test("turning Windows off withdraws its confirmation; with the Island off nothing is kept for later; silent mode drops it")
    func lifetime() async {
        let rig = WiringRig()
        await rig.start(windows: true, accessibility: true)
        let arbiter = rig.modules.activities
        _ = rig.services.windows.place(.leftHalf)
        #expect(arbiter.current?.source == .windows)
        await rig.modules.setEnabled(.windows, false)
        #expect(arbiter.current == nil && arbiter.pending.isEmpty)

        await rig.modules.setEnabled(.windows, true)
        rig.services.islandSettings.isSilent = true
        #expect(await rig.wait { arbiter.isSilenced })
        _ = rig.services.windows.place(.rightHalf)
        #expect(arbiter.current == nil, "a placement is never critical")
        rig.services.islandSettings.isSilent = false
        #expect(await rig.wait { !arbiter.isSilenced })

        await rig.modules.setEnabled(.island, false)
        #expect(rig.services.windows.place(.leftHalf).isSuccess, "Windows works without the Island")
        #expect(arbiter.current == nil && arbiter.pending.isEmpty)
        await rig.modules.setEnabled(.island, true)
        #expect(arbiter.current == nil, "no backlog when the Island returns")
        await rig.finish()
    }
}

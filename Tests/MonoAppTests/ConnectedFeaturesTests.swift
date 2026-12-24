// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import MonoIsland
import MonoNetwork
import MonoStorage
import MonoUpdates
import Testing
@testable import MonoApp

@MainActor
@Suite struct ConnectedWiringTests {
    @Test func aFirstLaunchConnectsNothing() async {
        let rig = IntegrationRig()
        await rig.start()
        #expect(ConnectedCatalog.all.allSatisfy { !rig.services.connectedConsent.isAllowed($0) })
        rig.services.updates.checkIfDue()
        #expect(rig.services.network.journal.isEmpty && rig.services.network.runningCount == 0)
        let weather = rig.services.island.widgets.widget(.weather)
        #expect(weather != nil && !rig.services.islandSettings.isWidgetEnabled(weather!))
        weather?.unlockAction?.perform()
        #expect(rig.shell.shownSections == [.connections])
        await rig.finish()
    }

    @Test func turningTheWeatherOnPutsItOnTheIslandAndOffStopsIt() async {
        let rig = IntegrationRig()
        let services = rig.services!
        services.setConnected(ConnectedCatalog.weather, true)
        #expect(services.islandSettings.isWidgetEnabled(services.island.widgets.widget(.weather)!))
        #expect(services.connectedConsent.isAllowed(ConnectedCatalog.weather))
        #expect(!services.connectedConsent.isAllowed(ConnectedCatalog.updates))
        services.withdrawAllConnections()
        #expect(ConnectedCatalog.all.allSatisfy { !services.connectedConsent.isAllowed($0) })
        await rig.finish()
    }

    /// No page and no application may turn a connection on for the user.
    @Test func noActionTurnsAConnectionOn() async {
        let rig = IntegrationRig()
        await rig.start(clipboard: false)
        let ids = rig.actions.actions.map(\.id).filter { $0.contains("connect") || $0.contains("weather") || $0.contains("update") }
        #expect(Set(ids) == ["app.settings.connections", "app.settings.updates"])
        await rig.finish()
    }

    @Test func whatIsSaidOfEachFeatureIsTranslated() {
        let french = Set(LocalizationQATests.tables("fr").flatMap(\.keys))
        for feature in ConnectedCatalog.all {
            for text in [feature.title, feature.purpose, feature.sends, feature.service] { #expect(french.contains(text), "\(text)") }
            #expect(feature.terms?.scheme == "https")
        }
        for outcome in [NetworkService.JournalEntry.Outcome.answered, .unchanged, .notFound, .offline, .lowData, .limited, .failed] {
            #expect(french.contains(ConnectionsJournal.outcome(outcome)))
        }
    }

    /// The rig holds no update key, like a build made from the sources.
    @Test func withoutAKeyNothingIsAskedAndItIsSaid() async {
        let rig = IntegrationRig()
        rig.services.setConnected(ConnectedCatalog.updates, true)
        rig.services.updates.check()
        #expect(!rig.services.updates.isConfigured && rig.services.updates.phase == .idle)
        #expect(rig.services.network.journal.isEmpty)
        await rig.finish()
    }

    /// What is declared to the user is what the application is built with.
    @Test func theDeclaredPlacesAreTheOnesOfInfoPlist() throws {
        let file = SourceTree.root.appendingPathComponent("Resources/Info.plist")
        var info = try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any])
        #expect(UpdateConfiguration(info: info) == nil, "no key is committed in the template")
        info[UpdateConfiguration.publicKeyKey] = Data(repeating: 7, count: 32).base64EncodedString()
        let configuration = try #require(UpdateConfiguration(info: info))
        #expect(configuration.feed.absoluteString == MonoProject.feed && !configuration.staysOnThisMac)
        #expect(configuration.archives.absoluteString == MonoProject.archives)
        #expect(ConnectedCatalog.updates.endpoints.map { "https://\($0.host)\($0.path)" } == [MonoProject.feed, MonoProject.archives])
        for key in ["SUVerifyUpdateBeforeExtraction", "SURequireSignedFeed", "SURequireFeedBundleIdentifier"] {
            #expect(info[key] as? Bool == true, "\(key)")
        }
        for key in [
            "SUAllowsKeyRotationBeforeExtraction", "SUAllowsPackageUpdates", "SUEnableAutomaticChecks", "SUAllowsAutomaticUpdates",
            "SUAutomaticallyUpdate", "SUEnableSystemProfiling", "SUEnableJavaScript",
        ] { #expect(info[key] as? Bool == false, "\(key)") }
        #expect(info["SUSignedFeedFailureExpirationInterval"] as? Int == 0)
        #expect(info["NSAppTransportSecurity"] == nil)
    }

    /// Pressing the buttons of an update by URL is for a test copy only.
    @Test func theUpdateStepsAreAMeasurement() throws {
        for step in MonoURLCommand.UpdateStep.allCases {
            let url = try #require(URL(string: "mono://diagnostics/update?do=\(step.rawValue)"))
            let command = try #require(MonoURLCommand.parse(url))
            #expect(command == .updateDiagnostics(step) && command.isMeasurement)
        }
        #expect(MonoURLCommand.parse(URL(string: "mono://diagnostics/update?do=allow")!) == nil)
        #expect(MonoURLCommand.parse(URL(string: "mono://diagnostics/update")!) == .updateDiagnostics(.state))
        #expect(!MonoURLCommand.isAutomationTrusted(arguments: [:]))
    }

    /// `mono://action/<id>` reaches every registered action: none of them may
    /// check, download, install, skip or allow anything. Opening the pane is
    /// all that exists, and the measurement command is refused to a copy that
    /// was not launched for automation.
    @Test func noActionTouchesAnUpdate() async {
        let rig = IntegrationRig()
        await rig.start(clipboard: false)
        let words = ["update", "install", "download", "version", "release"]
        let near = rig.actions.actions.filter { action in
            words.contains { action.id.lowercased().contains($0) || action.title.lowercased().contains($0) }
        }
        #expect(near.map(\.id) == ["app.settings.updates"])
        _ = await rig.actions.run("app.settings.updates")
        #expect(rig.shell.shownSections == [.updates] && rig.services.updates.phase == .idle)
        for step in MonoURLCommand.UpdateStep.allCases {
            #expect(rig.actions.action("update.\(step.rawValue)") == nil)
        }
        await rig.finish()
    }

    @Test func theCacheIsErasedWithTheRest() throws {
        let locations = LocalDataLocations(bundleIdentifier: "studio.sedra.mono.tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: locations.networkCache, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: locations.networkCache.deletingLastPathComponent()) }
        #expect(locations.inventory().contains { $0.url == locations.networkCache && $0.byteCount != nil })
        try locations.removeApplicationData()
        #expect(!FileManager.default.fileExists(atPath: locations.networkCache.path))
    }

    @Test func thePublicVersionKnowsNoLyricsServer() {
        #expect(ConnectedCatalog.all.allSatisfy { !$0.isExperimental })
    }
}

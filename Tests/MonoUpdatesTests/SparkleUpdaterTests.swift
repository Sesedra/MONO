// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Testing
@testable import MonoUpdates

@MainActor
private final class FakeEngine: UpdateEngine {
    var onEvent: @MainActor (UpdateEngineEvent) -> Void = { _ in }
    private(set) var calls: [String] = []
    func begin(channel: UpdateChannel) { calls.append("begin \(channel.rawValue)") }
    func accept() { calls.append("accept") }
    func install() { calls.append("install") }
    func abandon() { calls.append("abandon") }
    func forget() { calls.append("forget") }
    func count(_ call: String) -> Int { calls.count { $0.hasPrefix(call) } }
}

private func offer(_ version: String = "0.5.0-beta.2", _ build: String = "501", isBeta: Bool = false) -> UpdateOffer {
    UpdateOffer(version: version, build: build, notes: "- One", bytes: 10_000_000, isBeta: isBeta)
}

@MainActor
private final class Rig {
    let store = InMemoryPreferences()
    lazy var consent = ConnectedConsent(store: store)
    let engine = FakeEngine()
    var made = 0
    var clock = Date(timeIntervalSince1970: 1_798_000_000)
    var announced: [String] = []
    var isSeen = true
    var erased = 0
    var connection: UpdateProblem?
    var site: UpdateProblem?

    init(allowed: Bool = true) {
        if allowed { consent.allow(ConnectedCatalog.updates) }
    }

    func updater(_ version: String = "0.5.0-beta.1", _ build: String = "500", isConfigured: Bool = true) -> SparkleUpdater {
        let make: @MainActor () -> any UpdateEngine = { [unowned self] in
            made += 1
            return engine
        }
        return SparkleUpdater(
            version: version, build: build, store: store, consent: consent,
            engine: isConfigured ? make : nil,
            connection: { [unowned self] in connection }, site: { [unowned self] _ in site },
            announce: { [unowned self] in announced.append($0.version); return isSeen }, eraseTraces: { [unowned self] in erased += 1 }, now: { [unowned self] in clock }
        )
    }

    /// Lets the tasks already on the main actor run.
    func settle() async { for _ in 0..<20 { await Task.yield() } }

    func say(_ events: UpdateEngineEvent...) { for event in events { engine.onEvent(event) } }

    /// A check that ends on an offer.
    func offering(_ offer: UpdateOffer) async -> SparkleUpdater {
        let updater = updater()
        updater.check()
        await settle()
        say(.found(offer), .ended)
        return updater
    }
}

@MainActor
@Suite struct SparkleUpdaterTests {
    @Test func withoutAgreementSparkleIsNotEvenMade() async {
        let rig = Rig(allowed: false)
        let updater = rig.updater()
        updater.check()
        updater.checkIfDue()
        await rig.settle()
        #expect(rig.made == 0 && updater.phase == .idle && !updater.isAllowed)
    }

    @Test func anAgreementToTheOldCheckIsNotAnAgreementToInstall() {
        let rig = Rig(allowed: false)
        rig.store.set(1, forKey: "connected.updates.agreed")
        #expect(!rig.updater().isAllowed)
    }

    @Test func withoutAKeyNothingStarts() async {
        let rig = Rig()
        let updater = rig.updater(isConfigured: false)
        updater.check()
        await rig.settle()
        #expect(!updater.isConfigured && updater.phase == .idle && rig.made == 0)
    }

    @Test func theWholePathWaitsForThreePresses() async {
        let rig = Rig()
        let updater = rig.updater()
        updater.check()
        #expect(updater.phase == .checking)
        await rig.settle()
        #expect(rig.engine.calls == ["begin beta"], "a beta looks for betas")
        rig.say(.found(offer()))
        #expect(updater.phase == .available(offer()) && rig.engine.count("accept") == 0, "nothing is downloaded by itself")
        rig.say(.ended)
        updater.download()
        #expect(updater.phase == .downloading(offer(), progress: nil))
        await rig.settle()
        rig.say(.found(offer()))
        #expect(rig.engine.count("accept") == 1)
        rig.say(.downloading(0.5))
        #expect(updater.phase == .downloading(offer(), progress: 0.5))
        rig.say(.preparing(nil), .preparing(0.4), .ready)
        #expect(updater.phase == .ready(offer()) && rig.engine.count("install") == 0, "nor installed by itself")
        updater.installAndRelaunch()
        #expect(updater.phase == .installing(offer()) && rig.engine.count("install") == 1)
        await updater.stop()
        #expect(rig.engine.count("abandon") == 1, "the one of the first check: quitting to install gives up nothing")
    }

    @Test func aVersionIsAnnouncedOnceAndRemembered() async {
        let rig = Rig()
        let updater = await rig.offering(offer())
        #expect(rig.announced == ["0.5.0-beta.2"])
        updater.check()
        await rig.settle()
        rig.say(.found(offer()), .ended)
        #expect(rig.announced.count == 1)
        #expect(rig.updater().phase == .available(offer()), "known at the next launch")
        #expect(rig.updater("0.5.0-beta.2", "501").phase == .idle, "installed: no longer news")
    }

    @Test func onceADayAndNotWhenTurnedOff() async {
        let rig = Rig()
        let updater = rig.updater()
        updater.checkIfDue()
        await rig.settle()
        rig.say(.nothingNewer(nil), .ended)
        #expect(updater.phase == .upToDate && updater.lastCheck == rig.clock)
        updater.checkIfDue()
        await rig.settle()
        #expect(rig.engine.count("begin") == 1)
        rig.clock += 24 * 3600
        updater.checksAutomatically = false
        updater.checkIfDue()
        await rig.settle()
        #expect(rig.engine.count("begin") == 1 && !rig.updater().checksAutomatically)
        updater.checksAutomatically = true
        updater.checkIfDue()
        await rig.settle()
        #expect(rig.engine.count("begin") == 2)
    }

    /// Same build, older build, unreadable build, and a build that grew with
    /// a version that went back.
    @Test(arguments: [("0.5.0-beta.1", "500"), ("0.4.0", "499"), ("0.6.0", "x"), ("0.4.9", "600"), ("latest", "600")])
    func anOlderVersionIsNeverOffered(_ version: String, _ build: String) async {
        let rig = Rig()
        let updater = await rig.offering(offer(version, build))
        #expect(updater.phase == .upToDate && rig.announced.isEmpty && rig.engine.count("abandon") == 1)
        #expect(rig.store.data(forKey: SparkleUpdater.Keys.known) == nil)
    }

    @Test(arguments: [UpdateProblem.offline, .lowData])
    func withoutAUsableConnectionTheEngineDoesNotStart(_ problem: UpdateProblem) async {
        let rig = Rig()
        rig.connection = problem
        let updater = rig.updater()
        updater.check()
        await rig.settle()
        #expect(updater.phase == .failed(problem, nil) && rig.made == 0 && updater.lastCheck == nil, "a failure is not a check")
    }

    @Test(arguments: UpdateProblem.allCases)
    func aFailedDownloadKeepsTheOffer(_ problem: UpdateProblem) async {
        let rig = Rig()
        let updater = await rig.offering(offer())
        updater.download()
        await rig.settle()
        rig.say(.found(offer()), .downloading(0.3), .failed(problem), .ended)
        #expect(updater.phase == .failed(problem, offer()))
        updater.download()
        await rig.settle()
        #expect(updater.phase == .downloading(offer(), progress: nil) && rig.engine.count("begin") == 3)
    }

    @Test(arguments: [UpdateProblem.notInstallable, .diskFull])
    func whatCannotBeInstalledIsNotDownloaded(_ problem: UpdateProblem) async {
        let rig = Rig()
        let updater = await rig.offering(offer())
        rig.site = problem
        updater.download()
        await rig.settle()
        #expect(updater.phase == .failed(problem, offer()) && rig.engine.count("begin") == 1)
    }

    @Test func theUserAgreedToOneVersionNotToTheNext() async {
        let rig = Rig()
        let updater = await rig.offering(offer())
        updater.download()
        await rig.settle()
        rig.say(.found(offer("0.5.0-beta.3", "502")))
        #expect(updater.phase == .available(offer("0.5.0-beta.3", "502")) && rig.engine.count("accept") == 0)
    }

    @Test func aFailedCheckOfTheDayDoesNotHideAnOffer() async {
        let rig = Rig()
        let updater = await rig.offering(offer())
        rig.clock += 25 * 3600
        updater.checkIfDue()
        #expect(updater.phase == .available(offer()))
        await rig.settle()
        rig.say(.failed(.feedUnreadable), .ended)
        #expect(updater.phase == .available(offer()))
    }

    @Test func cancellingGoesBackToWhatWasKnown() async {
        let rig = Rig()
        let updater = rig.updater()
        updater.check()
        await rig.settle()
        updater.cancel()
        #expect(updater.phase == .idle && rig.engine.count("abandon") == 1)
        rig.say(.found(offer()))
        #expect(updater.phase == .idle, "a late answer is not listened to")
        // Asked again before the engine is free: it waits its turn.
        updater.check()
        await rig.settle()
        #expect(rig.engine.count("begin") == 1)
        rig.say(.ended)
        await rig.settle()
        #expect(rig.engine.count("begin") == 2)
        rig.say(.found(offer()), .ended)
        updater.download()
        await rig.settle()
        rig.say(.found(offer()), .preparing(nil))
        updater.cancel()
        #expect(updater.phase == .available(offer()))
    }

    @Test func cancelledBeforeTheEngineStarts() async {
        let rig = Rig()
        let updater = rig.updater()
        updater.check()
        updater.cancel()
        await rig.settle()
        #expect(updater.phase == .idle && rig.made == 0)
    }

    @Test func aSkippedVersionIsNotSpokenOfAgainUnlessAsked() async {
        let rig = Rig()
        let updater = await rig.offering(offer())
        updater.skip()
        #expect(updater.phase == .idle && rig.updater().phase == .idle)
        rig.clock += 25 * 3600
        updater.checkIfDue()
        await rig.settle()
        rig.say(.found(offer()), .ended)
        #expect(updater.phase == .idle && rig.announced.count == 1)
        updater.check()
        await rig.settle()
        rig.say(.found(offer()), .ended)
        #expect(updater.phase == .available(offer()))
        rig.clock += 25 * 3600
        updater.checkIfDue()
        await rig.settle()
        rig.say(.found(offer("0.5.0", "510")), .ended)
        #expect(updater.phase == .available(offer("0.5.0", "510")))
    }

    @Test func quittingGivesUpAPreparedUpdate() async {
        let rig = Rig()
        let updater = await rig.offering(offer())
        updater.download()
        await rig.settle()
        rig.say(.found(offer()), .ready)
        let before = rig.engine.count("abandon")
        let quitting = Task { await updater.stop() }
        await rig.settle()
        #expect(rig.engine.count("abandon") == before + 1)
        rig.say(.ended)
        await quitting.value
    }

    @Test func withdrawingStopsAndForgets() async {
        let rig = Rig()
        let updater = await rig.offering(offer())
        updater.download()
        await rig.settle()
        rig.say(.found(offer()), .downloading(0.2))
        rig.consent.withdraw(ConnectedCatalog.updates)
        #expect(updater.phase == .idle && updater.lastCheck == nil && rig.store.allKeys().isEmpty)
        #expect(rig.engine.calls.suffix(2) == ["abandon", "forget"])
        rig.say(.downloading(0.3), .ready, .ended)
        updater.installAndRelaunch()
        await rig.settle()
        #expect(updater.phase == .idle && rig.engine.count("install") == 0)
    }

    @Test func theChannelFollowsTheVersionThenTheUser() async {
        let rig = Rig()
        #expect(rig.updater("0.5.0").channel == .stable)
        let beta = offer("0.6.0-beta.1", "600", isBeta: true)
        let updater = await rig.offering(beta)
        #expect(updater.channel == .beta)
        updater.channel = .stable
        #expect(updater.phase == .idle && rig.updater().channel == .stable && rig.updater().phase == .idle)
        updater.checkIfDue()
        await rig.settle()
        #expect(rig.engine.calls.last == "begin stable", "another channel is another question, even today")
    }

    @Test func aNewerVersionForANewerSystemIsSaid() async {
        let rig = Rig()
        let updater = rig.updater()
        updater.check()
        await rig.settle()
        rig.say(.nothingNewer(UpdateRequirement(version: "0.6.0", system: "16.0")), .ended)
        #expect(updater.phase == .upToDate && updater.requirement == UpdateRequirement(version: "0.6.0", system: "16.0"))
    }

    @Test func aSessionThatEndsWithoutAWordLeavesNothingHanging() async {
        let rig = Rig()
        let updater = rig.updater()
        updater.check()
        await rig.settle()
        rig.say(.ended)
        #expect(updater.phase == .idle)
    }
}

/// Found by the independent review of 0.5.0-beta.1.
@MainActor
@Suite struct SparkleUpdaterReviewTests {
    @Test func aFailedCheckCountsForTheDay() async {
        let rig = Rig()
        let updater = rig.updater()
        updater.checkIfDue()
        await rig.settle()
        rig.say(.failed(.feedUnreadable), .ended)
        for _ in 0..<3 { updater.checkIfDue(); await rig.settle() }
        rig.updater().checkIfDue()
        await rig.settle()
        #expect(rig.engine.count("begin") == 1 && updater.lastCheck == nil)
        rig.clock += 24 * 3600
        updater.checkIfDue()
        await rig.settle()
        #expect(rig.engine.count("begin") == 2)
    }

    @Test func aCheckThatSentNothingDoesNotCount() async {
        let rig = Rig()
        rig.connection = .offline
        let updater = rig.updater()
        updater.checkIfDue()
        await rig.settle()
        rig.connection = nil
        updater.checkIfDue()
        await rig.settle()
        #expect(rig.engine.count("begin") == 1)
    }

    @Test func theVersionJustInstalledIsNotOfferedAfterAFailure() async {
        let rig = Rig()
        _ = await rig.offering(offer())
        rig.connection = .offline
        let installed = rig.updater("0.5.0-beta.2", "501")
        installed.check()
        await rig.settle()
        #expect(installed.phase == .failed(.offline, nil))
    }

    @Test func withdrawingErasesEvenWithoutAnEngine() async {
        let rig = Rig()
        let updater = rig.updater()
        rig.consent.withdraw(ConnectedCatalog.updates)
        #expect(rig.erased == 1 && rig.made == 0 && updater.phase == .idle)
    }

    @Test func whatNobodySawIsSaidAgain() async {
        let rig = Rig()
        rig.isSeen = false
        _ = await rig.offering(offer())
        rig.isSeen = true
        _ = await rig.offering(offer())
        _ = await rig.offering(offer())
        #expect(rig.announced.count == 2)
    }
}

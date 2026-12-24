// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Observation

/// Updates of MONO, as the rest of the application sees them.
///
/// It decides: whether the user agreed, when to look, what is worth saying,
/// when to download and when to install. The engine does the work and is made
/// at the first question: without agreement, Sparkle is never started.
@MainActor
@Observable
public final class SparkleUpdater: UpdateServing {
    enum Keys {
        static let lastCheck = "updates.lastCheck"
        static let lastAttempt = "updates.lastAttempt"
        static let known = "updates.known"
        static let announced = "updates.announced"
        static let skipped = "updates.skipped"
        static let automatic = "updates.automatic"
        static let channel = "updates.channel"
    }

    static let pace: TimeInterval = 24 * 3600

    private enum Goal: Equatable { case check, download(UpdateOffer) }

    /// One request of the user, or of the day.
    private struct Run {
        let id: Int
        var goal: Goal
        var isAutomatic: Bool
        /// The engine works for it. Before that, events belong to an older run.
        var hasBegun = false
    }

    public private(set) var phase = UpdatePhase.idle
    public private(set) var lastCheck: Date?
    public private(set) var requirement: UpdateRequirement?
    private var automatic: Bool
    private var chosenChannel: UpdateChannel

    @ObservationIgnored private let version: String
    @ObservationIgnored private let build: String
    @ObservationIgnored private let store: any PreferencesStoring
    @ObservationIgnored private let consent: ConnectedConsent
    @ObservationIgnored private let makeEngine: (@MainActor () -> any UpdateEngine)?
    @ObservationIgnored private var engine: (any UpdateEngine)?
    @ObservationIgnored private let connection: @MainActor () async -> UpdateProblem?
    @ObservationIgnored private let site: @MainActor (UpdateOffer) -> UpdateProblem?
    @ObservationIgnored private let announce: @MainActor (UpdateOffer) -> Bool
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private var known: UpdateOffer?
    /// When something was last asked, whatever came of it. "Once a day at
    /// most" holds for a list that cannot be read too.
    @ObservationIgnored private var lastAttempt: Date?
    @ObservationIgnored private let eraseTraces: @MainActor () -> Void
    @ObservationIgnored private var run: Run?
    @ObservationIgnored private var runCount = 0
    @ObservationIgnored private var isEngineBusy = false
    /// The channel changed: what was learnt today answers another question.
    @ObservationIgnored private var isOutdated = false

    /// - Parameters:
    ///   - engine: `nil` when this copy cannot recognise its updates.
    ///   - connection: why nothing may be sent now, if so (no connection, Low Data Mode).
    ///   - announce: false when nobody could see it: it is said again another day.
    ///   - eraseTraces: what the engine keeps on its own, when none was made.
    ///   - site: why MONO cannot be replaced where it is, if so.
    public init(
        version: String, build: String, store: any PreferencesStoring, consent: ConnectedConsent,
        engine: (@MainActor () -> any UpdateEngine)?,
        connection: @escaping @MainActor () async -> UpdateProblem? = { nil },
        site: @escaping @MainActor (UpdateOffer) -> UpdateProblem? = { _ in nil },
        announce: @escaping @MainActor (UpdateOffer) -> Bool = { _ in true },
        eraseTraces: @escaping @MainActor () -> Void = {},
        now: @escaping @MainActor () -> Date = { .now }
    ) {
        self.version = version
        self.build = build
        self.store = store
        self.consent = consent
        makeEngine = engine
        self.connection = connection
        self.site = site
        self.announce = announce
        self.eraseTraces = eraseTraces
        self.now = now
        automatic = store.bool(forKey: Keys.automatic) ?? true
        // Whoever runs a beta wants the next one, unless they say otherwise.
        let isBeta = ReleaseVersion(version).map { !$0.candidate.isEmpty } ?? false
        chosenChannel = store.string(forKey: Keys.channel).flatMap(UpdateChannel.init(rawValue:)) ?? (isBeta ? .beta : .stable)
        lastCheck = store.double(forKey: Keys.lastCheck).map(Date.init(timeIntervalSince1970:))
        lastAttempt = store.double(forKey: Keys.lastAttempt).map(Date.init(timeIntervalSince1970:))
        if engine != nil, consent.isAllowed(ConnectedCatalog.updates) {
            known = store.data(forKey: Keys.known).flatMap { try? JSONDecoder().decode(UpdateOffer.self, from: $0) }
            // Installed since: it is not news any more.
            if let offer = known, !isNewer(offer) { remember(nil) }
            phase = resting
        }
        consent.onWithdraw { [weak self] feature in
            if feature == ConnectedCatalog.updates { self?.forget() }
        }
    }

    public var isConfigured: Bool { makeEngine != nil }
    public var isAllowed: Bool { consent.isAllowed(ConnectedCatalog.updates) }

    public var checksAutomatically: Bool {
        get { automatic }
        set {
            automatic = newValue
            store.set(newValue, forKey: Keys.automatic)
        }
    }

    public var channel: UpdateChannel {
        get { chosenChannel }
        set {
            guard newValue != chosenChannel else { return }
            chosenChannel = newValue
            store.set(newValue.rawValue, forKey: Keys.channel)
            isOutdated = true
            if case .installing = phase { return }
            // What was found, or is on its way, was for the other channel.
            stopRun()
            remember(nil)
            requirement = nil
            phase = .idle
        }
    }

    // MARK: What the user, or the day, asks

    /// At moments the application is awake anyway. Never on a timer.
    public func checkIfDue() {
        guard automatic, isDue else { return }
        begin(.check, isAutomatic: true)
    }

    private var isDue: Bool {
        // A date in the future: the clock was changed.
        guard !isOutdated, let last = [lastCheck, lastAttempt].compactMap({ $0 }).max(), last <= now() else { return true }
        return now().timeIntervalSince(last) >= Self.pace
    }

    public func check() { begin(.check, isAutomatic: false) }

    public func download() {
        let offer: UpdateOffer
        switch phase {
        case .available(let known): offer = known
        case .failed(_, let known?): offer = known
        default: return
        }
        guard isConfigured, isAllowed else { return }
        if let problem = site(offer) { return phase = .failed(problem, offer) }
        begin(.download(offer), isAutomatic: false)
    }

    public func cancel() {
        switch phase {
        case .checking, .downloading, .preparing, .ready:
            stopRun()
            phase = resting
        case .idle, .upToDate, .available, .installing, .failed: return
        }
    }

    public func installAndRelaunch() {
        guard case .ready(let offer) = phase, isAllowed, let engine else { return }
        phase = .installing(offer)
        engine.install()
    }

    public func skip() {
        guard case .available(let offer) = phase else { return }
        stopRun()
        store.set(offer.build, forKey: Keys.skipped)
        remember(nil)
        phase = .idle
    }

    /// MONO quits. An update that waits for the button is given up: Sparkle
    /// would otherwise install it as soon as the application is gone.
    public func stop() async {
        if case .installing = phase { return }
        guard isEngineBusy else { return }
        stopRun()
        phase = resting
        // A file being unpacked cannot be stopped before it is ready.
        for _ in 0..<100 where isEngineBusy { try? await Task.sleep(for: .milliseconds(50)) }
        // The installer is another process: time for the word to reach it.
        try? await Task.sleep(for: .milliseconds(200))
    }

    // MARK: A run

    private func begin(_ goal: Goal, isAutomatic: Bool) {
        guard isConfigured, isAllowed else { return }
        switch phase {
        case .checking, .downloading, .preparing, .ready, .installing: return
        case .idle, .upToDate, .available, .failed: break
        }
        if run != nil {
            // A quiet check is on its way: it now answers the user.
            guard !isAutomatic else { return }
            run?.goal = goal
            run?.isAutomatic = false
            return show(goal)
        }
        runCount += 1
        run = Run(id: runCount, goal: goal, isAutomatic: isAutomatic)
        // The check of the day does not hide a version already offered.
        if !isAutomatic || phase.offer == nil { show(goal) }
        if !isEngineBusy { launch() }
    }

    private func show(_ goal: Goal) {
        switch goal {
        case .check: phase = .checking
        case .download(let offer): phase = .downloading(offer, progress: nil)
        }
    }

    private func launch() {
        guard let id = run?.id else { return }
        Task {
            let problem = await connection()
            // Cancelled or withdrawn while the connection was looked at.
            guard run?.id == id, run?.hasBegun == false, isAllowed, !isEngineBusy else { return }
            if let problem { return fail(problem) }
            let engine = self.engine ?? makeEngine?()
            guard let engine else { return }
            self.engine = engine
            engine.onEvent = { [weak self] in self?.receive($0) }
            run?.hasBegun = true
            isEngineBusy = true
            isOutdated = false
            lastAttempt = now()
            store.set(now().timeIntervalSince1970, forKey: Keys.lastAttempt)
            engine.begin(channel: chosenChannel)
        }
    }

    private func stopRun() {
        let hadBegun = run?.hasBegun ?? false
        run = nil
        if hadBegun { engine?.abandon() }
    }

    private func receive(_ event: UpdateEngineEvent) {
        if event == .ended {
            isEngineBusy = false
            guard let run else { return }
            guard run.hasBegun else { return launch() }
            // Over without a word.
            self.run = nil
            return phase = resting
        }
        guard let run, run.hasBegun, isAllowed else { return }
        switch event {
        case .found(let offer): found(offer, for: run)
        case .nothingNewer(let requirement): settle(requirement)
        case .downloading(let progress):
            if let offer = phase.offer { phase = .downloading(offer, progress: progress) }
        case .preparing(let progress):
            if let offer = phase.offer { phase = .preparing(offer, progress: progress) }
        case .ready:
            if let offer = phase.offer { phase = .ready(offer) }
        case .failed(let problem): fail(problem)
        case .ended: break
        }
    }

    private func found(_ offer: UpdateOffer, for run: Run) {
        // Sparkle compares the builds; the versions must agree with them.
        guard isNewer(offer) else {
            settle(nil)
            engine?.abandon()
            return
        }
        noteCheck()
        requirement = nil
        remember(offer)
        // The user agreed to one version, not to whatever is there now.
        if case .download(let wanted) = run.goal, wanted.build == offer.build {
            phase = .downloading(offer, progress: nil)
            engine?.accept()
            return
        }
        self.run = nil
        engine?.abandon()
        if run.isAutomatic, store.string(forKey: Keys.skipped) == offer.build {
            remember(nil)
            return phase = .idle
        }
        phase = .available(offer)
        guard store.string(forKey: Keys.announced) != offer.build else { return }
        if announce(offer) { store.set(offer.build, forKey: Keys.announced) }
    }

    private func settle(_ requirement: UpdateRequirement?) {
        noteCheck()
        remember(nil)
        self.requirement = requirement
        run = nil
        phase = .upToDate
    }

    private func fail(_ problem: UpdateProblem) {
        let wasAutomatic = run?.isAutomatic ?? false
        run = nil
        // A failed check of the day does not take back what was offered.
        if wasAutomatic, case .available = phase { return }
        phase = .failed(problem, phase.offer ?? known)
    }

    // MARK: What is known

    private var resting: UpdatePhase {
        guard let known, isNewer(known), chosenChannel == .beta || !known.isBeta else { return .idle }
        return .available(known)
    }

    /// Never the same version and never an older one, by both numbers.
    private func isNewer(_ offer: UpdateOffer) -> Bool {
        guard let new = Int(offer.build), let own = Int(build), new > own,
              let newVersion = ReleaseVersion(offer.version), let ownVersion = ReleaseVersion(version)
        else { return false }
        return newVersion >= ownVersion
    }

    private func noteCheck() {
        isOutdated = false
        lastCheck = now()
        store.set(now().timeIntervalSince1970, forKey: Keys.lastCheck)
    }

    private func remember(_ offer: UpdateOffer?) {
        known = offer
        if let data = offer.flatMap({ try? JSONEncoder().encode($0) }) {
            store.set(data, forKey: Keys.known)
        } else {
            store.removeValue(forKey: Keys.known)
        }
    }

    /// Consent withdrawn: what runs stops, what was learnt is erased.
    private func forget() {
        stopRun()
        if let engine { engine.forget() } else { eraseTraces() }
        known = nil
        lastCheck = nil
        lastAttempt = nil
        requirement = nil
        phase = .idle
        for key in [Keys.lastCheck, Keys.lastAttempt, Keys.known, Keys.announced, Keys.skipped] { store.removeValue(forKey: key) }
    }
}

extension UpdatePhase {
    var offer: UpdateOffer? {
        switch self {
        case .available(let offer), .downloading(let offer, _), .preparing(let offer, _), .ready(let offer), .installing(let offer): offer
        case .failed(_, let offer): offer
        case .idle, .checking, .upToDate: nil
        }
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Sparkle

/// Sparkle, without its windows, its schedule and its web view
/// (docs/secure-updates.md). This module is the only one that sees it.
///
/// Sparkle opens its own connections. What it may send and to whom is
/// declared in `ConnectedCatalog.updates` and held here: one feed, one place
/// for the files, no profile, no cookie, no language.
@MainActor
public final class SparkleEngine: NSObject, UpdateEngine {
    public var onEvent: @MainActor (UpdateEngineEvent) -> Void = { _ in }

    private let configuration: UpdateConfiguration
    private let identification: String
    private let onExchange: @MainActor (UpdateExchange) -> Void
    private var updater: SPUUpdater?
    private var channel = UpdateChannel.stable

    // The session: what can be answered or stopped at this point of it.
    private var isRunning = false
    private var isAbandoned = false
    private var forgetsAtTheEnd = false
    private var stage = UpdateProblem.Stage.checking
    private var stopCheck: (() -> Void)?
    private var stopDownload: (() -> Void)?
    private var answerOffer: ((SPUUserUpdateChoice) -> Void)?
    private var answerReady: ((SPUUserUpdateChoice) -> Void)?
    /// The update was already prepared by an earlier session.
    private var isAlreadyPrepared = false
    private var expected: UInt64 = 0
    private var received: UInt64 = 0
    private var shownPercent = -1

    public init(
        configuration: UpdateConfiguration, identification: String,
        onExchange: @escaping @MainActor (UpdateExchange) -> Void = { _ in }
    ) {
        self.configuration = configuration
        self.identification = identification
        self.onExchange = onExchange
    }

    // MARK: Commands

    public func begin(channel: UpdateChannel) {
        guard !isRunning else { return }
        self.channel = channel
        isRunning = true
        isAbandoned = false
        stage = .checking
        dropCookies()
        do {
            // Always the check "of the user": the only one that can be
            // stopped and that reports its errors. MONO decides when.
            try started().checkForUpdates()
        } catch {
            report(.failed(.feedUnreadable))
            finish()
        }
    }

    public func accept() {
        guard let answer = answerOffer else { return }
        answerOffer = nil
        if isAlreadyPrepared {
            answerReady = answer
            report(.ready)
        } else {
            stage = .downloading
            answer(.install)
        }
    }

    public func install() {
        guard let answer = answerReady else { return }
        answerReady = nil
        answer(.install)
    }

    public func abandon() {
        guard isRunning, !isAbandoned else { return }
        isAbandoned = true
        if let answer = answerOffer {
            answerOffer = nil
            answer(isAlreadyPrepared ? .skip : .dismiss)
        } else if let answer = answerReady {
            // "Skip" is what cancels a prepared update. "Dismiss" would let
            // Sparkle install it when MONO quits.
            answerReady = nil
            answer(.skip)
        } else {
            // While the file is being unpacked nothing can be stopped: the
            // answer is given when it is ready.
            stopDownload?()
            stopCheck?()
        }
    }

    public func forget() {
        guard !isRunning else { return forgetsAtTheEnd = true }
        forgetsAtTheEnd = false
        Self.eraseTraces()
    }

    /// What Sparkle writes on its own, in MONO's preferences and caches.
    public static func eraseTraces() {
        for key in [
            "SULastCheckTime", "SUHasLaunchedBefore", "SUSkippedVersion", "SUSkippedMajorVersion", "SUSkippedMajorSubreleaseVersion",
            "SUUpdateGroupIdentifier", "SUInitialFailedFeedSigningValidationDate", "SUEnableAutomaticChecks",
            "SUAutomaticallyUpdate", "SUSendProfileInfo",
        ] { UserDefaults.standard.removeObject(forKey: key) }
        guard let identifier = Bundle.main.bundleIdentifier,
              let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        try? FileManager.default.removeItem(at: caches.appendingPathComponent("\(identifier)/org.sparkle-project.Sparkle"))
    }

    private func started() throws -> SPUUpdater {
        if let updater { return updater }
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        updater.userAgentString = identification
        // The system would otherwise add the user's languages.
        updater.httpHeaders = ["Accept-Language": "*"]
        // Info.plist says no to all three; a preference could say otherwise.
        if updater.automaticallyChecksForUpdates { updater.automaticallyChecksForUpdates = false }
        if updater.automaticallyDownloadsUpdates { updater.automaticallyDownloadsUpdates = false }
        if updater.sendsSystemProfile { updater.sendsSystemProfile = false }
        try updater.start()
        self.updater = updater
        return updater
    }

    private func report(_ event: UpdateEngineEvent) {
        if !isAbandoned { onEvent(event) }
    }

    private func finish() {
        guard isRunning else { return }
        isRunning = false
        stopCheck = nil
        stopDownload = nil
        answerOffer = nil
        answerReady = nil
        isAlreadyPrepared = false
        dropCookies()
        if forgetsAtTheEnd { forget() }
        onEvent(.ended)
    }

    /// Sparkle asks for the list without a say on cookies: none is kept, and
    /// one left by a MONO that was killed is not sent back.
    private func dropCookies() {
        for cookie in HTTPCookieStorage.shared.cookies(for: configuration.feed) ?? [] { HTTPCookieStorage.shared.deleteCookie(cookie) }
    }

    private func note(_ host: String?, _ bytes: Int?, _ outcome: UpdateExchange.Outcome) {
        onExchange(UpdateExchange(host: host ?? "", bytes: bytes, outcome: outcome))
    }

    private func progress(_ part: Double, _ event: (Double?) -> UpdateEngineEvent) {
        // One step per percent: a download reports hundreds of times a second.
        let percent = Int(min(max(part, 0), 1) * 100)
        guard percent != shownPercent else { return }
        shownPercent = percent
        report(event(Double(percent) / 100))
    }

    static func offer(_ item: SUAppcastItem) -> UpdateOffer {
        // Text only: MONO has no web view, and shows no HTML as if it were text.
        let isText = ["markdown", "plain-text"].contains(item.itemDescriptionFormat ?? "")
        let notes = isText ? item.itemDescription?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        return UpdateOffer(
            version: item.displayVersionString, build: item.versionString, publishedAt: item.date,
            notes: notes.flatMap { $0.isEmpty ? nil : String($0.prefix(20_000)) },
            bytes: item.contentLength > 0 ? Int64(clamping: item.contentLength) : nil,
            isBeta: item.channel == UpdateChannel.beta.rawValue
        )
    }
}

// MARK: - What Sparkle shows

extension SparkleEngine: SPUUserDriver {
    /// Never asked: MONO has its own consent. The answer is no to everything.
    public func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, sendSystemProfile: false))
    }

    public func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        stopCheck = cancellation
        if isAbandoned { cancellation() }
    }

    public func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        stopCheck = nil
        isAlreadyPrepared = state.stage == .installing
        guard !isAbandoned else { return reply(isAlreadyPrepared ? .skip : .dismiss) }
        guard !item.isInformationOnlyUpdate else {
            report(.failed(.feedUnreadable))
            return reply(.dismiss)
        }
        answerOffer = reply
        report(.found(Self.offer(item)))
    }

    public func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    public func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}

    public func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        stopCheck = nil
        let facts = (error as NSError).userInfo
        var requirement: UpdateRequirement?
        if (facts[SPUNoUpdateFoundReasonKey] as? NSNumber)?.int32Value == SPUNoUpdateFoundReason.systemIsTooOld.rawValue,
           let item = facts[SPULatestAppcastItemFoundKey] as? SUAppcastItem, let system = item.minimumSystemVersion {
            requirement = UpdateRequirement(version: item.displayVersionString, system: system)
        }
        report(.nothingNewer(requirement))
        acknowledgement()
    }

    public func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        let problem = UpdateProblem(error, during: stage)
        let outcome: UpdateExchange.Outcome = switch problem {
        case .offline: .offline
        case .lowData: .lowData
        default: .failed
        }
        switch stage {
        case .checking where problem != .notInstallable: note(configuration.feed.host, nil, outcome)
        case .downloading: note(configuration.archives.host, Int(clamping: received), outcome)
        case .checking, .preparing: break
        }
        report(.failed(problem))
        acknowledgement()
    }

    public func showDownloadInitiated(cancellation: @escaping () -> Void) {
        stage = .downloading
        expected = 0
        received = 0
        shownPercent = -1
        stopDownload = cancellation
        if isAbandoned { cancellation() } else { report(.downloading(nil)) }
    }

    public func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) { expected = expectedContentLength }

    public func showDownloadDidReceiveData(ofLength length: UInt64) {
        received += length
        if expected > 0 { progress(Double(received) / Double(expected)) { .downloading($0) } }
    }

    public func showDownloadDidStartExtractingUpdate() {
        stage = .preparing
        stopDownload = nil
        shownPercent = -1
        report(.preparing(nil))
    }

    public func showExtractionReceivedProgress(_ part: Double) { progress(part) { .preparing($0) } }

    public func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard !isAbandoned else { return reply(.skip) }
        answerReady = reply
        report(.ready)
    }

    public func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {}
    public func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }
    public func dismissUpdateInstallation() {}
}

// MARK: - What Sparkle asks

extension SparkleEngine: SPUUpdaterDelegate {
    private static func refusal(_ reason: String) -> NSError {
        NSError(domain: "MonoUpdates", code: 1, userInfo: [NSLocalizedDescriptionKey: reason])
    }

    /// Only what MONO started. Sparkle has no moment of its own.
    public func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        guard isRunning, updateCheck == .updates else { throw Self.refusal("MONO did not ask for this check") }
    }

    /// Given here because Sparkle would otherwise read a preference first.
    public func feedURLString(for updater: SPUUpdater) -> String? { configuration.feed.absoluteString }

    public func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        channel == .beta ? [UpdateChannel.beta.rawValue] : []
    }

    public func feedParameters(for updater: SPUUpdater, sendingSystemProfile sendingProfile: Bool) -> [[String: String]] { [] }
    public func allowedSystemProfileKeys(for updater: SPUUpdater) -> [String]? { [] }
    public func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool { false }

    public func updater(_ updater: SPUUpdater, didFinishLoading appcast: SUAppcast) {
        dropCookies()
        note(configuration.feed.host, nil, .answered)
    }

    public func updater(_ updater: SPUUpdater, shouldProceedWithUpdate item: SUAppcastItem, updateCheck: SPUUpdateCheck) throws {
        guard configuration.allows(item.fileURL) else { throw Self.refusal("The file is not where MONO publishes") }
    }

    /// The notes are in the signed list, never at another address.
    public func updater(_ updater: SPUUpdater, shouldDownloadReleaseNotesForUpdate updateItem: SUAppcastItem) -> Bool { false }

    public func updater(_ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem, with request: NSMutableURLRequest) {
        request.allowsConstrainedNetworkAccess = false
        request.httpShouldHandleCookies = false
    }

    public func updater(_ updater: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
        note(configuration.archives.host, Int(clamping: received), .answered)
    }

    public func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        // Sparkle finishes its own bookkeeping after this call.
        Task { finish() }
    }
}

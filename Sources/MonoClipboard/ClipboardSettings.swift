// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Observation

/// Clipboard's user preferences. Each property persists as soon as it changes
/// and is read by the running module on every capture, so a setting takes
/// effect immediately.
@MainActor
@Observable
public final class ClipboardSettings {
    private enum Keys {
        static let paused = PreferenceKey("clipboard.paused", default: false)
        static let pauseResumeAt = PreferenceKey("clipboard.pauseResumeAt", default: 0.0)
        static let autoResumeMinutes = PreferenceKey("clipboard.autoResumeMinutes", default: 0)
        static let capturesText = PreferenceKey("clipboard.capturesText", default: true)
        static let capturesLinks = PreferenceKey("clipboard.capturesLinks", default: true)
        static let capturesImages = PreferenceKey("clipboard.capturesImages", default: true)
        static let capturesFiles = PreferenceKey("clipboard.capturesFiles", default: true)
        static let detectsColors = PreferenceKey("clipboard.detectsColors", default: true)
        static let keepsRichText = PreferenceKey("clipboard.keepsRichText", default: true)
        static let filtersSensitive = PreferenceKey("clipboard.filtersSensitiveContent", default: true)
        static let oneTimeCodes = PreferenceKey("clipboard.oneTimeCodes", default: OneTimeCodeHandling.expire.rawValue)
        static let oneTimeCodeMinutes = PreferenceKey("clipboard.oneTimeCodeMinutes", default: 5)
        static let excludedApps = PreferenceKey("clipboard.excludedApps", default: "")
        static let maxItems = PreferenceKey("clipboard.maxItems", default: 500)
        static let maxAgeDays = PreferenceKey("clipboard.maxAgeDays", default: 30)
        static let maxImageMegabytes = PreferenceKey("clipboard.maxImageMegabytes", default: 8)
        static let maxTextKilobytes = PreferenceKey("clipboard.maxTextKilobytes", default: 512)
        static let maxTotalMegabytes = PreferenceKey("clipboard.maxTotalMegabytes", default: 250)
        static let islandFeedback = PreferenceKey("clipboard.showsIslandFeedback", default: true)
        static let islandPreview = PreferenceKey("clipboard.showsPreviewOnIsland", default: false)
    }

    /// Password managers whose copies are never recorded, even when they
    /// forget to mark them as concealed. The user can edit the list.
    public static let defaultExcludedBundleIDs: [String] = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.apple.Passwords",
        "com.apple.keychainaccess",
        "com.bitwarden.desktop",
        "com.dashlane.dashlanephonefinal",
        "com.lastpass.LastPass",
        "com.markmcguill.strongbox.mac",
        "in.sinew.Enpass-Desktop",
        "me.proton.pass.electron",
        "org.keepassxc.keepassxc",
    ]

    /// Names for the default exclusions, shown when the application is not
    /// installed and the system cannot supply one.
    public static let knownAppNames: [String: String] = [
        "com.1password.1password": "1Password",
        "com.agilebits.onepassword7": "1Password 7",
        "com.apple.Passwords": "Passwords",
        "com.apple.keychainaccess": "Keychain Access",
        "com.bitwarden.desktop": "Bitwarden",
        "com.dashlane.dashlanephonefinal": "Dashlane",
        "com.lastpass.LastPass": "LastPass",
        "com.markmcguill.strongbox.mac": "Strongbox",
        "in.sinew.Enpass-Desktop": "Enpass",
        "me.proton.pass.electron": "Proton Pass",
        "org.keepassxc.keepassxc": "KeePassXC",
    ]

    @ObservationIgnored private let store: any PreferencesStoring

    /// Capture is paused by the user. Nothing is read from the pasteboard.
    public var isPaused: Bool {
        didSet { store[Keys.paused] = isPaused }
    }

    /// When a timed pause ends. `nil` for a pause without an end.
    public var pauseResumeDate: Date? {
        didSet { store[Keys.pauseResumeAt] = pauseResumeDate?.timeIntervalSince1970 ?? 0 }
    }

    /// How long "Pause" lasts when it is switched on. 0 means until resumed by hand.
    public var autoResumeMinutes: Int {
        didSet { store[Keys.autoResumeMinutes] = autoResumeMinutes }
    }

    public var capturesText: Bool { didSet { store[Keys.capturesText] = capturesText } }
    public var capturesLinks: Bool { didSet { store[Keys.capturesLinks] = capturesLinks } }
    public var capturesImages: Bool { didSet { store[Keys.capturesImages] = capturesImages } }
    public var capturesFiles: Bool { didSet { store[Keys.capturesFiles] = capturesFiles } }
    /// Recognise colours in copied text. When off, a colour is ordinary text.
    public var detectsColors: Bool { didSet { store[Keys.detectsColors] = detectsColors } }
    /// Keep the RTF and HTML versions of a copied text when they are small.
    public var keepsRichText: Bool { didSet { store[Keys.keepsRichText] = keepsRichText } }
    /// Skip content that looks like a secret (see `SensitiveContentDetector`).
    public var filtersSensitiveContent: Bool { didSet { store[Keys.filtersSensitive] = filtersSensitiveContent } }
    /// What happens to a copy that looks like a one-time code (see
    /// `OneTimeCodeDetector`). Its own setting: it works whether or not the
    /// secret filter above is on. Default: recorded, then removed by itself.
    public var oneTimeCodeHandling: OneTimeCodeHandling {
        didSet { store[Keys.oneTimeCodes] = oneTimeCodeHandling.rawValue }
    }
    /// Minutes such an item stays when the handling is `.expire`.
    public var oneTimeCodeMinutes: Int { didSet { store[Keys.oneTimeCodeMinutes] = oneTimeCodeMinutes } }

    /// Bundle identifiers whose copies are never recorded. Sorted, unique.
    public var excludedBundleIDs: [String] {
        didSet { store[Keys.excludedApps] = excludedBundleIDs.joined(separator: "\n") }
    }

    public var maxItems: Int { didSet { store[Keys.maxItems] = maxItems } }
    /// 0 keeps items until another limit removes them.
    public var maxAgeDays: Int { didSet { store[Keys.maxAgeDays] = maxAgeDays } }
    public var maxImageMegabytes: Int { didSet { store[Keys.maxImageMegabytes] = maxImageMegabytes } }
    public var maxTextKilobytes: Int { didSet { store[Keys.maxTextKilobytes] = maxTextKilobytes } }
    public var maxTotalMegabytes: Int { didSet { store[Keys.maxTotalMegabytes] = maxTotalMegabytes } }

    /// Show "Copied" on the Island when something is captured.
    public var showsIslandFeedback: Bool { didSet { store[Keys.islandFeedback] = showsIslandFeedback } }
    /// Let the Island show an excerpt of the latest text. Off by default:
    /// the Island is visible to anyone looking at the screen.
    public var showsPreviewOnIsland: Bool { didSet { store[Keys.islandPreview] = showsPreviewOnIsland } }

    public init(store: any PreferencesStoring) {
        self.store = store
        isPaused = store[Keys.paused]
        let resumeAt = store[Keys.pauseResumeAt]
        pauseResumeDate = resumeAt > 0 ? Date(timeIntervalSince1970: resumeAt) : nil
        autoResumeMinutes = store[Keys.autoResumeMinutes]
        capturesText = store[Keys.capturesText]
        capturesLinks = store[Keys.capturesLinks]
        capturesImages = store[Keys.capturesImages]
        capturesFiles = store[Keys.capturesFiles]
        detectsColors = store[Keys.detectsColors]
        keepsRichText = store[Keys.keepsRichText]
        filtersSensitiveContent = store[Keys.filtersSensitive]
        // An unknown stored value (a later version's, a damaged file) falls
        // back to the default rather than to "keep".
        oneTimeCodeHandling = OneTimeCodeHandling(rawValue: store[Keys.oneTimeCodes]) ?? .expire
        oneTimeCodeMinutes = store[Keys.oneTimeCodeMinutes]
        // A stored empty string is a deliberate empty list; nothing stored means defaults.
        if let stored = store.string(forKey: Keys.excludedApps.name) {
            excludedBundleIDs = stored.split(separator: "\n").map(String.init)
        } else {
            excludedBundleIDs = Self.defaultExcludedBundleIDs
        }
        maxItems = store[Keys.maxItems]
        maxAgeDays = store[Keys.maxAgeDays]
        maxImageMegabytes = store[Keys.maxImageMegabytes]
        maxTextKilobytes = store[Keys.maxTextKilobytes]
        maxTotalMegabytes = store[Keys.maxTotalMegabytes]
        showsIslandFeedback = store[Keys.islandFeedback]
        showsPreviewOnIsland = store[Keys.islandPreview]
    }

    // MARK: Excluded applications

    public func addExcludedApp(_ bundleID: String) {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !excludedBundleIDs.contains(trimmed) else { return }
        excludedBundleIDs = (excludedBundleIDs + [trimmed]).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    public func removeExcludedApp(_ bundleID: String) {
        excludedBundleIDs.removeAll { $0 == bundleID }
    }

    public func restoreDefaultExcludedApps() {
        excludedBundleIDs = Self.defaultExcludedBundleIDs
    }

    // MARK: Derived values

    public var capturePolicy: ClipboardCapturePolicy {
        var policy = ClipboardCapturePolicy()
        var kinds = Set<ClipboardContentKind>()
        if capturesText { kinds.insert(.text) }
        if capturesLinks { kinds.insert(.link) }
        if capturesImages { kinds.insert(.image) }
        if capturesFiles { kinds.insert(.file) }
        if detectsColors { kinds.insert(.color) }
        policy.enabledKinds = kinds
        policy.keepsRichText = keepsRichText
        policy.filtersSensitiveContent = filtersSensitiveContent
        policy.oneTimeCodes = oneTimeCodeHandling
        policy.oneTimeCodeLifetime = TimeInterval(Self.clamped(oneTimeCodeMinutes, to: Self.oneTimeCodeMinutesRange)) * 60
        policy.excludedBundleIDs = Set(excludedBundleIDs)
        policy.maxTextBytes = Self.clamped(maxTextKilobytes, to: Self.textKilobytesRange) * 1024
        policy.maxImageBytes = Self.clamped(maxImageMegabytes, to: Self.imageMegabytesRange) * 1024 * 1024
        return policy
    }

    public var retentionPolicy: ClipboardRetentionPolicy {
        ClipboardRetentionPolicy(
            maxItems: Self.clamped(maxItems, to: Self.itemsRange),
            maxAge: maxAgeDays > 0 ? TimeInterval(Self.clamped(maxAgeDays, to: Self.ageDaysRange)) * 86_400 : nil,
            maxTotalBytes: Self.clamped(maxTotalMegabytes, to: Self.totalMegabytesRange) * 1024 * 1024
        )
    }

    // Widest values the derived policies accept. The settings pane offers
    // narrower choices; these bounds exist so that a value written by hand
    // or by a damaged preferences file can neither overflow the arithmetic
    // above (a crash at every copy) nor switch a limit off.
    static let textKilobytesRange = 1...(64 * 1024)
    static let imageMegabytesRange = 1...1024
    static let totalMegabytesRange = 1...(1024 * 1024)
    static let itemsRange = 1...1_000_000
    static let ageDaysRange = 1...36_500
    static let oneTimeCodeMinutesRange = 1...60

    static func clamped(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

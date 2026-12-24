// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import Observation

public enum AppAppearance: String, CaseIterable, Sendable, PreferenceValue {
    case system
    case light
    case dark

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

public enum AppLanguage: String, CaseIterable, Sendable, PreferenceValue {
    case system
    case english = "en"
    case french = "fr"
}

extension MonoMotionPreference: PreferenceValue {}
extension MonoTransparencyPreference: PreferenceValue {}

/// Application-level preferences. Every property persists when it changes;
/// `AppController` observes this object and applies changes immediately.
@MainActor
@Observable
public final class AppSettings {
    private enum Keys {
        static let appearance = PreferenceKey("app.appearance", default: AppAppearance.system)
        static let motion = PreferenceKey("app.motion", default: MonoMotionPreference.system)
        static let transparency = PreferenceKey("app.transparency", default: MonoTransparencyPreference.system)
        static let showMenuBarIcon = PreferenceKey("app.showMenuBarIcon", default: true)
        static let language = PreferenceKey("app.language", default: AppLanguage.system)
        static let onboarding = PreferenceKey("app.hasCompletedOnboarding", default: false)
        /// Raw value of the last step of the welcome tour the user saw.
        /// Absent until the tour has been shown, and again once it is finished.
        static let onboardingStep = "app.onboarding.step"
        static let onboardingDeferred = PreferenceKey("app.onboarding.deferred", default: false)
    }

    @ObservationIgnored private let store: any PreferencesStoring

    public var appearance: AppAppearance { didSet { store[Keys.appearance] = appearance } }
    public var motion: MonoMotionPreference { didSet { store[Keys.motion] = motion } }
    public var transparency: MonoTransparencyPreference { didSet { store[Keys.transparency] = transparency } }
    public var showMenuBarIcon: Bool { didSet { store[Keys.showMenuBarIcon] = showMenuBarIcon } }
    public var language: AppLanguage { didSet { store[Keys.language] = language } }
    /// Set only by an explicit action of the user at the end of the welcome
    /// tour. Closing the window or quitting MONO never sets it.
    public var hasCompletedOnboarding: Bool { didSet { store[Keys.onboarding] = hasCompletedOnboarding } }
    /// The step of the welcome tour to come back to, while it is unfinished.
    public var onboardingStep: Int? {
        didSet {
            if let onboardingStep {
                store.set(onboardingStep, forKey: Keys.onboardingStep)
            } else {
                store.removeValue(forKey: Keys.onboardingStep)
            }
        }
    }

    /// The user closed the unfinished tour: it waits to be asked for.
    public var isOnboardingDeferred: Bool { didSet { store[Keys.onboardingDeferred] = isOnboardingDeferred } }

    public init(store: any PreferencesStoring) {
        self.store = store
        appearance = store[Keys.appearance]
        motion = store[Keys.motion]
        transparency = store[Keys.transparency]
        showMenuBarIcon = store[Keys.showMenuBarIcon]
        language = store[Keys.language]
        hasCompletedOnboarding = store[Keys.onboarding]
        onboardingStep = store.int(forKey: Keys.onboardingStep)
        isOnboardingDeferred = store[Keys.onboardingDeferred]
    }
}

/// Applies the language preference through the standard per-app mechanism:
/// the `AppleLanguages` key in the app's own defaults domain. macOS reads it at
/// launch, so a change takes effect after MONO is relaunched. Nothing global is touched.
@MainActor
public enum LanguageApplier {
    static let key = "AppleLanguages"

    public static func apply(_ language: AppLanguage, to defaults: UserDefaults = .standard) {
        switch language {
        case .system: defaults.removeObject(forKey: key)
        case .english, .french: defaults.set([language.rawValue], forKey: key)
        }
    }

    /// The language MONO is actually running in right now.
    public static var activeLanguageCode: String {
        Bundle.main.preferredLocalizations.first ?? "en"
    }

    /// True when the stored preference differs from what this process launched with.
    public static func needsRelaunch(for language: AppLanguage) -> Bool {
        let wanted = language == .system ? nil : language.rawValue
        return launchOverride != wanted
    }

    /// The override in effect when the process started. Captured once.
    private static let launchOverride: String? = {
        let domain = Bundle.main.bundleIdentifier ?? AppInfo.fallbackBundleIdentifier
        let stored = UserDefaults.standard.persistentDomain(forName: domain)?[key] as? [String]
        return stored?.first
    }()

    /// Call once at launch, before any preference is changed.
    public static func captureLaunchState() { _ = launchOverride }
}

/// Facts about the running build, read from the bundle.
public struct AppInfo: Sendable {
    public let version: String
    public let build: String
    public let bundleIdentifier: String
    public let bundlePath: String
    /// False when run as a bare executable (`swift run`), where bundle-only
    /// features (login item, localisation, URL scheme) are unavailable.
    public let isBundled: Bool

    public static let fallbackBundleIdentifier = "studio.sedra.mono"

    public init(bundle: Bundle = .main) {
        let info = bundle.infoDictionary ?? [:]
        version = info["CFBundleShortVersionString"] as? String ?? "0.1.0-dev"
        build = info["CFBundleVersion"] as? String ?? "0"
        bundleIdentifier = bundle.bundleIdentifier ?? Self.fallbackBundleIdentifier
        bundlePath = bundle.bundlePath
        isBundled = bundle.bundleIdentifier != nil && bundle.bundlePath.hasSuffix(".app")
    }
}

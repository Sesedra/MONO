// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoDesignSystem
import SwiftUI

// The app's surfaces on their own, for off-screen renders (`MonoSnapshots`).
// Each is the real view, given real services; nothing here is shown by MONO.

/// One section of MONO Control, without the window around it.
public struct SettingsPanePreview: View {
    private let services: AppServices
    private let section: SettingsSection
    private let navigation = SettingsNavigation()

    public init(services: AppServices, section: SettingsSection) {
        self.services = services
        self.section = section
    }

    public var body: some View {
        SettingsDetailView(section: section, services: services, navigation: navigation, actions: nil)
            .background(MonoColor.windowBackground)
    }
}

/// MONO Control's sidebar and one section, as the window lays them out.
public struct SettingsWindowPreview: View {
    private let services: AppServices
    private let navigation = SettingsNavigation()

    public init(services: AppServices, section: SettingsSection) {
        self.services = services
        navigation.selection = section
    }

    public var body: some View {
        SettingsRootView(services: services, navigation: navigation, actions: nil)
    }
}

/// The menu bar popover's content.
public struct QuickPanelPreview: View {
    private let services: AppServices
    private let maxHeight: CGFloat

    /// - Parameter maxHeight: what the display leaves under its menu bar.
    public init(services: AppServices, maxHeight: CGFloat = .infinity) {
        self.services = services
        self.maxHeight = maxHeight
    }

    public var body: some View {
        QuickPanelView(services: services, openSettings: { _ in }, quit: {}, maxHeight: maxHeight)
            .background(MonoColor.windowBackground)
    }
}

/// One step of the welcome tour, 0 (welcome) to 4 (ready).
public struct OnboardingPreview: View {
    private let services: AppServices
    private let step: OnboardingStep

    public static let stepNames = OnboardingStep.allCases.map { "\($0)" }

    public init(services: AppServices, step: Int) {
        self.services = services
        self.step = OnboardingStep(rawValue: step) ?? .welcome
    }

    public var body: some View {
        OnboardingView(services: services, initialStep: step, finish: {})
    }
}

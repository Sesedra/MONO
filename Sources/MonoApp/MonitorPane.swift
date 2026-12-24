// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoDesignSystem
import MonoMonitor
import SwiftUI

/// MONO Control ▸ Monitor. Every control writes to `MonitorSettings`, which
/// persists at once and tells the running module.
///
/// `header` is for what the app shell owns: the module's on/off row, its
/// failure state and the link to the shortcut editor.
public struct MonitorPane<Header: View>: View {
    @Bindable private var settings: MonitorSettings
    private let header: Header

    public init(settings: MonitorSettings, @ViewBuilder header: () -> Header) {
        self.settings = settings
        self.header = header()
    }

    public var body: some View {
        SettingsForm {
            header
            panelSection
            menuBarSection
        }
    }

    private var panelSection: some View {
        Section {
            SettingsRow("Refresh", subtitle: "How often the open panel takes a reading.") {
                refreshPicker("Refresh", selection: $settings.refresh, options: MonitorSettings.refreshOptions)
            }
            ForEach(MonitorMetric.allCases) { metric in
                let title = LocalizedStringKey(metric.title)
                SettingsRow(title, subtitle: metric == .battery ? "Only on a Mac that has one." : nil) {
                    MonoToggle(title, isOn: Binding(
                        get: { settings.metrics.contains(metric) }, set: { settings.setShown(metric, $0) }
                    ))
                }
            }
        } header: {
            Text("Panel")
        }
    }

    private var menuBarSection: some View {
        Section {
            SettingsRow("Show readings in the menu bar", subtitle: "Beside the MONO icon: hold ⌘ and drag to move them. They are read for as long as they are shown.") {
                MonoToggle("Show readings in the menu bar", isOn: $settings.showsInMenuBar)
            }
            SettingsRow("Readings", subtitle: "Up to three.") {
                Menu {
                    ForEach(MonitorMetric.allCases) { metric in
                        let isChosen = settings.menuBarMetrics.contains(metric)
                        Toggle(LocalizedStringKey(metric.title), isOn: Binding(
                            get: { isChosen }, set: { settings.setInMenuBar(metric, $0) }
                        ))
                        .disabled(!settings.canSetInMenuBar(metric, !isChosen))
                    }
                } label: {
                    Text(verbatim: settings.orderedMenuBarMetrics.map(\.localizedTitle).joined(separator: ", "))
                }
                .fixedSize()
                .disabled(!settings.showsInMenuBar)
                .accessibilityLabel("Readings")
            }
            SettingsRow("Refresh", subtitle: "Slower than the panel, to spare the battery.") {
                refreshPicker(
                    "Refresh the menu bar", selection: $settings.menuBarRefresh, options: MonitorSettings.menuBarRefreshOptions
                )
                .disabled(!settings.showsInMenuBar)
            }
        } header: {
            Text("Menu bar")
        } footer: {
            SettingsFootnote("MONO reads the system only while something shows a reading. Histories stay in memory and are never written to disk. Temperature, fans and power are not shown: macOS has no public API for them.")
        }
    }

    private func refreshPicker(_ label: LocalizedStringKey, selection: Binding<Int>, options: [Int]) -> some View {
        Picker(label, selection: selection) {
            ForEach(options, id: \.self) { seconds in
                if seconds == 1 { Text("Every second").tag(seconds) } else { Text("Every \(seconds) seconds").tag(seconds) }
            }
        }
        .labelsHidden()
        .fixedSize()
    }
}

public extension MonitorPane where Header == EmptyView {
    init(settings: MonitorSettings) { self.init(settings: settings) { EmptyView() } }
}

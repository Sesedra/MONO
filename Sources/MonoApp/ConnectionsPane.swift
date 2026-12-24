// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import MonoIsland
import MonoNetwork
import SwiftUI

/// MONO Control ▸ Connections: every feature that uses the Internet, what it
/// sends and to whom, its switch, and what was exchanged.
struct ConnectionsPane: View {
    let services: AppServices

    private var consent: ConnectedConsent { services.connectedConsent }

    var body: some View {
        SettingsForm {
            Section {
                SettingsRow(
                    "MONO works without the Internet",
                    subtitle: "Each feature below is off until you turn it on. It then asks one service, and only for what is written here.",
                    symbol: "network"
                ) {
                    Button("Turn Everything Off") { services.withdrawAllConnections() }
                        .buttonStyle(.mono(.secondary))
                        .disabled(!ConnectedCatalog.all.contains(where: consent.isAllowed))
                }
            } footer: {
                SettingsFootnote("Any service you reach sees the Internet address of your connection, as every website does. MONO adds its name and version, and nothing about you: no account, no identifier, no cookie.")
            }
            ForEach(ConnectedCatalog.all) { feature in
                Section {
                    ConnectedFeatureRows(feature: feature, services: services)
                    if feature == ConnectedCatalog.weather, consent.isAllowed(feature) {
                        WeatherTownRows(settings: services.weatherSettings, service: services.network)
                    }
                } header: {
                    HStack(spacing: MonoSpacing.sm) {
                        Text(LocalizedStringKey(feature.title))
                        if feature.isExperimental { MonoTag("Experimental") }
                    }
                } footer: {
                    if !services.canConnect(feature) {
                        SettingsFootnote("This copy of MONO cannot update itself")
                    }
                    if feature.isExperimental {
                        SettingsFootnote("Only in this private build. The rights on online lyrics are not settled, so the public version does not have this feature.")
                    }
                }
            }
            ConnectionsJournal(network: services.network)
        }
    }
}

private struct ConnectedFeatureRows: View {
    let feature: ConnectedFeature
    let services: AppServices
    @Environment(\.openURL) private var openURL

    var body: some View {
        let title = LocalizedStringKey(feature.title)
        SettingsRow(LocalizedStringKey(feature.purpose)) {
            MonoToggle(title, isOn: Binding(
                get: { services.connectedConsent.isAllowed(feature) },
                set: { services.setConnected(feature, $0) }
            ))
            .disabled(!services.canConnect(feature) && !services.connectedConsent.isAllowed(feature))
        }
        // What leaves and who receives it, read together, beside the switch.
        HStack(alignment: .center, spacing: MonoSpacing.lg) {
            ConnectedDisclosure(feature: feature).accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if let terms = feature.terms {
                Button("Its Terms…") { openURL(terms) }
                    .buttonStyle(.mono(.secondary))
                    .accessibilityLabel(Text("Terms of \(feature.service)"))
            }
        }
    }
}

/// "Sends … To …": the two sentences of the catalogue, in MONO Control, in the
/// update pane and in the welcome tour.
struct ConnectedDisclosure: View {
    let feature: ConnectedFeature

    var body: some View {
        VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
            line("Sends", feature.sends)
            line("To", feature.service)
        }
    }

    private func line(_ title: LocalizedStringKey, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.tight) {
            Text(title).monoText(.captionEmphasised).fixedSize()
            Text(LocalizedStringKey(value))
                .monoText(.caption, .secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The town, typed by the user: MONO does not ask where the Mac is.
struct WeatherTownRows: View {
    @Bindable var settings: WeatherSettings
    let service: any ConnectedServing
    /// For the welcome tour: the town alone, and the first few answers.
    var isBrief = false
    @ViewState private var text = ""
    @ViewState private var result: WeatherQuestions.Search?
    @ViewState private var isSearching = false

    var body: some View {
        SettingsRow("Town", subtitle: settings.place.map { "\($0.name), \($0.region)" } ?? "None yet. MONO does not ask macOS where you are.") {
            HStack(spacing: MonoSpacing.sm) {
                TextField("Town", text: $text, prompt: Text("Lisbon"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 150)
                    .onSubmit(search)
                Button("Search", action: search)
                    .buttonStyle(.mono(.secondary))
                    .disabled(isSearching || text.trimmingCharacters(in: .whitespaces).count < 2)
            }
        }
        switch result {
        case .found(let towns):
            ForEach(isBrief ? Array(towns.prefix(3)) : towns) { town in
                // As data: a name from a server is neither Markdown nor a key.
                SettingsRow("\(town.name)", subtitle: "\(town.region)") {
                    Button("Choose") {
                        settings.place = town
                        result = nil
                        text = ""
                    }
                    .buttonStyle(.mono(.secondary))
                    .accessibilityLabel(Text("Choose \(town.name), \(town.region)"))
                }
            }
        case .nothing: SettingsFootnote("No town of that name.")
        case .offline: SettingsFootnote("No connection. Try again later.")
        case .lowData: SettingsFootnote("Low Data Mode is on: MONO sends nothing on this connection.")
        case .limited: SettingsFootnote("Asked enough for now. Try again in an hour.")
        case .failed: SettingsFootnote("The search did not work. Try again later.")
        case nil: EmptyView()
        }
        if !isBrief {
            SettingsRow("Temperature") {
                Picker("Temperature", selection: $settings.unit) {
                    Text("As on this Mac").tag(WeatherUnit.automatic)
                    Text(verbatim: "°C").tag(WeatherUnit.celsius)
                    Text(verbatim: "°F").tag(WeatherUnit.fahrenheit)
                }
                .labelsHidden()
                .fixedSize()
            }
        }
    }

    private func search() {
        guard !isSearching else { return }
        isSearching = true
        Task {
            result = await WeatherQuestions.towns(named: text, language: LanguageApplier.activeLanguageCode, from: service)
            isSearching = false
        }
    }
}

/// What was exchanged since MONO was opened: when, with whom, how much.
struct ConnectionsJournal: View {
    let network: NetworkService
    private static let shown = 10

    var body: some View {
        Section {
            if network.journal.isEmpty {
                SettingsRow("Nothing was sent")
            }
            ForEach(network.journal.suffix(Self.shown).reversed()) { entry in
                SettingsRow(LocalizedStringKey(Self.title(entry)), subtitle: LocalizedStringKey(entry.host)) {
                    HStack(spacing: MonoSpacing.md) {
                        Text(LocalizedStringKey(Self.outcome(entry.outcome)))
                        if entry.isSizeKnown { Text(verbatim: ByteCountFormatter.string(fromByteCount: Int64(entry.bytes), countStyle: .file)) }
                        Text(entry.date, format: .dateTime.hour().minute())
                    }
                    .font(MonoFont.caption.monospacedDigit())
                    .foregroundStyle(MonoColor.textSecondary)
                }
                .separateControls(false)
            }
        } header: {
            Text("Since MONO was opened")
        } footer: {
            SettingsFootnote("Kept in memory only, and forgotten when MONO quits. It says that something was asked, never what.")
        }
    }

    static func title(_ entry: NetworkService.JournalEntry) -> String {
        ConnectedCatalog.all.first { $0.id == entry.feature }?.title ?? entry.feature
    }

    static func outcome(_ outcome: NetworkService.JournalEntry.Outcome) -> String {
        switch outcome {
        case .answered: "Received"
        case .unchanged: "Nothing new"
        case .notFound: "Not found"
        case .offline: "No connection"
        case .lowData: "Low Data Mode"
        case .limited: "Asked to wait"
        case .failed: "Failed"
        }
    }
}

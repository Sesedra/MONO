// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoClipboard
import MonoCore
import MonoDesignSystem
import SwiftUI
import UniformTypeIdentifiers

/// MONO Control ▸ Clipboard. Every control writes to `ClipboardSettings`
/// (persisted at once, read by the running module on its next capture) or
/// calls the `ClipboardHandle`.
///
/// `header` is for what the app shell owns: the module's on/off row, its
/// failure state and its shortcut. It is placed before the pane's sections.
public struct ClipboardPane<Header: View>: View {
    @Bindable var settings: ClipboardSettings
    let clipboard: ClipboardHandle
    let header: Header

    @ViewState private var storageBytes: Int64?
    @ViewState private var isConfirmingClear = false
    @ViewState private var appNames: [String: String] = [:]

    public init(settings: ClipboardSettings, clipboard: ClipboardHandle, @ViewBuilder header: () -> Header) {
        self.settings = settings
        self.clipboard = clipboard
        self.header = header()
    }

    public var body: some View {
        SettingsForm {
            header
            captureSection
            kindsSection
            privacySection
            excludedAppsSection
            retentionSection
            islandSection
            storageSection
        }
        .task(id: clipboard.revision) { storageBytes = await clipboard.storageByteCount() }
        .task(id: settings.excludedBundleIDs) { appNames = Self.resolveNames(settings.excludedBundleIDs) }
        .confirmationDialog("Clear clipboard history?", isPresented: $isConfirmingClear) {
            Button("Clear History", role: .destructive) {
                Task {
                    await clipboard.clear()
                    storageBytes = await clipboard.storageByteCount()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every item, favourites included, is removed from MONO's history and from its files. This cannot be undone. Backups and snapshots made earlier are not MONO's to change.")
        }
    }

    // MARK: Capture

    private var captureSection: some View {
        Section {
            SettingsRow(
                "Pause capture",
                subtitle: "While paused, MONO does not look at the clipboard. What you copy meanwhile is never added later."
            ) {
                MonoToggle("Pause capture", isOn: Binding(
                    get: { clipboard.isPaused },
                    set: { paused in
                        let minutes = settings.autoResumeMinutes
                        clipboard.setPaused(paused, for: paused && minutes > 0 ? TimeInterval(minutes) * 60 : nil)
                    }
                ))
            }
            if clipboard.isPaused, let until = clipboard.pausedUntil {
                SettingsRow("Capture resumes at \(until.formatted(date: .omitted, time: .shortened))", symbol: "clock")
            }
            SettingsRow("Resume automatically", subtitle: "How long a pause lasts when you switch it on.") {
                optionPicker("Resume automatically", selection: $settings.autoResumeMinutes, options: [
                    (0, "Never"), (5, "After 5 minutes"), (15, "After 15 minutes"), (60, "After 1 hour"),
                ])
            }
            if clipboard.isRunning, clipboard.availability != .available {
                ErrorStateView(
                    title: "macOS is not letting MONO read the clipboard",
                    message: String(localized: "Choose Allow for MONO in System Settings ▸ Privacy & Security ▸ Paste from Other Apps.")
                )
            }
        } header: {
            Text("Capture")
        }
    }

    private var kindsSection: some View {
        Section {
            SettingsRow("Text", symbol: "text.alignleft") { MonoToggle("Text", isOn: $settings.capturesText) }
            SettingsRow("Links", symbol: "link") { MonoToggle("Links", isOn: $settings.capturesLinks) }
            SettingsRow("Images", subtitle: "Stored as files, with a small thumbnail.", symbol: "photo") {
                MonoToggle("Images", isOn: $settings.capturesImages)
            }
            SettingsRow("Files", subtitle: "Only the path is kept. The file is never copied or opened.", symbol: "doc") {
                MonoToggle("Files", isOn: $settings.capturesFiles)
            }
            SettingsRow("Detect colours", subtitle: "Show a swatch for hex, rgb() and hsl() values.", symbol: "paintpalette") {
                MonoToggle("Detect colours", isOn: $settings.detectsColors)
            }
            SettingsRow("Keep formatting", subtitle: "Store the rich version of a copied text when it is small.", symbol: "textformat") {
                MonoToggle("Keep formatting", isOn: $settings.keepsRichText)
            }
        } header: {
            Text("What is recorded")
        }
    }

    // MARK: Privacy

    private var privacySection: some View {
        Section {
            SettingsRow(
                "Skip likely secrets",
                subtitle: "Private keys, card numbers, access tokens and long random strings are not stored.",
                symbol: "key"
            ) {
                MonoToggle("Skip likely secrets", isOn: $settings.filtersSensitiveContent)
            }
            SettingsRow(
                "One-time codes",
                subtitle: "A verification code copied on its own, or the short message that carries one.",
                symbol: "number"
            ) {
                Picker("One-time codes", selection: $settings.oneTimeCodeHandling) {
                    Text("Keep").tag(OneTimeCodeHandling.keep)
                    Text("Forget after a delay").tag(OneTimeCodeHandling.expire)
                    Text("Never record").tag(OneTimeCodeHandling.skip)
                }
                .labelsHidden()
                .fixedSize()
            }
            if settings.oneTimeCodeHandling == .expire {
                SettingsRow(
                    "Forget a code after",
                    subtitle: "It is recorded, usable at once, then removed from the history by itself. A favourite is kept."
                ) {
                    optionPicker("Forget a code after", selection: $settings.oneTimeCodeMinutes, options: ClipboardPaneCopy.codeDelays)
                }
            }
        } header: {
            Text("Sensitive content")
        } footer: {
            SettingsFootnote(LocalizedStringKey(ClipboardPaneCopy.sensitiveFootnote(for: settings.oneTimeCodeHandling)))
        }
    }

    private var excludedAppsSection: some View {
        Section {
            if settings.excludedBundleIDs.isEmpty {
                SettingsRow("No application is excluded", symbol: "app.dashed")
            }
            ForEach(settings.excludedBundleIDs, id: \.self) { bundleID in
                let name = appNames[bundleID] ?? ClipboardSettings.knownAppNames[bundleID]
                SettingsRow(
                    LocalizedStringKey(name ?? bundleID),
                    subtitle: name == nil ? nil : LocalizedStringKey(bundleID),
                    symbol: "app"
                ) {
                    // Named: one "Remove" per application reads alike (QA3-15).
                    MonoIconButton(symbol: "minus.circle", label: "Remove \(name ?? bundleID) from the excluded applications") {
                        settings.removeExcludedApp(bundleID)
                    }
                }
            }
            SettingsRow("Add an application", subtitle: "Copies made while it is in front are never recorded.") {
                HStack(spacing: MonoSpacing.sm) {
                    Button("Restore Defaults") { settings.restoreDefaultExcludedApps() }
                        .buttonStyle(.mono(.quiet))
                    Menu("Add…") {
                        ForEach(Self.runningApplications(excluding: settings.excludedBundleIDs), id: \.bundleID) { app in
                            Button(app.name) { settings.addExcludedApp(app.bundleID) }
                        }
                        Divider()
                        Button("Choose an Application…") { chooseApplication() }
                    }
                    .fixedSize()
                }
            }
            // A button and a menu: two elements, not one (QA-U5).
            .separateControls()
        } header: {
            Text("Excluded applications")
        } footer: {
            SettingsFootnote("MONO attributes a copy to the application in front at that moment. This is a good guess, not a certainty.")
        }
    }

    // MARK: Retention

    private var retentionSection: some View {
        Section {
            SettingsRow("Keep at most") {
                optionPicker("Keep at most", selection: $settings.maxItems, options: [
                    (100, "100 items"), (250, "250 items"), (500, "500 items"),
                    (1000, "1,000 items"), (2500, "2,500 items"), (5000, "5,000 items"),
                ])
            }
            SettingsRow("Remove items after") {
                optionPicker("Remove items after", selection: $settings.maxAgeDays, options: [
                    (1, "1 day"), (7, "7 days"), (30, "30 days"), (90, "90 days"), (365, "1 year"), (0, "Never"),
                ])
            }
            SettingsRow("Largest image") {
                optionPicker("Largest image", selection: $settings.maxImageMegabytes, options: [
                    (2, "2 MB"), (8, "8 MB"), (20, "20 MB"), (50, "50 MB"),
                ])
            }
            SettingsRow("Largest text") {
                optionPicker("Largest text", selection: $settings.maxTextKilobytes, options: [
                    (64, "64 KB"), (512, "512 KB"), (2048, "2 MB"),
                ])
            }
            SettingsRow("Total size") {
                optionPicker("Total size", selection: $settings.maxTotalMegabytes, options: [
                    (100, "100 MB"), (250, "250 MB"), (1024, "1 GB"),
                ])
            }
        } header: {
            Text("Retention")
        } footer: {
            SettingsFootnote("Favourites are never removed automatically. Anything larger than a limit is skipped, not shortened.")
        }
    }

    // MARK: Island

    private var islandSection: some View {
        Section {
            SettingsRow("Show “Copied” on the Island", subtitle: "A brief confirmation when something is recorded. It never shows the content.") {
                MonoToggle("Show “Copied” on the Island", isOn: $settings.showsIslandFeedback)
            }
            SettingsRow(
                "Show latest item preview on the Island",
                subtitle: "Off by default: the Island is visible to anyone looking at your screen."
            ) {
                MonoToggle("Show latest item preview on the Island", isOn: $settings.showsPreviewOnIsland)
            }
        } header: {
            Text("Island")
        }
    }

    // MARK: Storage

    private var storageSection: some View {
        Section {
            if clipboard.isRunning {
                SettingsValueRow("Items", value: clipboard.itemCount.formatted())
            }
            SettingsValueRow(
                "Size on disk",
                value: storageBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
            )
            SettingsValueRow(
                "Location",
                value: (clipboard.storageDirectory.path as NSString).abbreviatingWithTildeInPath,
                technical: true
            )
            SettingsRow("Clear history", subtitle: "Removes every item and image from MONO's history, favourites included.") {
                Button("Clear History…") { isConfirmingClear = true }
                    .buttonStyle(.mono(.secondary))
            }
        } header: {
            Text("Storage")
        } footer: {
            SettingsFootnote("The history is kept in the folder above, readable by your account only. MONO marks it as excluded from Time Machine backups; local snapshots still include it. MONO does not encrypt it: FileVault, if it is on, is the only protection at rest.")
        }
    }

    // MARK: Helpers

    /// A pop-up for a fixed list of values. A stored value that is not in the
    /// list (set by an older build or by hand) is shown as it is.
    private func optionPicker(
        _ label: LocalizedStringKey,
        selection: Binding<Int>,
        options: [(value: Int, title: LocalizedStringKey)]
    ) -> some View {
        Picker(label, selection: selection) {
            ForEach(options, id: \.value) { option in
                Text(option.title).tag(option.value)
            }
            if !options.contains(where: { $0.value == selection.wrappedValue }) {
                Text(verbatim: selection.wrappedValue.formatted()).tag(selection.wrappedValue)
            }
        }
        .labelsHidden()
        .fixedSize()
    }

    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = String(localized: "Exclude")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let bundleID = Bundle(url: url)?.bundleIdentifier { settings.addExcludedApp(bundleID) }
        }
    }

    private static func runningApplications(excluding excluded: [String]) -> [(bundleID: String, name: String)] {
        let own = Bundle.main.bundleIdentifier
        var seen = Set(excluded)
        var result: [(bundleID: String, name: String)] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let bundleID = app.bundleIdentifier, bundleID != own, seen.insert(bundleID).inserted else { continue }
            result.append((bundleID, app.localizedName ?? bundleID))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Display names of the installed applications among `bundleIDs`.
    private static func resolveNames(_ bundleIDs: [String]) -> [String: String] {
        var names: [String: String] = [:]
        for bundleID in bundleIDs {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                names[bundleID] = (FileManager.default.displayName(atPath: url.path) as NSString).deletingPathExtension
            } else if let known = ClipboardSettings.knownAppNames[bundleID] {
                names[bundleID] = known
            }
        }
        return names
    }
}

public extension ClipboardPane where Header == EmptyView {
    init(settings: ClipboardSettings, clipboard: ClipboardHandle) {
        self.init(settings: settings, clipboard: clipboard) { EmptyView() }
    }
}

/// What the Clipboard pane says about one-time codes, as plain values, so
/// that the tests read the same sentences as the pane.
enum ClipboardPaneCopy {
    /// The delays offered for a one-time code, in minutes (the setting is
    /// bounded to 1…60).
    static var codeDelays: [(value: Int, title: LocalizedStringKey)] {
        [(1, "1 minute"), (2, "2 minutes"), (5, "5 minutes"), (10, "10 minutes"), (30, "30 minutes"), (60, "1 hour")]
    }

    /// What the section's footnote says: the markers that are always
    /// honoured, then the limits of the code rule as docs/clipboard.md
    /// states them, with the cost of the chosen behaviour. English keys.
    static func sensitiveFootnote(for handling: OneTimeCodeHandling) -> String {
        switch handling {
        case .keep:
            "Copies that an application marks as concealed, transient or generated are always skipped. A filter cannot recognise every secret: pause capture or exclude the application when in doubt. One-time codes are recorded like any text."
        case .expire:
            "Copies that an application marks as concealed, transient or generated are always skipped. A filter cannot recognise every secret: pause capture or exclude the application when in doubt. A code is recognised by its shape, a guess: six digits copied alone, or a short message that names a verification code. Codes of four or five digits, or with letters, are recorded as ordinary text; and an ordinary six-digit number is taken for a code and removed after the delay."
        case .skip:
            "Copies that an application marks as concealed, transient or generated are always skipped. A filter cannot recognise every secret: pause capture or exclude the application when in doubt. A code is recognised by its shape, a guess: six digits copied alone, or a short message that names a verification code. Codes of four or five digits, or with letters, are recorded as ordinary text; and an ordinary six-digit number is taken for a code and never recorded, with nothing to say so."
        }
    }
}

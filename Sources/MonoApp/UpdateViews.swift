// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import MonoUpdates
import SwiftUI

// MONO Control ▸ Updates: where the installed version stands, what a new one
// brings, and what MONO may ask of the network for it. The pane draws the
// facts of `UpdateServing` and calls it; it decides nothing.

/// What a button of the pane asks for.
enum UpdateAction: Equatable {
    case check, download, cancel, install, skip
    /// Shows MONO.app in the Finder, for the user to move it.
    case revealApplication
    /// The official page of every version, in the browser.
    case openReleases
}

/// The words and the ways out of each phase, apart from the views so that
/// every one of them is tested. English keys.
struct UpdateStatus: Equatable {
    struct Button: Equatable {
        let title: String
        let action: UpdateAction
    }

    enum Progress: Equatable {
        case none
        /// The amount is not known.
        case working
        case fraction(Double)
    }

    var symbol: String
    var title: String
    /// Fills the "%@" of `title`.
    var version: String?
    var message: String
    /// One more sentence under the message.
    var note: String?
    var isProblem = false
    var progress = Progress.none
    var primary: Button?
    var secondary: Button?

    /// - Parameter keepsPermissions: false when macOS will take the new version
    ///   for another application (`CodeSignature`): said before, not found out after.
    init(_ phase: UpdatePhase, isAllowed: Bool, keepsPermissions: Bool = true) {
        let checkNow = Button(title: "Check Now", action: .check)
        let cancel = Button(title: "Cancel", action: .cancel)
        switch phase {
        case .idle where !isAllowed, .upToDate where !isAllowed, .checking where !isAllowed:
            symbol = "moon.zzz"
            title = "MONO does not look for updates"
            message = "It is off, as everything that uses the Internet is at first. Turn it on below if you want to hear of new versions."
        case .idle:
            symbol = "arrow.triangle.2.circlepath"
            title = "Is there a new version?"
            message = "MONO asks for the list of versions, and compares it with this one."
            primary = checkNow
        case .checking:
            symbol = "arrow.triangle.2.circlepath"
            title = "Checking…"
            message = "MONO is asking for the list of versions."
            progress = .working
            secondary = cancel
        case .upToDate:
            symbol = "checkmark.circle"
            title = "MONO is up to date"
            message = "No newer version exists on this channel."
            secondary = checkNow
        case .available(let offer):
            symbol = "arrow.down.circle"
            title = "MONO %@ is available"
            version = offer.version
            message = "Downloading it installs nothing: MONO asks you once more when it is ready."
            primary = Button(title: "Download", action: .download)
            secondary = Button(title: "Skip This Version", action: .skip)
        case .downloading(let offer, let value):
            symbol = "arrow.down.circle"
            title = "Downloading MONO %@"
            version = offer.version
            message = "You can go on working, and close this window."
            progress = Self.progress(value)
            secondary = cancel
        case .preparing(let offer, let value):
            symbol = "checkmark.shield"
            title = "Preparing MONO %@"
            version = offer.version
            message = "MONO checks the signature of the file and unpacks it."
            progress = Self.progress(value)
        case .ready(let offer):
            symbol = "sparkles"
            title = "MONO %@ is ready"
            version = offer.version
            note = keepsPermissions ? nil : "macOS will take it for a new application and ask again for the permissions you gave."
            message = "MONO closes, installs it and opens again. Your settings and what you keep in MONO stay as they are. If MONO stops by accident before you press the button, the update is installed then."
            primary = Button(title: "Install and Relaunch", action: .install)
        case .installing(let offer):
            symbol = "shippingbox"
            title = "Installing MONO %@"
            version = offer.version
            message = "MONO is about to close and open again."
            progress = .working
        case .failed(let problem, let offer):
            isProblem = true
            // "Try Again" goes back to the offer when one is known.
            let again = Button(title: "Try Again", action: offer == nil ? .check : .download)
            primary = again
            // Whatever goes wrong here, the new version stays within reach.
            let byHand = Button(title: "Download by Hand", action: .openReleases)
            switch problem {
            case .offline:
                symbol = "wifi.slash"
                title = "No connection"
                message = "MONO could not reach the Internet. Nothing has changed on this Mac."
            case .lowData:
                symbol = "gauge.with.dots.needle.0percent"
                title = "Low Data Mode is on"
                message = "MONO sends nothing on this connection. Use another one, or turn off Low Data Mode in the network settings of macOS."
            case .feedUnreadable:
                symbol = "doc.questionmark"
                title = "The list of versions could not be read"
                message = "It did not arrive whole, or its signature is not the right one. MONO ignored it. Try again later."
                secondary = byHand
            case .downloadFailed:
                symbol = "arrow.down.circle.dotted"
                title = "The download stopped"
                message = "The file did not arrive whole and was thrown away. Nothing was installed."
                secondary = byHand
            case .badSignature:
                symbol = "exclamationmark.shield"
                title = "This file is not the one that was signed"
                message = "MONO threw it away and installed nothing. Try again; if it happens twice, stay on this version and report it."
            case .diskFull:
                symbol = "internaldrive"
                title = "Not enough free space"
                message = "The startup disk cannot hold the new version. Free some space, then try again."
            case .notInstallable:
                symbol = "folder.badge.questionmark"
                title = "MONO cannot replace itself here"
                message = "It runs from a disk image or from a folder it may not write to. Move MONO to the Applications folder, open it from there, then try again."
                primary = Button(title: "Show MONO in Finder", action: .revealApplication)
                secondary = again
            case .installationFailed:
                symbol = "exclamationmark.triangle"
                title = "The installation did not finish"
                message = "The version you had is still here and works. Try again, or open MONO again first."
                secondary = byHand
            }
        }
    }

    /// The title with its version, as shown and as VoiceOver hears it.
    func headline(
        localize: (String) -> String = { Bundle.main.localizedString(forKey: $0, value: nil, table: nil) }
    ) -> String {
        guard let version else { return localize(title) }
        return localize(title).replacingOccurrences(of: "%@", with: version)
    }

    private static func progress(_ value: Double?) -> Progress {
        value.map { .fraction(min(max($0.isFinite ? $0 : 0, 0), 1)) } ?? .working
    }

    /// The offer worth describing under the status, if the phase has one.
    static func offer(of phase: UpdatePhase) -> UpdateOffer? {
        switch phase {
        case .available(let offer), .downloading(let offer, _), .preparing(let offer, _), .ready(let offer),
             .installing(let offer): offer
        case .failed(_, let offer): offer
        case .idle, .checking, .upToDate: nil
        }
    }

    /// Changing channel or withdrawing consent in the middle of these would
    /// pull the floor from under them.
    static func isBusy(_ phase: UpdatePhase) -> Bool {
        switch phase {
        case .checking, .downloading, .preparing, .installing: true
        case .idle, .upToDate, .available, .ready, .failed: false
        }
    }
}

struct UpdateCenterPane: View {
    let info: AppInfo
    let updates: any UpdateServing
    /// The consent to the "updates" connected feature: the switch of this
    /// pane is the one of MONO Control ▸ Connections.
    let setAllowed: @MainActor (Bool) -> Void
    var reveal: @MainActor () -> Void = { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }

    var body: some View {
        let phase = updates.phase
        let offer = UpdateStatus.offer(of: phase)
        SettingsForm {
            if !updates.isConfigured {
                Section {
                    SettingsRow(
                        "This copy of MONO cannot update itself",
                        subtitle: "It was built without the key that recognises MONO's updates. Nothing is asked and nothing is sent.",
                        symbol: "key.slash"
                    )
                    SettingsValueRow("Installed version", value: "\(info.version) (\(info.build))", technical: true)
                }
                highlights
            } else {
                center(phase, offer)
            }
        }
    }

    @ViewBuilder
    private func center(_ phase: UpdatePhase, _ offer: UpdateOffer?) -> some View {
        Group {
            Section {
                UpdateStatusView(status: UpdateStatus(phase, isAllowed: updates.isAllowed, keepsPermissions: !CodeSignature.isAdHoc), offer: offer, perform: perform)
                if let needed = updates.requirement {
                    SettingsRow("MONO \(needed.version) exists and needs macOS \(needed.system) or later.")
                }
                SettingsValueRow("Installed version", value: "\(info.version) (\(info.build))", technical: true)
            }
            if let offer { notes(of: offer) }
            choices(isBusy: UpdateStatus.isBusy(phase))
            if offer == nil { highlights }
        }
    }

    private func notes(of offer: UpdateOffer) -> some View {
        Section {
            if let text = offer.notes, case let notes = ReleaseNotes(text), !notes.blocks.isEmpty {
                ReleaseNotesView(notes: notes).padding(.vertical, MonoSpacing.xs)
            } else {
                Text("This version came without notes.").monoText(.body, .secondary)
            }
        } header: {
            Text("What is new in \(offer.version)")
        }
    }

    private func choices(isBusy: Bool) -> some View {
        Section {
            VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                SettingsRow("Look for new versions", subtitle: LocalizedStringKey(ConnectedCatalog.updates.purpose)) {
                    MonoToggle("Look for new versions", isOn: Binding(get: { updates.isAllowed }, set: { setAllowed($0) }))
                }
                ConnectedDisclosure(feature: ConnectedCatalog.updates).accessibilityElement(children: .combine)
            }
            if updates.isAllowed {
                SettingsRow("Check automatically", subtitle: lastCheck) {
                    MonoToggle("Check automatically", isOn: Binding(
                        get: { updates.checksAutomatically }, set: { updates.checksAutomatically = $0 }
                    ))
                }
                SettingsRow("Versions", subtitle: channelNote) {
                    MonoSegmentedControl("Versions", selection: Binding(
                        get: { updates.channel }, set: { updates.channel = $0 }
                    ), options: [(.stable, "Stable"), (.beta, "Beta")])
                    .disabled(isBusy)
                }
            }
        } header: {
            Text("Your choice")
        } footer: {
            SettingsFootnote("The server sees the Internet address of your connection, as every website does. MONO installs only a file signed with its own key.")
        }
    }

    private var lastCheck: LocalizedStringKey {
        updates.lastCheck.map { "Last checked \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Not checked yet"
    }

    private var channelNote: LocalizedStringKey {
        updates.channel == .stable
            ? "Finished versions only."
            : "Finished versions, and test versions that may have defects."
    }

    private var highlights: some View {
        Section {
            ForEach(ReleaseHighlights.items) { item in
                SettingsRow(LocalizedStringKey(item.title), subtitle: LocalizedStringKey(item.detail), symbol: item.symbol)
            }
        } header: {
            Text("New in this version")
        }
    }

    private func perform(_ action: UpdateAction) {
        switch action {
        case .check: updates.check()
        case .download: updates.download()
        case .cancel: updates.cancel()
        case .install: updates.installAndRelaunch()
        case .skip: updates.skip()
        case .revealApplication: reveal()
        case .openReleases: if let page = URL(string: MonoProject.releases) { NSWorkspace.shared.open(page) }
        }
    }
}

/// One phase: what happens, how far it is, and what can be done about it.
struct UpdateStatusView: View {
    let status: UpdateStatus
    let offer: UpdateOffer?
    let perform: @MainActor (UpdateAction) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: MonoSpacing.lg) {
            Image(systemName: status.symbol)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(status.isProblem ? MonoColor.warning : MonoColor.textPrimary)
                .frame(width: 44, height: 44)
                .background(MonoColor.fillSubtle, in: MonoRadius.shape(MonoRadius.md))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                    title.monoText(.title2)
                    if let details { details.monoText(.caption, .secondary) }
                    Text(LocalizedStringKey(status.message))
                        .monoText(.callout, .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, MonoSpacing.xxs)
                    if let note = status.note {
                        Text(LocalizedStringKey(note)).monoText(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
                progress
                if status.primary != nil || status.secondary != nil {
                    HStack(spacing: MonoSpacing.sm) {
                        if let button = status.primary {
                            Button(LocalizedStringKey(button.title)) { perform(button.action) }.buttonStyle(.mono(.primary))
                        }
                        if let button = status.secondary {
                            Button(LocalizedStringKey(button.title)) { perform(button.action) }.buttonStyle(.mono(.secondary))
                        }
                    }
                    .padding(.top, MonoSpacing.xxs)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, MonoSpacing.sm)
        .onChange(of: status.title) { _, _ in
            // The words change under a cursor that stays on a button.
            MonoAnnouncement.post(status.headline())
        }
    }

    private var title: Text { Text(verbatim: status.headline()) }

    /// "24 December 2026 · 14 MB · Beta": what the feed said, and nothing guessed.
    private var details: Text? {
        guard let offer else { return nil }
        var parts: [String] = []
        if let date = offer.publishedAt { parts.append(date.formatted(date: .long, time: .omitted)) }
        if let bytes = offer.bytes, bytes > 0 { parts.append(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) }
        if offer.isBeta { parts.append(Bundle.main.localizedString(forKey: "Beta", value: nil, table: nil)) }
        return parts.isEmpty ? nil : Text(verbatim: parts.joined(separator: " · "))
    }

    @ViewBuilder
    private var progress: some View {
        switch status.progress {
        case .none: EmptyView()
        case .working: ProgressView().controlSize(.small)
        case .fraction(let value):
            HStack(spacing: MonoSpacing.md) {
                MonoLinearMeter(value: value, height: 6)
                Text(value, format: .percent.precision(.fractionLength(0)))
                    .monoText(.metricSmall, .secondary)
                    .contentTransition(.identity)
                    .frame(minWidth: 40, alignment: .trailing)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: 360)
        }
    }
}

/// The pane on its own, for off-screen renders (`MonoSnapshots`).
public struct UpdateCenterPreview: View {
    private let updates: any UpdateServing
    private let info: AppInfo

    public init(updates: any UpdateServing, info: AppInfo = AppInfo()) {
        self.updates = updates
        self.info = info
    }

    public var body: some View {
        UpdateCenterPane(info: info, updates: updates, setAllowed: { _ in }).background(MonoColor.windowBackground)
    }
}

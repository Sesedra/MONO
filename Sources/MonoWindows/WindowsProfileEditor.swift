// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import MonoDesignSystem
import Observation
import SwiftUI

/// The profile editor's behaviour: everything the settings can do to a
/// profile. The views below only draw and forward.
@MainActor
@Observable
public final class WindowsProfileEditorModel {
    /// One entry of a display menu.
    public struct DisplayChoice: Identifiable, Equatable {
        public let reference: DisplayReference
        /// A localisation key, or the display's own name.
        public let title: String
        public let isLocalised: Bool
        public var id: String { reference.token }
    }

    /// One entry of an application menu.
    public struct ApplicationChoice: Identifiable, Equatable {
        public let bundleID: String
        public let name: String
        public var id: String { bundleID }
    }

    /// Feedback under a profile: what a capture did, or why it did nothing.
    public struct Notice: Equatable {
        public let profileID: UUID
        /// Localisation key.
        public let message: String
        public let isProblem: Bool
    }

    @ObservationIgnored public let settings: WindowsSettings
    @ObservationIgnored private let windows: WindowsHandle
    @ObservationIgnored private let applicationName: @MainActor (String) -> String?

    public private(set) var notice: Notice?
    /// The profile whose preview is waiting for the user, if any.
    public private(set) var runningProfileID: UUID?

    public init(
        settings: WindowsSettings,
        windows: WindowsHandle,
        applicationName: @escaping @MainActor (String) -> String?
    ) {
        self.settings = settings
        self.windows = windows
        self.applicationName = applicationName
    }

    public var profiles: [WorkProfile] { settings.profiles }
    public var canAddProfile: Bool { settings.profiles.count < WorkProfile.maximumCount }
    /// Previewing, applying and capturing need the module to run.
    public var isRunning: Bool { windows.isRunning }

    public func name(for bundleID: String) -> String {
        applicationName(bundleID) ?? bundleID
    }

    // MARK: Profiles

    @discardableResult
    public func createProfile(named name: String) -> UUID? {
        settings.addProfile(named: name)?.id
    }

    public func rename(_ profileID: UUID, to name: String) {
        settings.renameProfile(profileID, to: name)
    }

    public func delete(_ profileID: UUID) {
        if notice?.profileID == profileID { notice = nil }
        settings.deleteProfile(profileID)
    }

    // MARK: Assignments

    /// Running applications that are not in the profile yet, by name.
    public func addableApplications(for profileID: UUID) -> [ApplicationChoice] {
        let present = Set(settings.profile(profileID)?.assignments.map(\.bundleID) ?? [])
        return windows.runningApplications()
            .compactMap(\.bundleID)
            .filter { !present.contains($0) }
            .map { ApplicationChoice(bundleID: $0, name: name(for: $0)) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func canAddAssignment(to profileID: UUID) -> Bool {
        (settings.profile(profileID)?.assignments.count ?? 0) < WorkProfile.maximumAssignments
    }

    public func addApplication(_ bundleID: String, to profileID: UUID) {
        settings.addAssignment(to: profileID, bundleID: bundleID)
    }

    public func remove(_ assignmentID: UUID, from profileID: UUID) {
        settings.removeAssignment(assignmentID, from: profileID)
    }

    public func setLayout(_ layout: WindowLayout, for assignmentID: UUID, in profileID: UUID) {
        settings.updateAssignment(assignmentID, in: profileID) { $0.placement = .layout(layout) }
    }

    public func setDisplay(_ reference: DisplayReference, for assignmentID: UUID, in profileID: UUID) {
        settings.updateAssignment(assignmentID, in: profileID) { $0.display = reference }
    }

    public func setFallback(_ fallback: DisplayFallback, for assignmentID: UUID, in profileID: UUID) {
        settings.updateAssignment(assignmentID, in: profileID) { $0.fallback = fallback }
    }

    /// Whether the rule for an absent display means anything for this choice.
    public func needsFallback(_ reference: DisplayReference) -> Bool {
        reference != .current && reference != .primary
    }

    /// The displays an assignment can target: the roles, the displays
    /// attached now by name, and the stored one if it is not connected.
    public func displayChoices(selected: DisplayReference) -> [DisplayChoice] {
        var choices = [
            DisplayChoice(reference: .current, title: "Current display", isLocalised: true),
            DisplayChoice(reference: .primary, title: "Main display", isLocalised: true),
            DisplayChoice(reference: .builtIn, title: "Built-in display", isLocalised: true),
            DisplayChoice(reference: .external, title: "External display", isLocalised: true),
        ]
        for display in windows.displays() {
            guard let uuid = display.uuid else { continue }
            choices.append(DisplayChoice(
                reference: .specific(uuid: uuid),
                title: display.name.isEmpty ? "Display" : display.name,
                isLocalised: display.name.isEmpty
            ))
        }
        if !choices.contains(where: { $0.reference == selected }) {
            choices.append(DisplayChoice(reference: selected, title: "A display that is not connected", isLocalised: true))
        }
        return choices
    }

    // MARK: Capture

    /// Stores where the application's front window is now as this line's
    /// position. Reads a frame; moves nothing.
    public func useCurrentPosition(for assignmentID: UUID, in profileID: UUID) {
        guard let assignment = settings.profile(profileID)?.assignments.first(where: { $0.id == assignmentID }) else { return }
        switch windows.capturePlacement(ofBundleID: assignment.bundleID) {
        case .success(let captured):
            settings.updateAssignment(assignmentID, in: profileID) {
                $0.placement = captured.placement
                $0.display = captured.display
            }
            notice = Notice(profileID: profileID, message: "Current position recorded", isProblem: false)
        case .failure(let issue):
            notice = Notice(profileID: profileID, message: issue.reason, isProblem: true)
        }
    }

    /// Adds the application just behind MONO's windows, at its window's
    /// current position.
    public func captureFrontWindow(into profileID: UUID) {
        guard let application = windows.frontExternalApplication(), let bundleID = application.bundleID else {
            notice = Notice(profileID: profileID, message: WindowsIssue.noWindow.reason, isProblem: true)
            return
        }
        switch windows.capturePlacement(ofBundleID: bundleID) {
        case .success(let captured):
            if let existing = settings.profile(profileID)?.assignments.first(where: { $0.bundleID == bundleID }) {
                settings.updateAssignment(existing.id, in: profileID) {
                    $0.placement = captured.placement
                    $0.display = captured.display
                }
            } else if settings.addAssignment(
                to: profileID, bundleID: bundleID, placement: captured.placement, display: captured.display
            ) == nil {
                notice = Notice(profileID: profileID, message: "This profile is full", isProblem: true)
                return
            }
            notice = Notice(profileID: profileID, message: "Current position recorded", isProblem: false)
        case .failure(let issue):
            notice = Notice(profileID: profileID, message: issue.reason, isProblem: true)
        }
    }

    public func clearNotice() {
        notice = nil
    }

    // MARK: Preview and apply

    public func canPreview(_ profileID: UUID) -> Bool {
        isRunning && runningProfileID == nil && !(settings.profile(profileID)?.assignments.isEmpty ?? true)
    }

    /// Opens the preview. Applying is the user's explicit confirmation there.
    public func preview(_ profileID: UUID) async {
        guard canPreview(profileID) else { return }
        runningProfileID = profileID
        let result = await windows.runProfile(profileID)
        runningProfileID = nil
        switch result {
        case .success, .cancelled, .failed:
            // The preview panel showed the report itself.
            if notice?.profileID == profileID { notice = nil }
        case .unavailable(let reason):
            notice = Notice(profileID: profileID, message: reason, isProblem: true)
        case .permissionRequired:
            notice = Notice(profileID: profileID, message: WindowsIssue.permissionMissing.reason, isProblem: true)
        }
    }
}

// MARK: - Views

/// The rows of one profile, for a grouped form: its name, its applications
/// and its actions. Place it inside a `Section`.
///
/// An application is shown with its icon, its name and, under it, the
/// bundle identifier the profile really stores: the name is looked up when
/// the row is drawn and can change, the identifier cannot.
public struct WindowsProfileEditor: View {
    let model: WindowsProfileEditorModel
    let profile: WorkProfile
    @ViewState private var name: String
    @ViewState private var isConfirmingDeletion = false
    @Environment(\.monoTheme) private var theme

    public init(model: WindowsProfileEditorModel, profile: WorkProfile) {
        self.model = model
        self.profile = profile
        _name = ViewState(initialValue: profile.name)
    }

    public var body: some View {
        nameRow
        if profile.assignments.isEmpty {
            SettingsRow(
                "No application yet",
                subtitle: "Add the applications this profile arranges. MONO never opens them for you.",
                symbol: "app.dashed"
            )
        }
        ForEach(profile.assignments) { assignment in
            WindowsAssignmentRow(model: model, profileID: profile.id, assignment: assignment)
        }
        actionsRow
        if let notice = model.notice, notice.profileID == profile.id {
            WindowsProfileNoticeView(notice: notice) { model.clearNotice() }
        }
    }

    private var nameRow: some View {
        HStack(spacing: MonoSpacing.md) {
            // The profile at a glance: the layouts it holds, as glyphs.
            HStack(spacing: MonoSpacing.xxs) {
                if profile.assignments.isEmpty {
                    MonoIcon("rectangle.3.group", scale: .regular).foregroundStyle(theme.textSecondary)
                }
                ForEach(profile.assignments.prefix(3)) { assignment in
                    MonoLayoutGlyph(assignment.placement.layoutShape, size: 16)
                }
            }
            .frame(minWidth: 20, alignment: .leading)
            .accessibilityHidden(true)
            TextField("Profile name", text: $name)
                .textFieldStyle(.plain)
                .font(MonoFont.bodyEmphasised)
                .onSubmit { commitName() }
                .accessibilityLabel("Profile name")
            Spacer(minLength: MonoSpacing.sm)
            if WorkProfile.sanitisedName(name) != profile.name, !WorkProfile.sanitisedName(name).isEmpty {
                Button("Rename") { commitName() }.buttonStyle(.mono(.secondary))
            }
            MonoIconButton(symbol: "trash", label: "Delete Profile…") { isConfirmingDeletion = true }
                .accessibilityLabel(Text("Delete the profile \(profile.name)"))
        }
        .confirmationDialog("Delete this profile?", isPresented: $isConfirmingDeletion) {
            Button("Delete Profile", role: .destructive) { model.delete(profile.id) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The profile is removed from MONO. No window and no application is affected.")
        }
    }

    private var actionsRow: some View {
        HStack(spacing: MonoSpacing.sm) {
            Menu("Add Application") {
                let choices = model.addableApplications(for: profile.id)
                if choices.isEmpty {
                    Text(model.isRunning ? "No other application is running" : "Turn Windows on to list applications")
                }
                ForEach(choices) { choice in
                    Button(choice.name) { model.addApplication(choice.bundleID, to: profile.id) }
                }
            }
            .fixedSize()
            .disabled(!model.canAddAssignment(to: profile.id))
            Button("Capture Front Window") { model.captureFrontWindow(into: profile.id) }
                .buttonStyle(.mono(.quiet))
                .disabled(!model.isRunning)
                .help("Adds the application behind this window, where its window is now")
            Spacer(minLength: MonoSpacing.sm)
            Button("Preview…") { Task { await model.preview(profile.id) } }
                .buttonStyle(.mono(.secondary))
                .disabled(!model.canPreview(profile.id))
                .help("Shows what would move. Nothing moves until you choose Apply.")
                .accessibilityHint("Shows what would move. Nothing moves until you choose Apply.")
        }
    }

    private func commitName() {
        model.rename(profile.id, to: name)
        name = model.settings.profile(profile.id)?.name ?? name
    }
}

/// What a capture did, or why it did nothing, under the profile it concerns.
/// A problem is the design system's contextual error; a success is its
/// confirmation mark. Both say it in words and with a glyph.
struct WindowsProfileNoticeView: View {
    let notice: WindowsProfileEditorModel.Notice
    let onDismiss: () -> Void

    var body: some View {
        Group {
            if notice.isProblem {
                MonoInlineError(Text(LocalizedStringKey(notice.message)), actionTitle: "Dismiss", action: onDismiss)
            } else {
                HStack {
                    MonoConfirmationMark(MonoConfirmation(
                        Bundle.main.localizedString(forKey: notice.message, value: nil, table: nil)
                    ))
                    Spacer(minLength: 0)
                }
            }
        }
        .onAppear { MonoAnnouncement.post(key: notice.message, priority: notice.isProblem ? .high : .medium) }
        .onChange(of: notice) { _, new in
            MonoAnnouncement.post(key: new.message, priority: new.isProblem ? .high : .medium)
        }
    }
}

/// One application of a profile: its layout, its display, the rule when
/// that display is absent.
struct WindowsAssignmentRow: View {
    let model: WindowsProfileEditorModel
    let profileID: UUID
    let assignment: ProfileAssignment
    @Environment(\.monoTheme) private var theme
    @Environment(\.windowsApplicationIcons) private var icons

    var body: some View {
        let name = model.name(for: assignment.bundleID)
        HStack(alignment: .center, spacing: MonoSpacing.md) {
            WindowsAppIcon(image: icons.icon(assignment.bundleID), size: 24)
            VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                Text(verbatim: name).monoText(.body).lineLimit(1)
                Text(verbatim: assignment.bundleID).monoText(.monoSmall, .secondary).lineLimit(1).truncationMode(.middle)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: MonoSpacing.sm)
            layoutMenu(name)
            displayMenu(name)
            MonoIconButton(symbol: "minus.circle", label: "Remove from profile") {
                model.remove(assignment.id, from: profileID)
            }
            // Several rows, one button each: the label names its row.
            .accessibilityLabel(Text("Remove \(name) from this profile"))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: name))
    }

    private func layoutMenu(_ name: String) -> some View {
        // The glyph of the layout next to the control that chooses it (a
        // menu button draws its title only).
        HStack(spacing: MonoSpacing.tight) {
            MonoLayoutGlyph(assignment.placement.layoutShape, size: 16)
            layoutChoice(name)
        }
    }

    private func layoutChoice(_ name: String) -> some View {
        Menu {
            ForEach(WindowLayout.assignable) { layout in
                Button {
                    model.setLayout(layout, for: assignment.id, in: profileID)
                } label: {
                    Label(LocalizedStringKey(layout.title), systemImage: layout.symbolName)
                }
            }
            Divider()
            Button("Use Current Position") { model.useCurrentPosition(for: assignment.id, in: profileID) }
                .disabled(!model.isRunning)
        } label: {
            Text(LocalizedStringKey(assignment.placement.title))
        }
        .fixedSize()
        .accessibilityLabel(Text("Layout of \(name)"))
        .accessibilityValue(Text(LocalizedStringKey(assignment.placement.title)))
    }

    private func displayMenu(_ name: String) -> some View {
        let choices = model.displayChoices(selected: assignment.display)
        let current = choices.first { $0.reference == assignment.display }
        return Menu {
            ForEach(choices) { choice in
                Button {
                    model.setDisplay(choice.reference, for: assignment.id, in: profileID)
                } label: {
                    choiceTitle(choice)
                }
            }
            if model.needsFallback(assignment.display) {
                Divider()
                Section("If that display is not connected") {
                    ForEach(DisplayFallback.allCases, id: \.self) { fallback in
                        Toggle(LocalizedStringKey(fallback.title), isOn: Binding(
                            get: { assignment.fallback == fallback },
                            set: { isOn in if isOn { model.setFallback(fallback, for: assignment.id, in: profileID) } }
                        ))
                    }
                }
            }
        } label: {
            if let current { choiceTitle(current) } else { Text("Current display") }
        }
        .fixedSize()
        .accessibilityLabel(Text("Display of \(name)"))
        .accessibilityValue(current.map(choiceTitle) ?? Text("Current display"))
    }

    private func choiceTitle(_ choice: WindowsProfileEditorModel.DisplayChoice) -> Text {
        choice.isLocalised ? Text(LocalizedStringKey(choice.title)) : Text(verbatim: choice.title)
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoCommand
import MonoCore
import MonoDesignSystem
import SwiftUI

/// MONO Control ▸ Command. Every control writes to `CommandSettings`
/// (persisted at once, read by the palette at the next key press) or calls
/// the `CommandHandle`.
///
/// `header` is for what the app shell owns: the module's on/off row, its
/// failure state and its shortcut. It is placed before the pane's sections.
public struct CommandPane<Header: View>: View {
    @Bindable var settings: CommandSettings
    let command: CommandHandle
    let header: Header

    @ViewState private var isConfirmingClear = false

    public init(settings: CommandSettings, command: CommandHandle, @ViewBuilder header: () -> Header) {
        self.settings = settings
        self.command = command
        self.header = header()
    }

    public var body: some View {
        SettingsForm {
            header
            sourcesSection
            filesSection
            historySection
        }
        .confirmationDialog("Clear favourites and recents?", isPresented: $isConfirmingClear) {
            Button("Clear", role: .destructive) { command.clearUsage() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Command forgets which applications and commands you pinned and used. Nothing else is deleted.")
        }
    }

    // MARK: Sources

    private var sourcesSection: some View {
        Section {
            SettingsRow("Applications", subtitle: "Installed applications, by name.", symbol: "app") {
                MonoToggle("Applications", isOn: $settings.searchesApplications)
            }
            SettingsRow("MONO commands", subtitle: "What MONO and its modules can do.", symbol: "command") {
                MonoToggle("MONO commands", isOn: $settings.searchesCommands)
            }
            SettingsRow("Files", subtitle: "File names, through the Spotlight index of this Mac.", symbol: "doc") {
                MonoToggle("Files", isOn: $settings.searchesFiles)
            }
            SettingsRow("Calculator", subtitle: "Type 12 * 4 or 200 + 10%. Return copies the result.", symbol: "equal") {
                MonoToggle("Calculator", isOn: $settings.calculates)
            }
        } header: {
            Text("Search in")
        } footer: {
            SettingsFootnote("Typing only searches. Nothing is opened, copied or run until you press Return or click a result.")
        }
    }

    // MARK: Files

    private var filesSection: some View {
        Section {
            SettingsRow("Look in", subtitle: "Where file names are searched.") {
                Picker("Look in", selection: $settings.fileScope) {
                    Text("Home folder").tag(CommandFileScope.home)
                    Text("Desktop, Documents and Downloads").tag(CommandFileScope.commonFolders)
                }
                .labelsHidden()
                .fixedSize()
            }
            SettingsRow("Files listed", subtitle: "The most files shown for one search.") {
                optionPicker("Files listed", selection: $settings.maxFileResults, options: [
                    (5, "5 files"), (8, "8 files"), (15, "15 files"), (25, "25 files"),
                ])
            }
        } header: {
            Text("File search")
        } footer: {
            SettingsFootnote("MONO keeps no index and remembers no file. What Spotlight does not index (excluded volumes and folders, most of the Library, hidden files) is not found. No permission is needed.")
        }
        .disabled(!settings.searchesFiles)
    }

    // MARK: Favourites and recents

    private var historySection: some View {
        Section {
            SettingsRow(
                "Remember recently used",
                subtitle: "Lists them when the palette opens and ranks them higher. Switching this off forgets them."
            ) {
                MonoToggle("Remember recently used", isOn: Binding(
                    get: { settings.keepsRecents },
                    set: { command.setKeepsRecents($0) }
                ))
            }
            // Read through `revision` so the counts follow the store.
            let _ = command.usage.revision
            SettingsValueRow("Favourites", value: command.usage.favourites.count.formatted())
            SettingsValueRow("Recently Used", value: command.usage.recentCount.formatted())
            SettingsRow("Clear favourites and recents", subtitle: "Works while Command is off too.") {
                Button("Clear…") { isConfirmingClear = true }
                    .buttonStyle(.mono(.secondary))
                    .disabled(command.usage.favourites.isEmpty && command.usage.recentCount == 0)
            }
        } header: {
            Text("Favourites and recents")
        } footer: {
            SettingsFootnote("Only identifiers of applications and commands are kept, in MONO's preferences on this Mac. Files, searches and results are never remembered.")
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
}

public extension CommandPane where Header == EmptyView {
    init(settings: CommandSettings, command: CommandHandle) {
        self.init(settings: settings, command: command) { EmptyView() }
    }
}

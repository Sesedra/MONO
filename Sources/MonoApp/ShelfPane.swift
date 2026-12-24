// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoCore
import MonoDesignSystem
import MonoShelf
import SwiftUI

/// MONO Control ▸ Shelf. Plain settings on the standard theme (D36). Every
/// control writes to `ShelfSettings` or calls the `ShelfHandle`.
///
/// `header` is for what the app shell owns: the module's on/off row, its
/// failure state and its shortcut.
public struct ShelfPane<Header: View>: View {
    @Bindable var settings: ShelfSettings
    let shelf: ShelfHandle
    let header: Header

    @ViewState private var storageBytes: Int64?
    @ViewState private var question: Question?

    private enum Question { case clear, deleteOwned }

    public init(settings: ShelfSettings, shelf: ShelfHandle, @ViewBuilder header: () -> Header) {
        self.settings = settings
        self.shelf = shelf
        self.header = header()
    }

    public var body: some View {
        SettingsForm {
            header
            behaviourSection
            islandSection
            storageSection
        }
        .task(id: [shelf.itemCount, shelf.ownedCount]) { storageBytes = await shelf.storageByteCount() }
        .confirmationDialog(
            question == .deleteOwned ? "Delete the files MONO wrote?" : "Clear the Shelf?",
            isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }),
            presenting: question
        ) { question in
            switch question {
            case .clear: Button("Remove All", role: .destructive) { shelf.clear() }
            case .deleteOwned: Button("Delete", role: .destructive) { shelf.removeOwnedContent() }
            }
            Button("Cancel", role: .cancel) {}
        } message: { question in
            switch question {
            case .clear: Text("They leave the Shelf. The files stay where they are, untouched.")
            case .deleteOwned: Text("They have no other copy that MONO knows of. This cannot be undone.")
            }
        }
    }

    private var behaviourSection: some View {
        Section {
            SettingsRow("Keep items", subtitle: "Until you remove them, or only until MONO quits or Shelf is turned off.") {
                Picker("Keep items", selection: $settings.keepsItems) {
                    Text("Until I remove them").tag(true)
                    Text("Until MONO quits").tag(false)
                }
                .labelsHidden().fixedSize()
            }
            SettingsRow("After dragging an item out", subtitle: "What the Shelf does once the drop is accepted.") {
                Picker("After dragging an item out", selection: $settings.afterDragOut) {
                    Text("Keep the item").tag(ShelfAfterDragOut.keep)
                    Text("Remove the item").tag(ShelfAfterDragOut.remove)
                }
                .labelsHidden().fixedSize()
            }
            SettingsRow("Maximum number of items") {
                optionPicker("Maximum number of items", selection: $settings.maxItems, options: [25, 50, 100, 200].map {
                    ($0, $0.formatted())
                })
            }
        } header: {
            Text("Behaviour")
        }
    }

    private var islandSection: some View {
        Section {
            SettingsRow(
                "Accept files dropped on the Island",
                subtitle: "MONO sees a drag only once it is over the Island itself."
            ) {
                MonoToggle("Accept files dropped on the Island", isOn: $settings.acceptsIslandDrops)
            }
            SettingsRow("Say when files are added", subtitle: "A short activity on the Island, with a count.") {
                MonoToggle("Say when files are added", isOn: $settings.showsIslandFeedback)
            }
            SettingsRow(
                "Show file names on the Island",
                subtitle: "Off by default: the Island is visible to anyone looking at your screen."
            ) {
                MonoToggle("Show file names on the Island", isOn: $settings.showsNamesOnIsland)
            }
        } header: {
            Text("Island")
        }
    }

    private var storageSection: some View {
        Section {
            if shelf.saveFailed {
                ErrorStateView(
                    title: "The Shelf’s list could not be saved",
                    message: String(localized: "The items are here now, and may not be the next time MONO opens. Check the free space on the disk.")
                )
            }
            SettingsRow("Largest file MONO writes", subtitle: "For content without a file: an image from a web page, a capture.") {
                optionPicker("Largest file MONO writes", selection: $settings.maxContentMegabytes, options: megabytes([50, 200, 500, 1000]))
            }
            SettingsRow("Total size of these files") {
                optionPicker("Total size of these files", selection: $settings.maxTotalMegabytes, options: megabytes([500, 1000, 5000]))
            }
            if shelf.isRunning {
                SettingsValueRow("Items on the Shelf", value: shelf.itemCount.formatted())
                SettingsRow("Files written by MONO", subtitle: ownedSummary) {
                    Button("Delete…") { question = .deleteOwned }
                        .buttonStyle(.mono(.secondary)).disabled(shelf.ownedCount == 0)
                }
                SettingsRow("Clear the Shelf", subtitle: "The files themselves are not touched.") {
                    Button("Clear…") { question = .clear }
                        .buttonStyle(.mono(.secondary)).disabled(shelf.itemCount == 0)
                }
            }
            SettingsValueRow(
                "Location", value: (shelf.storageDirectory.path as NSString).abbreviatingWithTildeInPath, technical: true
            )
        } header: {
            Text("Storage")
        } footer: {
            SettingsFootnote("The Shelf keeps references: the files you place stay where they are. MONO can delete only the files it wrote itself, in the folder above. Removing any other item only forgets the reference.")
        }
    }

    private var ownedSummary: LocalizedStringKey {
        let size = ByteCountFormatter.string(fromByteCount: storageBytes ?? 0, countStyle: .file)
        return shelf.ownedCount == 0 ? "None" : "\(shelf.ownedCount) in MONO’s own folder, \(size)"
    }

    private func megabytes(_ values: [Int]) -> [(Int, String)] {
        values.map { ($0, ByteCountFormatter.string(fromByteCount: Int64($0) * 1_000_000, countStyle: .file)) }
    }

    /// A value that is not in the list (written by hand) is shown as it is.
    private func optionPicker(_ label: LocalizedStringKey, selection: Binding<Int>, options: [(Int, String)]) -> some View {
        Picker(label, selection: selection) {
            ForEach(options, id: \.0) { Text(verbatim: $0.1).tag($0.0) }
            if !options.contains(where: { $0.0 == selection.wrappedValue }) {
                Text(verbatim: selection.wrappedValue.formatted()).tag(selection.wrappedValue)
            }
        }
        .labelsHidden()
        .fixedSize()
    }
}

public extension ShelfPane where Header == EmptyView {
    init(settings: ShelfSettings, shelf: ShelfHandle) {
        self.init(settings: settings, shelf: shelf) { EmptyView() }
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoApp
import MonoClipboard
import MonoCore
import MonoDesignSystem
import SwiftUI

// Scenes for: clipboard. Every item below is synthetic; nothing is read from
// the pasteboard or from a real history.

/// A history made of fixed, invented items.
@MainActor
private final class SyntheticHistory: ClipboardHistoryProviding {
    static let now = Date(timeIntervalSince1970: 1_797_000_000)

    let items: [ClipboardItem]

    init(empty: Bool = false) {
        func item(
            _ id: Int64, _ kind: ClipboardContentKind, _ preview: String, detail: String? = nil, bytes: Int = 0,
            size: (Int, Int)? = nil, files: Int = 0, source: String?, age: TimeInterval, favourite: Bool = false,
            expiresIn: TimeInterval? = nil
        ) -> ClipboardItem {
            ClipboardItem(
                id: id, kind: kind, preview: preview, detail: detail, byteCount: bytes,
                pixelWidth: size?.0, pixelHeight: size?.1, fileCount: files,
                blobName: kind == .image ? "synthetic.png" : nil,
                sourceBundleID: nil, sourceName: source,
                createdAt: Self.now.addingTimeInterval(-age), usedAt: Self.now.addingTimeInterval(-age),
                isFavourite: favourite,
                expiresAt: expiresIn.map { Self.now.addingTimeInterval($0) }
            )
        }
        items = empty ? [] : [
            // An invented one-time code: it removes itself, and says when.
            item(13, .text, "482 913", source: "Messages", age: 45, expiresIn: 255),
            item(12, .text, "Réunion déplacée à jeudi 14 h, salle Lumière. Merci de confirmer avant midi.", source: "Mail", age: 20),
            item(11, .link, "https://developer.apple.com/documentation/appkit/nspasteboard", detail: "developer.apple.com", source: "Safari", age: 140),
            item(10, .color, "#FF8A3D", detail: "#FF8A3D", source: "Figma", age: 420),
            item(9, .image, "", bytes: 1_240_000, size: (2560, 1440), source: "Preview", age: 900),
            item(8, .file, "Facture-2026-118.pdf", detail: NSHomeDirectory() + "/Documents/Factures", bytes: 60, files: 1, source: "Finder", age: 1900),
            item(7, .text, "func windowFrame(contentSize: CGSize, in visibleFrame: CGRect) -> CGRect", source: "Xcode", age: 3700, favourite: true),
            item(6, .file, "Maquettes/, notes.md, budget.xlsx", detail: NSHomeDirectory() + "/Desktop/Projet", bytes: 180, files: 3, source: "Finder", age: 7300),
            item(5, .color, "hsl(210, 80%, 45%)", detail: "#1773CF", source: "Safari", age: 9000),
            item(4, .link, "mailto:contact@example.com", detail: "contact@example.com", source: "Notes", age: 14_000),
            item(3, .text, "IBAN de test : FR76 0000 0000 0000 0000 0000 000 (exemple de mise en page)", source: "Notes", age: 30_000, favourite: true),
            item(2, .image, "", bytes: 86_000, size: (640, 480), source: "Safari", age: 90_000),
            item(1, .text, "Liste : pain, café, citrons, facture d’électricité", source: nil, age: 200_000),
        ]
    }

    func page(_ query: ClipboardQuery, after cursor: ClipboardCursor?, limit: Int) async -> [ClipboardItem] {
        var result = items
        if !query.text.isEmpty {
            result = result.filter { $0.preview.range(of: query.text, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
        if let kinds = query.kinds { result = result.filter { kinds.contains($0.kind) } }
        if query.favouritesOnly { result = result.filter(\.isFavourite) }
        if let cursor { result = result.filter { $0.id < cursor.id } }
        return Array(result.prefix(limit))
    }

    func copy(_ id: Int64) async -> Bool { true }
    func setFavourite(_ id: Int64, _ isFavourite: Bool) async {}
    func delete(_ id: Int64) async {}
    func thumbnailData(for item: ClipboardItem) async -> Data? { nil }
}

/// Keeps a model and its history alive while a scene is on screen.
@MainActor
private final class ClipboardFixture {
    static var live: [ClipboardFixture] = []

    let history: SyntheticHistory
    let model: ClipboardPanelModel

    init(empty: Bool = false, configure: @escaping @MainActor (ClipboardPanelModel) -> Void = { _ in }) {
        history = SyntheticHistory(empty: empty)
        model = ClipboardPanelModel(provider: history)
        // Stand-ins for thumbnails that would come from the blob folder.
        model.thumbnails.insert(Self.thumbnail(hue: 0.58), for: 9)
        model.thumbnails.insert(Self.thumbnail(hue: 0.08), for: 2)
        model.prepareForPresentation(now: SyntheticHistory.now)
        configure(model)
        Self.live.append(self)
    }

    /// Changes that must wait for the first page (the selection).
    func afterLoad(_ change: @escaping @MainActor (ClipboardPanelModel) -> Void) -> ClipboardFixture {
        let model = model
        Task {
            await model.waitForLoad()
            change(model)
        }
        return self
    }

    var view: some View {
        // Drawn opaque (Reduce Transparency): materials are not reproduced
        // off screen, and the panel would have no surface at all.
        FloatingPanelSurface(radius: MonoRadius.xl) { ClipboardPanelView(model: model) }
            .padding(ClipboardPanelLayout.shadowMargin)
            .environment(\.monoReduceTransparency, true)
    }

    static func thumbnail(hue: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: 96, height: 96), flipped: false) { rect in
            NSGradient(
                starting: NSColor(hue: hue, saturation: 0.55, brightness: 0.85, alpha: 1),
                ending: NSColor(hue: hue + 0.08, saturation: 0.7, brightness: 0.45, alpha: 1)
            )?.draw(in: rect, angle: -60)
            return true
        }
    }
}

extension SnapshotScenes {
    static var clipboard: [SnapshotScene] {
        [
            SnapshotScene("clipboard-panel-empty") {
                ClipboardFixture(empty: true).view
            },
            SnapshotScene("clipboard-panel-populated") {
                ClipboardFixture().view
            },
            SnapshotScene("clipboard-panel-searching") {
                ClipboardFixture { $0.query = "fact" }.view
            },
            SnapshotScene("clipboard-panel-no-results") {
                ClipboardFixture { $0.query = "zzz" }.view
            },
            SnapshotScene("clipboard-panel-favourites") {
                ClipboardFixture { $0.filter = .favourites }.view
            },
            SnapshotScene("clipboard-panel-selected-row") {
                ClipboardFixture().afterLoad { $0.selectedID = 9 }.view
            },
            SnapshotScene("clipboard-panel-expiring-item") {
                ClipboardFixture().afterLoad { $0.selectedID = 13 }.view
            },
            SnapshotScene("clipboard-panel-paused") {
                ClipboardFixture { $0.isPaused = true }.view
            },
            SnapshotScene("clipboard-panel-access-refused") {
                ClipboardFixture { $0.availability = .deniedBySystem }.view
            },
            // Copies are not being kept: said in the panel too (QA3-06).
            SnapshotScene("clipboard-panel-storage-failing") {
                ClipboardFixture { $0.storageHealth = .diskFull }.view
            },
            // Escape empties a search before it closes: the footer says which.
            SnapshotScene("clipboard-panel-searching-keys") {
                ClipboardFixture { $0.query = "fact" }.view
            },
            SnapshotScene("clipboard-settings", size: CGSize(width: 640, height: 1960)) {
                let settings = ClipboardSettings(store: InMemoryPreferences())
                let handle = ClipboardHandle(
                    storageDirectory: FileManager.default.temporaryDirectory
                        .appendingPathComponent("mono-snapshots-clipboard-\(UUID().uuidString)", isDirectory: true),
                    settings: settings
                )
                ClipboardPane(settings: settings, clipboard: handle)
            },
            SnapshotScene("clipboard-settings-paused", size: CGSize(width: 640, height: 520)) {
                let settings = ClipboardSettings(store: InMemoryPreferences())
                let handle = ClipboardHandle(
                    storageDirectory: FileManager.default.temporaryDirectory
                        .appendingPathComponent("mono-snapshots-clipboard-\(UUID().uuidString)", isDirectory: true),
                    settings: settings
                )
                let _ = handle.setPaused(true, for: 15 * 60)
                ClipboardPane(settings: settings, clipboard: handle)
            },
        ]
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoApp
import MonoCore
import MonoDesignSystem
import MonoIsland
import MonoShelf
import SwiftUI

// Scenes for: shelf. Every item is invented; no file is read.
extension SnapshotScenes {
    static var shelf: [SnapshotScene] {
        ShelfPreview.Scenario.allCases.map { scenario in
            SnapshotScene("shelf-panel-\(scenario.rawValue)", settle: 0.9) { ShelfPreview.panel(scenario) }
        } + [
            SnapshotScene("shelf-pane", size: CGSize(width: 560, height: 900)) {
                let handle = ShelfPreview.handle(count: 6)
                ShelfPane(settings: handle.settings, shelf: handle)
            },
            SnapshotScene("shelf-island-widget", schemes: [.dark], backdrop: .black) {
                VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                    ForEach([0, 1, 6, 100], id: \.self) { count in
                        let widget = ShelfIslandWidget(shelf: ShelfPreview.handle(count: count))
                        HStack(spacing: MonoSpacing.sm) {
                            IslandWidgetPreview(widget: widget, part: .tile, width: 189, density: .regular)
                            IslandWidgetPreview(widget: widget, part: .tile, width: 386, density: .regular)
                            IslandWidgetPreview(widget: widget, part: .compact(height: 32), width: 74)
                        }
                    }
                }
                .padding(MonoSpacing.sm)
            },
            SnapshotScene("shelf-island-detail", schemes: [.dark], backdrop: .black) {
                VStack(spacing: MonoSpacing.lg) {
                    ForEach([false, true], id: \.self) { names in
                        ShelfIslandWidget(shelf: ShelfPreview.handle(count: 6, showsNames: names))
                            .makeDetailView(context: IslandWidgetContext(density: .regular, width: 386))
                            .frame(width: 386, height: IslandLayout.detailHeight(for: .regular))
                            .monoSurfaceContext(.island)
                    }
                }
                .padding(MonoSpacing.lg)
            },
            SnapshotScene("shelf-island-drop", schemes: [.dark], backdrop: .black) {
                VStack(spacing: MonoSpacing.md) {
                    ShelfIslandDropView(state: .ready(count: 3)).frame(width: 386, height: 118)
                    ShelfIslandDropView(state: .refused).frame(width: 386, height: 118)
                    ShelfIslandDropView(state: .full(count: 1, limit: 50)).frame(width: 386, height: 118)
                }
                .padding(MonoSpacing.lg)
            },
        ]
    }
}

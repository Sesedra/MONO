// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoCore
import MonoDesignSystem
import SwiftUI

/// The Island's widgets for the menu bar popover: the same composition as
/// the open Island, on the same black surface, for the menu-bar-only mode
/// (and for anyone who would rather look there).
///
/// It shows the widgets of the running Island and nothing when the Island is
/// off. While it is on screen the widgets are "visible" in the sense of
/// `IslandWidget.setVisible`, so periodic readings run exactly then.
public struct IslandMenuBarView: View {
    private let handle: IslandHandle
    private let width: CGFloat
    @ViewState private var detail: IslandWidgetID?
    @ViewState private var isRevealed = false

    /// `width` is the outer width of the black card.
    public init(handle: IslandHandle, width: CGFloat = 300) {
        self.handle = handle
        self.width = width
    }

    public var body: some View {
        if let model = handle.model {
            VStack(alignment: .leading, spacing: IslandLayout.expandedHeaderSpacing) {
                IslandHeaderView(isPinned: false)
                    .frame(height: IslandLayout.expandedHeaderHeight)
                    .monoStagger(index: 0, isVisible: isRevealed, from: .top, distance: IslandStaging.distance)
                IslandWidgetBoard(
                    widgets: model.widgets,
                    density: model.density,
                    width: max(0, width - 2 * Self.padding),
                    isPinned: true,
                    isRevealed: isRevealed,
                    detail: $detail
                )
            }
            .padding(Self.padding)
            .frame(width: width)
            .background(MonoColor.islandBackground, in: MonoRadius.shape(MonoRadius.lg))
            .monoAnimation(.layout, value: detail)
            .monoDensity(model.density.mono)
            // The same black surface as the Island, in every appearance.
            .monoSurfaceContext(.island)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("MONO Island")
            .onAppear {
                isRevealed = true
                handle.setMenuBarContentVisible(true)
            }
            .onDisappear { handle.setMenuBarContentVisible(false) }
        }
    }

    private static let padding: CGFloat = 12

    /// Height of the card for the current composition, for hosts that need it
    /// before layout.
    @MainActor
    public static func height(
        for handle: IslandHandle, width: CGFloat = 300, showsDetail: Bool = false
    ) -> CGFloat {
        guard let model = handle.model else { return 0 }
        let items = IslandWidgetBoard.items(
            for: model.widgets, density: model.density, width: max(0, width - 2 * padding)
        )
        return 2 * padding + IslandLayout.expandedHeaderHeight + IslandLayout.expandedHeaderSpacing
            + IslandLayout.boardHeight(items: items, density: model.density, showsDetail: showsDetail)
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoCore
import MonoDesignSystem
import SwiftUI

/// The top of a display, drawn: the menu bar with MONO's mark, and the Island
/// around the housing or as a tab. The tour shows where MONO lives instead of
/// describing it. It shows glyphs and never a figure: nothing here is a
/// reading of this Mac. It moves when it opens, and rests otherwise.
struct OnboardingStage: View {
    let hasNotch: Bool
    /// No Island is drawn when the user chose the menu bar only.
    var showsIsland = true
    var isOpen: Bool
    /// Rings the mark in the menu bar.
    var pointsAtMenuBar = false
    @Environment(\.monoReduceMotion) private var reduceMotion

    static let height: CGFloat = 212
    /// What the resting Island adds on each side of the housing.
    private static let ear: CGFloat = 22

    var body: some View {
        ZStack(alignment: .top) {
            wallpaper
            menuBar
            if showsIsland { island }
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
        .environment(\.colorScheme, .dark)
        .accessibilityHidden(true)
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 20, bottomLeadingRadius: 8, bottomTrailingRadius: 8, topTrailingRadius: 20, style: .continuous
        )
    }

    /// Three still lights on black.
    private var wallpaper: some View {
        ZStack {
            MonoPalette.void
            light(.focus, at: UnitPoint(x: 0.12, y: 1.05))
            light(.creative, at: UnitPoint(x: 0.55, y: 1.25))
            light(.media, at: UnitPoint(x: 0.95, y: 0.95))
        }
    }

    private func light(_ hue: MonoHue, at center: UnitPoint) -> some View {
        RadialGradient(colors: [hue.accent.opacity(0.5), hue.accent.opacity(0)], center: center, startRadius: 0, endRadius: 270)
    }

    private var menuBar: some View {
        HStack(spacing: MonoSpacing.md) {
            Circle().frame(width: 9, height: 9)
            ForEach([30, 22, 26, 20] as [CGFloat], id: \.self) { Capsule().frame(width: $0, height: 5) }
            Spacer()
            MonoMarkGlyph(size: 13)
                .foregroundStyle(MonoPalette.snow)
                .padding(5)
                .background(Circle().fill(Color.white.opacity(pointsAtMenuBar ? 0.22 : 0)))
                .overlay(Circle().strokeBorder(MonoHue.energy.accent, lineWidth: pointsAtMenuBar ? 2 : 0))
            Capsule().frame(width: 14, height: 5)
            Capsule().frame(width: 38, height: 5)
        }
        .foregroundStyle(MonoPalette.snow.opacity(0.4))
        .padding(.horizontal, MonoSpacing.lg)
        .frame(height: 30)
        .background(Color.black.opacity(0.28))
    }

    private var island: some View {
        let size = isOpen ? CGSize(width: 330, height: 142) : CGSize(width: hasNotch ? 104 + 2 * Self.ear : 40, height: hasNotch ? 26 : 18)
        let shape = UnevenRoundedRectangle(
            bottomLeadingRadius: isOpen ? 26 : 9, bottomTrailingRadius: isOpen ? 26 : 9, style: .continuous
        )
        // The shape alone gives the size; what it holds is laid over it.
        return shape
            .fill(Color.black)
            .frame(width: size.width, height: size.height)
            .overlay {
                // At rest: one mark for what is under way (D55), as on the Mac.
                MonoIcon("music.note", scale: .small)
                    .foregroundStyle(MonoHue.media.accent)
                    .frame(width: hasNotch ? Self.ear : nil)
                    .frame(maxWidth: .infinity, alignment: hasNotch ? .trailing : .center)
                    .opacity(isOpen ? 0 : 1)
            }
            .overlay(alignment: .top) {
                tiles
                    .fixedSize()
                    .frame(height: 142, alignment: .bottom)
                    .opacity(isOpen ? 1 : 0)
                    .scaleEffect(isOpen || reduceMotion ? 1 : 0.7, anchor: .top)
            }
            .overlay(alignment: .top) {
                if hasNotch {
                    // The camera housing, a shade away from the Island around it.
                    UnevenRoundedRectangle(bottomLeadingRadius: 8, bottomTrailingRadius: 8, style: .continuous)
                        .fill(Color(white: 0.11))
                        .frame(width: 104, height: 24)
                }
            }
            .clipShape(shape)
            .monoAnimation(.event, value: isOpen)
    }

    /// The tools of MONO, each in its colour.
    private var tiles: some View {
        HStack(spacing: 6) {
            ForEach(ModuleCatalog.all.filter { $0.id != .island }) { module in
                let hue = OnboardingCopy.hue(of: module.id)
                Image(systemName: module.symbolName)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(hue.accent)
                    .frame(width: 46, height: 88)
                    .background(hue.canvas, in: MonoRadius.shape(14))
            }
        }
        .padding(.bottom, MonoSpacing.md)
    }
}

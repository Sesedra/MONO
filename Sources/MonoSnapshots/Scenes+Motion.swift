// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoDesignSystem
import SwiftUI

/// Controls held under the pointer, whose movement is made by layers. The
/// left column is what SwiftUI draws for the same state: both must match.
extension SnapshotScenes {
    static var motion: [SnapshotScene] {
        [
            SnapshotScene("motion-swell", schemes: [.dark], backdrop: .black) {
                HStack(spacing: 40) {
                    VStack(spacing: 20) {
                        motionLyrics
                        motionLyrics.scaleEffect(1.05)
                    }
                    VStack(spacing: 20) {
                        motionLyrics.monoSpringy(hover: 1.05)
                        motionLyrics.monoSpringy(hover: 1.05).monoInteractionOverride(.hovered)
                    }
                }
                .padding(20)
                .monoSurfaceContext(.island)
            },
            SnapshotScene("motion-glyph", schemes: [.dark], backdrop: .black) {
                HStack(spacing: 20) {
                    motionButton
                    motionButton.monoInteractionOverride(.hovered)
                    motionButton.monoInteractionOverride(.pressed)
                    motionButton.disabled(true)
                }
                .padding(20)
                .monoSurfaceContext(.island)
            },
        ]
    }

    private static var motionButton: some View {
        MonoIconButton(symbol: "gearshape", label: "Settings", variant: .filled) {}
    }

    private static var motionLyrics: some View {
        HStack(spacing: MonoSpacing.xs) {
            MonoIcon("quote.bubble", scale: .micro)
            Text(verbatim: "Lyrics").monoTextStyle(.captionEmphasised)
        }
        .foregroundStyle(MonoHue.media.label)
        .padding(.horizontal, MonoSpacing.sm)
        .frame(height: 20)
        .background(MonoHue.media.track, in: Capsule())
    }
}

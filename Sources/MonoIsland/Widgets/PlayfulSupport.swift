// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import MonoDesignSystem
import SwiftUI

/// Tells when the calendar day changes (midnight, a new time zone, a new
/// date, or on wake if the day changed during sleep). One observer, no timer.
@MainActor
final class DayChangeObserver {
    private var token: (any NSObjectProtocol)?
    private let center: NotificationCenter

    init(center: NotificationCenter = .default) { self.center = center }

    var isObserving: Bool { token != nil }

    func start(_ onChange: @escaping @MainActor () -> Void) {
        guard token == nil else { return }
        token = center.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { _ in
            // Delivered on the main queue, as asked.
            MainActor.assumeIsolated { onChange() }
        }
    }

    func stop() {
        if let token { center.removeObserver(token) }
        token = nil
    }
}

extension View {
    /// A word of a playful tile, in the widest and heaviest system face.
    func playfulTitle(_ size: CGFloat, _ color: PlayfulColor, lines: Int = 1) -> some View {
        font(.system(size: size, weight: .black).width(.expanded))
            .foregroundStyle(color.color)
            .lineLimit(lines)
            .minimumScaleFactor(0.6)
            .contentTransition(.identity)
    }

    func playfulCaption(_ color: PlayfulColor) -> some View {
        monoTextStyle(.captionEmphasised)
            .foregroundStyle(color.color)
            .contentTransition(.identity)
    }
}

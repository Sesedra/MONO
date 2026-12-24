// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore

/// A second place to look for the words of a song, after the player itself.
/// Without one, lyrics are Music's own.
@MainActor
public struct OnlineLyrics {
    /// Named under the words: they are not the player's.
    let credit: String
    /// Read inside view bodies, so it must be an observable fact.
    let isAllowed: @MainActor () -> Bool
    let find: @MainActor (NowPlayingTrack) async -> String?

    init(credit: String, isAllowed: @escaping @MainActor () -> Bool, find: @escaping @MainActor (NowPlayingTrack) async -> String?) {
        self.credit = credit
        self.isAllowed = isAllowed
        self.find = find
    }
}

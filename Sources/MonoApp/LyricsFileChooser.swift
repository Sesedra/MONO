// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoIsland
import UniformTypeIdentifiers

/// Asks for the lyrics file of the song that is playing. Only ever after a
/// press on "Import": it brings MONO to the front, which opening the Island
/// must not do.
@MainActor
enum LyricsFileChooser {
    static func choose() async -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = LyricsLibrary.fileExtensions.compactMap { UTType(filenameExtension: $0) }
        panel.message = String(localized: "Choose the lyrics of the song that is playing: an LRC file follows the music, a TXT file is read by hand.")
        panel.prompt = String(localized: "Import")
        // The open panel needs an active application, unlike the Island.
        NSApp.activate()
        return await withCheckedContinuation { continuation in
            panel.begin { response in continuation.resume(returning: response == .OK ? panel.url : nil) }
        }
    }
}

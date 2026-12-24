// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import os

/// The modules MONO knows about. `island`, `clipboard`, `command` and
/// `windows` are implemented; the others are declared so the UI can state
/// honestly that they are planned.
/// A planned iteration is a proposal, not a promise.
public enum ModuleCatalog {
    public static let island = ModuleDescriptor(
        id: .island,
        title: "Island",
        summary: "Glanceable status and live activities at the notch.",
        symbolName: "capsule.portrait.tophalf.filled",
        availability: .available,
        enabledByDefault: true
    )

    public static let clipboard = ModuleDescriptor(
        id: .clipboard,
        title: "Clipboard",
        summary: "Searchable clipboard history that stays on this Mac.",
        symbolName: "doc.on.clipboard",
        availability: .available
        // Off until the user turns it on: reading the clipboard is a
        // privacy decision that MONO does not take for them.
    )

    public static let command = ModuleDescriptor(
        id: .command,
        title: "Command",
        summary: "A keyboard launcher for apps, actions and MONO itself.",
        symbolName: "command",
        availability: .available,
        // On from the first launch (D17): it records no personal data and
        // needs no permission. Its only memory is a bounded list of
        // application and command identifiers.
        enabledByDefault: true
    )

    public static let windows = ModuleDescriptor(
        id: .windows,
        title: "Windows",
        summary: "Snap, tile and preview windows from the keyboard.",
        symbolName: "macwindow.on.rectangle",
        availability: .available,
        // Off until the user turns it on (D17): it registers global
        // shortcuts on common key combinations.
        // Accessibility is optional (D19): asked for when the user places a
        // window, not to start the module. A refusal must leave everything
        // else of MONO working, Windows' own settings included.
        optionalPermissions: [.accessibility]
    )

    public static let monitor = ModuleDescriptor(
        id: .monitor,
        title: "Monitor",
        summary: "Processor, memory, network, storage and battery",
        symbolName: "chart.bar.fill",
        availability: .available
    )

    public static let shelf = ModuleDescriptor(
        id: .shelf,
        title: "Shelf",
        summary: "A temporary place to park files while you drag.",
        symbolName: "tray",
        availability: .available
    )

    public static let creative = ModuleDescriptor(
        id: .creative,
        title: "Creative",
        summary: "Colours, captures and text in images",
        symbolName: "paintpalette",
        availability: .available,
        optionalPermissions: [.screenRecording]
    )

    public static let all: [ModuleDescriptor] = [island, clipboard, command, windows, monitor, shelf, creative]
}

/// Unified logging. Nothing here leaves the Mac: `os.Logger` writes to the
/// local system log only.
public enum MonoLog {
    public static let subsystem = "studio.sedra.mono"

    public static let clipboard = Logger(subsystem: subsystem, category: "clipboard")
    public static let lifecycle = Logger(subsystem: subsystem, category: "lifecycle")
    public static let island = Logger(subsystem: subsystem, category: "island")
    public static let shortcuts = Logger(subsystem: subsystem, category: "shortcuts")
    public static let storage = Logger(subsystem: subsystem, category: "storage")
    public static let app = Logger(subsystem: subsystem, category: "app")
    public static let command = Logger(subsystem: subsystem, category: "command")
    public static let windows = Logger(subsystem: subsystem, category: "windows")
}

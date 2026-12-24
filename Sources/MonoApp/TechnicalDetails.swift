// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoIsland

/// What helps to understand a defect of display, for the user to read and
/// send themselves: versions, shapes of the displays, places of MONO's own
/// windows. No name, no path, no other application, nothing they typed.
@MainActor
enum TechnicalDetails {
    static func text(info: AppInfo, island: IslandHandle, mode: IslandDisplayMode) -> String {
        var system = utsname()
        uname(&system)
        let processor = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let version = ProcessInfo.processInfo.operatingSystemVersion
        var lines = [
            "MONO \(info.version) (\(info.build)), macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion), \(processor)",
            "Island: \(island.state.logDescription), mode \(mode.rawValue)",
        ]
        for (index, screen) in ScreenDescriptor.current().enumerated() {
            lines.append(
                "Display \(index + 1): \(screen.kind.rawValue), frame \(short(screen.frame)), visible \(short(screen.visibleFrame)), "
                    + "scale \(screen.backingScale), menu bar \(screen.menuBar)\(screen.isMenuBarHidden ? " (taken as hidden)" : "")"
            )
        }
        for window in NSApp.windows where window.isVisible {
            lines.append("Window: level \(window.level.rawValue), \(short(window.frame))")
        }
        return lines.joined(separator: "\n")
    }

    private static func short(_ rect: CGRect) -> String {
        "\(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))×\(Int(rect.height))"
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

// Lists the on-screen windows of one process: layer, position and size.
// Used by the measurement scripts to confirm what the Island is really
// showing (window list metadata needs no Screen Recording permission).
//
//   winlist <pid>
import CoreGraphics
import Foundation

guard let pid = CommandLine.arguments.dropFirst().first.flatMap({ Int32($0) }) else {
    FileHandle.standardError.write(Data("usage: winlist <pid>\n".utf8))
    exit(2)
}
let windows = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
for window in windows where (window[kCGWindowOwnerPID as String] as? Int32) == pid {
    guard (window[kCGWindowIsOnscreen as String] as? Bool) == true else { continue }
    let bounds = window[kCGWindowBounds as String] as? [String: Any] ?? [:]
    func number(_ key: String) -> Int { Int((bounds[key] as? Double) ?? 0) }
    print("layer=\(window[kCGWindowLayer as String] ?? 0) x=\(number("X")) y=\(number("Y")) w=\(number("Width")) h=\(number("Height"))")
}

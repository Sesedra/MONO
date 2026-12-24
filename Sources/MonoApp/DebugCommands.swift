// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

#if DEBUG
import Foundation
import MonoCore
import MonoIsland

// Commands for demonstrations and reviews, compiled into Debug builds only.
// They raise *synthetic* activities and switch settings so that every
// animation can be watched on demand. A Release build contains none of this:
// in production the Island only ever shows real events.
//
//   mono://debug/activity/<power-on|power-off|clipboard|track|event|critical>
//   mono://debug/burst            three activities at once, to watch arbitration
//   mono://debug/mode/<auto|notch|floating|onDemand|menuBarOnly>
//   mono://debug/page/<1, 2…>     turn the pages of the open Island
//   mono://debug/quickpanel/<open|close>   the menu bar panel
//   mono://debug/module/<id>/<on|off>      a module's switch
//   mono://debug/silent/<on|off>
//   mono://debug/density/<compact|regular|comfortable>

extension AppController {
    /// Returns true when `url` was a debug command.
    func handleDebugCommand(_ url: URL) -> Bool {
        guard url.host == "debug" else { return false }
        let parts = Array(url.pathComponents.dropFirst())
        guard let command = parts.first else { return false }
        let argument = parts.dropFirst().first
        let services = debugServices
        let arbiter = services.modules.activities

        switch (command, argument) {
        case ("activity", let kind?):
            guard let request = Self.syntheticActivity(kind) else { return false }
            let disposition = arbiter.submit(request)
            MonoLog.app.notice("debug activity \(kind, privacy: .public): \(String(describing: disposition), privacy: .public)")
        case ("burst", _):
            // High first, then low, then normal: the queue must reorder the
            // last two. (Sent lowest first, each would simply pre-empt the
            // one before it, and only the last would be seen.)
            for kind in ["event", "clipboard", "track"] {
                if let request = Self.syntheticActivity(kind) {
                    let disposition = arbiter.submit(request)
                    MonoLog.app.notice("debug burst \(kind, privacy: .public): \(String(describing: disposition), privacy: .public)")
                }
            }
        case ("mode", let raw?):
            guard let mode = IslandDisplayMode(rawValue: raw) else { return false }
            services.islandSettings.displayMode = mode
        case ("page", let raw?):
            guard let page = Int(raw) else { return false }
            services.island.debugShowPage(page - 1)
        case ("quickpanel", let value?):
            if value == "open" { _ = debugShowQuickPanel() } else { debugCloseQuickPanel() }
        case ("module", let raw?):
            // Exactly what the switch in the quick panel does.
            guard let on = parts.dropFirst(2).first else { return false }
            Task { await services.modules.setEnabled(ModuleID(rawValue: raw), on == "on") }
        case ("silent", let value?):
            services.islandSettings.isSilent = value == "on"
        case ("density", let raw?):
            guard let density = IslandDensity(rawValue: raw) else { return false }
            services.islandSettings.density = density
        default:
            return false
        }
        return true
    }

    private static func syntheticActivity(_ kind: String) -> ActivityRequest? {
        switch kind {
        case "power-on":
            ActivityRequest(source: .island, kind: .power, symbolName: "bolt.fill", title: "Charging", value: "61%", tone: .positive, coalescingKey: "power")
        case "power-off":
            ActivityRequest(source: .island, kind: .power, symbolName: "bolt.slash.fill", title: "On battery", value: "61%", coalescingKey: "power")
        case "clipboard":
            ActivityRequest(source: .clipboard, kind: .clipboard, priority: .low, symbolName: "doc.on.clipboard", title: "Copied", coalescingKey: "clipboard.copy")
        case "track":
            ActivityRequest(source: .island, kind: .media, symbolName: "music.note", title: "Paper Boats", isTitleVerbatim: true, value: "The Example Band", coalescingKey: "media.track")
        case "event":
            ActivityRequest(source: .island, kind: .calendar, priority: .high, symbolName: "calendar", title: "Design review", isTitleVerbatim: true, value: "5 min", tone: .warning)
        case "critical":
            ActivityRequest(source: .island, kind: .power, priority: .critical, symbolName: "battery.0percent", title: "Battery low", value: "5%", tone: .critical)
        default:
            nil
        }
    }
}
#endif

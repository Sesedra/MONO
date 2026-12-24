// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoClipboard
import MonoCommand
import MonoCore
import MonoDesignSystem
import MonoShortcuts
import MonoStorage
import MonoUpdates
import Testing
@testable import MonoApp
@testable import MonoCreative
@testable import MonoIsland
@testable import MonoMonitor
@testable import MonoShelf
@testable import MonoWindows

/// What is on the disk of somebody who already uses MONO.
///
/// These lists are frozen. A failure here means that an update would lose a
/// setting: a renamed key or value reads as "never chosen". Adding a key or a
/// value is a new line. Changing or removing one needs a migration that reads
/// the old form, and its own test; only then may the line change.
@Suite("Stored formats: what an update must still read")
@MainActor
struct StoredFormatTests {
    /// Notes each key read, and as what.
    private final class Recorder: PreferencesStoring {
        var reads: [String: String] = [:]
        let values = InMemoryPreferences()

        private func note(_ key: String, _ format: String) {
            if key.hasPrefix(PreferenceAside.prefix) { return }
            reads[key] = reads[key].map { $0.split(separator: "|").contains(Substring(format)) ? $0 : "\($0)|\(format)" } ?? format
        }

        func bool(forKey key: String) -> Bool? { note(key, "bool"); return values.bool(forKey: key) }
        func int(forKey key: String) -> Int? { note(key, "int"); return values.int(forKey: key) }
        func double(forKey key: String) -> Double? { note(key, "double"); return values.double(forKey: key) }
        func string(forKey key: String) -> String? { note(key, "string"); return values.string(forKey: key) }
        func data(forKey key: String) -> Data? { note(key, "data"); return values.data(forKey: key) }
        func set(_ value: Bool, forKey key: String) { values.set(value, forKey: key) }
        func set(_ value: Int, forKey key: String) { values.set(value, forKey: key) }
        func set(_ value: Double, forKey key: String) { values.set(value, forKey: key) }
        func set(_ value: String, forKey key: String) { values.set(value, forKey: key) }
        func set(_ value: Data, forKey key: String) { values.set(value, forKey: key) }
        func removeValue(forKey key: String) { values.removeValue(forKey: key) }
        func allKeys() -> [String] { values.allKeys() }
    }

    private static let keys: [String: String] = [
        "app.appearance": "string", "app.hasCompletedOnboarding": "bool", "app.language": "string", "app.motion": "string",
        "app.onboarding.deferred": "bool", "app.onboarding.step": "int", "app.showMenuBarIcon": "bool", "app.transparency": "string",
        "clipboard.autoResumeMinutes": "int", "clipboard.capturesFiles": "bool", "clipboard.capturesImages": "bool",
        "clipboard.capturesLinks": "bool", "clipboard.capturesText": "bool", "clipboard.detectsColors": "bool",
        "clipboard.excludedApps": "string", "clipboard.filtersSensitiveContent": "bool", "clipboard.keepsRichText": "bool",
        "clipboard.maxAgeDays": "int", "clipboard.maxImageMegabytes": "int", "clipboard.maxItems": "int",
        "clipboard.maxTextKilobytes": "int", "clipboard.maxTotalMegabytes": "int", "clipboard.oneTimeCodeMinutes": "int",
        "clipboard.oneTimeCodes": "string", "clipboard.pauseResumeAt": "double", "clipboard.paused": "bool",
        "clipboard.showsIslandFeedback": "bool", "clipboard.showsPreviewOnIsland": "bool",
        "command.calculates": "bool", "command.fileScope": "string", "command.keepsRecents": "bool", "command.maxFileResults": "int",
        "command.searchesApplications": "bool", "command.searchesCommands": "bool", "command.searchesFiles": "bool", "command.usage": "data",
        "connected.updates.agreed": "int", "connected.weather.agreed": "int",
        "creative.capturesPointer": "bool", "creative.colorFormat": "string", "creative.colorHistory": "data",
        "creative.copiesPickedColor": "bool", "creative.correctsText": "bool", "creative.hexIncludesHash": "bool",
        "creative.historyLimit": "int", "creative.offersClipboardColor": "bool", "creative.palettes": "data",
        "creative.showsIslandFeedback": "bool", "creative.textLanguage": "string",
        "island.activityDuration": "double", "island.density": "string", "island.disabledWidgets": "data",
        "island.display.builtIn": "string", "island.display.external": "string", "island.display.housing": "string",
        "island.displayMode": "string", "island.floatingOnNotchlessDisplays": "bool", "island.hoverDelayMilliseconds": "int",
        "island.isSilent": "bool", "island.openTrigger": "string", "island.optedInWidgets": "data", "island.restingStyle": "string",
        "island.screenPreference": "string", "island.showsPowerActivity": "bool", "island.splitsIntoPages": "bool", "island.widgetOrder": "data",
        "module.clipboard.enabled": "bool", "module.command.enabled": "bool", "module.creative.enabled": "bool", "module.island.enabled": "bool",
        "module.monitor.enabled": "bool", "module.shelf.enabled": "bool", "module.windows.enabled": "bool",
        "monitor.menuBarMetrics": "string", "monitor.menuBarRefreshSeconds": "int", "monitor.metrics": "string",
        "monitor.refreshSeconds": "int", "monitor.showsInMenuBar": "bool",
        "shelf.acceptsIslandDrops": "bool", "shelf.afterDragOut": "string", "shelf.keepsItems": "bool", "shelf.maxContentMegabytes": "int",
        "shelf.maxItems": "int", "shelf.maxTotalMegabytes": "int", "shelf.showsIslandFeedback": "bool", "shelf.showsNamesOnIsland": "bool",
        "updates.automatic": "bool", "updates.channel": "string", "updates.lastAttempt": "double", "updates.lastCheck": "double",
        "weather.place": "data", "weather.unit": "string",
        "windows.gap": "int", "windows.profiles": "data", "windows.showsIslandFeedback": "bool",
    ]

    @Test("every key read when MONO starts, and its type")
    func keys() {
        let recorder = Recorder()
        let wiring = WiringRig(preferences: recorder)
        withExtendedLifetime(wiring) {
            let read = recorder.reads
            #expect(Set(read.keys).subtracting(Self.keys.keys).sorted() == [], "a new key: add it to the list")
            #expect(Set(Self.keys.keys).subtracting(read.keys).sorted() == [], "a key nobody reads any more: a setting is lost")
            for (key, format) in Self.keys where read[key] != nil { #expect(read[key] == format, "\(key)") }
        }
        // Nothing is written by reading: a first launch leaves no trace of defaults.
        #expect(recorder.allKeys() == [])
        #expect(UserDefaultsPreferences.keyPrefix == "mono.")
    }

    @Test("the values of every choice")
    func values() {
        func raw<Value: CaseIterable & RawRepresentable>(_: Value.Type) -> [String] where Value.RawValue == String {
            Value.allCases.map(\.rawValue).sorted()
        }
        #expect(raw(AppAppearance.self) == ["dark", "light", "system"])
        #expect(raw(AppLanguage.self) == ["en", "fr", "system"])
        #expect(raw(MonoMotionPreference.self) == ["reduced", "system"])
        #expect(raw(MonoTransparencyPreference.self) == ["reduced", "system"])
        #expect(raw(OneTimeCodeHandling.self) == ["expire", "keep", "skip"])
        #expect(raw(ClipboardContentKind.self) == ["color", "file", "image", "link", "text"])
        #expect(raw(CommandFileScope.self) == ["commonFolders", "home"])
        #expect(raw(CreativeColorFormat.self) == ["hex", "hsl", "rgb"])
        #expect(raw(IslandDisplayMode.self) == ["auto", "floating", "menuBarOnly", "notch", "onDemand"])
        #expect(raw(IslandDisplayKind.self) == ["builtIn", "external", "housing"])
        #expect(raw(IslandDisplayBehavior.self) == ["automatic", "compact", "off", "onDemand", "quiet"])
        #expect(raw(IslandOpenTrigger.self) == ["click", "hover"])
        #expect(raw(IslandRestingStyle.self) == ["compact", "minimal"])
        #expect(raw(IslandDensity.self) == ["comfortable", "compact", "regular"])
        #expect(raw(MonitorMetric.self) == ["battery", "cpu", "memory", "network", "storage"])
        #expect(raw(ShelfAfterDragOut.self) == ["keep", "remove"])
        #expect(raw(ShelfItemKind.self) == ["application", "archive", "audio", "document", "folder", "image", "other", "video"])
        #expect(raw(UpdateChannel.self) == ["beta", "stable"])
        #expect(raw(WeatherUnit.self) == ["automatic", "celsius", "fahrenheit"])
        #expect(raw(DisplayFallback.self) == ["current", "primary", "skip"])
        #expect(raw(WindowLayout.self) == [
            "bottomHalf", "bottomLeft", "bottomRight", "centre", "centreThird", "leftHalf", "leftThird", "leftTwoThirds", "maximise",
            "nextDisplay", "previousDisplay", "rightHalf", "rightThird", "rightTwoThirds", "topHalf", "topLeft", "topRight",
        ])
    }

    @Test("the names of the shortcuts, and how one is written")
    func shortcuts() {
        let names: [ShortcutID] = [
            .openControl, .toggleIsland, .showClipboardHistory, .showCommandPalette, .toggleMonitor, .toggleShelf, .openCreative,
            .showWindowsPicker, .restoreWindow, .undoWindowPlacement, WindowLayout.leftHalf.shortcutID,
        ]
        #expect(names.map(\.rawValue) == [
            "app.openControl", "island.toggle", "clipboard.showHistory", "command.show", "monitor.toggle", "shelf.toggle", "creative.open",
            "windows.showPicker", "windows.restore", "windows.undo", "windows.leftHalf",
        ])
        #expect(CreativeModule.shortcuts.map(\.id.rawValue).sorted() == [
            "creative.captureArea", "creative.captureDisplay", "creative.captureWindow", "creative.open", "creative.openColors",
            "creative.pickColor", "creative.recogniseText",
        ])
        let store = InMemoryPreferences()
        store.set("40:9", forKey: "shortcut.app.openControl")
        store.set("none", forKey: "shortcut.island.toggle")
        let rig = WiringRig(preferences: store)
        let shortcuts: ShortcutCenter = rig.services.shortcuts
        #expect(shortcuts.combo(for: AppServices.openControlShortcut) == KeyCombo(keyCode: 40, modifiers: [.control, .command]))
        let island = ShortcutDefinition(id: .toggleIsland, title: "", owner: .island, defaultCombo: KeyCombo(keyCode: 1, modifiers: .option))
        #expect(shortcuts.combo(for: island) == nil)
        withExtendedLifetime(rig) {}
    }

    @Test("lists written by 0.5.0-beta.1 are read whole, and none is taken for a damaged one")
    func lists() throws {
        let id = "7B0E7F64-1A0B-4B8B-9C9A-0D6C0D8A2A11"
        let store = InMemoryPreferences()
        let stored = [
            "creative.colorHistory": #"["FF5C9A","00000080"]"#,
            "creative.palettes": #"[{"id":"\#(id)","name":"Sea","colors":["0A84FF"]}]"#,
            "island.widgetOrder": #"["clock","battery"]"#,
            "windows.profiles": #"[{"id":"\#(id)","name":"Work","assignments":[{"id":"\#(id)","bundleID":"com.example.a","placement":{"layout":"leftHalf"},"display":"display:X","fallback":"skip"},{"id":"8B0E7F64-1A0B-4B8B-9C9A-0D6C0D8A2A11","bundleID":"com.example.b","placement":{"rect":{"x":0,"y":0,"width":0.5,"height":0.25}},"display":"primary","fallback":"current"}]}]"#,
            "command.usage": #"{"version":1,"favourites":["app:a"],"recents":[{"id":"action:b","count":3,"lastUsed":1700000000}]}"#,
            "weather.place": #"{"name":"Lyon","region":"France","latitude":45.76,"longitude":4.84}"#,
        ]
        for (key, text) in stored { store.set(Data(text.utf8), forKey: key) }
        let rig = WiringRig(preferences: store)
        let services: AppServices = rig.services
        #expect(services.creative.library.history.map(\.hexDigits) == ["FF5C9A", "00000080"])
        #expect(services.creative.library.palettes.map(\.name) == ["Sea"])
        #expect(services.islandSettings.widgetOrder.map(\.rawValue) == ["clock", "battery"])
        let lines = try #require(services.windowsSettings.profiles.first).assignments
        #expect(lines.map(\.placement) == [.layout(.leftHalf), .custom(UnitRect(x: 0, y: 0, width: 0.5, height: 0.25))])
        #expect(lines.map(\.display) == [.specific(uuid: "X"), .primary] && lines.map(\.fallback) == [.skip, .current])
        let usage = CommandUsageStore(preferences: store)
        #expect(usage.favourites == ["app:a"] && usage.record(for: "action:b")?.count == 3)
        #expect(usage.record(for: "action:b")?.lastUsed == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(services.weatherSettings.place?.name == "Lyon")
        #expect(store.allKeys().filter { $0.hasPrefix(PreferenceAside.prefix) } == [])

        let shelf = #"{"version":1,"items":[{"id":"\#(id)","name":"a.png","kind":"image","byteCount":4,"source":{"owned":{"box":"\#(id)","fileName":"a.png"}},"addedAt":780000000},{"id":"8B0E7F64-1A0B-4B8B-9C9A-0D6C0D8A2A11","name":"b","kind":"folder","childCount":2,"source":{"original":{"bookmark":"AAEC"}},"addedAt":780000001}]}"#
        let index = try JSONDecoder().decode(ShelfStore.Index.self, from: Data(shelf.utf8))
        #expect(index.items.map(\.kind) == [.image, .folder] && index.items[1].source == .original(bookmark: Data([0, 1, 2])))
        #expect(PreferenceAside.isSameJSON(Data(shelf.utf8), try JSONEncoder().encode(index)))
        withExtendedLifetime(rig) {}
    }
}

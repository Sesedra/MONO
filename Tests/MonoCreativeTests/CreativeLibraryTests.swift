// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Testing
@testable import MonoCreative

@MainActor
@Suite("Creative · history, palettes, undo, settings")
struct CreativeLibraryTests {
    private let store = InMemoryPreferences()
    private func color(_ value: Int) -> CreativeColor { CreativeColor(red: UInt8(value % 256), green: UInt8(value / 256), blue: 7) }

    @Test("the history is bounded, newest first, without repeats")
    func history() {
        let library = CreativeLibrary(store: store)
        for value in 0..<100 { library.record(color(value), limit: 24) }
        #expect(library.history.count == 24 && library.latest == color(99))
        library.record(color(90), limit: 24)
        #expect(library.latest == color(90) && library.history.count == 24)
        library.trimHistory(to: 12)
        #expect(library.history.count == 12)
        library.record(color(1), limit: 0)
        #expect(library.history.isEmpty)
        library.record(color(1), limit: 5_000)
        #expect(library.history.count == 1)
    }

    @Test("palettes are created, renamed, reordered and survive a relaunch")
    func palettes() throws {
        let library = CreativeLibrary(store: store)
        let first = try #require(library.addPalette(named: "  Autumn\nposter  ", colors: [color(1), color(2), color(1)]))
        let second = try #require(library.addPalette(named: ""))
        #expect(first.name == "Autumn poster" && first.colors.count == 2 && !second.name.isEmpty)
        #expect(!library.renamePalette(second.id, to: "   "))
        #expect(library.renamePalette(second.id, to: String(repeating: "x", count: 200)))
        #expect(library.palette(second.id)?.name.count == CreativePalette.maximumNameLength)
        library.movePalette(second.id, to: 0)
        library.movePalette(second.id, to: 99)
        library.movePalette(second.id, to: -4)
        #expect(library.palettes.map(\.id) == [second.id, first.id])
        #expect(library.add(color(3), to: first.id) == .added)
        #expect(library.add(color(3), to: first.id) == .alreadyThere)
        #expect(library.add(color(3), to: UUID()) == .noPalette)
        library.move(color(3), to: 0, in: first.id)
        #expect(library.palette(first.id)?.colors == [color(3), color(1), color(2)])
        #expect(library.replace(color(1), with: color(9), in: first.id))
        #expect(library.replace(color(9), with: color(2), in: first.id), "two equal swatches become one")
        #expect(library.palette(first.id)?.colors == [color(3), color(2)])
        #expect(CreativeLibrary(store: store).palettes == library.palettes)
    }

    @Test("limits hold")
    func limits() throws {
        let library = CreativeLibrary(store: store)
        let palette = try #require(library.addPalette(named: "Full", colors: (0..<100).map(color)))
        #expect(palette.colors.count == CreativePalette.maximumColors)
        #expect(library.add(color(200), to: palette.id) == .full)
        while library.addPalette(named: "p") != nil {}
        #expect(library.palettes.count == CreativeLibrary.maximumPalettes)
    }

    @Test("undo gives back what was deleted, where it was, and touches nothing added since")
    func undo() throws {
        let library = CreativeLibrary(store: store)
        let a = try #require(library.addPalette(named: "A", colors: [color(1), color(2), color(3)]))
        let b = try #require(library.addPalette(named: "B"))
        library.remove(color(2), from: a.id)
        library.deletePalette(a.id)
        library.record(color(50), limit: 24)
        library.clearHistory()
        library.record(color(51), limit: 24)
        #expect(library.lastRemoval == .history(1))
        #expect(library.undo() && library.history == [color(51), color(50)])
        #expect(library.lastRemoval == .palette("A"))
        #expect(library.undo() && library.palettes.map(\.id) == [a.id, b.id])
        #expect(library.undo() && library.palette(a.id)?.colors == [color(1), color(2), color(3)])
        #expect(!library.undo() && library.lastRemoval == nil)
        library.remove(color(1), from: a.id)
        library.deletePalette(a.id)
        library.forgetUndo()
        #expect(!library.undo())
    }

    @Test("a damaged or foreign preferences file is read without harm")
    func damaged() {
        store.set(Data("not json".utf8), forKey: "creative.palettes")
        store.set(Data(##"["FF5C9A","zz","#FF5C9A","00000080"]"##.utf8), forKey: "creative.colorHistory")
        let library = CreativeLibrary(store: store)
        #expect(library.palettes.isEmpty)
        #expect(library.history.map(\.hexDigits) == ["FF5C9A", "00000080"])
        let id = UUID().uuidString
        store.set(Data(#"[{"id":"\#(id)","name":"A","colors":["x"]},{"id":"\#(id)","name":"B","colors":[]},{"id":"\#(UUID().uuidString)","name":" ","colors":[]}]"#.utf8), forKey: "creative.palettes")
        #expect(CreativeLibrary(store: store).palettes.map(\.name) == ["A"])
    }

    @Test("palettes this version cannot read whole are kept aside before the list is written again")
    func aside() {
        let ours = #"{"id":"\#(UUID().uuidString)","name":"A","colors":["FF5C9A"]}"#
        store.set(Data("[\(ours)]".utf8), forKey: "creative.palettes")
        #expect(CreativeLibrary(store: store).palettes.count == 1)
        #expect(store.data(forKey: "aside.creative.palettes") == nil)

        let newer = Data(#"[\#(ours),{"id":7,"swatches":[]},{"id":"\#(UUID().uuidString)","name":"B","colors":[],"note":"x"}]"#.utf8)
        store.set(newer, forKey: "creative.palettes")
        let library = CreativeLibrary(store: store)
        #expect(library.palettes.map(\.name) == ["A", "B"])
        library.addPalette(named: "C")
        #expect(store.data(forKey: "aside.creative.palettes") == newer)
        #expect(CreativeLibrary(store: store).palettes.map(\.name) == ["A", "B", "C"])
        #expect(store.data(forKey: "aside.creative.palettes") == newer)

        store.set(Data("{}".utf8), forKey: "creative.colorHistory")
        let damaged = CreativeLibrary(store: store)
        #expect(store.data(forKey: "aside.creative.colorHistory") != nil)
        damaged.clearHistory()
        #expect(store.data(forKey: "aside.creative.colorHistory") == nil)
    }

    @Test("settings persist; an out-of-range history is bounded")
    func settings() {
        let settings = CreativeSettings(store: store)
        #expect(settings.colorFormat == .hex && settings.copiesPickedColor && !settings.capturesPointer)
        settings.colorFormat = .hsl
        settings.hexIncludesHash = false
        settings.historyLimit = 9_000
        settings.textLanguage = "fr-FR"
        let again = CreativeSettings(store: store)
        #expect(again.colorFormat == .hsl && !again.hexIncludesHash && again.textLanguage == "fr-FR")
        #expect(again.historyLimit == CreativeLibrary.maximumHistory)
        #expect(again.text(of: color(255), as: .hex) == "FF0007")
    }
}

@MainActor
@Suite("Creative · colour studio")
struct CreativeStudioTests {
    private let pink = CreativeColor(red: 0xFF, green: 0x5C, blue: 0x9A)
    private let store = InMemoryPreferences()
    private let pasteboard = FakePasteboard()

    private func studio(_ clipboard: (@MainActor () async -> String?)? = nil) -> CreativeStudioModel {
        CreativeStudioModel(
            color: pink, library: CreativeLibrary(store: store), settings: CreativeSettings(store: store),
            pasteboard: pasteboard, clipboardColor: clipboard
        )
    }

    @Test("a field typed over moves the other two; a mistake is kept with its reason and changes nothing")
    func typing() {
        let model = studio()
        #expect(model.fields == [.hex: "FF5C9A", .rgb: "255 92 154", .hsl: "336.9° 100 68"] || model.fields[.hsl]?.contains("°") == true)
        model.type("00FF00", in: .hex)
        #expect(model.isEditing && model.color.hexDigits == "00FF00" && model.fields[.rgb] == "0 255 0")
        #expect(model.fields[.hex] == "00FF00")
        model.type("00FF0", in: .hex)
        #expect(model.issue == .hexLength && model.color.hexDigits == "00FF00" && model.fields[.hex] == "00FF0")
        #expect(!model.saveEditing() && model.isEditing)
        model.type("00FF01", in: .hex)
        #expect(model.issue == nil && model.saveEditing() && !model.isEditing)
        #expect(model.library.latest?.hexDigits == "00FF01")
    }

    @Test("the value shown in each field can be typed back as it is")
    func fieldsReadBack() {
        let model = studio()
        for value in stride(from: 0, to: 0xFFFFFF, by: 99_991) {
            model.show(CreativeColor(red: UInt8(value >> 16), green: UInt8((value >> 8) & 255), blue: UInt8(value & 255)))
            for format in CreativeColorFormat.allCases {
                #expect((try? CreativeColorParser.parse(model.fields[format] ?? "", as: format).get()) == model.color)
            }
        }
    }

    @Test("Cancel puts the colour back, Escape too, and nothing was written")
    func cancel() throws {
        let model = studio()
        let palette = try #require(model.library.addPalette(named: "P", colors: [pink]))
        model.editSwatch(pink, in: palette.id)
        model.slide(.lightness, to: 10)
        #expect(model.library.palette(palette.id)?.colors == [pink], "nothing before Save")
        model.handle(.cancel)
        #expect(model.color == pink && !model.isEditing && model.library.history.isEmpty)
        model.editSwatch(pink, in: palette.id)
        model.type("112233", in: .hex)
        #expect(model.handle(.confirm))
        #expect(model.library.palette(palette.id)?.colors.map(\.hexDigits) == ["112233"])
        #expect(model.library.history.isEmpty, "an edited swatch belongs to its palette")
    }

    @Test("the hue survives a passage through grey")
    func greyKeepsHue() {
        let model = studio()
        let hue = model.value(of: .hue)
        model.slide(.saturation, to: 0)
        #expect(model.color.hsl.saturation == 0 && model.value(of: .hue) == hue)
        model.slide(.saturation, to: 100)
        #expect(abs(model.color.hsl.hue - hue) < 1)
        model.slide(.hue, to: 9_999)
        #expect(model.value(of: .hue) == 360)
    }

    @Test("copies in each form, a swatch, and a whole palette")
    func copies() throws {
        let model = studio()
        model.copy()
        model.copy(.rgb)
        model.copy(CreativeColor(red: 0, green: 0, blue: 0), as: .hsl)
        let palette = try #require(model.library.addPalette(named: "P", colors: [pink, CreativeColor(red: 0, green: 0, blue: 0)]))
        model.copyPalette(palette.id)
        #expect(pasteboard.colors == ["#FF5C9A", "rgb(255, 92, 154)", "hsl(0, 0%, 0%)", "#FF5C9A\n#000000"])
        #expect(model.confirmation != nil)
    }

    @Test("the clipboard is asked on the click, and only then")
    func clipboard() async {
        var asked = 0
        var answer: String? = "#2F6FED"
        let model = studio { asked += 1; return answer }
        #expect(model.offersClipboard && asked == 0)
        #expect(await model.importFromClipboard())
        #expect(asked == 1 && model.color.hexDigits == "2F6FED" && model.library.latest == model.color)
        answer = nil
        #expect(await !model.importFromClipboard())
        #expect(model.notice != nil && model.color.hexDigits == "2F6FED")
        model.settings.offersClipboardColor = false
        #expect(!model.offersClipboard)
        #expect(!studio().offersClipboard)
    }

    @Test("adding to a palette: the first is made, a repeat is said")
    func adding() {
        let model = studio()
        model.addToPalette()
        #expect(model.library.palettes.first?.colors == [pink] && model.renaming == model.library.palettes.first?.id)
        model.renaming = nil
        model.addToPalette()
        #expect(model.notice == "This colour is already in the palette" && model.library.palettes.count == 1)
    }
}

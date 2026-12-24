// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Observation

/// A named, ordered set of colours. A colour appears once in a palette.
public struct CreativePalette: Identifiable, Equatable, Sendable {
    public static let maximumColors = 48
    public static let maximumNameLength = 40

    public let id: UUID
    public var name: String
    public var colors: [CreativeColor]

    public init(id: UUID = UUID(), name: String, colors: [CreativeColor] = []) {
        self.id = id
        self.name = name
        self.colors = colors
    }

    static func cleaned(_ name: String) -> String {
        let line = name.components(separatedBy: .newlines).joined(separator: " ")
        return String(line.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maximumNameLength))
    }
}

/// The colours the user picked, and their palettes. The only thing Creative
/// remembers: never a capture, never a recognised text.
///
/// Kept in MONO's preferences, not in a database: it is bounded (48 colours
/// and 24 palettes of 48 at most, some 12 kB), read once and always whole,
/// and there it is covered by "Reset preferences" without a second erasure
/// path to keep honest. Work profiles are stored the same way.
@MainActor
@Observable
public final class CreativeLibrary {
    public static let maximumPalettes = 24
    public static let maximumHistory = 48
    static let maximumUndo = 20

    private enum Keys {
        static let history = "creative.colorHistory"
        static let palettes = "creative.palettes"
    }

    /// Newest first, each colour once.
    public private(set) var history: [CreativeColor] = []
    public private(set) var palettes: [CreativePalette] = []
    /// What the next undo gives back; `nil` when there is nothing to undo.
    public var lastRemoval: Loss? { undoStack.last?.loss }

    public enum Loss: Equatable, Sendable { case palette(String), color(CreativeColor), history(Int) }

    /// What a deletion took and where it was. Each entry restores only its
    /// own loss: colours picked since then stay.
    private enum Removal {
        case palette(CreativePalette, index: Int)
        case color(CreativeColor, palette: UUID, index: Int)
        case history([CreativeColor])

        var loss: Loss {
            switch self {
            case .palette(let palette, _): .palette(palette.name)
            case .color(let color, _, _): .color(color)
            case .history(let colors): .history(colors.count)
            }
        }
    }

    private var undoStack: [Removal] = []
    @ObservationIgnored private let store: any PreferencesStoring

    public init(store: any PreferencesStoring) {
        self.store = store
        if let data = store.data(forKey: Keys.history) {
            history = Self.colors((try? JSONDecoder().decode([String].self, from: data)) ?? [], limit: Self.maximumHistory)
            store.keepAside(Keys.history, unlessSameAs: encodedHistory())
        }
        if let data = store.data(forKey: Keys.palettes) {
            let stored = (try? JSONDecoder().decode([ReadPalette].self, from: data))?.compactMap(\.palette) ?? []
            var seen: Set<UUID> = []
            palettes = stored.prefix(Self.maximumPalettes).compactMap { item in
                let name = CreativePalette.cleaned(item.name)
                guard seen.insert(item.id).inserted, !name.isEmpty else { return nil }
                return CreativePalette(
                    id: item.id, name: name, colors: Self.colors(item.colors, limit: CreativePalette.maximumColors)
                )
            }
            store.keepAside(Keys.palettes, unlessSameAs: encodedPalettes())
        }
    }

    public var latest: CreativeColor? { history.first }

    // MARK: History

    /// Puts a colour at the front. `limit` is the user's setting.
    public func record(_ color: CreativeColor, limit: Int) {
        let bound = min(max(limit, 0), Self.maximumHistory)
        history = Array(([color] + history.filter { $0 != color }).prefix(bound))
        saveHistory()
    }

    public func trimHistory(to limit: Int) {
        guard history.count > max(limit, 0) else { return }
        history = Array(history.prefix(max(limit, 0)))
        saveHistory()
    }

    public func clearHistory() {
        store.forgetAside(Keys.history)
        guard !history.isEmpty else { return }
        remember(.history(history))
        history = []
        saveHistory()
    }

    // MARK: Palettes

    public func palette(_ id: UUID) -> CreativePalette? { palettes.first { $0.id == id } }

    /// `nil` when the list is full.
    @discardableResult
    public func addPalette(named name: String, colors: [CreativeColor] = []) -> CreativePalette? {
        guard palettes.count < Self.maximumPalettes else { return nil }
        let cleaned = CreativePalette.cleaned(name)
        let palette = CreativePalette(
            name: cleaned.isEmpty ? defaultName() : cleaned,
            colors: Self.unique(colors, limit: CreativePalette.maximumColors)
        )
        palettes.append(palette)
        savePalettes()
        return palette
    }

    private func defaultName() -> String {
        let names = Set(palettes.map(\.name))
        let word = Bundle.main.localizedString(forKey: "Palette", value: nil, table: nil)
        return (1...).lazy.map { "\(word) \($0)" }.first { !names.contains($0) } ?? word
    }

    /// An empty name is refused and the old one stays.
    @discardableResult
    public func renamePalette(_ id: UUID, to name: String) -> Bool {
        let cleaned = CreativePalette.cleaned(name)
        guard !cleaned.isEmpty else { return false }
        return update(id) { $0.name = cleaned }
    }

    /// Moves a palette so that it ends at `index` of the resulting list.
    public func movePalette(_ id: UUID, to index: Int) {
        guard let from = palettes.firstIndex(where: { $0.id == id }) else { return }
        let palette = palettes.remove(at: from)
        palettes.insert(palette, at: min(max(index, 0), palettes.count))
        savePalettes()
    }

    public func deletePalette(_ id: UUID) {
        guard let index = palettes.firstIndex(where: { $0.id == id }) else { return }
        remember(.palette(palettes.remove(at: index), index: index))
        savePalettes()
    }

    // MARK: Colours of a palette

    public enum AddOutcome: Equatable, Sendable { case added, alreadyThere, full, noPalette }

    @discardableResult
    public func add(_ color: CreativeColor, to id: UUID) -> AddOutcome {
        guard let palette = palette(id) else { return .noPalette }
        if palette.colors.contains(color) { return .alreadyThere }
        guard palette.colors.count < CreativePalette.maximumColors else { return .full }
        update(id) { $0.colors.append(color) }
        return .added
    }

    /// Gives a colour of the palette another value, in place. If the palette
    /// already holds the new value, the two become one.
    @discardableResult
    public func replace(_ color: CreativeColor, with new: CreativeColor, in id: UUID) -> Bool {
        guard color != new, palette(id)?.colors.contains(color) == true else { return false }
        return update(id) { palette in
            palette.colors.removeAll { $0 == new }
            if let index = palette.colors.firstIndex(of: color) { palette.colors[index] = new }
        }
    }

    public func move(_ color: CreativeColor, to index: Int, in id: UUID) {
        update(id) { palette in
            guard let from = palette.colors.firstIndex(of: color) else { return }
            palette.colors.remove(at: from)
            palette.colors.insert(color, at: min(max(index, 0), palette.colors.count))
        }
    }

    public func remove(_ color: CreativeColor, from id: UUID) {
        guard let index = palette(id)?.colors.firstIndex(of: color) else { return }
        remember(.color(color, palette: id, index: index))
        update(id) { $0.colors.remove(at: index) }
    }

    // MARK: Undo

    /// Gives back the last thing deleted. `false` when nothing could be.
    @discardableResult
    public func undo() -> Bool {
        guard let removal = undoStack.popLast() else { return false }
        switch removal {
        case .palette(let palette, let index):
            guard palettes.count < Self.maximumPalettes else { return false }
            palettes.insert(palette, at: min(index, palettes.count))
            savePalettes()
        case .color(let color, let id, let index):
            guard let palette = palette(id), !palette.colors.contains(color),
                  palette.colors.count < CreativePalette.maximumColors
            else { return false }
            update(id) { $0.colors.insert(color, at: min(index, $0.colors.count)) }
        case .history(let old):
            history = Self.unique(history + old, limit: Self.maximumHistory)
            saveHistory()
        }
        return true
    }

    /// Deletions become final: the module stopped, or the panel closed.
    public func forgetUndo() { undoStack = [] }

    private func remember(_ removal: Removal) {
        undoStack = Array((undoStack + [removal]).suffix(Self.maximumUndo))
    }

    // MARK: Storage

    private struct StoredPalette: Codable {
        let id: UUID
        let name: String
        let colors: [String]
    }

    /// One palette read on its own: one that cannot be read leaves the others.
    private struct ReadPalette: Decodable {
        let palette: StoredPalette?
        init(from decoder: any Decoder) throws { palette = try? StoredPalette(from: decoder) }
    }

    @discardableResult
    private func update(_ id: UUID, _ change: (inout CreativePalette) -> Void) -> Bool {
        guard let index = palettes.firstIndex(where: { $0.id == id }) else { return false }
        change(&palettes[index])
        savePalettes()
        return true
    }

    private func encodedHistory() -> Data? { try? JSONEncoder().encode(history.map(\.hexDigits)) }

    private func encodedPalettes() -> Data? {
        try? JSONEncoder().encode(palettes.map { StoredPalette(id: $0.id, name: $0.name, colors: $0.colors.map(\.hexDigits)) })
    }

    private func saveHistory() {
        if let data = encodedHistory() { store.set(data, forKey: Keys.history) }
    }

    private func savePalettes() {
        if let data = encodedPalettes() { store.set(data, forKey: Keys.palettes) }
    }

    /// Written by hand or by another version: what is not a colour is dropped.
    private static func colors(_ hex: [String], limit: Int) -> [CreativeColor] {
        unique(hex.compactMap { try? CreativeColorParser.parse($0, as: .hex).get() }, limit: limit)
    }

    private static func unique(_ colors: [CreativeColor], limit: Int) -> [CreativeColor] {
        var seen: Set<CreativeColor> = []
        return Array(colors.filter { seen.insert($0).inserted }.prefix(limit))
    }
}

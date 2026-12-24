// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import MonoDesignSystem
import Observation

/// The colour studio: one colour, its three written forms, the colours picked
/// before, and the palettes.
///
/// Editing is a state with a way out: the fields and the sliders change the
/// colour on show at once, and nothing is written to the history or to a
/// palette before Save.
@MainActor
@Observable
public final class CreativeStudioModel {
    public private(set) var color: CreativeColor
    /// What the three fields show: the colour, or what is being typed.
    public private(set) var fields: [CreativeColorFormat: String] = [:]
    public private(set) var issues: [CreativeColorFormat: CreativeColorIssue] = [:]
    /// The colour lies outside sRGB on the screen it was picked from.
    public private(set) var wasClipped: Bool
    /// The three sliders. Kept apart from the colour: a grey has no hue, and
    /// the hue must not jump to red when saturation touches zero.
    public private(set) var hsl: CreativeColor.HSL
    /// Localisation key of a short notice (nothing to import, palette full).
    public private(set) var notice: String?
    public var confirmation: MonoConfirmation?
    /// Changes with each colour that arrives whole (a swatch, an import), not
    /// with those that pass under a slider: the surface floods only then.
    public private(set) var arrival = 0
    /// The colour shown before this one was picked; the studio opens over it.
    @ObservationIgnored public var arrivingOver: CreativeColor?

    /// What was just copied, so that it can answer where it is.
    public enum Copied: Equatable, Sendable { case format(CreativeColorFormat), swatch(CreativeColor), palette(UUID) }
    public var copied: Copied?
    /// Counts the refusals to save: each one shakes the field.
    public private(set) var refusals = 0
    /// The palette whose name is being typed.
    public var renaming: UUID?

    /// What an edit started from, and the swatch it will change, if any.
    private struct Edit {
        let original: CreativeColor
        let wasClipped: Bool
        let palette: UUID?
    }

    private var edit: Edit?
    /// Where ⌘D adds: the last palette touched.
    @ObservationIgnored private var lastPalette: UUID?

    @ObservationIgnored public let library: CreativeLibrary
    @ObservationIgnored public let settings: CreativeSettings
    @ObservationIgnored private let pasteboard: any CreativePasteboardWriting
    /// Asks the app shell for the last colour Clipboard detected, as hex.
    /// Called on the user's click, never before.
    @ObservationIgnored private let clipboardColor: (@MainActor () async -> String?)?
    @ObservationIgnored public var onPick: (@MainActor () -> Void)?
    @ObservationIgnored public var onBack: (@MainActor () -> Void)?
    @ObservationIgnored public var onSettings: (@MainActor () -> Void)?
    @ObservationIgnored public var onClose: (@MainActor () -> Void)?

    /// Shown when nothing was ever picked: Creative's own pink.
    public static let placeholder = CreativeColor(red: 0xFF, green: 0x5C, blue: 0x9A)

    public init(
        color: CreativeColor?, wasClipped: Bool = false, library: CreativeLibrary, settings: CreativeSettings,
        pasteboard: any CreativePasteboardWriting, clipboardColor: (@MainActor () async -> String?)? = nil
    ) {
        let start = color ?? library.latest ?? Self.placeholder
        self.color = start
        self.wasClipped = wasClipped
        self.library = library
        self.settings = settings
        self.pasteboard = pasteboard
        self.clipboardColor = clipboardColor
        hsl = start.hsl
        rewriteFields()
    }

    public var offersClipboard: Bool { clipboardColor != nil && settings.offersClipboardColor }
    public var isEditing: Bool { edit != nil }
    /// The first reason a field cannot be read, for the line under the fields.
    public var issue: CreativeColorIssue? { CreativeColorFormat.allCases.lazy.compactMap { self.issues[$0] }.first }

    // MARK: The colour

    /// Shows a colour of the history or of a palette. An edit under way ends
    /// without being saved.
    public func show(_ new: CreativeColor) {
        edit = nil
        if new != color { arrival += 1 }
        set(new)
    }

    private func set(_ new: CreativeColor, keeping format: CreativeColorFormat? = nil, sliders: CreativeColor.HSL? = nil) {
        color = new
        wasClipped = false
        notice = nil
        hsl = sliders ?? new.hsl
        rewriteFields(except: format)
    }

    private func rewriteFields(except kept: CreativeColorFormat? = nil) {
        for format in CreativeColorFormat.allCases where format != kept {
            fields[format] = fieldText(format)
            issues[format] = nil
        }
    }

    /// The bare values, as the design writes them: "FF5C9A", "255 92 154",
    /// "337° 100 68". What is copied is the full form.
    private func fieldText(_ format: CreativeColorFormat) -> String {
        let full = color.text(format, hash: false)
        guard format != .hex, let open = full.firstIndex(of: "(") else { return full }
        let values = full[full.index(after: open)...].dropLast()
            .replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "%", with: "")
        guard format == .hsl, let space = values.firstIndex(of: " ") else { return values }
        return values[..<space] + "°" + values[space...]
    }

    // MARK: Editing

    /// - Parameter palette: the palette whose swatch Save will change.
    public func beginEditing(in palette: UUID? = nil) {
        guard edit == nil else { return }
        edit = Edit(original: color, wasClipped: wasClipped, palette: palette)
    }

    public func editSwatch(_ swatch: CreativeColor, in palette: UUID) {
        show(swatch)
        beginEditing(in: palette)
    }

    public func cancelEditing() {
        guard let edit else { return }
        self.edit = nil
        set(edit.original)
        wasClipped = edit.wasClipped
    }

    /// Refused while a field cannot be read: a mistake is never saved over.
    @discardableResult
    public func saveEditing() -> Bool {
        guard let edit else { return false }
        guard issue == nil else {
            refusals += 1
            return false
        }
        self.edit = nil
        rewriteFields()
        if let palette = edit.palette {
            library.replace(edit.original, with: color, in: palette)
        } else {
            library.record(color, limit: settings.historyLimit)
        }
        return true
    }

    /// Called at each key. A valid value becomes the colour at once; an
    /// invalid one is kept as typed, with the reason, and changes nothing.
    public func type(_ text: String, in format: CreativeColorFormat) {
        guard text != fields[format] else { return }
        beginEditing()
        fields[format] = text
        switch CreativeColorParser.parse(text, as: format) {
        case .success(let parsed):
            issues[format] = nil
            if parsed != color { set(parsed, keeping: format) }
        case .failure(let issue):
            issues[format] = issue
        }
    }

    public enum Slider: String, CaseIterable, Sendable {
        case hue, saturation, lightness

        public var range: ClosedRange<Double> { self == .hue ? 0...360 : 0...100 }

        /// Localisation key.
        public var title: String {
            switch self {
            case .hue: "Hue"
            case .saturation: "Saturation"
            case .lightness: "Lightness"
            }
        }
    }

    public func value(of slider: Slider) -> Double {
        switch slider {
        case .hue: hsl.hue
        case .saturation: hsl.saturation
        case .lightness: hsl.lightness
        }
    }

    public func slide(_ slider: Slider, to value: Double) {
        beginEditing()
        let bounded = min(max(value, slider.range.lowerBound), slider.range.upperBound)
        var next = hsl
        switch slider {
        case .hue: next.hue = bounded
        case .saturation: next.saturation = bounded
        case .lightness: next.lightness = bounded
        }
        set(CreativeColor(next, alpha: color.alpha), sliders: next)
    }

    // MARK: Copy

    public func copy(_ format: CreativeColorFormat? = nil) {
        copy(color, as: format)
        copied = .format(format ?? settings.colorFormat)
    }

    public func copy(_ swatch: CreativeColor, as format: CreativeColorFormat? = nil) {
        pasteboard.copyColor(settings.text(of: swatch, as: format))
        confirmation = MonoConfirmation(Self.localized("Copied"))
        copied = .swatch(swatch)
    }

    /// The whole palette, one value per line.
    public func copyPalette(_ id: UUID) {
        guard let palette = library.palette(id), !palette.colors.isEmpty else { return }
        pasteboard.copyColor(palette.colors.map { settings.text(of: $0) }.joined(separator: "\n"))
        confirmation = MonoConfirmation(Self.localized("Copied"))
        copied = .palette(id)
    }

    private static func localized(_ key: String) -> String {
        Bundle.main.localizedString(forKey: key, value: nil, table: nil)
    }

    // MARK: Clipboard

    @discardableResult
    public func importFromClipboard() async -> Bool {
        guard let clipboardColor, let hex = await clipboardColor(), let found = CreativeColorParser.parse(hex) else {
            notice = "No colour in the clipboard history"
            return false
        }
        show(found)
        library.record(found, limit: settings.historyLimit)
        return true
    }

    // MARK: Palettes

    /// Adds the colour on show; without a palette, makes the first one.
    public func addToPalette(_ id: UUID? = nil) {
        guard let id = id ?? lastPalette.flatMap({ library.palette($0)?.id }) ?? library.palettes.first?.id else {
            newPalette(with: [color])
            return
        }
        lastPalette = id
        switch library.add(color, to: id) {
        case .added: notice = nil
        case .alreadyThere: notice = "This colour is already in the palette"
        case .full, .noPalette: notice = "This palette is full"
        }
    }

    /// The new palette starts with the colour on show, and with its name
    /// ready to be typed.
    public func newPalette(with colors: [CreativeColor]? = nil) {
        guard let palette = library.addPalette(named: "", colors: colors ?? [color]) else {
            notice = "No room for another palette"
            return
        }
        notice = nil
        lastPalette = palette.id
        renaming = palette.id
    }

    public func rename(_ id: UUID, to name: String) {
        library.renamePalette(id, to: name)
        if renaming == id { renaming = nil }
    }

    public func undo() { library.undo() }

    // MARK: Keys

    @discardableResult
    public func handle(_ key: CreativePanelKey) -> Bool {
        switch key {
        case .cancel:
            if renaming != nil { renaming = nil } else if isEditing { cancelEditing() } else { onClose?() }
        case .confirm:
            guard isEditing else { return false }
            saveEditing()
        case .save: saveEditing()
        case .copy: copy()
        case .pick: onPick?()
        case .undo: undo()
        case .addToPalette: addToPalette()
        case .back: if isEditing { cancelEditing() } else { onBack?() }
        default: return false
        }
        return true
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Observation

extension CreativeColorFormat: PreferenceValue {}

/// Creative's user preferences. Each property persists as soon as it changes
/// and is read by the running module when it is needed. No colour, no text
/// and no path is stored here (the colours are in `CreativeLibrary`).
@MainActor
@Observable
public final class CreativeSettings {
    private enum Keys {
        static let format = PreferenceKey("creative.colorFormat", default: CreativeColorFormat.hex)
        static let hash = PreferenceKey("creative.hexIncludesHash", default: true)
        static let copies = PreferenceKey("creative.copiesPickedColor", default: true)
        static let historyLimit = PreferenceKey("creative.historyLimit", default: 24)
        static let clipboard = PreferenceKey("creative.offersClipboardColor", default: true)
        static let pointer = PreferenceKey("creative.capturesPointer", default: false)
        static let feedback = PreferenceKey("creative.showsIslandFeedback", default: true)
        static let language = PreferenceKey("creative.textLanguage", default: "")
        static let correction = PreferenceKey("creative.correctsText", default: true)
    }

    public static let historyChoices = [0, 12, 24, 48]

    @ObservationIgnored private let store: any PreferencesStoring

    /// The form ⌘C and the picker copy.
    public var colorFormat: CreativeColorFormat { didSet { store[Keys.format] = colorFormat } }
    public var hexIncludesHash: Bool { didSet { store[Keys.hash] = hexIncludesHash } }
    /// Copy a colour as soon as it is picked: picking is the user's act.
    public var copiesPickedColor: Bool { didSet { store[Keys.copies] = copiesPickedColor } }
    /// How many picked colours are kept. 0 keeps none.
    public var historyLimit: Int { didSet { store[Keys.historyLimit] = historyLimit } }
    /// Offer to import a colour Clipboard detected. Nothing is asked of
    /// Clipboard before the user presses Import.
    public var offersClipboardColor: Bool { didSet { store[Keys.clipboard] = offersClipboardColor } }
    public var capturesPointer: Bool { didSet { store[Keys.pointer] = capturesPointer } }
    /// Read by the app shell's adapter; Creative publishes its event either way.
    public var showsIslandFeedback: Bool { didSet { store[Keys.feedback] = showsIslandFeedback } }
    /// BCP 47 identifier, or empty: Vision detects the language.
    public var textLanguage: String { didSet { store[Keys.language] = textLanguage } }
    public var correctsText: Bool { didSet { store[Keys.correction] = correctsText } }

    public init(store: any PreferencesStoring) {
        self.store = store
        colorFormat = store[Keys.format]
        hexIncludesHash = store[Keys.hash]
        copiesPickedColor = store[Keys.copies]
        historyLimit = min(max(store[Keys.historyLimit], 0), CreativeLibrary.maximumHistory)
        offersClipboardColor = store[Keys.clipboard]
        capturesPointer = store[Keys.pointer]
        showsIslandFeedback = store[Keys.feedback]
        textLanguage = store[Keys.language]
        correctsText = store[Keys.correction]
    }

    public func text(of color: CreativeColor, as format: CreativeColorFormat? = nil) -> String {
        color.text(format ?? colorFormat, hash: hexIncludesHash)
    }
}

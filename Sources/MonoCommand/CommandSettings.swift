// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Observation

/// Command's user preferences. Each property persists as soon as it changes
/// and is read by the palette at every search, so a setting takes effect at
/// the next key press.
@MainActor
@Observable
public final class CommandSettings {
    private enum Keys {
        static let applications = PreferenceKey("command.searchesApplications", default: true)
        static let commands = PreferenceKey("command.searchesCommands", default: true)
        static let files = PreferenceKey("command.searchesFiles", default: true)
        static let calculator = PreferenceKey("command.calculates", default: true)
        static let fileScope = PreferenceKey("command.fileScope", default: CommandFileScope.home)
        static let maxFileResults = PreferenceKey("command.maxFileResults", default: 8)
        static let keepsRecents = PreferenceKey("command.keepsRecents", default: true)
    }

    @ObservationIgnored private let store: any PreferencesStoring

    public var searchesApplications: Bool { didSet { store[Keys.applications] = searchesApplications } }
    public var searchesCommands: Bool { didSet { store[Keys.commands] = searchesCommands } }
    /// File names, through the system index. Nothing about them is stored.
    public var searchesFiles: Bool { didSet { store[Keys.files] = searchesFiles } }
    public var calculates: Bool { didSet { store[Keys.calculator] = calculates } }
    public var fileScope: CommandFileScope { didSet { store[Keys.fileScope] = fileScope } }
    /// How many files the palette lists for one search.
    public var maxFileResults: Int { didSet { store[Keys.maxFileResults] = maxFileResults } }
    /// Remember which applications and commands were used, to rank them
    /// higher and list them when the palette opens. Off: nothing is recorded,
    /// shown or used for ranking.
    public var keepsRecents: Bool { didSet { store[Keys.keepsRecents] = keepsRecents } }

    public init(store: any PreferencesStoring) {
        self.store = store
        searchesApplications = store[Keys.applications]
        searchesCommands = store[Keys.commands]
        searchesFiles = store[Keys.files]
        calculates = store[Keys.calculator]
        fileScope = store[Keys.fileScope]
        maxFileResults = store[Keys.maxFileResults]
        keepsRecents = store[Keys.keepsRecents]
    }

    // MARK: Derived values

    /// The widest values accepted, whatever a damaged preferences file says.
    static let fileResultsRange = 1...50

    public var effectiveMaxFileResults: Int {
        min(max(maxFileResults, Self.fileResultsRange.lowerBound), Self.fileResultsRange.upperBound)
    }
}

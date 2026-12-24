// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Observation

/// What the Shelf does with an item once another application took it.
public enum ShelfAfterDragOut: String, Sendable, CaseIterable, PreferenceValue {
    case keep, remove
}

/// The Shelf's preferences. Each one is written as it changes and read by
/// the running module at the next operation.
@MainActor
@Observable
public final class ShelfSettings {
    private enum Keys {
        static let keepsItems = PreferenceKey("shelf.keepsItems", default: true)
        static let maxItems = PreferenceKey("shelf.maxItems", default: 50)
        static let maxContentMegabytes = PreferenceKey("shelf.maxContentMegabytes", default: 200)
        static let maxTotalMegabytes = PreferenceKey("shelf.maxTotalMegabytes", default: 1000)
        static let islandFeedback = PreferenceKey("shelf.showsIslandFeedback", default: true)
        static let afterDragOut = PreferenceKey("shelf.afterDragOut", default: ShelfAfterDragOut.keep)
        static let islandDrops = PreferenceKey("shelf.acceptsIslandDrops", default: true)
        static let namesOnIsland = PreferenceKey("shelf.showsNamesOnIsland", default: false)
    }

    @ObservationIgnored private let store: any PreferencesStoring
    /// The running module, told when the list must be written or forgotten.
    @ObservationIgnored var onPersistenceChange: (@MainActor () -> Void)?

    /// True: the Shelf is the same after MONO is opened again. False: it is
    /// emptied when MONO quits or the module is turned off.
    public var keepsItems: Bool {
        didSet {
            store[Keys.keepsItems] = keepsItems
            if keepsItems != oldValue { onPersistenceChange?() }
        }
    }

    public var maxItems: Int { didSet { store[Keys.maxItems] = maxItems } }
    /// Largest content MONO writes itself (an image without a file, a promise).
    public var maxContentMegabytes: Int { didSet { store[Keys.maxContentMegabytes] = maxContentMegabytes } }
    /// All of what MONO wrote for the Shelf.
    public var maxTotalMegabytes: Int { didSet { store[Keys.maxTotalMegabytes] = maxTotalMegabytes } }
    /// "Added to Shelf" on the Island.
    public var showsIslandFeedback: Bool { didSet { store[Keys.islandFeedback] = showsIslandFeedback } }
    public var afterDragOut: ShelfAfterDragOut { didSet { store[Keys.afterDragOut] = afterDragOut } }
    /// A file dropped on the Island goes to the Shelf.
    public var acceptsIslandDrops: Bool { didSet { store[Keys.islandDrops] = acceptsIslandDrops } }
    /// File names on the Island. Off by default: the Island is
    /// visible to anyone looking at the screen.
    public var showsNamesOnIsland: Bool { didSet { store[Keys.namesOnIsland] = showsNamesOnIsland } }

    public init(store: any PreferencesStoring) {
        self.store = store
        keepsItems = store[Keys.keepsItems]
        maxItems = store[Keys.maxItems]
        maxContentMegabytes = store[Keys.maxContentMegabytes]
        maxTotalMegabytes = store[Keys.maxTotalMegabytes]
        showsIslandFeedback = store[Keys.islandFeedback]
        afterDragOut = store[Keys.afterDragOut]
        acceptsIslandDrops = store[Keys.islandDrops]
        showsNamesOnIsland = store[Keys.namesOnIsland]
    }

    /// Bounded, whatever the preferences file says: a value written by hand
    /// can neither overflow nor switch a limit off.
    var limits: ShelfLimits {
        func clamp(_ value: Int, _ range: ClosedRange<Int>) -> Int { min(max(value, range.lowerBound), range.upperBound) }
        return ShelfLimits(
            maxItems: clamp(maxItems, 1...500),
            maxContentBytes: Int64(clamp(maxContentMegabytes, 1...10_000)) * 1_000_000,
            maxTotalBytes: Int64(clamp(maxTotalMegabytes, 1...100_000)) * 1_000_000
        )
    }
}

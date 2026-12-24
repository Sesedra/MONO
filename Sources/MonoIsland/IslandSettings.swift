// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Observation

/// The Island's user preferences. Each property persists as soon as it changes
/// and is observed by the running Island, so a setting takes effect immediately.
@MainActor
@Observable
public final class IslandSettings {
    private enum Keys {
        static let displayMode = "island.displayMode"
        static let screenPreference = PreferenceKey("island.screenPreference", default: IslandScreenPreference.automatic)
        static func behavior(_ kind: IslandDisplayKind) -> PreferenceKey<IslandDisplayBehavior> {
            PreferenceKey("island.display.\(kind.rawValue)", default: .automatic)
        }
        static let openTrigger = PreferenceKey("island.openTrigger", default: IslandOpenTrigger.hover)
        static let hoverDelay = PreferenceKey("island.hoverDelayMilliseconds", default: IslandConfiguration.defaultHoverDelay)
        static let restingStyle = PreferenceKey("island.restingStyle", default: IslandRestingStyle.compact)
        static let density = PreferenceKey("island.density", default: IslandDensity.regular)
        static let splitsIntoPages = PreferenceKey("island.splitsIntoPages", default: true)
        static let widgetOrder = "island.widgetOrder"
        static let disabledWidgets = "island.disabledWidgets"
        /// Iteration 04. Read for the widgets that are off by default only.
        static let optedInWidgets = "island.optedInWidgets"
        static let activityDuration = PreferenceKey("island.activityDuration", default: IslandConfiguration.defaultActivityDuration)
        static let silent = PreferenceKey("island.isSilent", default: false)
        static let powerActivity = PreferenceKey("island.showsPowerActivity", default: true)
        /// Iteration 01. Read once to choose the default mode; never written.
        static let legacyFloating = "island.floatingOnNotchlessDisplays"
    }

    @ObservationIgnored private let store: any PreferencesStoring

    /// Where and how the Island exists (see `IslandDisplayMode`).
    public var displayMode: IslandDisplayMode {
        didSet { store.set(displayMode.rawValue, forKey: Keys.displayMode) }
    }

    /// Which display hosts it. A display that is not connected falls back to automatic.
    public var screenPreference: IslandScreenPreference {
        didSet { store[Keys.screenPreference] = screenPreference }
    }

    /// What the Island does on each kind of display, in `auto` mode. Kinds
    /// that are absent are automatic.
    public private(set) var displayBehaviors: [IslandDisplayKind: IslandDisplayBehavior]

    public func behavior(on kind: IslandDisplayKind) -> IslandDisplayBehavior {
        displayBehaviors[kind] ?? .automatic
    }

    public func setBehavior(_ behavior: IslandDisplayBehavior, on kind: IslandDisplayKind) {
        displayBehaviors[kind] = behavior
        store[Keys.behavior(kind)] = behavior
    }

    public var openTrigger: IslandOpenTrigger {
        didSet { store[Keys.openTrigger] = openTrigger }
    }

    /// How long the pointer must rest on the Island before a hover opens it.
    /// Values outside `IslandConfiguration.hoverDelayRange` are clamped when used.
    public var hoverDelayMilliseconds: Int {
        didSet { store[Keys.hoverDelay] = Self.clampedHoverDelay(hoverDelayMilliseconds) }
    }

    public var restingStyle: IslandRestingStyle {
        didSet { store[Keys.restingStyle] = restingStyle }
    }

    /// How much room the widgets take in the open Island.
    public var density: IslandDensity {
        didSet { store[Keys.density] = density }
    }

    /// With many widgets, the open Island is split into pages that slide
    /// sideways. Off: one column, however long.
    public var splitsIntoPages: Bool {
        didSet { store[Keys.splitsIntoPages] = splitsIntoPages }
    }

    /// The user's order. Widgets it does not mention follow, by priority.
    public var widgetOrder: [IslandWidgetID] {
        didSet { Self.write(widgetOrder, to: store, key: Keys.widgetOrder) }
    }

    public var disabledWidgets: Set<IslandWidgetID> {
        didSet { Self.write(disabledWidgets.sorted { $0.rawValue < $1.rawValue }, to: store, key: Keys.disabledWidgets) }
    }

    /// Widgets the user switched on by hand. It matters for those that are off
    /// by default (`IslandWidget.isOffByDefault`), and for no other.
    public private(set) var optedInWidgets: Set<IslandWidgetID> {
        didSet { Self.write(optedInWidgets.sorted { $0.rawValue < $1.rawValue }, to: store, key: Keys.optedInWidgets) }
    }

    /// Seconds an activity stays on screen when it does not ask for its own
    /// duration. Clamped to `IslandConfiguration.activityDurationRange` when used.
    public var activityDuration: Double {
        didSet { store[Keys.activityDuration] = Self.clampedActivityDuration(activityDuration) }
    }

    /// Silent mode: only critical activities are shown.
    public var isSilent: Bool {
        didSet { store[Keys.silent] = isSilent }
    }

    /// Animate when the charger is connected or disconnected.
    public var showsPowerActivity: Bool {
        didSet { store[Keys.powerActivity] = showsPowerActivity }
    }

    public init(store: any PreferencesStoring) {
        self.store = store
        if let stored = store.string(forKey: Keys.displayMode).flatMap(IslandDisplayMode.init(rawValue:)) {
            displayMode = stored
        } else {
            // Iteration 01 had one switch, "Floating Island". Off meant what
            // `notch` means now.
            displayMode = store.bool(forKey: Keys.legacyFloating) == false ? .notch : .auto
        }
        screenPreference = store[Keys.screenPreference]
        displayBehaviors = Dictionary(uniqueKeysWithValues: IslandDisplayKind.allCases.map {
            ($0, store[Keys.behavior($0)])
        })
        openTrigger = store[Keys.openTrigger]
        hoverDelayMilliseconds = Self.clampedHoverDelay(store[Keys.hoverDelay])
        restingStyle = store[Keys.restingStyle]
        density = store[Keys.density]
        splitsIntoPages = store[Keys.splitsIntoPages]
        widgetOrder = Self.readIdentifiers(from: store, key: Keys.widgetOrder)
        disabledWidgets = Set(Self.readIdentifiers(from: store, key: Keys.disabledWidgets))
        optedInWidgets = Set(Self.readIdentifiers(from: store, key: Keys.optedInWidgets))
        activityDuration = Self.clampedActivityDuration(store[Keys.activityDuration])
        isSilent = store[Keys.silent]
        showsPowerActivity = store[Keys.powerActivity]
    }

    // MARK: Widgets

    /// Whether the user left `id` on. For a widget that may be off by
    /// default, ask about the widget itself.
    public func isWidgetEnabled(_ id: IslandWidgetID) -> Bool { !disabledWidgets.contains(id) }

    public func isWidgetEnabled(_ widget: any IslandWidget) -> Bool {
        IslandWidgetRegistry.isShown(widget, disabled: disabledWidgets, optedIn: optedInWidgets)
    }

    public func setWidget(_ id: IslandWidgetID, enabled: Bool) {
        if enabled {
            disabledWidgets.remove(id)
            optedInWidgets.insert(id)
        } else {
            disabledWidgets.insert(id)
            optedInWidgets.remove(id)
        }
    }

    /// Moves a widget up (`-1`) or down (`+1`) in `current`, the complete
    /// order as displayed (enabled and disabled widgets alike), and stores
    /// the result as the user's order.
    public func moveWidget(_ id: IslandWidgetID, by offset: Int, in current: [IslandWidgetID]) {
        // A widget this version does not have (another version's) keeps its
        // mention, at the end.
        let unknown = widgetOrder.filter { !current.contains($0) }
        widgetOrder = Self.reordered(current, moving: id, by: offset) + unknown
    }

    /// Pure reordering: `id` moves by `offset` positions, clamped to the ends.
    public nonisolated static func reordered(
        _ order: [IslandWidgetID], moving id: IslandWidgetID, by offset: Int
    ) -> [IslandWidgetID] {
        guard let index = order.firstIndex(of: id) else { return order }
        let target = min(max(index + offset, 0), order.count - 1)
        guard target != index else { return order }
        var result = order
        result.remove(at: index)
        result.insert(id, at: target)
        return result
    }

    // MARK: Derived

    public nonisolated static func clampedHoverDelay(_ milliseconds: Int) -> Int {
        min(max(milliseconds, IslandConfiguration.hoverDelayRange.lowerBound), IslandConfiguration.hoverDelayRange.upperBound)
    }

    public nonisolated static func clampedActivityDuration(_ seconds: Double) -> Double {
        guard seconds.isFinite else { return IslandConfiguration.defaultActivityDuration }
        return min(max(seconds, IslandConfiguration.activityDurationRange.lowerBound), IslandConfiguration.activityDurationRange.upperBound)
    }

    var configuration: IslandConfiguration {
        var configuration = IslandConfiguration()
        configuration.openTrigger = openTrigger
        configuration.restingStyle = restingStyle
        configuration.hoverIntentDelay = .milliseconds(Self.clampedHoverDelay(hoverDelayMilliseconds))
        configuration.activityDuration = .milliseconds(Int((Self.clampedActivityDuration(activityDuration) * 1000).rounded()))
        return configuration
    }

    // MARK: Storage of identifier lists

    private static func readIdentifiers(from store: any PreferencesStoring, key: String) -> [IslandWidgetID] {
        guard let data = store.data(forKey: key),
              let raw = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return raw.map(IslandWidgetID.init(rawValue:))
    }

    private static func write(_ identifiers: [IslandWidgetID], to store: any PreferencesStoring, key: String) {
        guard let data = try? JSONEncoder().encode(identifiers.map(\.rawValue)) else { return }
        store.set(data, forKey: key)
    }
}

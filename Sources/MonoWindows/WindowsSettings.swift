// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import MonoCore
import Observation

/// Windows' user preferences. Each property persists as soon as it changes
/// and is read by the running module at every placement.
///
/// What is stored: a gap in points, one switch, and the profiles (their
/// names and, per assignment, a bundle identifier, a layout and a display).
/// Never a window title, never a window's content, never which application
/// was in front.
@MainActor
@Observable
public final class WindowsSettings {
    private enum Keys {
        static let gap = PreferenceKey("windows.gap", default: 0)
        static let islandFeedback = PreferenceKey("windows.showsIslandFeedback", default: true)
        static let profiles = "windows.profiles"
    }

    @ObservationIgnored private let store: any PreferencesStoring

    /// Points left between windows and around them. 0…32.
    /// A value outside the range is stored and applied as the nearest bound.
    public var gap: Int {
        didSet { store[Keys.gap] = Self.clampedGap(gap) }
    }

    /// Show a confirmation on the Island after a placement. Read by the app
    /// shell's adapter; Windows publishes `WindowDidPlaceEvent` either way.
    public var showsIslandFeedback: Bool {
        didSet { store[Keys.islandFeedback] = showsIslandFeedback }
    }

    /// The user's profiles, in their order.
    public private(set) var profiles: [WorkProfile] {
        didSet {
            persistProfiles()
            onProfilesChange?()
        }
    }

    /// Called after every change to the profiles. The running module uses it
    /// to keep one action per profile registered.
    @ObservationIgnored public var onProfilesChange: (@MainActor () -> Void)?

    public init(store: any PreferencesStoring) {
        self.store = store
        gap = Self.clampedGap(store[Keys.gap])
        showsIslandFeedback = store[Keys.islandFeedback]
        profiles = Self.decodeProfiles(store.data(forKey: Keys.profiles))
        store.keepAside(Keys.profiles, unlessSameAs: try? JSONEncoder().encode(profiles))
    }

    public var gapPoints: CGFloat { CGFloat(Self.clampedGap(gap)) }

    static func clampedGap(_ value: Int) -> Int {
        min(max(value, 0), Int(WindowLayoutGeometry.maximumGap))
    }

    // MARK: Profiles

    public func profile(_ id: UUID) -> WorkProfile? {
        profiles.first { $0.id == id }
    }

    /// Creates an empty profile. Returns `nil` when the list is full.
    @discardableResult
    public func addProfile(named name: String) -> WorkProfile? {
        guard profiles.count < WorkProfile.maximumCount else { return nil }
        let cleaned = WorkProfile.sanitisedName(name)
        let profile = WorkProfile(name: cleaned.isEmpty ? uniqueDefaultName() : cleaned)
        profiles.append(profile)
        return profile
    }

    public func renameProfile(_ id: UUID, to name: String) {
        let cleaned = WorkProfile.sanitisedName(name)
        guard !cleaned.isEmpty else { return }
        update(id) { $0.name = cleaned }
    }

    public func deleteProfile(_ id: UUID) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        profiles.removeAll { $0.id == id }
    }

    /// Adds an assignment. Returns `nil` when the profile does not exist, is
    /// full, or the identifier is empty.
    @discardableResult
    public func addAssignment(
        to profileID: UUID,
        bundleID: String,
        placement: WindowPlacement = .layout(.maximise),
        display: DisplayReference = .current,
        fallback: DisplayFallback = .current
    ) -> ProfileAssignment? {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let profile = profile(profileID),
              profile.assignments.count < WorkProfile.maximumAssignments
        else { return nil }
        let assignment = ProfileAssignment(bundleID: trimmed, placement: placement, display: display, fallback: fallback)
        update(profileID) { $0.assignments.append(assignment) }
        return assignment
    }

    public func updateAssignment(_ assignmentID: UUID, in profileID: UUID, _ change: (inout ProfileAssignment) -> Void) {
        update(profileID) { profile in
            guard let index = profile.assignments.firstIndex(where: { $0.id == assignmentID }) else { return }
            change(&profile.assignments[index])
        }
    }

    public func removeAssignment(_ assignmentID: UUID, from profileID: UUID) {
        update(profileID) { $0.assignments.removeAll { $0.id == assignmentID } }
    }

    private func update(_ id: UUID, _ change: (inout WorkProfile) -> Void) {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        var profile = profiles[index]
        change(&profile)
        guard profile != profiles[index] else { return }
        profiles[index] = profile
    }

    /// "Profile", "Profile 2"… A neutral default: profile names are the
    /// user's, MONO ships no preset.
    private func uniqueDefaultName() -> String {
        let base = "Profile"
        let taken = Set(profiles.map(\.name))
        if !taken.contains(base) { return base }
        var number = 2
        while taken.contains("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }

    // MARK: Persistence

    private func persistProfiles() {
        if profiles.isEmpty {
            store.removeValue(forKey: Keys.profiles)
        } else if let data = try? JSONEncoder().encode(profiles) {
            store.set(data, forKey: Keys.profiles)
        }
    }

    /// Reads what a previous run stored. Data that is not a list reads as
    /// no profile rather than stopping the module; inside a list, a profile
    /// or a line that cannot be read is left out and the others are kept
    /// (QA3-58). Bounds are applied again, and identifiers are made unique:
    /// actions, lists and the editor are keyed by them, and two profiles
    /// sharing one stopped the module at start (QA3-53). The first keeps the
    /// identifier it was stored with.
    static func decodeProfiles(_ data: Data?) -> [WorkProfile] {
        guard let data, let decoded = try? JSONDecoder().decode([LossyElement<WorkProfile>].self, from: data) else { return [] }
        var profileIDs: Set<UUID> = []
        return decoded.compactMap(\.value).prefix(WorkProfile.maximumCount).map { profile in
            var profile = profile
            if !profileIDs.insert(profile.id).inserted {
                profile.id = UUID()
                profileIDs.insert(profile.id)
            }
            let name = WorkProfile.sanitisedName(profile.name)
            profile.name = name.isEmpty ? "Profile" : name
            var lineIDs: Set<UUID> = []
            profile.assignments = profile.assignments.prefix(WorkProfile.maximumAssignments).map { line in
                var line = line
                if !lineIDs.insert(line.id).inserted {
                    line.id = UUID()
                    lineIDs.insert(line.id)
                }
                return line
            }
            return profile
        }
    }
}

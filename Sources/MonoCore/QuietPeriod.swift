// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

/// Why nobody can be looking at MONO. Reasons overlap (the Mac sleeps while
/// another user is in front), and work resumes when the last one ends.
public struct QuietPeriod: Sendable {
    public enum Reason: Sendable, Hashable, CaseIterable {
        /// The Mac is about to sleep.
        case systemSleep
        /// Fast user switching: another user's session is on the displays.
        case anotherSession
    }

    private var reasons: Set<Reason> = []

    public init() {}

    public var isQuiet: Bool { !reasons.isEmpty }

    /// True when this reason starts the period: time to suspend.
    public mutating func begin(_ reason: Reason) -> Bool {
        let wasQuiet = isQuiet
        reasons.insert(reason)
        return !wasQuiet
    }

    /// True when this reason was the last one: time to resume. A reason that
    /// never began ends nothing.
    public mutating func end(_ reason: Reason) -> Bool {
        reasons.remove(reason) != nil && !isQuiet
    }
}

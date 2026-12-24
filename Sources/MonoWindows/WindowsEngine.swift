// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import MonoCore

/// A window chosen for placement. Captured before any MONO surface takes the
/// keyboard, and verified again right before anything is applied to it.
public struct WindowTarget: Equatable {
    public let window: WindowReference
    public let application: WindowApplication
    /// The window's frame when it was captured, in AppKit coordinates.
    public let frame: CGRect

    public init(window: WindowReference, application: WindowApplication, frame: CGRect) {
        self.window = window
        self.application = application
        self.frame = frame
    }
}

/// The truthful account of one request.
public struct PlacementReport: Equatable, Sendable {
    /// Localisation key of what was asked ("Left Half", "Undo Last Placement"…).
    public let title: String
    public let outcome: PlacementOutcome
    /// A window was identified and the request reached it. `false` when MONO
    /// stopped before (no permission, nothing in front).
    public let reachedWindow: Bool

    public init(title: String, outcome: PlacementOutcome, reachedWindow: Bool) {
        self.title = title
        self.outcome = outcome
        self.reachedWindow = reachedWindow
    }

    public var actionResult: ActionResult { outcome.actionResult }
}

/// Timings of the engine, for measurements. Durations are in seconds and
/// cover one whole request: verification, the calls to the application and
/// the read-back.
public struct WindowsDiagnostics: Equatable, Sendable {
    /// Requests that reached a window.
    public var placements = 0
    public var lastDuration: TimeInterval?
    public var longestDuration: TimeInterval = 0
    public var totalDuration: TimeInterval = 0
    /// Requests refused before reaching a window (no permission, no target).
    public var refusals = 0
    public var lastRefusalDuration: TimeInterval?

    public init() {}

    public var meanDuration: TimeInterval? {
        placements > 0 ? totalDuration / Double(placements) : nil
    }
}

/// One line of a profile, resolved against what is on screen now.
public struct ProfilePlanStep: Identifiable, Equatable {
    public let assignment: ProfileAssignment
    /// Where the window would go, in AppKit coordinates. `nil` when it
    /// cannot be known (no window to measure, no display).
    public let frame: CGRect?
    /// The window that would move. `nil` when the step is blocked.
    public let window: WindowReference?
    /// Why this line would do nothing. `nil` when it is ready.
    public let issue: WindowsIssue?
    /// The window is already at its destination.
    public let isAlreadyInPlace: Bool

    public var id: UUID { assignment.id }
    public var isReady: Bool { issue == nil }
}

public struct ProfilePlan: Equatable {
    public let profileID: UUID
    public let steps: [ProfilePlanStep]

    public var readyCount: Int { steps.filter(\.isReady).count }
    /// The rectangles to draw as a preview.
    public var frames: [CGRect] { steps.filter(\.isReady).compactMap(\.frame) }
}

public struct ProfileStepResult: Identifiable, Equatable, Sendable {
    public let assignment: ProfileAssignment
    public let outcome: PlacementOutcome

    public var id: UUID { assignment.id }
}

/// What applying a profile did, line by line. Nothing is summarised away.
public struct ProfileReport: Equatable, Sendable {
    public let profileID: UUID
    public let results: [ProfileStepResult]

    public var placedCount: Int { results.filter { $0.outcome == .placed }.count }
    public var constrainedCount: Int {
        results.filter { if case .constrained = $0.outcome { true } else { false } }.count
    }
    public var failedCount: Int { results.count - placedCount - constrainedCount }
    public var isPartial: Bool { failedCount > 0 && failedCount < results.count }

    /// One outcome for `WindowDidPlaceEvent`: the worst of the lines.
    public var eventOutcome: WindowDidPlaceEvent.Outcome {
        if failedCount > 0 { return .failed }
        return constrainedCount > 0 ? .constrained : .placed
    }

    public var actionResult: ActionResult {
        guard !results.isEmpty else { return .unavailable(reason: "This profile has no application yet") }
        if failedCount == 0 {
            return .success(message: constrainedCount > 0 ? "Some windows were limited by their application" : nil)
        }
        let issues = results.compactMap { result -> WindowsIssue? in
            if case .failed(let issue) = result.outcome { issue } else { nil }
        }
        if failedCount == results.count {
            if issues.allSatisfy({ $0 == .permissionMissing }) { return .permissionRequired(.accessibility) }
            if issues.allSatisfy({ $0 == .applicationNotRunning }) {
                return .unavailable(reason: "None of this profile's applications is running")
            }
            return .failed(message: "No window could be placed")
        }
        if issues.contains(.permissionMissing) {
            return .failed(message: "The Accessibility permission was withdrawn before every window was placed")
        }
        return .failed(message: "Some windows could not be placed")
    }
}

/// Remembers, per window, where it was before MONO moved it, and the list
/// of changes that can be undone. Kept in memory only, bounded, and dropped
/// as windows close.
struct WindowHistory {
    struct Entry {
        /// The frame before the first placement, in Accessibility coordinates.
        var original: CGRect
        /// The frame MONO last left the window in. If the window is found
        /// elsewhere, the user moved it and that becomes the new original.
        var lastSet: CGRect
        var stamp: UInt64
    }

    struct UndoStep: Equatable {
        let window: WindowReference
        let bundleID: String?
        /// The frame to go back to, in Accessibility coordinates.
        let frame: CGRect
    }

    static let maximumWindows = 64
    static let maximumUndoGroups = 32

    private(set) var entries: [WindowReference: Entry] = [:]
    private(set) var undoGroups: [[UndoStep]] = []
    private var clock: UInt64 = 0

    var isEmpty: Bool { entries.isEmpty && undoGroups.isEmpty }

    mutating func record(_ window: WindowReference, before: CGRect, after: CGRect) {
        clock += 1
        if var entry = entries[window], FrameComparison.same(entry.lastSet, before) {
            entry.lastSet = after
            entry.stamp = clock
            entries[window] = entry
        } else {
            entries[window] = Entry(original: before, lastSet: after, stamp: clock)
        }
        while entries.count > Self.maximumWindows, let oldest = entries.min(by: { $0.value.stamp < $1.value.stamp }) {
            forget(oldest.key)
        }
    }

    func original(for window: WindowReference) -> CGRect? { entries[window]?.original }

    /// The window is back where it was before MONO: nothing left to restore.
    mutating func clearOriginal(for window: WindowReference) { entries[window] = nil }

    mutating func pushUndo(_ group: [UndoStep]) {
        guard !group.isEmpty else { return }
        undoGroups.append(group)
        if undoGroups.count > Self.maximumUndoGroups { undoGroups.removeFirst(undoGroups.count - Self.maximumUndoGroups) }
    }

    mutating func popUndo() -> [UndoStep]? { undoGroups.popLast() }

    /// Forgets a window that closed: its original frame and every undo step.
    mutating func forget(_ window: WindowReference) {
        entries[window] = nil
        undoGroups = undoGroups.compactMap { group in
            let kept = group.filter { $0.window != window }
            return kept.isEmpty ? nil : kept
        }
    }

    mutating func forget(pid: pid_t) {
        for window in knownWindows where window.pid == pid { forget(window) }
    }

    var knownWindows: Set<WindowReference> {
        Set(entries.keys).union(undoGroups.joined().map(\.window))
    }

    mutating func removeAll() {
        entries.removeAll()
        undoGroups.removeAll()
    }
}

/// Places windows through a `WindowSystem`. Synchronous and main-actor
/// bound: a request is a handful of messages to one application, each
/// bounded by the window system's timeout.
///
/// The engine reads the permission at every request and never asks for it.
@MainActor
public final class WindowsEngine {
    public static let restoreTitle = "Restore Previous Position"
    public static let undoTitle = "Undo Last Placement"

    private let system: any WindowSystem
    private let permissions: any PermissionProviding
    private let gap: @MainActor () -> CGFloat
    private let now: @MainActor () -> TimeInterval
    private let designatedApplication: @MainActor () -> pid_t?
    private var history = WindowHistory()
    private var trustMemo: (value: Bool, at: TimeInterval)?
    /// Applications that left a message unanswered during the request in
    /// progress. Nothing more is sent to them until the next request: an
    /// unanswered message blocks MONO for the whole timeout, and a profile
    /// or an undo step can name the same application many times (QA3-56).
    /// Emptied when a request starts, so an application that woke up is
    /// asked again.
    private var unanswered: Set<pid_t> = []

    public private(set) var diagnostics = WindowsDiagnostics()

    public init(
        system: any WindowSystem,
        permissions: any PermissionProviding,
        gap: @escaping @MainActor () -> CGFloat = { 0 },
        now: @escaping @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        designatedApplication: @escaping @MainActor () -> pid_t? = { nil }
    ) {
        self.system = system
        self.permissions = permissions
        self.gap = gap
        self.now = now
        self.designatedApplication = designatedApplication
    }

    /// The application whose focused window a request acts on.
    ///
    /// Normally the one in front. While another MONO surface is the way the
    /// user asks (the Command palette), the app shell designates the
    /// application the user came from (`WindowsHandle.designatedApplication`):
    /// the request then acts on that application's window whatever is in
    /// front at that instant. A designated application that no longer runs
    /// is not replaced by "whatever is in front now": there is no target.
    private func applicationToActOn() -> WindowApplication? {
        if let pid = designatedApplication() { return system.application(pid: pid) }
        return system.frontmostApplication()
    }

    // MARK: Permission

    /// Asks the system now. The user can withdraw the permission at any time.
    public var isTrusted: Bool {
        let value = permissions.currentStatus(of: .accessibility).isGranted
        trustMemo = (value, now())
        return value
    }

    /// Whether a layout action could run, without sending anything to
    /// another application: the permission (re-read at most four times a
    /// second, a palette asks for every action it lists) and whether
    /// something that is not MONO is in front.
    public func quickAvailability() -> ActionAvailability {
        let trusted: Bool
        if let memo = trustMemo, abs(now() - memo.at) < 0.25 {
            trusted = memo.value
        } else {
            trusted = isTrusted
        }
        guard trusted else { return .permissionRequired(.accessibility) }
        guard let application = applicationToActOn() else {
            return .unavailable(reason: WindowsIssue.noWindow.reason)
        }
        if application.pid == system.ownPID { return .unavailable(reason: WindowsIssue.ownWindow.reason) }
        if !application.isRegular { return .unavailable(reason: WindowsIssue.notRegularApplication.reason) }
        return .available
    }

    // MARK: Target capture

    /// Identifies the window to act on: the focused window of the
    /// application in front, now (or of the application the app shell
    /// designated, see `applicationToActOn`). Fails rather than guessing
    /// when that is MONO, a background application, or not a window that
    /// can be placed.
    public func captureTarget() -> Result<WindowTarget, WindowsIssue> {
        guard isTrusted else { return .failure(.permissionMissing) }
        guard let application = applicationToActOn() else { return .failure(.noWindow) }
        guard application.pid != system.ownPID else { return .failure(.ownWindow) }
        guard application.isRegular else { return .failure(.notRegularApplication) }
        do {
            guard let window = try system.focusedWindow(of: application.pid) else { return .failure(.noWindow) }
            guard window.pid == application.pid, window.pid != system.ownPID else { return .failure(.ownWindow) }
            let snapshot = try system.snapshot(of: window)
            if let issue = Self.blockingIssue(snapshot) { return .failure(issue) }
            let arrangement = DisplayArrangement(system.displays())
            guard !arrangement.isEmpty else { return .failure(.noDisplay) }
            let frame = arrangement.appKitRect(fromAccessibility: snapshot.frame)
            return .success(WindowTarget(window: window, application: application, frame: frame))
        } catch {
            switch error {
            case .invalidElement, .unsupported: return .failure(.noWindow)
            default: return .failure(error.issue)
            }
        }
    }

    /// The application just behind MONO's own windows, for "capture the
    /// window in front" asked from MONO Control. `nil` when there is none.
    public func frontExternalApplication() -> WindowApplication? {
        if let front = system.frontmostApplication(), front.pid != system.ownPID, front.isRegular { return front }
        return system.applicationsFrontToBack().first { $0.pid != system.ownPID && $0.isRegular }
    }

    /// The displays attached now.
    public func currentDisplays() -> [WindowDisplay] { system.displays() }

    /// Regular applications running now, MONO excluded, one per bundle
    /// identifier. What a profile can name.
    public func placeableApplications() -> [WindowApplication] {
        var seen: Set<String> = []
        return system.runningApplications().filter { application in
            guard application.isRegular, application.pid != system.ownPID, let bundleID = application.bundleID else { return false }
            return seen.insert(bundleID).inserted
        }
    }

    private static func blockingIssue(_ snapshot: WindowSnapshot) -> WindowsIssue? {
        if snapshot.kind == .notPlaceable { return .notAWindow }
        if snapshot.isMinimised { return .minimised }
        if snapshot.isFullScreen { return .fullScreen }
        return nil
    }

    // MARK: Preview

    /// Where `placement` would put the target, in AppKit coordinates,
    /// computed from the displays attached now. Sends nothing to the
    /// application. A display that disappeared since the capture is not
    /// used: the window is measured against the nearest remaining one.
    public func previewFrame(for placement: WindowPlacement, target: WindowTarget) -> Result<CGRect, WindowsIssue> {
        let arrangement = DisplayArrangement(system.displays())
        return Self.destination(
            for: placement, display: .current, fallback: .current,
            current: target.frame, arrangement: arrangement, gap: gap()
        ).map(\.frame)
    }

    struct Destination: Equatable {
        var frame: CGRect
        /// The usable area the frame was computed in.
        var usable: CGRect
    }

    /// The pure rule behind every placement.
    static func destination(
        for placement: WindowPlacement,
        display reference: DisplayReference,
        fallback: DisplayFallback,
        current: CGRect,
        arrangement: DisplayArrangement,
        gap: CGFloat
    ) -> Result<Destination, WindowsIssue> {
        guard let currentDisplay = arrangement.display(containing: current) else { return .failure(.noDisplay) }
        guard let display = arrangement.resolve(reference, fallback: fallback, current: currentDisplay) else {
            return .failure(.displayMissing)
        }
        let usable = display.usableArea
        switch placement {
        case .custom(let rect):
            return .success(Destination(frame: WindowLayoutGeometry.frame(for: rect, in: usable, gap: gap), usable: usable))
        case .layout(let layout):
            if let unit = layout.unitRect {
                return .success(Destination(frame: WindowLayoutGeometry.frame(for: unit, in: usable, gap: gap), usable: usable))
            }
            switch layout {
            case .nextDisplay, .previousDisplay:
                guard let other = arrangement.display(after: currentDisplay, offset: layout == .nextDisplay ? 1 : -1) else {
                    return .failure(.noOtherDisplay)
                }
                let frame = WindowLayoutGeometry.transposed(current, from: currentDisplay.usableArea, to: other.usableArea)
                return .success(Destination(frame: frame, usable: other.usableArea))
            default:
                return .success(Destination(frame: WindowLayoutGeometry.centred(size: current.size, in: usable), usable: usable))
            }
        }
    }

    // MARK: Placing

    /// Places the focused window of the application in front.
    public func placeFrontWindow(_ layout: WindowLayout) -> PlacementReport {
        let started = now()
        unanswered = []
        switch captureTarget() {
        case .failure(let issue):
            return refusal(title: layout.title, issue: issue, started: started)
        case .success(let target):
            return place(.layout(layout), on: target)
        }
    }

    /// Places a window captured earlier. The target is verified again: if it
    /// closed or is no longer the same application's window, nothing else is
    /// moved in its place.
    public func place(_ placement: WindowPlacement, on target: WindowTarget) -> PlacementReport {
        let started = now()
        unanswered = []
        var undo: [WindowHistory.UndoStep] = []
        let gap = gap()
        let outcome = apply(to: target.window, expectedBundleID: target.application.bundleID, undo: &undo) { current, arrangement in
            Self.destination(
                for: placement, display: .current, fallback: .current,
                current: current, arrangement: arrangement, gap: gap
            )
        }
        history.pushUndo(undo)
        return finish(title: placement.title, outcome: outcome, started: started)
    }

    /// Puts the focused window back where it was before MONO first moved it.
    public func restoreFrontWindow() -> PlacementReport {
        let started = now()
        unanswered = []
        let target: WindowTarget
        switch captureTarget() {
        case .failure(let issue): return refusal(title: Self.restoreTitle, issue: issue, started: started)
        case .success(let captured): target = captured
        }
        guard let original = history.original(for: target.window) else {
            return refusal(title: Self.restoreTitle, issue: .nothingToRestore, started: started)
        }
        var undo: [WindowHistory.UndoStep] = []
        let outcome = apply(to: target.window, expectedBundleID: target.application.bundleID, undo: &undo) { _, arrangement in
            .success(Self.destination(forStored: original, arrangement: arrangement))
        }
        history.pushUndo(undo)
        if outcome.isPlacedOrConstrained { history.clearOriginal(for: target.window) }
        return finish(title: Self.restoreTitle, outcome: outcome, started: started)
    }

    /// Reverts the most recent change MONO made, whichever it was: a
    /// placement, a restore, or a whole profile.
    public func undoLastPlacement() -> PlacementReport {
        let started = now()
        unanswered = []
        guard isTrusted else { return refusal(title: Self.undoTitle, issue: .permissionMissing, started: started) }
        pruneHistory()
        guard let group = history.popUndo() else {
            return refusal(title: Self.undoTitle, issue: .nothingToUndo, started: started)
        }
        var outcomes: [PlacementOutcome] = []
        for step in group {
            var ignored: [WindowHistory.UndoStep] = []
            let outcome = apply(to: step.window, expectedBundleID: step.bundleID, undo: &ignored) { _, arrangement in
                .success(Self.destination(forStored: step.frame, arrangement: arrangement))
            }
            if outcome.isPlacedOrConstrained, let original = history.original(for: step.window),
               FrameComparison.same(original, step.frame) {
                history.clearOriginal(for: step.window)
            }
            outcomes.append(outcome)
        }
        return finish(title: Self.undoTitle, outcome: Self.combined(outcomes), started: started)
    }

    public var canUndo: Bool { !history.undoGroups.isEmpty }

    /// A stored frame, in Accessibility coordinates, as a destination now.
    /// If the display it was on is gone, the frame is brought onto the
    /// nearest one instead of being sent off screen.
    private static func destination(forStored stored: CGRect, arrangement: DisplayArrangement) -> Destination {
        let frame = arrangement.appKitRect(fromAccessibility: stored)
        guard let display = arrangement.display(containing: frame) else {
            return Destination(frame: frame, usable: frame)
        }
        let usable = display.usableArea
        let visible = usable.intersection(frame)
        if visible.isNull || visible.width < 40 || visible.height < 20 {
            return Destination(frame: WindowLayoutGeometry.clamp(frame, to: usable), usable: usable)
        }
        return Destination(frame: frame, usable: usable.union(frame))
    }

    /// The worst outcome of a group, with the limits of all its members.
    private static func combined(_ outcomes: [PlacementOutcome]) -> PlacementOutcome {
        var limits: Set<PlacementLimit> = []
        var failure: WindowsIssue?
        var constrained = false
        for outcome in outcomes {
            switch outcome {
            case .placed: break
            case .constrained(let own):
                constrained = true
                limits.formUnion(own)
            case .failed(let issue): failure = failure ?? issue
            }
        }
        if let failure { return .failed(failure) }
        return constrained ? .constrained(limits) : .placed
    }

    // MARK: Profiles

    /// Resolves a profile against the applications and windows present now.
    /// Moves nothing.
    public func plan(_ profile: WorkProfile) -> ProfilePlan {
        unanswered = []
        let trusted = isTrusted
        let arrangement = DisplayArrangement(system.displays())
        var taken: Set<WindowReference> = []
        let steps = profile.assignments.map { assignment in
            planStep(assignment, trusted: trusted, arrangement: arrangement, taken: &taken)
        }
        return ProfilePlan(profileID: profile.id, steps: steps)
    }

    /// Applies a profile. Each line is resolved again at the moment it is
    /// applied, the permission is read before each one, and an application
    /// that is not running is reported, never launched.
    public func apply(_ profile: WorkProfile) -> ProfileReport {
        let started = now()
        unanswered = []
        var results: [ProfileStepResult] = []
        var undo: [WindowHistory.UndoStep] = []
        var taken: Set<WindowReference> = []
        let gap = gap()
        var revoked = false
        if isTrusted { pruneHistory() }
        for assignment in profile.assignments {
            if !revoked, !isTrusted { revoked = true }
            if revoked {
                results.append(ProfileStepResult(assignment: assignment, outcome: .failed(.permissionMissing)))
                continue
            }
            let arrangement = DisplayArrangement(system.displays())
            let step = planStep(assignment, trusted: true, arrangement: arrangement, taken: &taken)
            guard let window = step.window, step.issue == nil else {
                let issue = step.issue ?? .noWindow
                if issue == .permissionMissing { revoked = true }
                results.append(ProfileStepResult(assignment: assignment, outcome: .failed(issue)))
                continue
            }
            let outcome = apply(to: window, expectedBundleID: assignment.bundleID, undo: &undo) { current, arrangement in
                Self.destination(
                    for: assignment.placement, display: assignment.display, fallback: assignment.fallback,
                    current: current, arrangement: arrangement, gap: gap
                )
            }
            if outcome == .failed(.permissionMissing) { revoked = true }
            results.append(ProfileStepResult(assignment: assignment, outcome: outcome))
        }
        history.pushUndo(undo)
        let report = ProfileReport(profileID: profile.id, results: results)
        // A profile is one request in the timings, whatever its length.
        if report.placedCount + report.constrainedCount > 0 {
            _ = finish(title: "Work Profile", outcome: .placed, started: started)
        } else {
            diagnostics.refusals += 1
            diagnostics.lastRefusalDuration = max(now() - started, 0)
        }
        return report
    }

    private func planStep(
        _ assignment: ProfileAssignment,
        trusted: Bool,
        arrangement: DisplayArrangement,
        taken: inout Set<WindowReference>
    ) -> ProfilePlanStep {
        func blocked(_ issue: WindowsIssue, frame: CGRect? = nil) -> ProfilePlanStep {
            ProfilePlanStep(assignment: assignment, frame: frame, window: nil, issue: issue, isAlreadyInPlace: false)
        }
        // Without a window to measure, only layouts that do not depend on
        // one can be drawn.
        var sketch: CGRect? {
            guard assignment.display != .current,
                  let display = arrangement.resolve(assignment.display, fallback: assignment.fallback, current: nil)
            else { return nil }
            switch assignment.placement {
            case .custom(let rect): return WindowLayoutGeometry.frame(for: rect, in: display.usableArea, gap: gap())
            case .layout(let layout):
                return layout.unitRect.map { WindowLayoutGeometry.frame(for: $0, in: display.usableArea, gap: gap()) }
            }
        }

        guard !arrangement.isEmpty else { return blocked(.noDisplay) }
        let ownBundleID = system.application(pid: system.ownPID)?.bundleID
        if let ownBundleID, assignment.bundleID == ownBundleID { return blocked(.ownWindow) }
        let candidates = system.runningApplications().filter {
            $0.bundleID == assignment.bundleID && $0.pid != system.ownPID
        }
        guard let application = candidates.first(where: \.isRegular) ?? candidates.first else {
            return blocked(.applicationNotRunning, frame: sketch)
        }
        guard application.isRegular else { return blocked(.notRegularApplication) }
        guard trusted else { return blocked(.permissionMissing, frame: sketch) }
        if application.isHidden { return blocked(.applicationHidden, frame: sketch) }
        // It already left a message unanswered in this request.
        if unanswered.contains(application.pid) { return blocked(.notResponding, frame: sketch) }

        var firstObstacle: WindowsIssue?
        do {
            for window in try system.windows(of: application.pid) where !taken.contains(window) {
                guard window.pid == application.pid else { continue }
                let snapshot: WindowSnapshot
                do {
                    snapshot = try system.snapshot(of: window)
                } catch {
                    if error == .noAnswer { unanswered.insert(application.pid) }
                    if error == .notTrusted || error == .noAnswer { return blocked(error.issue, frame: sketch) }
                    continue
                }
                if let obstacle = Self.blockingIssue(snapshot) {
                    // A sheet or a panel is not what the profile is about.
                    if obstacle != .notAWindow { firstObstacle = firstObstacle ?? obstacle }
                    continue
                }
                let current = arrangement.appKitRect(fromAccessibility: snapshot.frame)
                switch Self.destination(
                    for: assignment.placement, display: assignment.display, fallback: assignment.fallback,
                    current: current, arrangement: arrangement, gap: gap()
                ) {
                case .failure(let issue):
                    return blocked(issue)
                case .success(let destination):
                    taken.insert(window)
                    return ProfilePlanStep(
                        assignment: assignment, frame: destination.frame, window: window, issue: nil,
                        isAlreadyInPlace: FrameComparison.same(current, destination.frame)
                    )
                }
            }
        } catch {
            if error == .noAnswer { unanswered.insert(application.pid) }
            return blocked(error == .invalidElement ? .applicationNotRunning : error.issue, frame: sketch)
        }
        if let firstObstacle { return blocked(firstObstacle, frame: sketch) }
        // The Accessibility API lists the windows of the current Space only.
        // A window on another Space and no window at all look the same from
        // here, and the report says exactly that.
        return blocked(.otherSpace, frame: sketch)
    }

    // MARK: Capture for profiles

    /// The current position of an application's front window as something a
    /// profile can store: a rectangle of its display's usable area and that
    /// display. Reads the frame, nothing else.
    public func capturePlacement(ofBundleID bundleID: String) -> Result<(placement: WindowPlacement, display: DisplayReference), WindowsIssue> {
        unanswered = []
        let arrangement = DisplayArrangement(system.displays())
        var taken: Set<WindowReference> = []
        let probe = ProfileAssignment(bundleID: bundleID, placement: .layout(.maximise))
        let step = planStep(probe, trusted: isTrusted, arrangement: arrangement, taken: &taken)
        guard let window = step.window else { return .failure(step.issue ?? .noWindow) }
        do {
            let frame = arrangement.appKitRect(fromAccessibility: try system.frame(of: window))
            guard let display = arrangement.display(containing: frame) else { return .failure(.noDisplay) }
            let unit = WindowLayoutGeometry.unitRect(of: frame, in: display.usableArea)
            // A capture that matches a named layout is stored as that layout.
            let named = WindowLayout.assignable.first { layout in
                layout.unitRect.map { Self.close($0, unit) } ?? false
            }
            let reference: DisplayReference = display.isPrimary ? .primary
                : display.uuid.map { .specific(uuid: $0) } ?? .current
            return .success((named.map { .layout($0) } ?? .custom(unit), reference))
        } catch {
            return .failure(error.issue)
        }
    }

    private static func close(_ left: UnitRect, _ right: UnitRect) -> Bool {
        let tolerance = 0.004
        return abs(left.x - right.x) < tolerance && abs(left.y - right.y) < tolerance
            && abs(left.width - right.width) < tolerance && abs(left.height - right.height) < tolerance
    }

    // MARK: The one place that moves a window

    /// Verifies the window, computes its destination, applies it and reads
    /// the result back.
    ///
    /// Order of the requests, and why:
    /// 1. **Size**, so that a window leaving a large display for a smaller
    ///    one already fits when it arrives.
    /// 2. **Position**, which may move the window to another display.
    /// 3. **Size again**, only if the frame read back is not the target: on
    ///    the display it came from, the first request may have been cut to
    ///    what that display could hold.
    /// 4. **Position again**, only if the application kept another size: the
    ///    window is then settled against the edges of the usable area
    ///    instead of hanging off it.
    ///
    /// A window that is already at its destination receives nothing.
    private func apply(
        to window: WindowReference,
        expectedBundleID: String?,
        undo: inout [WindowHistory.UndoStep],
        destination: (_ current: CGRect, _ arrangement: DisplayArrangement) -> Result<Destination, WindowsIssue>
    ) -> PlacementOutcome {
        guard isTrusted else { return .failed(.permissionMissing) }

        // Identity, again, right before acting.
        guard window.pid != system.ownPID else { return .failed(.ownWindow) }
        // It already left a message unanswered in this request: not again.
        guard !unanswered.contains(window.pid) else { return .failed(.notResponding) }
        guard let application = system.application(pid: window.pid) else {
            history.forget(pid: window.pid)
            return .failed(.windowClosed)
        }
        if let ownBundleID = system.application(pid: system.ownPID)?.bundleID, application.bundleID == ownBundleID {
            return .failed(.ownWindow)
        }
        guard application.bundleID == expectedBundleID else {
            history.forget(pid: window.pid)
            return .failed(.targetChanged)
        }
        guard application.isRegular else { return .failed(.notRegularApplication) }

        let snapshot: WindowSnapshot
        do {
            snapshot = try system.snapshot(of: window)
        } catch {
            if error == .invalidElement || error == .unsupported {
                history.forget(window)
                return .failed(.windowClosed)
            }
            if error == .noAnswer { unanswered.insert(window.pid) }
            return .failed(error.issue)
        }
        if let issue = Self.blockingIssue(snapshot) { return .failed(issue) }

        let arrangement = DisplayArrangement(system.displays())
        guard !arrangement.isEmpty else { return .failed(.noDisplay) }
        let before = arrangement.appKitRect(fromAccessibility: snapshot.frame)
        let wanted: Destination
        switch destination(before, arrangement) {
        case .failure(let issue): return .failed(issue)
        case .success(let value): wanted = value
        }
        let target = wanted.frame
        if FrameComparison.same(before, target) { return .placed }
        guard snapshot.canMove else { return .failed(.notMovable) }

        var softError: WindowSystemError?
        var fatal: WindowsIssue?
        func send(_ request: () throws(WindowSystemError) -> Void) {
            guard fatal == nil else { return }
            do {
                try request()
            } catch {
                switch error {
                case .notTrusted, .invalidElement, .noAnswer: fatal = error.issue
                case .unsupported, .failure: softError = softError ?? error
                }
            }
        }
        func readFrame() -> CGRect? {
            guard fatal == nil else { return nil }
            do {
                return arrangement.appKitRect(fromAccessibility: try system.frame(of: window))
            } catch {
                fatal = error.issue
                return nil
            }
        }
        func position(for frame: CGRect) -> CGPoint {
            arrangement.accessibilityRect(fromAppKit: frame).origin
        }

        var actual = before
        if snapshot.canResize {
            if !FrameComparison.sameSize(before.size, target.size) {
                send { () throws(WindowSystemError) in try system.setSize(target.size, of: window) }
            }
            send { () throws(WindowSystemError) in try system.setPosition(position(for: target), of: window) }
            actual = readFrame() ?? actual
            if fatal == nil, !FrameComparison.sameSize(actual.size, target.size) {
                send { () throws(WindowSystemError) in try system.setSize(target.size, of: window) }
                actual = readFrame() ?? actual
            }
        }
        let settled = FrameComparison.sameSize(actual.size, target.size)
            ? target
            : WindowLayoutGeometry.settled(target: target, actualSize: actual.size, in: wanted.usable)
        if fatal == nil, !FrameComparison.sameOrigin(actual.origin, settled.origin) {
            send { () throws(WindowSystemError) in try system.setPosition(position(for: settled), of: window) }
            actual = readFrame() ?? actual
        }

        if let fatal {
            if fatal == .windowClosed { history.forget(window) }
            if fatal == .notResponding { unanswered.insert(window.pid) }
            return .failed(fatal)
        }
        if !FrameComparison.same(actual, before) {
            let beforeAX = snapshot.frame
            history.record(window, before: beforeAX, after: arrangement.accessibilityRect(fromAppKit: actual))
            undo.append(WindowHistory.UndoStep(window: window, bundleID: application.bundleID, frame: beforeAX))
        }
        let outcome = PlacementOutcome.classify(
            target: target, settled: settled, before: before, actual: actual, canResize: snapshot.canResize
        )
        if outcome == .failed(.refused), case .failure(let code) = softError { return .failed(.system(code: code)) }
        return outcome
    }

    // MARK: History upkeep

    /// Drops what is remembered about windows of applications that quit and,
    /// for a bounded number of others, about windows that closed.
    private func pruneHistory() {
        guard !history.isEmpty else { return }
        var checks = 0
        var alive: [pid_t: Bool] = [:]
        for window in history.knownWindows {
            let running = alive[window.pid] ?? (system.application(pid: window.pid) != nil)
            alive[window.pid] = running
            guard running else {
                history.forget(window)
                continue
            }
            guard checks < 8 else { continue }
            checks += 1
            do {
                _ = try system.frame(of: window)
            } catch {
                if error == .invalidElement { history.forget(window) }
                if error == .noAnswer { unanswered.insert(window.pid) }
                if error == .notTrusted || error == .noAnswer { return }
            }
        }
    }

    /// Forgets everything. Called when the module stops.
    public func reset() {
        history.removeAll()
        trustMemo = nil
    }

    /// Number of windows with a remembered original frame, and of undo
    /// groups. For tests and diagnostics.
    public var historyCounts: (windows: Int, undoGroups: Int) {
        (history.entries.count, history.undoGroups.count)
    }

    // MARK: Reports

    private func refusal(title: String, issue: WindowsIssue, started: TimeInterval) -> PlacementReport {
        diagnostics.refusals += 1
        diagnostics.lastRefusalDuration = max(now() - started, 0)
        return PlacementReport(title: title, outcome: .failed(issue), reachedWindow: false)
    }

    private func finish(title: String, outcome: PlacementOutcome, started: TimeInterval) -> PlacementReport {
        let duration = max(now() - started, 0)
        diagnostics.placements += 1
        diagnostics.lastDuration = duration
        diagnostics.totalDuration += duration
        diagnostics.longestDuration = max(diagnostics.longestDuration, duration)
        return PlacementReport(title: title, outcome: outcome, reachedWindow: true)
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import CoreGraphics
import Foundation
import MonoCore
import Observation

// The view models of the three things the Windows panel can show: the layout
// picker, the preview and report of a profile, and the explanation of the
// Accessibility permission. All behaviour lives here; the views only draw.

/// A key press the Windows panel understands.
public enum WindowsPanelKey: Equatable, Sendable {
    case left, right, up, down
    /// Tab and Shift-Tab: every item in reading order.
    case next, previous
    /// Return or Enter.
    case confirm
    /// Escape.
    case cancel
    /// ⌘Return: the one key that lets the explanation of the permission
    /// ask macOS. Never plain Return (QA3-64).
    case commandConfirm
    /// ⌘O: "Open System Settings" in the explanation of the permission.
    case openSettings

    public init?(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        let flags = modifiers.intersection([.command, .control, .option, .shift])
        switch (keyCode, flags) {
        case (123, []): self = .left
        case (124, []): self = .right
        case (125, []): self = .down
        case (126, []): self = .up
        case (48, []): self = .next
        case (48, [.shift]): self = .previous
        case (36, []), (76, []): self = .confirm
        case (36, [.command]), (76, [.command]): self = .commandConfirm
        // By position, so it is the same key on every layout.
        case (31, [.command]): self = .openSettings
        case (53, []): self = .cancel
        default: return nil
        }
    }

    @MainActor
    public init?(event: NSEvent) {
        self.init(keyCode: event.keyCode, modifiers: event.modifierFlags)
    }
}

/// What the panel is showing.
public enum WindowsPanelContent {
    case picker(WindowsPickerModel)
    case profile(WindowsProfileRunModel)
    case permission(WindowsPermissionModel)

    /// Handles a key. `true` when it was consumed.
    @MainActor
    public func handle(_ key: WindowsPanelKey) -> Bool {
        switch self {
        case .picker(let model): model.handle(key)
        case .profile(let model): model.handle(key)
        case .permission(let model): model.handle(key)
        }
    }

    /// The panel stays up when the user turns to another application: the
    /// permission is granted in System Settings, with the explanation still
    /// in view.
    public var staysWhenInactive: Bool {
        if case .permission = self { return true }
        return false
    }
}

/// Shows the Windows panel. Implemented with an `NSPanel` in production and
/// by a recorder in tests.
@MainActor
public protocol WindowsPanelPresenting: AnyObject {
    func show(_ content: WindowsPanelContent)
    func hide()
    var isVisible: Bool { get }
    /// The user clicked elsewhere, or another application came forward.
    var onResignKey: (@MainActor () -> Void)? { get set }
    /// An application was activated while the panel was visible.
    var onApplicationChange: (@MainActor () -> Void)? { get set }
    /// A display was connected, removed or rearranged while the panel was visible.
    var onDisplayChange: (@MainActor () -> Void)? { get set }
}

// MARK: - Layout picker

/// The layout picker: a grid of layouts, one of them selected, and the frame
/// the selection would give the target window.
@MainActor
@Observable
public final class WindowsPickerModel {
    /// Rows of the grid, in reading order.
    public let rows: [[WindowLayout]]
    public private(set) var selection: WindowLayout
    /// Where the selected layout would put the window, in AppKit coordinates.
    public private(set) var previewFrame: CGRect?
    /// Why the selected layout cannot apply ("There is no other display").
    public private(set) var previewIssue: WindowsIssue?
    /// Why the last attempt to apply did nothing. Shown in the panel.
    public private(set) var failure: WindowsIssue?

    /// The application whose window the picker would place, for the
    /// header. Display only, never stored or logged.
    public struct Subject: Equatable, Sendable {
        public let name: String
        public let bundleID: String?

        public init(name: String, bundleID: String?) {
            self.name = name
            self.bundleID = bundleID
        }
    }

    /// Set by whoever captured the target, before the picker is shown.
    /// `nil` (the default): the header names no application.
    @ObservationIgnored public var subject: Subject?
    /// The key caps of the shortcut bound to a layout now, empty when it
    /// has none. Set with `subject`; by default no layout shows a shortcut.
    @ObservationIgnored public var keys: @MainActor (WindowLayout) -> [String] = { _ in [] }

    @ObservationIgnored private let preview: @MainActor (WindowLayout) -> Result<CGRect, WindowsIssue>
    /// Called whenever the preview changes, with the frame to draw or `nil`.
    @ObservationIgnored public var onPreview: (@MainActor (CGRect?) -> Void)?
    /// Applies the layout and reports what happened.
    @ObservationIgnored public var onApply: (@MainActor (WindowLayout) -> PlacementOutcome)?
    /// Closes the picker. `true` after a successful placement.
    @ObservationIgnored public var onClose: (@MainActor (_ applied: Bool) -> Void)?

    /// - Parameter hasSeveralDisplays: adds the row that moves a window to
    ///   another display. Without one there is nothing to offer.
    public init(
        hasSeveralDisplays: Bool,
        initial: WindowLayout = .leftHalf,
        preview: @escaping @MainActor (WindowLayout) -> Result<CGRect, WindowsIssue>
    ) {
        var rows = Self.baseRows
        if hasSeveralDisplays { rows.append([.previousDisplay, .nextDisplay]) }
        self.rows = rows
        self.preview = preview
        selection = rows.joined().contains(initial) ? initial : .leftHalf
        refreshPreview(notify: false)
    }

    public static let baseRows: [[WindowLayout]] = [
        [.leftHalf, .rightHalf, .topHalf, .bottomHalf, .maximise],
        [.leftThird, .centreThird, .rightThird, .leftTwoThirds, .rightTwoThirds],
        [.topLeft, .topRight, .bottomLeft, .bottomRight, .centre],
    ]

    public var layouts: [WindowLayout] { Array(rows.joined()) }

    private func coordinates(of layout: WindowLayout) -> (row: Int, column: Int)? {
        for (rowIndex, row) in rows.enumerated() {
            if let column = row.firstIndex(of: layout) { return (rowIndex, column) }
        }
        return nil
    }

    @discardableResult
    public func handle(_ key: WindowsPanelKey) -> Bool {
        switch key {
        case .left: move(columns: -1)
        case .right: move(columns: 1)
        case .up: move(rows: -1)
        case .down: move(rows: 1)
        case .next: step(1)
        case .previous: step(-1)
        case .confirm: apply()
        case .cancel: cancel()
        case .commandConfirm, .openSettings: return false
        }
        return true
    }

    /// Left and right stop at the ends of a row.
    private func move(columns offset: Int) {
        guard let (row, column) = coordinates(of: selection) else { return }
        let next = min(max(column + offset, 0), rows[row].count - 1)
        select(rows[row][next])
    }

    /// Up and down keep the column, or the last item of a shorter row, and
    /// stop at the first and last rows.
    private func move(rows offset: Int) {
        guard let (row, column) = coordinates(of: selection) else { return }
        let next = min(max(row + offset, 0), rows.count - 1)
        guard next != row else { return }
        select(rows[next][min(column, rows[next].count - 1)])
    }

    /// Tab walks through every layout and wraps around.
    private func step(_ offset: Int) {
        let all = layouts
        guard let index = all.firstIndex(of: selection) else { return }
        select(all[(index + offset + all.count) % all.count])
    }

    /// Selects a layout and previews it. Never moves the window.
    public func select(_ layout: WindowLayout) {
        guard layouts.contains(layout), layout != selection else { return }
        selection = layout
        failure = nil
        refreshPreview(notify: true)
    }

    private func refreshPreview(notify: Bool) {
        switch preview(selection) {
        case .success(let frame):
            previewFrame = frame
            previewIssue = nil
        case .failure(let issue):
            previewFrame = nil
            previewIssue = issue
        }
        if notify { onPreview?(previewFrame) }
    }

    /// The displays changed while the picker was open.
    public func displaysDidChange() {
        refreshPreview(notify: true)
    }

    /// Applies the selected layout: the explicit act. The picker closes when
    /// the window moved; otherwise it stays and says why.
    public func apply() {
        guard let onApply else { return }
        let outcome = onApply(selection)
        if case .failed(let issue) = outcome {
            failure = issue
            onPreview?(nil)
        } else {
            onClose?(true)
        }
    }

    /// Selects and applies, for a click on a tile.
    public func choose(_ layout: WindowLayout) {
        select(layout)
        apply()
    }

    /// Escape: the window is left untouched.
    public func cancel() {
        onClose?(false)
    }
}

// MARK: - Profile preview and report

/// Preview of a profile, the explicit confirmation, then the report.
@MainActor
@Observable
public final class WindowsProfileRunModel {
    public enum Phase: Equatable, Sendable { case preview, report }

    /// One line shown to the user.
    public struct Row: Identifiable, Equatable {
        public let id: UUID
        /// The application's name, resolved now for display. Not stored.
        public let application: String
        public let placement: WindowPlacement
        /// Localisation key: what would happen, or what happened.
        public let status: String
        public let tone: Tone
        /// Localisation key of an extra explanation, if any.
        public let detail: String?
    }

    public enum Tone: Equatable, Sendable { case ready, done, limited, blocked }

    public let profileName: String
    public private(set) var phase: Phase = .preview
    public private(set) var rows: [Row]
    public private(set) var plan: ProfilePlan
    public private(set) var report: ProfileReport?

    @ObservationIgnored private let applicationName: @MainActor (String) -> String
    /// Applies the profile and returns the report.
    @ObservationIgnored public var onConfirm: (@MainActor () -> ProfileReport)?
    /// Closes the panel. `false` when the user backed out before applying.
    @ObservationIgnored public var onClose: (@MainActor (_ applied: Bool) -> Void)?

    public init(profile: WorkProfile, plan: ProfilePlan, applicationName: @escaping @MainActor (String) -> String) {
        profileName = profile.name
        self.plan = plan
        self.applicationName = applicationName
        rows = plan.steps.map { Self.row(for: $0, name: applicationName($0.assignment.bundleID)) }
    }

    /// How many windows would move.
    public var readyCount: Int { plan.readyCount }
    public var canApply: Bool { phase == .preview && readyCount > 0 }

    @discardableResult
    public func handle(_ key: WindowsPanelKey) -> Bool {
        switch key {
        case .confirm:
            if phase == .preview { confirm() } else { close() }
        case .cancel:
            close()
        default:
            return false
        }
        return true
    }

    /// The explicit confirmation. Nothing moves before this.
    public func confirm() {
        guard canApply, let onConfirm else { return }
        let report = onConfirm()
        self.report = report
        rows = report.results.map { Self.row(for: $0, name: applicationName($0.assignment.bundleID)) }
        phase = .report
    }

    public func close() {
        onClose?(phase == .report)
    }

    /// Localisation key summarising the report.
    public var summary: String {
        guard let report else {
            return readyCount == 0 ? "Nothing to move right now" : "Review what will move, then apply"
        }
        if report.failedCount == 0 {
            return report.constrainedCount == 0 ? "Every window was placed" : "Placed, with limits set by some applications"
        }
        return report.failedCount == report.results.count ? "No window could be placed" : "Some windows could not be placed"
    }

    static func row(for step: ProfilePlanStep, name: String) -> Row {
        if let issue = step.issue {
            return Row(id: step.id, application: name, placement: step.assignment.placement,
                       status: issue.reason, tone: .blocked, detail: nil)
        }
        return Row(
            id: step.id, application: name, placement: step.assignment.placement,
            status: step.isAlreadyInPlace ? "Already in place" : "Will move", tone: .ready, detail: nil
        )
    }

    static func row(for result: ProfileStepResult, name: String) -> Row {
        switch result.outcome {
        case .placed:
            return Row(id: result.id, application: name, placement: result.assignment.placement,
                       status: "Placed", tone: .done, detail: nil)
        case .constrained(let limits):
            return Row(id: result.id, application: name, placement: result.assignment.placement,
                       status: "Placed with limits", tone: .limited, detail: (limits.min() ?? .position).explanation)
        case .failed(let issue):
            return Row(id: result.id, application: name, placement: result.assignment.placement,
                       status: issue == .permissionMissing ? "Permission withdrawn" : "Not placed",
                       tone: .blocked, detail: issue.reason)
        }
    }
}

// MARK: - Permission explanation

/// MONO's own explanation of the Accessibility permission, shown before the
/// system's prompt, with the permission's real state.
@MainActor
@Observable
public final class WindowsPermissionModel {
    public private(set) var status: PermissionStatus
    /// The system prompt was requested from this panel.
    public private(set) var hasAskedSystem = false
    public private(set) var isAsking = false

    @ObservationIgnored private let permissions: any PermissionProviding
    @ObservationIgnored private let openSettings: @MainActor () -> Void
    @ObservationIgnored public var onClose: (@MainActor () -> Void)?

    public init(permissions: any PermissionProviding, openSettings: @escaping @MainActor () -> Void) {
        self.permissions = permissions
        self.openSettings = openSettings
        status = permissions.currentStatus(of: .accessibility)
    }

    public var isGranted: Bool { status.isGranted }

    /// Reads the real state again. Called when the panel becomes key and
    /// when another application comes forward.
    public func refresh() {
        let fresh = permissions.currentStatus(of: .accessibility)
        if fresh != status { status = fresh }
    }

    /// "Continue": lets the system's own prompt appear.
    public func askSystem() async {
        guard !isAsking, !isGranted else { return }
        isAsking = true
        hasAskedSystem = true
        let result = await permissions.request(.accessibility)
        isAsking = false
        if result != status { status = result }
    }

    public func openSystemSettings() {
        openSettings()
    }

    public func close() {
        onClose?()
    }

    /// "Continue" is offered: the permission is missing and macOS has not
    /// been asked from this panel yet. After the first request the button
    /// leaves the panel, and nothing asks again, from the pointer or from
    /// a key.
    public var canAskSystem: Bool { !isGranted && !hasAskedSystem && !isAsking }

    /// The keys of the explanation.
    ///
    /// The panel can be raised by a global shortcut while the user is
    /// typing, and it takes the keyboard: a Return already on its way to
    /// their document must not reach macOS's request (QA3-64, the reasoning
    /// of QA-C4). So **plain Return never asks the system**: Return and
    /// Escape both leave. Asking macOS takes ⌘Return or a click on
    /// "Continue", and only while that button is shown. ⌘O opens System
    /// Settings while the permission is missing.
    @discardableResult
    public func handle(_ key: WindowsPanelKey) -> Bool {
        switch key {
        case .cancel, .confirm:
            close()
        case .commandConfirm:
            if canAskSystem { Task { await askSystem() } }
        case .openSettings:
            if !isGranted { openSystemSettings() }
        default:
            return false
        }
        return true
    }
}

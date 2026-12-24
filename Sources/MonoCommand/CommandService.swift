// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore

/// The running module: owns the palette's model and window, takes and gives
/// back the keyboard, and remembers where the user came from. Exists only
/// between the module's `start` and `stop`.
@MainActor
final class CommandService {
    private let handle: CommandHandle
    private let environment: CommandEnvironment
    private let focus: KeyboardFocusArbiter
    let model: CommandPaletteModel

    private var panel: (any CommandPanelPresenting)?
    /// The application in front when the palette opened.
    private(set) var previousApplication: CommandAppReference?
    private var refreshTask: Task<Void, Never>?
    private(set) var isShowing = false
    private(set) var isSuspended = false
    private(set) var isStopped = false
    private let clock = ContinuousClock()

    init(
        handle: CommandHandle,
        environment: CommandEnvironment,
        actions: ModuleActionRegistry,
        focus: KeyboardFocusArbiter
    ) {
        self.handle = handle
        self.environment = environment
        self.focus = focus
        model = CommandPaletteModel(
            environment: environment, settings: handle.settings, usage: handle.usage, actions: actions
        )
    }

    // MARK: Lifecycle

    func start() {
        model.onClose = { [weak self] reason in self?.hide(reason) }
        model.onOpenFailure = { [weak self] notice in self?.reportOpenFailure(notice) }
        model.onSearchMeasured = { [weak handle] in handle?.noteSearch($0) }
        model.onFileSearchMeasured = { [weak handle] in handle?.noteFileSearch($0) }
        // Listed once now, so the first opening has the applications.
        refreshApplications(force: true)
    }

    /// Closes the palette and stops everything. Synchronous, idempotent.
    func halt() {
        guard !isStopped else { return }
        hide(.stopped)
        isStopped = true
        quiesce()
        model.onClose = nil
        model.onOpenFailure = nil
        model.onSearchMeasured = nil
        model.onFileSearchMeasured = nil
        panel = nil
    }

    /// Before system sleep: the palette closes and nothing is left in flight.
    func suspend() {
        guard !isStopped, !isSuspended else { return }
        hide(.stopped)
        isSuspended = true
        quiesce()
        CommandLog.write(.suspended)
    }

    func resume() {
        guard !isStopped, isSuspended else { return }
        isSuspended = false
        refreshApplications(force: true)
        CommandLog.write(.resumed)
    }

    private func quiesce() {
        refreshTask?.cancel()
        refreshTask = nil
        model.tearDown()
        environment.files.cancelAll()
        environment.applications.reset()
        focus.release(.command)
    }

    /// True when no task, search, window or keyboard hold is alive.
    var isQuiet: Bool {
        refreshTask == nil && !model.isBusy && !isShowing && !(panel?.isVisible ?? false)
            && environment.files.activeSearchCount == 0 && !focus.holds(.command)
    }

    // MARK: Palette

    func toggle() {
        if isShowing { hide(.toggled) } else { show() }
    }

    func show() {
        guard !isStopped, !isSuspended, !isShowing else { return }
        let started = clock.now
        // Before anything of MONO's takes the keyboard.
        previousApplication = environment.workspace.frontmostApplication()
        // One MONO surface holds the keyboard: whoever has it closes first,
        // and whoever takes it from the palette later closes the palette.
        focus.acquire(.command, owner: .command) { [weak self] in self?.hide(.yielded) }
        isShowing = true
        model.prepareForPresentation()
        let panel = panel ?? environment.makePanel(model)
        self.panel = panel
        panel.show()
        handle.update(isPaletteVisible: true)
        handle.noteShow(clock.now - started)
        // Something installed or removed since the last opening?
        refreshApplications(force: false)
    }

    func hide(_ reason: CommandCloseReason) {
        guard isShowing else { return }
        // First, so the window resigning its key status while it is ordered
        // out does not come back here.
        isShowing = false
        panel?.hide()
        model.didDismiss()
        focus.release(.command)
        handle.update(isPaletteVisible: false)

        let workspace = environment.workspace
        if let application = CommandFocusPolicy.applicationToReactivate(
            reason: reason,
            remembered: previousApplication,
            frontmost: workspace.frontmostApplication(),
            ownProcessIdentifier: workspace.ownProcessIdentifier
        ) {
            workspace.activate(application)
        }
        previousApplication = nil
    }

    private func refreshApplications(force: Bool) {
        guard refreshTask == nil else { return }
        let catalog = environment.applications
        let started = clock.now
        refreshTask = Task { [weak self] in
            let changed = await catalog.refreshIfNeeded(force: force)
            guard let self, !Task.isCancelled else { return }
            self.refreshTask = nil
            guard changed else { return }
            let count = catalog.applications.count
            self.handle.noteApplications(count)
            CommandLog.write(.applicationsListed(count: count, milliseconds: Int((self.clock.now - started).milliseconds)))
            self.model.applicationsDidChange()
        }
    }

    /// The application or the file chosen could not be opened: the palette
    /// comes back to say so, and the list of applications is checked.
    private func reportOpenFailure(_ notice: CommandNotice) {
        CommandLog.write(.openingFailed)
        guard !isStopped, !isSuspended else { return }
        show()
        model.show(notice)
        refreshApplications(force: true)
    }

    // MARK: Measurements

    func measure(queries: [String]) async -> CommandMeasurement? {
        guard !isStopped, !isSuspended else { return nil }
        if isShowing { hide(.toggled) }
        await refreshTask?.value
        show()
        let showMilliseconds = handle.diagnostics.lastShowMilliseconds ?? 0
        var searches: [Double] = []
        var counts: [Int] = []
        for query in queries {
            guard isShowing else { break }
            model.query = query
            searches.append(handle.diagnostics.lastSearchMilliseconds ?? 0)
            await model.waitUntilIdle()
            counts.append(model.results.count)
        }
        hide(.toggled)
        return CommandMeasurement(
            showMilliseconds: showMilliseconds, searchMilliseconds: searches, resultCounts: counts,
            applicationCount: environment.applications.applications.count
        )
    }
}

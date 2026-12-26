// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCommand
import MonoCore
import MonoUpdates
import MonoWindows

/// The measurements behind `mono://diagnostics/command` and
/// `mono://diagnostics/windows`. Compiled into Release builds too, and
/// reachable only in a copy launched with `-mono.automation.trusted YES`
/// (`AppController.handle`), never in the owner's.
///
/// Each returns the line to write to the system log: counts, durations and
/// outcome kinds. Never a query as typed by a person (the queries are the
/// fixed list below), a file name, an application or a window.
@MainActor
enum MeasurementCommands {
    /// What is typed into the palette, one key at a time as a person would:
    /// an application's name, a command, the start of a setting, and two
    /// calculations. Fixed, harmless, and the same for every run so that
    /// series can be compared. Nothing is activated: no Return is pressed.
    static let commandQueries = [
        "s", "sa", "saf", "safa", "safari",
        "is", "isl", "island",
        "set", "settings",
        "12*4", "200+10%",
    ]

    static func command(_ services: AppServices) async -> String {
        guard services.command.isRunning else { return "command diagnostics: Command is off" }
        guard let measurement = await services.command.measure(queries: commandQueries) else {
            return "command diagnostics: Command is paused"
        }
        return describe(measurement, diagnostics: services.command.diagnostics)
    }

    static func describe(_ measurement: CommandMeasurement, diagnostics: CommandDiagnostics) -> String {
        let searches = measurement.searchMilliseconds.map(format).joined(separator: " ")
        let rows = measurement.resultCounts.map(String.init).joined(separator: " ")
        let slowest = diagnostics.slowestSearchMilliseconds.map(format) ?? "none"
        let mean = diagnostics.meanSearchMilliseconds.map(format) ?? "none"
        let files = diagnostics.lastFileSearchMilliseconds.map(format) ?? "none"
        return "command diagnostics: applications \(measurement.applicationCount), "
            + "opening \(format(measurement.showMilliseconds)) ms, "
            + "queries \(measurement.searchMilliseconds.count) of \(commandQueries.count), "
            + "search ms [\(searches)], rows [\(rows)], "
            + "since start: mean \(mean) ms, slowest \(slowest) ms, last file answer \(files) ms"
    }

    /// Runs `count` placements through the Windows handle, as a global
    /// shortcut would, alternating the left and right halves.
    ///
    /// Without the Accessibility permission every one of them is a refusal
    /// before anything is sent to an application, and the line says so. With
    /// it, the focused window of the application in front is really moved:
    /// that is the measurement, and the reason this is not for the owner's copy.
    static func windows(_ services: AppServices, count: Int) -> String {
        let windows = services.windows
        guard windows.isRunning else { return "windows diagnostics: Windows is off" }
        let permission = windows.refreshPermission()
        var tally = OutcomeTally()
        for index in 0..<count {
            tally.note(windows.place(index.isMultiple(of: 2) ? .leftHalf : .rightHalf))
        }
        // The first refusal opens the explanation of the permission.
        windows.dismissSurface()
        return describe(windows.diagnostics, tally: tally, requested: count, isTrusted: permission.isGranted)
    }

    /// One button of the update pane, then where updates stand. The proof of
    /// a real update (`scripts/dev/update-e2e.sh`) has nobody to press them.
    static func update(_ services: AppServices, _ step: MonoURLCommand.UpdateStep) -> String {
        let updates = services.updates
        switch step {
        case .state: break
        case .check: updates.check()
        case .download: updates.download()
        case .cancel: updates.cancel()
        case .install: updates.installAndRelaunch()
        case .skip: updates.skip()
        case .withdraw: services.connectedConsent.withdraw(ConnectedCatalog.updates)
        // From the run loop, like the menu: quitting waits for tasks of the
        // main actor, which cannot run while one of them is what quits.
        case .quit: RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        }
        let journal = services.network.journal.filter { $0.feature == ConnectedCatalog.updates.id }
        return "update diagnostics: build \(services.info.build), \(describe(updates.phase)), allowed \(updates.isAllowed), "
            + "configured \(updates.isConfigured), checked \(updates.lastCheck != nil), exchanges ["
            + journal.map { "\($0.host) \($0.isSizeKnown ? String($0.bytes) : "-") \($0.outcome.rawValue)" }.joined(separator: ", ") + "]"
    }

    private static var isExercising = false

    /// One round of use, then what is left at rest. `sleeps` also puts every
    /// module through what a sleep and a wake do, without any.
    static func exercise(_ services: AppServices, sleeps: Bool) async -> String {
        guard !isExercising else { return "exercise: one is under way" }
        isExercising = true
        defer { isExercising = false }
        if sleeps {
            services.metrics.suspend()
            await services.modules.suspendAll()
            services.metrics.resume()
            await services.modules.resumeAll()
        }
        guard let census = await services.island.exercise(sleeps: sleeps) else { return "exercise: the Island is off" }
        return "exercise: done, \(census), windows \(NSApp.windows.count), shown \(NSApp.windows.count(where: \.isVisible))"
    }

    static let reportArgument = "mono.automation.report"

    /// The same line in a file, for a script that cannot afford to lose one:
    /// a busy system log drops messages. Named on the command line of a copy
    /// launched for automation, never by a preference.
    static func report(
        _ line: String, arguments: [String: Any] = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
    ) {
        guard MonoURLCommand.isAutomationTrusted(arguments: arguments), let path = arguments[reportArgument] as? String,
              let file = FileHandle(forWritingAtPath: path) else { return }
        defer { try? file.close() }
        _ = try? file.seekToEnd()
        try? file.write(contentsOf: Data((line + "\n").utf8))
    }

    static func describe(_ phase: UpdatePhase) -> String {
        switch phase {
        case .idle: "idle"
        case .checking: "checking"
        case .upToDate: "upToDate"
        case .available(let offer): "available \(offer.build)"
        case .downloading(let offer, _): "downloading \(offer.build)"
        case .preparing(let offer, _): "preparing \(offer.build)"
        case .ready(let offer): "ready \(offer.build)"
        case .installing(let offer): "installing \(offer.build)"
        case .failed(let problem, let offer): "failed \(problem.rawValue) \(offer?.build ?? "-")"
        }
    }

    struct OutcomeTally: Equatable {
        var success = 0
        var permissionRequired = 0
        var unavailable = 0
        var failed = 0
        var cancelled = 0

        mutating func note(_ result: ActionResult) {
            switch result {
            case .success: success += 1
            case .permissionRequired: permissionRequired += 1
            case .unavailable: unavailable += 1
            case .failed: failed += 1
            case .cancelled: cancelled += 1
            }
        }
    }

    static func describe(_ diagnostics: WindowsDiagnostics, tally: OutcomeTally, requested: Int, isTrusted: Bool) -> String {
        func milliseconds(_ seconds: TimeInterval?) -> String { seconds.map { format($0 * 1000) } ?? "none" }
        let permission = isTrusted
            ? "Accessibility granted"
            : "Accessibility NOT granted: every request is a refusal, no window was touched"
        return "windows diagnostics: \(permission); requested \(requested): "
            + "success \(tally.success), permission required \(tally.permissionRequired), "
            + "unavailable \(tally.unavailable), failed \(tally.failed); "
            + "since start: reached a window \(diagnostics.placements) "
            + "(last \(milliseconds(diagnostics.lastDuration)) ms, mean \(milliseconds(diagnostics.meanDuration)) ms, "
            + "longest \(milliseconds(diagnostics.placements > 0 ? diagnostics.longestDuration : nil)) ms), "
            + "refused before a window \(diagnostics.refusals) (last \(milliseconds(diagnostics.lastRefusalDuration)) ms)"
    }

    private static func format(_ milliseconds: Double) -> String {
        String(format: "%.3f", milliseconds)
    }
}

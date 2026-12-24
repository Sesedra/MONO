// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import ApplicationServices
import CoreGraphics
import EventKit
import IOKit.hid
import MonoCore
import Observation

/// Reads a permission's state from the system. Injectable so tests never
/// depend on the machine they run on.
public protocol PermissionProbing: Sendable {
    func status(of kind: PermissionKind) -> PermissionStatus
}

/// The real probe. Every call here is a pure query: none of them shows a
/// system prompt or adds MONO to a privacy list.
public struct SystemPermissionProbe: PermissionProbing {
    public init() {}

    public func status(of kind: PermissionKind) -> PermissionStatus {
        switch kind {
        case .accessibility:
            // The system does not expose "denied" vs "never asked" here.
            return AXIsProcessTrusted() ? .granted : .notGranted
        case .screenRecording:
            return CGPreflightScreenCaptureAccess() ? .granted : .notGranted
        case .inputMonitoring:
            // IOKit answers "denied" for an app that was never asked (observed
            // on macOS 27), so "denied" cannot be told apart from "never asked".
            return IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
                ? .granted : .notGranted
        case .calendar:
            return Self.calendarStatus(EKEventStore.authorizationStatus(for: .event))
        }
    }

    /// Only full access lets MONO read events. Write-only access (macOS 14+)
    /// reads nothing, so for MONO it is the same as a refusal, like a
    /// restriction set by a profile or parental controls.
    public static func calendarStatus(_ status: EKAuthorizationStatus) -> PermissionStatus {
        switch status {
        case .fullAccess: .granted
        case .notDetermined: .notDetermined
        case .denied, .restricted, .writeOnly: .denied
        @unknown default: .denied
        }
    }
}

/// Asks the system for a permission. Injectable so tests never show a prompt.
public protocol PermissionRequesting: Sendable {
    /// Returns once the user has answered. Does nothing for a permission the
    /// system offers no request for.
    func request(_ kind: PermissionKind) async
}

/// The real requester. Calendar, Accessibility and Screen Recording can be
/// asked for; Input Monitoring is granted by the user in System Settings and
/// MONO does not prompt for it.
public struct SystemPermissionRequester: PermissionRequesting {
    /// The value of `kAXTrustedCheckOptionPrompt` (AXUIElement.h). The
    /// constant is imported as a mutable global, which Swift 6 does not let
    /// concurrent code read; its value is part of the public API.
    static let accessibilityPromptKey = "AXTrustedCheckOptionPrompt"

    public init() {}

    public func request(_ kind: PermissionKind) async {
        switch kind {
        case .calendar:
            // Shows the system prompt the first time, with the text of
            // `NSCalendarsFullAccessUsageDescription`. The store is created
            // for the request and released with it; the answer is read back
            // through the probe.
            _ = try? await EKEventStore().requestFullAccessToEvents()
        case .accessibility:
            // Lets macOS show its own alert and add MONO to the list in
            // Privacy & Security ▸ Accessibility. "Prompting occurs
            // asynchronously and does not affect the return value"
            // (AXUIElement.h): this returns at once, before the user has
            // decided anything, and the answer is read back through the
            // probe, now and at every later use.
            //
            // This is the only place in MONO that passes the prompt option.
            // It runs when the user continues from Windows' own explanation,
            // never at launch and never from a test.
            let options = [Self.accessibilityPromptKey: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        case .screenRecording:
            // Shows macOS's alert the first time and adds MONO to the list in
            // Privacy & Security ▸ Screen Recording. It returns before the
            // user has decided; the answer is read back through the probe.
            //
            // The only place in MONO that asks for it. It runs when the user
            // continues from Creative's own explanation, never at launch and
            // never from a test.
            _ = CGRequestScreenCaptureAccess()
        case .inputMonitoring:
            break
        }
    }
}

/// Human-facing description of a permission: why MONO would want it and
/// where the user controls it.
public struct PermissionInfo: Sendable, Identifiable {
    public let kind: PermissionKind
    public let title: String
    public let rationale: String
    public let symbolName: String
    /// Modules that will use this permission.
    public let usedBy: [ModuleID]
    public let settingsURL: URL

    public var id: PermissionKind { kind }

    public static func info(for kind: PermissionKind) -> PermissionInfo {
        let base = "x-apple.systempreferences:com.apple.preference.security?"
        switch kind {
        case .accessibility:
            return PermissionInfo(
                kind: kind,
                title: "Accessibility",
                rationale: "Lets MONO move and resize windows of other apps. Needed only by Windows.",
                symbolName: "accessibility",
                usedBy: [.windows],
                settingsURL: URL(string: base + "Privacy_Accessibility")!
            )
        case .screenRecording:
            return PermissionInfo(
                kind: kind,
                title: "Screen Recording",
                rationale: "Lets MONO read pixels on screen for window previews, colour picking and screenshots.",
                symbolName: "rectangle.dashed.badge.record",
                usedBy: [.windows, .creative],
                settingsURL: URL(string: base + "Privacy_ScreenCapture")!
            )
        case .inputMonitoring:
            return PermissionInfo(
                kind: kind,
                title: "Input Monitoring",
                rationale: "Lets MONO react to keys that ordinary global shortcuts cannot capture. Not used by any current feature.",
                symbolName: "keyboard",
                usedBy: [.command],
                settingsURL: URL(string: base + "Privacy_ListenEvent")!
            )
        case .calendar:
            return PermissionInfo(
                kind: kind,
                title: "Calendar",
                rationale: "Lets the Island show your next event. Events never leave this Mac.",
                symbolName: "calendar",
                usedBy: [.island],
                settingsURL: URL(string: base + "Privacy_Calendars")!
            )
        }
    }
}

/// The app's single source of truth for permission state.
///
/// State is refreshed when the app becomes active (the user may just have
/// come back from System Settings) and on demand. There is no polling.
@MainActor
@Observable
public final class PermissionCenter: PermissionProviding {
    public private(set) var statuses: [PermissionKind: PermissionStatus] = [:]

    /// Called after a refresh that changed at least one status.
    @ObservationIgnored public var onChange: (@MainActor () -> Void)?

    @ObservationIgnored private let probe: any PermissionProbing
    @ObservationIgnored private let requester: any PermissionRequesting
    @ObservationIgnored private var activationObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var pendingRequests: [PermissionKind: Task<Void, Never>] = [:]

    /// Permissions the system lets an app ask for with a prompt.
    public static let requestable: Set<PermissionKind> = [.calendar, .accessibility, .screenRecording]

    /// Permissions MONO has already shown the system prompt for since it was
    /// launched. Accessibility and Screen Recording have no "never asked" state to go by, so the
    /// centre keeps count itself: one prompt per launch, then System Settings.
    @ObservationIgnored private var promptedThisLaunch: Set<PermissionKind> = []

    public init(
        probe: any PermissionProbing = SystemPermissionProbe(),
        requester: any PermissionRequesting = SystemPermissionRequester()
    ) {
        self.probe = probe
        self.requester = requester
        refresh()
    }

    public func status(of kind: PermissionKind) -> PermissionStatus {
        statuses[kind] ?? .notDetermined
    }

    /// Re-reads one permission from the system and returns it.
    public func currentStatus(of kind: PermissionKind) -> PermissionStatus {
        let fresh = probe.status(of: kind)
        if statuses[kind] != fresh {
            statuses[kind] = fresh
            onChange?()
        }
        return fresh
    }

    /// Asks the user for `kind`, at the moment a feature needs it, and returns
    /// the resulting status.
    ///
    /// The system asks once per permission. So this prompts only while the
    /// status is "never asked"; after a refusal it returns the refusal, and
    /// the way forward is `openSystemSettings(for:)`. Permissions that cannot
    /// be asked for return their current status untouched.
    ///
    /// Accessibility and Screen Recording differ in two ways. The system never says "never
    /// asked", so the prompt is requested while the permission is not
    /// granted, at most once per launch. And the prompt does not wait for
    /// the user: the status returned is usually still "not granted", and the
    /// permission arrives later, when the user switches MONO on in System
    /// Settings. Callers read `currentStatus(of:)` when they act.
    public func request(_ kind: PermissionKind) async -> PermissionStatus {
        refresh()
        guard Self.requestable.contains(kind), shouldPrompt(for: kind) else {
            return status(of: kind)
        }
        if let pending = pendingRequests[kind] {
            // A prompt is already up: wait for the same answer.
            await pending.value
            refresh()
            return status(of: kind)
        }
        let requester = requester
        let task = Task { await requester.request(kind) }
        pendingRequests[kind] = task
        promptedThisLaunch.insert(kind)
        await task.value
        pendingRequests[kind] = nil
        refresh()
        return status(of: kind)
    }

    private func shouldPrompt(for kind: PermissionKind) -> Bool {
        switch kind {
        case .accessibility, .screenRecording:
            // A prompt already up is joined, not repeated.
            !status(of: kind).isGranted && (!promptedThisLaunch.contains(kind) || pendingRequests[kind] != nil)
        case .calendar, .inputMonitoring:
            status(of: kind) == .notDetermined
        }
    }

    /// Re-reads every permission. Returns `true` if anything changed.
    @discardableResult
    public func refresh() -> Bool {
        var updated: [PermissionKind: PermissionStatus] = [:]
        for kind in PermissionKind.allCases { updated[kind] = probe.status(of: kind) }
        guard updated != statuses else { return false }
        let isFirstRead = statuses.isEmpty
        statuses = updated
        if !isFirstRead { onChange?() }
        return true
    }

    /// Refreshes whenever MONO becomes the active app.
    public func startObserving() {
        guard activationObserver == nil else { return }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.refresh() }
        }
    }

    public func stopObserving() {
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        activationObserver = nil
    }

    /// Opens the matching Privacy & Security pane. MONO never changes a
    /// permission itself; the user stays in control.
    public func openSystemSettings(for kind: PermissionKind) {
        NSWorkspace.shared.open(PermissionInfo.info(for: kind).settingsURL)
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

@preconcurrency import ApplicationServices
import EventKit
import Foundation
import MonoCore
import Testing
@testable import MonoPermissions

/// Stands in for the system prompt: counts the requests and applies the
/// user's "answer" to the fake probe.
final class FakeRequester: PermissionRequesting, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [PermissionKind] = []
    private let onRequest: @Sendable (PermissionKind) async -> Void

    init(onRequest: @escaping @Sendable (PermissionKind) async -> Void = { _ in }) {
        self.onRequest = onRequest
    }

    var requests: [PermissionKind] { lock.withLock { recorded } }

    func request(_ kind: PermissionKind) async {
        lock.withLock { recorded.append(kind) }
        await onRequest(kind)
    }
}

@MainActor
@Suite("Permission requests")
struct PermissionRequestTests {
    @Test("asking for Calendar prompts once, re-reads the system and returns the answer")
    func calendarGranted() async {
        let probe = FakeProbe()
        probe.statuses[.calendar] = .notDetermined
        let requester = FakeRequester { _ in probe.statuses[.calendar] = .granted }
        let center = PermissionCenter(probe: probe, requester: requester)
        var notifications = 0
        center.onChange = { notifications += 1 }

        let result = await center.request(.calendar)
        #expect(result == .granted)
        #expect(center.status(of: .calendar) == .granted)
        #expect(requester.requests == [.calendar])
        #expect(notifications == 1)

        // Granted: asking again shows nothing.
        #expect(await center.request(.calendar) == .granted)
        #expect(requester.requests == [.calendar])
    }

    @Test("a refusal is returned as a refusal, and is not asked again")
    func calendarRefused() async {
        let probe = FakeProbe()
        probe.statuses[.calendar] = .notDetermined
        let requester = FakeRequester { _ in probe.statuses[.calendar] = .denied }
        let center = PermissionCenter(probe: probe, requester: requester)

        #expect(await center.request(.calendar) == .denied)
        #expect(await center.request(.calendar) == .denied)
        #expect(requester.requests == [.calendar])
    }

    @Test("already denied: the system would not ask, so neither does MONO")
    func alreadyDenied() async {
        let probe = FakeProbe()
        probe.statuses[.calendar] = .denied
        let requester = FakeRequester()
        let center = PermissionCenter(probe: probe, requester: requester)
        #expect(await center.request(.calendar) == .denied)
        #expect(requester.requests.isEmpty)
    }

    @Test("the request acts on the system's current state, not on a stale reading")
    func staleReading() async {
        let probe = FakeProbe()
        probe.statuses[.calendar] = .notDetermined
        let requester = FakeRequester()
        let center = PermissionCenter(probe: probe, requester: requester)
        // Granted in System Settings since the centre last looked.
        probe.statuses[.calendar] = .granted
        #expect(await center.request(.calendar) == .granted)
        #expect(requester.requests.isEmpty)
    }

    @Test("permissions the system cannot be asked for are returned as they are, without a prompt")
    func notRequestable() async {
        let probe = FakeProbe()
        probe.statuses = [.inputMonitoring: .notDetermined]
        let requester = FakeRequester()
        let center = PermissionCenter(probe: probe, requester: requester)

        #expect(await center.request(.inputMonitoring) == .notDetermined)
        #expect(requester.requests.isEmpty)
        // Iteration 03: Accessibility joined Calendar. Iteration 04: Screen
        // Recording, for Creative's captures (see the tests below).
        #expect(PermissionCenter.requestable == [.calendar, .accessibility, .screenRecording])
    }

    @Test("asking for Screen Recording prompts once per launch, asks for nothing else, and returns the real state")
    func screenRecordingPromptsOnce() async {
        let probe = FakeProbe()
        probe.statuses = [.screenRecording: .notGranted, .accessibility: .notGranted, .calendar: .notDetermined]
        let requester = FakeRequester()
        let center = PermissionCenter(probe: probe, requester: requester)
        #expect(await center.request(.screenRecording) == .notGranted)
        #expect(await center.request(.screenRecording) == .notGranted)
        #expect(requester.requests == [.screenRecording])
        probe.statuses[.screenRecording] = .granted
        #expect(center.currentStatus(of: .screenRecording) == .granted)
        #expect(await center.request(.screenRecording) == .granted)
        #expect(requester.requests == [.screenRecording])
    }

    @Test("asking for Accessibility lets the system prompt appear once, and returns the real state")
    func accessibilityPromptsOnce() async {
        let probe = FakeProbe()
        probe.statuses[.accessibility] = .notGranted
        let requester = FakeRequester()
        let center = PermissionCenter(probe: probe, requester: requester)

        // The prompt does not wait for the user: still not granted.
        #expect(await center.request(.accessibility) == .notGranted)
        #expect(requester.requests == [.accessibility])
        // Asked again in the same launch: no second prompt, the way forward is System Settings.
        #expect(await center.request(.accessibility) == .notGranted)
        #expect(await center.request(.accessibility) == .notGranted)
        #expect(requester.requests == [.accessibility])
    }

    @Test("Accessibility granted later is seen without asking again, and the change is announced")
    func accessibilityArrivesLater() async {
        let probe = FakeProbe()
        probe.statuses[.accessibility] = .notGranted
        let requester = FakeRequester()
        let center = PermissionCenter(probe: probe, requester: requester)
        var notifications = 0
        center.onChange = { notifications += 1 }

        _ = await center.request(.accessibility)
        #expect(notifications == 0)
        // The user switches MONO on in System Settings.
        probe.statuses[.accessibility] = .granted
        #expect(center.status(of: .accessibility) == .notGranted, "a cached value until read again")
        #expect(center.currentStatus(of: .accessibility) == .granted)
        #expect(notifications == 1)
        #expect(await center.request(.accessibility) == .granted)
        #expect(requester.requests == [.accessibility])

        // Withdrawn again: read at the next use, never prompted a second time.
        probe.statuses[.accessibility] = .notGranted
        #expect(center.currentStatus(of: .accessibility) == .notGranted)
        #expect(await center.request(.accessibility) == .notGranted)
        #expect(requester.requests == [.accessibility])
    }

    @Test("Accessibility already granted: nothing is asked")
    func accessibilityAlreadyGranted() async {
        let probe = FakeProbe()
        probe.statuses[.accessibility] = .granted
        let requester = FakeRequester()
        let center = PermissionCenter(probe: probe, requester: requester)
        #expect(await center.request(.accessibility) == .granted)
        #expect(requester.requests.isEmpty)
    }

    @Test("Accessibility granted while the request is in flight is returned as granted")
    func accessibilityGrantedDuringRequest() async {
        let probe = FakeProbe()
        probe.statuses[.accessibility] = .notGranted
        let requester = FakeRequester { _ in probe.statuses[.accessibility] = .granted }
        let center = PermissionCenter(probe: probe, requester: requester)
        #expect(await center.request(.accessibility) == .granted)
        #expect(center.status(of: .accessibility) == .granted)
    }

    @Test("two Accessibility requests made together share one prompt")
    func accessibilityConcurrent() async {
        let probe = FakeProbe()
        probe.statuses[.accessibility] = .notGranted
        let requester = FakeRequester { _ in try? await Task.sleep(for: .milliseconds(40)) }
        let center = PermissionCenter(probe: probe, requester: requester)
        async let first = center.request(.accessibility)
        async let second = center.request(.accessibility)
        let results = await [first, second]
        #expect(results == [.notGranted, .notGranted])
        #expect(requester.requests == [.accessibility])
    }

    @Test("asking for Accessibility asks for nothing else")
    func accessibilityOnly() async {
        let probe = FakeProbe()
        probe.statuses = [.accessibility: .notGranted, .screenRecording: .notGranted, .inputMonitoring: .notGranted, .calendar: .notDetermined]
        let requester = FakeRequester()
        let center = PermissionCenter(probe: probe, requester: requester)
        _ = await center.request(.accessibility)
        #expect(requester.requests == [.accessibility])
        #expect(center.status(of: .calendar) == .notDetermined)
    }

    @Test("the key passed to the system is the one the SDK header declares")
    func promptKey() {
        // AXUIElement.h: `extern CFStringRef kAXTrustedCheckOptionPrompt`.
        // Reading the constant calls nothing and shows nothing.
        #expect(SystemPermissionRequester.accessibilityPromptKey == kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String)
    }

    @Test("two requests made while the prompt is up share one prompt")
    func concurrentRequests() async {
        let probe = FakeProbe()
        probe.statuses[.calendar] = .notDetermined
        let requester = FakeRequester { _ in
            try? await Task.sleep(for: .milliseconds(40))
            probe.statuses[.calendar] = .granted
        }
        let center = PermissionCenter(probe: probe, requester: requester)

        async let first = center.request(.calendar)
        async let second = center.request(.calendar)
        let results = await [first, second]
        #expect(results == [.granted, .granted])
        #expect(requester.requests == [.calendar])
    }

    @Test("only full access counts as granted: write-only and restricted read as denied")
    func calendarStatusMapping() {
        #expect(SystemPermissionProbe.calendarStatus(.fullAccess) == .granted)
        #expect(SystemPermissionProbe.calendarStatus(.notDetermined) == .notDetermined)
        #expect(SystemPermissionProbe.calendarStatus(.writeOnly) == .denied)
        #expect(SystemPermissionProbe.calendarStatus(.denied) == .denied)
        #expect(SystemPermissionProbe.calendarStatus(.restricted) == .denied)
    }

    @Test("the real requester does nothing for permissions that have no request API")
    func systemRequesterIgnoresOthers() async {
        // Calendar, Accessibility and Screen Recording are deliberately not
        // exercised: each would show a system prompt. (The last two were in
        // this list until the real requester learned to ask for them, in
        // iterations 03 and 04.)
        let requester = SystemPermissionRequester()
        await requester.request(.inputMonitoring)
    }
}

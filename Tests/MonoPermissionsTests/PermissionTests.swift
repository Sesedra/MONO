// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Testing
@testable import MonoPermissions

final class FakeProbe: PermissionProbing, @unchecked Sendable {
    var statuses: [PermissionKind: PermissionStatus] = [:]
    func status(of kind: PermissionKind) -> PermissionStatus { statuses[kind] ?? .notDetermined }
}

@MainActor
@Suite("Permissions")
struct PermissionCenterTests {
    @Test("the centre reports what the system reports")
    func reflectsProbe() {
        let probe = FakeProbe()
        probe.statuses = [.accessibility: .granted, .screenRecording: .notGranted, .calendar: .denied]
        let center = PermissionCenter(probe: probe)

        #expect(center.status(of: .accessibility) == .granted)
        #expect(center.status(of: .screenRecording) == .notGranted)
        #expect(center.status(of: .calendar) == .denied)
        #expect(center.status(of: .inputMonitoring) == .notDetermined)
    }

    @Test("refresh detects a change made in System Settings and notifies once")
    func refresh() {
        let probe = FakeProbe()
        let center = PermissionCenter(probe: probe)
        var notifications = 0
        center.onChange = { notifications += 1 }

        #expect(center.refresh() == false)
        #expect(notifications == 0)

        probe.statuses[.accessibility] = .granted
        #expect(center.refresh() == true)
        #expect(center.status(of: .accessibility) == .granted)
        #expect(notifications == 1)

        #expect(center.refresh() == false)
        #expect(notifications == 1)
    }

    @Test("a revoked permission is seen as revoked")
    func revocation() {
        let probe = FakeProbe()
        probe.statuses[.screenRecording] = .granted
        let center = PermissionCenter(probe: probe)
        probe.statuses[.screenRecording] = .notGranted
        center.refresh()
        #expect(!center.status(of: .screenRecording).isGranted)
    }

    @Test("missing(from:) lists exactly the permissions that are not granted")
    func missing() {
        let probe = FakeProbe()
        probe.statuses = [.accessibility: .granted, .screenRecording: .denied]
        let center = PermissionCenter(probe: probe)
        #expect(center.missing(from: [.accessibility, .screenRecording, .calendar]) == [.screenRecording, .calendar])
        #expect(center.missing(from: [.accessibility]).isEmpty)
        #expect(center.missing(from: []).isEmpty)
    }

    @Test("only .granted counts as granted")
    func grantedOnly() {
        #expect(PermissionStatus.granted.isGranted)
        for status in [PermissionStatus.denied, .notDetermined, .notGranted] {
            #expect(!status.isGranted)
        }
    }

    @Test("every permission explains itself and links to its own settings pane")
    func info() {
        var urls = Set<URL>()
        for kind in PermissionKind.allCases {
            let info = PermissionInfo.info(for: kind)
            #expect(!info.title.isEmpty)
            #expect(info.rationale.count > 20)
            #expect(!info.usedBy.isEmpty)
            #expect(info.settingsURL.scheme == "x-apple.systempreferences")
            urls.insert(info.settingsURL)
        }
        #expect(urls.count == PermissionKind.allCases.count)
    }

    @Test("reading the real system state never prompts and never crashes")
    func systemProbe() {
        let probe = SystemPermissionProbe()
        for kind in PermissionKind.allCases {
            _ = probe.status(of: kind)
        }
    }
}

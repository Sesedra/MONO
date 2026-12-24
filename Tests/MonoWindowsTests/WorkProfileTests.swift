// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import MonoCore
import Testing
@testable import MonoWindows

@MainActor
@Suite("Work profiles: settings and persistence")
struct WorkProfileSettingsTests {
    @Test("no profile ships with MONO; a new one is empty and named by the user")
    func noPreset() {
        let settings = WindowsSettings(store: InMemoryPreferences())
        #expect(settings.profiles.isEmpty)
        let profile = settings.addProfile(named: "  Montage\nvidéo  ")
        #expect(profile?.name == "Montage vidéo")
        #expect(profile?.assignments.isEmpty == true)
        #expect(settings.addProfile(named: "")?.name == "Profile")
        #expect(settings.addProfile(named: " ")?.name == "Profile 2")
    }

    @Test("profiles are created, renamed, edited and deleted, and every change is persisted at once")
    func lifecycle() throws {
        let store = InMemoryPreferences()
        let settings = WindowsSettings(store: store)
        let profile = try #require(settings.addProfile(named: "Écriture"))
        let assignment = try #require(settings.addAssignment(to: profile.id, bundleID: Fixture.editor, placement: .layout(.leftTwoThirds)))
        settings.addAssignment(to: profile.id, bundleID: Fixture.browser, placement: .custom(UnitRect(x: 0.66, y: 0, width: 0.34, height: 1)), display: .specific(uuid: "UUID-2"), fallback: .skip)
        settings.renameProfile(profile.id, to: "Rédaction")
        settings.updateAssignment(assignment.id, in: profile.id) {
            $0.placement = .layout(.leftHalf)
            $0.display = .builtIn
            $0.fallback = .primary
        }

        let reloaded = WindowsSettings(store: store)
        #expect(reloaded.profiles == settings.profiles)
        let stored = try #require(reloaded.profile(profile.id))
        #expect(stored.name == "Rédaction")
        #expect(stored.assignments.map(\.bundleID) == [Fixture.editor, Fixture.browser])
        #expect(stored.assignments[0].placement == .layout(.leftHalf))
        #expect(stored.assignments[0].display == .builtIn && stored.assignments[0].fallback == .primary)
        #expect(stored.assignments[1].display == .specific(uuid: "UUID-2") && stored.assignments[1].fallback == .skip)

        settings.removeAssignment(assignment.id, from: profile.id)
        #expect(WindowsSettings(store: store).profile(profile.id)?.assignments.count == 1)
        settings.deleteProfile(profile.id)
        #expect(WindowsSettings(store: store).profiles.isEmpty)
        #expect(store.data(forKey: "windows.profiles") == nil)
    }

    @Test("what is stored is a name, bundle identifiers, layouts and displays: nothing else")
    func storedFields() throws {
        let store = InMemoryPreferences()
        let settings = WindowsSettings(store: store)
        let profile = try #require(settings.addProfile(named: "Bureau"))
        settings.addAssignment(to: profile.id, bundleID: Fixture.editor, placement: .layout(.leftHalf))
        settings.addAssignment(to: profile.id, bundleID: Fixture.mail, placement: .custom(UnitRect(x: 0.5, y: 0, width: 0.5, height: 0.5)), display: .external, fallback: .primary)

        let data = try #require(store.data(forKey: "windows.profiles"))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        #expect(Set(json[0].keys) == ["id", "name", "assignments"])
        let assignments = try #require(json[0]["assignments"] as? [[String: Any]])
        for assignment in assignments {
            #expect(Set(assignment.keys) == ["id", "bundleID", "placement", "display", "fallback"])
        }
        let text = try #require(String(data: data, encoding: .utf8))
        // Application names are looked up for display and never written.
        for name in Fixture.names.values { #expect(!text.contains(name)) }
        #expect(!text.localizedCaseInsensitiveContains("title"))
        #expect(Set(store.allKeys()) == ["windows.profiles"])
    }

    @Test("damaged or oversized stored data never stops the module")
    func damagedData() throws {
        let store = InMemoryPreferences()
        store.set(Data("not json".utf8), forKey: "windows.profiles")
        #expect(WindowsSettings(store: store).profiles.isEmpty)

        let many = (0..<80).map { WorkProfile(name: "P\($0)", assignments: (0..<60).map { _ in
            ProfileAssignment(bundleID: Fixture.editor, placement: .layout(.maximise))
        }) }
        store.set(try JSONEncoder().encode(many), forKey: "windows.profiles")
        let settings = WindowsSettings(store: store)
        #expect(settings.profiles.count == WorkProfile.maximumCount)
        #expect(settings.profiles.allSatisfy { $0.assignments.count == WorkProfile.maximumAssignments })

        let partial = #"[{"id":"7B0E7F64-1A0B-4B8B-9C9A-0D6C0D8A2A11","name":"","assignments":[{"bundleID":"com.example.editor"}]}]"#
        store.set(Data(partial.utf8), forKey: "windows.profiles")
        let recovered = WindowsSettings(store: store).profiles
        #expect(recovered.count == 1)
        #expect(recovered[0].name == "Profile")
        #expect(recovered[0].assignments[0].placement == .layout(.maximise))
        #expect(recovered[0].assignments[0].display == .current)
    }

    @Test("profiles this version cannot read whole are kept aside before the list is written again")
    func keptAside() throws {
        let store = InMemoryPreferences()
        let settings = WindowsSettings(store: store)
        let id = try #require(settings.addProfile(named: "Work")).id
        settings.addAssignment(to: id, bundleID: Fixture.editor)
        #expect(WindowsSettings(store: store).profiles == settings.profiles)
        #expect(store.data(forKey: "aside.windows.profiles") == nil)

        var text = String(decoding: try #require(store.data(forKey: "windows.profiles")), as: UTF8.self)
        text = text.replacingOccurrences(of: "\"maximise\"", with: "\"spiral\"")
        store.set(Data(text.utf8), forKey: "windows.profiles")
        let older = WindowsSettings(store: store)
        #expect(older.profiles.first?.assignments.first?.placement == .layout(.maximise))
        older.renameProfile(id, to: "Home")
        #expect(store.data(forKey: "aside.windows.profiles") == Data(text.utf8))
    }

    @Test("limits: profile count, assignment count, name length, empty identifiers")
    func limits() throws {
        let settings = WindowsSettings(store: InMemoryPreferences())
        let profile = try #require(settings.addProfile(named: String(repeating: "x", count: 500)))
        #expect(profile.name.count == WorkProfile.maximumNameLength)
        #expect(settings.addAssignment(to: profile.id, bundleID: "   ") == nil)
        for _ in 0..<WorkProfile.maximumAssignments { settings.addAssignment(to: profile.id, bundleID: Fixture.editor) }
        #expect(settings.addAssignment(to: profile.id, bundleID: Fixture.editor) == nil)
        for _ in 1..<WorkProfile.maximumCount { settings.addProfile(named: "p") }
        #expect(settings.addProfile(named: "one too many") == nil)
        settings.renameProfile(profile.id, to: "   ")
        #expect(settings.profile(profile.id)?.name == profile.name, "an empty name is refused")
    }

    @Test("gap and Island feedback persist; the gap is bounded")
    func otherSettings() {
        let store = InMemoryPreferences()
        let settings = WindowsSettings(store: store)
        #expect(settings.gap == 0 && settings.showsIslandFeedback)
        settings.gap = 12
        settings.showsIslandFeedback = false
        let reloaded = WindowsSettings(store: store)
        #expect(reloaded.gap == 12 && reloaded.gapPoints == 12 && !reloaded.showsIslandFeedback)
        settings.gap = 900
        #expect(settings.gapPoints == 32)
        #expect(WindowsSettings(store: store).gap == 32)
        store.set(-40, forKey: "windows.gap")
        #expect(WindowsSettings(store: store).gap == 0)
    }

    @Test("the change callback fires for every change to the profiles and only for them")
    func changeCallback() throws {
        let settings = WindowsSettings(store: InMemoryPreferences())
        var changes = 0
        settings.onProfilesChange = { changes += 1 }
        let profile = try #require(settings.addProfile(named: "A"))
        settings.renameProfile(profile.id, to: "B")
        settings.renameProfile(profile.id, to: "B")
        settings.gap = 4
        settings.deleteProfile(UUID())
        #expect(changes == 2)
    }
}

@MainActor
@Suite("Work profiles: preview and application")
struct WorkProfileEngineTests {
    let system = FakeWindowSystem(displays: [Displays.laptop(), Displays.external(at: CGPoint(x: 1440, y: 0))])
    let engine: WindowsEngine
    let permissions: FakePermissions

    init() {
        permissions = FakePermissions(system: system)
        engine = WindowsEngine(system: system, permissions: permissions)
    }

    private func profile(_ assignments: [ProfileAssignment]) -> WorkProfile {
        WorkProfile(name: "Développement", assignments: assignments)
    }

    @Test("the plan says what would move and where, and moves nothing")
    func plan() throws {
        system.launch(Fixture.editor, pid: 200)
        system.launch(Fixture.browser, pid: 300)
        let editor = system.addWindow(pid: 200, appKitFrame: CGRect(x: 100, y: 100, width: 700, height: 500))
        let browser = system.addWindow(pid: 300, appKitFrame: CGRect(x: 1440, y: 0, width: 1280, height: 1415))
        let plan = engine.plan(profile([
            ProfileAssignment(bundleID: Fixture.editor, placement: .layout(.leftHalf), display: .primary),
            ProfileAssignment(bundleID: Fixture.browser, placement: .layout(.leftHalf), display: .external),
            ProfileAssignment(bundleID: Fixture.mail, placement: .layout(.rightHalf), display: .external),
        ]))
        #expect(plan.steps.map(\.issue) == [nil, nil, .applicationNotRunning])
        #expect(plan.steps[0].frame == CGRect(x: 0, y: 70, width: 720, height: 805))
        #expect(plan.steps[0].window == editor.ref && !plan.steps[0].isAlreadyInPlace)
        #expect(plan.steps[1].isAlreadyInPlace)
        // An application that is not running can still be sketched when its display is known.
        #expect(plan.steps[2].frame == CGRect(x: 2720, y: 0, width: 1280, height: 1415))
        #expect(plan.readyCount == 2)
        #expect(plan.frames.count == 2)
        #expect(system.writes.isEmpty)
        #expect(system.appKitFrame(of: browser).minX == 1440)
    }

    @Test("applying places each application's window and reports line by line")
    func apply() {
        system.launch(Fixture.editor, pid: 200)
        system.launch(Fixture.browser, pid: 300)
        let editor = system.addWindow(pid: 200, appKitFrame: CGRect(x: 100, y: 100, width: 700, height: 500))
        let browser = system.addWindow(pid: 300, appKitFrame: CGRect(x: 300, y: 200, width: 700, height: 500))
        let report = engine.apply(profile([
            ProfileAssignment(bundleID: Fixture.editor, placement: .layout(.leftTwoThirds), display: .external),
            ProfileAssignment(bundleID: Fixture.browser, placement: .custom(UnitRect(x: 0.5, y: 0, width: 0.5, height: 1)), display: .primary),
        ]))
        #expect(report.results.map(\.outcome) == [.placed, .placed])
        #expect(report.actionResult == .success())
        #expect(report.eventOutcome == .placed)
        #expect(system.appKitFrame(of: editor) == CGRect(x: 1440, y: 0, width: 1707, height: 1415))
        #expect(system.appKitFrame(of: browser) == CGRect(x: 720, y: 70, width: 720, height: 805))
    }

    @Test("a partial failure is shown line by line and the action result says so")
    func partialFailure() {
        system.launch(Fixture.editor, pid: 200)
        system.launch(Fixture.browser, pid: 300)
        system.launch(Fixture.terminal, pid: 400)
        system.launch("com.example.video", pid: 500)
        system.launch("com.example.notes", pid: 600)
        system.launch("com.example.hidden", pid: 700, hidden: true)
        let editor = system.addWindow(pid: 200, appKitFrame: CGRect(x: 100, y: 100, width: 700, height: 500))
        let browser = system.addWindow(pid: 300, appKitFrame: CGRect(x: 100, y: 100, width: 700, height: 500))
        browser.minSize = CGSize(width: 1000, height: 300)
        let terminal = system.addWindow(pid: 400, appKitFrame: CGRect(x: 100, y: 100, width: 700, height: 500))
        terminal.isOnOtherSpace = true
        let video = system.addWindow(pid: 500, appKitFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        video.isFullScreen = true
        let notes = system.addWindow(pid: 600, appKitFrame: CGRect(x: 100, y: 100, width: 700, height: 500))
        notes.ignoresRequests = true
        system.addWindow(pid: 700, appKitFrame: CGRect(x: 100, y: 100, width: 700, height: 500))
        system.silent = []

        let report = engine.apply(profile([
            ProfileAssignment(bundleID: Fixture.editor, placement: .layout(.leftHalf), display: .primary),
            ProfileAssignment(bundleID: Fixture.browser, placement: .layout(.rightHalf), display: .primary),
            ProfileAssignment(bundleID: Fixture.terminal, placement: .layout(.maximise), display: .external),
            ProfileAssignment(bundleID: "com.example.video", placement: .layout(.maximise), display: .external),
            ProfileAssignment(bundleID: Fixture.mail, placement: .layout(.maximise), display: .external),
            ProfileAssignment(bundleID: "com.example.notes", placement: .layout(.bottomHalf), display: .primary),
            ProfileAssignment(bundleID: "com.example.hidden", placement: .layout(.maximise), display: .primary),
            ProfileAssignment(bundleID: Fixture.editor, placement: .layout(.maximise), display: .specific(uuid: "GONE"), fallback: .skip),
        ]))
        #expect(report.results.map(\.outcome) == [
            .placed,
            .constrained([.minimumWidth]),
            .failed(.otherSpace),
            .failed(.fullScreen),
            .failed(.applicationNotRunning),
            .failed(.refused),
            .failed(.applicationHidden),
            // The editor has one window and it is already taken by the first line.
            .failed(.otherSpace),
        ])
        #expect(report.placedCount == 1 && report.constrainedCount == 1 && report.failedCount == 6)
        #expect(report.isPartial)
        #expect(report.actionResult == .failed(message: "Some windows could not be placed"))
        #expect(report.eventOutcome == .failed)
        #expect(system.appKitFrame(of: editor) == CGRect(x: 0, y: 70, width: 720, height: 805))
        #expect(system.appKitFrame(of: browser) == CGRect(x: 440, y: 70, width: 1000, height: 805))
        #expect(system.writes(to: terminal).isEmpty && system.writes(to: video).isEmpty)
    }

    @Test("an absent display follows the rule of the assignment")
    func displayFallback() {
        system.displayList = [Displays.laptop()]
        system.launch(Fixture.editor, pid: 200)
        let first = system.addWindow(pid: 200, appKitFrame: CGRect(x: 100, y: 100, width: 700, height: 500))
        let skipped = engine.apply(profile([
            ProfileAssignment(bundleID: Fixture.editor, placement: .layout(.leftHalf), display: .external, fallback: .skip),
        ]))
        #expect(skipped.results.map(\.outcome) == [.failed(.displayMissing)])
        #expect(skipped.actionResult == .failed(message: "No window could be placed"))
        #expect(system.writes(to: first).isEmpty)

        let moved = engine.apply(profile([
            ProfileAssignment(bundleID: Fixture.editor, placement: .layout(.leftHalf), display: .external, fallback: .primary),
        ]))
        #expect(moved.results.map(\.outcome) == [.placed])
        #expect(system.appKitFrame(of: first) == CGRect(x: 0, y: 70, width: 720, height: 805))
    }

    @Test("applying never launches a missing application")
    func neverLaunches() {
        let before = system.applications
        let report = engine.apply(profile([
            ProfileAssignment(bundleID: Fixture.editor, placement: .layout(.leftHalf)),
            ProfileAssignment(bundleID: Fixture.mail, placement: .layout(.rightHalf)),
        ]))
        #expect(report.results.map(\.outcome) == [.failed(.applicationNotRunning), .failed(.applicationNotRunning)])
        #expect(report.actionResult == .unavailable(reason: "None of this profile's applications is running"))
        #expect(system.applications == before)
        #expect(system.calls.isEmpty, "nothing is activated, opened or messaged")
    }

    @Test("the permission revoked in the middle of a profile: what was placed stays, the rest is reported")
    func revokedMidProfile() {
        for (index, bundleID) in [Fixture.editor, Fixture.browser, Fixture.terminal].enumerated() {
            let pid = pid_t(200 + index * 100)
            system.launch(bundleID, pid: pid)
            system.addWindow(pid: pid, appKitFrame: CGRect(x: 100, y: 100, width: 700, height: 500))
        }
        let assignments = [
            ProfileAssignment(bundleID: Fixture.editor, placement: .layout(.leftHalf), display: .primary),
            ProfileAssignment(bundleID: Fixture.browser, placement: .layout(.rightHalf), display: .primary),
            ProfileAssignment(bundleID: Fixture.terminal, placement: .layout(.maximise), display: .external),
        ]
        // First line: windows, snapshot (plan), snapshot, size, position, frame = 6 calls.
        system.revokeAfterCalls = 6
        let report = engine.apply(profile(assignments))
        #expect(report.results.map(\.outcome) == [.placed, .failed(.permissionMissing), .failed(.permissionMissing)])
        #expect(report.actionResult == .failed(message: "The Accessibility permission was withdrawn before every window was placed"))
        #expect(system.writes.count == 2, "only the first window received anything")
        let afterRevocation = system.accessibilityCalls.count
        #expect(afterRevocation <= 7, "at most one refused message, then nothing")

        // Entirely without the permission.
        system.revokeAfterCalls = nil
        system.resetCalls()
        let refused = engine.apply(profile(assignments))
        #expect(refused.results.allSatisfy { $0.outcome == .failed(.permissionMissing) })
        #expect(refused.actionResult == .permissionRequired(.accessibility))
        #expect(system.accessibilityCalls.isEmpty)
    }

    @Test("one application that does not answer does not stop the others")
    func silentApplication() {
        system.launch(Fixture.editor, pid: 200)
        system.launch(Fixture.browser, pid: 300)
        system.addWindow(pid: 200, appKitFrame: CGRect(x: 100, y: 100, width: 700, height: 500))
        let browser = system.addWindow(pid: 300, appKitFrame: CGRect(x: 100, y: 100, width: 700, height: 500))
        system.silent = [200]
        let report = engine.apply(profile([
            ProfileAssignment(bundleID: Fixture.editor, placement: .layout(.leftHalf), display: .primary),
            ProfileAssignment(bundleID: Fixture.browser, placement: .layout(.rightHalf), display: .primary),
        ]))
        #expect(report.results.map(\.outcome) == [.failed(.notResponding), .placed])
        #expect(system.appKitFrame(of: browser).minX == 720)
        let toSilent = system.calls.filter {
            switch $0 {
            case .windows(200), .focusedWindow(200): true
            default: false
            }
        }
        #expect(toSilent.count == 1, "one timeout, not one per attribute")
    }

    @Test("two lines for the same application take two different windows")
    func twoWindows() {
        system.launch(Fixture.editor, pid: 200)
        let back = system.addWindow(pid: 200, appKitFrame: CGRect(x: 100, y: 100, width: 700, height: 500))
        let front = system.addWindow(pid: 200, appKitFrame: CGRect(x: 150, y: 150, width: 700, height: 500))
        let report = engine.apply(profile([
            ProfileAssignment(bundleID: Fixture.editor, placement: .layout(.leftHalf), display: .primary),
            ProfileAssignment(bundleID: Fixture.editor, placement: .layout(.rightHalf), display: .primary),
        ]))
        #expect(report.results.map(\.outcome) == [.placed, .placed])
        #expect(system.appKitFrame(of: front).minX == 0)
        #expect(system.appKitFrame(of: back).minX == 720)
    }

    @Test("a profile that names MONO never moves MONO")
    func ownApplication() {
        let own = system.addWindow(pid: system.ownPID, appKitFrame: CGRect(x: 100, y: 100, width: 700, height: 500))
        let report = engine.apply(profile([
            ProfileAssignment(bundleID: Fixture.monoBundleID, placement: .layout(.maximise), display: .primary),
        ]))
        #expect(report.results.map(\.outcome) == [.failed(.ownWindow)])
        #expect(system.accessibilityCalls.isEmpty)
        #expect(system.writes(to: own).isEmpty)
    }

    @Test("a whole profile is undone in one step")
    func undoProfile() {
        system.launch(Fixture.editor, pid: 200)
        system.launch(Fixture.browser, pid: 300)
        let editorStart = CGRect(x: 100, y: 100, width: 700, height: 500)
        let browserStart = CGRect(x: 300, y: 200, width: 640, height: 480)
        let editor = system.addWindow(pid: 200, appKitFrame: editorStart)
        let browser = system.addWindow(pid: 300, appKitFrame: browserStart)
        _ = engine.apply(profile([
            ProfileAssignment(bundleID: Fixture.editor, placement: .layout(.leftHalf), display: .primary),
            ProfileAssignment(bundleID: Fixture.browser, placement: .layout(.rightHalf), display: .primary),
        ]))
        #expect(engine.historyCounts.undoGroups == 1)
        #expect(engine.undoLastPlacement().outcome == .placed)
        #expect(system.appKitFrame(of: editor) == editorStart)
        #expect(system.appKitFrame(of: browser) == browserStart)
    }

    @Test("capturing an application's window gives a layout when it matches one, a custom rectangle otherwise")
    func capture() throws {
        system.launch(Fixture.editor, pid: 200)
        let window = system.addWindow(pid: 200, appKitFrame: CGRect(x: 0, y: 70, width: 720, height: 805))
        let named = try engine.capturePlacement(ofBundleID: Fixture.editor).get()
        #expect(named.placement == .layout(.leftHalf))
        #expect(named.display == .primary)

        // On the external display, at an arbitrary position.
        window.frame = system.arrangement.accessibilityRect(fromAppKit: CGRect(x: 1440 + 256, y: 141.5, width: 1024, height: 849))
        let custom = try engine.capturePlacement(ofBundleID: Fixture.editor).get()
        #expect(custom.display == .specific(uuid: "UUID-2"))
        guard case .custom(let rect) = custom.placement else {
            Issue.record("expected a custom rectangle")
            return
        }
        #expect(abs(rect.x - 0.1) < 0.001 && abs(rect.width - 0.4) < 0.001 && abs(rect.height - 0.6) < 0.001)
        #expect(system.writes.isEmpty, "capturing reads a frame and changes nothing")

        // Applying what was captured puts the window back exactly there.
        let frame = system.appKitFrame(of: window)
        window.frame = system.arrangement.accessibilityRect(fromAppKit: CGRect(x: 50, y: 90, width: 500, height: 400))
        let report = engine.apply(profile([
            ProfileAssignment(bundleID: Fixture.editor, placement: custom.placement, display: custom.display),
        ]))
        #expect(report.results.map(\.outcome) == [.placed])
        #expect(FrameComparison.same(system.appKitFrame(of: window), frame))
    }

    @Test("capturing fails with the reason when there is nothing to capture")
    func captureFailures() {
        #expect(throws: WindowsIssue.applicationNotRunning) { try engine.capturePlacement(ofBundleID: Fixture.editor).get() }
        system.launch(Fixture.editor, pid: 200)
        #expect(throws: WindowsIssue.otherSpace) { try engine.capturePlacement(ofBundleID: Fixture.editor).get() }
        system.trusted = false
        #expect(throws: WindowsIssue.permissionMissing) { try engine.capturePlacement(ofBundleID: Fixture.editor).get() }
        #expect(system.accessibilityCalls.count == 1)
    }

    @Test("the application just behind MONO is the one captured from MONO Control")
    func frontExternalApplication() {
        system.launch(Fixture.editor, pid: 200)
        system.launch(Fixture.browser, pid: 300)
        system.addWindow(pid: 200, appKitFrame: CGRect(x: 0, y: 70, width: 720, height: 805))
        system.addWindow(pid: 300, appKitFrame: CGRect(x: 100, y: 100, width: 700, height: 500))
        system.addWindow(pid: system.ownPID, appKitFrame: CGRect(x: 200, y: 200, width: 700, height: 500))
        system.frontmostPID = system.ownPID
        #expect(engine.frontExternalApplication()?.bundleID == Fixture.browser)
        system.frontmostPID = 200
        #expect(engine.frontExternalApplication()?.bundleID == Fixture.editor)
        #expect(engine.placeableApplications().compactMap(\.bundleID) == [Fixture.editor, Fixture.browser])
    }
}

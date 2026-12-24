// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import MonoCore
import Testing
@testable import MonoWindows

// QA, iteration 03, wave 2: what a damaged preferences file, an application
// that stopped answering, or an unexpected window does to MONO Windows.
// Evidence class: simulated (a fake window system, in-memory preferences).

@MainActor
@Suite("QA · Windows: stored profiles, damaged, edited by hand or written by another version")
struct WindowsStoredProfilesQATests {
    private func settings(json: String) -> WindowsSettings {
        let store = InMemoryPreferences()
        store.set(Data(json.utf8), forKey: "windows.profiles")
        return WindowsSettings(store: store)
    }

    private static let sameID = "7B0E7F64-1A0B-4B8B-9C9A-0D6C0D8A2A11"
    private static let lineID = "11111111-2222-4333-8444-555555555555"

    private static var twoProfilesWithOneIdentifier: String {
        """
        [
          {"id":"\(sameID)","name":"First","assignments":[
            {"id":"\(lineID)","bundleID":"com.example.editor","placement":{"layout":"leftHalf"}},
            {"id":"\(lineID)","bundleID":"com.example.browser","placement":{"layout":"rightHalf"}}
          ]},
          {"id":"\(sameID)","name":"Second","assignments":[]}
        ]
        """
    }

    @Test("QA3-53: two stored profiles with the same identifier are both kept, under different identifiers")
    func duplicateIdentifiers() {
        let profiles = settings(json: Self.twoProfilesWithOneIdentifier).profiles
        #expect(profiles.map(\.name) == ["First", "Second"])
        #expect(Set(profiles.map(\.id)).count == profiles.count, "one identifier per profile: actions and lists are keyed by it")
        let lines = profiles[0].assignments
        #expect(lines.map(\.bundleID) == ["com.example.editor", "com.example.browser"])
        #expect(Set(lines.map(\.id)).count == lines.count, "one identifier per line")
        // The first of each keeps the identifier it was stored with.
        #expect(profiles[0].id.uuidString == Self.sameID)
        #expect(lines[0].id.uuidString.lowercased() == Self.lineID)
    }

    @Test("QA3-53: the module starts on such preferences, with one action per profile, and stops cleanly")
    func moduleStartsOnDuplicateIdentifiers() async throws {
        let store = InMemoryPreferences()
        store.set(Data(Self.twoProfilesWithOneIdentifier.utf8), forKey: "windows.profiles")
        let settings = WindowsSettings(store: store)
        let system = FakeWindowSystem()
        let permissions = FakePermissions(system: system)
        let handle = WindowsHandle(settings: settings, permissions: permissions) {}
        let module = WindowsModule(settings: settings, handle: handle) {
            WindowsEnvironment(
                system: system,
                makePanel: { RecordingPanel() },
                makeOverlay: { RecordingOverlay() },
                openAccessibilitySettings: {},
                applicationName: { _ in nil }
            )
        }
        let actions = ModuleActionRegistry()
        let context = ModuleContext(
            moduleID: .windows, preferences: store, permissions: permissions, shortcuts: FakeShortcuts(),
            events: ModuleEventBus(), activities: ActivityArbiter(), actions: actions,
            focus: KeyboardFocusArbiter(), scope: ModuleScope()
        )
        try await module.start(context: context)
        let profileActions = actions.actions.filter { $0.id.hasPrefix(WorkProfile.actionPrefix) }
        #expect(profileActions.count == 2)
        #expect(Set(profileActions.map(\.title)) == ["First", "Second"])
        await module.stop()
        #expect(actions.actions.isEmpty)
    }

    @Test("QA3-58: one unreadable profile does not hide the others")
    func oneDamagedProfile() {
        let json = """
        [
          {"id":"7B0E7F64-1A0B-4B8B-9C9A-0D6C0D8A2A11","name":"Kept","assignments":[]},
          {"id":"not a uuid","name":42},
          "a string where a profile should be",
          {"id":"8C1F8075-2B1C-4C9C-8DAB-1E7D1E9B3B22","name":"Also kept","assignments":[]}
        ]
        """
        #expect(settings(json: json).profiles.map(\.name) == ["Kept", "Also kept"])
    }

    @Test("QA3-58: one unreadable line does not hide the profile or its other lines")
    func oneDamagedLine() {
        let json = """
        [{"id":"7B0E7F64-1A0B-4B8B-9C9A-0D6C0D8A2A11","name":"Work","assignments":[
          {"bundleID":"com.example.editor","placement":{"layout":"leftHalf"}},
          {"placement":{"layout":"rightHalf"}},
          {"bundleID":17},
          {"bundleID":"com.example.browser","placement":{"rect":{"x":0.5,"y":0,"width":0.5,"height":1}}}
        ]}]
        """
        let profiles = settings(json: json).profiles
        #expect(profiles.count == 1)
        #expect(profiles.first?.assignments.map(\.bundleID) == ["com.example.editor", "com.example.browser"])
    }

    @Test("a profile without its list of lines is an empty profile, not a lost one")
    func missingAssignments() {
        let json = #"[{"id":"7B0E7F64-1A0B-4B8B-9C9A-0D6C0D8A2A11","name":"Bare"}]"#
        let profiles = settings(json: json).profiles
        #expect(profiles.map(\.name) == ["Bare"])
        #expect(profiles.first?.assignments.isEmpty == true)
    }

    @Test("values of another version: unknown keys are ignored, unknown displays and rules fall back, numbers are bounded")
    func otherVersion() {
        let json = """
        [{"id":"7B0E7F64-1A0B-4B8B-9C9A-0D6C0D8A2A11","name":"Future","schema":9,"icon":"star","assignments":[
          {"bundleID":"com.example.editor","placement":{"layout":"leftHalf","animated":true},"display":"hologram","fallback":"teleport","space":3},
          {"bundleID":"com.example.browser","placement":{"rect":{"x":-4,"y":9,"width":1e9,"height":0}}}
        ]}]
        """
        let lines = settings(json: json).profiles.first?.assignments ?? []
        #expect(lines.count == 2)
        #expect(lines.first?.placement == .layout(.leftHalf))
        #expect(lines.first?.display == .current)
        #expect(lines.first?.fallback == .current)
        guard case .custom(let rect)? = lines.last?.placement else {
            Issue.record("the custom rectangle was not read")
            return
        }
        #expect(rect.x >= 0 && rect.y >= 0 && rect.x + rect.width <= 1.000001 && rect.y + rect.height <= 1.000001)
        #expect(rect.width >= UnitRect.minimumSide && rect.height >= UnitRect.minimumSide)
    }

    @Test("values of the wrong type for the gap and the switch read as the defaults")
    func wrongTypes() {
        let store = InMemoryPreferences()
        store.set("a lot", forKey: "windows.gap")
        store.set("yes", forKey: "windows.showsIslandFeedback")
        store.set("[]", forKey: "windows.profiles")
        let settings = WindowsSettings(store: store)
        #expect(settings.gap == 0)
        #expect(settings.showsIslandFeedback)
        #expect(settings.profiles.isEmpty)
        for stored in [Int.max, Int.min, -1, 33, 1_000_000] {
            store.set(stored, forKey: "windows.gap")
            let gap = WindowsSettings(store: store).gapPoints
            #expect(gap >= 0 && gap <= WindowLayoutGeometry.maximumGap)
        }
    }

    @Test("reading damaged profiles writes nothing: what was stored is still there until the user changes a profile")
    func readingDoesNotRewrite() {
        let store = InMemoryPreferences()
        let original = Data(#"{"profiles":"from a version that stores a dictionary"}"#.utf8)
        store.set(original, forKey: "windows.profiles")
        let settings = WindowsSettings(store: store)
        #expect(settings.profiles.isEmpty)
        _ = settings.gapPoints
        settings.gap = 8
        #expect(store.data(forKey: "windows.profiles") == original)
    }
}

@MainActor
@Suite("QA · Windows engine: an application that does not answer is asked once per request")
struct WindowsUnansweredQATests {
    let system = FakeWindowSystem(displays: [Displays.laptop()])
    let engine: WindowsEngine

    init() {
        engine = WindowsEngine(system: system, permissions: FakePermissions(system: system))
    }

    private func line(_ bundleID: String, _ layout: WindowLayout) -> ProfileAssignment {
        ProfileAssignment(bundleID: bundleID, placement: .layout(layout), display: .primary)
    }

    @Test("QA3-56: a profile with four lines for a hung application costs one unanswered message in the preview, and one when applied")
    func profileWithAHungApplication() {
        system.launch(Fixture.editor, pid: 200)
        system.launch(Fixture.browser, pid: 300)
        for offset in 0..<4 {
            system.addWindow(pid: 200, appKitFrame: CGRect(x: 100 + offset * 20, y: 100, width: 700, height: 500))
        }
        let browser = system.addWindow(pid: 300, appKitFrame: CGRect(x: 100, y: 100, width: 700, height: 500))
        system.silent = [200]
        let profile = WorkProfile(name: "Four and one", assignments: [
            line(Fixture.editor, .topLeft), line(Fixture.editor, .topRight),
            line(Fixture.browser, .rightHalf),
            line(Fixture.editor, .bottomLeft), line(Fixture.editor, .bottomRight),
        ])

        let plan = engine.plan(profile)
        #expect(plan.steps.map(\.issue) == [.notResponding, .notResponding, nil, .notResponding, .notResponding])
        #expect(messages(to: 200) == 1, "each unanswered message blocks MONO for the whole timeout")

        system.resetCalls()
        let report = engine.apply(profile)
        #expect(report.results.map(\.outcome) == [
            .failed(.notResponding), .failed(.notResponding), .placed, .failed(.notResponding), .failed(.notResponding),
        ])
        #expect(messages(to: 200) == 1)
        #expect(system.appKitFrame(of: browser).minX == 720)
    }

    @Test("QA3-56: the next request asks again: an application that woke up is placed")
    func silenceIsNotRemembered() {
        system.launch(Fixture.editor, pid: 200)
        let window = system.addWindow(pid: 200, appKitFrame: CGRect(x: 100, y: 100, width: 700, height: 500))
        let profile = WorkProfile(name: "One", assignments: [line(Fixture.editor, .leftHalf)])
        system.silent = [200]
        #expect(engine.apply(profile).results.map(\.outcome) == [.failed(.notResponding)])
        system.silent = []
        #expect(engine.apply(profile).results.map(\.outcome) == [.placed])
        #expect(system.appKitFrame(of: window).width == 720)
    }

    @Test("QA3-56: undoing a profile whose application hangs meanwhile stops at the first unanswered message for that application")
    func undoWithAHungApplication() {
        system.launch(Fixture.editor, pid: 200)
        system.launch(Fixture.browser, pid: 300)
        let first = CGRect(x: 100, y: 100, width: 700, height: 500)
        let second = CGRect(x: 140, y: 140, width: 700, height: 500)
        let third = CGRect(x: 180, y: 180, width: 700, height: 500)
        system.addWindow(pid: 200, appKitFrame: first)
        system.addWindow(pid: 200, appKitFrame: second)
        system.addWindow(pid: 200, appKitFrame: third)
        let browserStart = CGRect(x: 300, y: 200, width: 640, height: 480)
        let browser = system.addWindow(pid: 300, appKitFrame: browserStart)
        let report = engine.apply(WorkProfile(name: "Three and one", assignments: [
            line(Fixture.editor, .topLeft), line(Fixture.editor, .topRight), line(Fixture.editor, .bottomLeft),
            line(Fixture.browser, .rightHalf),
        ]))
        #expect(report.failedCount == 0)

        system.silent = [200]
        system.resetCalls()
        let undone = engine.undoLastPlacement()
        #expect(undone.outcome == .failed(.notResponding))
        #expect(messages(to: 200) <= 2, "one while the history is checked, one when the first window is undone")
        // The application that answers is undone all the same.
        #expect(system.appKitFrame(of: browser) == browserStart)
    }

    /// Messages sent to the windows or the application element of `pid`.
    private func messages(to pid: pid_t) -> Int {
        let ids = Set(system.windows.filter { $0.pid == pid }.map(\.id))
        return system.accessibilityCalls.filter { call in
            switch call {
            case .focusedWindow(let target), .windows(let target): target == pid
            case .snapshot(let id), .frame(let id), .setPosition(let id, _), .setSize(let id, _): ids.contains(id)
            case .activate: false
            }
        }.count
    }
}

@MainActor
@Suite("QA · Windows engine: what is never a target")
struct WindowsTargetQATests {
    let system = FakeWindowSystem(displays: [Displays.laptop()])
    let engine: WindowsEngine

    init() {
        engine = WindowsEngine(system: system, permissions: FakePermissions(system: system))
    }

    @Test("a sheet or a system dialog in front is not placed, and the window under it is not placed in its stead")
    func sheetInFront() {
        let document = system.frontWindow()
        let before = document.frame
        let sheet = system.addWindow(pid: 200, appKitFrame: CGRect(x: 300, y: 300, width: 400, height: 200))
        sheet.kind = .notPlaceable
        system.resetCalls()
        let report = engine.placeFrontWindow(.leftHalf)
        #expect(report.outcome == .failed(.notAWindow))
        #expect(!report.reachedWindow)
        #expect(system.writes.isEmpty)
        #expect(document.frame == before)
    }

    @Test("another process carrying MONO's bundle identifier is MONO: never placed, by a shortcut, a captured target or a profile")
    func secondProcessOfMono() {
        // The fake already runs MONO itself as process 1.
        system.launch(Fixture.monoBundleID, pid: 777)
        system.frontmostPID = 777
        let window = system.addWindow(pid: 777, appKitFrame: CGRect(x: 200, y: 200, width: 600, height: 400))
        let before = window.frame

        #expect(engine.placeFrontWindow(.leftHalf).outcome == .failed(.ownWindow))
        let target = WindowTarget(
            window: window.ref, application: WindowApplication(pid: 777, bundleID: Fixture.monoBundleID),
            frame: system.appKitFrame(of: window)
        )
        #expect(engine.place(.layout(.maximise), on: target).outcome == .failed(.ownWindow))
        let report = engine.apply(WorkProfile(name: "Self", assignments: [
            ProfileAssignment(bundleID: Fixture.monoBundleID, placement: .layout(.leftHalf)),
        ]))
        #expect(report.results.map(\.outcome) == [.failed(.ownWindow)])
        #expect(system.writes.isEmpty)
        #expect(window.frame == before)
    }

    @Test("a hidden application, a minimised window and a full-screen window are left alone by a profile, each with its reason")
    func profileObstacles() {
        system.launch(Fixture.editor, pid: 200, hidden: true)
        system.launch(Fixture.browser, pid: 300)
        system.launch(Fixture.terminal, pid: 400)
        system.addWindow(pid: 200, appKitFrame: CGRect(x: 100, y: 100, width: 700, height: 500))
        let minimised = system.addWindow(pid: 300, appKitFrame: CGRect(x: 100, y: 100, width: 700, height: 500))
        minimised.isMinimised = true
        let fullScreen = system.addWindow(pid: 400, appKitFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        fullScreen.isFullScreen = true
        let report = engine.apply(WorkProfile(name: "Obstacles", assignments: [
            ProfileAssignment(bundleID: Fixture.editor, placement: .layout(.leftHalf)),
            ProfileAssignment(bundleID: Fixture.browser, placement: .layout(.leftHalf)),
            ProfileAssignment(bundleID: Fixture.terminal, placement: .layout(.leftHalf)),
            ProfileAssignment(bundleID: Fixture.mail, placement: .layout(.leftHalf)),
        ]))
        #expect(report.results.map(\.outcome) == [
            .failed(.applicationHidden), .failed(.minimised), .failed(.fullScreen), .failed(.applicationNotRunning),
        ])
        #expect(system.writes.isEmpty)
        #expect(report.actionResult == .failed(message: "No window could be placed"))
    }

    @Test("undo after the user moved the window by hand goes back to where MONO found it, and never invents a position")
    func undoAfterAHandMove() {
        let start = CGRect(x: 200, y: 200, width: 800, height: 500)
        let window = system.frontWindow(appKitFrame: start)
        #expect(engine.placeFrontWindow(.leftHalf).outcome == .placed)
        // The user drags the window elsewhere.
        window.frame.origin = CGPoint(x: 333, y: 444)
        #expect(engine.undoLastPlacement().outcome == .placed)
        #expect(system.appKitFrame(of: window) == start)
        #expect(engine.undoLastPlacement().outcome == .failed(.nothingToUndo))
    }

    @Test("undo and restore after every display but one is unplugged keep the window on a display that exists")
    func undoAcrossADisplayChange() {
        system.displayList = [Displays.laptop(), Displays.external(at: CGPoint(x: 1440, y: 0))]
        let start = CGRect(x: 2000, y: 300, width: 900, height: 600)
        let window = system.frontWindow(appKitFrame: start)
        #expect(engine.placeFrontWindow(.leftHalf).outcome == .placed)
        #expect(system.appKitFrame(of: window).minX == 1440)
        system.displayList = [Displays.laptop()]
        // As macOS does: the window is brought onto the remaining display.
        window.frame.origin = CGPoint(x: 100, y: 100)
        let undone = engine.undoLastPlacement()
        #expect(undone.outcome.isPlacedOrConstrained)
        #expect(Displays.laptop().usableArea.encloses(system.appKitFrame(of: window)))
    }
}

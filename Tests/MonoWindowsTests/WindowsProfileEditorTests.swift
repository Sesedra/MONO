// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import MonoCore
import Testing
@testable import MonoWindows

@MainActor
@Suite("Work profiles: the editor")
struct WindowsProfileEditorTests {
    private func makeEditor(_ rig: WindowsRig) -> WindowsProfileEditorModel {
        WindowsProfileEditorModel(settings: rig.settings, windows: rig.handle) { Fixture.names[$0] }
    }

    private func runningRig() async throws -> WindowsRig {
        let rig = WindowsRig(system: FakeWindowSystem(displays: [Displays.laptop(), Displays.external(at: CGPoint(x: 1440, y: 0))]))
        rig.system.launch(Fixture.editor, pid: 200)
        rig.system.launch(Fixture.browser, pid: 300)
        rig.system.launch("com.example.agent", pid: 900, regular: false)
        rig.system.addWindow(pid: 200, appKitFrame: CGRect(x: 0, y: 70, width: 720, height: 805))
        rig.system.addWindow(pid: 300, appKitFrame: CGRect(x: 1700, y: 200, width: 1000, height: 700))
        // MONO Control is in front, as it is when the editor is used.
        rig.system.addWindow(pid: rig.system.ownPID, appKitFrame: CGRect(x: 300, y: 150, width: 800, height: 600))
        rig.system.frontmostPID = rig.system.ownPID
        try await rig.start()
        return rig
    }

    @Test("create, rename and delete go through the settings and persist")
    func profiles() async throws {
        let rig = try await runningRig()
        let editor = makeEditor(rig)
        let id = try #require(editor.createProfile(named: "Recherche"))
        editor.rename(id, to: " Veille ")
        #expect(WindowsSettings(store: rig.preferences).profile(id)?.name == "Veille")
        #expect(rig.actions.action(WorkProfile.actionID(for: id))?.title == "Veille")
        editor.delete(id)
        #expect(editor.profiles.isEmpty)
        #expect(rig.actions.action(WorkProfile.actionID(for: id)) == nil)
    }

    @Test("the application menu lists running regular applications that are not in the profile, never MONO")
    func addableApplications() async throws {
        let rig = try await runningRig()
        let editor = makeEditor(rig)
        let id = try #require(editor.createProfile(named: "A"))
        #expect(editor.addableApplications(for: id).map(\.name) == ["Éditeur Exemple", "Navigateur Exemple"])
        editor.addApplication(Fixture.editor, to: id)
        #expect(editor.addableApplications(for: id).map(\.bundleID) == [Fixture.browser])
        #expect(rig.settings.profile(id)?.assignments.first?.placement == .layout(.maximise))
        #expect(editor.name(for: "com.example.unknown") == "com.example.unknown")
    }

    @Test("layout, display and fallback of a line are edited in place")
    func editAssignment() async throws {
        let rig = try await runningRig()
        let editor = makeEditor(rig)
        let id = try #require(editor.createProfile(named: "A"))
        editor.addApplication(Fixture.editor, to: id)
        let line = try #require(rig.settings.profile(id)?.assignments.first)
        editor.setLayout(.topRight, for: line.id, in: id)
        editor.setDisplay(.specific(uuid: "UUID-2"), for: line.id, in: id)
        editor.setFallback(.skip, for: line.id, in: id)
        let stored = try #require(WindowsSettings(store: rig.preferences).profile(id)?.assignments.first)
        #expect(stored.placement == .layout(.topRight))
        #expect(stored.display == .specific(uuid: "UUID-2") && stored.fallback == .skip)
        editor.remove(line.id, from: id)
        #expect(rig.settings.profile(id)?.assignments.isEmpty == true)
        #expect(editor.needsFallback(.external) && editor.needsFallback(.specific(uuid: "x")) && editor.needsFallback(.builtIn))
        #expect(!editor.needsFallback(.current) && !editor.needsFallback(.primary))
    }

    @Test("display choices: the roles, the displays attached by name, and a stored one that is gone")
    func displayChoices() async throws {
        let rig = try await runningRig()
        let editor = makeEditor(rig)
        let attached = editor.displayChoices(selected: .current)
        #expect(attached.map(\.reference) == [.current, .primary, .builtIn, .external, .specific(uuid: "UUID-1"), .specific(uuid: "UUID-2")])
        #expect(attached.last?.title == "Display 2" && attached.last?.isLocalised == false)
        let gone = editor.displayChoices(selected: .specific(uuid: "UNPLUGGED"))
        #expect(gone.last?.reference == .specific(uuid: "UNPLUGGED"))
        #expect(gone.last?.title == "A display that is not connected")
    }

    @Test("capturing the front window adds the application behind MONO, where its window is; nothing moves")
    func captureFrontWindow() async throws {
        let rig = try await runningRig()
        let editor = makeEditor(rig)
        let id = try #require(editor.createProfile(named: "A"))
        editor.captureFrontWindow(into: id)
        // Front to back: MONO Control, the browser, the editor.
        let line = try #require(rig.settings.profile(id)?.assignments.first)
        #expect(line.bundleID == Fixture.browser)
        #expect(line.display == .specific(uuid: "UUID-2"))
        guard case .custom = line.placement else {
            Issue.record("a window at an arbitrary position is stored as a custom rectangle")
            return
        }
        #expect(editor.notice == .init(profileID: id, message: "Current position recorded", isProblem: false))
        #expect(rig.system.writes.isEmpty)

        // Capturing again updates the line instead of adding a second one.
        editor.captureFrontWindow(into: id)
        #expect(rig.settings.profile(id)?.assignments.count == 1)
    }

    @Test("\"use current position\" records a named layout when the window matches one")
    func useCurrentPosition() async throws {
        let rig = try await runningRig()
        let editor = makeEditor(rig)
        let id = try #require(editor.createProfile(named: "A"))
        editor.addApplication(Fixture.editor, to: id)
        let line = try #require(rig.settings.profile(id)?.assignments.first)
        editor.useCurrentPosition(for: line.id, in: id)
        let stored = try #require(rig.settings.profile(id)?.assignments.first)
        #expect(stored.placement == .layout(.leftHalf) && stored.display == .primary)
        #expect(rig.system.writes.isEmpty)
    }

    @Test("a capture that cannot happen says why")
    func captureFailures() async throws {
        let rig = try await runningRig()
        let editor = makeEditor(rig)
        let id = try #require(editor.createProfile(named: "A"))
        editor.addApplication(Fixture.mail, to: id)
        let line = try #require(rig.settings.profile(id)?.assignments.first)
        editor.useCurrentPosition(for: line.id, in: id)
        #expect(editor.notice == .init(profileID: id, message: "The application is not running", isProblem: true))

        rig.system.trusted = false
        editor.captureFrontWindow(into: id)
        #expect(editor.notice?.message == "MONO needs the Accessibility permission to move windows")
        #expect(rig.permissions.requests.isEmpty, "a capture never asks for the permission")
        #expect(rig.settings.profile(id)?.assignments.count == 1)
        editor.clearNotice()
        #expect(editor.notice == nil)
    }

    @Test("preview opens the confirmation; applying there is the only way anything moves")
    func preview() async throws {
        let rig = try await runningRig()
        let editor = makeEditor(rig)
        let id = try #require(editor.createProfile(named: "A"))
        #expect(!editor.canPreview(id), "nothing to preview in an empty profile")
        editor.addApplication(Fixture.editor, to: id)
        #expect(editor.canPreview(id))

        let task = Task { await editor.preview(id) }
        for _ in 0..<200 where rig.panel.profile == nil { try await Task.sleep(for: .milliseconds(2)) }
        #expect(editor.runningProfileID == id)
        #expect(!editor.canPreview(id), "one preview at a time")
        #expect(rig.system.writes.isEmpty)
        rig.panel.press(.cancel)
        await task.value
        #expect(editor.runningProfileID == nil)
        #expect(rig.system.writes.isEmpty)
    }

    @Test("with the module off the editor still edits, and says what needs Windows to be on")
    func moduleOff() async throws {
        let rig = WindowsRig()
        let editor = makeEditor(rig)
        let id = try #require(editor.createProfile(named: "A"))
        editor.addApplication(Fixture.editor, to: id)
        #expect(!editor.isRunning && !editor.canPreview(id))
        #expect(editor.addableApplications(for: id).isEmpty)
        #expect(editor.displayChoices(selected: .current).count == 4)
        editor.captureFrontWindow(into: id)
        #expect(editor.notice?.isProblem == true)
        await editor.preview(id)
        #expect(rig.panelsMade == 0)
    }
}

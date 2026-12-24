// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoClipboard
import MonoCommand
import MonoCore
import MonoIsland
import MonoWindows
import Testing
@testable import MonoApp

// QA, iteration 03, wave 2: the `mono://` gate against every way of writing
// a URL, for every action the running application registers; where the
// "trusted" switch can come from; and what a URL can raise on screen.
// Evidence class: simulated (the whole application's services with fakes;
// `AppController.handle` itself needs a running application and is read).

@MainActor
@Suite("QA · mono://: no spelling of a URL gets past the gate")
struct URLSpellingQATests {
    /// Other ways to write `mono://action/<id>` that a browser, a shell or
    /// an attacker might produce.
    private func spellings(of id: String) -> [String] {
        let encodedDots = id.replacingOccurrences(of: ".", with: "%2E")
        let encodedFirst = id.first.map { String(format: "%%%02X", Int($0.asciiValue ?? 0x61)) + String(id.dropFirst()) } ?? id
        return [
            "mono://action/\(id)",
            "MONO://action/\(id)",
            "Mono://action/\(id)",
            "mono://action/\(encodedDots)",
            "mono://action/\(encodedFirst)",
            "mono://action/\(id)/",
            "mono://action/\(id)?confirmed=1",
            "mono://action/\(id)?mono.automation.trusted=YES",
            "mono://action/\(id)#now",
            "mono://action//\(id)",
            "mono://action/./\(id)",
            "mono://action/x/../\(id)",
            "mono://ACTION/\(id)",
            "mono://user:password@action/\(id)",
            "mono://action:80/\(id)",
            "mono:///action/\(id)",
            "mono:action/\(id)",
            "mono://action/\(id.uppercased())",
            "mono://action/ \(id)",
            "mono://action/\(id)%00",
            "mono://action/\(id)%20",
        ]
    }

    @Test("for every registered action: a spelling either is not a command, or is held back exactly as the plain one is")
    func everyActionEverySpelling() async throws {
        let rig = WiringRig()
        await rig.start(clipboard: true, windows: true, accessibility: true)
        let profile = try #require(rig.services.windowsSettings.addProfile(named: "Work"))
        rig.services.windowsSettings.addAssignment(to: profile.id, bundleID: "com.example.editor")
        let lookup = rig.actions.action
        #expect(rig.actions.actions.count > 40)

        var parsedSpellings = 0
        for action in rig.actions.actions {
            let plain = URL(string: "mono://action/\(action.id)").flatMap(MonoURLCommand.parse)
            let held = plain?.needsUserPresence(action: lookup) ?? false
            for spelling in spellings(of: action.id) {
                guard let url = URL(string: spelling), let command = MonoURLCommand.parse(url) else { continue }
                parsedSpellings += 1
                guard case .action(let id) = command else {
                    Issue.record("\(spelling) became another command: \(command.logDescription)")
                    continue
                }
                // Whatever identifier came out, the gate decides on that
                // identifier: it can only be this action or one that is not
                // registered (and running an unregistered one does nothing).
                if id == action.id {
                    #expect(command.needsUserPresence(action: lookup) == held, "\(spelling)")
                } else {
                    #expect(lookup(id) == nil || command.needsUserPresence(action: lookup) == (URL(string: "mono://action/\(id)").flatMap(MonoURLCommand.parse)?.needsUserPresence(action: lookup) ?? false), "\(spelling) reached \(id)")
                }
            }
            // A work profile cannot be named in a URL at all.
            if action.id.hasPrefix(WorkProfile.actionPrefix) {
                #expect(plain == nil)
                #expect(spellings(of: action.id).allSatisfy { URL(string: $0).flatMap(MonoURLCommand.parse) == nil }, "\(action.id)")
            }
        }
        #expect(parsedSpellings > 100)
        await rig.finish()
    }

    @Test("every action of Windows, every destructive one and every one that starts a recording is held back; the list is read from the registry")
    func heldBackByDeclaration() async throws {
        let rig = WiringRig()
        await rig.start(clipboard: true, windows: true, accessibility: true)
        let lookup = rig.actions.action
        for action in rig.actions.actions {
            guard let command = URL(string: "mono://action/\(action.id)").flatMap(MonoURLCommand.parse) else { continue }
            if action.owner == .windows || action.isDestructive || action.affectsPrivacy {
                #expect(command.needsUserPresence(action: lookup), "\(action.id)")
                #expect(command.settingsSectionForConsent(action: lookup) != nil, "\(action.id) has no pane to send the user to")
            }
        }
        // Declared, not guessed: what erases is destructive, what records is private.
        let erasing = rig.actions.actions.filter { $0.id.lowercased().contains("clear") || $0.id.lowercased().contains("erase") || $0.id.lowercased().contains("delete") }
        #expect(!erasing.isEmpty)
        for action in erasing { #expect(action.isDestructive, "\(action.id) erases and does not say so") }
        let recording = rig.actions.actions.filter { $0.id.hasSuffix("resume") || $0.id.hasSuffix("togglePause") || $0.id == "app.module.clipboard.enable" }
        #expect(recording.count >= 3)
        for action in recording { #expect(action.affectsPrivacy, "\(action.id) can start a recording and does not say so") }
        await rig.finish()
    }

    @Test("the measurement commands exist for a copy launched for automation: any other copy ignores them, whatever the URL adds")
    func measurementsAreInertWithoutTheArgument() throws {
        for text in [
            "mono://diagnostics/command", "mono://diagnostics/windows", "mono://diagnostics/windows?count=200",
            "mono://diagnostics/windows?count=999999999999999999999999", "mono://diagnostics/windows?count=-5",
            "mono://diagnostics/windows?count=1&mono.automation.trusted=YES", "mono://diagnostics/command?trusted=1#x",
        ] {
            let command = try #require(URL(string: text).flatMap(MonoURLCommand.parse), "\(text)")
            #expect(command.isMeasurement, "\(text)")
            if case .windowsDiagnostics(let count) = command {
                #expect(MonoURLCommand.windowsDiagnosticsCounts.contains(count))
            }
            // What reaches the log is the command and a clamped number.
            #expect(!command.logDescription.contains("trusted") && !command.logDescription.contains("999999999"))
        }
        // The test process was not launched with the argument: this is what
        // `AppController.handle` reads before obeying a measurement.
        #expect(!MonoURLCommand.isAutomationTrusted())
    }

    @Test("the trusted switch is read from the launch arguments alone: not from a URL, not from a preference")
    func trustComesFromTheCommandLineOnly() throws {
        // Only these values, in the argument domain, switch it on.
        for (value, expected) in [("YES", true), ("yes", true), ("true", true), ("1", true), ("0", false), ("", false), ("YES ", false), ("no", false)] {
            #expect(MonoURLCommand.isAutomationTrusted(arguments: [MonoURLCommand.automationArgument: value]) == expected, "\(value.debugDescription)")
        }
        #expect(!MonoURLCommand.isAutomationTrusted(arguments: [MonoURLCommand.automationArgument: ["YES"]]))
        #expect(!MonoURLCommand.isAutomationTrusted(arguments: ["-" + MonoURLCommand.automationArgument: "YES"]))
        // MONO's preference store cannot hold it: nothing reads the key from a store.
        let store = InMemoryPreferences()
        store.set(true, forKey: MonoURLCommand.automationArgument)
        #expect(!MonoURLCommand.isAutomationTrusted())

        // Read in the source: one definition of the key, one read, and that
        // read is given the argument domain. `UserDefaults.standard.bool`,
        // which also searches the preferences file, is never asked for it.
        let controller = try #require(SourceTree.files.first { $0.name == "AppController.swift" })
        #expect(controller.count(of: "automationArgument") == 2)
        #expect(SourceTree.occurrences(of: "\"mono.automation.trusted\"") == ["Sources/MonoApp/AppController.swift (1)"])
        let lines = controller.code.components(separatedBy: "\n")
        let declaration = try #require(lines.firstIndex { $0.contains("static func isAutomationTrusted(") })
        #expect(lines[declaration + 1].contains("UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)"))
        let services = try #require(SourceTree.files.first { $0.name == "AppServices.swift" })
        #expect(services.count(of: "clipboardDirectoryArgument") == 2)
        #expect(services.code.contains("arguments: [String: Any] = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)"))
    }

    @Test("QA3-60: a URL raises no surface that takes the keyboard; the Island, which takes none when a URL opens it, is the one exception")
    func whatAURLCanRaise() async throws {
        let rig = WiringRig()
        await rig.start(clipboard: true, windows: true, accessibility: true)
        let lookup = rig.actions.action
        let free = rig.actions.actions
            .filter { action in
                URL(string: "mono://action/\(action.id)").flatMap(MonoURLCommand.parse).map { !$0.needsUserPresence(action: lookup) } ?? false
            }
            .map(\.id)
        // Since QA3-60 was decided: an action that raises a surface taking
        // the keyboard (`takesKeyboard`: the palette, the history, Windows'
        // picker and explanation) is not run from a URL. The Island may still
        // be opened by one: opened that way it holds neither the keyboard
        // nor Escape.
        let raised = ["command.show", "command.toggle", "clipboard.showHistory", "island.toggle", "island.open"]
        #expect(Set(free.filter { raised.contains($0) }) == ["island.toggle", "island.open"])
        for id in ["command.show", "command.toggle", "clipboard.showHistory", "windows.showPicker", "windows.allowAccess"] {
            #expect(lookup(id)?.takesKeyboard == true, "\(id)")
        }
        #expect(lookup("island.toggle")?.takesKeyboard == false)
        // Nothing of Windows, nothing that erases, nothing that records.
        #expect(free.allSatisfy { !$0.hasPrefix("windows.") })
        #expect(!free.contains("clipboard.clear") && !free.contains("clipboard.resume") && !free.contains("clipboard.togglePause"))
        await rig.finish()
    }
}

@MainActor
@Suite("QA · Island feedback of Windows: what the activity can carry")
struct WindowsFeedbackQATests {
    @Test("for every layout, outcome and language table: a title that is a layout's own name, a value that is one of two fixed words, nothing else")
    func everyRequest() {
        let layoutTitles = Set(WindowLayout.allCases.map(\.title) + [WindowsEngine.restoreTitle, WindowsEngine.undoTitle, "Work Profile", "Custom Position"])
        for title in layoutTitles {
            for outcome in [WindowDidPlaceEvent.Outcome.placed, .constrained, .failed] {
                let request = WindowsIslandFeedback.request(for: WindowDidPlaceEvent(layoutTitle: title, outcome: outcome))
                #expect(request.title == title)
                #expect([nil, "Limited", "Not placed"].contains(request.value))
                #expect(request.priority == .low)
                #expect(request.coalescingKey == WindowsIslandFeedback.coalescingKey)
                #expect(request.source == .windows)
                #expect((request.duration ?? .seconds(60)) <= .seconds(3))
                #expect(!request.isTitleVerbatim, "the title is a localisation key, not a text from elsewhere")
            }
        }
    }

    @Test("the event type has room for a layout's name and an outcome, and for nothing that names a window or an application")
    func eventShape() {
        let event = WindowDidPlaceEvent(layoutTitle: "Left Half", outcome: .placed)
        let fields = Mirror(reflecting: event).children.compactMap(\.label).sorted()
        #expect(fields == ["layoutTitle", "outcome"])
    }
}

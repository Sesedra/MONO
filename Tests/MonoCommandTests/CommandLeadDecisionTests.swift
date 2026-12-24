// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Testing
@testable import MonoCommand

// Decisions taken by the lead on rows of the private register that the QA
// agent left open for a decision: QA3-63 (a file that runs when opened) and
// the second half of QA3-75 (keys on a notice).

@Suite("Lead · files that run when opened (QA3-63)")
struct RunnableFileKindTests {
    @Test("the kinds whose opening is running, by type and by name; applications and documents are not among them")
    func kinds() {
        let running: [(String, [String])] = [
            ("/d/report.command", []),
            ("/d/Report.COMMAND", []),
            ("/d/build.sh", []),
            ("/d/job.zsh", []),
            ("/d/site.webloc", []),
            ("/d/site.inetloc", []),
            ("/d/site.url", []),
            ("/d/profile.terminal", []),
            ("/d/flow.workflow", []),
            ("/d/app.jar", []),
            ("/d/tool", ["public.item", "public.data", "public.executable", "public.unix-executable"]),
            ("/d/run", ["public.shell-script", "public.script", "public.source-code", "public.plain-text"]),
            ("/d/x.command", ["com.apple.terminal.shell-script", "public.shell-script"]),
            ("/d/flow.workflow", ["com.apple.automator-workflow", "com.apple.package"]),
        ]
        for (path, tree) in running {
            #expect(CommandFileKind.runsWhenOpened(path: path, contentTypeTree: tree), "\(path) \(tree)")
            #expect(CommandFileHit(path: path, name: "n", contentTypeTree: tree).runsWhenOpened, "\(path)")
        }
        let opened: [(String, [String])] = [
            ("/d/report.pdf", ["com.adobe.pdf", "public.data"]),
            ("/d/report.pdf", []),
            ("/d/notes.txt", ["public.plain-text", "public.text"]),
            ("/d/script.py", ["public.python-script", "public.script", "public.source-code"]),
            ("/d/command", []),
            ("/d/my.command.txt", []),
            // Launching an application is what opening it means.
            ("/Applications/Safari.app", ["com.apple.application-bundle", "com.apple.application", "public.executable", "com.apple.package"]),
        ]
        for (path, tree) in opened {
            #expect(!CommandFileKind.runsWhenOpened(path: path, contentTypeTree: tree), "\(path) \(tree)")
        }
        // A folder is never run, whatever its name.
        #expect(!CommandFileHit(path: "/d/scripts.command", name: "scripts.command", isFolder: true).runsWhenOpened)
    }
}

@MainActor
@Suite("Lead · the palette never runs a file (QA3-63)")
struct RunnableFileActivationTests {
    @Test("Return, ⌘1 and a click on a .command file show it in the Finder; nothing opens it, and no action offers to")
    func revealInsteadOfRun() async throws {
        for name in ["zqx report.command", "zqx deploy.sh", "zqx link.webloc"] {
            let hit = CommandFileHit(path: "/Users/someone/Downloads/\(name)", name: name, kind: "Document")
            let harness = PaletteHarness(applications: [])
            harness.files.immediate = .hits([hit], isComplete: true)
            await harness.type("zqx")
            let row = try #require(harness.model.results.first { $0.kind == .file }, "\(name)")
            #expect(CommandPalettePresentation.verb(for: row) == "Show in Finder")
            #expect(CommandSecondaryAction.actions(for: row) == [.revealInFinder, .copyPath])

            harness.model.handle(.activate)
            await settle()
            #expect(harness.workspace.openedFiles.isEmpty, "\(name)")
            #expect(harness.workspace.revealed == [hit.path], "\(name)")
            #expect(harness.closes.values == [.handedOff])

            harness.model.prepareForPresentation()
            await harness.type("zqx")
            harness.model.handle(.quickPick(1))
            await settle()
            #expect(harness.workspace.openedFiles.isEmpty, "\(name)")

            // Even asked for by name, "open" does not run it.
            harness.model.prepareForPresentation()
            await harness.type("zqx")
            if let again = harness.model.results.first(where: { $0.kind == .file }) {
                harness.model.perform(.openFile, on: again)
                await settle()
            }
            #expect(harness.workspace.openedFiles.isEmpty, "\(name)")
        }
    }

    @Test("an ordinary document still opens on Return")
    func documentsOpen() async {
        let hit = CommandFileHit(path: "/Users/someone/Documents/zqx.pdf", name: "zqx.pdf", kind: "PDF document", contentTypeTree: ["com.adobe.pdf"])
        let harness = PaletteHarness(applications: [])
        harness.files.immediate = .hits([hit], isComplete: true)
        await harness.type("zqx")
        harness.model.handle(.activate)
        await settle()
        #expect(harness.workspace.openedFiles == [hit.path])
        #expect(harness.workspace.revealed.isEmpty)
    }
}

@MainActor
@Suite("Lead · keys on a palette notice (QA3-75)")
struct NoticeKeysTests {
    @Test("Tab, Shift-Tab and the arrows stay on the notice; Escape goes back; Return presses its button")
    func keys() async {
        let harness = PaletteHarness(applications: [])
        harness.actions.register(
            ModuleAction(id: "clipboard.showHistory", title: "Show Clipboard History", symbolName: "doc", owner: .clipboard),
            availability: { .unavailable(reason: "Clipboard is paused") },
            handler: { .success() }
        )
        await harness.type("clipboard")
        harness.model.handle(.activate)
        await settle()
        #expect(harness.model.level == .notice)
        for key in [CommandPaletteKey.nextStop, .previousStop, .moveUp, .moveDown, .showActions, .toggleFavourite, .quickPick(1)] {
            #expect(harness.model.handle(key))
            #expect(harness.model.level == .notice, "\(key)")
        }
        harness.model.handle(.escape)
        #expect(harness.model.level == .results)
        #expect(harness.model.notice == nil)
        #expect(harness.closes.values.isEmpty)
    }
}

@Suite("Lead · a huge paste costs what its beginning costs (QA3-69)")
struct HugeQueryTests {
    @Test("a megabyte of accented text is cut before it is folded, and matches as its first 80 characters do")
    func hugePaste() {
        let unit = "é à ü Zürich café "
        let huge = String(repeating: unit, count: 60_000)
        let clock = ContinuousClock()
        var folded: [FoldedCharacter] = []
        let elapsed = clock.measure { folded = CommandMatcher.normalise(huge) }
        #expect(folded.count == CommandMatcher.queryLimit)
        #expect(folded == CommandMatcher.normalise(String(huge.prefix(400))))
        // Generous: the point is that it no longer grows with the paste.
        #expect(elapsed < .milliseconds(50))
        // One word with no space at all, and a paste that starts with spaces.
        #expect(CommandMatcher.normalise(String(repeating: "x", count: 1_000_000)).count == CommandMatcher.queryLimit)
        #expect(CommandMatcher.normalise(String(repeating: " ", count: 5_000) + "notes") == CommandMatcher.normalise("notes"))
        #expect(CommandMatcher.normalise("  Safari   Tech  ") == CommandMatcher.normalise("Safari Tech"))
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCore
import Testing
@testable import MonoCommand

@MainActor
final class Counter {
    var value = 0
}

private let safari = "app:com.apple.Safari"
private let code = "app:com.microsoft.VSCode"

@MainActor
@Suite("Palette: applications and commands")
struct PaletteSearchTests {
    @Test("nothing typed and no history: MONO's commands are listed; with none, a hint")
    func emptyStates() {
        let bare = PaletteHarness()
        #expect(bare.model.state == .hint)
        #expect(bare.model.sections.isEmpty)

        let harness = PaletteHarness()
        harness.actions.register(action("island.toggle", "Toggle Island")) {}
        harness.actions.register(action("app.settings", "Open MONO Control")) {}
        harness.model.prepareForPresentation()
        #expect(harness.model.sections.map(\.id) == [.commands])
        #expect(harness.titles == ["Open MONO Control", "Toggle Island"])
        #expect(harness.model.selectedID == "action:app.settings")
    }

    @Test("applications and commands are ranked together")
    func rankedTogether() async {
        let harness = PaletteHarness()
        harness.actions.register(action("notes.new", "Notes: New Note")) {}
        harness.actions.register(action("island.toggle", "Toggle Island")) {}
        await harness.type("not")
        #expect(harness.model.sections.map(\.id) == [.results])
        #expect(harness.ids == ["app:com.apple.Notes", "app:com.example.notes-helper", "action:notes.new"])
        #expect(harness.model.selectedID == "app:com.apple.Notes")
        #expect(harness.result("app:com.apple.Notes")?.titleRanges == [0..<3])
        #expect(harness.result("app:com.apple.Notes")?.kind == .application)
        #expect(harness.result("action:notes.new")?.kind == .command)
    }

    @Test("at most nine rows for a query")
    func bounded() async {
        let many = (1...40).map { Fixtures.application("Tool \($0)") }
        let harness = PaletteHarness(applications: many)
        await harness.type("tool")
        #expect(harness.model.results.count == CommandPaletteModel.maximumResults)
    }

    @Test("an application is found by its name in either language, a command by its translation and keywords")
    func localisedNames() async {
        let harness = PaletteHarness(translations: testTranslations)
        harness.actions.register(action("windows.leftHalf", "Left Half", category: .windows, keywords: ["window", "tile"])) {}
        await harness.type("calculator")
        #expect(harness.ids.first == "app:com.apple.calculator")
        await harness.type("calcule")
        #expect(harness.ids.first == "app:com.apple.calculator")
        await harness.type("reglages")
        #expect(harness.titles.first == "Réglages Système")
        await harness.type("system set")
        #expect(harness.titles.first == "Réglages Système")

        await harness.type("moitie")
        #expect(harness.titles == ["Moitié gauche"])
        await harness.type("left")
        #expect(harness.titles == ["Moitié gauche"])
        await harness.type("fenetre")
        #expect(harness.ids == ["action:windows.leftHalf"])
        await harness.type("tile")
        #expect(harness.ids == ["action:windows.leftHalf"])
    }

    @Test("a command from a module Command has never heard of appears like any other")
    func unknownModule() async {
        let harness = PaletteHarness()
        let runs = Counter()
        harness.actions.register(
            ModuleAction(
                id: "monitor.showProcesses", title: "Show Busiest Processes", symbolName: "waveform.path.ecg",
                owner: ModuleID("monitor"), category: ActionCategory(rawValue: "monitor"), keywords: ["cpu"]
            )
        ) { runs.value += 1 }
        await harness.type("busiest")
        #expect(harness.ids == ["action:monitor.showProcesses"])
        #expect(harness.model.results.first?.subtitle == "Monitor")
        await harness.type("cpu")
        #expect(harness.ids == ["action:monitor.showProcesses"])
        harness.model.handle(.activate)
        await settle()
        #expect(runs.value == 1)
        #expect(harness.closes.values == [.handedOff])

        // And it goes away with its module.
        harness.model.prepareForPresentation()
        harness.actions.unregisterAll(ownedBy: ModuleID("monitor"))
        await harness.type("busiest")
        #expect(harness.ids.isEmpty)
    }

    @Test("Command's own actions are not listed in the palette")
    func ownActionsHidden() async {
        let harness = PaletteHarness()
        harness.actions.register(action("command.show", "Show Command Palette", owner: .command)) {}
        harness.actions.register(action("island.toggle", "Show Island")) {}
        await harness.type("show")
        #expect(harness.ids == ["action:island.toggle"])
    }

    @Test("each source can be switched off, and the switch acts at the next key")
    func sources() async {
        let harness = PaletteHarness()
        harness.actions.register(action("notes.new", "Notes: New Note")) {}
        await harness.type("notes")
        #expect(harness.model.results.map(\.kind).contains(.application))
        #expect(harness.model.results.map(\.kind).contains(.command))

        harness.settings.searchesApplications = false
        await harness.type("note")
        #expect(harness.model.results.map(\.kind) == [.command])

        harness.settings.searchesApplications = true
        harness.settings.searchesCommands = false
        await harness.type("notes")
        #expect(!harness.model.results.map(\.kind).contains(.command))
        #expect(harness.model.results.map(\.kind).contains(.application))
    }

    @Test("applications installed while the palette is open appear, and the selection stays")
    func catalogChange() async {
        let harness = PaletteHarness()
        await harness.type("not")
        harness.model.handle(.moveDown)
        let selected = harness.model.selectedID
        harness.catalog.applications.append(Fixtures.application("Notability"))
        harness.model.applicationsDidChange()
        #expect(harness.ids.contains("app:com.example.notability"))
        #expect(harness.model.selectedID == selected)
    }

    @Test("nothing matches: no results")
    func noResults() async {
        let harness = PaletteHarness { $0.searchesFiles = false }
        await harness.type("qqqqqq")
        #expect(harness.model.state == .noResults)
        #expect(harness.model.selectedID == nil)
        #expect(harness.model.handle(.activate))
        #expect(harness.closes.values.isEmpty)
    }
}

@MainActor
@Suite("Palette: calculator")
struct PaletteCalculatorTests {
    @Test("a calculation is the first row; Return copies the result and nothing else does")
    func result() async {
        let harness = PaletteHarness()
        await harness.type("200 + 10%")
        #expect(harness.model.sections.first?.id == .calculator)
        let row = harness.model.results[0]
        #expect(row.title == "220")
        #expect(row.subtitle == "200 + 10%")
        #expect(harness.model.selectedID == CommandResult.calculationIdentifier)
        // Typing computed it; nothing was copied.
        #expect(harness.pasteboard.writes.isEmpty)

        harness.model.handle(.activate)
        #expect(harness.pasteboard.writes == ["220"])
        #expect(harness.closes.values == [.completedInPlace])
    }

    @Test("the result is formatted for the user's locale; the plain number is a secondary action")
    func locale() async {
        let harness = PaletteHarness(locale: Locale(identifier: "fr_FR"))
        await harness.type("1234,5 * 2")
        #expect(harness.model.results[0].title == "2\u{202F}469")
        await harness.type("1234,5 + 1")
        #expect(harness.model.results[0].title == "1\u{202F}235,5")
        harness.model.handle(.showActions)
        #expect(harness.model.secondaryActions == [.copyResult, .copyPlainNumber])
        harness.model.handle(.moveDown)
        harness.model.handle(.activate)
        #expect(harness.pasteboard.writes == ["1235.5"])
        #expect(harness.closes.values == [.completedInPlace])
    }

    @Test("an error is shown calmly and Return does nothing on it")
    func error() async {
        let harness = PaletteHarness()
        await harness.type("12 / 0")
        let row = harness.model.results[0]
        #expect(row.title == "Cannot divide by zero")
        #expect(!row.isActionable)
        if case .calculationError(_, let error) = row.payload { #expect(error == .divisionByZero) } else { Issue.record("not an error row") }
        harness.model.activate(row)
        harness.model.handle(.showActions)
        #expect(harness.model.level == .results)
        #expect(harness.pasteboard.writes.isEmpty)
        #expect(harness.closes.values.isEmpty)
    }

    @Test("with an error first, the selection goes to the first row that does something")
    func selectionSkipsError() async {
        let harness = PaletteHarness(applications: [Fixtures.application("2 + Two")])
        await harness.type("2 +")
        #expect(harness.model.results.count == 2)
        #expect(harness.model.selectedID == "app:com.example.2-+-two")
    }

    @Test("a calculation is never remembered and files are not searched for it")
    func notRemembered() async {
        let harness = PaletteHarness()
        await harness.type("12 * 12")
        harness.model.handle(.toggleFavourite)
        harness.model.handle(.activate)
        #expect(harness.usage.favourites.isEmpty)
        #expect(harness.usage.recentCount == 0)
        #expect(harness.files.requests.isEmpty)
    }

    @Test("switched off, an expression is ordinary text")
    func disabled() async {
        let harness = PaletteHarness { $0.calculates = false }
        await harness.type("2 + 2")
        #expect(!harness.model.sections.contains { $0.id == .calculator })
    }
}

@MainActor
@Suite("Palette: files")
struct PaletteFileTests {
    static let invoice = Fixtures.file("Invoice 2026.pdf", kind: "PDF document")
    static let report = Fixtures.file("Report final.docx", in: NSHomeDirectory() + "/Desktop", kind: "Word document")

    @Test("files are searched from three letters, within the scope and the limit of the settings")
    func request() async {
        let harness = PaletteHarness {
            $0.fileScope = .commonFolders
            $0.maxFileResults = 5
        }
        await harness.type("in")
        #expect(harness.files.requests.isEmpty)
        #expect(harness.model.fileSearch == .idle)
        await harness.type("inv")
        #expect(harness.files.requests == [
            FileSearchRequest(text: "inv", scope: .commonFolders, limit: 5, timeBudget: 1.5),
        ])
        #expect(harness.model.fileSearch == .finished(isComplete: true))
    }

    @Test("a damaged limit is clamped")
    func clampedLimit() async {
        let harness = PaletteHarness { $0.maxFileResults = 1_000_000 }
        await harness.type("invoice")
        #expect(harness.files.requests.last?.limit == 50)
        harness.settings.maxFileResults = -3
        await harness.type("invoices")
        #expect(harness.files.requests.last?.limit == 1)
    }

    @Test("found files are ranked, listed in their own section, and say what and where they are")
    func rows() async throws {
        let harness = PaletteHarness()
        harness.files.immediate = .hits(
            [Fixtures.file("Old report.txt"), Self.report, Fixtures.file("unrelated.txt")], isComplete: true
        )
        await harness.type("report")
        let section = try #require(harness.model.sections.first { $0.id == .files })
        #expect(section.results.map(\.title) == ["Report final.docx", "Old report.txt"])
        #expect(section.results[0].subtitle == "Word document · ~/Desktop")
        #expect(section.results[0].titleRanges == [0..<6])
        #expect(section.results[0].kind == .file)
        #expect(section.results[0].icon == .file(name: "Report final.docx", isFolder: false))
    }

    @Test("no more files than the limit")
    func limit() async {
        let harness = PaletteHarness { $0.maxFileResults = 3 }
        harness.files.immediate = .hits((1...30).map { Fixtures.file("report \($0).txt") }, isComplete: false)
        await harness.type("report")
        #expect(harness.model.results.filter { $0.kind == .file }.count == 3)
        #expect(harness.model.fileSearch == .finished(isComplete: false))
    }

    @Test("typing fast asks the index once, for the last text")
    func debounce() async {
        let harness = PaletteHarness(timings: CommandTimings(fileDebounce: .milliseconds(40), slowSearchDelay: .seconds(30)))
        harness.model.query = "rep"
        harness.model.query = "repo"
        harness.model.query = "report"
        #expect(harness.files.requests.isEmpty)
        await eventually { !harness.files.requests.isEmpty }
        await settle()
        #expect(harness.files.requests.map(\.text) == ["report"])
    }

    @Test("a new text cancels the search of the previous one")
    func cancellation() async {
        let harness = PaletteHarness()
        harness.files.immediate = nil
        await harness.type("invoice")
        #expect(harness.files.pendingTexts == ["invoice"])
        await harness.type("report")
        #expect(harness.files.pendingTexts == ["report"])
        #expect(harness.files.cancelAllCount >= 1)
        await harness.type("")
        #expect(harness.files.pendingTexts.isEmpty)
        #expect(harness.model.fileSearch == .idle)
    }

    @Test("an answer that arrives for an old text is ignored")
    func outdatedAnswer() async {
        let harness = PaletteHarness()
        harness.files.immediate = nil
        harness.files.ignoresCancellation = true
        await harness.type("invoice")
        await harness.type("report")
        // The slow index now answers the first question.
        #expect(harness.files.answer("invoice", with: .hits([Self.invoice], isComplete: true)))
        await settle()
        #expect(!harness.model.results.contains { $0.kind == .file })
        #expect(harness.model.fileSearch == .waiting)

        #expect(harness.files.answer("report", with: .hits([Self.report], isComplete: true)))
        await settle()
        #expect(harness.model.results.filter { $0.kind == .file }.map(\.title) == ["Report final.docx"])
    }

    @Test("an answer that arrives after the palette closed, or after it reopened, is ignored")
    func answerAfterClose() async {
        let harness = PaletteHarness()
        harness.files.immediate = nil
        harness.files.ignoresCancellation = true
        await harness.type("invoice")
        harness.model.handle(.escape)
        #expect(harness.closes.values == [.escape])
        harness.files.answer("invoice", with: .hits([Self.invoice], isComplete: true))
        await settle()
        #expect(harness.model.sections.isEmpty)

        harness.model.prepareForPresentation()
        await harness.type("invoice")
        harness.model.prepareForPresentation()
        harness.files.answer("invoice", with: .hits([Self.invoice], isComplete: true))
        await settle()
        #expect(!harness.model.results.contains { $0.kind == .file })
    }

    @Test("no spinner for a fast answer; a slow one says it is searching; then no results")
    func states() async {
        let harness = PaletteHarness(
            applications: [], timings: CommandTimings(fileDebounce: .zero, slowSearchDelay: .milliseconds(400))
        )
        harness.files.immediate = nil
        harness.model.query = "invoice"
        #expect(harness.model.state == .pending)
        await eventually { !harness.files.pendingTexts.isEmpty }
        #expect(harness.model.state == .pending)
        await eventually { harness.model.state == .searching }
        #expect(harness.model.state == .searching)
        harness.files.answer("invoice", with: .hits([], isComplete: true))
        await settle()
        #expect(harness.model.state == .noResults)

        // Fast: the state goes from pending to results without "searching".
        harness.files.immediate = .hits([Self.invoice], isComplete: true)
        harness.model.query = "invoic"
        #expect(harness.model.state == .pending)
        await eventually { harness.model.state == .results }
        #expect(harness.model.fileSearch == .finished(isComplete: true))
        // And the timer of the slow message is gone with the search.
        #expect(!harness.model.isBusy)
    }

    @Test("an index that cannot be queried is reported, not hidden")
    func unavailable() async {
        let harness = PaletteHarness()
        harness.files.immediate = .unavailable
        await harness.type("zzzzzz")
        #expect(harness.model.state == .filesUnavailable)
        await harness.type("safari")
        #expect(harness.model.state == .results)
        #expect(harness.model.fileSearch == .unavailable)
    }

    @Test("the selection does not move when files arrive")
    func selectionStable() async {
        let harness = PaletteHarness()
        harness.files.immediate = nil
        await harness.type("notes")
        harness.model.handle(.moveDown)
        let selected = harness.model.selectedID
        #expect(selected == "app:com.example.notes-helper")
        harness.files.answer("notes", with: .hits([Fixtures.file("Notes.txt")], isComplete: true))
        await settle()
        #expect(harness.model.results.last?.kind == .file)
        #expect(harness.model.selectedID == selected)
    }

    @Test("Return opens the file; the other actions reveal it or copy its path")
    func actions() async {
        let harness = PaletteHarness(applications: [])
        harness.files.immediate = .hits([Self.invoice], isComplete: true)
        await harness.type("invoice")
        #expect(harness.workspace.isUntouched)
        harness.model.handle(.activate)
        await settle()
        #expect(harness.workspace.openedFiles == [Self.invoice.path])
        #expect(harness.closes.values == [.handedOff])

        harness.model.prepareForPresentation()
        await harness.type("invoice")
        harness.model.handle(.showActions)
        #expect(harness.model.secondaryActions == [.openFile, .revealInFinder, .copyPath])
        harness.model.handle(.moveDown)
        harness.model.handle(.activate)
        #expect(harness.workspace.revealed == [Self.invoice.path])
        #expect(harness.closes.values.last == .handedOff)

        harness.model.prepareForPresentation()
        await harness.type("invoice")
        harness.model.handle(.showActions)
        harness.model.handle(.quickPick(3))
        #expect(harness.pasteboard.writes == [Self.invoice.path])
        #expect(harness.closes.values.last == .completedInPlace)
    }

    @Test("a file is never remembered: not as a recent, not as a favourite, nowhere in the preferences")
    func neverRemembered() async throws {
        let harness = PaletteHarness(applications: [])
        harness.files.immediate = .hits([Self.invoice], isComplete: true)
        await harness.type("invoice")
        harness.model.handle(.toggleFavourite)
        harness.model.handle(.activate)
        await settle()
        #expect(harness.workspace.openedFiles.count == 1)
        #expect(harness.usage.recentCount == 0)
        #expect(harness.usage.favourites.isEmpty)
        for key in harness.preferences.allKeys() {
            let stored = harness.preferences.string(forKey: key)
                ?? harness.preferences.data(forKey: key).flatMap { String(data: $0, encoding: .utf8) } ?? ""
            #expect(!stored.localizedCaseInsensitiveContains("invoice"))
        }
    }

    @Test("a file that cannot be opened is reported")
    func openFailure() async {
        let harness = PaletteHarness(applications: [])
        harness.workspace.opens = false
        harness.files.immediate = .hits([Self.invoice], isComplete: true)
        await harness.type("invoice")
        harness.model.handle(.activate)
        await settle()
        #expect(harness.failures.values.map(\.kind) == [.failure])
        #expect(harness.failures.values.first?.message == "The file could not be opened")
    }

    @Test("switched off, the index is never asked")
    func disabled() async {
        let harness = PaletteHarness { $0.searchesFiles = false }
        await harness.type("invoice 2026")
        #expect(harness.files.requests.isEmpty)
        #expect(harness.model.fileSearch == .idle)
    }
}

@MainActor
@Suite("Palette: keyboard")
struct PaletteKeyboardTests {
    @Test("keys are decoded from key codes, with the digits by position")
    func decoding() {
        func key(_ code: UInt16, _ characters: String? = nil, _ flags: NSEvent.ModifierFlags = []) -> CommandPaletteKey? {
            CommandPaletteKey(keyCode: code, characters: characters, modifiers: flags)
        }
        #expect(key(126) == .moveUp)
        #expect(key(125) == .moveDown)
        #expect(key(123) == .moveLeft)
        #expect(key(124) == .moveRight)
        #expect(key(36) == .activate)
        #expect(key(76) == .activate)
        #expect(key(53) == .escape)
        #expect(key(48) == .nextStop)
        #expect(key(48, nil, .shift) == .previousStop)
        #expect(key(40, "k", .command) == .showActions)
        #expect(key(2, "d", .command) == .toggleFavourite)
        #expect(key(18, "&", .command) == .quickPick(1))
        #expect(key(25, "ç", .command) == .quickPick(9))
        #expect(key(45, "n", .control) == .moveDown)
        #expect(key(35, "p", .control) == .moveUp)
        // Ordinary typing is not a palette key, and neither is Return with a modifier.
        #expect(key(0, "a") == nil)
        #expect(key(40, "k") == nil)
        #expect(key(36, nil, .command) == nil)
        #expect(key(49, " ") == nil)
        // Caps Lock and the function flag do not change anything.
        #expect(key(125, nil, [.capsLock, .function, .numericPad]) == .moveDown)
    }

    @Test("the arrows move the selection and wrap; the left and right arrows stay with the text")
    func arrows() async {
        let harness = PaletteHarness()
        await harness.type("not")
        #expect(harness.ids == ["app:com.apple.Notes", "app:com.example.notes-helper"])
        #expect(harness.model.handle(.moveDown))
        #expect(harness.model.selectedID == "app:com.example.notes-helper")
        harness.model.handle(.moveDown)
        #expect(harness.model.selectedID == "app:com.apple.Notes")
        harness.model.handle(.moveUp)
        #expect(harness.model.selectedID == "app:com.example.notes-helper")
        #expect(!harness.model.handle(.moveLeft))
        #expect(!harness.model.handle(.moveRight))
    }

    @Test("what fades after closing is a copy of what was shown, and it does nothing")
    func frozenForExit() async {
        let harness = PaletteHarness()
        await harness.type("not")
        let titles = harness.titles
        let selected = harness.model.selectedID
        #expect(!titles.isEmpty)
        let frozen = harness.model.frozenForExit()
        harness.model.didDismiss()
        #expect(harness.model.results.isEmpty && harness.model.query.isEmpty, "the palette itself is emptied at once")
        #expect(frozen.query == "not" && frozen.results.map(\.title) == titles && frozen.selectedID == selected)
        #expect(frozen.state == .results && !frozen.isPresented && !frozen.isBusy)
        // Typing in it, were it possible, would search nothing.
        frozen.query = "safari"
        #expect(frozen.results.map(\.title) == titles && !frozen.isBusy)
    }

    @Test("the newly selected row is announced for VoiceOver")
    func announcements() async {
        let harness = PaletteHarness()
        harness.usage.setFavourite("app:com.example.notes-helper", true)
        await harness.type("not")
        harness.model.handle(.moveDown)
        #expect(harness.announcements.values == ["Notes, Application"])
        harness.model.handle(.moveUp)
        #expect(harness.announcements.values.last == "Notes Helper, Application, Favourite")
    }

    @Test("Return opens the selected application, closes the palette and remembers the use")
    func activateApplication() async {
        let harness = PaletteHarness()
        await harness.type("saf")
        #expect(harness.workspace.isUntouched)
        harness.model.handle(.activate)
        await settle()
        #expect(harness.workspace.openedApplications == ["/Applications/Safari.app"])
        #expect(harness.closes.values == [.handedOff])
        #expect(harness.usage.record(for: safari)?.count == 1)
        #expect(harness.usage.record(for: safari)?.lastUsed == Fixtures.now)
    }

    @Test("an application that cannot be opened is reported")
    func openFailure() async {
        let harness = PaletteHarness()
        harness.workspace.opens = false
        await harness.type("saf")
        harness.model.handle(.activate)
        await settle()
        #expect(harness.failures.values.first?.message == "The application could not be opened")
        #expect(harness.failures.values.first?.title == "Safari")
    }

    @Test("⌘-digit runs the nth row; a digit beyond the list does nothing")
    func quickPick() async {
        let harness = PaletteHarness()
        await harness.type("not")
        #expect(harness.model.handle(.quickPick(7)))
        #expect(harness.closes.values.isEmpty)
        harness.model.handle(.quickPick(2))
        await settle()
        #expect(harness.workspace.openedApplications == ["/Applications/Notes Helper.app"])
    }

    @Test("Tab and ⌘K open the actions of the selection; Tab, Shift-Tab and Escape come back; Escape then closes")
    func levels() async {
        let harness = PaletteHarness()
        await harness.type("saf")
        harness.model.handle(.nextStop)
        #expect(harness.model.level == .actions)
        #expect(harness.model.secondaryActions == [.openApplication, .revealInFinder, .copyPath, .addFavourite])
        #expect(harness.model.selectedActionIndex == 0)
        harness.model.handle(.moveUp)
        #expect(harness.model.selectedActionIndex == 3)
        harness.model.handle(.moveDown)
        #expect(harness.model.selectedActionIndex == 0)
        harness.model.handle(.nextStop)
        #expect(harness.model.level == .results)

        harness.model.handle(.showActions)
        #expect(harness.model.level == .actions)
        harness.model.handle(.previousStop)
        #expect(harness.model.level == .results)
        harness.model.handle(.previousStop)
        #expect(harness.model.level == .actions)
        harness.model.handle(.showActions)
        #expect(harness.model.level == .results)

        harness.model.handle(.showActions)
        harness.model.handle(.escape)
        #expect(harness.model.level == .results)
        #expect(harness.closes.values.isEmpty)
        harness.model.handle(.escape)
        #expect(harness.closes.values == [.escape])
    }

    @Test("the actions of an application: reveal, copy the path")
    func applicationActions() async {
        let harness = PaletteHarness()
        await harness.type("saf")
        harness.model.handle(.showActions)
        harness.model.handle(.moveDown)
        harness.model.handle(.activate)
        #expect(harness.workspace.revealed == ["/Applications/Safari.app"])
        #expect(harness.workspace.openedApplications.isEmpty)

        harness.model.prepareForPresentation()
        await harness.type("saf")
        harness.model.handle(.showActions)
        harness.model.handle(.quickPick(3))
        #expect(harness.pasteboard.writes == ["/Applications/Safari.app"])
    }

    @Test("typing in a sub-level returns to the results of the new text")
    func typingLeavesLevel() async {
        let harness = PaletteHarness()
        await harness.type("saf")
        harness.model.handle(.showActions)
        await harness.type("safa")
        #expect(harness.model.level == .results)
        #expect(harness.model.secondaryActions.isEmpty)
    }

    @Test("⌘D pins and unpins; favourites and recents are listed when nothing is typed")
    func favouritesAndRecents() async {
        let harness = PaletteHarness()
        harness.actions.register(action("island.toggle", "Toggle Island")) {}
        await harness.type("code")
        harness.model.handle(.toggleFavourite)
        #expect(harness.usage.isFavourite(code))
        #expect(harness.result(code)?.isFavourite == true)
        #expect(harness.model.selectedID == code)

        await harness.type("saf")
        harness.model.handle(.activate)
        await settle()
        harness.model.prepareForPresentation()
        await harness.type("toggle")
        harness.model.handle(.activate)
        await settle()

        harness.model.prepareForPresentation()
        #expect(harness.model.sections.map(\.id) == [.favourites, .recents])
        #expect(harness.model.sections[0].results.map(\.id) == [code])
        #expect(Set(harness.model.sections[1].results.map(\.id)) == [safari, "action:island.toggle"])

        harness.model.handle(.toggleFavourite)
        #expect(!harness.usage.isFavourite(code))
        #expect(harness.model.sections.map(\.id) == [.recents])
    }

    @Test("what is no longer installed is skipped in the suggestions and comes back with it")
    func missingSuggestions() async {
        let harness = PaletteHarness()
        harness.usage.setFavourite("app:com.example.gone", true)
        harness.usage.setFavourite(safari, true)
        harness.usage.recordUse(of: "action:windows.leftHalf", at: Fixtures.now)
        harness.model.prepareForPresentation()
        #expect(harness.ids == [safari])
        #expect(harness.usage.favourites.count == 2)

        harness.actions.register(action("windows.leftHalf", "Left Half")) {}
        harness.model.prepareForPresentation()
        #expect(harness.ids == [safari, "action:windows.leftHalf"])
    }

    @Test("with recents switched off nothing is recorded, listed or used for ranking; pins still count")
    func recentsOff() async {
        let harness = PaletteHarness { $0.keepsRecents = false }
        harness.usage.recordUse(of: "app:com.example.notes-helper", at: Fixtures.now)
        harness.usage.setFavourite(code, true)
        harness.model.prepareForPresentation()
        #expect(harness.model.sections.map(\.id) == [.favourites])
        await harness.type("not")
        #expect(harness.ids.first == "app:com.apple.Notes")
        harness.model.handle(.activate)
        await settle()
        #expect(harness.usage.record(for: "app:com.apple.Notes") == nil)

        harness.settings.keepsRecents = true
        harness.model.prepareForPresentation()
        await harness.type("not")
        #expect(harness.ids.first == "app:com.example.notes-helper")
    }

    @Test("usage lifts a result in the list")
    func frecency() async {
        let harness = PaletteHarness()
        await harness.type("not")
        #expect(harness.ids.first == "app:com.apple.Notes")
        harness.usage.recordUse(of: "app:com.example.notes-helper", at: Fixtures.now)
        await harness.type("note")
        #expect(harness.ids.first == "app:com.example.notes-helper")
    }

    @Test("typing never launches, opens, copies or runs anything")
    func typingIsInert() async {
        let harness = PaletteHarness()
        let runs = Counter()
        harness.actions.register(action("island.toggle", "Toggle Island")) { runs.value += 1 }
        harness.actions.register(action("clipboard.clear", "Clear Clipboard History…", destructive: true)) { runs.value += 1 }
        harness.files.immediate = .hits([Fixtures.file("toggle.txt"), Fixtures.file("clear.txt")], isComplete: true)
        for text in ["t", "to", "tog", "toggle", "toggle island", "clear", "clear clipboard history", "2+2", "safari", "", "saf"] {
            await harness.type(text)
            harness.model.handle(.moveDown)
            harness.model.handle(.moveUp)
            _ = harness.model.handle(.moveLeft)
        }
        #expect(runs.value == 0)
        #expect(harness.workspace.isUntouched)
        #expect(harness.pasteboard.writes.isEmpty)
        #expect(harness.closes.values.isEmpty)
        #expect(harness.usage.recentCount == 0)
        #expect(harness.model.level == .results)
    }
}

@MainActor
@Suite("Palette: commands and their results")
struct PaletteCommandTests {
    @Test("Return runs the command, closes the palette and remembers the use")
    func runs() async {
        let harness = PaletteHarness()
        let runs = Counter()
        harness.actions.register(action("island.toggle", "Toggle Island", category: .island)) { runs.value += 1 }
        await harness.type("toggle")
        #expect(harness.model.results.first?.subtitle == "Island")
        #expect(harness.model.results.first?.block == nil)
        harness.model.handle(.activate)
        await settle()
        #expect(runs.value == 1)
        #expect(harness.closes.values == [.handedOff])
        #expect(harness.usage.record(for: "action:island.toggle")?.count == 1)
    }

    @Test("an unavailable command is listed, marked, explains itself, and never runs")
    func unavailable() async {
        let harness = PaletteHarness()
        let runs = Counter()
        harness.actions.register(
            action("clipboard.showHistory", "Show Clipboard History"),
            availability: { .unavailable(reason: "Clipboard is paused") }
        ) {
            runs.value += 1
            return .success()
        }
        await harness.type("clipboard")
        let row = harness.model.results[0]
        #expect(row.block == .unavailable(reason: "Clipboard is paused"))
        #expect(row.subtitle == "Clipboard is paused")

        harness.model.handle(.activate)
        await settle()
        #expect(runs.value == 0)
        #expect(harness.model.level == .notice)
        #expect(harness.model.notice == CommandNotice(kind: .unavailable, title: "Show Clipboard History", message: "Clipboard is paused"))
        #expect(harness.closes.values.isEmpty)
        #expect(harness.usage.recentCount == 0)

        // Return on the notice only leaves it.
        harness.model.handle(.activate)
        #expect(harness.model.level == .results)
        #expect(harness.model.notice == nil)
        #expect(runs.value == 0)

        // Neither ⌘1 nor the secondary action runs it.
        harness.model.handle(.quickPick(1))
        harness.model.handle(.escape)
        harness.model.handle(.showActions)
        harness.model.handle(.activate)
        await settle()
        #expect(runs.value == 0)
        #expect(harness.model.level == .notice)
    }

    @Test("a command that needs a permission offers System Settings and never runs")
    func permission() async {
        let harness = PaletteHarness()
        let runs = Counter()
        harness.actions.register(
            action("windows.leftHalf", "Left Half", category: .windows),
            availability: { .permissionRequired(.accessibility) }
        ) {
            runs.value += 1
            return .success()
        }
        await harness.type("left")
        let row = harness.model.results[0]
        #expect(row.block == .permissionRequired(.accessibility))
        #expect(row.subtitle == "Needs the Accessibility permission")

        harness.model.handle(.activate)
        #expect(harness.model.notice?.kind == .permission(.accessibility))
        #expect(harness.model.notice?.message.contains("Accessibility") == true)
        #expect(harness.openedSettings.values.isEmpty)

        // Escape leaves the notice without opening anything.
        harness.model.handle(.escape)
        #expect(harness.model.level == .results)
        #expect(harness.openedSettings.values.isEmpty)
        #expect(harness.closes.values.isEmpty)

        harness.model.handle(.activate)
        harness.model.handle(.activate)
        #expect(harness.openedSettings.values == [.accessibility])
        #expect(harness.closes.values == [.handedOff])
        #expect(runs.value == 0)
    }

    @Test("availability is read again when Return is pressed")
    func availabilityReRead() async {
        let harness = PaletteHarness()
        let runs = Counter()
        let granted = Counter()
        granted.value = 1
        harness.actions.register(
            action("windows.leftHalf", "Left Half"),
            availability: { granted.value == 1 ? .available : .permissionRequired(.accessibility) }
        ) {
            runs.value += 1
            return .success()
        }
        await harness.type("left")
        #expect(harness.model.results[0].block == nil)
        granted.value = 0
        harness.model.handle(.activate)
        await settle()
        #expect(runs.value == 0)
        #expect(harness.model.notice?.kind == .permission(.accessibility))
    }

    @Test("what the command answers is reported in the palette", arguments: [
        ActionResult.failed(message: "The window could not be moved"),
        .unavailable(reason: "No window to place"),
        .permissionRequired(.accessibility),
    ])
    func outcomes(_ outcome: ActionResult) async {
        let harness = PaletteHarness()
        harness.actions.register(action("windows.leftHalf", "Left Half"), availability: nil) { outcome }
        await harness.type("left")
        harness.model.handle(.activate)
        await settle()
        #expect(harness.model.level == .notice)
        #expect(harness.closes.values.isEmpty)
        #expect(harness.usage.recentCount == 0)
        #expect(!harness.model.isRunningAction)
        switch outcome {
        case .failed(let message):
            #expect(harness.model.notice == CommandNotice(kind: .failure, title: "Left Half", message: message))
        case .unavailable(let reason):
            #expect(harness.model.notice == CommandNotice(kind: .unavailable, title: "Left Half", message: reason))
        case .permissionRequired(let kind):
            #expect(harness.model.notice?.kind == .permission(kind))
        default:
            Issue.record("unexpected case")
        }
    }

    @Test("a cancelled command is silent and leaves the palette as it was")
    func cancelled() async {
        let harness = PaletteHarness()
        harness.actions.register(action("shelf.pick", "Pick a File"), availability: nil) { .cancelled }
        await harness.type("pick")
        harness.model.handle(.activate)
        await settle()
        #expect(harness.model.level == .results)
        #expect(harness.model.notice == nil)
        #expect(harness.closes.values.isEmpty)
        #expect(harness.model.query == "pick")
        #expect(harness.usage.recentCount == 0)
    }

    @Test("a destructive command asks first, with Cancel selected")
    func destructiveDefaultsToCancel() async {
        let harness = PaletteHarness()
        let runs = Counter()
        harness.actions.register(action("clipboard.clear", "Clear Clipboard History…", destructive: true)) { runs.value += 1 }
        await harness.type("clear")
        #expect(harness.model.results[0].isDestructive)
        harness.model.handle(.activate)
        #expect(harness.model.level == .confirmation)
        #expect(harness.model.confirmation?.choice == .cancel)
        #expect(runs.value == 0)

        // Return again, by reflex: cancelled.
        harness.model.handle(.activate)
        await settle()
        #expect(runs.value == 0)
        #expect(harness.model.level == .results)
        #expect(harness.model.confirmation == nil)
        #expect(harness.closes.values.isEmpty)
    }

    @Test("it runs once the user moves to Confirm and presses Return")
    func destructiveConfirmed() async {
        let harness = PaletteHarness()
        let runs = Counter()
        harness.actions.register(action("clipboard.clear", "Clear Clipboard History…", destructive: true)) { runs.value += 1 }
        await harness.type("clear")
        harness.model.handle(.activate)
        harness.model.handle(.moveDown)
        #expect(harness.model.confirmation?.choice == .confirm)
        harness.model.handle(.nextStop)
        #expect(harness.model.confirmation?.choice == .cancel)
        harness.model.handle(.moveRight)
        #expect(harness.model.confirmation?.choice == .confirm)
        harness.model.handle(.activate)
        await settle()
        #expect(runs.value == 1)
        #expect(harness.closes.values == [.handedOff])
    }

    @Test("Escape, ⌘-digits and ⌘K cannot confirm")
    func destructiveEscapes() async {
        let harness = PaletteHarness()
        let runs = Counter()
        harness.actions.register(action("clipboard.clear", "Clear Clipboard History…", destructive: true)) { runs.value += 1 }
        await harness.type("clear")
        harness.model.handle(.quickPick(1))
        #expect(harness.model.level == .confirmation)
        harness.model.handle(.quickPick(1))
        harness.model.handle(.quickPick(2))
        harness.model.handle(.showActions)
        harness.model.handle(.toggleFavourite)
        #expect(harness.model.level == .confirmation)
        harness.model.handle(.moveDown)
        harness.model.handle(.escape)
        await settle()
        #expect(runs.value == 0)
        #expect(harness.model.level == .results)
        #expect(harness.closes.values.isEmpty)

        // Through the secondary actions too.
        harness.model.handle(.showActions)
        harness.model.handle(.activate)
        #expect(harness.model.level == .confirmation)
        #expect(runs.value == 0)
    }

    @Test("a destructive command that confirms itself is not asked about twice, and its refusal is silent")
    func selfConfirming() async {
        let harness = PaletteHarness()
        let asked = Counter()
        let accepts = Counter()
        harness.actions.register(
            action("clipboard.clear", "Clear Clipboard History…", destructive: true, confirmsItself: true),
            availability: nil
        ) {
            // The action's own dialog.
            asked.value += 1
            return accepts.value == 1 ? .success() : .cancelled
        }
        harness.actions.register(action("shelf.clear", "Clear Shelf", destructive: true)) {}
        await harness.type("clear clipboard")
        harness.model.handle(.activate)
        await settle()
        // No in-place confirmation: the action asked, the user declined.
        #expect(asked.value == 1)
        #expect(harness.model.level == .results)
        #expect(harness.model.confirmation == nil)
        #expect(harness.model.notice == nil)
        #expect(harness.closes.values.isEmpty)
        #expect(harness.usage.recentCount == 0)

        accepts.value = 1
        harness.model.handle(.activate)
        await settle()
        #expect(asked.value == 2)
        #expect(harness.closes.values == [.handedOff])

        // Any other destructive action still gets the palette's confirmation.
        harness.model.prepareForPresentation()
        await harness.type("clear shelf")
        harness.model.handle(.activate)
        #expect(harness.model.level == .confirmation)
        #expect(harness.model.confirmation?.choice == .cancel)
    }

    @Test("the palette reads the action's own declaration: no list of identifiers decides who confirms")
    func confirmationFollowsTheFlag() async {
        let harness = PaletteHarness()
        // The same identifier as the real action, without the flag: the
        // palette asks, because nothing but the declaration exempts it.
        harness.actions.register(
            action("clipboard.clear", "Clear Clipboard History…", destructive: true), availability: nil
        ) { .success() }
        await harness.type("clear clipboard")
        harness.model.handle(.activate)
        #expect(harness.model.level == .confirmation)
    }

    @Test("a destructive command that is blocked explains itself instead of asking")
    func destructiveBlocked() async {
        let harness = PaletteHarness()
        harness.actions.register(
            action("clipboard.clear", "Clear Clipboard History…", destructive: true),
            availability: { .unavailable(reason: "The history is empty") }
        ) { .success() }
        await harness.type("clear")
        harness.model.handle(.activate)
        #expect(harness.model.level == .notice)
        #expect(harness.model.confirmation == nil)
    }

    @Test("Return while a command is running does not run it twice")
    func noDoubleRun() async {
        let harness = PaletteHarness()
        let runs = Counter()
        let gate = Gate()
        harness.actions.register(action("island.toggle", "Toggle Island"), availability: nil) {
            runs.value += 1
            await gate.wait()
            return .success()
        }
        await harness.type("toggle")
        harness.model.handle(.activate)
        await settle()
        #expect(harness.model.isRunningAction)
        harness.model.handle(.activate)
        harness.model.handle(.quickPick(1))
        await settle()
        #expect(runs.value == 1)
        gate.open()
        await settle()
        #expect(!harness.model.isRunningAction)
        #expect(harness.closes.values == [.handedOff])
    }

    @Test("a result that arrives after the palette closed is not shown in the next opening")
    func lateOutcome() async {
        let harness = PaletteHarness()
        let gate = Gate()
        harness.actions.register(action("island.toggle", "Toggle Island"), availability: nil) {
            await gate.wait()
            return .failed(message: "Too late")
        }
        await harness.type("toggle")
        harness.model.handle(.activate)
        await settle()
        harness.model.handle(.escape)
        harness.model.prepareForPresentation()
        gate.open()
        await settle()
        #expect(harness.model.notice == nil)
        #expect(harness.model.level == .results)
        #expect(!harness.model.isRunningAction)
    }

    @Test("clipboard items never appear: Command offers the command, and has nothing else to offer")
    func noClipboardContent() async {
        let harness = PaletteHarness()
        harness.actions.register(action("clipboard.showHistory", "Show Clipboard History", owner: .clipboard, category: .clipboard)) {}
        harness.actions.register(action("clipboard.togglePause", "Pause or Resume Clipboard Capture", owner: .clipboard, category: .clipboard)) {}
        await harness.type("clipboard")
        #expect(Set(harness.ids) == ["action:clipboard.showHistory", "action:clipboard.togglePause"])
        // Something the user copied earlier is not a result, whatever is typed.
        for text in ["secret token", "https://example.com", "IBAN", "password"] {
            await harness.type(text)
            #expect(harness.model.results.allSatisfy { $0.kind != .command || $0.id.hasPrefix("action:clipboard.") })
            #expect(harness.model.results.allSatisfy { [.application, .command, .file, .calculation].contains($0.kind) })
        }
        // The palette can only write to the pasteboard.
        #expect(harness.pasteboard.writes.isEmpty)
    }

    @Test("favourites are bounded, and the palette says so")
    func favouritesFull() async {
        let harness = PaletteHarness()
        for index in 0..<CommandUsageStore.maximumFavourites { harness.usage.setFavourite("app:filler.\(index)", true) }
        await harness.type("saf")
        harness.model.handle(.toggleFavourite)
        #expect(!harness.usage.isFavourite(safari))
        #expect(harness.model.notice?.kind == .failure)
        #expect(harness.model.level == .notice)
    }
}

/// Holds an action open until the test lets it finish.
@MainActor
final class Gate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var isOpen = false

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func open() {
        isOpen = true
        continuation?.resume()
        continuation = nil
    }
}

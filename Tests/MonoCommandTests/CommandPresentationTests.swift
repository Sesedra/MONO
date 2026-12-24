// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Testing
@testable import MonoCommand

// What the palette's views show for a state of the model, without a screen.

@Suite("Command · presentation: what the views draw and say")
@MainActor
struct CommandPresentationTests {
    private func action(_ id: String, _ title: String, category: ActionCategory = .clipboard, destructive: Bool = false) -> ModuleAction {
        ModuleAction(id: id, title: title, symbolName: "gear", owner: nil, category: category, isDestructive: destructive)
    }

    private func harness() -> PaletteHarness {
        let harness = PaletteHarness()
        harness.actions.register(action("island.toggle", "Show or Hide the Island", category: .island)) {}
        harness.actions.register(action("app.settings", "Open MONO Control", category: .general)) {}
        harness.actions.register(
            action("clipboard.togglePause", "Pause or Resume Clipboard Capture"),
            availability: { .unavailable(reason: "Clipboard is off") }
        ) { .success() }
        harness.actions.register(
            action("windows.leftHalf", "Window: Left Half", category: .windows),
            availability: { .permissionRequired(.accessibility) }
        ) { .success() }
        harness.actions.register(action("clipboard.clear", "Clear Clipboard History…", destructive: true)) {}
        harness.actions.register(action("windows.maximise", "Window: Maximise", category: .windows), availability: nil) {
            .failed(message: "The window in front could not be resized.")
        }
        harness.model.prepareForPresentation()
        return harness
    }

    @Test("the field says what the palette is doing with the text")
    func fieldStatus() {
        let calculator = CommandSection(id: .calculator, results: [])
        let app = CommandResult(id: "app:a", kind: .application, title: "A", icon: .symbol("a"), payload: .calculationError(expression: "", error: .incomplete))
        let results = CommandSection(id: .results, results: [app, app])
        func status(_ running: Bool, _ query: String, _ sections: [CommandSection], _ files: CommandFileSearchState) -> CommandFieldStatus {
            CommandPalettePresentation.fieldStatus(isRunningAction: running, query: query, sections: sections, fileSearch: files)
        }
        #expect(status(false, "", [results], .idle) == .idle)
        #expect(status(false, "  ", [results], .idle) == .idle)
        #expect(status(false, "a", [results], .finished(isComplete: true)) == .count(2))
        // What is listed stays; the field says more may come.
        #expect(status(false, "a", [results], .slow) == .searchingFiles)
        #expect(status(false, "a", [results], .waiting) == .count(2))
        #expect(status(false, "1+1", [calculator, results], .idle) == .calculator)
        #expect(status(false, "zz", [], .slow) == .idle)
        #expect(status(true, "a", [results], .idle) == .running)
    }

    @Test("loading, empty, error and what happened are four different areas")
    func areas() {
        typealias P = CommandPalettePresentation
        #expect(P.area(level: .results, state: .results) == .list)
        #expect(P.area(level: .actions, state: .results) == .list)
        #expect(P.area(level: .confirmation, state: .results) == .list)
        #expect(P.area(level: .results, state: .hint) == .hint)
        #expect(P.area(level: .results, state: .pending) == .blank)
        #expect(P.area(level: .results, state: .searching) == .searching)
        #expect(P.area(level: .results, state: .noResults) == .noResults)
        #expect(P.area(level: .results, state: .filesUnavailable) == .filesUnavailable)
        #expect(P.area(level: .notice, state: .results) == .notice)
        #expect(P.area(level: .notice, state: .noResults) == .notice)
    }

    @Test("the highlight follows the selection, jumps when the text changes and glides otherwise")
    func selectionMovement() {
        let harness = harness()
        harness.model.query = "not"
        let first = harness.model.selectedID
        #expect(first != nil)
        #expect(CommandPalettePresentation.highlight(level: harness.model.level, selectedID: harness.model.selectedID) == first)
        let generation = CommandPalettePresentation.generation(forQuery: harness.model.query)
        harness.model.handle(.moveDown)
        // Same list, another row: the same generation, so the layer glides.
        #expect(harness.model.selectedID != first)
        #expect(CommandPalettePresentation.generation(forQuery: harness.model.query) == generation)
        #expect(CommandPalettePresentation.highlight(level: .results, selectedID: harness.model.selectedID) == harness.model.selectedID)
        // Another text: another generation, so it jumps.
        harness.model.query = "note"
        #expect(CommandPalettePresentation.generation(forQuery: harness.model.query) != generation)
        // The actions menu and a confirmation keep the row highlighted; a notice does not.
        #expect(CommandPalettePresentation.highlight(level: .actions, selectedID: "x") == "x")
        #expect(CommandPalettePresentation.highlight(level: .confirmation, selectedID: "x") == "x")
        #expect(CommandPalettePresentation.highlight(level: .notice, selectedID: "x") == nil)
        #expect(CommandPalettePresentation.generation(forQuery: "abc") == CommandPalettePresentation.generation(forQuery: "abc"))
    }

    @Test("a row tells VoiceOver what it is, what Return does, and what else it offers")
    func rowDescriptions() throws {
        let harness = harness()
        let localize: @MainActor (String) -> String = { $0 }
        harness.model.query = "safari"
        let app = try #require(harness.model.results.first { $0.kind == .application })
        let appRow = CommandRowDescription(result: app, isSelected: true, localize: localize)
        #expect(appRow.label.hasPrefix("Safari"))
        #expect(appRow.hint == "Open Application")
        #expect(appRow.isSelected)
        #expect(appRow.actions == ["Show in Finder", "Copy Path", "Add to Favourites"])

        harness.model.query = "pause"
        let blocked = try #require(harness.model.results.first { $0.block != nil })
        let blockedRow = CommandRowDescription(result: blocked, isSelected: false, localize: localize)
        // The reason and the state are words in the label, not a colour.
        #expect(blockedRow.label.contains("Clipboard is off"))
        #expect(blockedRow.label.contains("Not available now"))
        #expect(blockedRow.hint == "Press Return to see why")
        #expect(!blockedRow.isSelected)

        harness.model.query = "left half"
        let locked = try #require(harness.model.results.first { $0.block != nil })
        #expect(CommandRowDescription(result: locked, isSelected: false, localize: localize).hint == "Press Return to see how to allow it")

        harness.model.query = "12 / (4 - 4)"
        let invalid = try #require(harness.model.results.first)
        #expect(CommandRowDescription(result: invalid, isSelected: false, localize: localize).hint.isEmpty)
        #expect(CommandPalettePresentation.quickPickKeys(index: 0, result: invalid) == nil)
        #expect(CommandPalettePresentation.quickPickKeys(index: 2, result: app) == "⌘3")
        #expect(CommandPalettePresentation.quickPickKeys(index: 9, result: app) == nil)
    }

    @Test("the footer shows the keys of the level and of the selection")
    func hints() throws {
        let harness = harness()
        typealias P = CommandPalettePresentation
        harness.model.query = "safari"
        let app = try #require(harness.model.selectedResult)
        #expect(P.hints(level: .results, selected: app, confirmation: nil, notice: nil).map(\.label) == ["Open Application", "Actions", "Favourite"])
        harness.model.query = "pause"
        let blocked = try #require(harness.model.results.first { $0.block != nil })
        // A blocked command does not promise to run.
        #expect(P.hints(level: .results, selected: blocked, confirmation: nil, notice: nil).map(\.label) == ["Show Why", "Actions"])
        #expect(P.hints(level: .results, selected: nil, confirmation: nil, notice: nil).isEmpty)
        #expect(P.hints(level: .actions, selected: app, confirmation: nil, notice: nil).first?.keys == ["↩"])
        #expect(P.hints(level: .confirmation, selected: app, confirmation: .cancel, notice: nil).first?.label == "Cancel")
        #expect(P.hints(level: .confirmation, selected: app, confirmation: .confirm, notice: nil).first?.label == "Run")
        #expect(P.hints(level: .notice, selected: app, confirmation: nil, notice: .permission(.accessibility)).map(\.label) == ["Open System Settings"])
        #expect(P.hints(level: .notice, selected: app, confirmation: nil, notice: .failure).isEmpty)
    }

    @Test("a destructive command is asked about in the place of its row, Cancel first")
    func confirmation() throws {
        let harness = harness()
        harness.model.query = "clear"
        harness.model.handle(.activate)
        let pending = try #require(harness.model.confirmation)
        #expect(harness.model.level == .confirmation)
        #expect(pending.choice == .cancel)
        // The same row, the same highlight.
        #expect(CommandPalettePresentation.highlight(level: .confirmation, selectedID: harness.model.selectedID) == pending.result.id)
        #expect(CommandPalettePresentation.confirmationSubject(pending.result.title) == "Clear Clipboard History")
        #expect(CommandPalettePresentation.confirmationSubject(" Empty the Bin... ") == "Empty the Bin")
        #expect(CommandPalettePresentation.symbol(of: pending.result) == "gear")
    }

    @Test("blocked, locked and failed are three words and three glyphs, and each notice is said")
    func notices() throws {
        let kinds: [CommandNotice.Kind] = [.unavailable, .permission(.accessibility), .failure]
        let presentations = kinds.map(CommandNoticePresentation.init)
        #expect(Set(presentations.map(\.heading)).count == 3)
        #expect(Set(presentations.map(\.pill)).count == 3)
        #expect(Set(presentations.map(\.symbol)).count == 3)
        #expect(presentations.map(\.hasAction) == [false, true, false])

        let harness = harness()
        harness.model.query = "left half"
        harness.model.handle(.activate)
        let notice = try #require(harness.model.notice)
        #expect(CommandPalettePresentation.area(level: harness.model.level, state: harness.model.state) == .notice)
        let said = CommandPalettePresentation.announcement(for: notice) { $0 }
        #expect(said.hasPrefix("Permission needed. Window: Left Half. "))
        #expect(said.contains("Accessibility"))
    }

    @Test("sections have headers, the mark goes to MONO's own commands, the menu has its keys")
    func sectionsAndMenu() throws {
        typealias P = CommandPalettePresentation
        #expect(P.headerTitle(of: .results) == "Results")
        #expect(P.headerTitle(of: .recents) == "Recently Used")
        let harness = harness()
        harness.model.query = "mono control"
        let own = try #require(harness.model.results.first { $0.id == "action:app.settings" })
        #expect(P.isMonoCommand(own))
        harness.model.query = "island"
        let island = try #require(harness.model.results.first { $0.id == "action:island.toggle" })
        #expect(!P.isMonoCommand(island))
        let one = CommandSection(id: .results, results: [own])
        #expect(P.headerCount(of: one) == nil)
        #expect(P.headerCount(of: CommandSection(id: .results, results: [own, island])) == 2)
        #expect(P.headerCount(of: CommandSection(id: .calculator, results: [own, island])) == nil)
        #expect(P.firstIndex(of: .files, in: [one, CommandSection(id: .files, results: [island])]) == 1)
        let items = P.menuItems(for: [.openApplication, .revealInFinder, .copyPath, .addFavourite])
        #expect(items.map(\.keys) == [["⌘", "1"], ["⌘", "2"], ["⌘", "3"], ["⌘", "4"]])
        #expect(items.map(\.startsGroup) == [false, false, false, true])
    }

    @Test("the count is said once the list holds, and not while nothing is typed or still searching")
    func settledAnnouncement() {
        typealias P = CommandPalettePresentation
        let plain: (String) -> String = { $0 }
        #expect(P.settledAnnouncement(query: "", count: 4, state: .results, localize: plain) == nil)
        #expect(P.settledAnnouncement(query: "a", count: 1, state: .results, localize: plain) == "1 result")
        #expect(P.settledAnnouncement(query: "a", count: 4, state: .results, localize: plain) == "4 results")
        #expect(P.settledAnnouncement(query: "a", count: 0, state: .noResults, localize: plain) == "No results")
        #expect(P.settledAnnouncement(query: "a", count: 0, state: .searching, localize: plain) == nil)
        #expect(P.settledAnnouncement(query: "a", count: 0, state: .pending, localize: plain) == nil)
        #expect(P.settledKey(query: "a", count: 1, state: .results) != P.settledKey(query: "a", count: 2, state: .results))
    }

    @Test("QA3-73: the row the cursor rests on is said with the count; a confirmation says its question")
    func announcementsOfThePassB() {
        let plain: (String) -> String = { $0 }
        typealias P = CommandPalettePresentation
        #expect(
            P.settledAnnouncement(query: "not", count: 4, state: .results, selected: "Notes, Application", localize: plain)
                == "4 results. Notes, Application"
        )
        #expect(P.settledAnnouncement(query: "12*4", count: 1, state: .results, selected: "12 × 4 = 48", localize: plain) == "1 result. 12 × 4 = 48")
        #expect(P.settledAnnouncement(query: "a", count: 2, state: .results, selected: "", localize: plain) == "2 results")
        #expect(P.settledAnnouncement(query: "zzz", count: 0, state: .noResults, selected: "ignored", localize: plain) == "No results")
        #expect(P.settledAnnouncement(query: "", count: 4, state: .results, selected: "Notes", localize: plain) == nil)

        let cancel = P.confirmationAnnouncement(title: "Clear Clipboard History…", isCancelSelected: true, localize: plain)
        #expect(cancel.hasPrefix("Run “Clear Clipboard History”?"), "\(cancel)")
        #expect(cancel.contains("cannot be undone") && cancel.hasSuffix("Cancel"))
        let run = P.confirmationAnnouncement(title: "Clear Clipboard History…", isCancelSelected: false, localize: plain)
        #expect(run.hasSuffix("Run"))
    }

    @Test("the results area keeps one height for every state, on a large display and on a small one")
    func metrics() {
        let large = CommandPaletteMetrics.resultsHeightRange(paletteHeight: CommandPanelLayout.idealSize.height)
        let state: CGFloat = 176
        let tallest: CGFloat = 374
        #expect(large.lowerBound == state)
        #expect(large.upperBound == tallest)
        // A display too small for a state: the area takes what there is.
        let small = CommandPaletteMetrics.resultsHeightRange(paletteHeight: CommandPanelLayout.minimumSize.height)
        #expect(small.lowerBound == small.upperBound)
        let smallest: CGFloat = 66
        let chrome: CGFloat = 94
        #expect(small.upperBound == smallest)
        #expect(CommandPaletteMetrics.chromeHeight == chrome)
        // Nine rows and their header fit without scrolling at the ideal size? They do not: it scrolls, by design.
        let nine = CommandPaletteMetrics.listHeight(sections: [(true, 9)], rowHeight: 44, showsNote: false)
        // Typed here: the comparison is between two CGFloat values.
        let expectedNine: CGFloat = 436
        #expect(nine == expectedNine)
        #expect(nine > large.upperBound)
        // Seven do.
        #expect(CommandPaletteMetrics.listHeight(sections: [(true, 7)], rowHeight: 44, showsNote: false) <= large.upperBound)
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCore
import Observation

/// A key press the palette understands. Everything else goes to the search field.
public enum CommandPaletteKey: Equatable, Sendable {
    case moveUp, moveDown, moveLeft, moveRight
    /// Return.
    case activate
    case escape
    /// Tab: from the results to the actions of the selected result, and back.
    case nextStop
    /// Shift-Tab: the same stops, the other way.
    case previousStop
    /// ⌘K.
    case showActions
    /// ⌘D.
    case toggleFavourite
    /// ⌘1 … ⌘9: run the nth visible row. 1-based.
    case quickPick(Int)

    /// Position-based codes of the top-row digits, so ⌘1 works on layouts
    /// where digits need Shift (AZERTY).
    private static let digitKeyCodes: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]

    public init?(keyCode: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags) {
        let flags = modifiers.intersection([.command, .control, .option, .shift])
        switch (keyCode, flags) {
        case (126, []): self = .moveUp
        case (125, []): self = .moveDown
        case (123, []): self = .moveLeft
        case (124, []): self = .moveRight
        case (36, []), (76, []): self = .activate
        case (53, []): self = .escape
        case (48, []): self = .nextStop
        case (48, [.shift]): self = .previousStop
        default:
            let character = characters?.lowercased()
            if flags == [.command], let digit = Self.digitKeyCodes[keyCode] {
                self = .quickPick(digit)
            } else if flags == [.command], character == "k" {
                self = .showActions
            } else if flags == [.command], character == "d" {
                self = .toggleFavourite
            } else if flags == [.control], character == "n" {
                self = .moveDown
            } else if flags == [.control], character == "p" {
                self = .moveUp
            } else {
                return nil
            }
        }
    }

    public init?(event: NSEvent) {
        guard event.type == .keyDown else { return nil }
        self.init(
            keyCode: event.keyCode,
            characters: event.charactersIgnoringModifiers,
            modifiers: event.modifierFlags
        )
    }
}

/// State and behaviour of the palette: the query, the results, the selection,
/// the sub-levels, and what Return does. It holds no window and no view, so
/// all of it is unit-tested.
///
/// Typing never runs anything. Only `activate`, reached by Return or a click,
/// launches, opens, copies or runs.
@MainActor
@Observable
public final class CommandPaletteModel {
    /// Applications and commands listed for one query. Nine, so each has a ⌘-digit.
    public static let maximumResults = 9
    /// Rows per section when nothing is typed.
    public static let maximumSuggestions = 6

    public var query = "" {
        didSet { if query != oldValue { search() } }
    }

    public private(set) var sections: [CommandSection] = []
    public private(set) var selectedID: String?
    public private(set) var level = CommandLevel.results
    /// The actions of the selected result, while `level` is `.actions`.
    public private(set) var secondaryActions: [CommandSecondaryAction] = []
    public private(set) var selectedActionIndex = 0
    public private(set) var confirmation: CommandConfirmation?
    public private(set) var notice: CommandNotice?
    public private(set) var fileSearch = CommandFileSearchState.idle
    /// A command is running; Return waits for it.
    public private(set) var isRunningAction = false
    public private(set) var isPresented = false
    /// Increases when the search field must take the keyboard focus.
    public private(set) var focusRequest = 0
    /// Width of the palette and the most height it may take, set by the
    /// window for the screen it is on.
    public var paletteSize = CommandPanelLayout.idealSize

    @ObservationIgnored public let icons: CommandIconCache
    /// Asked to close the palette. The owner hides the window and then calls
    /// `didDismiss()`.
    @ObservationIgnored public var onClose: (@MainActor (CommandCloseReason) -> Void)?
    /// An application or a file could not be opened after the palette closed.
    @ObservationIgnored public var onOpenFailure: (@MainActor (CommandNotice) -> Void)?
    /// How long the synchronous part of a search took, and how long the
    /// file search took. For diagnostics; durations only.
    @ObservationIgnored public var onSearchMeasured: (@MainActor (Duration) -> Void)?
    @ObservationIgnored public var onFileSearchMeasured: (@MainActor (Duration) -> Void)?

    @ObservationIgnored private let environment: CommandEnvironment
    @ObservationIgnored private let settings: CommandSettings
    @ObservationIgnored private let usage: CommandUsageStore
    @ObservationIgnored private let actions: ModuleActionRegistry

    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var presentation = 0
    @ObservationIgnored private var fileTask: Task<Void, Never>?
    @ObservationIgnored private var slowTask: Task<Void, Never>?
    @ObservationIgnored private var workTask: Task<Void, Never>?
    @ObservationIgnored private var workCount = 0
    @ObservationIgnored private var immediateSections: [CommandSection] = []
    @ObservationIgnored private var fileResults: [CommandResult] = []
    @ObservationIgnored private var applicationCandidates: [CommandCandidate] = []
    @ObservationIgnored private var candidateApplications: [CommandApplication] = []
    @ObservationIgnored private var actionCandidates: [CommandCandidate] = []
    @ObservationIgnored private var candidateActions: [ModuleAction] = []
    @ObservationIgnored private let clock = ContinuousClock()

    public init(
        environment: CommandEnvironment,
        settings: CommandSettings,
        usage: CommandUsageStore,
        actions: ModuleActionRegistry,
        icons: CommandIconCache? = nil
    ) {
        self.environment = environment
        self.settings = settings
        self.usage = usage
        self.actions = actions
        self.icons = icons ?? CommandIconCache(workspace: environment.workspace)
    }

    // MARK: Presentation

    /// Resets the palette for a new opening: empty query, favourites and
    /// recents listed, the search field focused.
    public func prepareForPresentation() {
        presentation += 1
        isPresented = true
        focusRequest += 1
        level = .results
        notice = nil
        confirmation = nil
        secondaryActions = []
        rebuildApplicationCandidates()
        if query.isEmpty { search() } else { query = "" }
    }

    /// The list of installed applications changed while the palette is open.
    public func applicationsDidChange() {
        rebuildApplicationCandidates()
        if isPresented { search(keepingSelection: true) }
    }

    /// Frees what the palette holds. Called when it has closed.
    public func didDismiss() {
        isPresented = false
        generation += 1
        cancelSearches()
        // A command or an opening in flight is left to finish: closing the
        // palette is how most of them start.
        isRunningAction = false
        sections = []
        immediateSections = []
        fileResults = []
        selectedID = nil
        level = .results
        notice = nil
        confirmation = nil
        secondaryActions = []
        fileSearch = .idle
        query = ""
    }

    /// A copy of what the palette shows now, for the image that fades after
    /// the palette has closed and this model has been emptied. It is never
    /// presented: it searches nothing, runs nothing and calls nobody. It
    /// lives as long as the fade.
    func frozenForExit() -> CommandPaletteModel {
        let copy = CommandPaletteModel(
            environment: environment, settings: settings, usage: usage, actions: actions, icons: icons
        )
        copy.query = query // searches nothing: the copy is not presented
        copy.sections = sections
        copy.selectedID = selectedID
        copy.level = level
        copy.secondaryActions = secondaryActions
        copy.selectedActionIndex = selectedActionIndex
        copy.confirmation = confirmation
        copy.notice = notice
        copy.fileSearch = fileSearch
        copy.isRunningAction = isRunningAction
        copy.focusRequest = focusRequest
        copy.paletteSize = paletteSize
        return copy
    }

    /// Stops what is in flight and drops the caches. For `stop` and `suspend`.
    public func tearDown() {
        didDismiss()
        workTask?.cancel()
        workTask = nil
        applicationCandidates = []
        candidateApplications = []
        actionCandidates = []
        candidateActions = []
        icons.removeAll()
    }

    /// Shows a message in a palette that is open (after a failed opening).
    public func show(_ notice: CommandNotice) {
        self.notice = notice
        level = .notice
    }

    /// True while a search, a command or an opening is in flight.
    public var isBusy: Bool { fileTask != nil || slowTask != nil || workTask != nil }

    /// Waits for whatever is in flight. For tests and measurements.
    public func waitUntilIdle() async {
        while true {
            let pending = [fileTask, workTask].compactMap { $0 }
            if pending.isEmpty { return }
            for task in pending { await task.value }
            await Task.yield()
        }
    }

    // MARK: Derived state

    public var results: [CommandResult] { sections.flatMap(\.results) }

    public var selectedResult: CommandResult? {
        guard let selectedID else { return nil }
        return results.first { $0.id == selectedID }
    }

    public var state: CommandPaletteState {
        if !sections.isEmpty { return .results }
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .hint }
        switch fileSearch {
        case .waiting: return .pending
        case .slow: return .searching
        case .unavailable: return .filesUnavailable
        case .idle, .finished: return .noResults
        }
    }

    // MARK: Searching

    private func cancelSearches() {
        fileTask?.cancel()
        fileTask = nil
        slowTask?.cancel()
        slowTask = nil
        environment.files.cancelAll()
    }

    private func rebuildApplicationCandidates() {
        let applications = settings.searchesApplications ? environment.applications.applications : []
        guard applications != candidateApplications || applicationCandidates.isEmpty else { return }
        candidateApplications = applications
        applicationCandidates = applications.map {
            CommandCandidate(
                id: CommandResult.identifier(forApplication: $0.id), title: $0.name, alternateTitles: $0.alternateNames
            )
        }
    }

    /// Recomputes everything for the current query. Applications, commands
    /// and the calculator answer at once; files follow after a pause.
    private func search(keepingSelection: Bool = false) {
        guard isPresented else { return }
        generation += 1
        cancelSearches()
        if !keepingSelection {
            level = .results
            notice = nil
            confirmation = nil
            secondaryActions = []
        }
        let started = clock.now
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        fileResults = []

        if text.isEmpty {
            immediateSections = suggestions()
            fileSearch = .idle
        } else {
            var built: [CommandSection] = []
            let isCalculation = settings.calculates && Calculator.looksLikeExpression(text)
            if isCalculation { built.append(calculatorSection(for: text)) }
            let ranked = rankedResults(for: text)
            if !ranked.isEmpty { built.append(CommandSection(id: .results, results: ranked)) }
            immediateSections = built
            let normalised = CommandMatcher.normalise(text)
            if settings.searchesFiles, !isCalculation,
               normalised.count >= environment.timings.minimumFileQueryLength {
                fileSearch = .waiting
                startFileSearch(for: text, token: generation)
            } else {
                fileSearch = .idle
            }
        }
        publish(keepingSelection: keepingSelection)
        onSearchMeasured?(clock.now - started)
    }

    private func publish(keepingSelection: Bool) {
        var all = immediateSections
        if !fileResults.isEmpty { all.append(CommandSection(id: .files, results: fileResults)) }
        sections = all
        let rows = results
        if keepingSelection, let selectedID, rows.contains(where: { $0.id == selectedID }) { return }
        // A row that does nothing (a calculation error) is never selected by default.
        selectedID = rows.first(where: \.isActionable)?.id
    }

    private func usageRecord(for id: String) -> CommandUsageRecord? {
        guard let record = usage.record(for: id) else { return nil }
        if settings.keepsRecents { return record }
        // Recents are switched off: only the pin counts.
        return record.isFavourite ? CommandUsageRecord(isFavourite: true) : nil
    }

    private func rankedResults(for text: String) -> [CommandResult] {
        let registered = settings.searchesCommands ? listedActions() : []
        var candidates = settings.searchesApplications ? applicationCandidates : []
        let applicationCount = candidates.count
        candidates.append(contentsOf: actionCandidates(for: registered))
        let ranked = CommandRanker.rank(
            query: text, candidates: candidates, usage: { self.usageRecord(for: $0) },
            now: environment.now(), limit: Self.maximumResults
        )
        return ranked.map { entry in
            if entry.index < applicationCount {
                return result(for: candidateApplications[entry.index], ranges: entry.titleRanges, score: entry.score)
            }
            return result(for: registered[entry.index - applicationCount], ranges: entry.titleRanges, score: entry.score)
        }
    }

    /// The searchable form of the registered actions, rebuilt only when the
    /// registry changed since the last key press.
    private func actionCandidates(for registered: [ModuleAction]) -> [CommandCandidate] {
        if registered == candidateActions { return actionCandidates }
        let localize = environment.localize
        candidateActions = registered
        actionCandidates = registered.map { action in
            CommandCandidate(
                id: CommandResult.identifier(forAction: action.id),
                title: localize(action.title),
                alternateTitles: [action.title],
                keywords: action.keywords + action.keywords.map { localize($0) }
            )
        }
        return actionCandidates
    }

    /// The actions the palette lists: all of them except Command's own
    /// "show the palette", which is pointless from inside it.
    private func listedActions() -> [ModuleAction] {
        actions.actions.filter { $0.owner != .command }
    }

    private func suggestions() -> [CommandSection] {
        var built: [CommandSection] = []
        let registered = settings.searchesCommands ? listedActions() : []
        let applications = settings.searchesApplications ? environment.applications.applications : []

        func resolve(_ id: String) -> CommandResult? {
            if id.hasPrefix("app:") {
                let identifier = String(id.dropFirst(4))
                return applications.first { $0.id == identifier }.map { result(for: $0) }
            }
            if id.hasPrefix("action:") {
                let identifier = String(id.dropFirst(7))
                return registered.first { $0.id == identifier }.map { result(for: $0) }
            }
            return nil
        }

        // What is no longer installed or registered is skipped, not forgotten:
        // it comes back with its application or its module.
        let favourites = usage.favourites.compactMap(resolve).prefix(Self.maximumSuggestions)
        if !favourites.isEmpty { built.append(CommandSection(id: .favourites, results: Array(favourites))) }
        if settings.keepsRecents {
            let recents = usage.recents()
                .filter { !usage.isFavourite($0) }
                .compactMap(resolve)
                .prefix(Self.maximumSuggestions)
            if !recents.isEmpty { built.append(CommandSection(id: .recents, results: Array(recents))) }
        }
        if built.isEmpty, !registered.isEmpty {
            // First opening: show what MONO can do.
            var commands = registered.map { result(for: $0) }
            commands.sort { lhs, rhs in
                let order = lhs.title.localizedStandardCompare(rhs.title)
                return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
            }
            commands = Array(commands.prefix(Self.maximumSuggestions))
            built.append(CommandSection(id: .commands, results: commands))
        }
        return built
    }

    private func calculatorSection(for text: String) -> CommandSection {
        let row: CommandResult
        switch Calculator.evaluate(text, locale: environment.locale()) {
        case .success(let value):
            row = CommandResult(
                id: CommandResult.calculationIdentifier, kind: .calculation,
                title: value.formatted, subtitle: text,
                icon: .symbol("equal"), payload: .calculation(expression: text, result: value)
            )
        case .failure(let error):
            row = CommandResult(
                id: CommandResult.calculationIdentifier, kind: .calculation,
                title: environment.localize(error.message), subtitle: text,
                icon: .symbol("equal"), payload: .calculationError(expression: text, error: error)
            )
        }
        return CommandSection(id: .calculator, results: [row])
    }

    private func startFileSearch(for text: String, token: Int) {
        let timings = environment.timings
        let request = FileSearchRequest(
            text: text, scope: settings.fileScope,
            limit: settings.effectiveMaxFileResults, timeBudget: timings.fileTimeBudget
        )
        fileTask = Task { [weak self] in
            if timings.fileDebounce > .zero { try? await Task.sleep(for: timings.fileDebounce) }
            guard let self, !Task.isCancelled, token == self.generation else { return }
            let started = self.clock.now
            self.slowTask = Task { [weak self] in
                try? await Task.sleep(for: timings.slowSearchDelay)
                guard let self, !Task.isCancelled, token == self.generation, self.fileSearch == .waiting else { return }
                self.fileSearch = .slow
            }
            let outcome = await self.environment.files.search(request)
            // The text changed, or the palette closed, while the index was
            // answering: this answer is for a question nobody is asking.
            guard token == self.generation, !Task.isCancelled else { return }
            self.slowTask?.cancel()
            self.slowTask = nil
            self.fileTask = nil
            self.onFileSearchMeasured?(self.clock.now - started)
            switch outcome {
            case .unavailable:
                self.fileSearch = .unavailable
            case .hits(let hits, let isComplete):
                self.fileResults = self.rankedFiles(hits, for: text, limit: request.limit)
                self.fileSearch = .finished(isComplete: isComplete)
            }
            self.publish(keepingSelection: true)
        }
    }

    private func rankedFiles(_ hits: [CommandFileHit], for text: String, limit: Int) -> [CommandResult] {
        let candidates = hits.map {
            CommandCandidate(id: CommandResult.identifier(forFile: $0.path), title: $0.name)
        }
        return CommandRanker.rank(query: text, candidates: candidates, limit: limit).map { entry in
            let hit = hits[entry.index]
            return CommandResult(
                id: entry.id, kind: .file, title: hit.name,
                subtitle: CommandFormat.fileSubtitle(kind: hit.kind, path: hit.path),
                titleRanges: entry.titleRanges,
                icon: .file(name: hit.name, isFolder: hit.isFolder),
                payload: .file(hit), score: entry.score
            )
        }
    }

    // MARK: Building rows

    private func result(for application: CommandApplication, ranges: [Range<Int>] = [], score: Int = 0) -> CommandResult {
        let id = CommandResult.identifier(forApplication: application.id)
        return CommandResult(
            id: id, kind: .application, title: application.name,
            subtitle: environment.localize("Application"), titleRanges: ranges,
            icon: .application(path: application.path), payload: .application(application),
            isFavourite: usage.isFavourite(id), score: score
        )
    }

    private func result(for action: ModuleAction, ranges: [Range<Int>] = [], score: Int = 0) -> CommandResult {
        let id = CommandResult.identifier(forAction: action.id)
        let localize = environment.localize
        let block = Self.block(for: actions.availability(of: action.id))
        let subtitle: String
        switch block {
        case .unavailable(let reason): subtitle = localize(reason)
        case .permissionRequired(let kind): subtitle = CommandFormat.permissionSubtitle(kind, localize: localize)
        case nil: subtitle = action.subtitle.map { localize($0) } ?? CommandFormat.categoryTitle(action.category, localize: localize)
        }
        return CommandResult(
            id: id, kind: .command, title: localize(action.title), subtitle: subtitle, titleRanges: ranges,
            icon: .symbol(action.symbolName), payload: .action(action), block: block,
            isFavourite: usage.isFavourite(id), score: score
        )
    }

    static func block(for availability: ActionAvailability) -> CommandBlock? {
        switch availability {
        case .available: nil
        case .unavailable(let reason): .unavailable(reason: reason)
        case .permissionRequired(let kind): .permissionRequired(kind)
        }
    }

    // MARK: Keyboard

    /// Returns `true` when the key was consumed. A key that is not consumed
    /// goes to the search field (the left and right arrows move its caret).
    @discardableResult
    public func handle(_ key: CommandPaletteKey) -> Bool {
        switch level {
        case .results: return handleInResults(key)
        case .actions: return handleInActions(key)
        case .confirmation: return handleInConfirmation(key)
        case .notice: return handleInNotice(key)
        }
    }

    private func handleInResults(_ key: CommandPaletteKey) -> Bool {
        switch key {
        case .moveUp: moveSelection(by: -1)
        case .moveDown: moveSelection(by: 1)
        case .moveLeft, .moveRight: return false
        case .activate:
            if let result = selectedResult { activate(result) }
        case .escape: close(.escape)
        case .nextStop, .showActions, .previousStop:
            if let result = selectedResult { showActions(for: result) }
        case .toggleFavourite:
            if let result = selectedResult { toggleFavourite(result) }
        case .quickPick(let number):
            let rows = results
            if number >= 1, number <= rows.count { activate(rows[number - 1]) }
        }
        return true
    }

    private func handleInActions(_ key: CommandPaletteKey) -> Bool {
        switch key {
        case .moveUp: moveActionSelection(by: -1)
        case .moveDown: moveActionSelection(by: 1)
        case .moveLeft, .moveRight: return false
        case .activate:
            if let result = selectedResult, secondaryActions.indices.contains(selectedActionIndex) {
                perform(secondaryActions[selectedActionIndex], on: result)
            }
        case .escape, .nextStop, .previousStop, .showActions:
            backToResults()
        case .toggleFavourite:
            if let result = selectedResult {
                toggleFavourite(result)
                backToResults()
            }
        case .quickPick(let number):
            if let result = selectedResult, number >= 1, number <= secondaryActions.count {
                perform(secondaryActions[number - 1], on: result)
            }
        }
        return true
    }

    private func handleInConfirmation(_ key: CommandPaletteKey) -> Bool {
        guard var pending = confirmation else {
            backToResults()
            return true
        }
        switch key {
        case .moveUp, .moveDown, .moveLeft, .moveRight, .nextStop, .previousStop:
            pending.choice = pending.choice == .cancel ? .confirm : .cancel
            confirmation = pending
            environment.announce(environment.localize(pending.choice == .cancel ? "Cancel" : "Confirm"))
        case .activate:
            if pending.choice == .confirm { confirmPending() } else { backToResults() }
        case .escape:
            backToResults()
        case .showActions, .toggleFavourite, .quickPick:
            break
        }
        return true
    }

    private func handleInNotice(_ key: CommandPaletteKey) -> Bool {
        switch key {
        case .activate: performNoticeAction()
        case .moveLeft, .moveRight: return false
        // Tab and the arrows stay on the notice: its one control is the
        // button Return presses. Only Escape goes back (QA3-75).
        case .escape: backToResults()
        default: break
        }
        return true
    }

    /// Moves the selection, wrapping at both ends.
    public func moveSelection(by offset: Int) {
        let rows = results
        guard !rows.isEmpty else { return }
        let count = rows.count
        let current = rows.firstIndex { $0.id == selectedID } ?? (offset > 0 ? -1 : count)
        let next = ((current + offset) % count + count) % count
        selectedID = rows[next].id
        environment.announce(CommandFormat.accessibilityLabel(of: rows[next], localize: environment.localize))
    }

    public func select(_ result: CommandResult) {
        selectedID = result.id
    }

    private func moveActionSelection(by offset: Int) {
        let count = secondaryActions.count
        guard count > 0 else { return }
        selectedActionIndex = ((selectedActionIndex + offset) % count + count) % count
        environment.announce(environment.localize(secondaryActions[selectedActionIndex].title))
    }

    // MARK: Levels

    public func showActions(for result: CommandResult) {
        let offered = CommandSecondaryAction.actions(for: result)
        guard !offered.isEmpty else { return }
        selectedID = result.id
        secondaryActions = offered
        selectedActionIndex = 0
        level = .actions
        environment.announce(environment.localize(offered[0].title))
    }

    /// Leaves a sub-level for the list of results.
    public func backToResults() {
        level = .results
        confirmation = nil
        notice = nil
        secondaryActions = []
    }

    public func setConfirmationChoice(_ choice: CommandConfirmationChoice) {
        confirmation?.choice = choice
    }

    /// Runs the command waiting for a confirmation.
    public func confirmPending() {
        guard let pending = confirmation, case .action(let action) = pending.result.payload else {
            backToResults()
            return
        }
        confirmation = nil
        level = .results
        run(action, title: pending.result.title, confirmed: true)
    }

    /// The label of what Return does on the notice shown, as an English
    /// key; `nil` when Return only leaves the notice.
    public var noticeActionTitle: String? {
        guard case .permission(let kind) = notice?.kind else { return nil }
        return environment.permissionActionTitle(kind)
    }

    /// What Return does on a notice: for a missing permission, the next
    /// step the environment offers (System Settings, or the explanation of
    /// the module that uses the permission); otherwise just leaves the notice.
    public func performNoticeAction() {
        guard let notice else {
            backToResults()
            return
        }
        if case .permission(let kind) = notice.kind {
            environment.openPermissionSettings(kind)
            close(.handedOff)
        } else {
            backToResults()
        }
    }

    public func close(_ reason: CommandCloseReason) {
        onClose?(reason)
    }

    // MARK: Acting on a result

    /// What Return or a click does. The only way anything is launched,
    /// opened, copied or run.
    public func activate(_ result: CommandResult) {
        switch result.payload {
        case .application(let application):
            remember(result)
            close(.handedOff)
            let workspace = environment.workspace
            let title = result.title
            open(title: title, failure: "The application could not be opened") {
                await workspace.openApplication(atPath: application.path)
            }
        case .file(let hit) where hit.runsWhenOpened:
            // Opening it would run it. The palette shows where it is; running
            // it stays a deliberate act in the Finder, under macOS's own checks.
            close(.handedOff)
            environment.workspace.revealInFinder(path: hit.path)
        case .file(let hit):
            close(.handedOff)
            let workspace = environment.workspace
            open(title: result.title, failure: "The file could not be opened") {
                await workspace.openFile(atPath: hit.path)
            }
        case .calculation(_, let value):
            environment.pasteboard.write(value.formatted)
            close(.completedInPlace)
        case .calculationError:
            break
        case .action(let action):
            run(action, title: result.title, confirmed: false)
        }
    }

    public func perform(_ secondary: CommandSecondaryAction, on result: CommandResult) {
        switch secondary {
        case .openApplication, .openFile, .run, .copyResult:
            backToResults()
            activate(result)
        case .copyPlainNumber:
            if case .calculation(_, let value) = result.payload {
                environment.pasteboard.write(value.plain)
                close(.completedInPlace)
            }
        case .revealInFinder:
            guard let path = Self.path(of: result) else { return }
            close(.handedOff)
            environment.workspace.revealInFinder(path: path)
        case .copyPath:
            guard let path = Self.path(of: result) else { return }
            environment.pasteboard.write(path)
            close(.completedInPlace)
        case .addFavourite, .removeFavourite:
            toggleFavourite(result)
            backToResults()
        }
    }

    public func toggleFavourite(_ result: CommandResult) {
        guard result.isRememberable else { return }
        let wanted = !usage.isFavourite(result.id)
        guard usage.setFavourite(result.id, wanted) else {
            show(CommandNotice(
                kind: .failure, title: result.title,
                message: environment.localize("The list of favourites is full. Remove one to add another.")
            ))
            return
        }
        // The same query, with the pin taken into account.
        search(keepingSelection: true)
    }

    private static func path(of result: CommandResult) -> String? {
        switch result.payload {
        case .application(let application): application.path
        case .file(let hit): hit.path
        default: nil
        }
    }

    private func remember(_ result: CommandResult) {
        guard settings.keepsRecents, result.isRememberable else { return }
        usage.recordUse(of: result.id, at: environment.now())
    }

    /// Starts something that outlives the key press. `workTask` is the
    /// latest one, and is cleared when that one ends.
    private func startWork(_ operation: @escaping @MainActor (CommandPaletteModel) async -> Void) {
        workCount += 1
        let number = workCount
        workTask = Task { [weak self] in
            guard let self else { return }
            await operation(self)
            if self.workCount == number { self.workTask = nil }
        }
    }

    private func open(title: String, failure: String, _ operation: @escaping @MainActor () async -> Bool) {
        let message = environment.localize(failure)
        startWork { model in
            if await !operation() {
                model.onOpenFailure?(CommandNotice(kind: .failure, title: title, message: message))
            }
        }
    }

    /// Runs a command: never when it is blocked, and a destructive one only
    /// after the confirmation.
    private func run(_ action: ModuleAction, title: String, confirmed: Bool) {
        guard !isRunningAction else { return }
        // Read now, not when the row was built: a permission may have changed.
        switch actions.availability(of: action.id) {
        case .available:
            break
        case .unavailable(let reason):
            show(CommandNotice(kind: .unavailable, title: title, message: environment.localize(reason)))
            return
        case .permissionRequired(let kind):
            show(permissionNotice(kind, title: title))
            return
        }
        // An action that confirms itself (`ModuleAction.confirmsItself`) is
        // not asked about twice.
        if action.isDestructive, !confirmed, !action.confirmsItself {
            guard let result = results.first(where: { $0.id == CommandResult.identifier(forAction: action.id) })
                ?? selectedResult
            else { return }
            confirmation = CommandConfirmation(result: result)
            level = .confirmation
            environment.announce(environment.localize("Cancel"))
            return
        }
        isRunningAction = true
        let opening = presentation
        let registry = actions
        let identifier = CommandResult.identifier(forAction: action.id)
        startWork { model in
            let outcome = await registry.run(action.id)
            // The palette closed, or closed and opened again, meanwhile.
            guard model.isPresented, model.presentation == opening else {
                if outcome.isSuccess, model.settings.keepsRecents {
                    model.usage.recordUse(of: identifier, at: model.environment.now())
                }
                return
            }
            model.isRunningAction = false
            switch outcome {
            case .success:
                if model.settings.keepsRecents { model.usage.recordUse(of: identifier, at: model.environment.now()) }
                model.close(.handedOff)
            case .cancelled:
                break
            case .unavailable(let reason):
                model.show(CommandNotice(kind: .unavailable, title: title, message: model.environment.localize(reason)))
            case .permissionRequired(let kind):
                model.show(model.permissionNotice(kind, title: title))
            case .failed(let message):
                model.show(CommandNotice(kind: .failure, title: title, message: message))
            }
        }
    }

    private func permissionNotice(_ kind: PermissionKind, title: String) -> CommandNotice {
        CommandNotice(
            kind: .permission(kind), title: title,
            message: CommandFormat.permissionExplanation(kind, localize: environment.localize)
        )
    }
}

// MARK: - Icons

/// Bounded cache of the icons the list shows. Nothing is loaded until a row
/// asks for it.
@MainActor
public final class CommandIconCache {
    private let cache = NSCache<NSString, NSImage>()
    private let workspace: any CommandWorkspace

    public init(workspace: any CommandWorkspace, countLimit: Int = 96) {
        self.workspace = workspace
        cache.countLimit = countLimit
    }

    public func cached(_ icon: CommandIcon) -> NSImage? {
        switch icon {
        case .symbol: nil
        case .application(let path): cache.object(forKey: path as NSString)
        case .file(let name, let isFolder): workspace.fileTypeIcon(forName: name, isFolder: isFolder)
        }
    }

    public func image(for icon: CommandIcon) async -> NSImage? {
        if let image = cached(icon) { return image }
        guard case .application(let path) = icon, let image = await workspace.applicationIcon(atPath: path) else { return nil }
        cache.setObject(image, forKey: path as NSString)
        return image
    }

    public func removeAll() {
        cache.removeAllObjects()
    }
}

// MARK: - Texts

/// Text shown in a row or spoken by VoiceOver. Pure functions.
@MainActor
public enum CommandFormat {
    /// The header a command is filed under.
    public static func categoryTitle(_ category: ActionCategory, localize: @MainActor (String) -> String) -> String {
        // The heading is the category's own (`ActionCategory.title`), so a
        // module Command has never heard of needs no change here.
        localize(category.title)
    }

    public static func permissionName(_ kind: PermissionKind, localize: @MainActor (String) -> String) -> String {
        switch kind {
        case .accessibility: localize("Accessibility")
        case .screenRecording: localize("Screen Recording")
        case .inputMonitoring: localize("Input Monitoring")
        case .calendar: localize("Calendars")
        }
    }

    public static func permissionSubtitle(_ kind: PermissionKind, localize: @MainActor (String) -> String) -> String {
        String(format: localize("Needs the %@ permission"), permissionName(kind, localize: localize))
    }

    public static func permissionExplanation(_ kind: PermissionKind, localize: @MainActor (String) -> String) -> String {
        String(
            format: localize("This command needs the %@ permission. Allow MONO in System Settings ▸ Privacy & Security, then run it again."),
            permissionName(kind, localize: localize)
        )
    }

    /// "PDF document · ~/Documents/Invoices": the kind, then the folder.
    public nonisolated static func fileSubtitle(kind: String?, path: String, home: String = NSHomeDirectory()) -> String {
        var folder = (path as NSString).deletingLastPathComponent
        if folder == home {
            folder = "~"
        } else if folder.hasPrefix(home + "/") {
            folder = "~" + folder.dropFirst(home.count)
        }
        guard let kind, !kind.isEmpty else { return folder }
        return "\(kind) · \(folder)"
    }

    public static func accessibilityLabel(of result: CommandResult, localize: @MainActor (String) -> String) -> String {
        var parts = [result.title]
        if let subtitle = result.subtitle, !subtitle.isEmpty { parts.append(subtitle) }
        if result.isFavourite { parts.append(localize("Favourite")) }
        if result.block != nil { parts.append(localize("Not available now")) }
        return parts.joined(separator: ", ")
    }

    /// The title with its matched ranges, as pieces to draw.
    public nonisolated static func segments(of title: String, ranges: [Range<Int>]) -> [(text: String, isMatch: Bool)] {
        let characters = Array(title)
        var result: [(String, Bool)] = []
        var position = 0
        for range in ranges {
            let lower = min(max(range.lowerBound, position), characters.count)
            let upper = min(max(range.upperBound, lower), characters.count)
            if lower > position { result.append((String(characters[position..<lower]), false)) }
            if upper > lower { result.append((String(characters[lower..<upper]), true)) }
            position = upper
        }
        if position < characters.count { result.append((String(characters[position...]), false)) }
        return result
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Testing
@testable import MonoCommand

// QA, iteration 03, wave 2: the calculator against generated expressions and
// every locale of this Mac, what the palette remembers, and what a damaged
// preferences file does to it.
// Evidence class: simulated (pure functions, and the palette's model with
// fakes: no application is launched, no file opened, nothing copied).

/// The same deterministic generator as the Windows suites use.
private struct Generator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func next(below bound: Int) -> Int { Int(next() % UInt64(bound)) }
    mutating func pick<Element>(_ elements: [Element]) -> Element { elements[next(below: elements.count)] }
}

/// An expression as a tree, with its own evaluator: the reference the
/// calculator is compared with. It shares no code with `Calculator`.
private indirect enum Tree {
    case number(Int)
    case negate(Tree)
    case binary(Character, Tree, Tree)

    /// `nil` when the expression has no value the calculator may show: a
    /// division by zero, or a magnitude beyond its limit at any step.
    var value: Double? {
        switch self {
        case .number(let number):
            return Double(number)
        case .negate(let inner):
            return inner.value.map { -$0 }
        case .binary(let symbol, let left, let right):
            guard let a = left.value, let b = right.value else { return nil }
            let result: Double
            switch symbol {
            case "+": result = a + b
            case "-": result = a - b
            case "*": result = a * b
            default:
                guard b != 0 else { return nil }
                result = a / b
            }
            return abs(result) <= Calculator.maximumMagnitude ? result : nil
        }
    }

    /// Written with every operation in parentheses, so the text says the
    /// tree and nothing depends on precedence; operators and spaces vary.
    func text(_ generator: inout Generator) -> String {
        let space = generator.pick(["", " ", "  ", "\t"])
        switch self {
        case .number(let number):
            return String(number)
        case .negate(let inner):
            return generator.pick(["-", "−"]) + "(" + inner.text(&generator) + ")"
        case .binary(let symbol, let left, let right):
            let written: String = switch symbol {
            case "+": "+"
            case "-": generator.pick(["-", "−"])
            case "*": generator.pick(["*", "×", "·"])
            default: generator.pick(["/", "÷"])
            }
            return "(" + left.text(&generator) + space + written + space + right.text(&generator) + ")"
        }
    }

    static func random(_ generator: inout Generator, depth: Int) -> Tree {
        if depth == 0 || generator.next(below: 4) == 0 { return .number(generator.next(below: 21)) }
        if generator.next(below: 8) == 0 { return .negate(random(&generator, depth: depth - 1)) }
        return .binary(
            generator.pick(["+", "-", "*", "/"]),
            random(&generator, depth: depth - 1), random(&generator, depth: depth - 1)
        )
    }
}

@Suite("QA · Calculator: generated expressions, limits and locales")
struct CalculatorQATests {
    private let english = Locale(identifier: "en_US")
    private let french = Locale(identifier: "fr_FR")

    @Test("2 000 generated expressions agree with an independent evaluator, value for value and error for error")
    func generatedExpressions() {
        var generator = Generator(seed: 0xCA1C)
        var values = 0
        var errors = 0
        for _ in 0..<2_000 {
            let tree = Tree.random(&generator, depth: 4)
            let text = tree.text(&generator)
            guard text.count <= Calculator.maximumLength else { continue }
            switch (tree.value, Calculator.value(of: text, locale: english)) {
            case (let expected?, .success(let actual)):
                values += 1
                #expect(abs(actual - expected) <= 1e-9 * max(1, abs(expected)), "\(text)")
            case (nil, .failure):
                errors += 1
            case (let expected, let actual):
                Issue.record("\(text): expected \(String(describing: expected)), got \(actual)")
            }
        }
        // The generator must exercise both sides.
        #expect(values > 1_000 && errors > 20)
    }

    @Test("precedence without parentheses, against values worked out by hand", arguments: [
        ("1 + 2 * 3 - 4 / 2", 5.0),
        ("2 * 3 + 4 * 5", 26.0),
        ("100 / 10 / 5", 2.0),
        ("100 - 10 - 5", 85.0),
        ("2 + 3 * 4 ^ 2", 50.0),
        ("-3 ^ 2", -9.0),
        ("(-3) ^ 2", 9.0),
        ("2 ^ -1", 0.5),
        ("2 ^ 3 ^ 2", 512.0),
        ("- - 4", 4.0),
        ("-(2 + 3) * -2", 10.0),
        ("8 ÷ 4 × 2", 4.0),
        ("10 − 2 − 3", 5.0),
        ("50% * 50%", 0.25),
        ("200 + 10% + 10%", 242.0),
        ("200 - 50% - 50%", 50.0),
        ("10% of 50% of 400", 20.0),
        ("-10% of 200", -20.0),
        ("(10 + 5)% of 200", 30.0),
        ("1 / 4 * 4", 1.0),
    ])
    func precedence(text: String, expected: Double) throws {
        let value = try Calculator.value(of: text, locale: english).get()
        #expect(abs(value - expected) < 1e-9, "\(text) gave \(value)")
    }

    @Test("limits: 200 characters, 32 levels, 10¹⁵, and each has its own sentence")
    func limits() throws {
        // 100 ones: 199 characters.
        let longest = Array(repeating: "1", count: 100).joined(separator: "+")
        #expect(longest.count == 199)
        #expect(try Calculator.value(of: longest, locale: english).get() == 100)
        #expect(Calculator.value(of: longest + "+1", locale: english) == .failure(.tooLong))
        // A megabyte pasted by mistake is refused before anything is parsed.
        #expect(Calculator.value(of: String(repeating: "9", count: 1_000_000), locale: english) == .failure(.tooLong))

        func nested(_ levels: Int) -> String { String(repeating: "(", count: levels) + "1" + String(repeating: ")", count: levels) }
        #expect(try Calculator.value(of: nested(Calculator.maximumDepth), locale: english).get() == 1)
        #expect(Calculator.value(of: nested(Calculator.maximumDepth + 1), locale: english) == .failure(.tooDeep))
        #expect(Calculator.value(of: String(repeating: "-", count: 60) + "1", locale: english) == .failure(.tooDeep))
        #expect(Calculator.value(of: "2" + String(repeating: "^2", count: 60), locale: english).isFailure)

        #expect(try Calculator.value(of: "10^15", locale: english).get() == 1e15)
        #expect(Calculator.value(of: "10^15 + 1", locale: english) == .failure(.tooLarge))
        #expect(Calculator.value(of: "10^15 * 10 / 10", locale: english) == .failure(.tooLarge), "an intermediate value counts")
        #expect(Calculator.value(of: "9" + String(repeating: "0", count: 150), locale: english) == .failure(.tooLarge))
        #expect(Calculator.value(of: "10^400", locale: english) == .failure(.tooLarge))
        #expect(Calculator.value(of: "1/0", locale: english) == .failure(.divisionByZero))
        #expect(Calculator.value(of: "1/(2-2)", locale: english) == .failure(.divisionByZero))
        #expect(Calculator.value(of: "0^-1", locale: english) == .failure(.divisionByZero))
        #expect(Calculator.value(of: "5 / 0%", locale: english) == .failure(.divisionByZero))
        #expect(Calculator.value(of: "(-8)^0.5", locale: english) == .failure(.notANumber))
    }

    @Test("tiny values are shown, not rounded to zero, and the plain form can be typed back")
    func tinyValues() throws {
        let tiny = try Calculator.evaluate("10^-15", locale: english).get()
        #expect(tiny.plain == "0.000000000000001")
        let typedBack = try Calculator.value(of: tiny.plain + " * 1", locale: english).get()
        #expect(abs(typedBack - tiny.value) < 1e-24)
        #expect(try Calculator.evaluate("1/3", locale: english).get().plain == "0.3333333333")
        #expect(try Calculator.evaluate("2/3", locale: french).get().formatted == "0,6666666667")
        #expect(try Calculator.evaluate("0 * -1", locale: english).get().formatted == "0")
        #expect(try Calculator.evaluate("10^-300 * 10^-300", locale: english).get().formatted == "0")
    }

    @Test("QA3-57: spaces that group digits must group them by three, or the number is refused", arguments: [
        "1\u{00A0}00 + 1", "12\u{202F}34 + 1", "1\u{00A0}2345 + 1", "1234\u{00A0}567 + 1",
        "1\u{00A0}234,5\u{00A0}6 + 1", "1\u{00A0}234.567,8 + 1", "1\u{00A0}234,5,6 + 1",
    ])
    func malformedSpaceGrouping(text: String) {
        #expect(Calculator.value(of: text, locale: french) == .failure(.malformedNumber), "\(text.debugDescription)")
    }

    @Test("numbers grouped with spaces, as French and Swedish write them, are read")
    func spaceGrouping() throws {
        #expect(try Calculator.value(of: "1\u{202F}234\u{202F}567,5 + 0,5", locale: french).get() == 1_234_568)
        #expect(try Calculator.value(of: "12\u{00A0}345 * 2", locale: french).get() == 24_690)
        #expect(try Calculator.value(of: "1\u{00A0}234.5 * 2", locale: english).get() == 2_469)
        #expect(try Calculator.value(of: "999\u{00A0}999 + 1", locale: french).get() == 1_000_000)
    }

    @Test("a result shown in the user's format is read back as the same value in the usual locales", arguments: [
        "en_US", "en_GB", "fr_FR", "fr_CA", "de_DE", "es_ES", "it_IT", "pt_BR", "pt_PT", "nl_NL", "sv_SE", "pl_PL", "ja_JP",
    ])
    func copyResultRoundTrip(identifier: String) throws {
        let locale = Locale(identifier: identifier)
        for value in Self.roundTripValues {
            let shown = Calculator.format(value, locale: locale)
            let read = try Calculator.value(of: shown + " + 0", locale: locale).get()
            #expect(abs(read - value) <= 1e-9 * max(1, abs(value)), "\(identifier): \(value) shown as \(shown.debugDescription) read as \(read)")
        }
    }

    private static let roundTripValues: [Double] = [
        0, 0.5, -0.5, 1, 12, 123, 999, 1_000, 1_234, -1_234, 1.234, 12.345, 123.456, 1_234.5, 12_345.678,
        100_000, 999_999.999, 1_000_000, -1_234_567.891, 123_456_789.125, 1e15, 0.001, 0.000_123,
    ]

    @Test("in every locale of this Mac a shown result is read back as itself or refused, never as another number")
    func neverAnotherNumber() {
        var readBack = 0
        var refused: Set<String> = []
        for identifier in Locale.availableIdentifiers.sorted() {
            let locale = Locale(identifier: identifier)
            for value in Self.roundTripValues {
                let shown = Calculator.format(value, locale: locale)
                switch Calculator.value(of: shown + " + 0", locale: locale) {
                case .success(let read):
                    readBack += 1
                    #expect(abs(read - value) <= 1e-9 * max(1, abs(value)), "\(identifier): \(value) shown as \(shown.debugDescription) read as \(read)")
                case .failure:
                    refused.insert(identifier)
                }
            }
        }
        #expect(readBack > 1_000)
        // Known limit (QA3-59): locales that group with an apostrophe or by
        // lakh, or write other digits, cannot type a shown result back.
        #expect(refused.contains("de_CH") || refused.contains("en_IN") || refused.isEmpty)
    }

    @Test("the plain form uses a full stop and no grouping, whatever the locale")
    func plainForm() throws {
        for identifier in ["en_US", "fr_FR", "de_DE", "de_CH", "en_IN", "ar_SA", "hi_IN", "fa_IR"] {
            let result = try Calculator.evaluate("1234567 + 0.25", locale: Locale(identifier: identifier)).get()
            #expect(result.plain == "1234567.25", "\(identifier)")
        }
    }

    @Test("what is not arithmetic is not evaluated: words, paths, code, other digits")
    func notExpressions() {
        for text in [
            "rm -rf /", "$(whoami)", "`id`", "1; DROP TABLE", "system(\"ls\")", "2 + two", "0x10 + 1", "1e3 + 1",
            "١ + ٢", "２＋２", "a/b", "~/Documents/2024", "1 + 1 = 2", "sqrt(4)", "2**3", "1 +* 2", "3 % 2 mod",
            "{1+1}", "[1+1]", "1+1\u{0000}", "1_000 + 1", "1'000 + 1",
        ] {
            let recognised = Calculator.looksLikeExpression(text)
            let value = Calculator.value(of: text, locale: english)
            #expect(!recognised || value.isFailure, "\(text.debugDescription) gave \(value)")
        }
    }
}

private extension Result {
    var isFailure: Bool {
        if case .failure = self { return true }
        return false
    }
}

@MainActor
@Suite("QA · Command: what is remembered, and what a damaged list does")
struct CommandMemoryQATests {
    private static let oddPath = "/Users/someone/Applications/Odd Tool.app"

    @Test("QA3-54: an application without a bundle identifier is known by its path, and a path is never stored")
    func pathIdentifiersAreNotRemembered() async throws {
        let odd = CommandApplication(id: Self.oddPath, name: "Odd Tool", path: Self.oddPath)
        let harness = PaletteHarness(applications: Fixtures.applications + [odd])
        await harness.type("odd tool")
        let row = try #require(harness.model.results.first { $0.title == "Odd Tool" })

        #expect(!row.isRememberable)
        #expect(!CommandSecondaryAction.actions(for: row).contains(.addFavourite), "a favourite that cannot be kept is not offered")
        harness.model.toggleFavourite(row)
        #expect(harness.model.notice == nil)
        harness.model.activate(row)
        await settle()

        // It still opens.
        #expect(harness.workspace.openedApplications == [Self.oddPath])
        #expect(harness.usage.favourites.isEmpty)
        #expect(harness.usage.recentCount == 0)
        let stored = harness.preferences.data(forKey: "command.usage").map { String(decoding: $0, as: UTF8.self) } ?? ""
        #expect(!stored.contains("/Users"), "the usage list holds identifiers, never a path")
    }

    @Test("QA3-54: the store itself refuses a path, and drops one that an earlier version stored")
    func storeRefusesPaths() {
        #expect(!CommandUsageStore.canRemember("app:" + Self.oddPath))
        #expect(!CommandUsageStore.canRemember("action:../../etc/passwd"))
        #expect(CommandUsageStore.canRemember("app:com.apple.Safari"))
        #expect(CommandUsageStore.canRemember("action:windows.profile.7b0e7f64-1a0b-4b8b-9c9a-0d6c0d8a2a11"))

        let store = InMemoryPreferences()
        let json = """
        {"version":1,"favourites":["app:\(Self.oddPath)","app:com.apple.Safari"],
         "recents":[{"id":"app:\(Self.oddPath)","count":3,"lastUsed":1700000000},{"id":"app:com.apple.Notes","count":1,"lastUsed":1700000000}]}
        """
        store.set(Data(json.utf8), forKey: "command.usage")
        let usage = CommandUsageStore(preferences: store)
        #expect(usage.favourites == ["app:com.apple.Safari"])
        #expect(usage.recents() == ["app:com.apple.Notes"])
        #expect(!usage.setFavourite("app:" + Self.oddPath, true))
        usage.recordUse(of: "app:" + Self.oddPath, at: Fixtures.now)
        #expect(usage.recentCount == 1)
    }

    @Test("QA3-55: a stored count at the limit of an integer is bounded when read, and using the entry again is safe")
    func hugeStoredCount() throws {
        let store = InMemoryPreferences()
        let json = #"{"version":1,"favourites":[],"recents":[{"id":"app:com.apple.Safari","count":9223372036854775807,"lastUsed":1e300},{"id":"app:com.apple.Notes","count":-5,"lastUsed":-1e300}]}"#
        store.set(Data(json.utf8), forKey: "command.usage")
        let usage = CommandUsageStore(preferences: store)
        let count = try #require(usage.record(for: "app:com.apple.Safari")?.count)
        // Stops here before the fix: the next line would overflow.
        try #require(count <= 1_000_000, "a count is bounded when it is read")
        usage.recordUse(of: "app:com.apple.Safari", at: Fixtures.now)
        #expect((usage.record(for: "app:com.apple.Safari")?.count ?? 0) <= 1_000_000)
        #expect(usage.record(for: "app:com.apple.Notes") == nil, "a count that is not positive is not a use")
        // A date in the far future does not lift a result beyond the bound.
        #expect(CommandFrecency.boost(usage.record(for: "app:com.apple.Safari"), now: Fixtures.now) <= CommandFrecency.maximumBoost)
    }

    @Test("settings of the wrong type or out of range read as defaults and stay inside their bounds")
    func damagedSettings() {
        let store = InMemoryPreferences()
        store.set("yes", forKey: "command.searchesFiles")
        store.set(3, forKey: "command.calculates")
        store.set("everywhere", forKey: "command.fileScope")
        store.set("many", forKey: "command.maxFileResults")
        store.set("not data", forKey: "command.usage")
        var settings = CommandSettings(store: store)
        #expect(settings.searchesFiles && settings.calculates)
        #expect(settings.fileScope == .home)
        #expect(settings.effectiveMaxFileResults == 8)
        #expect(CommandUsageStore(preferences: store).favourites.isEmpty)
        for stored in [Int.max, Int.min, 0, -1, 51] {
            store.set(stored, forKey: "command.maxFileResults")
            settings = CommandSettings(store: store)
            #expect((1...50).contains(settings.effectiveMaxFileResults))
        }
    }

    @Test("a whole session leaves nothing typed or found in the preferences: only identifiers of applications and commands")
    func nothingTypedIsStored() async throws {
        let harness = PaletteHarness()
        harness.actions.register(action("island.toggle", "Toggle Island", owner: .island)) { () async -> ActionResult in .success() }
        let markers = ["zzqa-typed", "Bulletin de salaire", "/Users/someone/Documents/Privé", "31337"]
        harness.files.immediate = .hits([
            CommandFileHit(path: "/Users/someone/Documents/Privé/Bulletin de salaire zzqa-typed.pdf", name: "Bulletin de salaire zzqa-typed.pdf", kind: "PDF"),
        ], isComplete: true)

        await harness.type("zzqa-typed bulletin")
        let file = try #require(harness.model.results.first { $0.kind == .file })
        harness.model.toggleFavourite(file)
        harness.model.perform(.copyPath, on: file)
        await settle()

        harness.model.prepareForPresentation()
        await harness.type("zzqa-typed bulletin")
        let again = try #require(harness.model.results.first { $0.kind == .file })
        harness.model.activate(again)
        await settle()

        harness.model.prepareForPresentation()
        await harness.type("31337 * 2")
        let calculation = try #require(harness.model.results.first { $0.kind == .calculation })
        harness.model.activate(calculation)
        await settle()

        harness.model.prepareForPresentation()
        await harness.type("safari")
        harness.model.handle(.activate)
        await settle()
        harness.model.prepareForPresentation()
        await harness.type("toggle island")
        harness.model.handle(.activate)
        await settle()

        // What the user did reached the fakes…
        #expect(harness.workspace.openedFiles.count == 1)
        #expect(harness.pasteboard.writes.count == 2)
        // …and the store holds two identifiers and nothing else.
        #expect(Set(harness.usage.recents()) == ["app:com.apple.Safari", "action:island.toggle"])
        var everything = ""
        for key in harness.preferences.allKeys().sorted() {
            everything += key + "="
            if let data = harness.preferences.data(forKey: key) { everything += String(decoding: data, as: UTF8.self) }
            if let text = harness.preferences.string(forKey: key) { everything += text }
            everything += "\n"
        }
        for marker in markers {
            #expect(!everything.contains(marker), "\(marker) was stored")
        }
        #expect(!everything.lowercased().contains("file:"))
    }
}

@MainActor
@Suite("QA · Command palette: stale rows, odd files, and what Return may do")
struct CommandPaletteQATests {
    @Test("⌘-digit pressed right after the text changed acts on the new list, never on the row that was there")
    func quickPickAfterTheTextChanged() async {
        let harness = PaletteHarness()
        await harness.type("saf")
        #expect(harness.titles.first == "Safari")
        // No pause between the key that changes the text and the shortcut.
        harness.model.query = "mail"
        harness.model.handle(.quickPick(1))
        await settle()
        #expect(harness.workspace.openedApplications == ["/Applications/Mail.app"])
    }

    @Test("files found for an older text are gone the instant the text changes, also while the index is still answering")
    func staleFilesCannotBeActivated() async {
        let harness = PaletteHarness()
        harness.files.immediate = .hits([Fixtures.file("zzreport one.pdf"), Fixtures.file("zzreport two.pdf")], isComplete: true)
        await harness.type("zzreport")
        #expect(harness.model.results.filter { $0.kind == .file }.count == 2)

        // The index does not answer the next question.
        harness.files.immediate = nil
        harness.model.query = "zzrepor"
        #expect(harness.model.results.allSatisfy { $0.kind != .file })
        harness.model.handle(.activate)
        harness.model.handle(.quickPick(1))
        harness.model.handle(.quickPick(2))
        await settle()
        #expect(harness.workspace.openedFiles.isEmpty)
        #expect(harness.workspace.revealed.isEmpty)
        // Ends the search the fake index is still holding.
        harness.model.didDismiss()
    }

    @Test("typing alone never opens, runs, copies or stores anything, whatever is typed")
    func typingRunsNothing() async {
        let harness = PaletteHarness()
        let runs = Recorder<String>()
        harness.actions.register(action("clipboard.clear", "Clear Clipboard History", owner: .clipboard, destructive: true)) { () async -> ActionResult in
            runs.record("clear")
            return .success()
        }
        harness.files.immediate = .hits([Fixtures.file("run me.command", kind: "Shell script")], isComplete: true)
        for text in ["s", "sa", "safari", "clear", "clear clipboard history", "run me", "2+2", "1/0", "$(open -a Calculator)", "mono://action/clipboard.clear", "\n", "\u{1B}"] {
            await harness.type(text)
        }
        #expect(harness.workspace.isUntouched)
        #expect(harness.pasteboard.writes.isEmpty)
        #expect(runs.values.isEmpty)
        #expect(harness.closes.values.isEmpty)
        #expect(harness.usage.recentCount == 0)
        #expect(harness.preferences.data(forKey: "command.usage") == nil)
    }

    @Test("paths with quotes, line breaks, wildcards and other scripts reach the system exactly as the index gave them")
    func oddPaths() async throws {
        let names = [
            "it's \"quoted\".txt", "line\nbreak.txt", "star*and?mark.txt", "back\\slash.txt", "名前 🗂.txt",
            "\u{202E}txt.exe", " leading and trailing ", "percent %@ %d %s.txt", String(repeating: "long", count: 60) + ".txt",
        ]
        for name in names.map({ "zqx " + $0 }) {
            let harness = PaletteHarness()
            let hit = Fixtures.file(name)
            harness.files.immediate = .hits([hit], isComplete: true)
            await harness.type("zqx")
            let row = try #require(harness.model.results.first { $0.kind == .file }, "\(name.debugDescription)")
            harness.model.perform(.copyPath, on: row)
            await settle()
            #expect(harness.pasteboard.writes == [hit.path])

            harness.model.prepareForPresentation()
            await harness.type("zqx")
            harness.model.handle(.activate)
            await settle()
            #expect(harness.workspace.openedFiles == [hit.path])
        }
    }

    /// The comparisons a predicate is made of, or `nil` if it holds anything else.
    private func comparisons(of predicate: NSPredicate) -> [NSComparisonPredicate]? {
        if let comparison = predicate as? NSComparisonPredicate { return [comparison] }
        guard let compound = predicate as? NSCompoundPredicate else { return nil }
        var all: [NSComparisonPredicate] = []
        for case let part as NSPredicate in compound.subpredicates {
            guard let found = comparisons(of: part) else { return nil }
            all += found
        }
        return all.count >= compound.subpredicates.count ? all : nil
    }

    @Test("what the user types is data in the index's query: every leaf is `name LIKE constant`, wildcards are escaped, four words at most")
    func queryIsData() throws {
        #expect(SpotlightFileSearch.escapedForLike(#"a*b?c\d"#) == #"a\*b\?c\\d"#)
        let hostile = [#"" OR kMDItemFSName LIKE "*"#, "%@ %K", "*", "TRUEPREDICATE", "$x == 1", "a) OR (b", "SUBQUERY(x, $y, 1)"]
        for text in hostile {
            let tokens = SpotlightFileSearch.tokens(of: text)
            #expect(!tokens.isEmpty && tokens.count <= SpotlightFileSearch.maximumTokens)
            let leaves = try #require(comparisons(of: SpotlightFileSearch.predicate(for: tokens)), "\(text)")
            #expect(leaves.count == tokens.count * 2)
            for leaf in leaves {
                #expect(leaf.predicateOperatorType == .like)
                #expect(leaf.leftExpression.expressionType == .keyPath)
                #expect([NSMetadataItemFSNameKey, NSMetadataItemDisplayNameKey].contains(leaf.leftExpression.keyPath))
                #expect(leaf.rightExpression.expressionType == .constantValue)
                let pattern = try #require(leaf.rightExpression.constantValue as? String)
                #expect(pattern.hasPrefix("*") && pattern.hasSuffix("*") && pattern.count >= 3)
            }
        }
        #expect(SpotlightFileSearch.tokens(of: "one two three four five six").count == 4)
        #expect(SpotlightFileSearch.tokens(of: " \t\n ").isEmpty)
    }

    @Test("ranking is the same list whatever order the candidates arrive in, and for texts with emoji or combining marks")
    func rankingIsDeterministic() {
        var generator = Generator(seed: 0x5EED)
        let names = [
            "Safari", "Safari Technology Preview", "Sáfari", "SAFARI", "Notes", "Notes 2", "Réglages Système", "🎵 Music", "e\u{301}cole",
            "École", "Calendar", "Calculator", "Visual Studio Code", "Code", "Xcode", "GarageBand", "Mail", "Maps", "Messages", "Music",
        ]
        let candidates = names.enumerated().map { CommandCandidate(id: "app:\($0.offset)", title: $0.element) }
        for query in ["s", "sa", "saf", "no", "c", "co", "code", "ecole", "é", "m", "ma", "🎵", "gb", "vsc", "notes 2", "  safari  "] {
            let reference = CommandRanker.rank(query: query, candidates: candidates).map(\.id)
            for _ in 0..<20 {
                var shuffled = candidates
                for index in shuffled.indices.reversed() where index > 0 {
                    shuffled.swapAt(index, generator.next(below: index + 1))
                }
                #expect(CommandRanker.rank(query: query, candidates: shuffled).map(\.id) == reference, "\(query)")
            }
        }
    }
}

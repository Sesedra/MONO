// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import MonoCommand

private func kind(_ query: String, _ text: String) -> CommandMatchKind? {
    CommandMatcher.match(query, in: text)?.kind
}

private func ranges(_ query: String, _ text: String) -> [Range<Int>]? {
    CommandMatcher.match(query, in: text)?.ranges
}

private func candidates(_ titles: [String]) -> [CommandCandidate] {
    titles.map { CommandCandidate(id: "id:\($0)", title: $0) }
}

private func order(_ query: String, _ titles: [String]) -> [String] {
    let list = candidates(titles)
    return CommandRanker.rank(query: query, candidates: list).map { list[$0.index].title.original }
}

@Suite("Matcher")
struct CommandMatcherTests {
    @Test("kinds of match", arguments: [
        ("safari", "Safari", CommandMatchKind.exact),
        ("saf", "Safari", .prefix),
        ("code", "Visual Studio Code", .wordPrefix),
        ("studio c", "Visual Studio Code", .wordPrefix),
        ("vsc", "Visual Studio Code", .acronym),
        ("gb", "GarageBand", .acronym),
        ("fari", "Safari", .substring),
        ("sfr", "Safari", .fuzzy),
        ("clndr", "Calendar", .fuzzy),
    ])
    func kinds(_ query: String, _ text: String, _ expected: CommandMatchKind) {
        #expect(kind(query, text) == expected)
    }

    @Test("what does not match", arguments: [
        ("xyz", "Safari"), ("ae", "Calendar"), ("safarii", "Safari"), ("a", "Safari"), ("irafas", "Safari"),
        ("msw", "Microsoft Word"), ("zq", "Jazz Band X"),
    ])
    func rejects(_ query: String, _ text: String) {
        #expect(kind(query, text) == nil)
    }

    @Test("a single letter only matches the start of a word")
    func singleLetter() {
        #expect(kind("s", "Safari") == .prefix)
        #expect(kind("c", "Visual Studio Code") == .wordPrefix)
        #expect(kind("a", "Safari") == nil)
    }

    @Test("case, accents and width are ignored, in both directions")
    func folding() {
        #expect(kind("reglages", "Réglages Système") == .prefix)
        #expect(kind("RÉGLAGES", "reglages systeme") == .prefix)
        #expect(kind("systeme", "Réglages Système") == .wordPrefix)
        #expect(kind("uber", "Über Notes") == .prefix)
        #expect(kind("ＳＡＦ", "Safari") == .prefix)
        #expect(kind("cafe", "Café") == .exact)
        #expect(kind("naïve", "Naive Bayes") == .prefix)
    }

    @Test("ranges point at the letters that matched, in the original text")
    func matchedRanges() {
        #expect(ranges("saf", "Safari") == [0..<3])
        #expect(ranges("code", "Visual Studio Code") == [14..<18])
        #expect(ranges("vsc", "Visual Studio Code") == [0..<1, 7..<8, 14..<15])
        #expect(ranges("regl", "Réglages") == [0..<4])
        #expect(ranges("sfr", "Safari") == [0..<1, 2..<3, 4..<5])
        // Touching ranges are merged.
        #expect(ranges("clndr", "Calendar") == [0..<1, 2..<3, 4..<6, 7..<8])
    }

    @Test("ranges stay valid for characters that fold to several, or are several scalars")
    func rangesOnComplexCharacters() throws {
        let title = "Straße 👨‍👩‍👧 Fotos"
        let match = try #require(CommandMatcher.match("fotos", in: title))
        let characters = Array(title)
        let range = try #require(match.ranges.first)
        #expect(String(characters[range]) == "Fotos")
        #expect(FoldedText(title).characters.count == characters.count)
    }

    @Test("several words match in any order, lower than in order")
    func severalWords() throws {
        let inOrder = try #require(CommandMatcher.match("visual code", in: "Visual Studio Code"))
        let reversed = try #require(CommandMatcher.match("code visual", in: "Visual Studio Code"))
        let contiguous = try #require(CommandMatcher.match("visual studio", in: "Visual Studio Code"))
        #expect(inOrder.kind == .wordPrefix)
        #expect(reversed.kind == .wordPrefix)
        #expect(reversed.ranges == [0..<6, 14..<18])
        #expect(contiguous.score > inOrder.score)
        #expect(kind("visual zzz", "Visual Studio Code") == nil)
    }

    @Test("an acronym may skip a word, at a cost")
    func acronymSkips() throws {
        let full = try #require(CommandMatcher.match("vsc", in: "Visual Studio Code"))
        let skipping = try #require(CommandMatcher.match("vc", in: "Visual Studio Code"))
        #expect(skipping.kind == .acronym)
        #expect(full.score > skipping.score)
    }

    @Test("stronger kinds always score higher, whatever the length")
    func kindsAreOrdered() throws {
        let long = "Safari Technology Preview For Developers And Testers"
        let scores = try [
            #require(CommandMatcher.match("safari", in: "Safari")).score,
            #require(CommandMatcher.match("saf", in: long)).score,
            #require(CommandMatcher.match("tech", in: long)).score,
            #require(CommandMatcher.match("stp", in: long)).score,
            #require(CommandMatcher.match("chnol", in: long)).score,
            #require(CommandMatcher.match("sfr", in: "Safari")).score,
        ]
        #expect(scores == scores.sorted(by: >))
        #expect(Set(scores).count == scores.count)
        for kind in CommandMatchKind.allCases.dropLast() {
            let next = CommandMatchKind(rawValue: kind.rawValue + 1)!
            #expect(next.baseScore - kind.baseScore == 100)
        }
    }

    @Test("fuzzy matching is bounded: long texts and long queries are not tried")
    func fuzzyBounds() {
        let long = String(repeating: "ab ", count: 40) + "safari"
        #expect(long.count > CommandMatcher.fuzzyTextLimit)
        #expect(kind("sfr", long) == nil)
        #expect(kind("safari", long) == .wordPrefix)
        let query = String(repeating: "a", count: 500)
        #expect(CommandMatcher.normalise(query).count == CommandMatcher.queryLimit)
        #expect(kind(query, "Safari") == nil)
    }

    @Test("an empty query or text matches nothing")
    func empty() {
        #expect(kind("", "Safari") == nil)
        #expect(kind("   ", "Safari") == nil)
        #expect(kind("saf", "") == nil)
    }
}

@Suite("Ranker")
struct CommandRankerTests {
    @Test("exact, then prefix, then word start, then acronym, then inside, then fuzzy")
    func tiers() {
        let titles = [
            "Encoder", "Code", "Codex Helper", "Visual Studio Code", "Xcode", "Cloud Drive",
            "Calendar Of Daily Events", "Mail",
        ]
        // "Calendar Of Daily Events" spells CODE with its initials.
        #expect(order("code", titles) == [
            "Code", "Codex Helper", "Visual Studio Code", "Calendar Of Daily Events", "Xcode", "Encoder",
        ])
        // Initials first (in full, then skipping a word), then letters with a gap.
        #expect(order("cd", titles) == [
            "Cloud Drive", "Calendar Of Daily Events", "Code", "Codex Helper", "Visual Studio Code",
        ])
    }

    @Test("shorter names first inside a kind")
    func shorterFirst() {
        #expect(order("not", ["Notes Helper", "Notes", "Notability Pro"]) == ["Notes", "Notes Helper", "Notability Pro"])
    }

    @Test("vsc finds Visual Studio Code")
    func acronym() {
        #expect(order("vsc", ["Safari", "Visual Studio Code", "VLC"]) == ["Visual Studio Code"])
    }

    @Test("other names count, a little lower than the title")
    func alternateTitles() throws {
        let list = [
            CommandCandidate(id: "calc", title: "Calculette", alternateTitles: ["Calculator"]),
            CommandCandidate(id: "calendar", title: "Calculator Pro"),
        ]
        let ranked = CommandRanker.rank(query: "calculator", candidates: list)
        // The exact other name (1000 - 10) beats a prefix of a title.
        #expect(ranked.map(\.id) == ["calc", "calendar"])
        #expect(ranked[0].titleRanges.isEmpty)
        #expect(ranked[1].titleRanges == [0..<10])
        // Typed in the user's language, the title itself matches and is emphasised.
        let french = try #require(CommandRanker.rank(query: "calcule", candidates: list).first)
        #expect(french.id == "calc")
        #expect(french.titleRanges == [0..<7])
    }

    @Test("keywords count, lower than any name of the same kind")
    func keywords() {
        let list = [
            CommandCandidate(id: "left", title: "Left Half", keywords: ["tile", "snap"]),
            CommandCandidate(id: "snapshot", title: "Snapshot Tool"),
            CommandCandidate(id: "unrelated", title: "Mail"),
        ]
        let ranked = CommandRanker.rank(query: "snap", candidates: list)
        #expect(ranked.map(\.id) == ["snapshot", "left"])
        #expect(ranked[1].titleRanges.isEmpty)
        #expect(ranked[0].score - ranked[1].score < 100)
    }

    @Test("the same set of candidates always gives the same order, whatever the input order")
    func stability() {
        let titles = ["Notes", "Notes", "Note Pad", "Notebook", "Keynote", "Notarize", "Not Now", "Another Note"]
        var list = titles.enumerated().map { CommandCandidate(id: "id\($0.offset)", title: $0.element) }
        let reference = CommandRanker.rank(query: "not", candidates: list).map(\.id)
        #expect(reference.count == titles.count)
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<25 {
            list.shuffle(using: &generator)
            #expect(CommandRanker.rank(query: "not", candidates: list).map(\.id) == reference)
        }
        // Two candidates with the same title and score: the identifier decides.
        let twins = reference.filter { $0 == "id0" || $0 == "id1" }
        #expect(twins == ["id0", "id1"])
    }

    @Test("equal scores are ordered by title")
    func tiesByTitle() {
        #expect(order("ma", ["Maps", "Mail", "Math"]) == ["Mail", "Maps", "Math"])
    }

    @Test("the limit keeps the best")
    func limit() {
        let list = candidates(["Notes", "Notes Helper", "Notability Pro", "Keynote"])
        #expect(CommandRanker.rank(query: "not", candidates: list, limit: 2).map(\.id) == ["id:Notes", "id:Notes Helper"])
        #expect(CommandRanker.rank(query: "", candidates: list).isEmpty)
    }
}

@Suite("Frecency")
struct CommandFrecencyTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("the boost: favourite, recency, frequency, bounded")
    func boost() {
        #expect(CommandFrecency.boost(nil, now: now) == 0)
        #expect(CommandFrecency.boost(CommandUsageRecord(isFavourite: true), now: now) == 60)
        #expect(CommandFrecency.boost(CommandUsageRecord(count: 1, lastUsed: now.addingTimeInterval(-60)), now: now) == 54)
        #expect(CommandFrecency.boost(CommandUsageRecord(count: 1, lastUsed: now.addingTimeInterval(-3 * 86_400)), now: now) == 39)
        #expect(CommandFrecency.boost(CommandUsageRecord(count: 1, lastUsed: now.addingTimeInterval(-20 * 86_400)), now: now) == 24)
        #expect(CommandFrecency.boost(CommandUsageRecord(count: 1, lastUsed: now.addingTimeInterval(-400 * 86_400)), now: now) == 14)
        #expect(CommandFrecency.boost(CommandUsageRecord(count: 500, lastUsed: now, isFavourite: true), now: now) == 150)
        #expect(CommandFrecency.boost(CommandUsageRecord(count: -5), now: now) == 0)
        #expect(CommandFrecency.maximumBoost < 200)
    }

    @Test("usage breaks ties and lifts a result past the next kind, not past two")
    func lifts() {
        let list = [
            CommandCandidate(id: "notes", title: "Notes"),
            CommandCandidate(id: "notion", title: "Notion"),
            CommandCandidate(id: "keynote", title: "Keynote"),
            CommandCandidate(id: "exact", title: "Not"),
        ]
        func ranked(_ usage: [String: CommandUsageRecord]) -> [String] {
            CommandRanker.rank(query: "not", candidates: list, usage: { usage[$0] }, now: now).map(\.id)
        }
        #expect(ranked([:]) == ["exact", "notes", "notion", "keynote"])
        // A tie-break between two prefixes.
        #expect(ranked(["notion": CommandUsageRecord(count: 1, lastUsed: now)]) == ["exact", "notion", "notes", "keynote"])
        // A favourite used every day, matched inside a word (600), passes the
        // unused prefixes (900 - length)? No: 150 is less than two kinds.
        let heavy = CommandUsageRecord(count: 50, lastUsed: now, isFavourite: true)
        #expect(ranked(["keynote": heavy]) == ["exact", "notes", "notion", "keynote"])
        // But a favourite prefix passes an unused exact match.
        #expect(ranked(["notes": heavy]) == ["notes", "exact", "notion", "keynote"])
    }

    @Test("favourites first among equals, then recent, then frequent")
    func ordering() {
        let list = ["a", "b", "c", "d"].map { CommandCandidate(id: $0, title: "Mail") }
        let usage: [String: CommandUsageRecord] = [
            "b": CommandUsageRecord(count: 9, lastUsed: now.addingTimeInterval(-40 * 86_400)),
            "c": CommandUsageRecord(count: 1, lastUsed: now),
            "d": CommandUsageRecord(isFavourite: true),
        ]
        let ranked = CommandRanker.rank(query: "mail", candidates: list, usage: { usage[$0] }, now: now).map(\.id)
        #expect(ranked == ["d", "c", "b", "a"])
    }
}

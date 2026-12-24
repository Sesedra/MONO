// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

// One matcher and one ranker for every source of the palette. Pure value
// code: no AppKit, no clock of its own, no state. `docs/command.md` explains
// the scores with examples.

/// One folded character as a number, so that comparing two of them is
/// comparing two integers (comparing `Character`s is a string comparison,
/// several hundred times slower).
public typealias FoldedCharacter = UInt32

/// A text prepared for matching: one folded character per original
/// character (lowercase, no diacritics, no width variants), so a position in
/// the folded text is a position in the original and matched ranges can be
/// drawn on what the user reads.
public struct FoldedText: Equatable, Sendable {
    public let original: String
    let characters: [FoldedCharacter]
    /// Positions where a word begins: the start, after a separator, at a
    /// capital that follows a lowercase letter (`GarageBand`), at a digit
    /// that follows a letter.
    let wordStarts: [Int]
    let isWordStart: [Bool]

    public init(_ text: String) {
        original = text
        var folded: [FoldedCharacter] = []
        var starts: [Int] = []
        var flags: [Bool] = []
        folded.reserveCapacity(text.utf8.count)
        flags.reserveCapacity(text.utf8.count)

        // Nearly every name is plain ASCII: one byte is one character, and
        // its class is two comparisons instead of a Unicode table lookup.
        // (A carriage return could join a line feed into one character, so
        // a text that has one takes the general path.)
        var isPlain = true
        for byte in text.utf8 where byte >= 128 || byte == 13 {
            isPlain = false
            break
        }
        if isPlain {
            // 0: separator, 1: lowercase letter, 2: uppercase letter, 3: digit.
            var previous: UInt8 = 0
            var isFirst = true
            for byte in text.utf8 {
                let kind: UInt8 = switch byte {
                case 97...122: 1
                case 65...90: 2
                case 48...57: 3
                default: 0
                }
                var begins = false
                if kind != 0 {
                    begins = isFirst || previous == 0 || (previous == 1 && kind == 2) || (previous != 3 && kind == 3)
                }
                if begins { starts.append(folded.count) }
                flags.append(begins)
                folded.append(FoldedCharacter(kind == 2 ? byte + 32 : byte))
                previous = kind
                isFirst = false
            }
        } else {
            var previous: Character?
            for character in text {
                let isSeparator = !(character.isLetter || character.isNumber)
                var begins = false
                if !isSeparator {
                    if let previous {
                        let previousIsSeparator = !(previous.isLetter || previous.isNumber)
                        begins = previousIsSeparator
                            || (previous.isLowercase && character.isUppercase)
                            || (previous.isLetter && character.isNumber)
                    } else {
                        begins = true
                    }
                }
                if begins { starts.append(folded.count) }
                flags.append(begins)
                folded.append(Self.fold(character))
                previous = character
            }
        }
        characters = folded
        wordStarts = starts
        isWordStart = flags
    }

    /// The space between two words of a query.
    static let space: FoldedCharacter = 0x20

    /// One character in, one number out. A character made of one scalar
    /// (nearly all of them, once accents are removed) is that scalar; a
    /// longer one (an emoji sequence, a flag) is a hash of its scalars with
    /// the top bit set, so it can only equal itself.
    static func fold(_ character: Character) -> FoldedCharacter {
        if let ascii = character.asciiValue {
            return FoldedCharacter(ascii >= 65 && ascii <= 90 ? ascii + 32 : ascii)
        }
        let folded = String(character).folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil
        )
        guard let first = folded.first else { return 0 }
        let scalars = first.unicodeScalars
        if scalars.count == 1, let scalar = scalars.first { return scalar.value }
        var hash: UInt32 = 2_166_136_261
        for scalar in scalars { hash = (hash ^ scalar.value) &* 16_777_619 }
        return hash | 0x8000_0000
    }
}

/// How a query matched a text, from weakest to strongest.
public enum CommandMatchKind: Int, Comparable, Sendable, CaseIterable {
    /// The letters appear in order, with gaps: `sfr` in "Safari".
    case fuzzy
    /// Inside a word: `fari` in "Safari".
    case substring
    /// The initials of its words: `vsc` in "Visual Studio Code".
    case acronym
    /// At the start of a word that is not the first: `code` in "Visual Studio Code".
    case wordPrefix
    /// At the very start: `saf` in "Safari".
    case prefix
    /// The whole text.
    case exact

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    /// The score of the kind before adjustments. Kinds are 100 apart and the
    /// adjustments inside a kind stay under 100, so a stronger kind always
    /// beats a weaker one on text alone.
    public var baseScore: Int {
        switch self {
        case .exact: 1000
        case .prefix: 900
        case .wordPrefix: 800
        case .acronym: 700
        case .substring: 600
        case .fuzzy: 500
        }
    }
}

public struct CommandMatch: Equatable, Sendable {
    public let kind: CommandMatchKind
    public let score: Int
    /// What matched, as character offsets in the text. Ascending, merged.
    public let ranges: [Range<Int>]
}

public enum CommandMatcher {
    /// Fuzzy matching is quadratic in the length of the text: it is not tried
    /// beyond these sizes. Longer texts still match by prefix or substring.
    static let fuzzyTextLimit = 64
    static let fuzzyQueryLimit = 24
    /// A query longer than this is cut: nobody types 200 letters to find an app.
    public static let queryLimit = 80

    /// Folds and trims a query; inner runs of spaces become one space.
    public static func normalise(_ query: String) -> [FoldedCharacter] {
        // Cut before folding: a megabyte pasted into the field costs what
        // its first characters cost (QA3-69). Leading whitespace is dropped
        // first so that the cut keeps letters, not spaces.
        let head = query.drop(while: \.isWhitespace).prefix(queryLimit * 2)
        let words = head.split(whereSeparator: \.isWhitespace)
        var result: [FoldedCharacter] = []
        for word in words {
            if !result.isEmpty { result.append(FoldedText.space) }
            result.append(contentsOf: word.prefix(queryLimit).map(FoldedText.fold))
            if result.count >= queryLimit { break }
        }
        return Array(result.prefix(queryLimit))
    }

    public static func match(_ query: String, in text: String) -> CommandMatch? {
        match(normalise(query), in: FoldedText(text))
    }

    /// `query` must come from `normalise`.
    public static func match(_ query: [FoldedCharacter], in text: FoldedText) -> CommandMatch? {
        guard !query.isEmpty, !text.characters.isEmpty else { return nil }
        let length = text.characters.count
        // Shorter texts first inside a kind: "Notes" before "Notes Helper".
        let lengthPenalty = min(length, 40)

        if let whole = contiguous(query, in: text) {
            // A single letter matches too much to be useful beyond a word start.
            if query.count == 1, whole.kind == .substring { return nil }
            return scored(whole, lengthPenalty: lengthPenalty, in: text)
        }
        guard query.count >= 2 else { return nil }

        let compact = query.filter { $0 != FoldedText.space }
        var best: CommandMatch?
        func keep(_ candidate: CommandMatch?) {
            guard let candidate else { return }
            if best == nil || candidate.score > best!.score { best = candidate }
        }
        keep(acronym(compact, in: text, lengthPenalty: lengthPenalty))
        if query.contains(FoldedText.space) {
            keep(tokens(query.split(separator: FoldedText.space).map(Array.init), in: text, lengthPenalty: lengthPenalty))
        }
        if best == nil {
            keep(fuzzy(compact, in: text, lengthPenalty: lengthPenalty))
        }
        return best
    }

    // MARK: Contiguous

    /// The best place where `needle` appears as one run: the start of the
    /// text, else the start of a word, else anywhere.
    private static func contiguous(_ needle: [FoldedCharacter], in text: FoldedText) -> (kind: CommandMatchKind, range: Range<Int>, wordIndex: Int)? {
        let haystack = text.characters
        guard needle.count <= haystack.count else { return nil }
        var inside: Int?
        var position = 0
        let last = haystack.count - needle.count
        while position <= last {
            if haystack[position] == needle[0], matches(needle, in: haystack, at: position) {
                if position == 0 {
                    let kind: CommandMatchKind = needle.count == haystack.count ? .exact : .prefix
                    return (kind, 0..<needle.count, 0)
                }
                if text.isWordStart[position] {
                    let wordIndex = text.wordStarts.firstIndex(of: position) ?? 0
                    return (.wordPrefix, position..<(position + needle.count), wordIndex)
                }
                if inside == nil { inside = position }
            }
            position += 1
        }
        return inside.map { (.substring, $0..<($0 + needle.count), 0) }
    }

    private static func matches(_ needle: [FoldedCharacter], in haystack: [FoldedCharacter], at position: Int) -> Bool {
        var offset = 0
        while offset < needle.count {
            if haystack[position + offset] != needle[offset] { return false }
            offset += 1
        }
        return true
    }

    private static func scored(
        _ found: (kind: CommandMatchKind, range: Range<Int>, wordIndex: Int), lengthPenalty: Int, in text: FoldedText
    ) -> CommandMatch {
        var score = found.kind.baseScore
        switch found.kind {
        case .exact:
            break
        case .prefix:
            score -= lengthPenalty
        case .wordPrefix:
            // An earlier word is a better hit.
            score -= lengthPenalty + min(found.wordIndex, 5) * 4
        default:
            score -= lengthPenalty + min(found.range.lowerBound, 20)
        }
        return CommandMatch(kind: found.kind, score: score, ranges: [found.range])
    }

    // MARK: Acronym

    /// Every letter of the query is the initial of a word, in order. Skipping
    /// a word is allowed and costs a little: `vc` finds "Visual Studio Code"
    /// below `vsc`.
    private static func acronym(_ query: [FoldedCharacter], in text: FoldedText, lengthPenalty: Int) -> CommandMatch? {
        let starts = text.wordStarts
        guard starts.count >= 2, query.count <= starts.count else { return nil }
        var ranges: [Range<Int>] = []
        var word = 0
        var skipped = 0
        var firstWord = 0
        for (index, letter) in query.enumerated() {
            var found = false
            while word < starts.count {
                let position = starts[word]
                word += 1
                if text.characters[position] == letter {
                    ranges.append(position..<(position + 1))
                    if index == 0 { firstWord = word - 1 }
                    found = true
                    break
                } else if index > 0 {
                    skipped += 1
                }
            }
            guard found else { return nil }
        }
        let score = CommandMatchKind.acronym.baseScore - lengthPenalty - min(skipped, 3) * 12 - min(firstWord, 3) * 6
        return CommandMatch(kind: .acronym, score: score, ranges: ranges)
    }

    // MARK: Several words

    /// Every word of the query appears somewhere, in any order: `code visual`.
    /// Scores as its weakest word, a little lower than the same words in order.
    private static func tokens(_ tokens: [[FoldedCharacter]], in text: FoldedText, lengthPenalty: Int) -> CommandMatch? {
        guard tokens.count >= 2 else { return nil }
        var weakest = CommandMatchKind.exact
        var ranges: [Range<Int>] = []
        for token in tokens {
            guard let found = contiguous(token, in: text) else { return nil }
            let kind: CommandMatchKind = found.kind == .substring ? .substring : .wordPrefix
            weakest = min(weakest, kind)
            ranges.append(found.range)
        }
        return CommandMatch(
            kind: weakest, score: weakest.baseScore - lengthPenalty - 30, ranges: merged(ranges)
        )
    }

    // MARK: Fuzzy

    /// Letters in order with gaps, at a bounded cost.
    ///
    /// Cost: 1 for each letter skipped between two matched letters, except
    /// that jumping to the start of a word costs 1 whatever the distance;
    /// 2 more when the first matched letter does not start a word. A match
    /// whose cost exceeds the length of the query is refused: `sfr` finds
    /// "Safari" (cost 2), `ae` does not find "Calendar" (cost 3 for 2 letters).
    private static func fuzzy(_ query: [FoldedCharacter], in text: FoldedText, lengthPenalty: Int) -> CommandMatch? {
        let haystack = text.characters
        let count = haystack.count
        let length = query.count
        guard length >= 2, length <= fuzzyQueryLimit, count <= fuzzyTextLimit, length <= count else { return nil }
        // Most texts do not even contain the letters in order: find that out
        // in one pass before building the tables.
        var matched = 0
        for character in haystack where character == query[matched] {
            matched += 1
            if matched == length { break }
        }
        guard matched == length else { return nil }
        let bound = length
        let unreachable = Int.max / 2

        // cost[i][j]: cheapest way to match query[0...i] with query[i] at j.
        var cost = [[Int]](repeating: [Int](repeating: unreachable, count: count), count: length)
        var back = [[Int]](repeating: [Int](repeating: -1, count: count), count: length)
        for position in 0..<count where haystack[position] == query[0] {
            cost[0][position] = text.isWordStart[position] ? 0 : 2
        }
        if length > 1 {
            for index in 1..<length {
                for position in index..<count where haystack[position] == query[index] {
                    var cheapest = unreachable
                    var from = -1
                    var previous = index - 1
                    while previous < position {
                        let base = cost[index - 1][previous]
                        if base < unreachable {
                            let gap = position - previous - 1
                            let step = gap == 0 ? 0 : (text.isWordStart[position] ? 1 : gap)
                            if base + step < cheapest {
                                cheapest = base + step
                                from = previous
                            }
                        }
                        previous += 1
                    }
                    if cheapest <= bound {
                        cost[index][position] = cheapest
                        back[index][position] = from
                    }
                }
            }
        }

        var end = -1
        var total = unreachable
        for position in 0..<count where cost[length - 1][position] < total {
            total = cost[length - 1][position]
            end = position
        }
        guard end >= 0, total <= bound else { return nil }

        var positions = [Int](repeating: 0, count: length)
        var position = end
        var index = length - 1
        while index >= 0 {
            positions[index] = position
            position = back[index][position]
            index -= 1
        }
        let score = CommandMatchKind.fuzzy.baseScore - lengthPenalty - total * 12
        return CommandMatch(kind: .fuzzy, score: score, ranges: merged(positions.map { $0..<($0 + 1) }))
    }

    /// Sorts ranges and joins those that touch or overlap.
    static func merged(_ ranges: [Range<Int>]) -> [Range<Int>] {
        var result: [Range<Int>] = []
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = result.last, range.lowerBound <= last.upperBound {
                result[result.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                result.append(range)
            }
        }
        return result
    }
}

// MARK: - Ranking

/// What the user did with a result before: how often, when, and whether
/// they pinned it. Identifiers only; see `CommandUsageStore`.
public struct CommandUsageRecord: Equatable, Sendable, Codable {
    public var count: Int
    public var lastUsed: Date?
    public var isFavourite: Bool

    public init(count: Int = 0, lastUsed: Date? = nil, isFavourite: Bool = false) {
        self.count = count
        self.lastUsed = lastUsed
        self.isFavourite = isFavourite
    }
}

public enum CommandFrecency {
    public static let favouriteBoost = 60
    public static let maximumBoost = 150

    /// Points added to the text score: 60 for a favourite; up to 50 for
    /// recency (today 50, this week 35, this month 20, older 10); 4 per use
    /// up to 40. At most 150, so usage can lift a result past the next kind
    /// of match (100 apart) but never past two.
    public static func boost(_ record: CommandUsageRecord?, now: Date) -> Int {
        guard let record else { return 0 }
        var boost = record.isFavourite ? favouriteBoost : 0
        if let lastUsed = record.lastUsed {
            let age = now.timeIntervalSince(lastUsed)
            switch age {
            case ..<86_400: boost += 50
            case ..<(7 * 86_400): boost += 35
            case ..<(30 * 86_400): boost += 20
            default: boost += 10
            }
        }
        boost += min(max(record.count, 0), 10) * 4
        return min(boost, maximumBoost)
    }
}

/// Something that can be searched: an application, a command, a file.
/// The texts are folded once, when the candidate is built.
public struct CommandCandidate: Sendable {
    public let id: String
    /// What the row shows. Matched ranges refer to it.
    public let title: FoldedText
    /// Other names of the same thing: the name in another language, the file
    /// name of an application. Matched like the title, 10 points lower.
    public let alternateTitles: [FoldedText]
    /// Words that lead to it without being its name. 150 points lower.
    public let keywords: [FoldedText]

    public init(id: String, title: String, alternateTitles: [String] = [], keywords: [String] = []) {
        self.id = id
        self.title = FoldedText(title)
        self.alternateTitles = alternateTitles.filter { $0 != title && !$0.isEmpty }.map(FoldedText.init)
        self.keywords = keywords.filter { !$0.isEmpty }.map(FoldedText.init)
    }
}

public struct RankedCandidate: Equatable, Sendable {
    /// Position of the candidate in the array given to `rank`.
    public let index: Int
    public let id: String
    public let score: Int
    public let kind: CommandMatchKind
    /// Ranges to emphasise in the title. Empty when another name or a keyword matched.
    public let titleRanges: [Range<Int>]
}

public enum CommandRanker {
    public static let alternateTitlePenalty = 10
    public static let keywordPenalty = 150

    /// The best match of `query` among the candidate's texts.
    public static func match(_ query: [FoldedCharacter], _ candidate: CommandCandidate) -> (score: Int, kind: CommandMatchKind, titleRanges: [Range<Int>])? {
        var best: (score: Int, kind: CommandMatchKind, titleRanges: [Range<Int>])?
        if let match = CommandMatcher.match(query, in: candidate.title) {
            best = (match.score, match.kind, match.ranges)
        }
        for alternate in candidate.alternateTitles {
            if let match = CommandMatcher.match(query, in: alternate), match.score - alternateTitlePenalty > best?.score ?? Int.min {
                best = (match.score - alternateTitlePenalty, match.kind, [])
            }
        }
        for keyword in candidate.keywords {
            if let match = CommandMatcher.match(query, in: keyword), match.score - keywordPenalty > best?.score ?? Int.min {
                best = (match.score - keywordPenalty, match.kind, [])
            }
        }
        return best
    }

    /// Ranks the candidates that match `query`, best first.
    ///
    /// Order: score (text + frecency) descending, then the folded title, then
    /// the identifier. The order depends only on the set of candidates, never
    /// on the order they are given in: the same input always gives the same list.
    public static func rank(
        query: String,
        candidates: [CommandCandidate],
        usage: (String) -> CommandUsageRecord? = { _ in nil },
        now: Date = Date(),
        limit: Int = .max
    ) -> [RankedCandidate] {
        let normalised = CommandMatcher.normalise(query)
        guard !normalised.isEmpty else { return [] }
        var ranked: [RankedCandidate] = []
        for (index, candidate) in candidates.enumerated() {
            guard let match = match(normalised, candidate) else { continue }
            ranked.append(RankedCandidate(
                index: index, id: candidate.id,
                score: match.score + CommandFrecency.boost(usage(candidate.id), now: now),
                kind: match.kind, titleRanges: match.titleRanges
            ))
        }
        ranked.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            let left = candidates[lhs.index].title.characters
            let right = candidates[rhs.index].title.characters
            if left != right { return left.lexicographicallyPrecedes(right) }
            return lhs.id < rhs.id
        }
        return limit < ranked.count ? Array(ranked.prefix(limit)) : ranked
    }
}

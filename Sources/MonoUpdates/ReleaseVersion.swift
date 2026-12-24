// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// "0.5.0", "v0.5.0-beta.2": the order of semantic versions.
struct ReleaseVersion: Comparable, Hashable, Codable, CustomStringConvertible {
    let numbers: [Int]
    /// Empty for a final version, which comes after its candidates.
    let candidate: [String]

    init?(_ text: String) {
        var rest = Substring(text.trimmingCharacters(in: .whitespaces))
        if rest.first == "v" || rest.first == "V" { rest = rest.dropFirst() }
        rest = rest.prefix { $0 != "+" }
        let parts = rest.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let fields = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        let numbers = fields.compactMap { field in
            field.allSatisfy { $0.isASCII && $0.isNumber } && field.count <= 6 ? Int(field) : nil
        }
        guard (1...3).contains(fields.count), numbers.count == fields.count else { return nil }
        self.numbers = numbers + Array(repeating: 0, count: 3 - numbers.count)
        let names = parts.count > 1 ? parts[1].split(separator: ".", omittingEmptySubsequences: false).map(String.init) : []
        guard names.allSatisfy({ !$0.isEmpty && $0.count <= 20 && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } }) else { return nil }
        candidate = names
    }

    var description: String {
        numbers.map(String.init).joined(separator: ".") + (candidate.isEmpty ? "" : "-" + candidate.joined(separator: "."))
    }

    static func < (left: Self, right: Self) -> Bool {
        if left.numbers != right.numbers { return left.numbers.lexicographicallyPrecedes(right.numbers) }
        if left.candidate.isEmpty || right.candidate.isEmpty { return !left.candidate.isEmpty && right.candidate.isEmpty }
        for (one, other) in zip(left.candidate, right.candidate) where one != other {
            switch (Int(one), Int(other)) {
            case (let one?, let other?): return one < other
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return one < other
            }
        }
        return left.candidate.count < right.candidate.count
    }
}

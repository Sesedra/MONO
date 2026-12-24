// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import MonoCommand

private let english = Locale(identifier: "en_US")
private let french = Locale(identifier: "fr_FR")
private let german = Locale(identifier: "de_DE")

private func value(_ text: String, _ locale: Locale = english) -> Double? {
    try? Calculator.value(of: text, locale: locale).get()
}

private func error(_ text: String, _ locale: Locale = english) -> CalculatorError? {
    if case .failure(let error) = Calculator.value(of: text, locale: locale) { return error }
    return nil
}

@Suite("Calculator: arithmetic")
struct CalculatorArithmeticTests {
    @Test("the four operations with the usual precedence", arguments: [
        ("1 + 2", 3.0), ("7 - 10", -3), ("6 * 7", 42), ("9 / 4", 2.25),
        ("2 + 3 * 4", 14), ("2 * 3 + 4", 10), ("20 / 4 / 5", 1), ("10 - 4 - 3", 3),
        ("2 + 3 * 4 - 6 / 2", 11), ("1+2", 3), ("  1   +   2  ", 3),
    ])
    func operations(_ text: String, _ expected: Double) {
        #expect(value(text) == expected)
    }

    @Test("parentheses", arguments: [
        ("(2 + 3) * 4", 20.0), ("2 * (3 + 4)", 14), ("((1))", 1), ("(1 + 2) * (3 + 4)", 21), ("-(2 + 3)", -5),
    ])
    func parentheses(_ text: String, _ expected: Double) {
        #expect(value(text) == expected)
    }

    @Test("unary minus and plus", arguments: [
        ("-5", -5.0), ("- 5 + 2", -3), ("3 * -2", -6), ("3 - -2", 5), ("--4", 4), ("+4", 4), ("2 * +3", 6),
    ])
    func unary(_ text: String, _ expected: Double) {
        #expect(value(text) == expected)
    }

    @Test("powers are right-associative and bind tighter than a leading minus", arguments: [
        ("2 ^ 10", 1024.0), ("2 ^ 3 ^ 2", 512), ("-2 ^ 2", -4), ("(-2) ^ 2", 4), ("2 ^ -1", 0.5),
        ("4 ^ 0.5", 2), ("0 ^ 0", 1), ("2 * 3 ^ 2", 18),
    ])
    func powers(_ text: String, _ expected: Double) {
        #expect(value(text) == expected)
    }

    @Test("typographic operators are understood", arguments: [
        ("6 × 7", 42.0), ("8 ÷ 2", 4), ("5 − 3", 2), ("2 · 3", 6),
    ])
    func typographicOperators(_ text: String, _ expected: Double) {
        #expect(value(text) == expected)
    }

    @Test("decimal results are not polluted by binary rounding")
    func rounding() throws {
        let result = try Calculator.evaluate("0.1 + 0.2", locale: english).get()
        #expect(result.formatted == "0.3")
        #expect(result.plain == "0.3")
        #expect(try Calculator.evaluate("1 / 3", locale: english).get().formatted == "0.3333333333")
    }
}

@Suite("Calculator: percentages")
struct CalculatorPercentageTests {
    @Test("a percentage alone is a fraction")
    func alone() {
        #expect(value("50%") == 0.5)
        #expect(value("50 %") == 0.5)
        #expect(value("(5 + 5)%") == 0.1)
    }

    @Test("multiplied or divided, a percentage is a fraction")
    func multiplied() {
        #expect(value("200 * 10%") == 20)
        #expect(value("10% * 200") == 20)
        #expect(value("200 / 10%") == 2000)
    }

    @Test("added to or subtracted from a number, it is that share of the number")
    func added() {
        #expect(value("200 + 10%") == 220)
        #expect(value("200 - 10%") == 180)
        #expect(value("200 + 10% + 10%") == 242)
        #expect(value("(100 + 100) + 10%") == 220)
        #expect(value("200 + (10%)") == 220)
        #expect(value("200 + -10%") == 180)
    }

    @Test("two percentages add as fractions")
    func twoPercentages() throws {
        #expect(try #require(value("10% + 5%")).isApproximately(0.15))
        #expect(try #require(value("10% - 5%")).isApproximately(0.05))
        // And the sum is still a percentage of what comes before it.
        #expect(try #require(value("200 + (10% + 5%)")).isApproximately(230))
    }

    @Test("a percentage that was multiplied is a plain number again")
    func notBare() {
        #expect(value("200 + 10% * 2") == 200.2)
    }

    @Test("of")
    func of() {
        #expect(value("10% of 200") == 20)
        #expect(value("10 % OF 200") == 20)
        #expect(value("50% of 50% of 200") == 50)
        #expect(value("10% of (150 + 50)") == 20)
        #expect(value("10% of 200 + 5") == 25)
    }

    @Test("of only follows a percentage")
    func ofNeedsPercentage() {
        #expect(error("10 of 200") == .unexpectedInput)
        #expect(error("of 200") == .unexpectedInput)
        #expect(error("10% of") == .incomplete)
    }
}

@Suite("Calculator: numbers")
struct CalculatorNumberTests {
    @Test("both separators are decimal separators when alone", arguments: [
        ("1.5 + 1", 2.5), ("1,5 + 1", 2.5), (".5 + 1", 1.5), (",5 + 1", 1.5), ("5. + 1", 6.0), ("0,25 * 4", 1.0),
    ])
    func decimals(_ text: String, _ expected: Double) {
        #expect(value(text, english) == expected)
        #expect(value(text, french) == expected)
    }

    @Test("with both separators the last one is the decimal separator")
    func both() {
        #expect(value("1,234.56 + 0") == 1234.56)
        #expect(value("1.234,56 + 0") == 1234.56)
        #expect(value("1,234,567.5 + 0") == 1_234_567.5)
        #expect(value("1.234.567,5 + 0", french) == 1_234_567.5)
    }

    @Test("a separator repeated groups thousands")
    func repeated() {
        #expect(value("1,234,567 + 1") == 1_234_568)
        #expect(value("1.234.567 + 1") == 1_234_568)
    }

    @Test("a lone separator before exactly three digits follows the user's locale")
    func ambiguous() {
        // English groups with a comma: 1,000 is a thousand.
        #expect(value("1,000 + 1", english) == 1001)
        #expect(value("1.000 + 1", english) == 2)
        // French groups with a space: both are one.
        #expect(value("1,000 + 1", french) == 2)
        #expect(value("1.000 + 1", french) == 2)
        // German groups with a full stop: 1.000 is a thousand.
        #expect(value("1.000 + 1", german) == 1001)
        #expect(value("1,000 + 1", german) == 2)
        // Never ambiguous: not three digits, or a leading zero.
        #expect(value("1,50 + 1", english) == 2.5)
        #expect(value("0,500 + 1", english) == 1.5)
        #expect(value("1234,567 + 0", english) == 1234.567)
    }

    @Test("grouping spaces pasted from a formatted number are accepted")
    func groupingSpaces() {
        #expect(value("1\u{202F}234,5 + 1", french) == 1235.5)
        #expect(value("1\u{00A0}000 + 1", french) == 1001)
    }

    @Test("numbers that cannot be read are refused, not guessed", arguments: [
        "1,23,4 + 1", "1.2.3,4.5 + 1", "1,2345,678 + 1", "1.. + 1", ". + 1", "1,234.56.7 + 1", "12,34.5 + 1",
    ])
    func malformed(_ text: String) {
        #expect(error(text) == .malformedNumber)
    }
}

@Suite("Calculator: limits and errors")
struct CalculatorLimitTests {
    @Test("division by zero is an error, not infinity")
    func divisionByZero() {
        #expect(error("1 / 0") == .divisionByZero)
        #expect(error("1 / (2 - 2)") == .divisionByZero)
        #expect(error("0 ^ -1") == .divisionByZero)
        #expect(error("5 / 0%") == .divisionByZero)
    }

    @Test("overflow is an error")
    func overflow() {
        #expect(error("10 ^ 400") == .tooLarge)
        #expect(error("999999999999999 * 10") == .tooLarge)
        #expect(error("99999999999999999999 + 1") == .tooLarge)
        #expect(value("10 ^ 15") == 1e15)
        #expect(error("10 ^ 15 + 1") == .tooLarge)
    }

    @Test("no real result")
    func notANumber() {
        #expect(error("(-8) ^ 0.5") == .notANumber)
    }

    @Test("unfinished expressions", arguments: ["2 +", "2 *", "(1 + 2", "2 ^", "-", "(", "1 + (2 * (3"])
    func incomplete(_ text: String) {
        #expect(error(text) == .incomplete)
    }

    @Test("what is not an expression", arguments: [
        "2 + a", "2 $ 3", "1 + 2)", "2 3", "* 3", "()", "2 +* 3", "1 % 2 3", "sqrt(4)", "2 + 2;", "`ls`", "$(ls)",
    ])
    func unexpected(_ text: String) {
        #expect(error(text) == .unexpectedInput)
    }

    @Test("length is bounded")
    func length() {
        let long = Array(repeating: "1", count: 150).joined(separator: "+")
        #expect(long.count > Calculator.maximumLength)
        #expect(error(long) == .tooLong)
        let short = Array(repeating: "1", count: 100).joined(separator: "+")
        #expect(value(short) == 100)
    }

    @Test("nesting is bounded")
    func depth() {
        let deep = String(repeating: "(", count: 40) + "1" + String(repeating: ")", count: 40)
        #expect(error(deep) == .tooDeep)
        let fine = String(repeating: "(", count: 20) + "1" + String(repeating: ")", count: 20)
        #expect(value(fine) == 1)
        #expect(error(String(repeating: "-", count: 60) + "1") == .tooDeep)
        #expect(error(Array(repeating: "2", count: 40).joined(separator: "^")) == .tooDeep)
    }

    @Test("every error has a sentence")
    func messages() {
        let all: [CalculatorError] = [
            .incomplete, .unexpectedInput, .malformedNumber, .divisionByZero, .tooLarge, .notANumber, .tooLong, .tooDeep,
        ]
        #expect(Set(all.map(\.message)).count == all.count)
        #expect(all.allSatisfy { !$0.message.isEmpty })
    }
}

@Suite("Calculator: recognising and formatting")
struct CalculatorPresentationTests {
    @Test("what counts as a calculation", arguments: [
        ("2 + 2", true), ("50%", true), ("10% of 200", true), ("2 +", true), ("(1", false), ("-5", true),
        ("42", false), ("safari", false), ("3d", false), ("report-2024", false), ("1,5", false), ("", false),
        ("2 + a", false), ("of", false), ("off 2 + 2", false), ("#1 + 2", false), ("a/b", false),
    ])
    func recognition(_ text: String, _ expected: Bool) {
        #expect(Calculator.looksLikeExpression(text) == expected)
    }

    @Test("results are formatted for the locale, and plainly for copying")
    func formatting() throws {
        let englishResult = try Calculator.evaluate("1234567.5 * 2", locale: english).get()
        #expect(englishResult.formatted == "2,469,135")
        #expect(englishResult.plain == "2469135")
        let frenchResult = try Calculator.evaluate("1234,5 + 1", locale: french).get()
        #expect(frenchResult.formatted == "1\u{202F}235,5")
        #expect(frenchResult.plain == "1235.5")
        let germanResult = try Calculator.evaluate("1234,5 + 1", locale: german).get()
        #expect(germanResult.formatted == "1.235,5")
    }

    @Test("zero is never negative and tiny values are not shown as zero")
    func edges() throws {
        #expect(try Calculator.evaluate("0 * -1", locale: english).get().formatted == "0")
        #expect(try Calculator.evaluate("-0.00000000000001 * 0", locale: english).get().formatted == "0")
        #expect(try Calculator.evaluate("1 / 1000000000000", locale: english).get().plain == "0.000000000001")
    }

    @Test("the same text always gives the same value")
    func deterministic() {
        for _ in 0..<5 {
            #expect(value("200 + 10% - 3 * (4 ^ 2) / 7") == value("200 + 10% - 3 * (4 ^ 2) / 7"))
        }
    }
}

extension Double {
    func isApproximately(_ other: Double, tolerance: Double = 1e-9) -> Bool {
        abs(self - other) <= tolerance
    }
}

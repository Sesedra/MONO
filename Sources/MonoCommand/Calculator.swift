// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Why an expression has no value. Each case has one calm sentence.
public enum CalculatorError: Error, Equatable, Sendable {
    /// The text ends before the expression does: `2 +`, `(1 + 2`.
    case incomplete
    /// Something that is not part of an expression, or in the wrong place.
    case unexpectedInput
    /// A number written in a way that cannot be read: `1.2.3,4`, `1,23,4`.
    case malformedNumber
    case divisionByZero
    /// A value, intermediate or final, larger than `Calculator.maximumMagnitude`.
    case tooLarge
    /// No real result: the square root of a negative number written as a power.
    case notANumber
    /// Longer than `Calculator.maximumLength` characters.
    case tooLong
    /// Parentheses or signs nested deeper than `Calculator.maximumDepth`.
    case tooDeep

    /// English key of the sentence shown under the expression.
    public var message: String {
        switch self {
        case .incomplete: "The expression is not finished"
        case .unexpectedInput: "This is not an expression MONO can calculate"
        case .malformedNumber: "A number is written in a way MONO cannot read"
        case .divisionByZero: "Cannot divide by zero"
        case .tooLarge: "The result is too large"
        case .notANumber: "This has no real result"
        case .tooLong: "The expression is too long"
        case .tooDeep: "The expression is nested too deeply"
        }
    }
}

/// A calculated value, ready to show and to copy.
public struct CalculatorResult: Equatable, Sendable {
    public let value: Double
    /// For the user's eyes: grouped, with their decimal separator.
    public let formatted: String
    /// For code and spreadsheets: no grouping, `.` as decimal separator.
    public let plain: String
}

/// A small arithmetic evaluator, written by hand: a tokenizer and a recursive
/// descent parser that computes as it goes. It reads the user's text as data
/// only: no `NSExpression`, no script, nothing is ever executed.
///
/// Grammar (lowest precedence first):
///
///     expression := term (('+' | '-') term)*
///     term       := unary (('*' | '/') unary)*
///     unary      := ('-' | '+') unary | power
///     power      := postfix ('^' unary)?           right-associative; -2^2 = -4
///     postfix    := primary '%'* ('of' unary)?
///     primary    := number | '(' expression ')'
///
/// Percentages (see `docs/command.md`):
/// - `50%` is 0.5.
/// - `200 * 10%` is 20 and `200 / 10%` is 2000: a percentage is a fraction.
/// - `200 + 10%` is 220 and `200 - 10%` is 180: added to or subtracted from a
///   plain number, a percentage is that share **of the left operand**.
/// - `10% + 5%` is 0.15: two percentages add as fractions.
/// - `10% of 200` is 20. `of` is the only word understood, and only after a
///   percentage.
public enum Calculator {
    public static let maximumLength = 200
    public static let maximumDepth = 32
    /// Every integer up to here is exact in a `Double`.
    public static let maximumMagnitude = 1e15
    /// Digits kept after the decimal separator when formatting.
    public static let maximumFractionDigits = 10

    // MARK: Entry points

    /// Whether `text` should be treated as a calculation at all: it contains a
    /// digit and an operator (or a percent sign, or `of`), and nothing but
    /// expression characters. `42` alone is not a calculation; `safari` is not;
    /// `2 +` is one (an unfinished one).
    public static func looksLikeExpression(_ text: String) -> Bool {
        var hasDigit = false
        var hasOperator = false
        var letters = ""
        for character in text {
            if character.isASCII, character.isNumber {
                hasDigit = true
            } else if operatorCharacters.contains(character) {
                hasOperator = true
            } else if character.isLetter {
                letters.append(character)
            } else if !(character.isWhitespace || numberPunctuation.contains(character)) {
                return false
            }
        }
        if !letters.isEmpty {
            // The only word of the language.
            guard letters.lowercased().replacingOccurrences(of: "of", with: "").isEmpty else { return false }
            hasOperator = true
        }
        return hasDigit && hasOperator
    }

    /// Evaluates `text` and formats the result for `locale`.
    public static func evaluate(_ text: String, locale: Locale = .current) -> Result<CalculatorResult, CalculatorError> {
        switch value(of: text, locale: locale) {
        case .failure(let error):
            return .failure(error)
        case .success(let value):
            return .success(CalculatorResult(
                value: value,
                formatted: format(value, locale: locale),
                plain: format(value, locale: nil)
            ))
        }
    }

    /// The numeric value of `text`. `locale` only settles what a lone `,` or
    /// `.` followed by exactly three digits means (see `parseNumber`).
    public static func value(of text: String, locale: Locale = .current) -> Result<Double, CalculatorError> {
        guard text.count <= maximumLength else { return .failure(.tooLong) }
        do {
            var parser = Parser(tokens: try tokenize(text, groupingSeparator: locale.groupingSeparator))
            let result = try parser.parseExpression(depth: 0)
            guard parser.isAtEnd else { throw CalculatorError.unexpectedInput }
            return .success(try checked(result.number))
        } catch let error as CalculatorError {
            return .failure(error)
        } catch {
            return .failure(.unexpectedInput)
        }
    }

    /// `locale == nil` gives the plain form: no grouping, `.` for decimals.
    public static func format(_ value: Double, locale: Locale?) -> String {
        // -0 and values that round to it read as 0.
        let value = value == 0 ? 0 : value
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = locale ?? Locale(identifier: "en_US_POSIX")
        formatter.usesGroupingSeparator = locale != nil
        if value != 0, abs(value) < 1e-6 {
            // A fixed number of decimals would show a very small value as 0.
            formatter.usesSignificantDigits = true
            formatter.maximumSignificantDigits = maximumFractionDigits
        } else {
            formatter.minimumFractionDigits = 0
            formatter.maximumFractionDigits = maximumFractionDigits
        }
        formatter.roundingMode = .halfEven
        let text = formatter.string(from: NSNumber(value: value)) ?? "\(value)"
        // A tiny negative value rounds to "-0".
        return text == "-0" ? "0" : text
    }

    // MARK: Tokens

    enum Token: Equatable {
        case number(Double)
        case plus, minus, times, divide, power, percent, open, close, of
    }

    private static let operatorCharacters: Set<Character> = ["+", "-", "−", "*", "×", "·", "/", "÷", "^", "%"]
    private static let numberPunctuation: Set<Character> = [".", ",", "(", ")", "\u{00A0}", "\u{202F}"]
    /// Spaces a locale may put between groups of digits (French, Swiss…).
    private static let groupingSpaces: Set<Character> = ["\u{00A0}", "\u{202F}"]

    static func tokenize(_ text: String, groupingSeparator: String?) throws -> [Token] {
        var tokens: [Token] = []
        let characters = Array(text)
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character.isWhitespace {
                index += 1
            } else if character.isASCII, character.isNumber || character == "." || character == "," {
                var end = index
                while end < characters.count {
                    let next = characters[end]
                    let isDigit = next.isASCII && next.isNumber
                    // A grouping space only counts between two digits.
                    let isGroupingSpace = groupingSpaces.contains(next) && end + 1 < characters.count
                        && characters[end + 1].isASCII && characters[end + 1].isNumber && end > index
                    guard isDigit || next == "." || next == "," || isGroupingSpace else { break }
                    end += 1
                }
                tokens.append(.number(try parseNumber(String(characters[index..<end]), groupingSeparator: groupingSeparator)))
                index = end
            } else if character.isLetter {
                var end = index
                while end < characters.count, characters[end].isLetter { end += 1 }
                guard String(characters[index..<end]).lowercased() == "of" else { throw CalculatorError.unexpectedInput }
                tokens.append(.of)
                index = end
            } else {
                switch character {
                case "+": tokens.append(.plus)
                case "-", "−": tokens.append(.minus)
                case "*", "×", "·": tokens.append(.times)
                case "/", "÷": tokens.append(.divide)
                case "^": tokens.append(.power)
                case "%": tokens.append(.percent)
                case "(": tokens.append(.open)
                case ")": tokens.append(.close)
                default: throw CalculatorError.unexpectedInput
                }
                index += 1
            }
        }
        return tokens
    }

    /// Reads one number. Both `.` and `,` are accepted:
    ///
    /// 1. Both present: the one that comes last is the decimal separator, the
    ///    other groups thousands (`1,234.56` and `1.234,56` are 1234.56).
    /// 2. One of them, several times: it groups thousands (`1,234,567`).
    /// 3. One of them, once: it is the decimal separator (`1,5` and `1.5` are
    ///    1.5), unless it is the grouping separator of the user's locale and
    ///    what follows is exactly three digits after one to three digits: then
    ///    it groups thousands (`1,000` is 1000 in English, 1 in French).
    ///
    /// Groups of thousands must be well formed (three digits each), otherwise
    /// the number is refused rather than guessed.
    static func parseNumber(_ raw: String, groupingSeparator: String?) throws -> Double {
        if raw.contains(where: { groupingSpaces.contains($0) }) {
            return try parseSpaceGroupedNumber(raw)
        }
        let text = raw
        let dots = text.filter { $0 == "." }.count
        let commas = text.filter { $0 == "," }.count
        var decimal: Character?
        var grouping: Character?

        if dots > 0, commas > 0 {
            let lastDot = text.lastIndex(of: ".")!
            let lastComma = text.lastIndex(of: ",")!
            decimal = lastDot > lastComma ? "." : ","
            grouping = decimal == "." ? "," : "."
            guard text.filter({ $0 == decimal }).count == 1 else { throw CalculatorError.malformedNumber }
        } else if dots + commas > 1 {
            grouping = dots > 0 ? "." : ","
        } else if dots + commas == 1 {
            let separator: Character = dots == 1 ? "." : ","
            let parts = text.split(separator: separator, omittingEmptySubsequences: false)
            let looksGrouped = parts.count == 2 && (1...3).contains(parts[0].count) && parts[1].count == 3
                && parts[0].first != "0"
            if looksGrouped, groupingSeparator == String(separator) {
                grouping = separator
            } else {
                decimal = separator
            }
        }

        var integerPart = text
        var fractionPart = ""
        if let decimal {
            let parts = text.split(separator: decimal, omittingEmptySubsequences: false)
            guard parts.count == 2 else { throw CalculatorError.malformedNumber }
            integerPart = String(parts[0])
            fractionPart = String(parts[1])
        }
        if let grouping, integerPart.contains(grouping) {
            let groups = integerPart.split(separator: grouping, omittingEmptySubsequences: false)
            guard let first = groups.first, (1...3).contains(first.count),
                  groups.dropFirst().allSatisfy({ $0.count == 3 })
            else { throw CalculatorError.malformedNumber }
            integerPart = groups.joined()
        }
        guard !fractionPart.contains(where: { !$0.isNumber }), !integerPart.contains(where: { !$0.isNumber }),
              !(integerPart.isEmpty && fractionPart.isEmpty)
        else { throw CalculatorError.malformedNumber }
        guard let value = Double("\(integerPart.isEmpty ? "0" : integerPart).\(fractionPart.isEmpty ? "0" : fractionPart)") else {
            throw CalculatorError.malformedNumber
        }
        return try checked(value)
    }

    /// A number whose digits are grouped with (non-breaking) spaces, as
    /// French or Swedish write them: `1 234 567,5`. The spaces are the
    /// grouping, so a `.` or a `,` can only be the decimal separator, once.
    /// Groups must be well formed here too (one to three digits, then three
    /// by three, none after the decimal separator): `1 00` is refused, not
    /// read as 100 (registry, QA3-57).
    private static func parseSpaceGroupedNumber(_ raw: String) throws -> Double {
        let text = String(raw.map { groupingSpaces.contains($0) ? " " : $0 })
        let separators = text.filter { $0 == "." || $0 == "," }
        guard separators.count <= 1 else { throw CalculatorError.malformedNumber }
        let parts = separators.first.map { text.split(separator: $0, omittingEmptySubsequences: false) } ?? [Substring(text)]
        let groups = parts[0].split(separator: " ", omittingEmptySubsequences: false)
        let fraction = parts.count == 2 ? String(parts[1]) : ""
        guard let first = groups.first, (1...3).contains(first.count), groups.dropFirst().allSatisfy({ $0.count == 3 }),
              !groups.joined().contains(where: { !$0.isNumber }), !fraction.contains(where: { !$0.isNumber }),
              let value = Double("\(groups.joined()).\(fraction.isEmpty ? "0" : fraction)")
        else { throw CalculatorError.malformedNumber }
        return try checked(value)
    }

    // MARK: Parser

    /// A value and whether it was written as a percentage.
    struct Operand {
        var number: Double
        var isPercentage = false
    }

    struct Parser {
        let tokens: [Token]
        var position = 0

        var isAtEnd: Bool { position >= tokens.count }
        private var current: Token? { position < tokens.count ? tokens[position] : nil }

        private mutating func take(_ token: Token) -> Bool {
            guard current == token else { return false }
            position += 1
            return true
        }

        mutating func parseExpression(depth: Int) throws -> Operand {
            guard depth <= Calculator.maximumDepth else { throw CalculatorError.tooDeep }
            var left = try parseTerm(depth: depth)
            while true {
                let sign: Double
                if take(.plus) { sign = 1 } else if take(.minus) { sign = -1 } else { break }
                let right = try parseTerm(depth: depth)
                if right.isPercentage, !left.isPercentage {
                    // 200 + 10 %: ten per cent of the 200.
                    left = Operand(number: try Calculator.checked(left.number + sign * left.number * right.number))
                } else {
                    left = Operand(
                        number: try Calculator.checked(left.number + sign * right.number),
                        isPercentage: left.isPercentage && right.isPercentage
                    )
                }
            }
            return left
        }

        private mutating func parseTerm(depth: Int) throws -> Operand {
            var left = try parseUnary(depth: depth)
            while true {
                if take(.times) {
                    let right = try parseUnary(depth: depth)
                    left = Operand(number: try Calculator.checked(left.number * right.number))
                } else if take(.divide) {
                    let right = try parseUnary(depth: depth)
                    guard right.number != 0 else { throw CalculatorError.divisionByZero }
                    left = Operand(number: try Calculator.checked(left.number / right.number))
                } else {
                    break
                }
            }
            return left
        }

        private mutating func parseUnary(depth: Int) throws -> Operand {
            guard depth <= Calculator.maximumDepth else { throw CalculatorError.tooDeep }
            if take(.minus) {
                var operand = try parseUnary(depth: depth + 1)
                operand.number = -operand.number
                return operand
            }
            if take(.plus) { return try parseUnary(depth: depth + 1) }
            return try parsePower(depth: depth)
        }

        private mutating func parsePower(depth: Int) throws -> Operand {
            let base = try parsePostfix(depth: depth)
            guard take(.power) else { return base }
            let exponent = try parseUnary(depth: depth + 1)
            let value = pow(base.number, exponent.number)
            guard !value.isNaN else { throw CalculatorError.notANumber }
            // 0 to a negative power.
            guard !(base.number == 0 && exponent.number < 0) else { throw CalculatorError.divisionByZero }
            return Operand(number: try Calculator.checked(value))
        }

        private mutating func parsePostfix(depth: Int) throws -> Operand {
            var operand = try parsePrimary(depth: depth)
            while take(.percent) {
                operand = Operand(number: operand.number / 100, isPercentage: true)
            }
            if current == .of {
                // "of" only follows a percentage: 10 % of 200.
                guard operand.isPercentage else { throw CalculatorError.unexpectedInput }
                position += 1
                let whole = try parseUnary(depth: depth + 1)
                operand = Operand(number: try Calculator.checked(operand.number * whole.number))
            }
            return operand
        }

        private mutating func parsePrimary(depth: Int) throws -> Operand {
            guard let token = current else { throw CalculatorError.incomplete }
            switch token {
            case .number(let value):
                position += 1
                return Operand(number: value)
            case .open:
                position += 1
                let inner = try parseExpression(depth: depth + 1)
                guard take(.close) else {
                    throw isAtEnd ? CalculatorError.incomplete : CalculatorError.unexpectedInput
                }
                return inner
            default:
                throw CalculatorError.unexpectedInput
            }
        }
    }

    static func checked(_ value: Double) throws -> Double {
        guard !value.isNaN else { throw CalculatorError.notANumber }
        guard value.isFinite, abs(value) <= maximumMagnitude else { throw CalculatorError.tooLarge }
        return value
    }
}

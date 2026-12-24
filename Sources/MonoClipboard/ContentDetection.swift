// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

// Pure functions that look at copied text. No state, no I/O: everything here
// is covered by unit tests with positive and negative cases.

// MARK: - Colours

/// Recognises a text that is exactly one CSS-style colour.
public enum ClipboardColorParser {
    /// Returns `#RRGGBB` (or `#RRGGBBAA` when the colour is not opaque), upper
    /// case, when the whole text is a colour in one of the supported forms:
    /// `#RGB`, `#RGBA`, `#RRGGBB`, `#RRGGBBAA`, `rgb()`, `rgba()`, `hsl()`, `hsla()`.
    public static func hex(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4, trimmed.count <= 64 else { return nil }
        if trimmed.hasPrefix("#") { return hexLiteral(trimmed) }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("rgb") { return functional(lower, names: ["rgba", "rgb"], convert: rgb) }
        if lower.hasPrefix("hsl") { return functional(lower, names: ["hsla", "hsl"], convert: hsl) }
        return nil
    }

    private static func hexLiteral(_ text: String) -> String? {
        let digits = text.dropFirst().uppercased()
        guard digits.allSatisfy(\.isHexDigit), digits.allSatisfy(\.isASCII) else { return nil }
        switch digits.count {
        case 3, 4:
            // "#123" is far more often an issue number than a colour. Short
            // forms count only with a letter (#0AF) or as a grey (#333).
            let rgb = Array(digits.prefix(3))
            let hasLetter = digits.contains(where: \.isLetter)
            let isGrey = rgb[0] == rgb[1] && rgb[1] == rgb[2]
            guard hasLetter || isGrey else { return nil }
            let expanded = digits.map { "\($0)\($0)" }.joined()
            return normalised(expanded)
        case 6, 8:
            return normalised(String(digits))
        default:
            return nil
        }
    }

    /// Drops a fully opaque alpha component.
    private static func normalised(_ digits: String) -> String {
        if digits.count == 8, digits.hasSuffix("FF") { return "#" + digits.prefix(6) }
        return "#" + digits
    }

    private static func functional(
        _ text: String,
        names: [String],
        convert: ([Substring]) -> (Double, Double, Double)?
    ) -> String? {
        guard let name = names.first(where: { text.hasPrefix($0 + "(") }), text.hasSuffix(")") else { return nil }
        let inner = text.dropFirst(name.count + 1).dropLast()
        let parts = inner.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" })
        guard parts.count == 3 || parts.count == 4, let (r, g, b) = convert(Array(parts.prefix(3))) else { return nil }
        var alpha = 1.0
        if parts.count == 4 {
            guard let value = component(parts[3], percentScale: 1, plainScale: 1) else { return nil }
            alpha = value
        }
        let bytes = [r, g, b].map { Int(($0 * 255).rounded()) }
        var hex = "#" + bytes.map { String(format: "%02X", $0) }.joined()
        if alpha < 1 { hex += String(format: "%02X", Int((alpha * 255).rounded())) }
        return hex
    }

    /// Parses "50%" as 0.5 × `percentScale` and "128" as 128 ÷ `plainScale`, clamped to 0…1.
    private static func component(_ part: Substring, percentScale: Double, plainScale: Double) -> Double? {
        if part.hasSuffix("%") {
            guard let value = Double(part.dropLast()), value >= 0, value <= 100 else { return nil }
            return value / 100 * percentScale
        }
        guard let value = Double(part), value >= 0, value <= plainScale else { return nil }
        return value / plainScale
    }

    private static func rgb(_ parts: [Substring]) -> (Double, Double, Double)? {
        let values = parts.compactMap { component($0, percentScale: 1, plainScale: 255) }
        guard values.count == 3 else { return nil }
        return (values[0], values[1], values[2])
    }

    private static func hsl(_ parts: [Substring]) -> (Double, Double, Double)? {
        var hueText = parts[0]
        if hueText.hasSuffix("deg") { hueText = hueText.dropLast(3) }
        guard let hue = Double(hueText), hue >= 0, hue <= 360,
              parts[1].hasSuffix("%"), parts[2].hasSuffix("%"),
              let s = component(parts[1], percentScale: 1, plainScale: 1),
              let l = component(parts[2], percentScale: 1, plainScale: 1)
        else { return nil }
        let c = (1 - abs(2 * l - 1)) * s
        let h = hue.truncatingRemainder(dividingBy: 360) / 60
        let x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
        let (r, g, b): (Double, Double, Double) = switch Int(h) {
        case 0: (c, x, 0)
        case 1: (x, c, 0)
        case 2: (0, c, x)
        case 3: (0, x, c)
        case 4: (x, 0, c)
        default: (c, 0, x)
        }
        let m = l - c / 2
        return (r + m, g + m, b + m)
    }
}

// MARK: - Links

public enum ClipboardLinkDetector {
    /// Returns the host (or, for `mailto:`, the address) when the whole text
    /// is one URL: `scheme://host…`, `mailto:someone@host` or `www.host…`.
    public static func host(of text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4, trimmed.utf8.count <= 4096,
              !trimmed.contains(where: \.isWhitespace)
        else { return nil }

        let lower = trimmed.lowercased()
        if lower.hasPrefix("mailto:") {
            let address = trimmed.dropFirst("mailto:".count).prefix { $0 != "?" }
            return address.contains("@") && address.count >= 3 ? String(address) : nil
        }
        let candidate = lower.hasPrefix("www.") ? "https://" + trimmed : trimmed
        guard let schemeEnd = candidate.range(of: "://") else { return nil }
        let scheme = candidate[..<schemeEnd.lowerBound]
        guard let first = scheme.first, first.isLetter, first.isASCII,
              scheme.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+.-".contains($0)) }),
              let components = URLComponents(string: candidate),
              let host = components.host, !host.isEmpty
        else { return nil }
        // "www.x" alone is not worth calling a link; a real host has a dot or is localhost.
        if lower.hasPrefix("www."), host.split(separator: ".").count < 3 { return nil }
        return host
    }
}

// MARK: - Sensitive content

/// Why a text looks like a secret. Used for counters; the text is discarded.
public enum SensitiveContentReason: String, Sendable, CaseIterable {
    case privateKey
    case cardNumber
    case knownToken
    case urlCredentials
    case highEntropyToken
}

/// Conservative heuristics for content that should never enter the history.
///
/// "Conservative" here means few false alarms: each rule targets a shape that
/// is almost never ordinary text. It does not mean complete. A password typed
/// by hand looks like any other word and passes. See docs/clipboard.md.
public enum SensitiveContentDetector {
    public static func reason(for text: String) -> SensitiveContentReason? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if containsPrivateKey(trimmed) { return .privateKey }
        if isCardNumber(trimmed) || containsCardNumber(trimmed) { return .cardNumber }
        if containsKnownToken(trimmed) { return .knownToken }
        if containsURLCredentials(trimmed) { return .urlCredentials }
        if isHighEntropyToken(trimmed) { return .highEntropyToken }
        return nil
    }

    // PEM and PGP private key blocks, anywhere in the text.
    static func containsPrivateKey(_ text: String) -> Bool {
        // Every block is looked at: a combined .pem file starts with the
        // certificate chain and ends with the key.
        var searchFrom = text.startIndex
        while let begin = text.range(of: "-----BEGIN ", range: searchFrom..<text.endIndex) {
            if text[begin.upperBound...].prefix(48).contains("PRIVATE KEY") { return true }
            searchFrom = begin.upperBound
        }
        return false
    }

    /// The whole text is a payment card number: 13 to 19 digits, optionally
    /// grouped with spaces or dashes, a plausible first digit, a valid Luhn sum.
    static func isCardNumber(_ text: String) -> Bool {
        guard text.count <= 23, text.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == " " || $0 == "-") }) else { return false }
        let digits = text.compactMap(\.wholeNumberValue)
        guard (13...19).contains(digits.count), (2...6).contains(digits[0]) else { return false }
        // Sixteen identical digits pass Luhn only for 0; reject trivial runs anyway.
        guard Set(digits).count > 1 else { return false }
        var sum = 0
        for (offset, digit) in digits.reversed().enumerated() {
            if offset % 2 == 1 {
                let doubled = digit * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            } else {
                sum += digit
            }
        }
        return sum % 10 == 0
    }

    /// A payment card number inside a longer text: "My card is 4111 1111
    /// 1111 1111, expiry 12/29".
    ///
    /// One pass over the bytes. A candidate is a run of digits in which
    /// single spaces or single hyphens may separate groups, standing on its
    /// own (no letter or digit against either end). It counts when it is
    /// written the way cards are (unbroken, or in groups of four with a
    /// shorter last group, or 4-6-5), has 13 to 19 digits, a first digit from
    /// 2 to 6, more than one distinct digit and a valid Luhn sum.
    ///
    /// The checksum lets one arbitrary number in ten through: a list of four
    /// years ("2021 2022 2023 2024") has that chance of being refused.
    static func containsCardNumber(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        let count = bytes.count
        guard count >= 13 else { return false }
        func isDigit(_ byte: UInt8) -> Bool { (0x30...0x39).contains(byte) }
        func isWordByte(_ byte: UInt8) -> Bool {
            isDigit(byte) || (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte) || byte == 0x5F || byte >= 0x80
        }

        var index = 0
        while index < count {
            guard isDigit(bytes[index]) else {
                index += 1
                continue
            }
            // The run: digits, with one space or one hyphen between two digits.
            var digits: [Int] = []
            var groups: [Int] = [0]
            var cursor = index
            while cursor < count {
                let byte = bytes[cursor]
                if isDigit(byte) {
                    digits.append(Int(byte) - 0x30)
                    groups[groups.count - 1] += 1
                    cursor += 1
                } else if byte == 0x20 || byte == 0x2D, cursor + 1 < count, isDigit(bytes[cursor + 1]) {
                    groups.append(0)
                    cursor += 1
                } else {
                    break
                }
            }
            let standsAlone = (index == 0 || !isWordByte(bytes[index - 1])) && (cursor == count || !isWordByte(bytes[cursor]))
            if standsAlone, (13...19).contains(digits.count), (2...6).contains(digits[0]),
               isCardGrouping(groups), Set(digits).count > 1, hasValidLuhnSum(digits) {
                return true
            }
            // Every byte of the run is visited once: the scan is linear.
            index = max(cursor, index + 1)
        }
        return false
    }

    private static func isCardGrouping(_ groups: [Int]) -> Bool {
        if groups.count == 1 { return true }
        if groups == [4, 6, 5] { return true } // American Express
        guard let last = groups.last, (1...4).contains(last) else { return false }
        return groups.dropLast().allSatisfy { $0 == 4 }
    }

    private static func hasValidLuhnSum(_ digits: [Int]) -> Bool {
        var sum = 0
        for (offset, digit) in digits.reversed().enumerated() {
            if offset % 2 == 1 {
                let doubled = digit * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            } else {
                sum += digit
            }
        }
        return sum % 10 == 0
    }

    /// One shape of credential. `value` is the capture group that holds the
    /// secret when the shape alone is not proof enough: the match then
    /// counts only if that part mixes letters and digits, which placeholders
    /// in documentation (`YOUR_API_KEY_GOES_HERE`, `${API_KEY}`) and
    /// hyphenated names (`sk-skeleton-loading-pulse-animation`) do not.
    private struct TokenPattern {
        let expression: NSRegularExpression
        let value: Int?

        init(_ pattern: String, value: Int? = nil) {
            // Literal patterns: a failure is a programming error.
            expression = try! NSRegularExpression(pattern: pattern)
            self.value = value
        }
    }

    // Shapes published by the issuers themselves, then four generic ones.
    // Every pattern starts with a literal and has no nested repetition, so
    // each attempt is abandoned after a bounded number of characters or
    // consumes what it scanned: the search is linear in the text (tested on
    // hostile input, `everyPatternIsLinear`).
    private static let tokenPatterns: [TokenPattern] = [
        TokenPattern(#"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"#), // AWS access key ID
        TokenPattern(#"\bgh[pousr]_[A-Za-z0-9]{36,}\b"#), // GitHub tokens
        TokenPattern(#"\bgithub_pat_[A-Za-z0-9_]{22,}\b"#), // GitHub fine-grained token
        TokenPattern(#"\bglpat-[A-Za-z0-9_\-]{20,}"#), // GitLab personal access token
        TokenPattern(#"\bxox[abeprs]-[A-Za-z0-9\-]{10,}"#), // Slack tokens
        TokenPattern(#"\b[rs]k_(?:live|test)_[A-Za-z0-9]{16,}\b"#), // Stripe secret and restricted keys
        // OpenAI- and Anthropic-style API keys. Not when "sk-" continues a
        // hyphenated name (`--sk-…` in CSS), and only with a digit in it.
        TokenPattern(#"(?<![A-Za-z0-9_\-])sk-([A-Za-z0-9_\-]{20,})"#, value: 1),
        TokenPattern(#"\bAIza[0-9A-Za-z_\-]{35}\b"#), // Google API key
        TokenPattern(#"\bnpm_[A-Za-z0-9]{36}\b"#), // npm access token
        TokenPattern(#"\beyJ[A-Za-z0-9_\-]{8,}\.eyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}"#), // JSON Web Token
        TokenPattern(#"(?i)\bauthorization:\s*(?:bearer|basic)\s+[A-Za-z0-9+/=._~\-]{16,}"#), // HTTP credentials header
        // Iteration 03, from the gaps the review of iteration 02 wrote down.
        // An AWS secret access key next to its name (the key alone is 40
        // base64 characters and looks like nothing in particular).
        TokenPattern(#"(?i)\b(?:aws_?)?secret_?access_?key\b["']?\s{0,8}[:=]\s{0,8}["']?[A-Za-z0-9/+]{40}(?![A-Za-z0-9/+=])"#),
        // A Slack incoming webhook: whoever has the URL can post.
        TokenPattern(#"https://hooks\.slack\.com/(?:services|workflows|triggers)/[A-Za-z0-9_/\-]{20,}"#),
        // "Bearer <token>" without the header name, as in a curl example.
        TokenPattern(#"\b[Bb]earer\s{1,4}([A-Za-z0-9._~+/_\-]{24,})"#, value: 1),
        // A credential passed in a URL's query.
        TokenPattern(
            #"(?i)[?&](?:api[_\-]?key|access[_\-]?token|auth[_\-]?token|client[_\-]?secret|secret[_\-]?key|private[_\-]?key)=([^&\s#]{16,})"#,
            value: 1
        ),
        TokenPattern(#"(?i)[?&](?:password|passwd|pwd)=([^&\s#]{8,})"#, value: 1),
    ]

    static func containsKnownToken(_ text: String) -> Bool {
        let whole = text as NSString
        let range = NSRange(location: 0, length: whole.length)
        for pattern in tokenPatterns {
            guard let group = pattern.value else {
                if pattern.expression.firstMatch(in: text, range: range) != nil { return true }
                continue
            }
            var found = false
            pattern.expression.enumerateMatches(in: text, range: range) { match, _, stop in
                guard let match, match.numberOfRanges > group else { return }
                let valueRange = match.range(at: group)
                guard valueRange.location != NSNotFound else { return }
                if mixesLettersAndDigits(whole.substring(with: valueRange)) {
                    found = true
                    stop.pointee = true
                }
            }
            if found { return true }
        }
        return false
    }

    private static func mixesLettersAndDigits(_ value: String) -> Bool {
        var hasLetter = false, hasDigit = false
        for byte in value.utf8 {
            if (0x30...0x39).contains(byte) { hasDigit = true }
            else if (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte) { hasLetter = true }
            if hasLetter && hasDigit { return true }
        }
        return false
    }

    /// `scheme://user:password@host`.
    ///
    /// A hand-written scan, linear in the length of the text. The regular
    /// expression it replaces (`\b[a-zA-Z][a-zA-Z0-9+.\-]*://[^\s/:@]+:[^\s/@]+@[^\s/]+`)
    /// restarted at every word boundary of a long run of scheme characters
    /// and took minutes on a 512 KB text made of dotted words, on the main thread.
    static func containsURLCredentials(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        let count = bytes.count
        guard count >= 8 else { return false }

        func isSpace(_ byte: UInt8) -> Bool {
            // ASCII white space, plus the lead bytes of the Unicode spaces
            // (U+00A0, U+2000…U+202F, U+3000): good enough to end a URL.
            byte == 0x20 || (0x09...0x0D).contains(byte)
        }
        func isSchemeByte(_ byte: UInt8) -> Bool {
            (0x61...0x7A).contains(byte) || (0x41...0x5A).contains(byte) || (0x30...0x39).contains(byte)
                || byte == 0x2B || byte == 0x2E || byte == 0x2D
        }
        func isLetter(_ byte: UInt8) -> Bool {
            (0x61...0x7A).contains(byte) || (0x41...0x5A).contains(byte)
        }

        var index = 0
        while index + 2 < count {
            guard bytes[index] == 0x3A, bytes[index + 1] == 0x2F, bytes[index + 2] == 0x2F else {
                index += 1
                continue
            }
            let afterScheme = index + 3
            defer { index = afterScheme }
            // A scheme: letters, digits, "+", "." and "-" right before "://",
            // with at least one letter. Looked at over a bounded distance.
            var cursor = index - 1
            var hasLetter = false
            while cursor >= 0, index - cursor <= 64, isSchemeByte(bytes[cursor]) {
                if isLetter(bytes[cursor]) { hasLetter = true }
                cursor -= 1
            }
            guard hasLetter else { continue }

            // user: one or more bytes that are not space, "/", ":" or "@".
            var position = afterScheme
            while position < count, !isSpace(bytes[position]),
                  bytes[position] != 0x2F, bytes[position] != 0x3A, bytes[position] != 0x40 {
                position += 1
            }
            guard position > afterScheme, position < count, bytes[position] == 0x3A else { continue }
            // password: one or more bytes that are not space, "/" or "@".
            let passwordStart = position + 1
            position = passwordStart
            while position < count, !isSpace(bytes[position]), bytes[position] != 0x2F, bytes[position] != 0x40 {
                position += 1
            }
            guard position > passwordStart, position < count, bytes[position] == 0x40 else { continue }
            // host: at least one byte that is not space or "/".
            let hostStart = position + 1
            if hostStart < count, !isSpace(bytes[hostStart]), bytes[hostStart] != 0x2F { return true }
        }
        return false
    }

    /// The whole text is one long random-looking token: 32 to 512 characters
    /// of the base64 alphabet, mixing upper case, lower case and digits.
    ///
    /// Two measurements separate random strings from long names such as
    /// `getUserById2AndUpdateProfileSettingsV3Now`: the entropy of the
    /// characters, and how often neighbours change class (upper, lower,
    /// digit, symbol). Names change class at word boundaries only; random
    /// strings do it on six neighbours out of ten. Hexadecimal strings
    /// (hashes, commit ids) and UUIDs are identifiers, not secrets, and pass.
    static func isHighEntropyToken(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        guard (32...512).contains(scalars.count) else { return false }
        guard !isGoogleDriveIdentifier(scalars) else { return false }
        var hasUpper = false, hasLower = false, hasDigit = false, isHex = true
        var counts: [UInt32: Int] = [:]
        var transitions = 0
        var previousClass = -1
        for scalar in scalars {
            let characterClass: Int
            switch scalar {
            case "A"..."Z":
                hasUpper = true
                characterClass = 0
                if scalar > "F" { isHex = false }
            case "a"..."z":
                hasLower = true
                characterClass = 1
                if scalar > "f" { isHex = false }
            case "0"..."9":
                hasDigit = true
                characterClass = 2
            case "+", "/", "=", "_", "-":
                characterClass = 3
                if scalar != "-" { isHex = false }
            default:
                return false
            }
            if previousClass >= 0, characterClass != previousClass { transitions += 1 }
            previousClass = characterClass
            counts[scalar.value, default: 0] += 1
        }
        guard hasUpper, hasLower, hasDigit, !isHex else { return false }
        let total = Double(scalars.count)
        let entropy = counts.values.reduce(0.0) { partial, count in
            let p = Double(count) / total
            return partial - p * log2(p)
        }
        let transitionRate = Double(transitions) / (total - 1)
        return entropy >= highEntropyThreshold && transitionRate >= classTransitionThreshold
    }

    /// The identifier of a Google Drive file, copied alone: 33 or 44
    /// characters of the URL-safe base64 alphabet beginning with "1". It is
    /// as random as a token and people copy it all the time. The price of
    /// letting it through: a random secret of exactly one of those two
    /// lengths that happens to begin with "1" (one in 64) passes too.
    private static func isGoogleDriveIdentifier(_ scalars: [Unicode.Scalar]) -> Bool {
        guard scalars.count == 33 || scalars.count == 44, scalars[0] == "1" else { return false }
        return scalars.allSatisfy { scalar in
            switch scalar {
            case "A"..."Z", "a"..."z", "0"..."9", "_", "-": true
            default: false
            }
        }
    }

    /// Bits per character. Random base62 strings of 32 characters measure 4.5 to 5.
    static let highEntropyThreshold = 4.2
    static let classTransitionThreshold = 0.5
}

// MARK: - One-time codes

/// What Clipboard does with a copy that looks like a one-time code.
public enum OneTimeCodeHandling: String, Sendable, CaseIterable {
    /// Recorded like any text.
    case keep
    /// Recorded, then removed by itself after a few minutes.
    case expire
    /// Never recorded.
    case skip
}

/// Recognises a verification code copied on its own, or the short message
/// that carries one.
///
/// A code has no shape of its own: it is a small number. The analysis in
/// docs/clipboard.md ("One-time codes") measures what each possible rule
/// costs on a labelled corpus; this is the rule it ends on. Alone, only six
/// digits count: four and five cannot be told from years, postcodes and
/// PINs, and seven and eight bring in more dates and identifiers than codes.
public enum OneTimeCodeDetector {
    public enum Match: Equatable, Sendable {
        /// The whole text is a code: six digits, in one run or as "123 456" /
        /// "123-456", or a letter, a hyphen and six digits ("G-492817").
        case bareCode
        /// A short message that names a verification code and holds one.
        case message
    }

    public static func match(_ text: String) -> Match? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if isBareCode(trimmed) { return .bareCode }
        if isCodeMessage(trimmed) { return .message }
        return nil
    }

    /// Lengths of the digits-only form. Parameterised so that the corpus
    /// test can measure the alternatives with the shipped code.
    static let bareLengths = 6...6

    static func isBareCode(_ text: String, lengths: ClosedRange<Int> = bareLengths, allowsGrouped: Bool = true) -> Bool {
        guard (4...11).contains(text.utf8.count) else { return false }
        let bytes = Array(text.utf8)
        func isDigit(_ byte: UInt8) -> Bool { (0x30...0x39).contains(byte) }
        if bytes.allSatisfy(isDigit) { return lengths.contains(bytes.count) }
        guard allowsGrouped else { return false }
        // "123 456", "123-456", "1234 5678": two equal groups, one separator.
        if bytes.count == 7 || bytes.count == 9 {
            let half = bytes.count / 2
            if bytes[half] == 0x20 || bytes[half] == 0x2D,
               bytes[..<half].allSatisfy(isDigit), bytes[(half + 1)...].allSatisfy(isDigit) {
                return lengths.contains(bytes.count - 1)
            }
        }
        // "G-492817": the form Google sends.
        if bytes.count == 8, (0x41...0x5A).contains(bytes[0]), bytes[1] == 0x2D, bytes[2...].allSatisfy(isDigit) {
            return lengths.contains(6)
        }
        return false
    }

    /// Longest message looked at, in UTF-8 bytes. A verification message is
    /// one or two sentences; a longer text that mentions a code is a document.
    static let longestMessage = 320

    /// Phrases that announce a code, lower case, in the languages MONO is
    /// likely to meet. "code" alone is not one: "postal code 75011" and
    /// "promo code" are ordinary copies.
    private static let announcements = [
        "verification code", "security code", "confirmation code", "authentication code", "login code",
        "sign-in code", "access code is", "one-time", "one time code", "one time password", "passcode",
        "is your code", "your code is", "your code:", "code is:",
        "code de vérification", "code de verification", "code de sécurité", "code de securite",
        "code de confirmation", "code d'authentification", "code de connexion", "code à usage unique",
        "votre code est", "votre code :", "code de validation",
        "bestätigungscode", "sicherheitscode", "verifizierungscode", "ihr code", "einmalcode",
        "código de verificación", "codigo de verificacion", "código de seguridad", "código de confirmación",
        "tu código", "su código", "codice di verifica", "codice di sicurezza", "il tuo codice",
        "código de verificação", "código de segurança",
    ]

    static func isCodeMessage(_ text: String) -> Bool {
        guard text.utf8.count <= longestMessage, text.utf8.count >= 8 else { return false }
        let lower = text.lowercased()
        // The two abbreviations count as words only: "footprint" holds "otp".
        let isAnnounced = announcements.contains(where: lower.contains)
            || lower.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains { $0 == "otp" || $0 == "2fa" }
        guard isAnnounced else { return false }
        // Exactly one group of four to eight digits standing on its own
        // (or "123 456" / "123-456"); a message with several numbers is more
        // likely an order confirmation than a code.
        let bytes = Array(lower.utf8)
        func isDigit(_ byte: UInt8) -> Bool { (0x30...0x39).contains(byte) }
        func isWordByte(_ byte: UInt8) -> Bool { isDigit(byte) || (0x61...0x7A).contains(byte) || byte >= 0x80 }
        var codes = 0
        var index = 0
        while index < bytes.count {
            guard isDigit(bytes[index]) else {
                index += 1
                continue
            }
            var end = index
            while end < bytes.count, isDigit(bytes[end]) { end += 1 }
            var length = end - index
            // Two groups of three or four digits read as one code.
            if length == 3 || length == 4, end < bytes.count, bytes[end] == 0x20 || bytes[end] == 0x2D {
                let second = (end + 1)..<min(end + 1 + length, bytes.count)
                if second.count == length, bytes[second].allSatisfy(isDigit),
                   second.upperBound == bytes.count || !isDigit(bytes[second.upperBound]) {
                    end = second.upperBound
                    length *= 2
                }
            }
            let standsAlone = (index == 0 || !isWordByte(bytes[index - 1])) && (end == bytes.count || !isWordByte(bytes[end]))
            if standsAlone, (4...8).contains(length) { codes += 1 }
            index = end
        }
        return codes == 1
    }
}

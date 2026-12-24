// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCore
import Testing
@testable import MonoClipboard

// QA, iteration 02. Privacy invariants of MONO Clipboard, checked over many
// generated inputs rather than a few hand-picked ones. Nothing here touches
// the user's pasteboard: fakes, temporary folders, throwaway preferences.

/// Deterministic generator, so a failure can be reproduced from its seed.
struct QARandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func string(_ length: Int, from alphabet: String) -> String {
        let characters = Array(alphabet)
        return String((0..<length).map { _ in characters[Int(next() % UInt64(characters.count))] })
    }
}

enum QAAlphabet {
    static let upper = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
    static let lower = "abcdefghijklmnopqrstuvwxyz"
    static let digits = "0123456789"
    static let base62 = upper + lower + digits
    static let upperDigits = upper + digits
    static let base64url = base62 + "_-"
}

/// A pasteboard whose content is replaced by a concealed secret between the
/// moment its type names are read and the moment its text is read: what a
/// password manager copying a few microseconds after another copy looks like.
@MainActor
final class RacingPasteboard: PasteboardAccessing {
    var changeCount = 1
    var access = PasteboardAccess.allowed
    private var entries: [String: Data]
    private let replacement: [String: Data]
    private var hasRaced = false

    init(first: String, thenConcealed secret: String) {
        entries = [PasteboardTypeName.string: Data(first.utf8)]
        replacement = [
            PasteboardTypeName.string: Data(secret.utf8),
            PasteboardTypeName.concealed: Data(),
        ]
    }

    func types() -> [String] { Array(entries.keys) }

    func string(forType type: String) -> String? {
        if !hasRaced {
            hasRaced = true
            entries = replacement
            changeCount += 1
        }
        return entries[type].flatMap { String(data: $0, encoding: .utf8) }
    }

    func data(forType type: String) -> Data? { entries[type] }
    func fileURLs() -> [URL] { [] }
    func write(_ content: ClipboardContent) -> Int { changeCount }
}

@MainActor
@Suite("QA · Clipboard privacy")
struct ClipboardPrivacyQATests {
    // MARK: Secret detectors, over generated inputs

    /// One generated secret per known shape.
    static func knownToken(_ index: Int, _ random: inout QARandom) -> String {
        switch index % 12 {
        case 0: "AKIA" + random.string(16, from: QAAlphabet.upperDigits)
        case 1: "ASIA" + random.string(16, from: QAAlphabet.upperDigits)
        case 2: "ghp_" + random.string(36, from: QAAlphabet.base62)
        case 3: "github_pat_" + random.string(40, from: QAAlphabet.base62 + "_")
        case 4: "glpat-" + random.string(20, from: QAAlphabet.base62)
        case 5: "xoxb-" + random.string(12, from: QAAlphabet.digits) + "-" + random.string(24, from: QAAlphabet.base62)
        case 6: "sk_live_" + random.string(24, from: QAAlphabet.base62)
        case 7: "sk-" + random.string(48, from: QAAlphabet.base62)
        case 8: "AIza" + random.string(35, from: QAAlphabet.base62)
        case 9: "npm_" + random.string(36, from: QAAlphabet.base62)
        case 10:
            "eyJ" + random.string(20, from: QAAlphabet.base62) + ".eyJ" + random.string(40, from: QAAlphabet.base62)
                + "." + random.string(43, from: QAAlphabet.base64url)
        default: "Authorization: Bearer " + random.string(40, from: QAAlphabet.base62)
        }
    }

    static let wrappers: [(String) -> String] = [
        { $0 },
        { "export TOKEN=\($0)" },
        { "curl -H \"X-Key: \($0)\" https://api.example.com/v1/items" },
        { "The key is \($0), keep it safe.\nSecond line of the note." },
        { "{\n  \"credentials\": \"\($0)\"\n}" },
        { "  \($0)\n" },
    ]

    @Test("every known token shape is refused wherever it sits in the text (600 generated cases)")
    func knownTokensAnywhere() {
        var random = QARandom(seed: 1)
        var misses: [String] = []
        for index in 0..<600 {
            let token = Self.knownToken(index, &random)
            let text = Self.wrappers[(index / 12) % Self.wrappers.count](token)
            if SensitiveContentDetector.reason(for: text) == nil { misses.append("shape \(index % 12)") }
        }
        #expect(misses.isEmpty, "missed: \(Set(misses).sorted())")
    }

    @Test("a private key is refused wherever its block sits, including after a certificate")
    func privateKeyAfterCertificate() {
        let certificate = "-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n"
        for label in ["PRIVATE KEY", "RSA PRIVATE KEY", "EC PRIVATE KEY", "OPENSSH PRIVATE KEY", "ENCRYPTED PRIVATE KEY", "PGP PRIVATE KEY BLOCK"] {
            let key = "-----BEGIN \(label)-----\nMIIEvQIBADANBg\n-----END \(label)-----\n"
            #expect(SensitiveContentDetector.reason(for: key) == .privateKey)
            #expect(SensitiveContentDetector.reason(for: "notes first\n" + key) == .privateKey)
            // The usual shape of a combined .pem file: chain first, key last.
            #expect(SensitiveContentDetector.reason(for: certificate + key) == .privateKey, "\(label) after a certificate")
            #expect(SensitiveContentDetector.reason(for: certificate + certificate + key) == .privateKey)
        }
        #expect(SensitiveContentDetector.reason(for: certificate) == nil)
        #expect(SensitiveContentDetector.reason(for: "-----BEGIN PUBLIC KEY-----\nMIIB\n-----END PUBLIC KEY-----") == nil)
    }

    @Test("generated card numbers with a valid checksum are refused, with spaces, dashes or neither")
    func cardNumbers() {
        var random = QARandom(seed: 2)
        for index in 0..<300 {
            let length = [13, 15, 16, 19][index % 4]
            var digits = [[4], [5], [3], [6], [2]][index % 5]
            while digits.count < length - 1 { digits.append(Int(random.next() % 10)) }
            // Luhn check digit.
            var sum = 0
            for (offset, digit) in digits.reversed().enumerated() {
                if offset % 2 == 0 {
                    let doubled = digit * 2
                    sum += doubled > 9 ? doubled - 9 : doubled
                } else {
                    sum += digit
                }
            }
            digits.append((10 - sum % 10) % 10)
            guard Set(digits).count > 1 else { continue }
            let plain = digits.map(String.init).joined()
            let separator = ["", " ", "-"][index % 3]
            var grouped = ""
            for (offset, character) in plain.enumerated() {
                if offset > 0, offset % 4 == 0 { grouped += separator }
                grouped.append(character)
            }
            #expect(SensitiveContentDetector.reason(for: grouped) == .cardNumber, "\(grouped.count) characters, case \(index)")
            // One digit off: the checksum fails, it is an ordinary number.
            let wrong = plain.dropLast() + String((digits[digits.count - 1] + 1) % 10)
            #expect(SensitiveContentDetector.reason(for: String(wrong)) != .cardNumber)
        }
    }

    @Test("URLs that carry a password are refused, whatever the scheme (generated)")
    func urlCredentials() {
        var random = QARandom(seed: 3)
        for scheme in ["https", "http", "postgres", "postgresql", "mysql", "mongodb+srv", "redis", "amqp", "ftp", "smtp"] {
            for _ in 0..<20 {
                let user = random.string(6, from: QAAlphabet.lower)
                let password = random.string(12, from: QAAlphabet.base62 + "!$%^&*")
                let url = "\(scheme)://\(user):\(password)@db.example.com:5432/app"
                #expect(SensitiveContentDetector.reason(for: url) == .urlCredentials, "\(scheme)")
                #expect(SensitiveContentDetector.reason(for: "DATABASE_URL=\(url)\nPORT=8080") == .urlCredentials)
            }
        }
        // No password: not a secret.
        #expect(SensitiveContentDetector.reason(for: "ssh://git@github.com/owner/repo.git") == nil)
        #expect(SensitiveContentDetector.reason(for: "https://example.com:8443/path?x=1") == nil)
        #expect(SensitiveContentDetector.reason(for: "mailto:someone@example.com") == nil)
    }

    @Test("ordinary copies are never taken for secrets (generated prose, code, paths, identifiers)")
    func noFalseAlarmOnOrdinaryText() {
        var random = QARandom(seed: 4)
        let words = ["the", "quick", "brown", "fox", "meeting", "at", "10:30", "tomorrow", "invoice", "#4521",
                     "total", "1,250.00", "EUR", "réunion", "à", "Paris", "see", "https://example.com/docs", "→", "ok"]
        var alarms: [String] = []
        for index in 0..<2_000 {
            let count = 1 + Int(random.next() % 30)
            let text = (0..<count).map { _ in words[Int(random.next() % UInt64(words.count))] }.joined(separator: " ")
            if SensitiveContentDetector.reason(for: text) != nil { alarms.append("prose \(index)") }
        }
        let ordinary = [
            "d41d8cd98f00b204e9800998ecf8427e",
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
            "550E8400-E29B-41D4-A716-446655440000",
            "/Users/someone/Library/Application Support/MONO/Clipboard/clipboard.sqlite",
            "func getUserById2AndUpdateProfileSettingsV3Now() async throws -> User",
            "com.apple.developer.associated-domains",
            "1234 5678 9012 3456",
            "0033 1 42 86 82 00",
            "git commit -m \"Fix the task-runner and the risk-engine\"",
            "SELECT id, name FROM users WHERE created_at > '2026-01-01' ORDER BY id DESC LIMIT 50",
        ]
        for text in ordinary where SensitiveContentDetector.reason(for: text) != nil { alarms.append(text) }
        #expect(alarms.isEmpty, "false alarms: \(alarms.prefix(5))")
    }

    @Test("what the heuristics are known to miss stays written down (documented limits, not regressions)")
    func documentedFalseNegatives() {
        // Each of these is a secret a person would recognise. None matches a
        // rule today. If a rule starts catching one, move it to the tests above.
        let missed = [
            // Passwords: no shape to recognise.
            "hunter2",
            "password: Tr0ub4dor&3",
            "xK9#mP2$vL8@nQ5&wR7!",
            // A private key written in hexadecimal is, to the eye and to any
            // rule, a SHA-256 digest; with "0x" in front, a transaction hash.
            "4f3c2a1b0e9d8c7b6a5f4e3d2c1b0a9f8e7d6c5b4a3f2e1d0c9b8a7f6e5d4c3b",
            "0x4f3c2a1b0e9d8c7b6a5f4e3d2c1b0a9f8e7d6c5b4a3f2e1d0c9b8a7f6e5d4c3b",
            // An AWS secret access key without its name next to it.
            "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
            // Query parameters with ordinary names: "token" and "key" are in
            // every share link, so they are not rules.
            "https://app.example.com/invite?token=9f8e7d6c5b4a39281706f5e4d3c2b1a0",
            "https://maps.example.com/embed?key=AbCdEf0123456789AbCdEf0123456789",
            // A bank account number is not a credential, and copying one to
            // pay someone is the reason to copy it: not filtered, by decision.
            "FR76 3000 6000 0112 3456 7890 189",
            "123-45-6789",
            // "Bearer" followed by something without a digit, or too short.
            "Bearer abcdefghijklmnopqrstuvwxyzabcdef",
            "Bearer a1b2c3d4e5f6",
            // A card number run together with another number.
            "2024 4111 1111 1111 1111",
            // One-time codes are not this filter's business (see OneTimeCodeQATests).
            "482913",
        ]
        for text in missed {
            #expect(SensitiveContentDetector.reason(for: text) == nil, "now detected: move this case")
        }
    }

    @Test("what the heuristics wrongly refuse stays written down (the cost of a false alarm is a silent drop)")
    func documentedFalsePositives() {
        // Ordinary copies that are dropped without a trace in the history.
        let refused: [(String, SensitiveContentReason)] = [
            // Four years in a row whose digits happen to pass the card
            // checksum (one such list in ten does), alone or in a sentence.
            ("2023 2024 2025 2026", .cardNumber),
            ("Budgets 2023 2024 2025 2026 attached", .cardNumber),
            // A link someone meant to keep, whose query carries what the
            // rule takes for a credential (and which is one, for whoever has it).
            ("https://files.example.com/share?access_token=3f9a8b7c6d5e4f3a2b1c0d9e", .knownToken),
            // Documentation that shows a realistic-looking example.
            ("curl -H \"Authorization: Bearer 0123456789abcdef0123456789abcdef\" https://api.example.com", .knownToken),
            // A random identifier that is not a secret (a session id in a log line copied alone).
            ("q7Zr2Lk9XvB4nM1pTa8WcY5uHd3JfG6s", .highEntropyToken),
        ]
        for (text, reason) in refused {
            #expect(SensitiveContentDetector.reason(for: text) == reason, "\(text)")
        }
    }

    @Test("two false alarms of iteration 02 are gone: a Google Drive identifier alone, a CSS name starting with sk-")
    func formerFalsePositives() {
        let ordinary = [
            "1BxiMVs0XRA5nFMdKvBdBZjgmUUqptlbs74OgvE2upms", // 44 characters
            "1aBcD3fGh1JkLmN0pQrStUvWxYz_-2468", // 33 characters
            ".card { animation: var(--sk-skeleton-loading-pulse-animation); }",
            "--sk-button-primary-background-color-hover",
            "class=\"sk-fading-circle-container-large-centered\"",
            "the scikit sk-learn-compatible-estimator-interface",
        ]
        for text in ordinary {
            #expect(SensitiveContentDetector.reason(for: text) == nil, "\(text)")
        }
        // The price, written down: a random secret of exactly 33 or 44
        // characters that begins with "1" passes as a Drive identifier.
        var random = QARandom(seed: 12)
        let disguised = "1" + random.string(43, from: QAAlphabet.base62)
        #expect(SensitiveContentDetector.reason(for: disguised) == nil)
        // One character more or less, or another first character: still refused.
        #expect(SensitiveContentDetector.reason(for: "2" + disguised.dropFirst()) == .highEntropyToken)
        #expect(SensitiveContentDetector.reason(for: disguised + "x") == .highEntropyToken)
        // A real key still is one: digits in it, nothing in front.
        #expect(SensitiveContentDetector.reason(for: "sk-" + random.string(48, from: QAAlphabet.base62)) == .knownToken)
        #expect(SensitiveContentDetector.reason(for: "OPENAI_API_KEY=sk-proj-a1B2c3D4e5F6g7H8i9J0k1L2") == .knownToken)
    }

    // MARK: Detectors added in iteration 03

    @Test("gaps of iteration 02 now covered: each shape is refused wherever it sits", arguments: [
        "aws_secret_access_key = wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
        "AWS_SECRET_ACCESS_KEY=wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
        "export AWS_SECRET_ACCESS_KEY=\"wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY\"",
        "\"SecretAccessKey\": \"wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY\",",
        "https://hooks.slack.com/services/T00000000/B00000000/XXXXXXXXXXXXXXXXXXXXXXXX",
        "post to https://hooks.slack.com/services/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 when done",
        "Bearer abcdefghijklmnopqrstuvwxyz0123456789",
        "curl -H \"X-Auth: bearer 9f8e7d6c5b4a39281706f5e4d3c2b1a0\" https://api.example.com",
        "https://api.example.com/v1/data?api_key=0123456789abcdef0123456789abcdef",
        "https://api.example.com/v1/data?page=2&access_token=ya29a0AfH6SMBx7c2e1d0c9b8a7f6e5d4c3b&x=1",
        "GET /export?client_secret=9f8e7d6c5b4a39281706&format=csv",
        "https://intranet.example.com/login?user=jean&password=Tr0ub4dor3",
        "ftp://example.com/get?file=a.zip&pwd=s3cretPass9",
    ])
    func newTokenShapes(text: String) {
        #expect(SensitiveContentDetector.reason(for: text) == .knownToken)
    }

    @Test("what looks like those shapes and is not a secret is kept", arguments: [
        "aws_secret_access_key = <your secret key>",
        "aws_secret_access_key = wJalrXUtnFEMI", // too short for a key
        "Set AWS_SECRET_ACCESS_KEY in your environment before running the script.",
        "https://hooks.slack.com/services/",
        "See https://api.slack.com/messaging/webhooks for incoming webhooks",
        "Authorization: Bearer <token>",
        "Bearer YOUR_ACCESS_TOKEN_GOES_HERE_PLEASE",
        "the bearer of this letter is entitled to one coffee",
        "Bearer token authentication is described in RFC 6750",
        "https://api.example.com/v1/data?api_key=YOUR_API_KEY_GOES_HERE",
        "https://api.example.com/v1/data?api_key=${API_KEY_FROM_ENVIRONMENT}",
        "https://example.com/search?q=password&page=2",
        "https://example.com/reset?password=",
        "https://example.com/a?password=changeme", // no digit: a placeholder as far as the rule can tell
        "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42s",
        "https://docs.google.com/document/d/1BxiMVs0XRA5nFMdKvBdBZjgmUUqptlbs74OgvE2upms/edit?usp=sharing",
    ])
    func newTokenShapesNegatives(text: String) {
        #expect(SensitiveContentDetector.reason(for: text) == nil)
    }

    @Test("generated secrets of the new shapes are refused in every wrapper (400 cases)")
    func newTokenShapesGenerated() {
        var random = QARandom(seed: 21)
        var misses: [String] = []
        for index in 0..<400 {
            let secret: String
            switch index % 4 {
            case 0: secret = "aws_secret_access_key=" + random.string(40, from: QAAlphabet.base62 + "/+")
            case 1:
                secret = "https://hooks.slack.com/services/T" + random.string(8, from: QAAlphabet.upperDigits)
                    + "/B" + random.string(8, from: QAAlphabet.upperDigits) + "/" + random.string(24, from: QAAlphabet.base62)
            case 2: secret = "Bearer " + random.string(39, from: QAAlphabet.base62) + "7"
            default: secret = "https://api.example.com/v2/items?api_key=" + random.string(31, from: QAAlphabet.base62) + "7"
            }
            let text = Self.wrappers[(index / 4) % Self.wrappers.count](secret)
            if SensitiveContentDetector.reason(for: text) == nil { misses.append("shape \(index % 4), wrapper \((index / 4) % Self.wrappers.count)") }
        }
        #expect(misses.isEmpty, "missed: \(Set(misses).sorted())")
    }

    @Test("a card number in a sentence: generated numbers are refused; one digit off, they are not")
    func cardNumbersInText() {
        var random = QARandom(seed: 22)
        for index in 0..<200 {
            let length = [13, 15, 16, 19][index % 4]
            var digits = [[4], [5], [3], [6], [2]][index % 5]
            while digits.count < length - 1 { digits.append(Int(random.next() % 10)) }
            var sum = 0
            for (offset, digit) in digits.reversed().enumerated() {
                if offset % 2 == 0 {
                    let doubled = digit * 2
                    sum += doubled > 9 ? doubled - 9 : doubled
                } else {
                    sum += digit
                }
            }
            digits.append((10 - sum % 10) % 10)
            guard Set(digits).count > 1 else { continue }
            let plain = digits.map(String.init).joined()
            let separator = ["", " ", "-"][index % 3]
            var grouped = ""
            for (offset, character) in plain.enumerated() {
                if offset > 0, offset % 4 == 0 { grouped += separator }
                grouped.append(character)
            }
            let sentence = ["Pay with \(grouped) please.", "carte: \(grouped)\nexp 12/29", "(\(grouped))"][index % 3]
            #expect(SensitiveContentDetector.reason(for: sentence) == .cardNumber, "case \(index): \(grouped.count) characters")
            let wrong = plain.dropLast() + String((digits[digits.count - 1] + 1) % 10)
            #expect(SensitiveContentDetector.reason(for: "Pay with \(wrong) please.") == nil, "case \(index)")
        }
    }

    @Test("ordinary numbers in ordinary sentences are not card numbers (2 000 generated)")
    func ordinaryNumbersInText() {
        var random = QARandom(seed: 23)
        var alarms = 0
        var eligible = 0
        for _ in 0..<2_000 {
            // Phone numbers, order numbers, amounts, dates, identifiers.
            let pieces = [
                "+33 6 " + (0..<4).map { _ in random.string(2, from: QAAlphabet.digits) }.joined(separator: " "),
                "order " + random.string(10, from: QAAlphabet.digits),
                "\(1 + random.next() % 9) \(random.string(3, from: QAAlphabet.digits)),\(random.string(2, from: QAAlphabet.digits)) EUR",
                "2026-12-\(10 + random.next() % 18) 18:30:00",
                "SIRET " + random.string(14, from: "123456789"),
                "ref-" + random.string(16, from: QAAlphabet.digits),
                "tracking 1Z" + random.string(16, from: QAAlphabet.digits),
            ]
            let text = pieces[Int(random.next() % UInt64(pieces.count))] + " and " + pieces[Int(random.next() % UInt64(pieces.count))]
            if SensitiveContentDetector.reason(for: text) == .cardNumber { alarms += 1 }
            if text.contains("SIRET") || text.contains("ref-") { eligible += 1 }
        }
        // Only a number of 13 to 19 digits standing alone can be taken for a
        // card (here the SIRET and the "ref-" number; the others are too
        // short, attached to a letter, or broken up), and then only when it
        // starts with 2 to 6 and passes the checksum: about one in eighteen.
        // Bounded at twice that, as a share of the texts that hold one.
        #expect(alarms > 0, "the generator no longer produces a number the rule could mistake")
        #expect(Double(alarms) <= Double(eligible) * 0.12, "\(alarms) alarms for \(eligible) texts with a long number")
    }

    /// Processor time spent by this thread in `body`. Wall-clock time would
    /// measure the other builds running on the machine as much as the code.
    nonisolated static func processorTime(_ body: () -> Void) -> Duration {
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        body()
        return .nanoseconds(Int64(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start))
    }

    @Test("looking for secrets in a text at the size limit takes linear time, whatever it is made of")
    nonisolated func detectorIsLinear() {
        // 512 KB of dotted words: no space, so one "token" for every rule.
        let unit = "ab.cd-ef+"
        func cost(_ bytes: Int) -> Duration {
            let text = String(repeating: unit, count: bytes / unit.utf8.count)
            return Self.processorTime { _ = SensitiveContentDetector.reason(for: text) }
        }
        _ = cost(4 * 1024)
        let small = cost(16 * 1024)
        let large = cost(64 * 1024)
        // Four times the input. Quadratic work would cost sixteen times more.
        #expect(large < small * 10 + .milliseconds(20), "16 KB: \(small), 64 KB: \(large)")
        let full = cost(512 * 1024)
        #expect(full < .seconds(2), "512 KB took \(full)")
    }

    /// Inputs built against each rule: the longest possible near-match,
    /// repeated, so that a rule that retries from every position would show.
    nonisolated static let hostileUnits: [(name: String, unit: String)] = [
        ("dotted words", "ab.cd-ef+"),
        ("scheme characters", "a+b.c-d"),
        ("almost a URL with a password", "x://u:p"),
        ("colon slash slash", "://"),
        ("almost Bearer", "Bearer Bearer \t"),
        ("Bearer and a token without a digit", "Bearer abcdefghijklmnopqrstuvwx "),
        ("bearer run", "bearerbearer"),
        ("almost sk-", "sk-sk-sk-ab_"),
        ("sk- and a long name without a digit", "sk-abcdefghijklmnopqrstuvwxyz-"),
        ("almost a query key", "?api_key=&api_key=short&"),
        ("a query key and a value without a digit", "?api_key=abcdefghijklmnopqrstuvwxyz"),
        ("password parameters", "&password=abc&pwd=&passwd=x"),
        ("almost an AWS secret", "aws_secret_access_key = \t  '"),
        ("AWS name with a short value", "secret_access_key=wJalrXUtnFEMI/K7MDENG/bPx "),
        ("almost a Slack webhook", "https://hooks.slack.com/services/T0/"),
        ("almost a JWT", "eyJhbGciOi.eyJ.eyJzdWIi."),
        ("authorization headers", "authorization:   bearer   "),
        ("digits and single separators", "4 2-4 2 "),
        ("groups of four digits", "4242 "),
        ("one endless number", "4242424242424242"),
        ("digits and letters", "4242a4242 4242_"),
        ("PEM openings", "-----BEGIN -----BEGIN "),
        ("base64 run", "Ab1+Cd2/Ef3="),
        ("spaces", "    "),
        ("line breaks", "\n\r\n"),
        ("NUL characters", "\u{0}a"),
        ("non-ASCII", "é日👍"),
    ]

    // Long pure computation: off the main actor, where it would hold every other
    // test of the module, and one case at a time, so it takes a single thread.
    @Test("every rule is linear on input built against it: 512 KB in bounded time, four times the size in about four times the time",
          .serialized, arguments: hostileUnits.map(\.name))
    nonisolated func everyPatternIsLinear(name: String) throws {
        let unit = try #require(Self.hostileUnits.first { $0.name == name }?.unit)
        func text(_ bytes: Int) -> String { String(repeating: unit, count: max(1, bytes / unit.utf8.count)) }
        func cost(_ bytes: Int) -> Duration {
            let input = text(bytes)
            return Self.processorTime { _ = SensitiveContentDetector.reason(for: input) }
        }
        _ = cost(4 * 1024)
        let small = min(cost(32 * 1024), cost(32 * 1024))
        let large = min(cost(128 * 1024), cost(128 * 1024))
        // Four times the input: linear work costs four times more, quadratic sixteen.
        #expect(large < small * 10 + .milliseconds(30), "\(name): 32 KB \(small), 128 KB \(large)")
        // The largest text Clipboard accepts by default, then the largest
        // the setting allows (2 MB). Processor time, debug build.
        let full = cost(512 * 1024)
        #expect(full < .seconds(2), "\(name): 512 KB took \(full)")
        let largest = cost(2 * 1024 * 1024)
        #expect(largest < .seconds(8), "\(name): 2 MB took \(largest)")
        #expect(largest < full * 10 + .milliseconds(100), "\(name): 512 KB \(full), 2 MB \(largest)")
        // The one-time code rule looks at the same text.
        let whole = text(2 * 1024 * 1024)
        let codes = Self.processorTime { _ = OneTimeCodeDetector.match(whole) }
        #expect(codes < .seconds(1), "\(name): one-time code rule took \(codes)")
    }

    // MARK: Nothing leaves the module

    @Test("no event, activity or summary carries a copied text (200 generated copies of every kind)")
    func nothingLeavesTheModule() async throws {
        let harness = ClipboardHarness()
        try await harness.start()
        var random = QARandom(seed: 5)
        var markers: [String] = []
        var submitted: [ActivityRequest] = []
        let observation = observeContinuously({ [activities = harness.activities] in _ = activities.current }, onChange: {})
        defer { observation.cancel() }

        for index in 0..<200 {
            let marker = "QAMARK" + random.string(10, from: QAAlphabet.lower)
            markers.append(marker)
            switch index % 4 {
            case 0: harness.pasteboard.copy("note \(marker) end")
            case 1: harness.pasteboard.copy("https://\(marker).example.com/path")
            case 2: harness.pasteboard.put([PasteboardTypeName.fileURL: Data()], files: [URL(fileURLWithPath: "/tmp/\(marker).txt")])
            default: harness.pasteboard.copy("#A1B2C3")
            }
            await harness.tick()
            if let current = harness.activities.current { submitted.append(current) }
            submitted += harness.activities.pending
        }

        #expect(harness.captureEvents.count >= 150)
        let published = harness.captureEvents.map { String(describing: $0) }
            + harness.colorEvents.map { String(describing: $0) }
            + submitted.map { String(describing: $0) }
            + [String(describing: harness.handle.latest)]
            + harness.actions.actions.map { String(describing: $0) }
        for marker in markers {
            #expect(!published.contains { $0.contains(marker) }, "content left the module")
        }
        // The Island summary has no text unless the user asked for it.
        #expect(harness.handle.latest != nil)
        #expect(harness.handle.latest?.preview == nil)
        for request in submitted {
            #expect(request.title == "Copied")
            #expect(request.value == nil)
            #expect(!request.isTitleVerbatim)
        }
        await harness.stop()
    }

    @Test("skipped content is published nowhere and written nowhere (generated secrets and marked copies)")
    func skippedContentLeavesNoTrace() async throws {
        let harness = ClipboardHarness()
        try await harness.start()
        var random = QARandom(seed: 6)
        var secrets: [String] = []
        for index in 0..<120 {
            let body = "QASECRET" + random.string(24, from: QAAlphabet.base62)
            secrets.append(body)
            switch index % 6 {
            case 0: harness.pasteboard.copy(body, markers: [PasteboardTypeName.concealed])
            case 1: harness.pasteboard.copy(body, markers: [PasteboardTypeName.transient])
            case 2: harness.pasteboard.copy(body, markers: [PasteboardTypeName.autoGenerated])
            case 3: harness.pasteboard.copy(body, markers: [PasteboardTypeName.legacyConcealed[index % 4]])
            case 4: harness.pasteboard.copy("ghp_" + body + random.string(12, from: QAAlphabet.base62))
            default: harness.pasteboard.copy("postgres://admin:\(body)@db.internal/prod")
            }
            await harness.tick()
        }
        #expect(harness.captureEvents.isEmpty)
        #expect(harness.activities.current == nil)
        #expect(harness.handle.itemCount == 0)
        #expect(harness.handle.recent.isEmpty)
        #expect(await harness.items().isEmpty)
        await harness.stop()
        for secret in secrets {
            #expect(!harness.directory.containsBytes(secret), "a skipped secret reached the disk")
        }
    }

    // MARK: Markers on every path

    @Test("a concealed copy is refused on the first read after start, after a pause and after wake")
    func markersOnEveryPath() async throws {
        let harness = ClipboardHarness()
        try await harness.start()

        // First read after start.
        await harness.userCopies("QA-first-secret", markers: [PasteboardTypeName.concealed])
        #expect(await harness.items().isEmpty)

        // First read after a pause ends.
        harness.handle.setPaused(true)
        harness.handle.setPaused(false)
        await harness.userCopies("QA-after-pause", markers: [PasteboardTypeName.concealed])
        #expect(await harness.items().isEmpty)

        // First read after wake: the count from before sleep is kept, so the
        // copy made while asleep is examined, and its marker is honoured.
        await harness.module?.suspend()
        harness.pasteboard.copy("QA-during-sleep", markers: [PasteboardTypeName.transient])
        await harness.module?.resume()
        await harness.tick()
        #expect(await harness.items().isEmpty)

        // An excluded application is refused on the same three paths.
        harness.frontmost = ClipboardSourceApp(bundleID: "com.1password.1password", name: "1Password")
        await harness.userCopies("QA-excluded")
        await harness.module?.suspend()
        harness.pasteboard.copy("QA-excluded-asleep")
        await harness.module?.resume()
        await harness.tick()
        #expect(await harness.items().isEmpty)
        #expect(harness.captureEvents.isEmpty)
        await harness.stop()
    }

    @Test("what was copied while capture was paused or the module was off is never picked up later")
    func nothingFromBeforeCaptureStarted() async throws {
        let harness = ClipboardHarness()
        harness.pasteboard.copy("QA-before-start")
        try await harness.start()
        await harness.tick()
        #expect(await harness.items().isEmpty)

        harness.handle.setPaused(true)
        harness.pasteboard.copy("QA-during-pause")
        await harness.tick()
        harness.handle.setPaused(false)
        await harness.tick()
        #expect(await harness.items().isEmpty)

        // Paused, then asleep, then awake, then resumed: still nothing.
        harness.handle.setPaused(true)
        await harness.module?.suspend()
        harness.pasteboard.copy("QA-paused-and-asleep")
        await harness.module?.resume()
        await harness.tick()
        harness.handle.setPaused(false)
        await harness.tick()
        #expect(await harness.items().isEmpty)

        // Off and on again.
        await harness.stop()
        harness.pasteboard.copy("QA-while-off")
        try await harness.start()
        await harness.tick()
        #expect(await harness.items().isEmpty)
        await harness.stop()
        #expect(!harness.directory.containsBytes("QA-"))
    }

    @Test("a pasteboard replaced by a concealed copy while it is being read is not recorded")
    func pasteboardChangesWhileBeingRead() async throws {
        let directory = TemporaryDirectory()
        let preferences = InMemoryPreferences()
        let settings = ClipboardSettings(store: preferences)
        let handle = ClipboardHandle(storageDirectory: directory.url.appendingPathComponent("Clipboard"), settings: settings)
        let pasteboard = RacingPasteboard(first: "an ordinary note", thenConcealed: "QA-raced-password")
        let scheduler = ManualScheduler()
        let module = ClipboardModule(settings: settings, handle: handle) {
            ClipboardEnvironment(
                pasteboard: pasteboard, scheduler: scheduler,
                frontmostApp: { nil }, secondsSinceUserInput: { 0 },
                makePanel: { FakePanel(model: $0) }, confirmClear: { false }
            )
        }
        let scope = ModuleScope()
        try await module.start(context: ModuleContext(
            moduleID: .clipboard, preferences: preferences, permissions: FakePermissions(),
            shortcuts: FakeShortcuts(), events: ModuleEventBus(), activities: ActivityArbiter(),
            actions: ModuleActionRegistry(), scope: scope
        ))
        pasteboard.changeCount += 1 // the ordinary copy
        scheduler.tick()
        await module.service?.drain()
        let items = await module.service?.page(ClipboardQuery(), after: nil, limit: 10) ?? []
        #expect(items.isEmpty, "the concealed text was stored under the earlier copy's type names")
        // The monitor must not see the same change again and store it then.
        scheduler.tick()
        await module.service?.drain()
        #expect(await module.service?.page(ClipboardQuery(), after: nil, limit: 10).isEmpty == true)
        await module.stop()
        scope.cancelAll()
        #expect(!directory.containsBytes("QA-raced-password"))
    }

    // MARK: Clearing

    @Test("clear leaves nothing: rows, index, log, images, thumbnails, summaries and the panel's caches")
    func clearIsComplete() async throws {
        let harness = ClipboardHarness()
        try await harness.start()
        harness.settings.showsPreviewOnIsland = true
        for index in 0..<30 { await harness.userCopies("QACLEAR text number \(index) zyxwvut") }
        harness.pasteboard.put([PasteboardTypeName.png: TestImage.data(seed: 9)])
        await harness.tick()
        harness.pasteboard.put([PasteboardTypeName.fileURL: Data()], files: [URL(fileURLWithPath: "/tmp/QACLEAR-file.pdf")])
        await harness.tick()
        let favourite = try #require(await harness.items().last)
        await harness.handle.setFavourite(favourite, true)

        harness.handle.showPanel()
        let model = try #require(harness.panels.first?.model)
        await model.waitForLoad()
        let image = try #require(await harness.items(ClipboardQuery(kinds: [.image])).first)
        #expect(await model.thumbnails.thumbnail(for: image) != nil)
        #expect(model.thumbnails.cached(image.id) != nil)
        #expect(harness.directory.containsBytes("QACLEAR"))
        #expect(!harness.directory.fileNames(in: "Clipboard/blobs").isEmpty)

        await harness.handle.clear()
        await harness.drain()
        await model.waitForLoad()

        #expect(harness.handle.itemCount == 0)
        #expect(harness.handle.recent.isEmpty)
        #expect(harness.handle.latest == nil)
        #expect(model.items.isEmpty)
        #expect(model.thumbnails.cached(image.id) == nil, "a deleted image is still in the panel's memory cache")
        #expect(await harness.items().isEmpty)
        #expect(await harness.items(ClipboardQuery(text: "QACLEAR")).isEmpty)
        #expect(harness.directory.fileNames(in: "Clipboard/blobs").isEmpty)
        for needle in ["QACLEAR", "qaclear", "zyxwvut", "QACLEAR-file"] {
            #expect(!harness.directory.containsBytes(needle), "\(needle) is still on disk")
        }
        await harness.stop()
        #expect(!harness.directory.containsBytes("QACLEAR"))
    }

    @Test("clearing with the module off removes the files and resets the summaries")
    func clearWhileOff() async throws {
        let harness = ClipboardHarness()
        try await harness.start()
        await harness.userCopies("QAOFF remembered text")
        await harness.stop()
        #expect(harness.directory.containsBytes("QAOFF"))
        await harness.handle.clear()
        #expect(!harness.directory.containsBytes("QAOFF"))
        #expect(!FileManager.default.fileExists(atPath: harness.storageURL.path))
        #expect(harness.handle.itemCount == 0)
        #expect(harness.handle.recent.isEmpty)
    }

    // An alert asks the system's icon service for its picture and waits for the
    // answer. GitHub's macOS 26 Intel machines never give one: the main thread
    // stays there and every other test with it. The workflow says so by name.
    @Test("the confirmation before erasing does not make 'erase' the answer to the Return key",
          .disabled(if: ProcessInfo.processInfo.environment["MONO_TEST_NO_ICON_SERVICE"] == "1",
                    "the icon service of this machine does not answer"))
    func clearConfirmationDefaultsToCancel() throws {
        // `mono://action/clipboard.clear` can be opened by any web page while
        // the user is typing: Return must not confirm the erasure.
        let alert = ClipboardClearConfirmation.makeAlert()
        let buttons = alert.buttons
        #expect(buttons.count == 2)
        let confirming = try #require(buttons.first { $0.tag == ClipboardClearConfirmation.confirmResponse.rawValue })
        let cancelling = try #require(buttons.first { $0.tag != ClipboardClearConfirmation.confirmResponse.rawValue })
        #expect(confirming.keyEquivalent != "\r")
        // AppKit gives a first button titled "Cancel" the Escape key; no
        // button then answers to Return.
        #expect(["\r", "\u{1b}"].contains(cancelling.keyEquivalent))
        #expect(alert.buttons.first === cancelling)
        #expect(confirming.hasDestructiveAction)
    }

    // MARK: At rest

    nonisolated static func regularFiles(under root: URL) -> [URL] {
        let all = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])?.allObjects as? [URL] ?? []
        return all.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }

    @Test("the folder is 0700 and every file in it 0600, after captures, images, close and reopen")
    func permissionsAtRest() async throws {
        let harness = ClipboardHarness()
        try await harness.start()
        await harness.userCopies("QA permissions")
        harness.pasteboard.put([PasteboardTypeName.png: TestImage.data(seed: 3)])
        await harness.tick()
        await harness.stop()
        try await harness.start()
        await harness.userCopies("QA permissions again")

        func mode(_ url: URL) throws -> Int {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            return (attributes[.posixPermissions] as? NSNumber)?.intValue ?? -1
        }
        let root = harness.storageURL
        #expect(try mode(root) == 0o700)
        #expect(try mode(root.appendingPathComponent("blobs")) == 0o700)
        var checked = 0
        for file in Self.regularFiles(under: root) {
            #expect(try mode(file) == 0o600, "\(file.lastPathComponent)")
            checked += 1
        }
        #expect(checked >= 3) // database, image, thumbnail
        #expect(try root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        await harness.stop()
    }
}

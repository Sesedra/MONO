// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Testing
@testable import MonoClipboard

@Suite("Colour detection")
struct ColorParserTests {
    @Test("recognised forms give upper-case hex", arguments: [
        ("#ff8800", "#FF8800"),
        ("  #FF8800\n", "#FF8800"),
        ("#0af", "#00AAFF"),
        ("#333", "#333333"),
        ("#0af8", "#00AAFF88"),
        ("#11223344", "#11223344"),
        ("#112233ff", "#112233"),
        ("rgb(255, 136, 0)", "#FF8800"),
        ("rgb(255 136 0)", "#FF8800"),
        ("RGB(100%, 0%, 0%)", "#FF0000"),
        ("rgba(0, 0, 0, 0.5)", "#00000080"),
        ("rgb(0 0 0 / 50%)", "#00000080"),
        ("rgba(10, 20, 30, 1)", "#0A141E"),
        ("hsl(0, 100%, 50%)", "#FF0000"),
        ("hsl(120deg 100% 25%)", "#008000"),
        ("hsla(240, 100%, 50%, 0.25)", "#0000FF40"),
        ("hsl(360, 0%, 100%)", "#FFFFFF"),
    ])
    func positives(input: String, expected: String) {
        #expect(ClipboardColorParser.hex(from: input) == expected)
    }

    @Test("look-alikes are not colours", arguments: [
        "#123", // an issue number
        "#1234",
        "#12345",
        "#gggggg",
        "ff8800", // no leading #: could be anything
        "#ff8800 is orange",
        "rgb(256, 0, 0)",
        "rgb(1, 2)",
        "rgb(a, b, c)",
        "hsl(10, 20, 30)", // saturation and lightness need %
        "hsl(400, 10%, 10%)",
        "rgbx(1,2,3)",
        "the colour rgb(1,2,3)",
        "",
        "#",
    ])
    func negatives(input: String) {
        #expect(ClipboardColorParser.hex(from: input) == nil)
    }
}

@Suite("Link detection")
struct LinkDetectorTests {
    @Test("a text that is one URL is a link", arguments: [
        ("https://example.com/path?q=1", "example.com"),
        ("  http://localhost:8080/ \n", "localhost"),
        ("www.example.com/page", "www.example.com"),
        ("mailto:someone@example.com", "someone@example.com"),
        ("obsidian://open?vault=notes", "open"),
        ("ftp://files.example.org/a.zip", "files.example.org"),
    ])
    func positives(input: String, host: String) {
        #expect(ClipboardLinkDetector.host(of: input) == host)
    }

    @Test("ordinary text is not a link", arguments: [
        "see https://example.com for details",
        "example.com",
        "https://",
        "www.x",
        "mailto:nobody",
        "a: b",
        "key://",
        "",
    ])
    func negatives(input: String) {
        #expect(ClipboardLinkDetector.host(of: input) == nil)
    }
}

@Suite("Sensitive content heuristics")
struct SensitiveContentTests {
    // Synthetic values in the published shapes. None is a real credential.
    @Test("private key blocks", arguments: [
        "-----BEGIN RSA PRIVATE KEY-----\nMIIEow\n-----END RSA PRIVATE KEY-----",
        "-----BEGIN OPENSSH PRIVATE KEY-----\nb3Blbn\n-----END OPENSSH PRIVATE KEY-----",
        "notes\n-----BEGIN PRIVATE KEY-----\nabc",
        "-----BEGIN PGP PRIVATE KEY BLOCK-----\n\nxcA",
    ])
    func privateKeys(text: String) {
        #expect(SensitiveContentDetector.reason(for: text) == .privateKey)
    }

    @Test("public material is not a private key", arguments: [
        "-----BEGIN CERTIFICATE-----\nMIID\n-----END CERTIFICATE-----",
        "-----BEGIN PUBLIC KEY-----\nMIIB\n-----END PUBLIC KEY-----",
        "how to generate a private key with openssl",
    ])
    func notPrivateKeys(text: String) {
        #expect(SensitiveContentDetector.reason(for: text) == nil)
    }

    @Test("card numbers that pass Luhn", arguments: [
        "4242424242424242",
        "4242 4242 4242 4242",
        "5555-5555-5555-4444",
        "378282246310005",
        " 6011111111111117 ",
    ])
    func cards(text: String) {
        #expect(SensitiveContentDetector.reason(for: text) == .cardNumber)
    }

    @Test("a card number inside a longer text (iteration 03)", arguments: [
        "card 4242424242424242",
        "My card is 4111 1111 1111 1111, expiry 12/29",
        "Carte : 5555-5555-5555-4444 (Mastercard)",
        "amex 3782 822463 10005 cvv 1234",
        "Nom: Example\nNuméro: 4242 4242 4242 4242\nExp: 01/30",
    ])
    func cardsInText(text: String) {
        #expect(SensitiveContentDetector.reason(for: text) == .cardNumber)
    }

    @Test("numbers that are not card numbers", arguments: [
        "4242424242424241", // fails Luhn
        "1234567812345670", // passes Luhn, but no card starts with 1
        "0000000000000000",
        "42424242", // too short
        "card 4242424242424241", // in a sentence, fails Luhn
        "ref 1234567812345670", // in a sentence, no card starts with 1
        "IMG_4242424242424242", // part of a name, not a number on its own
        "ref 42424 24242 424242 ok", // a valid number, not written the way cards are
        "2026-12-22 18:30:00",
        "+33 6 12 34 56 78",
    ])
    func notCards(text: String) {
        #expect(SensitiveContentDetector.reason(for: text) != .cardNumber)
        #expect(SensitiveContentDetector.reason(for: text) == nil)
    }

    static let tokenSamples: [String] = {
        var samples: [String] = [
            "AKIAIOSFODNN7EXAMPLE",
            "export AWS_ACCESS_KEY_ID=AKIAIOSFODNN7EXAMPLE",
            "xoxb-123456789012-abcdefghijkl",
            "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dBjftJeZ4CVPmB92K27uhbUJU1p1r_wW1gFWFOEjXk",
            "Authorization: Bearer abcdefghijklmnop1234",
            "curl -H 'authorization: basic dXNlcjpwYXNzd29yZDEyMw==' https://example.com",
        ]
        samples.append("ghp_" + String(repeating: "a1B2", count: 9))
        samples.append("github_pat_" + String(repeating: "A1b2_", count: 6))
        samples.append("glpat-" + String(repeating: "x9Y8", count: 5))
        samples.append("sk_live_" + String(repeating: "a1B2", count: 6))
        samples.append("sk-proj-" + String(repeating: "Zz9", count: 10))
        samples.append("sk-ant-api03-" + String(repeating: "Qq7", count: 10))
        samples.append("AIza" + String(repeating: "aB3_", count: 8) + "xyz")
        samples.append("npm_" + String(repeating: "a1B2", count: 9))
        return samples
    }()

    @Test("token shapes published by their issuers", arguments: tokenSamples)
    func tokens(text: String) {
        #expect(SensitiveContentDetector.reason(for: text) == .knownToken)
    }

    @Test("ordinary text that mentions tokens", arguments: [
        "sk-",
        "the sk-learn package",
        "ghp_short",
        "AKIA is the prefix of AWS keys",
        "Authorization: Bearer <token>",
        "eyJ is how a JWT starts",
        "xoxo-gossip",
    ])
    func notTokens(text: String) {
        #expect(SensitiveContentDetector.reason(for: text) == nil)
    }

    @Test("URLs with an embedded password", arguments: [
        "postgres://admin:hunter2@db.example.com:5432/app",
        "see https://user:secret@example.com/repo.git",
    ])
    func urlCredentials(text: String) {
        #expect(SensitiveContentDetector.reason(for: text) == .urlCredentials)
    }

    @Test("URLs without a password", arguments: [
        "https://example.com/a:b@c",
        "ssh://git@example.com/repo.git",
        "https://example.com:8443/path",
        "mailto:someone@example.com",
    ])
    func notURLCredentials(text: String) {
        #expect(SensitiveContentDetector.reason(for: text) == nil)
    }

    @Test("a long random token on its own", arguments: [
        "q7Zr2Lk9XvB4nM1pTa8WcY5uHd3JfG6s",
        "Xk29fLq0ZmB7vR4tYp1NwC8hJd5GsA3eUo6i",
        "dGhpcyBpcyBub3QgYSByZWFsIHNlY3JldCBidXQgbG9va3MgbGlrZSBvbmU9PQ==",
    ])
    func highEntropy(text: String) {
        #expect(SensitiveContentDetector.reason(for: text) == .highEntropyToken)
    }

    @Test("identifiers and prose are not random tokens", arguments: [
        "3b18e512dba79e4c8300dd08aeb37f8e728b8dad", // commit id
        "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08", // SHA-256
        "550E8400-E29B-41D4-A716-446655440000", // UUID
        "thisIsAnOrdinaryIdentifierNameForAView1", // long camelCase name
        "getUserById2AndUpdateProfileSettingsV3Now",
        "MyVeryLongDocumentTitleWithNumbers2026AndMore",
        "Rapport_Annuel_2026_Version_Finale_V2_OK",
        "Screenshot-2026-12-22-at-18-30-00-Final",
        "q7Zr2Lk9XvB4nM1pTa8W", // shorter than 32
        "q7Zr2Lk9XvB4nM1p Ta8WcY5uHd3JfG6s", // two words
        "The quick brown fox jumps over the lazy dog 42 times.",
        "aaaaaaaaaaaaaaaaAAAAAAAAAAAAAAAA1111111111111111",
        "user_profile_settings_controller_v2_final",
    ])
    func notHighEntropy(text: String) {
        #expect(SensitiveContentDetector.reason(for: text) == nil)
    }

    // Adapted in iteration 03: codes now have a rule of their own
    // (`OneTimeCodeDetector`, tested in OneTimeCodeQATests). The secret filter
    // still lets them through: switching that filter off must not change
    // what happens to a code, and the reverse.
    @Test("one-time codes are not the secret filter's business", arguments: ["123456", "4821", "G-492817"])
    func oneTimeCodesPass(text: String) {
        #expect(SensitiveContentDetector.reason(for: text) == nil)
    }
}

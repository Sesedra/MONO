// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import MonoStorage
import Testing
@testable import MonoClipboard

// QA, iteration 03. One-time codes: what a rule can and cannot tell from the
// text alone, measured on a labelled synthetic corpus; then the behaviour of
// the rule that ships (store with a deadline, or skip, or keep).
//
// The corpus is made up. Its proportions are assumptions, written in the
// generators below and in docs/clipboard.md; the rates are exact for this
// corpus and only indicative for real use.

// MARK: - Corpus

enum OneTimeCodeCorpus {
    struct Sample {
        let text: String
        let category: String
    }

    private static func digits(_ count: Int, _ random: inout QARandom, leadingZero: Bool = true) -> String {
        var text = random.string(count, from: QAAlphabet.digits)
        if !leadingZero, text.hasPrefix("0") { text = "1" + text.dropFirst() }
        return text
    }

    private static func pick<T>(_ choices: [(Int, T)], _ random: inout QARandom) -> T {
        let total = choices.reduce(0) { $0 + $1.0 }
        var roll = Int(random.next() % UInt64(total))
        for (weight, value) in choices {
            if roll < weight { return value }
            roll -= weight
        }
        return choices[choices.count - 1].1
    }

    /// Numbers and number-like texts people copy that are not codes.
    /// Weights are per hundred copies of this corpus.
    static let ordinaryWeights: [(Int, String)] = [
        (6, "year"), (8, "postcode, 5 digits"), (2, "postcode, 4 digits"), (12, "whole number"),
        (10, "formatted amount"), (10, "phone number"), (4, "date"), (2, "time"), (14, "order or invoice number"),
        (5, "PIN or door code"), (10, "identifier or port"), (7, "value with a unit"), (6, "long identifier"),
        (4, "other"),
    ]

    static func ordinary(count: Int, seed: UInt64) -> [Sample] {
        var random = QARandom(seed: seed)
        return (0..<count).map { _ in
            let category = pick(ordinaryWeights, &random)
            return Sample(text: ordinaryText(category, &random), category: category)
        }
    }

    private static func ordinaryText(_ category: String, _ random: inout QARandom) -> String {
        switch category {
        case "year":
            return String(1950 + Int(random.next() % 86))
        case "postcode, 5 digits":
            return String(format: "%05d", 1_000 + Int(random.next() % 98_000))
        case "postcode, 4 digits":
            return String(1_000 + Int(random.next() % 9_000))
        case "whole number":
            let length = pick([(15, 1), (20, 2), (20, 3), (18, 4), (12, 5), (9, 6), (6, 7)], &random)
            return digits(length, &random, leadingZero: false)
        case "formatted amount":
            let whole = digits(3, &random, leadingZero: false)
            let rest = digits(3, &random)
            let cents = digits(2, &random)
            return pick([
                (20, "\(digits(2, &random, leadingZero: false)).\(cents)"),
                (15, "\(digits(1, &random, leadingZero: false)) \(rest),\(cents)"),
                (10, "€\(digits(2, &random, leadingZero: false))"),
                (10, "\(digits(1, &random, leadingZero: false)),\(rest)"),
                (10, "\(digits(2, &random, leadingZero: false)) \(rest)"),
                (15, "\(whole) \(rest)"), // a six-figure amount grouped with an ordinary space
                (10, "\(whole)\u{202F}\(rest)"), // the same with the narrow no-break space
                (5, "$\(digits(1, &random, leadingZero: false)),\(rest).\(cents)"),
                (5, "\(digits(2, &random, leadingZero: false)) €"),
            ], &random)
        case "phone number":
            let pairs = (0..<4).map { _ in digits(2, &random) }
            return pick([
                (30, "06 " + pairs.joined(separator: " ")),
                (20, "06" + pairs.joined()),
                (15, "+33 6 " + pairs.joined(separator: " ")),
                (10, "(415) 555-\(digits(4, &random))"),
                (10, "415-555-\(digits(4, &random))"),
                (4, digits(3, &random, leadingZero: false)), // an extension
                (5, digits(4, &random, leadingZero: false)),
                (1, digits(5, &random, leadingZero: false)),
                (5, "555-\(digits(4, &random))"),
            ], &random)
        case "date":
            let day = String(format: "%02d", 1 + Int(random.next() % 28))
            let month = String(format: "%02d", 1 + Int(random.next() % 12))
            let year = String(2019 + Int(random.next() % 9))
            return pick([
                (25, year + month + day), (25, day + month + year), (25, day + month + year.suffix(2)),
                (13, "\(year)-\(month)-\(day)"), (12, "\(day)/\(month)/\(year)"),
            ], &random)
        case "time":
            let hour = String(format: "%02d", Int(random.next() % 24))
            let minute = String(format: "%02d", Int(random.next() % 60))
            return pick([(20, hour + minute), (80, "\(hour):\(minute)")], &random)
        case "order or invoice number":
            let length = 5 + Int(random.next() % 8)
            return pick([
                (60, digits(length, &random, leadingZero: false)),
                (12, "INV-2026-\(digits(4, &random))"),
                (10, "#\(digits(5, &random, leadingZero: false))"),
                (10, "CMD\(digits(6, &random))"),
                (8, "PO \(digits(10, &random, leadingZero: false))"),
            ], &random)
        case "PIN or door code":
            return pick([
                (60, digits(4, &random)), (10, digits(5, &random)), (20, digits(6, &random)),
                (5, "A" + digits(4, &random)), (5, digits(4, &random) + "B"),
            ], &random)
        case "identifier or port":
            let ports = ["22", "80", "443", "3000", "3306", "5432", "6379", "8000", "8080", "8443", "9200", "27017"]
            if random.next() % 10 < 3 { return ports[Int(random.next() % UInt64(ports.count))] }
            return digits(1 + Int(random.next() % 9), &random, leadingZero: false)
        case "value with a unit":
            let number = digits(1 + Int(random.next() % 3), &random, leadingZero: false)
            return pick([
                (20, "\(number) ml"), (20, "\(number)%"), (15, "1.\(number).3"), (15, "v\(number)"),
                (15, "\(number)px"), (15, "\(number).5 kg"),
            ], &random)
        case "long identifier":
            return pick([
                (25, digits(9, &random, leadingZero: false)), // SIREN
                (25, digits(14, &random, leadingZero: false)), // SIRET
                (25, digits(13, &random, leadingZero: false)), // EAN-13
                (15, digits(18 + Int(random.next() % 5), &random)), // parcel tracking
                (10, "FR76" + digits(23, &random)),
            ], &random)
        default:
            return pick([
                (25, "192.168.\(random.next() % 255).\(random.next() % 255)"),
                (25, "48.\(digits(4, &random)), 2.\(digits(4, &random))"),
                (25, "\(1 + random.next() % 9)/\(2 + random.next() % 9)"),
                (25, "A\(random.next() % 9)"),
            ], &random)
        }
    }

    /// Codes as they are sent, copied alone. Shares per hundred: six digits
    /// dominate because it is the default of RFC 6238 and of most senders;
    /// the rest are assumptions about the remainder.
    static let codeWeights: [(Int, String)] = [
        (62, "6 digits"), (8, "6 digits, \"123 456\""), (4, "6 digits, \"123-456\""), (8, "4 digits"),
        (4, "5 digits"), (2, "7 digits"), (5, "8 digits"), (1, "8 digits, \"1234 5678\""), (2, "G-123456"),
        (4, "letters and digits"),
    ]

    static func codes(count: Int, seed: UInt64) -> [Sample] {
        var random = QARandom(seed: seed)
        return (0..<count).map { _ in
            let shape = pick(codeWeights, &random)
            let text: String
            switch shape {
            case "6 digits": text = digits(6, &random)
            case "6 digits, \"123 456\"": text = digits(3, &random) + " " + digits(3, &random)
            case "6 digits, \"123-456\"": text = digits(3, &random) + "-" + digits(3, &random)
            case "4 digits": text = digits(4, &random)
            case "5 digits": text = digits(5, &random)
            case "7 digits": text = digits(7, &random)
            case "8 digits": text = digits(8, &random)
            case "8 digits, \"1234 5678\"": text = digits(4, &random) + " " + digits(4, &random)
            case "G-123456": text = "G-" + digits(6, &random)
            default: text = random.string(5 + Int(random.next() % 3), from: "ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
            }
            return Sample(text: text, category: shape)
        }
    }

    static let codeMessageTemplates = [
        "Your verification code is %@", "%@ is your verification code.", "Your security code: %@. Do not share it.",
        "Use %@ as your login code for Example.", "%@ is your one-time password", "Your OTP is %@",
        "Example: your code is %@. It expires in 10 minutes.", "Your authentication code is %@",
        "Votre code de vérification est %@", "%@ est votre code de sécurité Example.",
        "Code de confirmation : %@", "Votre code est %@. Ne le communiquez à personne.",
        "Ihr Bestätigungscode lautet %@", "Ihr Sicherheitscode: %@", "Tu código de verificación es %@",
        "Il tuo codice di verifica è %@", "Seu código de verificação é %@", "Passcode: %@",
        "Enter this confirmation code to finish signing in: %@", "2FA code %@",
    ]

    static let ordinaryMessageTemplates = [
        "Meeting at %@ in room 12", "Order %@ has shipped", "Code postal %@", "Use promo code SAVE%@ at checkout",
        "The door code is %@B", "Invoice %@ is attached", "Call extension %@ when you arrive", "Ticket %@ was closed",
        "Le dossier %@ est complet", "Référence client %@", "Montant : %@ EUR", "Postal code %@, Paris",
        "Error code %@ on startup", "Zip code %@", "Population in 2024: %@", "Reservation %@ confirmed for two",
        "Build %@ passed", "Line %@ of the log", "Vol AF%@ retardé", "The country code is +%@",
    ]

    static func messages(_ templates: [String], count: Int, seed: UInt64) -> [String] {
        var random = QARandom(seed: seed)
        return (0..<count).map { index in
            let length = pick([(12, 4), (8, 5), (68, 6), (4, 7), (8, 8)], &random)
            return templates[index % templates.count].replacingOccurrences(of: "%@", with: digits(length, &random))
        }
    }
}

// MARK: - Measurement

@Suite("QA · One-time codes: what a rule costs, measured")
struct OneTimeCodeCorpusQATests {
    struct Rule: Sendable {
        let name: String
        let matches: @Sendable (String) -> Bool
    }

    static let rules: [Rule] = [
        Rule(name: "4 to 8 digits") { OneTimeCodeDetector.isBareCode($0, lengths: 4...8, allowsGrouped: false) },
        Rule(name: "5 to 8 digits") { OneTimeCodeDetector.isBareCode($0, lengths: 5...8, allowsGrouped: false) },
        Rule(name: "6 digits") { OneTimeCodeDetector.isBareCode($0, lengths: 6...6, allowsGrouped: false) },
        Rule(name: "6 to 8 digits") { OneTimeCodeDetector.isBareCode($0, lengths: 6...8, allowsGrouped: false) },
        Rule(name: "6 digits, \"123 456\", \"123-456\", G- (shipped)") { OneTimeCodeDetector.isBareCode($0) },
        Rule(name: "6 to 8 digits, grouped forms, G-") { OneTimeCodeDetector.isBareCode($0, lengths: 6...8) },
        Rule(name: "4 to 8 digits, grouped forms, G-") { OneTimeCodeDetector.isBareCode($0, lengths: 4...8) },
    ]

    static func percent(_ part: Int, _ whole: Int) -> Double {
        whole == 0 ? 0 : (Double(part) / Double(whole) * 1_000).rounded() / 10
    }

    @Test("codes copied alone: recall and false-positive rate of each candidate rule (20 000 ordinary numbers, 5 000 codes)")
    func bareCodes() throws {
        let ordinary = OneTimeCodeCorpus.ordinary(count: 20_000, seed: 2026)
        let codes = OneTimeCodeCorpus.codes(count: 5_000, seed: 2027)
        var results: [String: (recall: Double, falsePositives: Double)] = [:]
        for rule in Self.rules {
            let caught = codes.filter { rule.matches($0.text) }.count
            let alarms = ordinary.filter { rule.matches($0.text) }.count
            let recall = Self.percent(caught, codes.count)
            let rate = Self.percent(alarms, ordinary.count)
            results[rule.name] = (recall, rate)
            print("OTP-CORPUS rule \"\(rule.name)\": catches \(recall) % of codes; takes \(rate) % of ordinary numbers for codes")
        }
        // Where the shipped rule's false positives come from.
        let shipped = try #require(Self.rules.first { $0.name.hasSuffix("(shipped)") })
        for (_, category) in OneTimeCodeCorpus.ordinaryWeights {
            let inCategory = ordinary.filter { $0.category == category }
            let alarms = inCategory.filter { shipped.matches($0.text) }.count
            print("OTP-CORPUS shipped rule, \(category): \(alarms) of \(inCategory.count) (\(Self.percent(alarms, inCategory.count)) %)")
        }
        for (_, shape) in OneTimeCodeCorpus.codeWeights {
            let ofShape = codes.filter { $0.category == shape }
            let caught = ofShape.filter { shipped.matches($0.text) }.count
            print("OTP-CORPUS shipped rule, code shape \(shape): \(caught) of \(ofShape.count)")
        }

        // The figures quoted in docs/clipboard.md, with a margin of one
        // point: if the corpus or the rule changes, the document must too.
        let wide = try #require(results["4 to 8 digits"])
        let widest = try #require(results["4 to 8 digits, grouped forms, G-"])
        let middle = try #require(results["6 to 8 digits, grouped forms, G-"])
        let shippedResult = try #require(results[shipped.name])
        #expect(abs(wide.recall - 81.5) <= 1 && abs(wide.falsePositives - 40.3) <= 1, "\(wide)")
        #expect(abs(widest.recall - 96.4) <= 1 && abs(widest.falsePositives - 41.8) <= 1, "\(widest)")
        #expect(abs(middle.recall - 84.6) <= 1 && abs(middle.falsePositives - 13.1) <= 1, "\(middle)")
        #expect(abs(shippedResult.recall - 76.1) <= 1 && abs(shippedResult.falsePositives - 6.8) <= 1, "\(shippedResult)")
        // The reasoning the decision rests on, as inequalities: each step
        // towards more codes costs more ordinary numbers than it gains codes.
        #expect(widest.falsePositives > 5 * shippedResult.falsePositives)
        #expect(middle.recall - shippedResult.recall < 2 * (middle.falsePositives - shippedResult.falsePositives))
    }

    @Test("a code inside its message: recall on 1 000 verification messages, false alarms on 1 000 ordinary messages with a number")
    func codeMessages() {
        let withCode = OneTimeCodeCorpus.messages(OneTimeCodeCorpus.codeMessageTemplates, count: 1_000, seed: 2028)
        let ordinary = OneTimeCodeCorpus.messages(OneTimeCodeCorpus.ordinaryMessageTemplates, count: 1_000, seed: 2029)
        let caught = withCode.filter { OneTimeCodeDetector.match($0) != nil }.count
        let alarms = ordinary.filter { OneTimeCodeDetector.match($0) != nil }
        print("OTP-CORPUS messages: \(caught) of \(withCode.count) verification messages recognised; \(alarms.count) of \(ordinary.count) ordinary messages taken for one")
        #expect(caught == withCode.count, "missed: \(withCode.filter { OneTimeCodeDetector.match($0) == nil }.prefix(3))")
        #expect(alarms.isEmpty, "false alarms: \(alarms.prefix(3))")
    }
}

// MARK: - The detector

@Suite("QA · One-time codes: the rule")
struct OneTimeCodeDetectorQATests {
    @Test("codes copied alone", arguments: [
        "482913", " 482913\n", "482 913", "482-913", "G-482913", "000000", "123456",
    ])
    func bareCodes(text: String) {
        #expect(OneTimeCodeDetector.match(text) == .bareCode)
    }

    @Test("what is left alone on purpose, and what merely looks close", arguments: [
        "4821", "48213", // four and five digits: years, postcodes, PINs
        "2026", "75011", "8080",
        "4829137", "48291375", "4829 1375", "4829-1375", // seven and eight: dates, identifiers
        "482913750", "4829137501", // nine and more: identifiers, phone numbers
        "482 9137", "48 29 13", "4829 137", "482  913", "482–913", "482\u{202F}913", "482.913", "482,913",
        "g-482913", "GG-482913", "G-48291", "G482913", "-482913", "+482913",
        "48291A", "４８２９１３", "٤٨٢٩١٣",
        "", " ", "abcdef", "X7K9P2",
    ])
    func notBareCodes(text: String) {
        #expect(OneTimeCodeDetector.match(text) == nil, "\(String(reflecting: text))")
    }

    @Test("a verification message with its code", arguments: [
        "Your verification code is 482913",
        "482913 is your Example verification code.",
        "Votre code de vérification est 4821",
        "Code de confirmation : 482 913",
        "Ihr Bestätigungscode lautet 48213",
        "G-482913 is your Google verification code.",
        "Your OTP is 4829-1375. It expires in ten minutes.",
        "YOUR SECURITY CODE: 482913",
    ])
    func messages(text: String) {
        #expect(OneTimeCodeDetector.match(text) == .message)
    }

    @Test("ordinary texts that mention a code or hold a number", arguments: [
        "Code postal 75011",
        "Use promo code SAVE20 at checkout",
        "The verification code was sent to your phone", // no number
        "Your verification code is 482913 and your order 771204 has shipped", // two numbers
        "Your verification code is 48", // too short to be one
        "Your verification code is 482913750", // too long
        "See section 4821 about one-time pads in the 1984 edition", // two numbers
        "The otp4821x setting", // digits attached to letters
        "Carbon footprint 4821 tonnes", // "otp" inside a word is not an announcement
        "Laptop 482913 returned",
        "Error code 4821 on startup",
        "Reservation 482913 confirmed",
    ])
    func notMessages(text: String) {
        #expect(OneTimeCodeDetector.match(text) == nil, "\(text)")
    }

    @Test("a long document that mentions a verification code is not a verification message")
    func longTextIsNotAMessage() {
        let long = String(repeating: "Lorem ipsum dolor sit amet. ", count: 20) + "Your verification code is 482913"
        #expect(long.utf8.count > OneTimeCodeDetector.longestMessage)
        #expect(OneTimeCodeDetector.match(long) == nil)
    }

    @Test("no input makes the rule crash or disagree with itself (5 000 generated)")
    func fuzz() {
        var random = QARandom(seed: 41)
        let alphabet = "0123456789 -G:code verification\n\t\u{0}é٣４"
        for _ in 0..<5_000 {
            let text = random.string(Int(random.next() % 40), from: alphabet)
            let first = OneTimeCodeDetector.match(text)
            #expect(first == OneTimeCodeDetector.match(text))
            if first == .bareCode {
                let digits = text.filter(\.isASCII).filter(\.isNumber).count
                #expect(digits == 6, "\(String(reflecting: text))")
            }
        }
    }
}

// MARK: - Reader, settings, store, module

@MainActor
@Suite("QA · One-time codes: what happens to them")
struct OneTimeCodeBehaviourQATests {
    private func read(_ text: String, _ handling: OneTimeCodeHandling, filter: Bool = true) -> PasteboardReadResult {
        let pasteboard = FakePasteboard()
        pasteboard.copy(text, extra: [PasteboardTypeName.rtf: Data("{\\rtf1 \(text)}".utf8)])
        var policy = ClipboardCapturePolicy()
        policy.oneTimeCodes = handling
        policy.oneTimeCodeLifetime = 300
        policy.filtersSensitiveContent = filter
        return PasteboardReader.read(pasteboard, policy: policy, frontmostApp: nil)
    }

    @Test("the reader: kept as it is, given a deadline, or skipped, by the setting; an ordinary text is never touched")
    func readerAppliesTheSetting() {
        guard case .content(let kept, _) = read("482913", .keep) else {
            Issue.record("a code was not read under 'keep'")
            return
        }
        #expect(kept.expiresAfter == nil)
        #expect(kept.rtf != nil)

        guard case .content(let expiring, _) = read("482913", .expire) else {
            Issue.record("a code was not read under 'expire'")
            return
        }
        #expect(expiring.expiresAfter == 300)
        #expect(expiring.kind == .text)
        #expect(expiring.body == .text("482913"))
        #expect(expiring.rtf == nil && expiring.html == nil, "styled copies of a code were kept")

        #expect(read("482913", .skip) == .skipped(.sensitive))
        #expect(read("Your verification code is 482913", .skip) == .skipped(.sensitive))

        for handling in OneTimeCodeHandling.allCases {
            for ordinary in ["4821", "2026", "75011", "hello", "Order 482913 shipped", "482913750"] {
                guard case .content(let content, _) = read(ordinary, handling) else {
                    Issue.record("\(ordinary) was skipped under \(handling)")
                    continue
                }
                #expect(content.expiresAfter == nil, "\(ordinary) was given a deadline under \(handling)")
            }
        }
    }

    @Test("the rule is its own setting: it applies with the secret filter off, and the secret filter applies with it off")
    func independentOfTheSecretFilter() {
        guard case .content(let content, _) = read("482913", .expire, filter: false) else {
            Issue.record("not read")
            return
        }
        #expect(content.expiresAfter == 300)
        #expect(read("482913", .skip, filter: false) == .skipped(.sensitive))
        // A card number is still refused when codes are kept.
        #expect(read("4242 4242 4242 4242", .keep) == .skipped(.sensitive))
        // A link or a colour made of digits is not a code.
        var policy = ClipboardCapturePolicy()
        policy.oneTimeCodes = .skip
        let pasteboard = FakePasteboard()
        pasteboard.copy("#482913")
        guard case .content(let colour, _) = PasteboardReader.read(pasteboard, policy: policy, frontmostApp: nil) else {
            Issue.record("a colour was skipped as a code")
            return
        }
        #expect(colour.kind == .color)
    }

    @Test("the setting: 'forget after five minutes' by default, persisted, bounded, and an unknown stored value is the default")
    func settings() {
        let preferences = InMemoryPreferences()
        let settings = ClipboardSettings(store: preferences)
        #expect(settings.oneTimeCodeHandling == .expire)
        #expect(settings.oneTimeCodeMinutes == 5)
        #expect(settings.capturePolicy.oneTimeCodes == .expire)
        #expect(settings.capturePolicy.oneTimeCodeLifetime == 300)

        settings.oneTimeCodeHandling = .skip
        settings.oneTimeCodeMinutes = 2
        let reloaded = ClipboardSettings(store: preferences)
        #expect(reloaded.oneTimeCodeHandling == .skip)
        #expect(reloaded.capturePolicy.oneTimeCodeLifetime == 120)

        preferences.set("something a later version wrote", forKey: "clipboard.oneTimeCodes")
        preferences.set(Int.max, forKey: "clipboard.oneTimeCodeMinutes")
        let odd = ClipboardSettings(store: preferences)
        #expect(odd.oneTimeCodeHandling == .expire)
        #expect(odd.capturePolicy.oneTimeCodeLifetime == 3_600)
        preferences.set(-4, forKey: "clipboard.oneTimeCodeMinutes")
        #expect(ClipboardSettings(store: preferences).capturePolicy.oneTimeCodeLifetime == 60)
        // A policy built by hand, as tests and tools do, changes nothing.
        #expect(ClipboardCapturePolicy().oneTimeCodes == .keep)
    }

    // MARK: Store

    private func code(_ text: String, lifetime: TimeInterval?) -> ClipboardContent {
        ClipboardContent(kind: .text, body: .text(text), expiresAfter: lifetime)
    }

    @Test("an item with a deadline is listed until the deadline, then not listed, not counted, not readable, and pruned")
    func deadlineInTheStore() async throws {
        let directory = TemporaryDirectory()
        let store = try await ClipboardStore(directory: directory.url)
        // A date far ahead, so that the store's own timer cannot interfere.
        let start = Date(timeIntervalSince1970: 4_000_000_000)
        let id = try await store.insert(code("QAOTP482913", lifetime: 300), at: start).id
        let ordinary = try await store.insert(code("an ordinary text", lifetime: nil), at: start).id

        let before = start.addingTimeInterval(299)
        let item = try #require(try await store.item(id, now: before))
        #expect(item.expiresAt == start.addingTimeInterval(300))
        #expect(try await store.item(ordinary, now: before)?.expiresAt == nil)
        #expect(try await store.page(now: before).count == 2)
        #expect(try await store.count(now: before) == 2)
        #expect(try await store.content(id, now: before)?.body == .text("QAOTP482913"))
        #expect(try await store.nextExpiry() == start.addingTimeInterval(300))

        let after = start.addingTimeInterval(300)
        #expect(try await store.page(now: after).map(\.id) == [ordinary])
        #expect(try await store.page(ClipboardQuery(text: "qaotp"), now: after).isEmpty)
        #expect(try await store.count(now: after) == 1)
        #expect(try await store.item(id, now: after) == nil)
        #expect(try await store.content(id, now: after) == nil)
        // Still on disk until something removes it…
        #expect(directory.containsBytes("QAOTP482913"))
        // …which pruning does, whatever the retention settings.
        let generous = ClipboardRetentionPolicy(maxItems: 1_000_000, maxAge: nil, maxTotalBytes: .max)
        #expect(try await store.prune(generous, now: after) == 1)
        #expect(!directory.containsBytes("QAOTP482913"))
        #expect(!directory.containsBytes("qaotp482913"))
        #expect(try await store.nextExpiry() == nil)
        #expect(try await store.count(now: after) == 1)
        await store.close()
    }

    @Test("the store removes the item by itself at the deadline, from the file as well, and says so")
    func deadlineTimer() async throws {
        let directory = TemporaryDirectory()
        let store = try await ClipboardStore(directory: directory.url)
        let expired = ExpiryFlag()
        await store.setExpiryObserver { expired.set() }
        let id = try await store.insert(code("QATIMER771204", lifetime: 0.3), at: Date()).id
        _ = try await store.insert(code("stays", lifetime: nil), at: Date())
        // No check that the code is on disk at this point: on a busy machine
        // the third of a second may already be over. `deadlineInTheStore`
        // proves it is written before its deadline.

        // Up to ten seconds on a busy machine; normally a third of one.
        let deadline = ContinuousClock.now + .seconds(10)
        while directory.containsBytes("QATIMER771204"), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(!directory.containsBytes("QATIMER771204"), "the code was still in the files ten seconds after its deadline")
        #expect(!directory.containsBytes("qatimer771204"))
        #expect(try await store.item(id) == nil)
        #expect(try await store.page().map(\.preview) == ["stays"])
        #expect(expired.isSet)
        await store.close()
    }

    @Test("copying the code again moves the deadline; making it a favourite cancels it; an ordinary item copied again gets none")
    func deadlineChanges() async throws {
        let directory = TemporaryDirectory()
        let store = try await ClipboardStore(directory: directory.url)
        let start = Date(timeIntervalSince1970: 4_000_000_000)
        let first = try await store.insert(code("482913", lifetime: 300), at: start)
        let again = try await store.insert(code("482913", lifetime: 300), at: start.addingTimeInterval(200))
        #expect(again.id == first.id && !again.isNew)
        #expect(try await store.item(first.id, now: start)?.expiresAt == start.addingTimeInterval(500))

        // The same digits copied when the rule is off: the item becomes ordinary.
        _ = try await store.insert(code("482913", lifetime: nil), at: start.addingTimeInterval(210))
        #expect(try await store.item(first.id, now: start)?.expiresAt == nil)

        // An ordinary item copied again under the rule stays ordinary.
        let plain = try await store.insert(code("771204", lifetime: nil), at: start)
        _ = try await store.insert(code("771204", lifetime: 300), at: start.addingTimeInterval(10))
        #expect(try await store.item(plain.id, now: start)?.expiresAt == nil)

        // A favourite is the user's decision to keep.
        let kept = try await store.insert(code("90210555", lifetime: 300), at: start)
        try await store.setFavourite(kept.id, true)
        #expect(try await store.item(kept.id, now: start)?.expiresAt == nil)
        try await store.setFavourite(kept.id, false)
        #expect(try await store.item(kept.id, now: start.addingTimeInterval(10_000)) != nil)
        #expect(try await store.purgeExpired(now: start.addingTimeInterval(10_000)) == 0)
        await store.close()
    }

    @Test("a deadline that passed while the store was closed is honoured when it opens; one still ahead keeps its item")
    func deadlineAcrossRelaunch() async throws {
        let directory = TemporaryDirectory()
        let store = try await ClipboardStore(directory: directory.url)
        // In the past by the real clock, in the future by the real clock.
        _ = try await store.insert(code("QAPAST482913", lifetime: 300), at: Date().addingTimeInterval(-3_600))
        let ahead = try await store.insert(code("QAAHEAD771204", lifetime: 3_600), at: Date()).id
        await store.close()
        #expect(directory.containsBytes("QAPAST482913"))

        let reopened = try await ClipboardStore(directory: directory.url)
        #expect(!directory.containsBytes("QAPAST482913"))
        #expect(try await reopened.page().map(\.id) == [ahead])
        await reopened.close()
    }

    @Test("non-positive and non-finite lifetimes are no lifetime")
    func absurdLifetimes() async throws {
        let directory = TemporaryDirectory()
        let store = try await ClipboardStore(directory: directory.url)
        for (index, lifetime) in [0, -5, Double.nan, Double.infinity, -Double.infinity].enumerated() {
            let id = try await store.insert(code("value \(index)", lifetime: lifetime)).id
            #expect(try await store.item(id)?.expiresAt == nil, "lifetime \(lifetime)")
        }
        await store.close()
    }

    // MARK: Module

    @Test("in the running module: a code is captured with a five-minute deadline by default and is gone after it, bytes included")
    func moduleDefault() async throws {
        let harness = ClipboardHarness()
        try await harness.start()
        await harness.userCopies("482913")
        let item = try #require(await harness.items().first)
        #expect(item.preview == "482913")
        #expect(item.expiresAt == harness.now.addingTimeInterval(300))
        #expect(harness.captureEvents.count == 1, "the copy is announced like any other, without its content")
        await harness.userCopies("Your verification code is 771204")
        #expect(await harness.items().allSatisfy { $0.expiresAt != nil })
        #expect(harness.directory.containsBytes("771204"))

        // Six minutes later, the next capture prunes.
        harness.now.addTimeInterval(360)
        await harness.userCopies("an ordinary copy")
        #expect(await harness.module?.service?.page(ClipboardQuery(), after: nil, limit: 10).map(\.preview) == ["an ordinary copy"])
        await harness.stop()
        #expect(!harness.directory.containsBytes("482913"))
        #expect(!harness.directory.containsBytes("771204"))
    }

    @Test("in the running module: 'never record' skips codes and counts them; 'keep' stores them like any text")
    func moduleSkipAndKeep() async throws {
        let harness = ClipboardHarness()
        harness.settings.oneTimeCodeHandling = .skip
        try await harness.start()
        await harness.userCopies("482913")
        await harness.userCopies("G-771204")
        #expect(await harness.items().isEmpty)
        #expect(harness.module?.service?.skipCounts[.sensitive] == 2)
        #expect(harness.captureEvents.isEmpty)
        #expect(!harness.directory.containsBytes("482913"))

        // The setting is read at each copy: no restart needed.
        harness.settings.oneTimeCodeHandling = .keep
        await harness.userCopies("482913")
        let item = try #require(await harness.items().first)
        #expect(item.expiresAt == nil)
        await harness.stop()
    }
}

/// Set from the store's executor, read from the test.
private final class ExpiryFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func set() {
        lock.lock()
        value = true
        lock.unlock()
    }

    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

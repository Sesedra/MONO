// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCore
import Testing
@testable import MonoCreative

@Suite("Creative · bands of a tall image")
struct TextBandsTests {
    @Test("the cores cover the image once, each inside its band", arguments: [1, 500, 3_240, 3_241, 5_761, 40_000])
    func cover(height: Int) {
        let bands = TextBands(imageHeight: height).bands
        var next = 0
        for band in bands {
            #expect(band.core.lowerBound == next && band.top <= band.core.lowerBound)
            #expect(band.top + band.height >= band.core.upperBound && band.height <= TextBands.height + TextBands.overlap)
            next = band.core.upperBound
        }
        #expect(next == height)
    }
}

/// Real: Vision reads images rendered here, on this Mac. Nothing is asked of
/// the user and nothing leaves the machine.
@Suite("Creative · text, with the real recogniser", .serialized)
struct VisionTextRecognizerTests {
    private let recognizer = VisionTextRecognizer()
    private let english = TextRecognitionOptions(language: "en-US")

    private func read(_ image: CGImage, _ options: TextRecognitionOptions) async throws -> [RecognisedLine] {
        try await recognizer.recognise(image, options: options) { _ in }
    }

    @Test("reads a notice, line by line, and says where each line is")
    func reads() async throws {
        let lines = ["OPENING HOURS", "Monday to Friday", "Closed on Sunday"]
        let found = try await read(Images.text(lines, width: 900, height: 360), english)
        #expect(found.map(\.text) == lines)
        // Baselines at 80, 160 and 240 pixels from the top of 360.
        for (line, baseline) in zip(found, [80.0, 160, 240]) {
            #expect(line.box.minX > 0 && line.box.maxX < 1)
            #expect(line.box.contains(CGPoint(x: line.box.midX, y: (baseline - 12) / 360)))
        }
    }

    @Test("reads French with its accents")
    func french() async throws {
        let found = try await read(
            Images.text(["Fermé le dimanche", "Où êtes-vous passés ?"], width: 900, height: 260), .init(language: "fr-FR")
        )
        #expect(found.map(\.text).joined(separator: " ").contains("Fermé le dimanche"))
        #expect(found.map(\.text).joined(separator: " ").contains("êtes"))
    }

    @Test("an image without text gives nothing, not an error")
    func empty() async throws {
        #expect(try await read(Images.solid(600, 400, .init(red: 40, green: 90, blue: 200)), .init()).isEmpty)
    }

    @Test("a page of 9 000 pixels: every line once, in order, bands included")
    func tall() async throws {
        let words = ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel", "india", "juliet"]
        let lines = (0..<110).map { "Line \($0 + 100) \(words[$0 % 10])" }
        let progress = Counter()
        let found = try await recognizer.recognise(Images.text(lines, width: 900, height: 9_000), options: english) { _ in progress.add() }
        #expect(progress.value == TextBands(imageHeight: 9_000).bands.count && progress.value > 1)
        #expect(found.count == lines.count, "\(found.count) lines")
        // Vision itself may misread a glyph in a line. What is tested here is
        // the banding: at most two lines of 110 may differ, and none by its place.
        let misread = zip(found, lines).filter { $0.text != $1 }.map { "\($0.text) for \($1)" }
        #expect(misread.count <= 2, "\(misread)")
        #expect(zip(found, found.dropFirst()).allSatisfy { $0.box.midY < $1.box.midY })
    }

    @Test("a cancelled reading stops and says so")
    func cancelled() async {
        let image = Images.text((0..<200).map { "Line number \($0)" }, width: 1_200, height: 16_100)
        let task = Task { try await recognizer.recognise(image, options: .init()) { _ in } }
        try? await Task.sleep(for: .milliseconds(60))
        task.cancel()
        await #expect(throws: TextRecognitionError.cancelled) { try await task.value }
        // The queue is free again.
        #expect((try? await read(Images.text(["Still here"], width: 600, height: 140), english))?.first?.text == "Still here")
    }

    @Test("the languages are the system's, and include the two of MONO")
    func languages() {
        let languages = recognizer.supportedLanguages()
        #expect(languages.contains("en-US") && languages.contains("fr-FR"))
        #expect(!CreativeLanguage.name("fr-FR", locale: Locale(identifier: "en")).isEmpty)
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func add() { lock.withLock { count += 1 } }
}

@MainActor
@Suite("Creative · text view and preview")
struct CreativeResultModelTests {
    private let store = InMemoryPreferences()
    private let recognizer = FakeRecognizer()
    private let pasteboard = FakePasteboard()
    private let files = FakeFiles()
    private let image = CreativeImage(cgImage: Images.solid(40, 20, .init(red: 1, green: 2, blue: 3)), scale: 2, origin: .capture(.area))

    private func text() -> CreativeTextModel {
        CreativeTextModel(
            recognizer: recognizer, settings: CreativeSettings(store: store), pasteboard: pasteboard, files: files, fileName: "Text"
        )
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("creative-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func until(_ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test("read, edited, then copied and exported: what is written is what the user made of it")
    func outcome() async throws {
        let model = text()
        model.read(image)
        await until { model.phase == .done }
        #expect(model.text == "One\nTwo" && model.lines.count == 2 && pasteboard.isUntouched)
        model.text = "One\nThree"
        model.copy()
        #expect(pasteboard.texts == ["One\nThree"])
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        files.destination = folder.appendingPathComponent("out.txt")
        model.export()
        await until { model.confirmation != nil && FileManager.default.fileExists(atPath: folder.path + "/out.txt") }
        #expect(try String(contentsOf: folder.appendingPathComponent("out.txt"), encoding: .utf8) == "One\nThree")
        files.destination = folder.appendingPathComponent("no/such/folder.txt")
        model.export()
        await until { model.exportFailure != nil }
        #expect(model.exportFailure != nil && model.text == "One\nThree")
    }

    @Test("nothing found, an error, and a file that is not an image are three different things")
    func failures() async throws {
        let model = text()
        recognizer.result = .success([" "])
        model.read(image)
        await until { model.phase == .empty }
        #expect(model.phase == .empty && !model.hasText)
        model.copy()
        #expect(pasteboard.isUntouched)
        recognizer.result = .failure(.system(3))
        model.retry()
        await until { model.phase == .failed("The text could not be read") }
        #expect(model.phase == .failed("The text could not be read"))
        model.open(Data("no".utf8))
        await until { !model.isBusy }
        #expect(model.phase == .failed(CreativeImageError.notAnImage.message) || model.phase == .failed(CreativeImageError.unreadable.message))
        #expect(model.image == nil)
    }

    @Test("Escape stops the reading, then closes; a late answer changes nothing")
    func cancel() async {
        let model = text()
        var closed = 0
        model.onClose = { closed += 1 }
        recognizer.delay = .milliseconds(80)
        model.read(image)
        model.handle(.cancel)
        #expect(model.phase == .cancelled && closed == 0)
        try? await Task.sleep(for: .milliseconds(150))
        #expect(model.phase == .cancelled && model.text.isEmpty)
        model.handle(.cancel)
        #expect(closed == 1)
    }

    @Test("the language: detected by default, chosen reads again, one no longer offered is detected")
    func language() async {
        let model = text()
        model.read(image)
        await until { model.phase == .done }
        model.language = "fr-FR"
        await until { model.phase == .done && recognizer.options.count == 2 }
        #expect(recognizer.options.map(\.language) == ["", "fr-FR"])
        recognizer.languages = ["en-US"]
        #expect(text().language == "")
    }

    @Test("the preview does nothing by itself; copy, save and Shelf each do one thing")
    func preview() async throws {
        var shelved: [String] = []
        var isShelfOn = false
        let shelf = CreativeShelfPort(isAvailable: { isShelfOn }) { _, name in shelved.append(name); return true }
        let model = CreativePreviewModel(image: image, fileName: "Capture X", pasteboard: pasteboard, files: files, shelf: shelf)
        #expect(pasteboard.isUntouched && !model.isKept)
        model.addToShelf()
        #expect(shelved.isEmpty && model.work == nil, "the Shelf is off")
        isShelfOn = true
        model.addToShelf()
        await model.settle()
        #expect(shelved == ["Capture X.png"] && model.isKept)
        model.copy()
        await model.settle()
        #expect(pasteboard.images.count == 1)
        // Backing out of the save panel is not a failure.
        model.save()
        await model.settle()
        #expect(model.failure == nil && model.work == nil)
        files.destination = URL(fileURLWithPath: "/nonexistent-folder/x.png")
        model.save()
        await model.settle()
        #expect(model.failure == "The file could not be written")
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        files.destination = folder.appendingPathComponent("x.png")
        model.save()
        await model.settle()
        let saved = try CreativeImageCodec.load(folder.appendingPathComponent("x.png"))
        #expect(model.failure == nil && saved.pixelSize.width == 40)
    }

    @Test("keys while a text has the caret stay with the text")
    func keys() {
        func key(_ code: UInt16, _ character: String, _ flags: NSEvent.ModifierFlags = [], editing: Bool) -> CreativePanelKey? {
            CreativePanelKey(keyCode: code, modifiers: flags, characters: character, isEditing: editing)
        }
        #expect(key(8, "c", .command, editing: false) == .copy && key(8, "c", .command, editing: true) == nil)
        #expect(key(6, "z", .command, editing: true) == nil)
        #expect(key(35, "p", editing: true) == nil && key(35, "p", editing: false) == .pick)
        #expect(key(36, "\r", editing: true) == nil && key(36, "\r", editing: false) == .confirm)
        #expect(key(53, "", editing: true) == .cancel)
        #expect(key(1, "S", [.command, .shift], editing: true) == .addToShelf)
        #expect(key(36, "\r", .command, editing: false) == .commandConfirm)
    }
}

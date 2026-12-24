// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Testing
@testable import MonoCommand

/// The Swift files of the module, read from the repository.
private func moduleSources(file: String = #filePath) throws -> [(name: String, text: String)] {
    let folder = URL(fileURLWithPath: file)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/MonoCommand", isDirectory: true)
    let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "swift" }
    return try files.map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
}

/// Code only: comments may name what the code must not use.
private func codeLines(_ text: String) -> [String] {
    text.split(separator: "\n").map(String.init).filter {
        let trimmed = $0.trimmingCharacters(in: .whitespaces)
        return !trimmed.hasPrefix("//")
    }
}

@Suite("Privacy: what Command can log")
struct CommandLogTests {
    @Test("every message is a fixed sentence with numbers, nothing else")
    func messages() {
        let events: [CommandLogEvent] = [
            .started, .stopped, .suspended, .resumed,
            .applicationsListed(count: 123_456, milliseconds: 987_654), .openingFailed,
        ]
        let allowed = CharacterSet.letters.union(.decimalDigits).union(CharacterSet(charactersIn: " :"))
        for event in events {
            #expect(!event.message.isEmpty)
            #expect(event.message.unicodeScalars.allSatisfy(allowed.contains), "\(event.message)")
            #expect(!event.message.contains("/"))
        }
        #expect(CommandLogEvent.applicationsListed(count: 123_456, milliseconds: 987_654).message
            == "Applications listed: 123456 in 987654 ms")
    }

    @Test("an event can only carry numbers: there is no room for a query, a name or a path")
    func payloads() {
        let events: [CommandLogEvent] = [
            .started, .stopped, .suspended, .resumed, .applicationsListed(count: 1, milliseconds: 2), .openingFailed,
        ]
        for event in events {
            for child in Mirror(reflecting: event).children {
                for value in Mirror(reflecting: child.value).children {
                    #expect(value.value is Int, "\(event) carries \(type(of: value.value))")
                }
            }
        }
    }

    @Test("the module writes to the log in one place only, and never prints")
    func loggingSites() throws {
        var loggerCalls: [String] = []
        for source in try moduleSources() {
            for line in codeLines(source.text) {
                // Adapted in wave 2: the module writes through `MonoLog.command`
                // (the category MonoCore now declares) instead of a logger of its own.
                if line.contains("logger.") || line.contains("MonoLog.") || line.contains("Logger(") {
                    loggerCalls.append("\(source.name): \(line.trimmingCharacters(in: .whitespaces))")
                }
                for forbidden in ["print(", "NSLog(", "os_log(", "debugPrint(", "dump("] {
                    #expect(!line.contains(forbidden), "\(source.name): \(line)")
                }
            }
        }
        #expect(loggerCalls == ["CommandModule.swift: MonoLog.command.info(\"\\(message, privacy: .public)\")"])
    }

    @Test("a whole session with recognisable texts leaves none of them in what could be logged")
    @MainActor
    func nothingLeaks() async {
        // The only strings Command can log are `CommandLogEvent.message`s.
        // Run a session full of markers and check that no event built from
        // what the module knows could contain one.
        let harness = PaletteHarness()
        harness.files.immediate = .hits([Fixtures.file("MARKER-FILE.pdf", in: "/Users/someone/MARKER-FOLDER")], isComplete: true)
        await harness.type("MARKER-QUERY")
        await harness.type("marker")
        harness.model.handle(.activate)
        await settle()
        let loggable: [CommandLogEvent] = [
            .started, .stopped, .suspended, .resumed,
            .applicationsListed(count: harness.catalog.applications.count, milliseconds: 1), .openingFailed,
        ]
        for event in loggable {
            #expect(!event.message.localizedCaseInsensitiveContains("marker"))
        }
    }
}

@Suite("Privacy: what Command can reach")
struct CommandReachTests {
    @Test("the module does not see Clipboard and cannot read the pasteboard")
    func noClipboard() throws {
        let sources = try moduleSources()
        #expect(sources.count >= 10)
        for source in sources {
            for line in codeLines(source.text) {
                #expect(!line.contains("import MonoClipboard"), "\(source.name)")
                #expect(!line.contains("import MonoIsland"), "\(source.name)")
                #expect(!line.contains("import MonoWindows"), "\(source.name)")
                for read in ["string(forType", "data(forType", "pasteboardItems", "readObjects", "propertyList(forType", "changeCount"] {
                    #expect(!line.contains(read), "\(source.name): \(line)")
                }
                if line.contains("NSPasteboard") { #expect(source.name == "CommandSystem.swift") }
            }
        }
    }

    @Test("no evaluation of text, no subprocess, no script, no network")
    func noExecution() throws {
        let forbidden = [
            "NSExpression", "Process(", "NSTask", "NSAppleScript", "OSAScript", "JSContext", "NSUserScriptTask",
            "URLSession", "NWConnection", "CFNetwork", "dlopen", "system(", "popen(", "posix_spawn", "CGEvent",
            "AXUIElement", "NSEvent.addGlobalMonitor",
        ]
        for source in try moduleSources() {
            for line in codeLines(source.text) {
                for word in forbidden {
                    #expect(!line.contains(word), "\(source.name): \(line)")
                }
            }
        }
    }

    @Test("the pasteboard protocol has no way to read")
    @MainActor
    func writeOnly() {
        let pasteboard = FakeCommandPasteboard()
        let writer: any CommandPasteboardWriting = pasteboard
        writer.write("42")
        #expect(pasteboard.writes == ["42"])
    }
}

@MainActor
@Suite("Texts")
struct CommandFormatTests {
    @Test("the subtitle of a file: its kind, then its folder with the home shortened")
    func fileSubtitle() {
        let home = "/Users/someone"
        #expect(CommandFormat.fileSubtitle(kind: "PDF document", path: "/Users/someone/Documents/A/b.pdf", home: home) == "PDF document · ~/Documents/A")
        #expect(CommandFormat.fileSubtitle(kind: nil, path: "/Users/someone/b.pdf", home: home) == "~")
        #expect(CommandFormat.fileSubtitle(kind: "", path: "/Volumes/Disk/b.pdf", home: home) == "/Volumes/Disk")
        #expect(CommandFormat.fileSubtitle(kind: "Text", path: "/Users/someone-else/b.txt", home: home) == "Text · /Users/someone-else")
    }

    @Test("the pieces of a title, with what matched marked")
    func segments() {
        func pieces(_ title: String, _ ranges: [Range<Int>]) -> [String] {
            CommandFormat.segments(of: title, ranges: ranges).map { $0.isMatch ? "[\($0.text)]" : $0.text }
        }
        #expect(pieces("Safari", []) == ["Safari"])
        #expect(pieces("Safari", [0..<3]) == ["[Saf]", "ari"])
        #expect(pieces("Visual Studio Code", [0..<1, 7..<8, 14..<15]) == ["[V]", "isual ", "[S]", "tudio ", "[C]", "ode"])
        #expect(pieces("Réglages", [0..<4]) == ["[Régl]", "ages"])
        // Ranges that do not fit the title are clamped, not trusted.
        #expect(pieces("Mail", [2..<40]) == ["Ma", "[il]"])
        #expect(pieces("Mail", [10..<12]) == ["Mail"])
        #expect(pieces("Mail", [1..<3, 2..<4]) == ["M", "[ai]", "[l]"])
        #expect(pieces("", [0..<1]).isEmpty)
    }

    @Test("what VoiceOver says for a row")
    func accessibilityLabel() {
        let plain = CommandResult(
            id: "app:a", kind: .application, title: "Safari", subtitle: "Application",
            icon: .symbol("app"), payload: .application(Fixtures.application("Safari"))
        )
        #expect(CommandFormat.accessibilityLabel(of: plain) { $0 } == "Safari, Application")
        var blocked = plain
        blocked.isFavourite = true
        blocked.block = .permissionRequired(.accessibility)
        #expect(CommandFormat.accessibilityLabel(of: blocked) { $0 } == "Safari, Application, Favourite, Not available now")
    }

    @Test("categories, including one Command has never heard of")
    func categories() {
        #expect(CommandFormat.categoryTitle(.windows) { $0 } == "Windows")
        #expect(CommandFormat.categoryTitle(.general) { $0 } == "MONO")
        #expect(CommandFormat.categoryTitle(ActionCategory(rawValue: "shelf")) { $0 } == "Shelf")
        #expect(CommandFormat.categoryTitle(ActionCategory(rawValue: "")) { $0 } == "")
        #expect(CommandFormat.categoryTitle(.clipboard) { testTranslations[$0] ?? $0 } == "Presse-papiers")
    }

    @Test("secondary actions by kind of result")
    func secondaryActions() {
        let application = CommandResult(
            id: "app:a", kind: .application, title: "A", icon: .symbol("app"),
            payload: .application(Fixtures.application("A")), isFavourite: true
        )
        #expect(CommandSecondaryAction.actions(for: application) == [.openApplication, .revealInFinder, .copyPath, .removeFavourite])
        #expect(Set(CommandSecondaryAction.allCases.map(\.title)).count == CommandSecondaryAction.allCases.count)
        #expect(CommandSecondaryAction.allCases.allSatisfy { !$0.symbolName.isEmpty })
    }
}

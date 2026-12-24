// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Testing
@testable import MonoClipboard

// QA, iteration 03. Decision D19: the Accessibility permission that MONO
// Windows asks for must never make Clipboard paste into other applications.
//
// Clipboard puts an item back on the pasteboard and stops there: the user
// pastes with ⌘V. Pasting for the user means posting a key event or driving
// the front application through Accessibility, and both become possible the
// day the permission is granted for another module. These tests fail if the
// pasteboard layer gains that capability without the explicit, separate
// setting named below, so that it cannot arrive as a side effect.
//
// If you are here because one of them failed: read "Never pastes" in
// docs/clipboard.md before changing a list.

@MainActor
@Suite("QA · Clipboard never pastes into other applications (decision D19)")
struct ClipboardPasteBoundaryQATests {
    /// The preference a paste-into-app feature must be behind, off by
    /// default, before any of the calls below may appear in Clipboard.
    static let requiredSettingKey = "clipboard.pastesIntoFrontmostApp"

    nonisolated static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Swift sources of Clipboard: the module, and its files in the app shell.
    nonisolated static func clipboardSources() -> [(name: String, code: String)] {
        let fileManager = FileManager.default
        let module = root.appendingPathComponent("Sources/MonoClipboard")
        let app = root.appendingPathComponent("Sources/MonoApp")
        var files = ((try? fileManager.contentsOfDirectory(atPath: module.path)) ?? [])
            .filter { $0.hasSuffix(".swift") }.map { module.appendingPathComponent($0) }
        files += ((try? fileManager.contentsOfDirectory(atPath: app.path)) ?? [])
            .filter { $0.hasPrefix("Clipboard") && $0.hasSuffix(".swift") }.map { app.appendingPathComponent($0) }
        return files.sorted { $0.path < $1.path }.map { url in
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            // Comments may talk about pasting; code may not do it.
            let code = text.split(separator: "\n", omittingEmptySubsequences: false)
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                .joined(separator: "\n")
            return (url.lastPathComponent, code)
        }
    }

    /// What code needs in order to paste into, type into or drive another
    /// application. None of it has a use in recording and restoring copies.
    static let pasteCapabilities: [(pattern: String, means: String)] = [
        (#"CGEvent\("#, "builds a synthetic keyboard or mouse event"),
        (#"CGEventCreateKeyboardEvent"#, "builds a synthetic key event"),
        (#"CGEventPost"#, "posts a synthetic event"),
        (#"\.post\(tap"#, "posts a synthetic event"),
        (#"postToPid"#, "posts a synthetic event to a process"),
        (#"CGEventTap"#, "installs an event tap"),
        (#"AXUIElement"#, "drives another application through Accessibility"),
        (#"AXIsProcessTrusted"#, "reads the Accessibility permission"),
        (#"kAX[A-Z]"#, "uses an Accessibility attribute or action"),
        (#"\.accessibility\b(?![A-Za-z(])"#, "names the Accessibility permission"),
        (#"PermissionKind"#, "looks at a privacy permission"),
        (#"NSAppleScript|OSAScript|NSUserAppleScriptTask|NSAppleEventDescriptor|AESendMessage"#, "sends Apple events"),
        (#"System Events"#, "scripts System Events"),
        (#"import\s+(ApplicationServices|Carbon|MonoPermissions|MonoWindows)"#, "imports a module that can do the above"),
        (#"NSApp\.sendAction\(\s*#selector\(NSText\.paste"#, "sends the paste action"),
        (#"NSRunningApplication[^\n]*\.activate\("#, "brings another application to the front"),
    ]

    @Test("no source file of Clipboard can post a key event, drive another application or read the Accessibility permission, unless the dedicated setting exists and is off by default")
    func noPasteCapabilityInSources() throws {
        let sources = Self.clipboardSources()
        // The scan is looking at the real files.
        #expect(sources.count >= 12, "found only \(sources.map(\.name))")
        for expected in ["Pasteboard.swift", "PasteboardReader.swift", "ClipboardService.swift", "ClipboardStore.swift", "ClipboardPane.swift"] {
            #expect(sources.contains { $0.name == expected }, "\(expected) was not scanned")
        }

        var found: [String] = []
        for (name, code) in sources {
            for (pattern, means) in Self.pasteCapabilities {
                let expression = try NSRegularExpression(pattern: pattern)
                if expression.firstMatch(in: code, range: NSRange(code.startIndex..., in: code)) != nil {
                    found.append("\(name): \(means) (/\(pattern)/)")
                }
            }
        }
        guard !found.isEmpty else { return }

        // The capability is there. It is acceptable only behind its own
        // preference, declared off by default.
        let settings = try #require(sources.first { $0.name == "ClipboardSettings.swift" }?.code)
        let declaration = try NSRegularExpression(
            pattern: #"PreferenceKey\(\s*""# + NSRegularExpression.escapedPattern(for: Self.requiredSettingKey) + #""\s*,\s*default:\s*false\s*\)"#
        )
        let isGated = declaration.firstMatch(in: settings, range: NSRange(settings.startIndex..., in: settings)) != nil
        #expect(isGated, """
        Clipboard gained what it takes to paste into another application, without the setting \
        "\(Self.requiredSettingKey)" (default: false) in ClipboardSettings: \(found)
        """)
    }

    @Test("the scan would see such a capability if it were written")
    func theScanIsNotBlind() throws {
        let samples = [
            "let event = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true)",
            "event?.post(tap: .cghidEventTap)",
            "guard AXIsProcessTrusted() else { return }",
            "let element = AXUIElementCreateSystemWide()",
            "AXUIElementPerformAction(element, kAXPressAction as CFString)",
            "if permissions.status(of: .accessibility).isGranted { paste() }",
            "if permissions.currentStatus(of: .accessibility) == .granted {",
            "func needs(_ kind: PermissionKind) {",
            "NSAppleScript(source: \"tell application \\\"System Events\\\" to keystroke \\\"v\\\" using command down\")",
            "import ApplicationServices",
            "import MonoPermissions",
            "NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)",
            "NSRunningApplication(processIdentifier: pid)?.activate(options: [])",
        ]
        for sample in samples {
            let seen = try Self.pasteCapabilities.contains { pattern, _ in
                try NSRegularExpression(pattern: pattern).firstMatch(in: sample, range: NSRange(sample.startIndex..., in: sample)) != nil
            }
            #expect(seen, "not recognised: \(sample)")
        }
        // And what Clipboard legitimately writes is not mistaken for one.
        let innocent = [
            ".accessibilityLabel(Text(\"Clipboard history\"))",
            ".accessibilityAction(named: \"Delete\") { delete() }",
            ".accessibilityElement(children: .combine)",
            "CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)",
            "guard let anyInput = CGEventType(rawValue: ~0) else { return 0 }",
            "NSWorkspace.shared.frontmostApplication",
            "NSApp.activate(ignoringOtherApps: true)",
        ]
        for sample in innocent {
            let seen = try Self.pasteCapabilities.contains { pattern, _ in
                try NSRegularExpression(pattern: pattern).firstMatch(in: sample, range: NSRange(sample.startIndex..., in: sample)) != nil
            }
            #expect(!seen, "an ordinary line is taken for a paste capability: \(sample)")
        }
    }

    @Test("the pasteboard protocol can read, and write to the pasteboard; nothing else")
    func pasteboardProtocolSurface() throws {
        let code = try #require(Self.clipboardSources().first { $0.name == "Pasteboard.swift" }?.code)
        let start = try #require(code.range(of: "public protocol PasteboardAccessing"))
        let body = code[start.upperBound...]
        let end = try #require(body.range(of: "\n}"))
        let requirements = body[..<end.lowerBound].split(separator: "\n").compactMap { line -> String? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            for keyword in ["func ", "var "] {
                guard let range = trimmed.range(of: keyword) else { continue }
                return String(trimmed[range.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "_" })
            }
            return nil
        }
        // A new requirement (say `paste()`, `sendKeystroke()`) must be added
        // here on purpose, by someone who has read D19.
        #expect(Set(requirements) == ["changeCount", "access", "types", "string", "data", "fileURLs", "write"], "\(requirements)")
    }

    @Test("the package gives Clipboard no access to the permission, window or shortcut modules")
    func packageDependencies() throws {
        let manifest = try String(contentsOf: Self.root.appendingPathComponent("Package.swift"), encoding: .utf8)
        let line = try #require(manifest.split(separator: "\n").first { $0.contains(".target(name: \"MonoClipboard\"") })
        for module in ["MonoPermissions", "MonoWindows", "MonoShortcuts", "MonoCommand", "MonoIsland", "MonoApp"] {
            #expect(!line.contains(module), "MonoClipboard depends on \(module)")
        }
        #expect(line.contains("MonoCore") && line.contains("MonoStorage"))
    }

    // MARK: Behaviour

    /// Says every permission is granted, and remembers who asked.
    final class GrantingPermissions: PermissionProviding {
        private(set) var queries: [String] = []

        func status(of kind: PermissionKind) -> PermissionStatus {
            queries.append("status(\(kind.rawValue))")
            return .granted
        }

        func request(_ kind: PermissionKind) async -> PermissionStatus {
            queries.append("request(\(kind.rawValue))")
            return .granted
        }

        func currentStatus(of kind: PermissionKind) -> PermissionStatus {
            queries.append("currentStatus(\(kind.rawValue))")
            return .granted
        }
    }

    @Test("with Accessibility granted, Clipboard behaves exactly as without: it never looks at the permission, and re-using an item is one write to the pasteboard")
    func accessibilityGrantChangesNothing() async throws {
        let harness = ClipboardHarness()
        let permissions = GrantingPermissions()
        let module = harness.makeModule()
        let context = ModuleContext(
            moduleID: .clipboard, preferences: harness.preferences, permissions: permissions,
            shortcuts: harness.shortcuts, events: harness.events, activities: harness.activities,
            actions: harness.actions, scope: harness.scope
        )
        try await module.start(context: context)
        harness.module = module

        await harness.userCopies("first")
        await harness.userCopies("second")
        harness.handle.showPanel()
        let item = try #require(await harness.items().last)
        let changesBefore = harness.pasteboard.changeCount
        #expect(await harness.handle.copy(item))

        // The whole effect on the outside world: the pasteboard changed once,
        // with the item's content, marked as MONO's own write.
        #expect(harness.pasteboard.writes.count == 1)
        #expect(harness.pasteboard.writes.last?.body == .text("first"))
        #expect(harness.pasteboard.changeCount == changesBefore + 1)
        #expect(harness.pasteboard.types().contains(PasteboardTypeName.monoOwnWrite))

        // Through the panel as well: choosing an item copies it, closes the
        // panel, and does nothing more.
        let panelModel = try #require(harness.panels.first?.model)
        panelModel.reload()
        await harness.drain()
        harness.handle.hidePanel()
        await harness.stop()

        #expect(permissions.queries.isEmpty, "Clipboard asked about a permission: \(permissions.queries)")
    }

    @Test("Clipboard exposes five actions and one shortcut, none of which pastes")
    func actionsAndShortcuts() async throws {
        let harness = ClipboardHarness()
        try await harness.start()
        #expect(Set(harness.actions.actions.map(\.id)) == [
            "clipboard.showHistory", "clipboard.togglePause", "clipboard.pause", "clipboard.resume", "clipboard.clear",
        ])
        #expect(harness.shortcuts.registered.keys.map(\.rawValue) == ["clipboard.showHistory"])
        for action in harness.actions.actions {
            #expect(!action.title.lowercased().contains("paste"), "\(action.id)")
        }
        await harness.stop()
        // No setting promises it either.
        #expect(!harness.preferences.allKeys().contains { $0.lowercased().contains("paste") })
    }
}

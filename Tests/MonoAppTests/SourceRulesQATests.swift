// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

// QA, iteration 03, wave 2: rules of the product that are properties of the
// source tree, checked by reading every Swift file under `Sources/`.
//
// These tests are how a rule keeps holding after the people who wrote it
// have moved on: the day somebody adds a way to evaluate typed text, to post
// a key press or to read a window's title, one of them fails and names the
// file. Comments are removed before scanning, so a file may still *say*
// what it does not do.
//
// Evidence class: real, in the sense that it is the actual source that is
// read; it proves the absence of a call, not the behaviour of the system.

struct SourceFile {
    /// Relative to the repository: `Sources/MonoWindows/AXWindowSystem.swift`.
    let path: String
    /// The file without its comments.
    let code: String

    var name: String { (path as NSString).lastPathComponent }
    var target: String { path.split(separator: "/").dropFirst().first.map(String.init) ?? "" }

    func count(of token: String) -> Int { code.components(separatedBy: token).count - 1 }
}

enum SourceTree {
    static let root: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Every Swift file under `Sources/`, comments removed.
    static let files: [SourceFile] = {
        let sources = root.appendingPathComponent("Sources", isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil) else { return [] }
        var found: [SourceFile] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let relative = String(url.path.dropFirst(root.path.count + 1))
            found.append(SourceFile(path: relative, code: withoutComments(text)))
        }
        return found.sorted { $0.path < $1.path }
    }()

    /// Removes `//` comments (to the end of the line) and `/* */` blocks.
    /// A `//` that follows a colon is part of a URL in a string (`mono://`)
    /// and is kept.
    static func withoutComments(_ text: String) -> String {
        var result = ""
        var inBlock = false
        for line in text.components(separatedBy: "\n") {
            var kept = ""
            let characters = Array(line)
            var index = 0
            while index < characters.count {
                let character = characters[index]
                let next: Character? = index + 1 < characters.count ? characters[index + 1] : nil
                if inBlock {
                    if character == "*", next == "/" {
                        inBlock = false
                        index += 1
                    }
                } else if character == "/", next == "*" {
                    inBlock = true
                    index += 1
                } else if character == "/", next == "/", index == 0 || characters[index - 1] != ":" {
                    break
                } else {
                    kept.append(character)
                }
                index += 1
            }
            result += kept + "\n"
        }
        return result
    }

    static func files(inTarget target: String) -> [SourceFile] { files.filter { $0.target == target } }

    /// Files whose code contains `token`, as "path (count)".
    static func occurrences(of token: String, in files: [SourceFile] = SourceTree.files) -> [String] {
        files.compactMap { file in
            let count = file.count(of: token)
            return count > 0 ? "\(file.path) (\(count))" : nil
        }
    }
}

@Suite("QA · source rules: the comment remover")
struct SourceScannerQATests {
    @Test("the tree is found and is the real one")
    func treeIsFound() {
        #expect(SourceTree.files.count > 80)
        for target in ["MonoApp", "MonoCore", "MonoCommand", "MonoWindows", "MonoClipboard", "MonoIsland", "MonoPermissions"] {
            #expect(!SourceTree.files(inTarget: target).isEmpty, "\(target)")
        }
    }

    @Test("comments go, code and URLs stay")
    func comments() {
        let text = """
        let a = 1 // NSExpression in a comment
        /// CGEvent in a doc comment
        let url = "mono://action/x" // trailing
        /* block
           AXUIElementPerformAction */ let b = 2
        let c = "https://example.com"
        """
        let code = SourceTree.withoutComments(text)
        #expect(!code.contains("NSExpression") && !code.contains("CGEvent") && !code.contains("PerformAction"))
        #expect(code.contains("let a = 1") && code.contains("let b = 2"))
        #expect(code.contains("\"mono://action/x\"") && code.contains("\"https://example.com\""))
        #expect(!code.contains("trailing"))
    }

    @Test("the scan sees a forbidden call when one is written")
    func scanSeesWhatItLooksFor() {
        let planted = SourceFile(path: "Sources/MonoCommand/Planted.swift", code: SourceTree.withoutComments("""
        let value = NSExpression(format: text).expressionValue(with: nil, context: nil)
        let event = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: true)
        """))
        #expect(SourceTree.occurrences(of: "NSExpression", in: [planted]) == ["Sources/MonoCommand/Planted.swift (1)"])
        #expect(SourceTree.occurrences(of: "CGEvent(", in: [planted]).count == 1)
    }
}

@Suite("QA · source rules: typed text is data, never code")
struct NoEvaluationQATests {
    /// Ways to evaluate a string, run a script or start a program.
    static let forbidden = [
        "NSExpression", "JavaScriptCore", "JSContext", "JSValue", "NSAppleScript", "OSAScript", "OSAKit",
        "NSUserScriptTask", "NSUserAppleScriptTask", "NSUserUnixTask", "NSUserAutomatorTask",
        "dlopen(", "dlsym(", "popen(", "posix_spawn", "execv", "execl(", "fork()", "NSTask",
        "NSClassFromString", "NSSelectorFromString", "perform(Selector", "performSelector",
        "WKWebView", "evaluateJavaScript", "NSPredicate(format: query", "NSPredicate(format: text",
    ]

    @Test("nothing in MONO evaluates text, runs a script or loads code", arguments: forbidden)
    func nothingEvaluates(token: String) {
        #expect(SourceTree.occurrences(of: token) == [], "\(token)")
    }

    @Test("no bare call to system(), and one subprocess in the whole application: the relaunch")
    func oneSubprocess() throws {
        // `.system(size:)` is a font and `case system(code:)` an enumeration: neither is libc's.
        let bareSystemCall = try NSRegularExpression(pattern: #"(?<![.\w])(?<!case )system\("#)
        for file in SourceTree.files {
            let range = NSRange(file.code.startIndex..., in: file.code)
            #expect(bareSystemCall.firstMatch(in: file.code, range: range) == nil, "\(file.path)")
        }
        #expect(SourceTree.occurrences(of: "Process()") == ["Sources/MonoApp/AppController.swift (1)"])

        // What that one subprocess runs is fixed: a wait for MONO's own
        // process identifier, then `open` on MONO's own bundle, passed as an
        // argument ("$0"), not spliced into the script.
        let controller = try #require(SourceTree.files.first { $0.name == "AppController.swift" })
        let launch = try #require(controller.code.components(separatedBy: "\n").first { $0.contains("process.arguments") })
        #expect(launch.contains(#"/usr/bin/open \"$0\""#))
        #expect(launch.contains("ProcessInfo.processInfo.processIdentifier"))
        let interpolations = launch.components(separatedBy: "\\(").count - 1
        #expect(interpolations == 1, "only the process identifier is interpolated into the script")

        // Relaunching is not something a palette, an action or a URL can ask for.
        for file in SourceTree.files where ["MonoCommand", "MonoWindows", "MonoClipboard", "MonoIsland", "MonoCore"].contains(file.target) {
            #expect(!file.code.contains("relaunch"), "\(file.path)")
        }
        let services = try #require(SourceTree.files.first { $0.name == "AppServices.swift" })
        #expect(!services.code.contains("relaunch("), "no registered action relaunches MONO")
    }

    @Test("the calculator and the ranker import Foundation and nothing else")
    func pureFiles() throws {
        for name in ["Calculator.swift", "CommandRanker.swift"] {
            let file = try #require(SourceTree.files.first { $0.name == name })
            let imports = file.code.components(separatedBy: "\n").filter { $0.hasPrefix("import ") }
            #expect(imports == ["import Foundation"], "\(name)")
        }
    }
}

@Suite("QA · source rules: no synthetic input, no private window API, anywhere in MONO")
struct NoSyntheticInputQATests {
    /// Every way to press a key, click, drive or observe another
    /// application that the Accessibility permission would make possible.
    /// With none of them in the tree, no module can paste, type or click,
    /// whatever permission MONO holds: this is what keeps the permission
    /// granted for Windows from benefiting Clipboard (decision D19).
    static let forbidden = [
        "CGEvent(", "CGEvent.", "CGEventPost", "CGEventCreate", "CGEventTap", "tapCreate(", ".post(tap",
        "CGEventSourceCreate", "CGPostKeyboardEvent", "CGPostMouseEvent", "CGWarpMouseCursorPosition",
        "AXUIElementPerformAction", "AXUIElementPostKeyboardEvent", "AXUIElementCopyActionNames",
        "AXUIElementCopyElementAtPosition", "AXUIElementCreateSystemWide", "AXUIElementCopyParameterizedAttributeValue",
        "AXObserver", "_AXUIElement", "AXEnhancedUserInterface", "AXManualAccessibility",
        "kAXRaiseAction", "kAXPressAction", "kAXFrontmostAttribute", "kAXFocusedAttribute", "kAXMainAttribute",
        "CGSMainConnection", "CGSConnection", "SLSMainConnection", "CGSSetWindow", "CGSMoveWindow",
        "IOHIDPostEvent", "IOHIDRequestAccess", "CGRequestPostEventAccess", "CGPreflightPostEventAccess",
        "CGRequestListenEventAccess",
        "System Events", "tell application",
        "CGWindowListCreateImage", "CGDisplayCreateImage",
        "kCGWindowName", "kCGWindowOwnerName",
        "NSWorkspace.shared.launchApplication", "MediaRemote", "dlopen",
    ]

    @Test("none of these calls exists in any target", arguments: forbidden)
    func absent(token: String) {
        #expect(SourceTree.occurrences(of: token) == [], "\(token)")
    }

    @Test("the only global event monitor watches pointer buttons for the Island, and no monitor of any kind sees keys outside MONO")
    func globalMonitors() throws {
        #expect(SourceTree.occurrences(of: "addGlobalMonitorForEvents") == ["Sources/MonoIsland/IslandEscape.swift (1)"])
        let file = try #require(SourceTree.files.first { $0.name == "IslandEscape.swift" })
        let lines = file.code.components(separatedBy: "\n")
        let index = try #require(lines.firstIndex { $0.contains("addGlobalMonitorForEvents") })
        #expect(lines[index].contains("matching: buttons"))
        // What `buttons` is: pointer buttons, no key.
        let definition = try #require(lines[..<index].last { $0.contains("let buttons") })
        #expect(definition.contains("MouseDown"))
        for key in ["keyDown", "keyUp", "flagsChanged"] { #expect(!definition.contains(key)) }
    }

    @Test("Apple events are built in one file, for the two players, and nowhere else")
    func appleEvents() {
        for token in ["NSAppleEventDescriptor", "AEDeterminePermissionToAutomateTarget", "AESendMessage", "sendEvent(options"] {
            let where_ = SourceTree.occurrences(of: token).map { $0.components(separatedBy: " (")[0] }
            #expect(where_.allSatisfy { $0 == "Sources/MonoIsland/Widgets/NowPlayingAutomation.swift" }, "\(token): \(where_)")
        }
    }
}

/// Until iteration 04 no file could name ScreenCaptureKit at all. Decision D34
/// lets Creative take still images on the user's command: the rule is now that
/// one file reads the screen, that it cannot record, and that the permission
/// is asked in one place.
@Suite("QA · source rules: the screen is read by one file, one still image at a time")
struct ScreenReadingConfinementQATests {
    private static let captureFile = "Sources/MonoCreative/ScreenCaptureKitSource.swift"
    private static let permissionFile = "Sources/MonoPermissions/PermissionCenter.swift"

    @Test("ScreenCaptureKit is used by ScreenCaptureKitSource.swift and by nothing else", arguments: [
        "import ScreenCaptureKit", "SCShareableContent", "SCScreenshotManager", "SCContentFilter", "SCStreamConfiguration",
    ])
    func oneFile(token: String) {
        #expect(SourceTree.files.filter { $0.code.contains(token) }.map(\.path) == [Self.captureFile])
    }

    @Test("nothing records: no stream, no recording output, no audio", arguments: [
        "SCStream(", "startCapture", "addStreamOutput", "SCRecordingOutput", "SCStreamOutput", "SCStreamDelegate",
        "capturesAudio", "captureMicrophone", "SCContentSharingPicker",
    ])
    func noRecording(token: String) {
        #expect(SourceTree.occurrences(of: token) == [], "\(token)")
    }

    @Test("the permission is asked in PermissionCenter.swift, once; every read of the screen checks it first")
    func permission() throws {
        #expect(SourceTree.occurrences(of: "CGRequestScreenCaptureAccess") == ["\(Self.permissionFile) (1)"])
        let file = try #require(SourceTree.files.first { $0.path == Self.captureFile })
        // `SCShareableContent` prompts by itself without the permission: one
        // call site, right after the check.
        #expect(file.count(of: "SCShareableContent.") == 1)
        let check = try #require(file.code.range(of: "guard CGPreflightScreenCaptureAccess()"))
        let call = try #require(file.code.range(of: "SCShareableContent."))
        #expect(check.upperBound < call.lowerBound)
    }

    @Test("Creative writes to the pasteboard and cannot read it; it logs in one place")
    func creativeBoundaries() {
        let files = SourceTree.files(inTarget: "MonoCreative")
        #expect(!files.isEmpty)
        for reader in ["string(forType", "data(forType", "readObjects", "pasteboardItems", "propertyList(forType", "changeCount", "canReadObject", "availableType"] {
            #expect(SourceTree.occurrences(of: reader, in: files) == [], "\(reader)")
        }
        for token in ["print(", "debugPrint(", "NSLog(", "dump(", "os_log("] {
            #expect(SourceTree.occurrences(of: token, in: files) == [], "\(token)")
        }
        #expect(files.reduce(0) { $0 + $1.count(of: "MonoLog.") } == 1)
        #expect(SourceTree.occurrences(of: "environment.log(", in: files) == ["Sources/MonoCreative/CreativeService.swift (1)"])
        for other in ["MonoIsland", "MonoClipboard", "MonoCommand", "MonoWindows", "MonoShelf", "MonoMonitor", "MonoApp"] {
            #expect(SourceTree.occurrences(of: "import \(other)", in: files) == [], "\(other)")
        }
    }
}

@Suite("QA · source rules: the Accessibility API is one file, and reads no content")
struct AccessibilityConfinementQATests {
    private static let axFile = "Sources/MonoWindows/AXWindowSystem.swift"
    /// Reads where the menus are, for the resting Island (decision D55).
    private static let menusFile = "Sources/MonoWindows/MenuBarMenus.swift"
    private static let permissionFile = "Sources/MonoPermissions/PermissionCenter.swift"

    @Test("AXUIElement is used by the two files of MonoWindows and by nothing else")
    func oneFile() {
        let users = SourceTree.files.filter { $0.code.contains("AXUIElement") || $0.code.contains("AXValue") }.map(\.path)
        #expect(users.sorted() == [Self.axFile, Self.menusFile])
        let importers = SourceTree.files.filter { $0.code.contains("import ApplicationServices") }.map(\.path).sorted()
        #expect(importers == [Self.axFile, Self.menusFile, Self.permissionFile].sorted())
    }

    @Test("the permission is read and asked in PermissionCenter.swift and nowhere else; the prompt has one call site")
    func permissionCalls() throws {
        let readers = SourceTree.files.filter { $0.code.contains("AXIsProcessTrusted") }.map(\.path)
        #expect(readers == [Self.permissionFile])
        let file = try #require(SourceTree.files.first { $0.path == Self.permissionFile })
        #expect(file.count(of: "AXIsProcessTrustedWithOptions(") == 1)
        #expect(file.count(of: "AXIsProcessTrusted()") == 1)
        // Neither Clipboard nor Command nor the Island can even name the permission's API.
        for target in ["MonoClipboard", "MonoCommand", "MonoIsland", "MonoCore", "MonoStorage", "MonoShortcuts", "MonoDesignSystem"] {
            for file in SourceTree.files(inTarget: target) {
                #expect(!file.code.contains("AXIsProcess") && !file.code.contains("kAX"), "\(file.path)")
            }
        }
    }

    @Test("the attributes MONO reads and writes are exactly the ones docs/windows.md lists")
    func attributes() throws {
        let file = try #require(SourceTree.files.first { $0.path == Self.axFile })
        let pattern = try NSRegularExpression(pattern: #"\bkAX[A-Za-z]+\b"#)
        let range = NSRange(file.code.startIndex..., in: file.code)
        let used = Set(pattern.matches(in: file.code, range: range).compactMap { Range($0.range, in: file.code).map { String(file.code[$0]) } })
        #expect(used == [
            // Read.
            "kAXFocusedWindowAttribute", "kAXMainWindowAttribute", "kAXWindowsAttribute",
            "kAXRoleAttribute", "kAXSubroleAttribute", "kAXMinimizedAttribute",
            // Read and written.
            "kAXPositionAttribute", "kAXSizeAttribute",
            // Values compared with, never sent.
            "kAXWindowRole", "kAXStandardWindowSubrole", "kAXDialogSubrole", "kAXFloatingWindowSubrole",
            "kAXSystemDialogSubrole", "kAXSystemFloatingWindowSubrole",
        ])
        // Attribute names written as strings: the one the SDK has no constant for.
        let literal = try NSRegularExpression(pattern: #""AX[A-Za-z]+""#)
        let literals = Set(literal.matches(in: file.code, range: range).compactMap { Range($0.range, in: file.code).map { String(file.code[$0]) } })
        #expect(literals == ["\"AXFullScreen\""])
        // No other file names an attribute, by constant or by string.
        for other in SourceTree.files where ![Self.axFile, Self.menusFile, Self.permissionFile].contains(other.path) {
            let otherRange = NSRange(other.code.startIndex..., in: other.code)
            #expect(pattern.firstMatch(in: other.code, range: otherRange) == nil, "\(other.path)")
        }
        let permission = try #require(SourceTree.files.first { $0.path == Self.permissionFile })
        #expect(!permission.code.contains("kAX"), "the prompt key is spelled out there, and tested against the SDK's")
    }

    @Test("the menu reader goes to the titles, reads a position and a size, and can neither write, ask nor name a menu")
    func menus() throws {
        let file = try #require(SourceTree.files.first { $0.path == Self.menusFile })
        let pattern = try NSRegularExpression(pattern: #"\bkAX[A-Za-z]+\b"#)
        let range = NSRange(file.code.startIndex..., in: file.code)
        let used = Set(pattern.matches(in: file.code, range: range).compactMap { Range($0.range, in: file.code).map { String(file.code[$0]) } })
        #expect(used == ["kAXMenuBarAttribute", "kAXChildrenAttribute", "kAXPositionAttribute", "kAXSizeAttribute"])
        for forbidden in ["SetAttributeValue", "AXIsProcess", "request(", "\"AX", "Logger", "MonoLog"] {
            #expect(!file.code.contains(forbidden), "\(forbidden)")
        }
    }

    @Test("two things are written to another application: a position and a size")
    func writes() throws {
        let file = try #require(SourceTree.files.first { $0.path == Self.axFile })
        #expect(file.count(of: "AXUIElementSetAttributeValue(") == 1)
        let lines = file.code.components(separatedBy: "\n")
        let setters = lines.filter { $0.contains("try set(") }
        #expect(setters.count == 2)
        #expect(setters.contains { $0.contains("kAXPositionAttribute") } && setters.contains { $0.contains("kAXSizeAttribute") })
        #expect(file.count(of: "AXUIElementSetMessagingTimeout(") == 2, "on the application element and on every window element kept")
    }

    /// Windows reads who owns the window in front; the Island reads where the
    /// status items are, to stay clear of them. Neither reads a name or a title.
    @Test("the window list of the system is read for the keys each file needs, never a name or a title", arguments: [
        (axFile, ["kCGWindowLayer", "kCGWindowOwnerPID"]),
        ("Sources/MonoIsland/IslandGeometry.swift", ["kCGWindowLayer", "kCGWindowBounds"]),
    ])
    func windowList(path: String, expected: [String]) throws {
        #expect(Set(SourceTree.occurrences(of: "CGWindowListCopyWindowInfo"))
            == ["\(Self.axFile) (1)", "Sources/MonoIsland/IslandGeometry.swift (1)"])
        let file = try #require(SourceTree.files.first { $0.path == path })
        let pattern = try NSRegularExpression(pattern: #"\bkCGWindow[A-Za-z]+\b"#)
        let range = NSRange(file.code.startIndex..., in: file.code)
        let keys = Set(pattern.matches(in: file.code, range: range).compactMap { Range($0.range, in: file.code).map { String(file.code[$0]) } })
        #expect(keys == Set(expected))
    }
}

@Suite("QA · source rules: panels are measured in one place")
struct PanelMeasuringQATests {
    /// Asked after `sizingOptions` is emptied, `fittingSize` answers zero and
    /// the panel opens one point wide. It happened in Windows, Monitor and
    /// Creative: only `MonoPanelHosting` may ask, in the right order.
    @Test("no controller asks a hosting view for its size by itself")
    func oneMeasure() {
        let both = SourceTree.files
            .filter { $0.code.contains(".fittingSize") && $0.code.contains("sizingOptions = []") }.map(\.path)
        #expect(both == ["Sources/MonoDesignSystem/PanelHosting.swift"])
    }
}

@Suite("QA · source rules: who may see what")
struct ModuleBoundaryQATests {
    @Test("no feature imports another feature; the adapters between them import no Clipboard")
    func imports() throws {
        let features = ["MonoIsland", "MonoClipboard", "MonoCommand", "MonoWindows", "MonoMonitor", "MonoShelf", "MonoCreative"]
        for feature in features {
            for file in SourceTree.files(inTarget: feature) {
                for other in features where other != feature {
                    #expect(!file.code.contains("import \(other)"), "\(file.path) imports \(other)")
                }
                #expect(!file.code.contains("import MonoApp"), "\(file.path)")
            }
        }
        let adapters = try #require(SourceTree.files.first { $0.name == "ModuleAdapters.swift" })
        #expect(!adapters.code.contains("import MonoClipboard"))
        #expect(!adapters.code.contains("NSPasteboard"))
    }

    @Test("Windows never touches a pasteboard; Command writes to it in one place and cannot read it")
    func pasteboards() {
        for file in SourceTree.files(inTarget: "MonoWindows") {
            #expect(!file.code.contains("NSPasteboard") && !file.code.contains("Pasteboard"), "\(file.path)")
        }
        let command = SourceTree.files(inTarget: "MonoCommand")
        #expect(SourceTree.occurrences(of: "NSPasteboard", in: command) == ["Sources/MonoCommand/CommandSystem.swift (1)"])
        for reader in ["string(forType", "data(forType", "readObjects", "pasteboardItems", "propertyList(forType", "changeCount", "canReadObject", "availableType"] {
            #expect(SourceTree.occurrences(of: reader, in: command) == [], "\(reader)")
        }
    }

    @Test("outside Clipboard's own files, nothing reads the clipboard history")
    func clipboardHistoryStaysHome() {
        // The calls that return recorded items or put one back on the pasteboard.
        let readers = ["recentItems(", "ClipboardStore(", ".items(matching", "clipboard.copy(", "ClipboardItem"]
        let allowed: (SourceFile) -> Bool = { file in
            file.target == "MonoClipboard" || file.target == "MonoSnapshots" || file.target == "MonoClipboardBench"
                || (file.target == "MonoApp" && file.name.hasPrefix("Clipboard"))
        }
        for file in SourceTree.files where !allowed(file) {
            for reader in readers {
                #expect(!file.code.contains(reader), "\(file.path) uses \(reader)")
            }
        }
    }

    /// Until iteration 04 no file could name a networking API. The owner opened
    /// the network on 2026-12-24, through one shared service (D42).
    private static let transport = "Sources/MonoNetwork/URLSessionTransport.swift"

    /// The one exception: Sparkle carries its own exchanges (D47). It is seen
    /// by one module, whose engine touches the request of a download only to
    /// take rights away from it. `ConnectedCatalog.updates` declares them.
    private static let sparkle = "Sources/MonoUpdates/SparkleEngine.swift"
    /// Asks macOS about the connection, and opens none.
    private static let connectionState = "Sources/MonoNetwork/ConnectionState.swift"

    @Test("one file opens connections, Sparkle is the one exception, and nothing else can")
    func oneWayOut() {
        for token in ["URLSession(", "URLSessionConfiguration"] {
            #expect(SourceTree.files.filter { $0.code.contains(token) }.map(\.path) == [Self.transport], "\(token)")
        }
        #expect(Set(SourceTree.files.filter { $0.code.contains("URLRequest") }.map(\.path)) == [Self.transport, Self.sparkle])
        #expect(SourceTree.files.filter { $0.code.contains("import Network\n") }.map(\.path) == [Self.connectionState])
        for token in [
            "NWConnection", "NWListener", "NWBrowser", "CFSocket", "NSURLConnection", "CFHTTP", "getaddrinfo", "WKWebView",
            "URLSession.shared", "Data(contentsOf: URL(string", "uploadTask", "httpBody", "webSocketTask",
        ] {
            #expect(SourceTree.occurrences(of: token) == [], "\(token)")
        }
    }

    @Test("only MonoUpdates sees Sparkle, and uses neither its windows nor its schedule")
    func sparkleStaysHome() {
        let users = SourceTree.files.filter { $0.code.contains("import Sparkle") }
        #expect(!users.isEmpty && users.allSatisfy { $0.target == "MonoUpdates" })
        for token in [
            "SPUStandardUpdaterController", "SPUStandardUserDriver", "checkForUpdatesInBackground", "setFeedURL",
            "automaticallyChecksForUpdates = true", "automaticallyDownloadsUpdates = true", "sendsSystemProfile = true",
        ] { #expect(SourceTree.occurrences(of: token) == [], "\(token)") }
    }

    @Test("no feature sees the transport: they ask through MonoCore")
    func featuresAsk() {
        for file in SourceTree.files where file.code.contains("import MonoNetwork") {
            #expect(file.path.hasPrefix("Sources/MonoApp/"), "\(file.path)")
        }
    }
}

@Suite("QA · source rules: logs of Command, Windows and the wiring")
struct LogRulesQATests {
    /// Words that would mean user content inside a log line's interpolation.
    private static let content = try! NSRegularExpression(
        pattern: #"\b(query|title|text|path|url|absoluteString|bundleID|bundleIdentifier|localizedName|profileName|preview|name|content|filename|origin|frontmost)\b"#,
        options: [.caseInsensitive]
    )

    /// The expressions interpolated into the string literals of `line`.
    private func interpolations(in line: String) -> [String] {
        var found: [String] = []
        let characters = Array(line)
        var index = 0
        while index + 1 < characters.count {
            if characters[index] == "\\", characters[index + 1] == "(" {
                var depth = 1
                var end = index + 2
                var expression = ""
                while end < characters.count, depth > 0 {
                    if characters[end] == "(" { depth += 1 }
                    if characters[end] == ")" { depth -= 1 }
                    if depth > 0 { expression.append(characters[end]) }
                    end += 1
                }
                found.append(expression)
                index = end
            } else {
                index += 1
            }
        }
        return found
    }

    private func names(content expression: String) -> Bool {
        let range = NSRange(expression.startIndex..., in: expression)
        return Self.content.firstMatch(in: expression, range: range) != nil
    }

    @Test("Command and Windows never print, and each writes to the system log in exactly one place")
    func oneLoggingCallEach() {
        for target in ["MonoCommand", "MonoWindows"] {
            let files = SourceTree.files(inTarget: target)
            for token in ["print(", "debugPrint(", "NSLog(", "dump(", "os_log(", "Logger("] {
                #expect(SourceTree.occurrences(of: token, in: files) == [], "\(target): \(token)")
            }
            let calls = files.reduce(0) { $0 + $1.count(of: "MonoLog.") }
            #expect(calls == 1, "\(target) has \(calls) logging calls: each new one must be reviewed for what it carries")
        }
    }

    @Test("what Windows hands to its log is a fixed token, an error code or a count")
    func windowsLogLines() throws {
        let files = SourceTree.files(inTarget: "MonoWindows")
        var lines: [String] = []
        for file in files {
            lines += file.code.components(separatedBy: "\n").filter { $0.contains("environment.log(") || $0.contains("MonoLog.") }
        }
        #expect(lines.count == 3, "two messages of the service and the one call that writes them")
        for line in lines {
            for expression in interpolations(in: line) {
                let allowed = ["Self.code(for: issue)", "report.placedCount", "report.constrainedCount", "report.failedCount", "message, privacy: .public"]
                #expect(allowed.contains(expression), "\(expression) in: \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        // The tokens themselves are fixed words and numbers.
        let service = try #require(files.first { $0.name == "WindowsService.swift" })
        #expect(service.code.contains(#"case .system(let code): "ax-error \(code)""#))
    }

    @Test("no log line of the application shell interpolates a query, a title, a path, a name or a URL")
    func shellLogLines() {
        var checked = 0
        for file in SourceTree.files(inTarget: "MonoApp") {
            for line in file.code.components(separatedBy: "\n") where line.contains("MonoLog.") {
                checked += 1
                for expression in interpolations(in: line) where names(content: expression) {
                    // Reviewed exceptions: values that are not user content.
                    let reviewed = [
                        "command.logDescription, privacy: .public",   // the parsed command, never the URL's text
                        "result.logDescription, privacy: .public",    // the kind of result, no message
                    ]
                    #expect(reviewed.contains(expression), "\(file.path): \(expression)")
                }
            }
        }
        #expect(checked >= 8, "the scan found the shell's log lines")
    }

    @Test("what a mono:// command and an action's result say of themselves in a log is a command and a kind")
    func descriptionsAreFixed() throws {
        let controller = try #require(SourceTree.files.first { $0.name == "AppController.swift" })
        let lines = controller.code.components(separatedBy: "\n")
        // `logDescription` of a command interpolates identifiers that the
        // parser validated (letters, digits, dots), a section, a module or a
        // count: never `url`.
        // The last one in the file is the command's (the first is the result's).
        let start = try #require(lines.lastIndex { $0.contains("var logDescription: String") })
        let commandDescription = lines[start...].prefix(16).joined(separator: "\n")
        #expect(commandDescription.contains("case .windowsDiagnostics"), "this is the command's description")
        #expect(!commandDescription.contains("url") && !commandDescription.contains("absoluteString"))
        // An unknown command is logged without a word of it.
        #expect(controller.code.contains(#"MonoLog.app.notice("ignored an unknown mono:// command")"#))
    }
}

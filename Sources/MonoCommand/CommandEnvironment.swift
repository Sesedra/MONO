// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCore
import MonoDesignSystem

// Everything Command takes from the outside world sits behind one of the
// protocols below. The shipping implementations are in
// `ApplicationCatalog.swift`, `FileSearch.swift` and `CommandSystem.swift`;
// tests and snapshots use fakes.

// MARK: - Applications

/// An installed application, as the palette needs it.
public struct CommandApplication: Equatable, Sendable, Identifiable {
    /// The bundle identifier, or the path for the rare bundle without one.
    public let id: String
    /// The name the Finder shows, in the user's language.
    public let name: String
    /// Other names worth matching: the file name, `CFBundleName`.
    public let alternateNames: [String]
    public let path: String

    public init(id: String, name: String, alternateNames: [String] = [], path: String) {
        self.id = id
        self.name = name
        self.alternateNames = alternateNames
        self.path = path
    }
}

/// The list of installed applications.
@MainActor
public protocol ApplicationCatalogProviding: AnyObject {
    /// The current list, sorted by name. Empty until the first refresh.
    var applications: [CommandApplication] { get }
    /// Lists the applications again if something was installed or removed
    /// since the last listing (always when `force` is true). Returns `true`
    /// when `applications` changed.
    @discardableResult
    func refreshIfNeeded(force: Bool) async -> Bool
    /// Forgets the list. The next refresh lists from scratch.
    func reset()
}

// MARK: - Files

public enum CommandFileScope: String, CaseIterable, Sendable, PreferenceValue {
    /// The user's home folder, as far as the system index covers it.
    case home
    /// Desktop, Documents and Downloads only.
    case commonFolders
}

public struct FileSearchRequest: Equatable, Sendable {
    public var text: String
    public var scope: CommandFileScope
    /// The most files the caller will use.
    public var limit: Int
    /// After this many seconds the search stops and answers with what it has.
    public var timeBudget: TimeInterval

    public init(text: String, scope: CommandFileScope, limit: Int, timeBudget: TimeInterval) {
        self.text = text
        self.scope = scope
        self.limit = limit
        self.timeBudget = timeBudget
    }
}

/// A file found by name. Everything here comes from the system index: the
/// file itself is never opened or read.
public struct CommandFileHit: Equatable, Sendable, Identifiable {
    public let path: String
    public let name: String
    /// "PDF document", in the user's language, when the index knows it.
    public let kind: String?
    public let isFolder: Bool
    /// Opening this file with its default application would run it: a
    /// `.command` file, a shell script, a Unix executable, an Automator
    /// workflow, a Java archive, a Terminal settings file, an internet
    /// location. Return on such a result shows it in the Finder instead of
    /// opening it: the palette never runs a file (QA3-63).
    public let runsWhenOpened: Bool

    public var id: String { path }

    /// - Parameter contentTypeTree: the type identifiers the system index
    ///   reports for the file. Empty when unknown: the name's extension
    ///   decides then.
    public init(path: String, name: String, kind: String? = nil, isFolder: Bool = false, contentTypeTree: [String] = []) {
        self.path = path
        self.name = name
        self.kind = kind
        self.isFolder = isFolder
        runsWhenOpened = !isFolder && CommandFileKind.runsWhenOpened(path: path, contentTypeTree: contentTypeTree)
    }
}

/// Which files run when they are opened. Pure: reads a name and a list of
/// type identifiers, never the file.
public enum CommandFileKind {
    /// Type identifiers whose default handling is to execute the file or to
    /// hand its content to something that acts on it.
    static let runningTypes: Set<String> = [
        "public.executable", "public.unix-executable", "public.shell-script",
        "com.apple.terminal.shell-script", "com.apple.terminal.settings",
        "com.apple.automator-workflow", "com.apple.automator-action",
        "com.sun.java-archive", "com.apple.internet-location", "com.apple.web-internet-location",
        "com.microsoft.internet-shortcut",
    ]
    /// Applications are executables too; launching one is what opening it
    /// means, and macOS applies its own checks to it.
    static let applicationTypes: Set<String> = ["com.apple.application", "com.apple.application-bundle"]
    /// For a file whose type the index did not give.
    static let runningExtensions: Set<String> = [
        "command", "tool", "sh", "bash", "zsh", "csh", "tcsh", "ksh", "fish",
        "terminal", "workflow", "action", "jar",
        "webloc", "inetloc", "fileloc", "url",
    ]

    public static func runsWhenOpened(path: String, contentTypeTree: [String]) -> Bool {
        let tree = Set(contentTypeTree)
        if !tree.isDisjoint(with: applicationTypes) { return false }
        if !tree.isDisjoint(with: runningTypes) { return true }
        let ext = (path as NSString).pathExtension.lowercased()
        return runningExtensions.contains(ext)
    }
}

public enum FileSearchOutcome: Equatable, Sendable {
    /// `isComplete` is false when the time budget or the cap cut the search short.
    case hits([CommandFileHit], isComplete: Bool)
    /// The system index cannot be queried (Spotlight is off for this Mac).
    case unavailable
}

/// A bounded search of file names in the system's index.
@MainActor
public protocol FileSearching: AnyObject {
    /// Cancelling the calling task stops the search; the outcome is then
    /// whatever was found, marked incomplete.
    func search(_ request: FileSearchRequest) async -> FileSearchOutcome
    /// Stops every search in flight.
    func cancelAll()
    /// Number of searches in flight. Zero when the module is quiet.
    var activeSearchCount: Int { get }
}

// MARK: - Workspace

/// A running application, to give the keyboard back to.
public struct CommandAppReference: Equatable, Sendable {
    public let processIdentifier: Int32
    public let bundleIdentifier: String?

    public init(processIdentifier: Int32, bundleIdentifier: String?) {
        self.processIdentifier = processIdentifier
        self.bundleIdentifier = bundleIdentifier
    }
}

/// What Command asks of the system on the user's behalf. Every method here
/// is called only after an explicit Return or click.
@MainActor
public protocol CommandWorkspace: AnyObject {
    var ownProcessIdentifier: Int32 { get }
    func frontmostApplication() -> CommandAppReference?
    func activate(_ application: CommandAppReference)
    /// Launches the application, or brings it forward if it is running.
    func openApplication(atPath path: String) async -> Bool
    func openFile(atPath path: String) async -> Bool
    func revealInFinder(path: String)
    /// The icon of an application bundle.
    func applicationIcon(atPath path: String) async -> NSImage?
    /// The system icon of a kind of file, chosen from the name alone. The
    /// file is not touched.
    func fileTypeIcon(forName name: String, isFolder: Bool) -> NSImage?
}

/// Write-only access to the pasteboard. Command copies a result or a path
/// when asked; it has no way to read what the pasteboard holds.
@MainActor
public protocol CommandPasteboardWriting: AnyObject {
    func write(_ text: String)
}

// MARK: - Panel

/// The window that shows the palette. The shipping implementation is
/// `CommandPanelController`.
@MainActor
public protocol CommandPanelPresenting: AnyObject {
    var isVisible: Bool { get }
    func show()
    func hide()
}

// MARK: - Environment

public struct CommandTimings: Equatable, Sendable {
    /// Pause after the last key before files are searched.
    public var fileDebounce: Duration
    /// A file search slower than this shows "Searching files…".
    public var slowSearchDelay: Duration
    public var fileTimeBudget: TimeInterval
    /// Files are not searched for fewer letters than this.
    public var minimumFileQueryLength: Int

    public init(
        fileDebounce: Duration = .milliseconds(180),
        slowSearchDelay: Duration = .milliseconds(350),
        fileTimeBudget: TimeInterval = 1.5,
        minimumFileQueryLength: Int = 3
    ) {
        self.fileDebounce = fileDebounce
        self.slowSearchDelay = slowSearchDelay
        self.fileTimeBudget = fileTimeBudget
        self.minimumFileQueryLength = minimumFileQueryLength
    }
}

/// Everything the module takes from the outside world. The shipping values
/// are in `live()`; tests replace each of them.
@MainActor
public struct CommandEnvironment {
    public var applications: any ApplicationCatalogProviding
    public var files: any FileSearching
    public var workspace: any CommandWorkspace
    public var pasteboard: any CommandPasteboardWriting
    public var timings: CommandTimings
    /// Decides number formats and what a lone `1,000` means.
    public var locale: @MainActor () -> Locale
    public var now: @MainActor () -> Date
    /// Translates an English key (action titles, keywords, categories).
    public var localize: @MainActor (String) -> String
    /// Opens the System Settings pane where `kind` is granted. Command never
    /// asks for a permission itself.
    public var openPermissionSettings: @MainActor (PermissionKind) -> Void
    /// What the notice about a missing permission offers to do, as an
    /// English key. "Open System Settings" unless the app shell routes that
    /// permission to the explanation of the module that uses it.
    public var permissionActionTitle: @MainActor (PermissionKind) -> String = { _ in "Open System Settings" }
    /// Speaks a short text to VoiceOver users (the newly selected row).
    public var announce: @MainActor (String) -> Void
    /// Builds the palette window for a model. Tests return a recorder.
    public var makePanel: @MainActor (CommandPaletteModel) -> any CommandPanelPresenting

    public init(
        applications: any ApplicationCatalogProviding,
        files: any FileSearching,
        workspace: any CommandWorkspace,
        pasteboard: any CommandPasteboardWriting,
        timings: CommandTimings = CommandTimings(),
        locale: @escaping @MainActor () -> Locale = { .current },
        now: @escaping @MainActor () -> Date = { Date() },
        localize: @escaping @MainActor (String) -> String = { $0 },
        openPermissionSettings: @escaping @MainActor (PermissionKind) -> Void = { _ in },
        announce: @escaping @MainActor (String) -> Void = { _ in },
        makePanel: @escaping @MainActor (CommandPaletteModel) -> any CommandPanelPresenting
    ) {
        self.applications = applications
        self.files = files
        self.workspace = workspace
        self.pasteboard = pasteboard
        self.timings = timings
        self.locale = locale
        self.now = now
        self.localize = localize
        self.openPermissionSettings = openPermissionSettings
        self.announce = announce
        self.makePanel = makePanel
    }

    /// The shipping environment.
    /// - Parameter openPermissionSettings: the app shell passes
    ///   `PermissionCenter.openSystemSettings(for:)`.
    public static func live(
        motion: @escaping @MainActor () -> MonoMotionPreference = { .system },
        transparency: @escaping @MainActor () -> MonoTransparencyPreference = { .system },
        openPermissionSettings: @escaping @MainActor (PermissionKind) -> Void = { _ in }
    ) -> CommandEnvironment {
        CommandEnvironment(
            applications: InstalledApplicationCatalog(
                excludedIdentifiers: Bundle.main.bundleIdentifier.map { [$0] } ?? []
            ),
            files: SpotlightFileSearch(),
            workspace: SystemCommandWorkspace(),
            pasteboard: SystemCommandPasteboard(),
            localize: { Bundle.main.localizedString(forKey: $0, value: nil, table: nil) },
            openPermissionSettings: openPermissionSettings,
            // On the palette's window, which has the keyboard while MONO is not
            // the active application (QA3-73). High: it follows a key press.
            announce: { MonoAnnouncement.post($0, priority: .high) },
            makePanel: { CommandPanelController(model: $0, motion: motion, transparency: transparency) }
        )
    }
}

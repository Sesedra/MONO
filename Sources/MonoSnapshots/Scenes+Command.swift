// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoApp
import MonoCommand
import MonoCore
import MonoDesignSystem
import SwiftUI
import UniformTypeIdentifiers

// Scenes for: command. Every application, command and file below is
// invented; nothing is read from this Mac, launched, opened or copied.

@MainActor
private final class SyntheticCatalog: ApplicationCatalogProviding {
    var applications: [CommandApplication] = [
        ("Safari", "com.example.safari"), ("Notes", "com.example.notes"), ("Notes Helper", "com.example.noteshelper"),
        ("Visual Studio Code", "com.example.vscode"), ("Calculette", "com.example.calculator"),
        ("Réglages Système", "com.example.settings"), ("Mail", "com.example.mail"),
        ("Calendrier", "com.example.calendar"), ("Notability", "com.example.notability"),
        ("Keynote", "com.example.keynote"), ("Terminal", "com.example.terminal"),
    ].map { CommandApplication(id: $0.1, name: $0.0, path: "/Applications/\($0.0).app") }

    func refreshIfNeeded(force: Bool) async -> Bool { false }
    func reset() {}
}

@MainActor
private final class SyntheticFiles: FileSearching {
    enum Behaviour {
        case hits([CommandFileHit])
        case unavailable
        /// Never answers: the search stays in flight.
        case silent
    }

    var behaviour: Behaviour
    private var waiting: [CheckedContinuation<FileSearchOutcome, Never>] = []

    init(_ behaviour: Behaviour) { self.behaviour = behaviour }

    var activeSearchCount: Int { waiting.count }

    func search(_ request: FileSearchRequest) async -> FileSearchOutcome {
        switch behaviour {
        case .hits(let hits): return .hits(hits, isComplete: true)
        case .unavailable: return .unavailable
        case .silent: return await withCheckedContinuation { waiting.append($0) }
        }
    }

    func cancelAll() {
        for continuation in waiting { continuation.resume(returning: .hits([], isComplete: false)) }
        waiting = []
    }
}

@MainActor
private final class SyntheticWorkspace: CommandWorkspace {
    var ownProcessIdentifier: Int32 { 1 }
    func frontmostApplication() -> CommandAppReference? { nil }
    func activate(_ application: CommandAppReference) {}
    func openApplication(atPath path: String) async -> Bool { true }
    func openFile(atPath path: String) async -> Bool { true }
    func revealInFinder(path: String) {}

    /// A drawn stand-in for an application icon: a tinted rounded square
    /// with the application's initial.
    func applicationIcon(atPath path: String) async -> NSImage? {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let hue = CGFloat(abs(name.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) % 360 })) / 360
        return NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            let shape = NSBezierPath(roundedRect: rect.insetBy(dx: 4, dy: 4), xRadius: 14, yRadius: 14)
            NSGradient(
                starting: NSColor(hue: hue, saturation: 0.45, brightness: 0.92, alpha: 1),
                ending: NSColor(hue: hue, saturation: 0.65, brightness: 0.55, alpha: 1)
            )?.draw(in: shape, angle: -90)
            let letter = NSAttributedString(
                string: String(name.prefix(1)),
                attributes: [.font: NSFont.systemFont(ofSize: 30, weight: .semibold), .foregroundColor: NSColor.white]
            )
            let size = letter.size()
            letter.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
            return true
        }
    }

    /// The system's generic icon for a kind of file. No file is read.
    func fileTypeIcon(forName name: String, isFolder: Bool) -> NSImage? {
        if isFolder { return NSWorkspace.shared.icon(for: .folder) }
        // Generic types only: the icon of a precise type is the icon of
        // whatever application opens it on this Mac.
        let type: UTType = switch (name as NSString).pathExtension.lowercased() {
        case "pdf": .pdf
        case "md", "txt": .plainText
        default: .data
        }
        return NSWorkspace.shared.icon(for: type)
    }
}

@MainActor
private final class SyntheticPasteboard: CommandPasteboardWriting {
    func write(_ text: String) {}
}

@MainActor
private final class NoPanel: CommandPanelPresenting {
    var isVisible: Bool { false }
    func show() {}
    func hide() {}
}

/// Keeps a model and its fakes alive while a scene is on screen.
@MainActor
private final class CommandFixture {
    static var live: [CommandFixture] = []
    static let now = Date(timeIntervalSince1970: 1_797_000_000)
    static let home = NSHomeDirectory()

    static let files: [CommandFileHit] = [
        CommandFileHit(path: home + "/Documents/Rapports/Rapport annuel 2026.pdf", name: "Rapport annuel 2026.pdf", kind: "Document PDF"),
        CommandFileHit(path: home + "/Desktop/rapport-budget.xlsx", name: "rapport-budget.xlsx", kind: "Classeur Excel"),
        CommandFileHit(path: home + "/Documents/Rapports", name: "Rapports", kind: "Dossier", isFolder: true),
        CommandFileHit(path: home + "/Downloads/Notes du rapport trimestriel (version finale relue).md", name: "Notes du rapport trimestriel (version finale relue).md", kind: "Document Markdown"),
    ]

    let registry = ModuleActionRegistry()
    let preferences = InMemoryPreferences()
    let settings: CommandSettings
    let usage: CommandUsageStore
    let model: CommandPaletteModel

    init(
        files: SyntheticFiles.Behaviour = .hits([]),
        commands: Bool = true,
        history: Bool = false,
        slowSearchDelay: Duration = .seconds(60),
        locale: Locale = Locale(identifier: "fr_FR")
    ) {
        settings = CommandSettings(store: preferences)
        usage = CommandUsageStore(preferences: preferences)
        if commands { Self.registerCommands(in: registry) }
        if history {
            usage.setFavourite("app:com.example.vscode", true)
            usage.setFavourite("action:island.toggle", true)
            usage.recordUse(of: "app:com.example.safari", at: Self.now.addingTimeInterval(-120))
            usage.recordUse(of: "action:clipboard.showHistory", at: Self.now.addingTimeInterval(-900))
            usage.recordUse(of: "app:com.example.notes", at: Self.now.addingTimeInterval(-4000))
            usage.recordUse(of: "action:windows.leftHalf", at: Self.now.addingTimeInterval(-9000))
        }
        let environment = CommandEnvironment(
            applications: SyntheticCatalog(),
            files: SyntheticFiles(files),
            workspace: SyntheticWorkspace(),
            pasteboard: SyntheticPasteboard(),
            timings: CommandTimings(fileDebounce: .zero, slowSearchDelay: slowSearchDelay),
            locale: { locale },
            now: { Self.now },
            makePanel: { _ in NoPanel() }
        )
        model = CommandPaletteModel(environment: environment, settings: settings, usage: usage, actions: registry)
        model.prepareForPresentation()
        Self.live.append(self)
    }

    /// Invented commands of several modules: available, blocked by a
    /// permission, unavailable, destructive, failing.
    static func registerCommands(in registry: ModuleActionRegistry) {
        func action(
            _ id: String, _ title: String, _ symbol: String, _ category: ActionCategory,
            keywords: [String] = [], destructive: Bool = false
        ) -> ModuleAction {
            ModuleAction(
                id: id, title: title, symbolName: symbol, owner: nil, category: category,
                keywords: keywords, isDestructive: destructive
            )
        }
        registry.register(action("island.toggle", "Show or Hide the Island", "capsule.portrait.tophalf.filled", .island)) {}
        registry.register(action("app.settings", "Open MONO Control", "gearshape", .settings)) {}
        registry.register(action("clipboard.showHistory", "Show Clipboard History", "doc.on.clipboard", .clipboard)) {}
        registry.register(
            action("clipboard.togglePause", "Pause or Resume Clipboard Capture", "pause.circle", .clipboard, keywords: ["window"]),
            availability: { .unavailable(reason: "Clipboard is off") }
        ) { .success() }
        registry.register(action("clipboard.clear", "Clear Clipboard History…", "trash", .clipboard, destructive: true)) {}
        registry.register(
            action("windows.leftHalf", "Window: Left Half", "rectangle.lefthalf.filled", .windows),
            availability: { .permissionRequired(.accessibility) }
        ) { .success() }
        registry.register(
            action("windows.maximize", "Window: Maximise", "rectangle.inset.filled", .windows),
            availability: nil
        ) { .failed(message: "The window in front could not be resized.") }
        registry.register(
            action("windows.center", "Window: Centre", "rectangle.center.inset.filled", .windows),
            availability: { .permissionRequired(.accessibility) }
        ) { .success() }
    }

    func typing(_ text: String) -> CommandFixture {
        model.query = text
        return self
    }

    func pressing(_ keys: CommandPaletteKey...) -> CommandFixture {
        for key in keys { model.handle(key) }
        return self
    }

    /// For what must wait for an asynchronous answer (files, a command).
    func later(_ change: @escaping @MainActor (CommandPaletteModel) -> Void) -> CommandFixture {
        let model = model
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            change(model)
        }
        return self
    }

    func width(_ width: CGFloat, height: CGFloat = 300) -> CommandFixture {
        model.paletteSize = CGSize(width: width, height: height)
        return self
    }

    /// At the top of whatever frame the scene gives it, as in its window,
    /// on a flat stand-in for what is behind it. The surface is drawn
    /// opaque (Reduce Transparency): materials are not reproduced off screen.
    var view: some View {
        CommandBackdrop {
            CommandPaletteSurface(model: model)
                .frame(maxHeight: .infinity, alignment: .top)
                .environment(\.monoReduceTransparency, true)
        }
    }

    /// The same, as the panel hosts it: with the entrance, settled.
    var windowView: some View {
        CommandBackdrop {
            CommandPaletteWindowScene(model: model)
                .environment(\.monoReduceTransparency, true)
        }
    }
}

private struct CommandBackdrop<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(scheme == .dark ? Color(white: 0.11) : Color(white: 0.80))
    }
}

/// The rows of the palette in every state the pointer and the keyboard can
/// put them in. Hover and press cannot be produced off screen: they are
/// forced with the design system's override, which the product never sets.
private struct CommandRowStates: View {
    let fixture: CommandFixture

    private struct Line: Identifiable {
        let id: String
        let label: String
        let query: String
        let pick: (CommandResult) -> Bool
        var isSelected = false
        var override: MonoInteractionOverride = []
        var isDisabled = false
    }

    private var lines: [Line] {
        [
            Line(id: "rest", label: "rest", query: "saf", pick: { $0.kind == .application }),
            Line(id: "hover", label: "hover", query: "saf", pick: { $0.kind == .application }, override: [.hovered]),
            Line(id: "pressed", label: "pressed", query: "saf", pick: { $0.kind == .application }, override: [.hovered, .pressed]),
            Line(id: "focused", label: "focused", query: "saf", pick: { $0.kind == .application }, override: [.focused]),
            Line(id: "selected", label: "selected", query: "saf", pick: { $0.kind == .application }, isSelected: true),
            Line(id: "selected-hover", label: "selected, hover", query: "saf", pick: { $0.kind == .application }, isSelected: true, override: [.hovered]),
            Line(id: "favourite", label: "favourite", query: "island", pick: { $0.id == "action:island.toggle" }),
            Line(id: "blocked", label: "blocked", query: "pause", pick: { $0.block != nil }),
            Line(id: "blocked-selected", label: "blocked, selected", query: "pause", pick: { $0.block != nil }, isSelected: true),
            Line(id: "locked", label: "permission", query: "left half", pick: { $0.block != nil }),
            Line(id: "disabled", label: "disabled", query: "saf", pick: { $0.kind == .application }, isDisabled: true),
        ]
    }

    private func result(_ line: Line) -> CommandResult? {
        fixture.model.query = line.query
        return fixture.model.results.first(where: line.pick)
    }

    var body: some View {
        let rows = lines.compactMap { line in result(line).map { (line, $0) } }
        let selected = rows.filter { $0.0.isSelected }.map(\.0.id)
        VStack(alignment: .leading, spacing: MonoSpacing.sm) {
            ForEach(rows, id: \.0.id) { line, result in
                HStack(spacing: MonoSpacing.md) {
                    Text(verbatim: line.label)
                        .monoText(.caption, .secondary)
                        .frame(width: 104, alignment: .trailing)
                    CommandRowView(
                        result: result, index: 0, isSelected: line.isSelected, icons: fixture.model.icons, action: {}
                    )
                    .monoInteractionOverride(line.override)
                    .disabled(line.isDisabled)
                    .background {
                        // One highlight per selected specimen: in the palette
                        // there is one for the whole list.
                        if selected.contains(line.id) {
                            MonoSelectionHighlight(frame: CGRect(x: 0, y: 0, width: 520, height: 44))
                        }
                    }
                    .frame(width: 520)
                }
            }
        }
        .padding(MonoSpacing.xl)
        .environment(\.monoReduceTransparency, true)
    }
}

/// `CommandPaletteWindowContent` is internal to the module; this is the
/// same arrangement: the surface at the top, entering as it does on screen.
private struct CommandPaletteWindowScene: View {
    let model: CommandPaletteModel
    @ViewState private var isShown = false

    var body: some View {
        CommandPaletteSurface(model: model)
            .monoPanelPresence(isShown)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .onAppear { isShown = true }
    }
}

extension SnapshotScenes {
    /// The palette's window at its tallest on a large display, and what a
    /// state takes: the field, 176 points, the footer, the shadow margin.
    private static let tall = CGSize(width: 684, height: 532)
    private static let state = CGSize(width: 684, height: 334)

    static var command: [SnapshotScene] {
        [
            // Before a query.
            SnapshotScene("command-empty-favourites-recents", size: tall) {
                CommandFixture(history: true).view
            },
            SnapshotScene("command-empty-first-run", size: tall) {
                CommandFixture().view
            },
            SnapshotScene("command-empty-hint", size: state) {
                CommandFixture(commands: false).view
            },
            // Results.
            SnapshotScene("command-applications", size: tall) {
                CommandFixture(history: true).typing("not").view
            },
            SnapshotScene("command-acronym", size: state) {
                CommandFixture().typing("vsc").view
            },
            SnapshotScene("command-selection-moved", size: tall) {
                CommandFixture(history: true).typing("not").pressing(.moveDown, .moveDown).view
            },
            SnapshotScene("command-commands-one-blocked", size: tall) {
                CommandFixture().typing("window").pressing(.moveDown).view
            },
            SnapshotScene("command-blocked-selected", size: tall) {
                CommandFixture().typing("window").pressing(.moveUp).view
            },
            SnapshotScene("command-files", size: tall, settle: 0.6) {
                CommandFixture(files: .hits(CommandFixture.files)).typing("rapport").view
            },
            SnapshotScene("command-results-while-searching-files", size: tall, settle: 0.6) {
                CommandFixture(files: .silent, history: true, slowSearchDelay: .milliseconds(20)).typing("not").view
            },
            SnapshotScene("command-results-files-unavailable", size: tall, settle: 0.6) {
                CommandFixture(files: .unavailable, history: true).typing("not").view
            },
            SnapshotScene("command-calculator-result", size: state) {
                CommandFixture().typing("1250,50 * 3 + 10%").view
            },
            SnapshotScene("command-calculator-error", size: state) {
                CommandFixture().typing("12 / (4 - 4)").view
            },
            // States of the results area: all at one height.
            SnapshotScene("command-pending", size: state, settle: 0.6) {
                CommandFixture(files: .silent).typing("qzxj").view
            },
            SnapshotScene("command-searching-files", size: state, settle: 0.6) {
                CommandFixture(files: .silent, slowSearchDelay: .milliseconds(20)).typing("qzxj").view
            },
            SnapshotScene("command-no-results", size: state, settle: 0.6) {
                CommandFixture().typing("qzxj").view
            },
            SnapshotScene("command-files-unavailable", size: state, settle: 0.6) {
                CommandFixture(files: .unavailable).typing("qzxj").view
            },
            // Levels: actions, confirmation, what happened.
            SnapshotScene("command-secondary-actions", size: state) {
                CommandFixture().typing("saf").pressing(.showActions, .moveDown).view
            },
            SnapshotScene("command-secondary-actions-in-list", size: tall) {
                CommandFixture(history: true).typing("not").pressing(.showActions).view
            },
            SnapshotScene("command-confirmation", size: state) {
                CommandFixture().typing("clear").pressing(.activate).view
            },
            SnapshotScene("command-confirmation-confirm-selected", size: state) {
                CommandFixture().typing("clear").pressing(.activate, .moveDown).view
            },
            SnapshotScene("command-permission-needed", size: tall) {
                CommandFixture().typing("left half").pressing(.activate).view
            },
            SnapshotScene("command-unavailable", size: state) {
                CommandFixture().typing("pause").pressing(.activate).view
            },
            SnapshotScene("command-failed", size: state, settle: 0.6) {
                CommandFixture().typing("maximise").pressing(.activate).view
            },
            SnapshotScene("command-running", size: state) {
                let fixture = CommandFixture()
                fixture.registry.register(
                    ModuleAction(id: "demo.slow", title: "Rebuild the Index", symbolName: "arrow.triangle.2.circlepath", owner: nil, category: .general)
                ) {
                    try? await Task.sleep(for: .seconds(30))
                    return .success()
                }
                return fixture.typing("rebuild").pressing(.activate).view
            },
            // Every state of a row.
            SnapshotScene("command-row-states") {
                CommandRowStates(fixture: CommandFixture(history: true))
            },
            // The window as it enters, and two sizes of display.
            SnapshotScene("command-window-entered", size: tall, settle: 0.6) {
                CommandFixture(history: true).typing("not").windowView
            },
            SnapshotScene("command-narrow-display", size: CGSize(width: 424, height: 364), settle: 0.6) {
                CommandFixture(files: .hits(CommandFixture.files), history: true).typing("rapport").width(360).view
            },
            SnapshotScene("command-narrow-confirmation", size: CGSize(width: 424, height: 364)) {
                CommandFixture().typing("clear").pressing(.activate).width(360).view
            },
            SnapshotScene("command-small-display", size: CGSize(width: 684, height: 304), settle: 0.6) {
                // A display 360 points high leaves the palette 240.
                CommandFixture(files: .hits(CommandFixture.files), history: true).typing("not").width(620, height: 240).view
            },
            SnapshotScene("command-settings", size: CGSize(width: 640, height: 900)) {
                let preferences = InMemoryPreferences()
                let settings = CommandSettings(store: preferences)
                let handle = CommandHandle(settings: settings, preferences: preferences)
                let _ = handle.usage.setFavourite("app:com.example.safari", true)
                let _ = handle.usage.recordUse(of: "app:com.example.notes", at: CommandFixture.now)
                let _ = handle.usage.recordUse(of: "action:island.toggle", at: CommandFixture.now)
                CommandPane(settings: settings, command: handle)
            },
            SnapshotScene("command-settings-files-off", size: CGSize(width: 640, height: 900)) {
                let preferences = InMemoryPreferences()
                let settings = CommandSettings(store: preferences)
                let _ = settings.searchesFiles = false
                let _ = settings.keepsRecents = false
                CommandPane(settings: settings, command: CommandHandle(settings: settings, preferences: preferences))
            },
        ]
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoApp
import MonoCore
import MonoDesignSystem
import MonoWindows
import SwiftUI

// Scenes for: windows. Everything below is synthetic: no window of this Mac
// is read or moved, no permission is asked, and the applications named are
// invented.

/// A window system made of fixed values.
@MainActor
final class SyntheticWindowSystem: WindowSystem {
    static let names: [String: String] = [
        "com.example.editor": "Éditeur",
        "com.example.browser": "Navigateur",
        "com.example.terminal": "Terminal",
        "com.example.mail": "Courrier",
        "com.example.music": "Musique",
    ]

    let ownPID: pid_t = 1
    var trusted = true
    let displayList = [
        WindowDisplay(
            id: 1, uuid: "A", frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: CGRect(x: 0, y: 70, width: 1512, height: 874), safeAreaTop: 38,
            isPrimary: true, isBuiltIn: true, name: "Écran intégré"
        ),
        WindowDisplay(
            id: 2, uuid: "B", frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440),
            visibleFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1415), name: "Studio Display"
        ),
    ]
    let applications = [
        WindowApplication(pid: 10, bundleID: "com.example.editor"),
        WindowApplication(pid: 11, bundleID: "com.example.browser"),
        WindowApplication(pid: 12, bundleID: "com.example.terminal"),
        WindowApplication(pid: 13, bundleID: "com.example.music"),
    ]
    /// Accessibility frames of each application's single window.
    private var frames: [pid_t: CGRect] = [
        10: CGRect(x: 180, y: 120, width: 900, height: 620),
        11: CGRect(x: 420, y: 200, width: 880, height: 600),
        12: CGRect(x: 100, y: 300, width: 640, height: 420),
        13: CGRect(x: 300, y: 160, width: 980, height: 600),
    ]

    func displays() -> [WindowDisplay] { displayList }
    func frontmostApplication() -> WindowApplication? { applications[0] }
    func runningApplications() -> [WindowApplication] { applications }
    func application(pid: pid_t) -> WindowApplication? { applications.first { $0.pid == pid } }
    func applicationsFrontToBack() -> [WindowApplication] { applications }
    func activate(pid: pid_t) {}

    private func check(_ pid: pid_t) throws(WindowSystemError) {
        guard trusted else { throw .notTrusted }
        guard frames[pid] != nil else { throw .invalidElement }
    }

    func focusedWindow(of pid: pid_t) throws(WindowSystemError) -> WindowReference? {
        try check(pid)
        return WindowReference(pid: pid, element: AnyHashable(Int(pid)))
    }

    func windows(of pid: pid_t) throws(WindowSystemError) -> [WindowReference] {
        try check(pid)
        return [WindowReference(pid: pid, element: AnyHashable(Int(pid)))]
    }

    func snapshot(of window: WindowReference) throws(WindowSystemError) -> WindowSnapshot {
        try check(window.pid)
        return WindowSnapshot(frame: frames[window.pid] ?? .zero)
    }

    func frame(of window: WindowReference) throws(WindowSystemError) -> CGRect {
        try check(window.pid)
        return frames[window.pid] ?? .zero
    }

    func setPosition(_ position: CGPoint, of window: WindowReference) throws(WindowSystemError) {
        try check(window.pid)
        frames[window.pid]?.origin = position
    }

    func setSize(_ size: CGSize, of window: WindowReference) throws(WindowSystemError) {
        try check(window.pid)
        // The music player has a minimum width, to show a limited placement.
        frames[window.pid]?.size = window.pid == 13 ? CGSize(width: max(size.width, 900), height: size.height) : size
    }
}

@MainActor
private final class SyntheticPermissions: PermissionProviding {
    let system: SyntheticWindowSystem
    init(system: SyntheticWindowSystem) { self.system = system }
    func status(of kind: PermissionKind) -> PermissionStatus {
        kind == .accessibility && system.trusted ? .granted : .notGranted
    }
}

@MainActor
private final class NoShortcuts: ShortcutRegistering {
    func register(_ definition: ShortcutDefinition, handler: @escaping @MainActor () -> Void) {}
    func unregister(_ id: ShortcutID) {}
    func unregisterAll(ownedBy owner: ModuleID) {}
}

@MainActor
final class NoWindowsSurface: WindowsPanelPresenting, WindowsOverlayPresenting {
    var onResignKey: (@MainActor () -> Void)?
    var onApplicationChange: (@MainActor () -> Void)?
    var onDisplayChange: (@MainActor () -> Void)?
    var isVisible = false
    func show(_ content: WindowsPanelContent) { isVisible = true }
    func show(_ frames: [CGRect]) {}
    func hide() { isVisible = false }
}

/// Keeps the objects of a scene alive while it is rendered.
@MainActor
private final class WindowsFixture {
    static var live: [WindowsFixture] = []

    let system = SyntheticWindowSystem()
    let permissions: SyntheticPermissions
    let settings = WindowsSettings(store: InMemoryPreferences())
    let handle: WindowsHandle
    let engine: WindowsEngine
    private var module: WindowsModule?
    private let scope = ModuleScope()

    init(trusted: Bool = true, running: Bool = false, profiles: Bool = true) {
        system.trusted = trusted
        permissions = SyntheticPermissions(system: system)
        handle = WindowsHandle(settings: settings, permissions: permissions, openAccessibilitySettings: {})
        engine = WindowsEngine(system: system, permissions: permissions)
        if profiles { addProfiles() }
        if running { start() }
        Self.live.append(self)
    }

    private func addProfiles() {
        guard let writing = settings.addProfile(named: "Rédaction") else { return }
        settings.addAssignment(to: writing.id, bundleID: "com.example.editor", placement: .layout(.leftTwoThirds), display: .primary)
        settings.addAssignment(
            to: writing.id, bundleID: "com.example.browser", placement: .layout(.rightThird), display: .primary
        )
        settings.addAssignment(
            to: writing.id, bundleID: "com.example.music", placement: .custom(UnitRect(x: 0.55, y: 0.5, width: 0.45, height: 0.5)),
            display: .specific(uuid: "B"), fallback: .primary
        )
        guard let review = settings.addProfile(named: "Relecture") else { return }
        settings.addAssignment(to: review.id, bundleID: "com.example.mail", placement: .layout(.leftHalf), display: .external, fallback: .skip)
    }

    private func start() {
        let system = system
        let module = WindowsModule(settings: settings, handle: handle) {
            let surface = NoWindowsSurface()
            return WindowsEnvironment(
                system: system, makePanel: { surface }, makeOverlay: { surface },
                openAccessibilitySettings: {}, applicationName: { SyntheticWindowSystem.names[$0] }
            )
        }
        self.module = module
        let context = ModuleContext(
            moduleID: .windows, preferences: InMemoryPreferences(), permissions: permissions, shortcuts: NoShortcuts(),
            events: ModuleEventBus(), activities: ActivityArbiter(), actions: ModuleActionRegistry(), scope: scope
        )
        Task { try? await module.start(context: context) }
    }

    func name(_ bundleID: String) -> String { SyntheticWindowSystem.names[bundleID] ?? bundleID }

    /// The invented displays, for the schematic.
    var displays: [MonoDisplayDescriptor] { WindowsPresentation.descriptors(for: system.displayList) }

    func panel(_ content: WindowsPanelContent, oneDisplay: Bool = false) -> some View {
        PanelFrame { WindowsPanelView(content: content, displays: oneDisplay ? Array(displays.prefix(1)) : displays) }
    }

    var target: WindowTarget? {
        if case .success(let target) = engine.captureTarget() { return target }
        return nil
    }

    func picker(selection: WindowLayout, severalDisplays: Bool = true) -> WindowsPickerModel {
        let engine = engine
        let target = target
        let model = WindowsPickerModel(hasSeveralDisplays: severalDisplays) { layout in
            guard let target else { return .failure(.noWindow) }
            return engine.previewFrame(for: .layout(layout), target: target)
        }
        model.select(selection)
        return model
    }

    func profileRun(report: Bool, complete: Bool = false) -> WindowsProfileRunModel {
        var assignments = [
            ProfileAssignment(bundleID: "com.example.editor", placement: .layout(.leftTwoThirds), display: .primary),
            ProfileAssignment(bundleID: "com.example.browser", placement: .layout(.rightThird), display: .specific(uuid: "B"), fallback: .primary),
        ]
        if !complete {
            assignments += [
                ProfileAssignment(bundleID: "com.example.music", placement: .layout(.topRight), display: .primary),
                ProfileAssignment(bundleID: "com.example.mail", placement: .layout(.bottomRight), display: .primary),
                ProfileAssignment(bundleID: "com.example.terminal", placement: .layout(.bottomLeft), display: .specific(uuid: "Z"), fallback: .skip),
            ]
        }
        let profile = WorkProfile(name: "Rédaction", assignments: assignments)
        let engine = engine
        let model = WindowsProfileRunModel(profile: profile, plan: engine.plan(profile)) { [self] in name($0) }
        model.onConfirm = { engine.apply(profile) }
        if report { model.confirm() }
        return model
    }

    func permission(asked: Bool) -> WindowsPermissionModel {
        let model = WindowsPermissionModel(permissions: permissions, openSettings: {})
        if asked { Task { await model.askSystem() } }
        return model
    }
}

/// A panel as it appears on screen: surface, radius and shadow margin, on a
/// flat stand-in for what is behind it. The surface is drawn opaque (Reduce
/// Transparency): materials are not reproduced off screen. Application icons
/// are drawings: the applications named do not exist.
private struct PanelFrame<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        FloatingPanelSurface(radius: MonoRadius.xl) { content }
            .padding(WindowsPanelLayout.shadowMargin)
            .environment(\.monoReduceTransparency, true)
            .environment(\.windowsApplicationIcons, SyntheticIcons.provider)
            .background(scheme == .dark ? Color(white: 0.11) : Color(white: 0.80))
    }
}

/// Drawn stand-ins for application icons: a tinted rounded square with the
/// application's initial. One of them has none, as an application that is
/// not installed on this Mac would.
private enum SyntheticIcons {
    static let provider = WindowsApplicationIcons { bundleID in
        guard bundleID != "com.example.mail", let name = SyntheticWindowSystem.names[bundleID] else { return nil }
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
}

/// A drawing of a display with a window, the preview rectangle and the
/// picker, to show how the three relate. The real preview is a separate
/// click-through window on the real screen.
private struct OverlayDiagram: View {
    let display: WindowDisplay
    let window: CGRect
    let preview: CGRect?
    let picker: WindowsPickerModel
    @Environment(\.monoTheme) private var theme

    private let scale: CGFloat = 0.62

    var body: some View {
        let size = CGSize(width: display.frame.width * scale, height: display.frame.height * scale)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.surfaceSunken)
            // Menu bar and Dock: what the usable area excludes.
            Rectangle().fill(theme.fillSubtle)
                .frame(width: size.width, height: (display.frame.maxY - display.usableArea.maxY) * scale)
            Rectangle().fill(theme.fillSubtle)
                .frame(width: size.width, height: (display.usableArea.minY - display.frame.minY) * scale)
                .offset(y: size.height - (display.usableArea.minY - display.frame.minY) * scale)
            placed(window) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(theme.surfaceRaised)
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(theme.hairline))
                    .overlay(alignment: .topLeading) {
                        Text("Window in front").monoText(.caption, .secondary).padding(MonoSpacing.sm)
                    }
            }
            if let preview {
                placed(preview.insetBy(dx: 4, dy: 4)) {
                    RoundedRectangle(cornerRadius: MonoRadius.md * scale, style: .continuous)
                        .fill(theme.accent.opacity(0.20))
                        .overlay(
                            RoundedRectangle(cornerRadius: MonoRadius.md * scale, style: .continuous)
                                .strokeBorder(theme.accent.opacity(0.85), lineWidth: 2)
                        )
                }
            }
            // Off-screen rendering does not reproduce the panel's material:
            // an opaque stand-in keeps the picker readable above the preview.
            WindowsPanelView(content: .picker(picker), displays: WindowsPresentation.descriptors(for: [display]))
                .background(theme.surfaceOpaque, in: MonoRadius.shape(MonoRadius.xl))
                .overlay(MonoRadius.shape(MonoRadius.xl).strokeBorder(theme.hairline))
                .scaleEffect(0.72)
                .frame(width: size.width, height: size.height * 0.9)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(MonoSpacing.xl)
    }

    /// Places a view at an AppKit frame of the display.
    private func placed(_ frame: CGRect, @ViewBuilder content: () -> some View) -> some View {
        content()
            .frame(width: frame.width * scale, height: frame.height * scale)
            .offset(
                x: (frame.minX - display.frame.minX) * scale,
                y: (display.frame.maxY - frame.maxY) * scale
            )
    }
}

extension SnapshotScenes {
    static var windows: [SnapshotScene] {
        [
            // The picker.
            SnapshotScene("windows-picker") {
                let fixture = WindowsFixture()
                return fixture.panel(.picker(fixture.picker(selection: .rightTwoThirds)))
            },
            // What the picker shows once it is told whose window it places
            // and which layouts have a shortcut: the service does not tell
            // it yet (see the report of design pass B).
            SnapshotScene("windows-picker-subject-shortcuts") {
                let fixture = WindowsFixture()
                let model = fixture.picker(selection: .leftHalf)
                model.subject = WindowsPickerModel.Subject(name: fixture.name("com.example.editor"), bundleID: "com.example.editor")
                model.keys = { layout in
                    switch layout {
                    case .leftHalf: ["⌃", "⌥", "←"]
                    case .rightHalf: ["⌃", "⌥", "→"]
                    case .topHalf: ["⌃", "⌥", "↑"]
                    case .bottomHalf: ["⌃", "⌥", "↓"]
                    case .maximise: ["⌃", "⌥", "↩"]
                    case .centre: ["⌃", "⌥", "C"]
                    default: []
                    }
                }
                return fixture.panel(.picker(model))
            },
            SnapshotScene("windows-picker-single-display") {
                let fixture = WindowsFixture()
                return fixture.panel(.picker(fixture.picker(selection: .topLeft, severalDisplays: false)), oneDisplay: true)
            },
            SnapshotScene("windows-picker-other-display") {
                let fixture = WindowsFixture()
                return fixture.panel(.picker(fixture.picker(selection: .nextDisplay)))
            },
            SnapshotScene("windows-picker-cannot-apply") {
                // No window in front: every layout says why it cannot apply.
                let model = WindowsPickerModel(hasSeveralDisplays: false) { _ in .failure(.fullScreen) }
                model.select(.maximise)
                return WindowsFixture().panel(.picker(model), oneDisplay: true)
            },
            SnapshotScene("windows-picker-failure") {
                let fixture = WindowsFixture()
                let model = fixture.picker(selection: .leftHalf)
                model.onApply = { _ in .failed(.windowClosed) }
                model.apply()
                return fixture.panel(.picker(model))
            },
            SnapshotScene("windows-picker-hover") {
                // Hover and press cannot be produced off screen: forced with
                // the design system's override, which the product never sets.
                let fixture = WindowsFixture()
                return fixture.panel(.picker(fixture.picker(selection: .centreThird)), oneDisplay: true)
                    .monoInteractionOverride([.hovered])
            },
            SnapshotScene("windows-picker-pressed") {
                let fixture = WindowsFixture()
                return fixture.panel(.picker(fixture.picker(selection: .centreThird)), oneDisplay: true)
                    .monoInteractionOverride([.hovered, .pressed])
            },
            SnapshotScene("windows-preview-overlay") {
                let fixture = WindowsFixture()
                let model = fixture.picker(selection: .rightHalf)
                return OverlayDiagram(
                    display: fixture.system.displayList[0],
                    window: fixture.target?.frame ?? .zero,
                    preview: model.previewFrame,
                    picker: model
                )
                .environment(\.monoReduceTransparency, true)
            },
            // A profile: the preview, then the report.
            SnapshotScene("windows-profile-preview") {
                let fixture = WindowsFixture()
                return fixture.panel(.profile(fixture.profileRun(report: false)))
            },
            SnapshotScene("windows-profile-preview-nothing-to-move") {
                let fixture = WindowsFixture(trusted: false)
                return fixture.panel(.profile(fixture.profileRun(report: false)))
            },
            SnapshotScene("windows-profile-report-partial") {
                let fixture = WindowsFixture()
                return fixture.panel(.profile(fixture.profileRun(report: true)))
            },
            SnapshotScene("windows-profile-report-complete") {
                let fixture = WindowsFixture()
                return fixture.panel(.profile(fixture.profileRun(report: true, complete: true)))
            },
            // The Accessibility explanation, in its three states.
            SnapshotScene("windows-permission-explanation") {
                let fixture = WindowsFixture(trusted: false)
                return fixture.panel(.permission(fixture.permission(asked: false)))
            },
            SnapshotScene("windows-permission-asked", settle: 0.6) {
                let fixture = WindowsFixture(trusted: false)
                return fixture.panel(.permission(fixture.permission(asked: true)))
            },
            SnapshotScene("windows-permission-granted") {
                let fixture = WindowsFixture()
                return fixture.panel(.permission(fixture.permission(asked: false)))
            },
            // The editor of a profile, in MONO Control.
            SnapshotScene("windows-profile-editor", size: CGSize(width: 620, height: 330), settle: 0.8) {
                let fixture = WindowsFixture(running: true)
                let model = WindowsProfileEditorModel(settings: fixture.settings, windows: fixture.handle) { fixture.name($0) }
                return Form {
                    Section { WindowsProfileEditor(model: model, profile: fixture.settings.profiles[0]) }
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .environment(\.windowsApplicationIcons, SyntheticIcons.provider)
            },
            SnapshotScene("windows-profile-editor-problem", size: CGSize(width: 620, height: 250), settle: 0.8) {
                // Windows is off: a capture has nothing to read, and says so
                // under the profile it was asked for.
                let fixture = WindowsFixture(running: false)
                let model = WindowsProfileEditorModel(settings: fixture.settings, windows: fixture.handle) { fixture.name($0) }
                model.captureFrontWindow(into: fixture.settings.profiles[1].id)
                return Form {
                    Section { WindowsProfileEditor(model: model, profile: fixture.settings.profiles[1]) }
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .environment(\.windowsApplicationIcons, SyntheticIcons.provider)
            },
            SnapshotScene("windows-profile-editor-empty", size: CGSize(width: 620, height: 220), settle: 0.8) {
                let fixture = WindowsFixture(running: true, profiles: false)
                let model = WindowsProfileEditorModel(settings: fixture.settings, windows: fixture.handle) { fixture.name($0) }
                let _ = fixture.settings.addProfile(named: "Nouveau profil")
                return Form {
                    Section { WindowsProfileEditor(model: model, profile: fixture.settings.profiles[0]) }
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
            },
            SnapshotScene("windows-pane", size: CGSize(width: 620, height: 2080), settle: 0.9) {
                let fixture = WindowsFixture(running: true)
                return WindowsPane(settings: fixture.settings, windows: fixture.handle, applicationName: { fixture.name($0) })
                    .environment(\.windowsApplicationIcons, SyntheticIcons.provider)
            },
            SnapshotScene("windows-pane-no-permission", size: CGSize(width: 620, height: 1500), settle: 0.9) {
                let fixture = WindowsFixture(trusted: false, running: false, profiles: false)
                return WindowsPane(settings: fixture.settings, windows: fixture.handle, applicationName: { fixture.name($0) })
            },
        ]
    }
}

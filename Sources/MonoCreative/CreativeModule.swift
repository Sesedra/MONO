// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Observation

/// The app shell's window onto Creative: observable status plus commands. It
/// outlives the module instance, which exists only while Creative runs.
///
/// It exposes the last colour, because the user asked for it to be shown. It
/// never exposes a capture or a recognised text.
@MainActor
@Observable
public final class CreativeHandle {
    @ObservationIgnored public let settings: CreativeSettings
    /// The colours picked and the palettes. Readable while Creative is off.
    @ObservationIgnored public let library: CreativeLibrary
    @ObservationIgnored private let permissions: any PermissionProviding
    @ObservationIgnored private let openSettings: @MainActor () -> Void
    @ObservationIgnored private weak var service: CreativeService?

    public private(set) var isRunning = false
    /// Screen Recording, as the system reported it last.
    public private(set) var permission: PermissionStatus
    public private(set) var isSurfaceVisible = false

    /// Set by the app shell: where "Add to Shelf" leads. `nil`: no button.
    @ObservationIgnored public var shelf: CreativeShelfPort?
    /// Set by the app shell: the last colour Clipboard detected, as hex.
    /// Creative calls it only when the user clicks "From Clipboard".
    @ObservationIgnored public var clipboardColor: (@MainActor () async -> String?)?

    /// Set by the app shell: shows Creative's settings. `nil`: no gear.
    @ObservationIgnored public var openModuleSettings: (@MainActor () -> Void)?

    public init(
        settings: CreativeSettings, library: CreativeLibrary, permissions: any PermissionProviding,
        openScreenRecordingSettings: @escaping @MainActor () -> Void
    ) {
        self.settings = settings
        self.library = library
        self.permissions = permissions
        openSettings = openScreenRecordingSettings
        permission = permissions.status(of: .screenRecording)
    }

    // MARK: Commands

    private static let off = ActionResult.unavailable(reason: "Creative is off")

    /// Opens the launcher, or closes it.
    @discardableResult
    public func toggle() -> ActionResult { service?.toggleLauncher() ?? Self.off }

    @discardableResult
    public func run(_ command: CreativeCommand) async -> ActionResult { await service?.run(command) ?? Self.off }

    /// Opens the studio on a colour (one the user clicked on the Island).
    @discardableResult
    public func showStudio(on color: CreativeColor? = nil) -> ActionResult { service?.showStudio(on: color) ?? Self.off }

    /// Reads the text of an image the user chose elsewhere in MONO (the Shelf).
    @discardableResult
    public func recogniseText(in url: URL) -> ActionResult { service?.showText(opening: url) ?? Self.off }

    public func dismissSurface() { service?.dismissAll() }

    /// Copies a colour in the user's form: a swatch clicked on the Island.
    @discardableResult
    public func copy(_ color: CreativeColor) -> ActionResult { service?.copy(color) ?? Self.off }

    // MARK: Permission

    @discardableResult
    public func refreshPermission() -> PermissionStatus {
        let fresh = permissions.currentStatus(of: .screenRecording)
        if fresh != permission { permission = fresh }
        return fresh
    }

    /// Shows MONO's explanation, from which macOS can be asked.
    public func explainPermission() { service?.showPermissionExplanation() }
    public func openScreenRecordingSettings() { openSettings() }

    // MARK: Module side

    func attach(_ service: CreativeService) {
        self.service = service
        isRunning = true
        refreshPermission()
    }

    func detach() {
        service = nil
        isRunning = false
        isSurfaceVisible = false
    }

    func update(isSurfaceVisible: Bool) {
        if self.isSurfaceVisible != isSurfaceVisible { self.isSurfaceVisible = isSurfaceVisible }
    }

}

public extension ShortcutID {
    static let openCreative = ShortcutID("creative.open")
}

public extension ActionCategory {
    static let creative = ActionCategory(rawValue: "creative")
}

/// Creative as a MONO module. Starting it registers its actions and
/// shortcuts, reads nothing and asks for nothing.
@MainActor
public final class CreativeModule: MonoModule {
    public enum ActionID {
        public static let open = "creative.open"

        public static func command(_ command: CreativeCommand) -> String { "creative.\(command.rawValue)" }
    }

    /// ⌃⌥E. Key code 14 is `kVK_ANSI_E`.
    public static let openShortcut = ShortcutDefinition(
        id: .openCreative, title: "Open Creative", owner: .creative,
        defaultCombo: KeyCombo(keyCode: 14, modifiers: [.control, .option])
    )

    /// The captures echo the digits of macOS's own (⇧⌘3, 4 and 5) with
    /// Control in place of Command, so that both sets work.
    public static func shortcut(for command: CreativeCommand) -> ShortcutDefinition? {
        let combo: KeyCombo? = switch command {
        case .pickColor: KeyCombo(keyCode: 35, modifiers: [.control, .option]) // P
        case .recogniseText: KeyCombo(keyCode: 15, modifiers: [.control, .option]) // R, "read"
        case .captureDisplay: KeyCombo(keyCode: 20, modifiers: [.control, .shift]) // 3
        case .captureArea: KeyCombo(keyCode: 21, modifiers: [.control, .shift]) // 4
        case .captureWindow: KeyCombo(keyCode: 23, modifiers: [.control, .shift]) // 5
        case .openColors: nil
        }
        return ShortcutDefinition(
            id: ShortcutID(ActionID.command(command)), title: command.title, owner: .creative, defaultCombo: combo
        )
    }

    /// Every shortcut Creative registers, in the order the settings list them.
    public static var shortcuts: [ShortcutDefinition] {
        [openShortcut] + CreativeCommand.allCases.compactMap(shortcut(for:))
    }

    private let handle: CreativeHandle
    private let makeEnvironment: @MainActor () -> CreativeEnvironment
    /// The running service. Internal so tests can inspect it.
    private(set) var service: CreativeService?
    private var shortcuts: (any ShortcutRegistering)?
    private var actions: ModuleActionRegistry?
    private var focus: KeyboardFocusArbiter?

    public init(handle: CreativeHandle, environment: @escaping @MainActor () -> CreativeEnvironment = { .live() }) {
        self.handle = handle
        makeEnvironment = environment
    }

    public func start(context: ModuleContext) async throws {
        let service = CreativeService(
            settings: handle.settings, library: handle.library, environment: makeEnvironment(),
            permissions: context.permissions, events: context.events, activities: context.activities,
            focus: context.focus, handle: handle
        )
        self.service = service
        shortcuts = context.shortcuts
        actions = context.actions
        focus = context.focus
        handle.attach(service)
        // Even if `stop()` were skipped, nothing would stay on screen.
        context.scope.onStop { [weak service, weak handle] in
            service?.halt()
            handle?.detach()
        }
        registerShortcuts(context.shortcuts, service: service)
        registerActions(context.actions, permissions: context.permissions, service: service)
    }

    public func stop() async {
        for definition in Self.shortcuts { shortcuts?.unregister(definition.id) }
        for id in Self.actionIDs { actions?.unregister(id) }
        service?.halt()
        focus?.releaseAll(ownedBy: .creative)
        handle.detach()
        shortcuts = nil
        actions = nil
        focus = nil
        service = nil
    }

    public func suspend() async { service?.suspend() }
    public func resume() async { service?.resume() }

    // MARK: Registration

    static var actionIDs: [String] { [ActionID.open] + CreativeCommand.allCases.map(ActionID.command) }

    private func registerShortcuts(_ shortcuts: any ShortcutRegistering, service: CreativeService) {
        shortcuts.register(Self.openShortcut) { [weak service] in service?.toggleLauncher() }
        for command in CreativeCommand.allCases {
            guard let definition = Self.shortcut(for: command) else { continue }
            shortcuts.register(definition) { [weak service] in Task { await service?.run(command) } }
        }
    }

    private func registerActions(
        _ actions: ModuleActionRegistry, permissions: any PermissionProviding, service: CreativeService
    ) {
        let off = ActionResult.unavailable(reason: "Creative is off")
        actions.register(
            ModuleAction(
                id: ActionID.open, title: "Open Creative", subtitle: "Colours, captures and text in images",
                symbolName: "paintpalette", owner: .creative, category: .creative,
                keywords: ["creative", "colour", "color", "screenshot", "capture", "text", "ocr"], takesKeyboard: true
            ),
            availability: nil
        ) { [weak service] in service?.toggleLauncher() ?? off }

        for command in CreativeCommand.allCases {
            let isCapture = command.captureTarget != nil
            let details: (subtitle: String, keywords: [String]) = switch command {
            case .pickColor: ("Click anywhere on screen to read its colour", ["colour", "color", "eyedropper", "picker", "hex"])
            case .openColors: ("Colours picked before, and your palettes", ["colour", "color", "palette", "swatch", "studio"])
            case .captureArea: ("Choose a rectangle, then decide what to do with it", ["screenshot", "capture", "area", "region"])
            case .captureWindow: ("Choose a window, then decide what to do with it", ["screenshot", "capture", "window"])
            case .captureDisplay: ("A whole display, MONO's own windows left out", ["screenshot", "capture", "display", "screen"])
            case .recogniseText: ("Read the text of an image, on this Mac", ["ocr", "text", "recognise", "recognize", "read", "image"])
            }
            actions.register(
                ModuleAction(
                    id: ActionID.command(command), title: command.title, subtitle: details.subtitle,
                    symbolName: command.symbolName, owner: .creative, category: .creative, keywords: details.keywords,
                    // Reading the screen is never something a `mono://` URL
                    // may start; the sampler covers the screen, so neither.
                    affectsPrivacy: isCapture || command == .pickColor, takesKeyboard: true
                ),
                availability: { [weak service, weak permissions] in
                    guard service != nil else { return .unavailable(reason: "Creative is off") }
                    if isCapture, permissions?.currentStatus(of: .screenRecording).isGranted != true {
                        return .permissionRequired(.screenRecording)
                    }
                    return .available
                }
            ) { [weak service] in await service?.run(command) ?? off }
        }
    }
}

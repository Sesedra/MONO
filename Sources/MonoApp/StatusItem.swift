// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCommand
import MonoCore
import MonoDesignSystem
import MonoIsland
import MonoShortcuts
import MonoWindows
import SwiftUI

/// The menu bar icon and its quick panel.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let services: AppServices
    private weak var actions: (any AppActions)?
    private let statusItem: NSStatusItem
    private var popover: NSPopover?

    init(services: AppServices, actions: any AppActions) {
        self.services = services
        self.actions = actions
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        // Keep the user's chosen position in the menu bar across launches.
        statusItem.autosaveName = "MONOStatusItem"
        statusItem.behavior = []
        if let button = statusItem.button {
            button.image = MonoMark.statusBarImage()
            button.target = self
            button.action = #selector(togglePanel(_:))
            button.setAccessibilityLabel("MONO")
            button.toolTip = "MONO"
        }
    }

    /// Where the icon actually is, for the launch log. A zero or off-screen
    /// frame means macOS is not showing it (menu bar full, or hidden by the
    /// user in System Settings ▸ Menu Bar on macOS 26 and later).
    var diagnosticDescription: String {
        let frame = statusItem.button?.window?.frame ?? .zero
        let onScreen = statusItem.button?.window?.screen != nil
        return "visible=\(statusItem.isVisible) onScreen=\(onScreen) frame=\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))"
    }

    func setVisible(_ visible: Bool) {
        guard statusItem.isVisible != visible else { return }
        if !visible { popover?.performClose(nil) }
        statusItem.isVisible = visible
    }

    @objc private func togglePanel(_ sender: Any?) {
        if let popover, popover.isShown {
            popover.performClose(sender)
        } else {
            showPanel()
        }
    }

    func closePanel() { popover?.performClose(nil) }

    @discardableResult
    func showPanel() -> NSWindow? {
        guard let button = statusItem.button else { return nil }
        // Built on demand and released when closed: nothing of the quick
        // panel stays alive while it is not on screen.
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        let view = QuickPanelView(
            services: services,
            openSettings: { [weak self] section in
                self?.popover?.performClose(nil)
                self?.actions?.showSettings(section)
            },
            quit: { [weak self] in self?.actions?.quit() },
            // Closed at once, without its animation: the quick panel is a
            // key window, and it must be gone before a MONO panel takes the
            // keyboard.
            surfaces: QuickPanelSurfaces(services: services) { [weak self] in self?.popover?.close() },
            maxHeight: QuickPanelView.maxHeight(on: button.window?.screen ?? NSScreen.main)
        )
        // "Materials: Reduced" and Reduce Transparency: the panel's body is
        // solid. The popover's frame and arrow are the system's (QA-D8).
        .monoSolidWhenReduced()
        .monoEnvironment(motion: services.settings.motion, transparency: services.settings.transparency)
        let host = NSHostingController(rootView: view)
        // The panel follows its content when a switch adds or removes a row.
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        // Its size before it is placed: a popover shown without one is placed
        // for a guess, then grows upwards from there, its top above the
        // display (measured on macOS 26.7: 286 points with every module on).
        host.view.layoutSubtreeIfNeeded()
        popover.contentSize = host.view.fittingSize
        self.popover = popover
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        return popover.contentViewController?.view.window
    }

    func popoverDidClose(_ notification: Notification) {
        popover?.contentViewController = nil
        popover = nil
    }
}

/// The quick panel: each module that exists with its real state, its switch
/// and the two or three things worth doing from here; the modules still in
/// development on one quiet line; and the way into MONO Control.
///
/// When the Island's mode is "Menu bar only", its widgets are shown here, on
/// the same black surface as the Island.
struct QuickPanelView: View {
    let services: AppServices
    let openSettings: (SettingsSection?) -> Void
    let quit: () -> Void
    /// Opens the palette and the layout picker. `nil` in renders.
    var surfaces: QuickPanelSurfaces?
    /// The panel never needs more than its display: past this its modules scroll.
    var maxHeight: CGFloat = .infinity
    /// Why the layout picker did not open, when it did not.
    @ViewState private var layoutNotice: String?

    static let width: CGFloat = 320

    /// What a display leaves under its menu bar, less the popover's arrow and
    /// a margin at the bottom.
    static func maxHeight(on screen: NSScreen?) -> CGFloat {
        guard let visible = screen?.visibleFrame else { return .infinity }
        return max(240, visible.height - 32)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            MonoSeparator()
            ViewThatFits(in: .vertical) {
                groups
                ScrollView { groups }
            }
            MonoSeparator()
            planned
            MonoSeparator()
            footer
        }
        .frame(width: Self.width)
        .frame(maxHeight: maxHeight)
    }

    private var groups: some View {
        VStack(alignment: .leading, spacing: MonoSpacing.md) {
            islandGroup
            clipboardGroup
            commandGroup
            windowsGroup
            monitorGroup
            shelfGroup
            creativeGroup
        }
        .padding(MonoSpacing.md)
    }

    private var header: some View {
        HStack(spacing: MonoSpacing.sm) {
            MonoMarkGlyph(size: 16)
            Text(verbatim: "MONO").monoText(.headline).accessibilityAddTraits(.isHeader)
            Spacer()
            // The version informs: secondary, not tertiary (QA3-13).
            Text(verbatim: services.info.version)
                .monoText(.monoSmall, .secondary)
                .accessibilityLabel(Text("Version \(services.info.version)"))
        }
        .padding(.horizontal, MonoSpacing.lg)
        .frame(height: 40)
    }

    // MARK: Island

    private var showsIslandWidgets: Bool {
        services.island.isRunning && services.islandSettings.displayMode == .menuBarOnly
    }

    @ViewBuilder
    private var islandGroup: some View {
        let island = services.island
        VStack(alignment: .leading, spacing: MonoSpacing.sm) {
            QuickModuleRow(module: .island, modules: services.modules, detail: islandDetail)
            if showsIslandWidgets {
                // "Menu bar only": the Island lives here. The view tells the
                // Island while it is on screen, so widgets sample only then.
                IslandMenuBarView(handle: island, width: Self.width - 2 * MonoSpacing.md)
            } else if island.isRunning {
                // In French the two full titles are wider than the panel, and
                // pushed all of it past its left edge: the second one then
                // leaves out the name already written above it.
                ViewThatFits(in: .horizontal) {
                    islandActions(hideTitle: "Hide Island")
                    islandActions(hideTitle: "Hide")
                }
                .padding(.leading, QuickModuleRow.textInset)
            }
            failureLine(.island)
        }
    }

    private func islandActions(hideTitle: LocalizedStringKey) -> some View {
        let island = services.island
        return HStack(spacing: MonoSpacing.sm) {
            if island.isHiddenByUser {
                Button("Show Island") { island.restore() }
                    .buttonStyle(.mono(.secondary))
                    .fixedSize()
            } else {
                Button(island.state.isOpen ? "Close Island" : "Open Island") {
                    island.toggleExpanded()
                }
                .buttonStyle(.mono(.secondary))
                .fixedSize()
                Button(hideTitle) { island.dismiss() }
                    .buttonStyle(.mono(.quiet))
                    .fixedSize()
                    .accessibilityLabel(Text("Hide Island"))
            }
            Spacer(minLength: 0)
            MonoIconButton(symbol: "slider.horizontal.3", label: "Island settings") { openSettings(.island) }
        }
    }

    /// What the Island is doing, in a few words. `nil`: the state says it all.
    private var islandDetail: Text? {
        let island = services.island
        guard island.isRunning else { return nil }
        if services.islandSettings.displayMode == .menuBarOnly { return Text("In this panel") }
        if island.isHiddenByUser { return Text("Hidden") }
        if island.state.isOpen { return Text("Opened") }
        if let level = island.battery?.level { return Text("Battery \("\(level)%")") }
        return nil
    }

    // MARK: Clipboard

    @ViewBuilder
    private var clipboardGroup: some View {
        let clipboard = services.clipboard
        VStack(alignment: .leading, spacing: MonoSpacing.sm) {
            QuickModuleRow(
                module: .clipboard, modules: services.modules, detail: clipboardDetail,
                tone: clipboard.isRunning && !clipboard.storageHealth.canStore ? .critical
                    : clipboard.isRunning && (clipboard.availability != .available || clipboard.isPaused) ? .caution : nil
            )
            if clipboard.isRunning {
                HStack(spacing: MonoSpacing.sm) {
                    Button("Show History") { clipboard.showPanel() }
                        .buttonStyle(.mono(.secondary))
                        .fixedSize()
                    Spacer(minLength: 0)
                    MonoIconButton(
                        symbol: clipboard.isPaused ? "play.fill" : "pause.fill",
                        label: clipboard.isPaused ? "Resume Capture" : "Pause Capture",
                        isActive: clipboard.isPaused
                    ) {
                        clipboard.setPaused(!clipboard.isPaused, for: nil)
                    }
                    MonoIconButton(symbol: "slider.horizontal.3", label: "Clipboard settings") {
                        openSettings(.clipboard)
                    }
                }
                .padding(.leading, QuickModuleRow.textInset)
            }
            failureLine(.clipboard)
        }
    }

    private var clipboardDetail: Text? {
        let clipboard = services.clipboard
        // Off: what that means, not what the default is (it may have been
        // on before; what was recorded then is still in the history).
        guard clipboard.isRunning else { return Text("Records nothing") }
        if !clipboard.storageHealth.canStore { return Text("Copies are not being saved") }
        if clipboard.availability != .available { return Text("macOS is refusing access") }
        if clipboard.isPaused { return Text("Capture is paused") }
        return clipboard.itemCount == 0 ? Text("Nothing copied yet") : Text("\(clipboard.itemCount) items")
    }

    // MARK: Command

    @ViewBuilder
    private var commandGroup: some View {
        let command = services.command
        VStack(alignment: .leading, spacing: MonoSpacing.sm) {
            QuickModuleRow(
                module: .command, modules: services.modules, detail: commandDetail,
                tone: commandNeedsAttention ? .caution : nil
            )
            if command.isRunning {
                HStack(spacing: MonoSpacing.sm) {
                    Button("Open Palette") { surfaces?.openPalette() }
                        .buttonStyle(.mono(.secondary))
                        .fixedSize()
                    Spacer(minLength: 0)
                    MonoIconButton(symbol: "slider.horizontal.3", label: "Command settings") { openSettings(.command) }
                }
                .padding(.leading, QuickModuleRow.textInset)
            }
            failureLine(.command)
        }
    }

    /// The palette's shortcut as it is bound now, or that it has none.
    private var commandDetail: Text? {
        guard services.command.isRunning else { return nil }
        let binding = services.shortcuts.bindings.first { $0.id == .showCommandPalette }
        guard let combo = binding?.combo, binding?.status == .active else { return Text("No active shortcut") }
        let keys = KeyComboFormatter.symbols(for: combo)
        // Spaced, so "Space" does not run into the modifiers; VoiceOver
        // gets the same keys one by one.
        return Text(verbatim: keys.joined(separator: " "))
    }

    /// True when the palette is on with no shortcut that works: the row
    /// says so with a caution dot, and the button under it still opens it.
    private var commandNeedsAttention: Bool {
        guard services.command.isRunning else { return false }
        let binding = services.shortcuts.bindings.first { $0.id == .showCommandPalette }
        return binding?.combo == nil || binding?.status != .active
    }

    // MARK: Windows

    @ViewBuilder
    private var windowsGroup: some View {
        let windows = services.windows
        VStack(alignment: .leading, spacing: MonoSpacing.sm) {
            QuickModuleRow(
                module: .windows, modules: services.modules, detail: windowsDetail,
                tone: windows.isRunning && !windows.permission.isGranted ? .caution : nil
            )
            if windows.isRunning {
                HStack(spacing: MonoSpacing.sm) {
                    Button("Choose a Layout…") { layoutNotice = surfaces?.chooseLayout() }
                        .buttonStyle(.mono(.secondary))
                        .fixedSize()
                    Spacer(minLength: 0)
                    MonoIconButton(symbol: "slider.horizontal.3", label: "Windows settings") { openSettings(.windows) }
                }
                .padding(.leading, QuickModuleRow.textInset)
                if let layoutNotice {
                    Text(LocalizedStringKey(layoutNotice))
                        .monoText(.caption, .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, QuickModuleRow.textInset)
                }
            }
            failureLine(.windows)
        }
        // Read from the system each time the panel opens: the user may have
        // granted or withdrawn the permission since.
        .onAppear { if windows.isRunning { windows.refreshPermission() } }
    }

    private var windowsDetail: Text? {
        let windows = services.windows
        // Off: its shortcuts are released, which is what off changes for
        // the other applications.
        guard windows.isRunning else { return Text("Holds no shortcut") }
        return windows.permission.isGranted ? Text("Ready") : Text("Will ask for Accessibility")
    }

    // MARK: Monitor and Shelf

    private var monitorGroup: some View {
        toolGroup(
            .monitor, isRunning: services.monitor.isRunning,
            detail: services.monitor.isRunning ? Text("Ready") : Text("Reads nothing"),
            action: "Show Monitor", settingsLabel: "Monitor settings", section: .monitor
        ) { surfaces?.open { services.monitor.toggle() } }
    }

    private var shelfGroup: some View {
        let shelf = services.shelf
        return toolGroup(
            .shelf, isRunning: shelf.isRunning,
            detail: shelf.isRunning ? (shelf.itemCount == 0 ? Text("The Shelf is empty") : Text("\(shelf.itemCount) items")) : Text("Keeps nothing"),
            action: "Open the Shelf", settingsLabel: "Shelf settings", section: .shelf
        ) { surfaces?.open { shelf.showPanel() } }
    }

    private var creativeGroup: some View {
        let creative = services.creative
        return toolGroup(
            .creative, isRunning: creative.isRunning,
            detail: creative.isRunning ? Text("Ready") : Text("Holds no shortcut"),
            action: "Open Creative", settingsLabel: "Creative settings", section: .creative
        ) { surfaces?.open { creative.toggle() } }
    }

    /// A module with one panel to open.
    private func toolGroup(
        _ module: ModuleID, isRunning: Bool, detail: Text, action: LocalizedStringKey,
        settingsLabel: LocalizedStringKey, section: SettingsSection, perform: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: MonoSpacing.sm) {
            QuickModuleRow(module: module, modules: services.modules, detail: detail, tone: nil)
            if isRunning {
                HStack(spacing: MonoSpacing.sm) {
                    Button(action, action: perform).buttonStyle(.mono(.secondary)).fixedSize()
                    Spacer(minLength: 0)
                    MonoIconButton(symbol: "slider.horizontal.3", label: settingsLabel) { openSettings(section) }
                }
                .padding(.leading, QuickModuleRow.textInset)
            }
            failureLine(module)
        }
    }

    // MARK: Failure

    /// A module that could not start: the row says "Could not start" in
    /// red with its glyph; this line leads to the reason and the retry,
    /// which are in the module's pane.
    @ViewBuilder
    private func failureLine(_ module: ModuleID) -> some View {
        if case .failed = services.modules.state(of: module),
           let section = SettingsSection(rawValue: module.rawValue) {
            HStack(spacing: MonoSpacing.sm) {
                Button("See Why…") { openSettings(section) }
                    .buttonStyle(.mono(.secondary))
                    .fixedSize()
                    .accessibilityLabel(Text("See why \(Text(LocalizedStringKey(section.title))) could not start"))
                Spacer(minLength: 0)
            }
            .padding(.leading, QuickModuleRow.textInset)
        }
    }

    // MARK: Planned

    /// The modules that do not exist yet, on one line: named, not pretended.
    @ViewBuilder
    private var planned: some View {
        let names = services.modules.descriptors
            .filter { $0.availability != .available }
            .map { NSLocalizedString($0.title, comment: "") }
        if !names.isEmpty {
            VStack(alignment: .leading, spacing: MonoSpacing.xs) {
                Text("In development").monoText(.overline, .secondary)
                Text(verbatim: names.joined(separator: " · "))
                    .monoText(.caption, .secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, MonoSpacing.lg)
            .padding(.vertical, MonoSpacing.snug)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }

    private var footer: some View {
        HStack(spacing: MonoSpacing.sm) {
            Button {
                openSettings(nil)
            } label: {
                HStack(spacing: MonoSpacing.tight) {
                    MonoIcon("gearshape", scale: .small)
                    Text("MONO Control…")
                }
            }
            .buttonStyle(.mono(.quiet))
            .keyboardShortcut(",", modifiers: .command)
            Spacer()
            Button("Quit", action: quit)
                .buttonStyle(.mono(.quiet))
                .keyboardShortcut("q", modifiers: .command)
        }
        .padding(.horizontal, MonoSpacing.sm + 2)
        .padding(.vertical, MonoSpacing.sm)
    }
}

/// One module that exists: its mark, its name, its real state and a few
/// words about what it is doing, and its switch.
struct QuickModuleRow: View {
    let module: ModuleID
    let modules: ModuleManager
    var detail: Text?
    /// Overrides the tone of the state (a running module that needs attention).
    var tone: MonoTone?

    /// Where the row's text starts: the actions under it line up with it.
    static let textInset: CGFloat = MonoMetrics(.regular).rowLeadingSize + MonoSpacing.snug

    var body: some View {
        let state = modules.state(of: module)
        let descriptor = modules.descriptors.first { $0.id == module }
        let title = LocalizedStringKey(descriptor?.title ?? module.rawValue)
        HStack(spacing: MonoSpacing.snug) {
            HStack(spacing: MonoSpacing.snug) {
                MonoRowIcon(descriptor?.symbolName ?? "square")
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).monoText(.bodyEmphasised)
                    HStack(spacing: MonoSpacing.xs) {
                        // The dot repeats the words next to it; a failure
                        // also gets a glyph, so it is not told by red alone.
                        if state.statusKind == .critical || tone == .critical {
                            // The darker red of tone text: 3:1 and more on
                            // the window in light, which system red is not.
                            MonoIcon(MonoTone.critical.symbol, scale: .small)
                                .foregroundStyle(MonoTheme.standard.criticalText)
                        } else {
                            StatusDot(tone: tone ?? state.statusKind.tone)
                        }
                        statusLine(state).monoText(.caption, .secondary).lineLimit(1)
                    }
                }
            }
            // The name and the state are one element; the switch is its
            // own, named after the module (QA-U5).
            .accessibilityElement(children: .combine)
            Spacer(minLength: MonoSpacing.sm)
            MonoToggle(title, isOn: Binding(
                get: { modules.isEnabled(module) },
                set: { enabled in Task { await modules.setEnabled(module, enabled) } }
            ))
        }
    }

    private func statusLine(_ state: ModuleState) -> Text {
        QuickModuleRow.statusLine(state, detail: detail, isProblem: tone == .critical)
    }

    /// The state in words, then what the module is doing: for a module that
    /// runs and for one that is off. In between (starting, failed…) the
    /// state is the whole message. A running module with a problem says
    /// the problem alone: "Running" in front of it would push it off the
    /// line, and is not what matters.
    static func statusLine(_ state: ModuleState, detail: Text?, isProblem: Bool = false) -> Text {
        guard let detail, state == .running || state == .disabled else { return state.label }
        if isProblem { return detail }
        return state.label + Text(verbatim: " · ") + detail
    }
}

extension ModuleState {
    /// A short, honest description of the state.
    var label: Text {
        switch self {
        case .unavailable(let iteration): Text("In development · iteration \(iteration)")
        case .disabled: Text("Off")
        case .starting: Text("Starting…")
        case .running: Text("Running")
        case .stopping: Text("Stopping…")
        case .blocked(.missingPermissions): Text("Waiting for permission")
        case .blocked(.dependencyNotRunning): Text("Waiting for another module")
        case .failed: Text("Could not start")
        case .suspended: Text("Paused")
        }
    }

    var statusKind: MonoStatusKind {
        switch self {
        case .running: .positive
        case .starting, .stopping, .blocked, .suspended: .warning
        case .failed: .critical
        case .disabled, .unavailable: .neutral
        }
    }
}

/// What the quick panel's buttons do for Command and Windows: open the
/// palette, open the layout picker. The quick panel is itself a key window,
/// so it closes first and the panel opens once it is gone: two MONO
/// surfaces never hold the keyboard together.
@MainActor
struct QuickPanelSurfaces {
    let services: AppServices
    /// Closes the quick panel now.
    let closePanel: @MainActor () -> Void

    /// Any other panel of MONO: it opens once this one is gone.
    func open(_ show: @MainActor () -> Void) {
        closePanel()
        show()
    }

    func openPalette() {
        closePanel()
        services.command.show()
    }

    /// Opens the layout picker over the window in front, or Windows' own
    /// explanation when the Accessibility permission is missing.
    ///
    /// When there is nothing to place (no window in front, MONO in front),
    /// nothing would open: the quick panel then stays and shows the reason,
    /// which is returned (an English key). `nil`: something opened.
    @discardableResult
    func chooseLayout() -> String? {
        let registry = services.modules.actions
        if case .unavailable(let reason) = registry.availability(of: WindowsModule.ActionID.showPicker) {
            return reason
        }
        closePanel()
        switch services.windows.showPicker() {
        case .success, .permissionRequired, .cancelled:
            // The picker, or the explanation of the permission, is up.
            return nil
        case .unavailable(let reason):
            return reason
        case .failed(let message):
            return message
        }
    }
}

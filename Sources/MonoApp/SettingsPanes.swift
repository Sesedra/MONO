// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import MonoIsland
import MonoPermissions
import MonoShortcuts
import MonoStorage
import SwiftUI

// MARK: - General

struct GeneralPane: View {
    let services: AppServices
    weak var actions: (any AppActions)?

    var body: some View {
        @Bindable var settings = services.settings
        let loginItem = services.loginItem

        SettingsForm {
            Section("Startup") {
                SettingsRow("Launch at login", subtitle: "Start MONO when you log in to this Mac.") {
                    MonoToggle("Launch at login", isOn: Binding(
                        get: { loginItem.isOn },
                        set: { loginItem.setEnabled($0) }
                    ))
                    .disabled(loginItem.status == .unavailable)
                }
                switch loginItem.status {
                case .requiresApproval:
                    SettingsRow("Approval needed", subtitle: "Allow MONO in System Settings ▸ General ▸ Login Items.", symbol: "exclamationmark.circle") {
                        Button("Open Login Items") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
                        }
                        .buttonStyle(.mono(.secondary))
                    }
                case .unavailable:
                    SettingsRow("Unavailable in this build", subtitle: "Launch at login works when MONO runs from MONO.app.", symbol: "info.circle")
                default:
                    EmptyView()
                }
                if let error = loginItem.lastError {
                    ErrorStateView(title: "Launch at login could not be changed", message: error)
                }
            }

            Section("Menu bar") {
                SettingsRow(
                    "Show menu bar icon",
                    subtitle: "When hidden, MONO Control stays within reach: its shortcut, the Command palette, or opening MONO again from Finder."
                ) {
                    MonoToggle("Show menu bar icon", isOn: $settings.showMenuBarIcon)
                }
            }

            Section("Language") {
                SettingsRow("Language", subtitle: "MONO is available in English and French.") {
                    Picker("Language", selection: $settings.language) {
                        Text("System").tag(AppLanguage.system)
                        Text(verbatim: "English").tag(AppLanguage.english)
                        Text(verbatim: "Français").tag(AppLanguage.french)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                if LanguageApplier.needsRelaunch(for: settings.language) {
                    SettingsRow("Relaunch to apply", subtitle: "The new language is used the next time MONO starts.", symbol: "arrow.clockwise") {
                        Button("Relaunch MONO") { actions?.relaunch() }
                            .buttonStyle(.mono(.secondary))
                            .disabled(!services.info.isBundled)
                    }
                }
            }

            Section("Welcome") {
                SettingsRow("Welcome tour", subtitle: "See the introduction again.") {
                    Button("Show Welcome") { actions?.showOnboarding() }
                        .buttonStyle(.mono(.secondary))
                }
            }
        }
        .onAppear { loginItem.refresh() }
    }
}

// MARK: - Appearance

struct AppearancePane: View {
    @Bindable var settings: AppSettings
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    var body: some View {
        SettingsForm {
            Section("Theme") {
                SettingsRow("Appearance", subtitle: "Applies to MONO's windows. The Island is always black, like the notch.") {
                    MonoSegmentedControl("Appearance", selection: $settings.appearance, options: [
                        (AppAppearance.system, "System"),
                        (AppAppearance.light, "Light"),
                        (AppAppearance.dark, "Dark"),
                    ])
                }
            }

            Section("Motion") {
                SettingsRow(
                    "Animations",
                    subtitle: systemReduceMotion
                        ? "Reduce Motion is on in macOS Accessibility. MONO follows it."
                        : "Reduced replaces movement and scaling with short fades."
                ) {
                    MonoSegmentedControl("Animations", selection: $settings.motion, options: [
                        (MonoMotionPreference.system, "System"),
                        (MonoMotionPreference.reduced, "Reduced"),
                    ])
                }
            }

            Section("Transparency") {
                SettingsRow(
                    "Materials",
                    subtitle: systemReduceTransparency
                        ? "Reduce Transparency is on in macOS Accessibility. MONO follows it."
                        : "Reduced makes MONO's panels, the menu bar panel and this window's sidebar solid. Title bars and menus stay the system's."
                ) {
                    MonoSegmentedControl("Materials", selection: $settings.transparency, options: [
                        (MonoTransparencyPreference.system, "System"),
                        (MonoTransparencyPreference.reduced, "Reduced"),
                    ])
                }
            }
        }
    }
}

// MARK: - Island

struct IslandPane: View {
    let services: AppServices
    let navigation: SettingsNavigation
    @ViewState private var screens: [ScreenDescriptor] = []

    var body: some View {
        @Bindable var island = services.islandSettings
        let modules = services.modules
        let hasNotch = screens.contains(where: \.hasNotch)

        SettingsForm {
            Section {
                ModuleSwitchRow(
                    module: .island, modules: modules,
                    failureTitle: "The Island could not start"
                )
            }

            Section {
                IslandModePicker(selection: $island.displayMode)
                SettingsRow("Screen", subtitle: "Automatic prefers the display with a notch, then the main display.") {
                    Picker("Screen", selection: $island.screenPreference) {
                        Text("Automatic").tag(IslandScreenPreference.automatic)
                        Text("Display in use").tag(IslandScreenPreference.active)
                        ForEach(IslandPaneSupport.screenChoices(screens: screens, current: island.screenPreference), id: \.preference) { choice in
                            if choice.isConnected {
                                Text(verbatim: choice.name).tag(choice.preference)
                            } else {
                                Text("Saved display (not connected)").tag(choice.preference)
                            }
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(island.displayMode == .menuBarOnly)
                }
            } header: {
                Text("Display")
            } footer: {
                SettingsFootnote(
                    hasNotch
                        ? "A display with a notch is connected: the Island wraps around its camera housing."
                        : "No connected display has a notch: the Island is a tab on the top edge of the screen."
                )
            }

            if island.displayMode == .auto {
                Section {
                    ForEach(IslandDisplayKind.allCases, id: \.self) { kind in
                        SettingsRow(IslandPaneSupport.title(of: kind), subtitle: IslandPaneSupport.detail(of: kind)) {
                            Picker(IslandPaneSupport.title(of: kind), selection: Binding(
                                get: { island.behavior(on: kind) },
                                set: { island.setBehavior($0, on: kind) }
                            )) {
                                ForEach(IslandDisplayBehavior.allCases, id: \.self) { behavior in
                                    Text(IslandPaneSupport.title(of: behavior)).tag(behavior)
                                }
                            }
                            .labelsHidden()
                            .fixedSize()
                        }
                    }
                } header: {
                    Text("Each kind of display")
                } footer: {
                    SettingsFootnote("Automatic shows a mark at rest, beside the camera only where the menus leave room, and nothing over a full-screen app.")
                }
            }

            Section("Behaviour") {
                SettingsRow("Open", subtitle: "A click always opens the Island.") {
                    MonoSegmentedControl("Open", selection: $island.openTrigger, options: [
                        (IslandOpenTrigger.hover, "On hover"),
                        (IslandOpenTrigger.click, "On click"),
                    ])
                }
                SettingsRow("Hover delay", subtitle: "How long the pointer must rest on the Island before it opens.") {
                    SettingsSlider(
                        "Hover delay",
                        value: Binding(
                            get: { Double(island.hoverDelayMilliseconds) },
                            set: { island.hoverDelayMilliseconds = Int($0.rounded()) }
                        ),
                        in: Double(IslandConfiguration.hoverDelayRange.lowerBound)...Double(IslandConfiguration.hoverDelayRange.upperBound),
                        step: 10,
                        valueText: Text("\(island.hoverDelayMilliseconds) ms")
                    )
                    .disabled(island.openTrigger == .click)
                }
                SettingsRow("At rest", subtitle: "What the Island shows when you are not using it.") {
                    MonoSegmentedControl("At rest", selection: $island.restingStyle, options: [
                        (IslandRestingStyle.compact, "What is under way"),
                        (IslandRestingStyle.minimal, "Nothing"),
                    ])
                }
                SettingsRow("Density", subtitle: "How much room the widgets take when the Island is open.") {
                    MonoSegmentedControl("Density", selection: $island.density, options: [
                        (IslandDensity.compact, "Compact"),
                        (IslandDensity.regular, "Regular"),
                        (IslandDensity.comfortable, "Comfortable"),
                    ])
                }
                SettingsRow("Split into pages", subtitle: "With many widgets, the Island stays short: swipe sideways with two fingers, or click the dots.") {
                    MonoToggle("Split into pages", isOn: $island.splitsIntoPages)
                }
            }

            Section {
                IslandWidgetList(settings: island, registry: services.island.widgets)
            } header: {
                Text("Widgets")
            } footer: {
                SettingsFootnote("Drag a widget, or use its arrows, to change the order in the open Island. At rest, the Island shows a mark for what is under way: charging, music, a timer, an event, the Shelf.")
            }

            Section("Activities") {
                SettingsRow("Duration", subtitle: "How long an activity stays on the Island.") {
                    SettingsSlider(
                        "Duration",
                        value: $island.activityDuration,
                        in: IslandConfiguration.activityDurationRange,
                        step: 0.1,
                        valueText: Text("\(island.activityDuration, specifier: "%.1f") s")
                    )
                }
                SettingsRow("Silent mode", subtitle: "Show only critical activities, such as a very low battery.") {
                    MonoToggle("Silent mode", isOn: $island.isSilent)
                }
                SettingsRow("Charger activity", subtitle: "Animate briefly when the charger is connected or disconnected.") {
                    MonoToggle("Charger activity", isOn: $island.showsPowerActivity)
                }
            }

            Section("Shortcut") {
                SettingsRow("Toggle Island", subtitle: "Change it in Shortcuts.") {
                    HStack(spacing: MonoSpacing.sm) {
                        if let binding = services.shortcuts.bindings.first(where: { $0.id == .toggleIsland }),
                           let combo = binding.combo {
                            ShortcutBadge(KeyComboFormatter.symbols(for: combo))
                        }
                        Button("Shortcuts…") { navigation.selection = .shortcuts }
                            .buttonStyle(.mono(.secondary))
                    }
                }
            }
        }
        .onAppear { screens = ScreenDescriptor.current() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = ScreenDescriptor.current()
        }
    }
}

// MARK: Island pane parts

/// A slider with its value written beside it in tabular digits, so the row
/// does not move while the value changes.
struct SettingsSlider: View {
    let label: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let valueText: Text

    init(
        _ label: LocalizedStringKey, value: Binding<Double>, in range: ClosedRange<Double>,
        step: Double, valueText: Text
    ) {
        self.label = label
        _value = value
        self.range = range
        self.step = step
        self.valueText = valueText
    }

    var body: some View {
        HStack(spacing: MonoSpacing.sm) {
            Slider(value: $value, in: range, step: step)
                .labelsHidden()
                .frame(width: 140)
                .accessibilityLabel(label)
                // The figure and its unit, which VoiceOver would otherwise
                // read as a bare fraction of the track (QA3-16).
                .accessibilityValue(valueText)
            valueText
                .monoText(.metricSmall, .secondary)
                .frame(width: 56, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }
}

/// The display mode, as five choices that each say what they do in one line.
/// A radio group: one is always selected, and the selected one is marked by
/// a filled check as well as by its fill.
struct IslandModePicker: View {
    @Binding var selection: IslandDisplayMode
    /// Tighter rows, for the welcome tour.
    var isCompact = false

    var body: some View {
        VStack(spacing: MonoSpacing.xxs) {
            ForEach(IslandDisplayMode.allCases, id: \.self) { mode in
                IslandModeRow(mode: mode, isSelected: mode == selection, isCompact: isCompact) {
                    selection = mode
                }
            }
        }
        // The rows carry their own padding: line their text up with the form's.
        .padding(.horizontal, -MonoSpacing.sm)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Mode")
    }
}

private struct IslandModeRow: View {
    let mode: IslandDisplayMode
    let isSelected: Bool
    let isCompact: Bool
    let action: () -> Void
    @Environment(\.monoTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: MonoSpacing.md) {
                IslandModeGlyph(mode: mode)
                VStack(alignment: .leading, spacing: 1) {
                    Text(mode.title).monoText(.bodyEmphasised)
                    Text(mode.explanation)
                        .monoText(.caption, .secondary)
                        .lineLimit(isCompact ? 1 : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: MonoSpacing.sm)
                MonoIcon(isSelected ? "checkmark.circle.fill" : "circle", scale: .medium)
                    .foregroundStyle(isSelected ? theme.textPrimary : theme.textTertiary)
            }
            .padding(.horizontal, MonoSpacing.sm)
            .padding(.vertical, isCompact ? 3 : MonoSpacing.tight)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.monoPressable(radius: MonoRadius.sm + 2, role: .plain, isSelected: isSelected, pressScale: MonoPressScale.surface))
        .accessibilityLabel(Text(mode.title))
        .accessibilityValue(Text(mode.explanation))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A small picture of the top of a display with the Island as the mode
/// places it. Drawn, so it stays one colour and sharp at this size.
struct IslandModeGlyph: View {
    let mode: IslandDisplayMode
    @Environment(\.monoTheme) private var theme

    private static let size = CGSize(width: 44, height: 28)

    var body: some View {
        ZStack(alignment: .top) {
            // The display.
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(theme.textTertiary, lineWidth: 1)
            switch mode {
            case .auto:
                // Around a housing that may or may not be there.
                tab(width: 26).fill(theme.textPrimary)
                tab(width: 9, height: 4).fill(theme.textTertiary)
            case .notch:
                // Around the housing: two wings, hardware in the middle.
                tab(width: 26).fill(theme.textPrimary)
                tab(width: 11, height: 6).fill(theme.background)
                tab(width: 11, height: 6).strokeBorder(theme.textTertiary, lineWidth: 1)
            case .floating:
                tab(width: 18).fill(theme.textPrimary)
            case .onDemand:
                // There only when called.
                tab(width: 18)
                    .strokeBorder(theme.textSecondary, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
            case .menuBarOnly:
                // No Island: a mark in the menu bar.
                HStack {
                    Spacer()
                    Circle().fill(theme.textPrimary).frame(width: 5, height: 5)
                }
                .padding(.trailing, 6)
                .padding(.top, 4)
                Rectangle().fill(theme.textTertiary).frame(height: 1).padding(.top, 12).padding(.horizontal, 1)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .accessibilityHidden(true)
    }

    /// A shape hanging from the top edge, rounded below.
    private func tab(width: CGFloat, height: CGFloat = 6) -> some InsettableShape {
        IslandModeTab(width: width, height: height)
    }
}

private struct IslandModeTab: InsettableShape {
    let width: CGFloat
    let height: CGFloat
    var inset: CGFloat = 0

    func inset(by amount: CGFloat) -> IslandModeTab {
        var shape = self
        shape.inset += amount
        return shape
    }

    func path(in rect: CGRect) -> Path {
        let frame = CGRect(x: rect.midX - width / 2, y: rect.minY, width: width, height: height)
            .insetBy(dx: inset, dy: inset)
        return UnevenRoundedRectangle(
            topLeadingRadius: 0, bottomLeadingRadius: 3, bottomTrailingRadius: 3, topTrailingRadius: 0,
            style: .continuous
        ).path(in: frame)
    }
}

/// The Island's widgets in the user's order: a grip to drag, what the widget
/// shows, arrows that do the same as dragging (for the keyboard and for
/// VoiceOver), and a switch.
struct IslandWidgetList: View {
    @Bindable var settings: IslandSettings
    let registry: IslandWidgetRegistry
    @Environment(\.monoMetrics) private var metrics
    @Environment(\.monoReduceMotion) private var reduceMotion
    /// The widget being dragged, and how far it is from its slot.
    @ViewState private var lifted: IslandWidgetID?
    @ViewState private var liftOffset: CGFloat = 0
    /// Rows the dragged widget has already been moved by during this drag.
    @ViewState private var appliedSteps = 0

    var body: some View {
        let ordered = registry.resolved(order: settings.widgetOrder, disabled: [])
        let identifiers = ordered.map(\.id)
        let rowHeight = metrics.rowHeightTwoLine
        VStack(spacing: 0) {
            ForEach(Array(ordered.enumerated()), id: \.element.id) { index, widget in
                HStack(spacing: MonoSpacing.xs) {
                    MonoReorderableRow(
                        LocalizedStringKey(widget.title), subtitle: widget.id.settingsSummary,
                        symbol: widget.symbolName,
                        isOn: Binding(
                            get: { settings.isWidgetEnabled(widget) },
                            set: { settings.setWidget(widget.id, enabled: $0) }
                        ),
                        isLifted: lifted == widget.id
                    ) {
                        // Each arrow names its widget: five "Move up" in a
                        // row cannot be told apart in the rotor (QA3-15).
                        MonoIconButton(
                            symbol: "chevron.up", label: "Move \(Text(LocalizedStringKey(widget.title))) up", size: .small
                        ) {
                            settings.moveWidget(widget.id, by: -1, in: identifiers)
                        }
                        .disabled(index == 0)
                        MonoIconButton(
                            symbol: "chevron.down", label: "Move \(Text(LocalizedStringKey(widget.title))) down", size: .small
                        ) {
                            settings.moveWidget(widget.id, by: 1, in: identifiers)
                        }
                        .disabled(index == ordered.count - 1)
                    }
                }
                .frame(height: rowHeight)
                .offset(y: lifted == widget.id ? liftOffset : 0)
                .zIndex(lifted == widget.id ? 1 : 0)
                // The grip is the leading 28 points of the row.
                .overlay(alignment: .leading) {
                    Color.clear
                        .frame(width: 28, height: rowHeight)
                        .contentShape(Rectangle())
                        .gesture(drag(widget.id, rowHeight: rowHeight))
                }
                .accessibilityElement(children: .contain)
                .accessibilityAction(named: Text("Move up")) {
                    settings.moveWidget(widget.id, by: -1, in: identifiers)
                }
                .accessibilityAction(named: Text("Move down")) {
                    settings.moveWidget(widget.id, by: 1, in: identifiers)
                }
                if index < ordered.count - 1 {
                    MonoSeparator(inset: MonoReorderableRowLayout.textInset(for: metrics), hairline: true)
                }
            }
        }
        .padding(.horizontal, -MonoSpacing.sm)
        // The others make room as the order changes.
        .animation(MonoMotion.layout.animation(reduceMotion: reduceMotion), value: identifiers)
    }

    /// Dragging the grip: each time the row has travelled one row's height,
    /// the widget moves one place (the same call as the arrows).
    private func drag(_ id: IslandWidgetID, rowHeight: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                if lifted != id {
                    lifted = id
                    appliedSteps = 0
                }
                let wanted = Int((value.translation.height / rowHeight).rounded())
                if wanted != appliedSteps {
                    let step = wanted > appliedSteps ? 1 : -1
                    // The order as displayed right now, not as it was when
                    // the drag began.
                    let before = registry.resolved(order: settings.widgetOrder, disabled: []).map(\.id)
                    let after = IslandSettings.reordered(before, moving: id, by: step)
                    // At either end the order does not change: stay put.
                    if after != before {
                        settings.moveWidget(id, by: step, in: before)
                        appliedSteps += step
                    }
                }
                liftOffset = value.translation.height - CGFloat(appliedSteps) * rowHeight
            }
            .onEnded { _ in
                withAnimation(MonoMotion.layout.animation(reduceMotion: reduceMotion)) {
                    lifted = nil
                    liftOffset = 0
                }
                appliedSteps = 0
            }
    }
}

extension IslandWidgetID {
    /// One line that says what the widget shows, for the list in settings.
    var settingsSummary: LocalizedStringKey? {
        switch self {
        case .battery: "Level, charging and time estimate"
        case .nowPlaying: "Music or Spotify, with controls once allowed"
        case .calendar: "Your next event, once Calendar access is allowed"
        case .system: "Processor, memory and storage"
        case .clipboard: "The latest item of the history"
        case .year: "How much of the year is gone, in cut paper"
        case .clock: "Hands for arms. It sleeps at night"
        case .flipCalendar: "Today's date. The leaf falls once a day"
        case .coin: "A fair toss for small decisions"
        case .lookAway: "A pause for your eyes, once you start it"
        case .weather: "The sky of a town you choose. Uses the Internet once you allow it"
        default: nil
        }
    }
}

/// What the screen picker offers: the connected displays, plus the saved one
/// when it is not connected (so the picker never shows an empty selection).
enum IslandPaneSupport {
    static func title(of kind: IslandDisplayKind) -> LocalizedStringKey {
        switch kind {
        case .housing: "With a notch"
        case .builtIn: "Built-in, without a notch"
        case .external: "External"
        }
    }

    static func detail(of kind: IslandDisplayKind) -> LocalizedStringKey {
        switch kind {
        case .housing: "Around the camera, on any Mac that has one."
        case .builtIn: "The Mac's own display when it has no notch."
        case .external: "Monitors, also when the lid is closed."
        }
    }

    static func title(of behavior: IslandDisplayBehavior) -> LocalizedStringKey {
        switch behavior {
        case .automatic: "Automatic"
        case .compact: "Always show the mark"
        case .quiet: "Discreet"
        case .onDemand: "On demand"
        case .off: "Off"
        }
    }

    struct ScreenChoice: Equatable {
        let preference: IslandScreenPreference
        let name: String
        let isConnected: Bool
    }

    static func screenChoices(screens: [ScreenDescriptor], current: IslandScreenPreference) -> [ScreenChoice] {
        var choices: [ScreenChoice] = []
        for screen in screens {
            guard let uuid = screen.uuid else { continue }
            let preference = IslandScreenPreference.display(uuid: uuid)
            guard !choices.contains(where: { $0.preference == preference }) else { continue }
            choices.append(ScreenChoice(preference: preference, name: screen.name, isConnected: true))
        }
        if case .display = current, !choices.contains(where: { $0.preference == current }) {
            choices.append(ScreenChoice(preference: current, name: "", isConnected: false))
        }
        return choices
    }
}

extension IslandDisplayMode {
    var title: LocalizedStringKey {
        switch self {
        case .auto: "Automatic"
        case .notch: "Notch only"
        case .floating: "Floating tab"
        case .onDemand: "On demand"
        case .menuBarOnly: "Menu bar only"
        }
    }

    var explanation: LocalizedStringKey {
        switch self {
        case .auto: "Around the notch when there is one, a tab at the top otherwise."
        case .notch: "Only on a display with a notch. Hidden everywhere else."
        case .floating: "A tab at the top centre of the main display."
        case .onDemand: "Nothing at rest. It appears for activities and when you call it."
        case .menuBarOnly: "No Island on screen. Its widgets are in the menu bar panel."
        }
    }
}

// MARK: - Permissions

struct PermissionsPane: View {
    let permissions: PermissionCenter
    let modules: ModuleManager
    /// Opens the pane of System Settings for one permission.
    let openSystemSettings: @MainActor (PermissionKind) -> Void

    var body: some View {
        SettingsForm {
            Section {
                SettingsRow(
                    "Nothing is asked until you need it",
                    subtitle: "macOS asks at the moment you first use what needs a permission. You can refuse, and everything else in MONO keeps working.",
                    symbol: "checkmark.shield"
                )
            }

            Section {
                // Only what this version uses: a row and a button for a
                // permission MONO never asks for would invite granting it.
                ForEach(PermissionKind.allCases.filter { !PermissionCopy.users(of: $0).isEmpty }) { kind in
                    let info = PermissionInfo.info(for: kind)
                    VStack(alignment: .leading, spacing: MonoSpacing.xs) {
                        PermissionStateRow(
                            title: LocalizedStringKey(info.title),
                            rationale: LocalizedStringKey(PermissionCopy.rationale(for: kind)),
                            symbol: info.symbolName,
                            state: permissions.status(of: kind).displayState
                        ) {
                            openSystemSettings(kind)
                        }
                        if let note = usageNote(for: kind) {
                            Text(note)
                                .monoText(.captionEmphasised, .secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                // Under the words of the row, not its glyph.
                                .padding(.leading, 20 + MonoSpacing.md)
                        }
                    }
                    .padding(.vertical, MonoSpacing.xxs)
                }
            } header: {
                Text("Current state on this Mac")
            } footer: {
                SettingsFootnote("You grant or withdraw each one in System Settings; MONO cannot. macOS also asks before the Island controls Music or Spotify: that choice is listed under Privacy & Security ▸ Automation. MONO uses no other permission.")
            }
        }
        .onAppear { permissions.refresh() }
    }

    /// Who uses the permission now, in a sentence, when that is worth a
    /// line of its own: a module that is off does not use what it would.
    private func usageNote(for kind: PermissionKind) -> LocalizedStringKey? {
        guard kind == .accessibility else { return nil }
        if !modules.isEnabled(.windows) {
            // Granted earlier, it still serves the resting Island (D55).
            if permissions.status(of: kind).isGranted, modules.isEnabled(.island) {
                return "Windows is off. The Island uses the permission to see where the menus are."
            }
            return "Windows is off: nothing in MONO uses this permission at the moment."
        }
        return permissions.status(of: kind).isGranted
            ? "Windows is on and can place windows."
            : "Windows is on. It will ask the first time you place a window, and works without it for everything else."
    }
}

extension PermissionStatus {
    var displayState: MonoPermissionDisplayState {
        switch self {
        case .granted: .granted
        case .denied: .denied
        case .notGranted: .notGranted
        case .notDetermined: .notDetermined
        }
    }
}

// MARK: - Privacy

struct PrivacyPane: View {
    let services: AppServices
    weak var actions: (any AppActions)?
    let openConnections: () -> Void
    @ViewState private var inventory: [LocalDataLocations.Item] = []
    @ViewState private var isConfirmingErase = false
    @ViewState private var eraseError: String?

    var body: some View {
        SettingsForm {
            Section("How MONO treats your data") {
                SettingsRow("Local first", subtitle: "MONO stores what it keeps in your account on this Mac. Nothing leaves it but what you turn on in Connections. Your own backups and snapshots may copy those files.", symbol: "internaldrive")
                SettingsRow("No telemetry", subtitle: "MONO collects no analytics, no usage data and no crash reports.", symbol: "chart.bar.xaxis")
                SettingsRow(
                    "Internet only where you say so", subtitle: connectionsNote,
                    symbol: isConnected ? "network" : "network.slash"
                ) {
                    Button("Connections…", action: openConnections).buttonStyle(.mono(.secondary))
                }
                SettingsRow("Clipboard is your decision", subtitle: "It is off until you turn it on. MONO sends its history nowhere, does not encrypt it, and removes it from its own files when you clear it.", symbol: "doc.on.clipboard")
                SettingsRow("Command remembers identifiers only", subtitle: "Which applications and commands you pinned or used recently, by identifier, so they come first. What you type, file names and results are never stored or logged.", symbol: "command")
                SettingsRow("Windows reads positions only", subtitle: "The position and size of the windows it places, and where the menus are, for the resting Island. Never a title or a content. A work profile stores the applications you chose, by identifier, with a layout.", symbol: "macwindow.on.rectangle")
            }

            Section {
                ForEach(inventory) { item in
                    SettingsRow(LocalizedStringKey(item.title), subtitle: LocalizedStringKey(item.url.path.abbreviatingHome)) {
                        HStack(spacing: MonoSpacing.sm) {
                            Text(verbatim: item.byteCount.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—")
                                .font(MonoFont.metric(size: 12))
                                .foregroundStyle(MonoColor.textSecondary)
                            MonoIconButton(
                                symbol: "folder", label: "Show \(Text(LocalizedStringKey(item.title))) in Finder"
                            ) {
                                NSWorkspace.shared.activateFileViewerSelecting([item.url.existingAncestor])
                            }
                        }
                    }
                }
            } header: {
                Text("Stored on this Mac")
            } footer: {
                SettingsFootnote("Preferences hold your settings, your shortcuts, Command's favourites and recents, and Windows' work profiles. Clipboard history is stored in the Application data folder shown here, with its images. Nothing is recorded while Clipboard is off; what was recorded before stays there until you clear it.")
            }

            Section {
                SettingsRow(
                    "Erase all local data",
                    subtitle: "Removes MONO's preferences, shortcuts and stored files, then relaunches MONO as new. Copies in backups or snapshots are not MONO's to remove."
                ) {
                    Button("Erase…") { isConfirmingErase = true }
                        .buttonStyle(.mono(.secondary))
                }
                if let eraseError {
                    ErrorStateView(title: "Local data could not be erased", message: eraseError)
                }
            }
        }
        .onAppear { inventory = services.locations.inventory() }
        .confirmationDialog("Erase all of MONO's local data?", isPresented: $isConfirmingErase) {
            Button("Erase and Relaunch", role: .destructive) { erase() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your settings and shortcuts return to their defaults, and MONO removes its clipboard history, Command's favourites and recents, and Windows' work profiles. This cannot be undone.")
        }
    }

    private var isConnected: Bool { ConnectedCatalog.all.contains(where: services.connectedConsent.isAllowed) }

    private var connectionsNote: LocalizedStringKey {
        isConnected
            ? "Some features are on. Connections says what each one sends, and to whom."
            : "Every connected feature is off: MONO makes no connection of any kind."
    }

    private func erase() {
        do {
            try services.eraseLocalData()
            actions?.relaunch()
        } catch {
            eraseError = error.localizedDescription
        }
    }
}

private extension String {
    var abbreviatingHome: String { (self as NSString).abbreviatingWithTildeInPath }
}

private extension URL {
    /// The URL itself if it exists, else its closest existing parent (for "Show in Finder").
    var existingAncestor: URL {
        var url = self
        while !FileManager.default.fileExists(atPath: url.path), url.path != "/" {
            url = url.deletingLastPathComponent()
        }
        return url
    }
}

// MARK: - About

struct AboutPane: View {
    let info: AppInfo
    /// Read when the button is pressed, never before.
    let details: @MainActor () -> String
    @ViewState private var isCopied = false

    private static let studied = [
        "boring.notch", "Maccy", "Rectangle", "Stats", "Ice", "DockDoor", "Pika", "Hammerspoon", "Pearcleaner",
    ]

    var body: some View {
        SettingsForm {
            Section {
                HStack(spacing: MonoSpacing.lg) {
                    MonoMarkGlyph(size: 44)
                    VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                        Text(verbatim: "MONO").font(MonoFont.display)
                        Text(verbatim: "Less apps. More possibilities.")
                            .font(MonoFont.body)
                            .foregroundStyle(MonoColor.textSecondary)
                        Text("An independent, free and open source project, created by Sedra Rabe in Madagascar.")
                            .font(MonoFont.caption)
                            .foregroundStyle(MonoColor.textSecondary)
                    }
                }
                .padding(.vertical, MonoSpacing.sm)
            }

            Section {
                SettingsValueRow("Version", value: info.version, technical: true)
                SettingsValueRow("Build", value: info.build, technical: true)
                SettingsValueRow("Identifier", value: info.bundleIdentifier, technical: true)
                SettingsRow(
                    "Something does not work?",
                    subtitle: "Opens a public form on GitHub in your browser, with the versions of MONO and macOS and the kind of processor filled in. You need a GitHub account, and nothing is published until you submit it.",
                    symbol: "ladybug"
                ) {
                    Button("Report a Problem…") {
                        if let form = ProblemReport.address(info: info) { NSWorkspace.shared.open(form) }
                    }
                    .buttonStyle(.mono(.secondary))
                }
                SettingsRow(
                    "Technical details",
                    subtitle: "To report a problem: versions, shapes of the displays, places of MONO's windows. Nothing personal, and nothing is sent.",
                    symbol: "stethoscope"
                ) {
                    Button(isCopied ? "Copied" : "Copy") {
                        NSPasteboard.general.clearContents()
                        isCopied = NSPasteboard.general.setString(details(), forType: .string)
                    }
                    .buttonStyle(.mono(.secondary))
                }
            }

            Section("Licence") {
                SettingsRow(
                    "GPL-3.0-or-later",
                    subtitle: "MONO is free software: you may use it, study it, share it and change it under the terms of this licence.",
                    symbol: "doc.text"
                )
                SettingsRow("Source code", subtitle: "All of it, on GitHub.", symbol: "shippingbox") {
                    Button("Read the Code…") {
                        if let page = URL(string: MonoProject.repository) { NSWorkspace.shared.open(page) }
                    }
                    .buttonStyle(.mono(.secondary))
                }
            }

            Section {
                SettingsRow(
                    "Built with Swift, SwiftUI and AppKit",
                    subtitle: "MONO's own code, and one library.",
                    symbol: "swift"
                )
                // `scripts/build.sh` puts the text beside the framework.
                SettingsRow(
                    "Sparkle", subtitle: "Installs the updates of MONO. By its authors, under their own licence.",
                    symbol: "arrow.triangle.2.circlepath"
                ) {
                    if let licence = Bundle.main.url(forResource: "Sparkle-LICENSE", withExtension: "txt") {
                        Button("Read Its Licence") { NSWorkspace.shared.open(licence) }
                            .buttonStyle(.mono(.secondary))
                    }
                }
                SettingsRow(
                    "Open source projects studied",
                    subtitle: LocalizedStringKey(Self.studied.joined(separator: " · ")),
                    symbol: "books.vertical"
                )
            } header: {
                Text("Credits")
            } footer: {
                SettingsFootnote("MONO is an independent implementation. The projects above were studied for their ideas; none of their code is included.")
            }
        }
    }
}

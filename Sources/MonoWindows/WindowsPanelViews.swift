// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import SwiftUI

// The views of the Windows panel. They draw what the models say and forward
// clicks; they decide nothing. The keys are the panel's.
//
// A layout is drawn as a region of a screen and nothing else: MONO does not
// capture windows, so there is no thumbnail anywhere. What a view shows for
// a state of its model is decided in WindowsPresentation.swift.

public enum WindowsPanelMetrics {
    public static let pickerWidth: CGFloat = 600
    public static let listWidth: CGFloat = 480
    /// Wide enough for the three answers and their key caps on one line,
    /// in French too.
    public static let permissionWidth: CGFloat = 600
    /// Height of the schematic of the displays in the picker and the report.
    static let arrangementHeight: CGFloat = 104
    static let footerHeight: CGFloat = MonoPaletteLayout.footerHeight
    /// Height of a footer that holds a button.
    static let actionFooterHeight: CGFloat = 52
}

/// The panel's content, whichever it is.
public struct WindowsPanelView: View {
    let content: WindowsPanelContent
    let displays: [MonoDisplayDescriptor]?

    /// - Parameter displays: the displays to draw. `nil` (the default) reads
    ///   them from the system each time the view is drawn; snapshot scenes
    ///   pass invented ones.
    public init(content: WindowsPanelContent, displays: [MonoDisplayDescriptor]? = nil) {
        self.content = content
        self.displays = displays
    }

    public var body: some View {
        switch content {
        case .picker(let model): WindowsPickerView(model: model, displays: displays)
        case .profile(let model): WindowsProfileRunView(model: model, displays: displays)
        case .permission(let model): WindowsPermissionView(model: model)
        }
    }
}

// MARK: - Layout glyph

/// A layout drawn as a region inside the outline of a screen: the design
/// system's glyph, from a rectangle of this module. Purely geometric.
public struct WindowsLayoutGlyph: View {
    let rect: UnitRect
    let isSelected: Bool
    let size: CGFloat

    public init(_ rect: UnitRect, isSelected: Bool = false, size: CGFloat = 20) {
        self.rect = rect
        self.isSelected = isSelected
        self.size = size
    }

    public var body: some View {
        MonoLayoutGlyph(rect.layoutShape, size: size, emphasis: isSelected ? .selected : .rest)
    }
}

// MARK: - Picker

/// The layout picker: a grid of geometric glyphs under one cursor, and under
/// it what the selected layout would do. Nothing moves until Return or a
/// click; Escape leaves the window where it is.
struct WindowsPickerView: View {
    let model: WindowsPickerModel
    let displays: [MonoDisplayDescriptor]?
    @Environment(\.windowsApplicationIcons) private var icons

    var body: some View {
        let displays = displays ?? WindowsPresentation.currentDisplays()
        let status = WindowsPresentation.pickerStatus(
            previewFrame: model.previewFrame, previewIssue: model.previewIssue,
            failure: model.failure, displays: displays
        )
        VStack(spacing: 0) {
            MonoPanelHeader("Place Window") {
                // Whose window: said when the model was told.
                if let subject = model.subject {
                    MonoSubjectChip(subject.name, icon: subject.bundleID.flatMap { icons.icon($0) })
                        .accessibilityLabel(Text("Window of \(subject.name)"))
                }
                MonoStatusPill("Preview", symbol: "eye")
                    .help("Nothing moves until you press Return")
            }
            MonoSeparator()
            MonoLayoutPicker(
                items: WindowsPresentation.pickerItems(rows: model.rows, keys: model.keys),
                selection: model.selection,
                columns: WindowsPresentation.pickerColumns,
                titleLines: 2,
                onHover: { layout in if let layout { model.select(layout) } },
                onActivate: { model.choose($0) }
            )
            .padding(MonoSpacing.sm)
            MonoSeparator()
            WindowsPickerDestination(
                title: model.selection.title, status: status, displays: displays,
                target: WindowsPresentation.target(for: model.previewFrame, in: displays)
            )
            MonoSeparator()
            MonoPaletteFooter {
                MonoKeyHint(["↩"], label: "Place")
                MonoKeyHint(["←", "→", "↑", "↓"], label: "Choose")
                MonoKeyHint(["⇥"], label: "Next")
            } trailing: {
                MonoKeyHint(["esc"], label: "Cancel").accessibilityHidden(true)
            }
        }
        .frame(width: WindowsPanelMetrics.pickerWidth)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Window layouts")
        // The cursor moves without the keyboard focus moving: say where it
        // is and what it would do.
        .onChange(of: model.selection) { _, selection in
            MonoAnnouncement.post(WindowsPresentation.pickerAnnouncement(
                layoutTitle: selection.title, status: status,
                localize: { Bundle.main.localizedString(forKey: $0, value: nil, table: nil) }
            ))
        }
        .onChange(of: model.failure) { _, failure in
            guard let failure else { return }
            MonoAnnouncement.post(
                Bundle.main.localizedString(forKey: "The window was not placed", value: nil, table: nil)
                    + ". " + Bundle.main.localizedString(forKey: failure.reason, value: nil, table: nil),
                priority: .high
            )
        }
    }
}

/// Under the grid: the name of the selected layout, where the window would
/// go and how large it would be, and the displays as they are arranged with
/// that destination on them. When the layout cannot apply, or was tried and
/// did nothing, the reason takes the place of the size, next to its cause.
struct WindowsPickerDestination: View {
    /// Localisation key of the layout.
    let title: String
    let status: WindowsPickerStatus
    let displays: [MonoDisplayDescriptor]
    let target: MonoDisplayTarget?
    @Environment(\.monoTheme) private var theme

    var body: some View {
        HStack(alignment: .center, spacing: MonoSpacing.lg) {
            VStack(alignment: .leading, spacing: MonoSpacing.xs) {
                Text(LocalizedStringKey(status.heading)).monoText(.overline, .secondary)
                Text(LocalizedStringKey(title))
                    .monoText(.title2)
                    .lineLimit(1)
                    .contentTransition(.identity)
                detail
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            MonoDisplayArrangement(
                displays: displays, targets: target.map { [$0] } ?? [],
                height: WindowsPanelMetrics.arrangementHeight
            )
            .frame(width: 250)
        }
        .padding(.horizontal, MonoSpacing.lg + 2)
        .padding(.vertical, MonoSpacing.md)
    }

    @ViewBuilder
    private var detail: some View {
        switch status {
        case .preview(let destination):
            if let destination {
                Text(verbatim: destination)
                    .monoText(.metricSmall, .secondary)
                    .lineLimit(1)
                    .contentTransition(.identity)
            }
            // What makes it a preview, said in words.
            Text("Nothing moves until you press Return")
                .monoText(.caption, .secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .cannotApply(let reason):
            reasonLine(reason, symbol: "nosign", tone: .neutral)
        case .notPlaced(let reason):
            reasonLine(reason, symbol: MonoTone.critical.symbol, tone: .critical)
        }
    }

    /// A reason is read to act: primary colour, with a glyph that carries
    /// the tone instead of the words.
    private func reasonLine(_ reason: String, symbol: String, tone: MonoTone) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.tight) {
            MonoIcon(symbol, scale: .small)
                .foregroundStyle(theme.color(tone, neutral: theme.textSecondary))
            Text(LocalizedStringKey(reason))
                .monoText(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Profile preview and report

/// A profile about to be applied, then what applying it did. The preview
/// lists what would move and what would not, and nothing moves before the
/// explicit Apply. The report keeps every line: a window placed within the
/// limits of its application, an application that is not running and a
/// failure are three different words with three different glyphs, and the
/// heading counts them all.
struct WindowsProfileRunView: View {
    let model: WindowsProfileRunModel
    let displays: [MonoDisplayDescriptor]?
    @Environment(\.windowsApplicationIcons) private var icons

    var body: some View {
        let displays = displays ?? WindowsPresentation.currentDisplays()
        VStack(spacing: 0) {
            MonoPanelHeader(model.phase == .preview ? "Apply Profile" : "Profile Applied") {
                MonoSubjectChip(model.profileName)
            }
            MonoSeparator()
            MonoDisplayArrangement(
                displays: displays, targets: targets(in: displays),
                height: WindowsPanelMetrics.arrangementHeight
            )
            .padding(.horizontal, MonoSpacing.lg)
            .padding(.vertical, MonoSpacing.md)
            MonoSeparator()
            if let report = model.report {
                MonoPlacementReport(entries: entries(for: report), isGrouped: false)
                    .padding(.horizontal, MonoSpacing.xs)
            } else {
                WindowsProfilePlanList(model: model)
            }
            MonoSeparator()
            footer
        }
        .frame(width: WindowsPanelMetrics.listWidth)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Work profile")
        .onChange(of: model.phase) { _, phase in
            guard phase == .report, let report = model.report else { return }
            MonoAnnouncement.post(
                WindowsPresentation.reportAnnouncement(
                    report.results.map { WindowsPresentation.outcome(for: $0.outcome) },
                    localize: { Bundle.main.localizedString(forKey: $0, value: nil, table: nil) }
                ),
                priority: .high
            )
        }
    }

    /// Where the windows would go (preview) or were asked to go (report).
    private func targets(in displays: [MonoDisplayDescriptor]) -> [MonoDisplayTarget] {
        model.plan.steps.filter(\.isReady).compactMap { WindowsPresentation.target(for: $0.frame, in: displays) }
    }

    private func entries(for report: ProfileReport) -> [MonoPlacementReportEntry] {
        let names = Dictionary(model.rows.map { ($0.id, $0.application) }, uniquingKeysWith: { first, _ in first })
        return report.results.map { result in
            MonoPlacementReportEntry(
                id: result.id.uuidString,
                appName: names[result.id] ?? result.assignment.bundleID,
                icon: icons.icon(result.assignment.bundleID),
                outcome: WindowsPresentation.outcome(for: result.outcome),
                detail: WindowsPresentation.detail(for: result.outcome).map { Text(LocalizedStringKey($0)) }
            )
        }
    }

    @ViewBuilder
    private var footer: some View {
        HStack(spacing: MonoSpacing.md) {
            if model.phase == .preview {
                MonoKeyHint(["esc"], label: "Cancel").accessibilityHidden(true)
                Spacer(minLength: MonoSpacing.sm)
                if !model.canApply {
                    Text("Nothing to move right now").monoText(.caption, .primary).lineLimit(1)
                }
                Button("Apply") { model.confirm() }
                    .buttonStyle(.mono(.primary))
                    .disabled(!model.canApply)
                ShortcutBadge(["↩"]).accessibilityHidden(true).opacity(model.canApply ? 1 : 0.4)
            } else if let report = model.report {
                // Partial is a caution capsule with a triangle: never the
                // check of a success.
                MonoConfirmationMark(
                    MonoPlacementSummary(
                        outcomes: report.results.map { WindowsPresentation.outcome(for: $0.outcome) }
                    ).confirmation
                )
                Spacer(minLength: MonoSpacing.sm)
                Button("Done") { model.close() }
                    .buttonStyle(.mono(.primary))
                ShortcutBadge(["↩"]).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, MonoSpacing.lg)
        .frame(height: WindowsPanelMetrics.actionFooterHeight)
    }
}

/// The preview of a profile: one line per application, with the layout it
/// would take as a glyph and what would happen to it as a word and a glyph.
struct WindowsProfilePlanList: View {
    let model: WindowsProfileRunModel
    @Environment(\.windowsApplicationIcons) private var icons

    var body: some View {
        let bundleIDs = Dictionary(
            model.plan.steps.map { ($0.id, $0.assignment.bundleID) }, uniquingKeysWith: { first, _ in first }
        )
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: MonoSpacing.snug) {
                MonoIcon("eye", scale: .large).monoTextColor(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(model.readyCount) of \(model.rows.count) windows would move")
                        .monoText(.headline)
                        .monospacedDigit()
                        .contentTransition(.identity)
                    Text(LocalizedStringKey(model.summary)).monoText(.caption, .secondary).lineLimit(2)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, MonoSpacing.md + MonoSpacing.xs)
            .padding(.vertical, MonoSpacing.snug)
            MonoSeparator()
            ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 { MonoSeparator(inset: MonoSpacing.md + MonoSpacing.xs + 22 + MonoSpacing.sm) }
                WindowsProfilePlanRow(row: row, icon: bundleIDs[row.id].flatMap { icons.icon($0) })
            }
        }
        .padding(.horizontal, MonoSpacing.xs)
    }
}

/// One application of a profile before it is applied.
struct WindowsProfilePlanRow: View {
    let row: WindowsProfileRunModel.Row
    let icon: NSImage?
    @Environment(\.monoTheme) private var theme

    var body: some View {
        let isBlocked = row.tone == .blocked
        HStack(spacing: MonoSpacing.sm) {
            WindowsAppIcon(image: icon, size: 22).opacity(isBlocked ? 0.55 : 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: row.application).monoText(.body).lineLimit(1)
                HStack(spacing: MonoSpacing.xs) {
                    MonoLayoutGlyph(row.placement.layoutShape, size: 16)
                    Text(LocalizedStringKey(row.placement.title)).monoText(.caption, .secondary).lineLimit(1)
                }
            }
            Spacer(minLength: MonoSpacing.sm)
            if isBlocked {
                // Why this line would do nothing, in its own words.
                Text(LocalizedStringKey(row.status))
                    .monoText(.caption, .primary)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 190, alignment: .trailing)
                MonoStatusPill("Skipped", symbol: "minus").fixedSize()
            } else {
                MonoStatusPill(
                    LocalizedStringKey(row.status), symbol: row.status == "Already in place" ? "checkmark" : "arrow.right"
                )
                .fixedSize()
            }
        }
        .padding(.horizontal, MonoSpacing.md)
        .padding(.vertical, MonoSpacing.tight)
        .frame(minHeight: 46)
        .accessibilityElement(children: .combine)
    }
}

/// An application icon, or a quiet square of the same size when the
/// application is not installed here.
struct WindowsAppIcon: View {
    let image: NSImage?
    let size: CGFloat
    @Environment(\.monoTheme) private var theme

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            } else {
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .fill(theme.fillHover)
                    .padding(size * 0.08)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Permission

/// MONO's own explanation of the Accessibility permission, before the
/// system's: why it is needed, what MONO does with it and what it never
/// does, what keeps working without it, and the permission's real state.
struct WindowsPermissionView: View {
    let model: WindowsPermissionModel
    @Environment(\.monoTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            MonoPanelHeader("Accessibility Permission") {
                MonoStatusPill(
                    model.isGranted ? "Granted" : "Not granted",
                    tone: model.isGranted ? .positive : .neutral,
                    symbol: model.isGranted ? "checkmark" : "minus"
                )
            }
            MonoSeparator()
            VStack(alignment: .leading, spacing: MonoSpacing.lg) {
                Text("macOS lets an application move and resize the windows of other applications only with the Accessibility permission. MONO asks for it for that, and only when you place a window.")
                    .monoText(.body)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: MonoSpacing.lg) {
                    WindowsPermissionList(
                        title: "MONO uses it to", symbol: "checkmark",
                        lines: [
                            "Move and resize the window in front",
                            "Read where a window is, to place it and to put it back",
                        ]
                    )
                    WindowsPermissionList(
                        title: "MONO never", symbol: "xmark",
                        lines: [
                            "Reads what is in your windows, or their titles",
                            "Types, clicks or pastes for you",
                            "Watches the other applications",
                        ]
                    )
                }
                state
            }
            .padding(.horizontal, MonoSpacing.lg + 2)
            .padding(.vertical, MonoSpacing.lg)
            MonoSeparator()
            footer
        }
        .frame(width: WindowsPanelMetrics.permissionWidth)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Accessibility permission for Windows")
        .onChange(of: model.isGranted) { _, granted in
            if granted { MonoAnnouncement.post(key: "MONO can move windows now", priority: .high) }
        }
    }

    /// The real state, and what follows from it.
    @ViewBuilder
    private var state: some View {
        if model.isGranted {
            MonoBanner(.info, title: "MONO can move windows now", message: "Use your shortcut again.")
        } else if model.hasAskedSystem {
            MonoBanner(
                .info,
                title: "Switch MONO on in the Accessibility list",
                message: "System Settings ▸ Privacy & Security ▸ Accessibility. This panel updates when the permission arrives."
            )
        } else {
            HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.sm) {
                MonoIcon("hand.raised", scale: .regular).foregroundStyle(theme.textSecondary)
                Text("You can refuse. The Island, Clipboard and Command keep working; only placing windows stays off. Continue shows the macOS request; Return alone only closes this panel.")
                    .monoText(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Return and Escape leave, whatever the state: the panel may have been
    /// raised by a shortcut while the user was typing (QA3-64). What changes
    /// something outside MONO has a key of its own, with ⌘: ⌘↩ asks macOS
    /// while "Continue" is shown, ⌘O opens System Settings.
    private var footer: some View {
        HStack(spacing: MonoSpacing.sm) {
            if model.isGranted {
                Spacer(minLength: 0)
                Button("Done") { model.close() }.buttonStyle(.mono(.primary))
                ShortcutBadge(["↩"]).accessibilityHidden(true)
            } else {
                Button("Not Now") { model.close() }
                    .buttonStyle(.mono(.quiet))
                    .fixedSize()
                    .accessibilityHint(Text("Return or Escape"))
                ShortcutBadge(["↩"]).accessibilityHidden(true)
                Spacer(minLength: 0)
                Button("Open System Settings") { model.openSystemSettings() }
                    .buttonStyle(.mono(model.hasAskedSystem ? .primary : .secondary))
                    .fixedSize()
                    .accessibilityLabel("Open System Settings, Accessibility")
                    .accessibilityHint(Text("Command O"))
                ShortcutBadge(["⌘", "O"]).accessibilityHidden(true)
                if !model.hasAskedSystem {
                    Button("Continue") { Task { await model.askSystem() } }
                        .buttonStyle(.mono(.primary))
                        .fixedSize()
                        .disabled(model.isAsking)
                        .accessibilityHint(Text("Shows the macOS request. Command Return"))
                    ShortcutBadge(["⌘", "↩"]).accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, MonoSpacing.lg)
        .frame(height: WindowsPanelMetrics.actionFooterHeight)
    }
}

/// A short list under a heading, every line with the same glyph: what MONO
/// does, what it never does. The glyph and the heading say which; the colour
/// is the same for both.
struct WindowsPermissionList: View {
    let title: LocalizedStringKey
    let symbol: String
    let lines: [LocalizedStringKey]
    @Environment(\.monoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: MonoSpacing.tight) {
            Text(title).monoText(.overline, .secondary).accessibilityAddTraits(.isHeader)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.tight) {
                    Image(systemName: symbol)
                        .font(.system(size: MonoIconSize.micro, weight: .bold))
                        .foregroundStyle(theme.textSecondary)
                        .frame(width: 12)
                        .accessibilityHidden(true)
                    Text(line).monoText(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

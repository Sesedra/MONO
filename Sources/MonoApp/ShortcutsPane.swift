// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Carbon.HIToolbox
import MonoCore
import MonoDesignSystem
import MonoShortcuts
import MonoWindows
import Observation
import SwiftUI

extension KeyCombo {
    /// Builds a combination from a key-down event. Only the four standard
    /// modifiers are kept (no Caps Lock, Fn or numeric-pad flags).
    init(event: NSEvent) {
        var modifiers: Modifiers = []
        let flags = event.modifierFlags
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        self.init(keyCode: UInt32(event.keyCode), modifiers: modifiers)
    }
}

/// Captures the next key combination typed while it is active.
///
/// It uses a local event monitor: it only sees keys typed into MONO's own
/// window, so recording a shortcut needs no permission. While recording,
/// every global hot key is suspended so an existing shortcut can be re-typed.
///
/// A recording never outlives the user's attention to it (QA-D11): it ends
/// when MONO stops being the active application and when the window that
/// was key stops being key. Those are the two ways to walk away without
/// typing a key, and either used to leave every MONO shortcut suspended
/// until the pane was closed.
@MainActor
@Observable
final class ShortcutRecorder {
    private(set) var recordingID: ShortcutID?
    /// Why the key just typed was not taken, while the recording goes on.
    private(set) var message: String?
    /// The shortcut whose recording ended because the user turned away. It
    /// stays until the next recording starts, so that the row says what
    /// happened when the user comes back to it (QA-D11, QA-U6): nothing
    /// was changed, and the shortcuts work again.
    private(set) var interruptedID: ShortcutID?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var interruptionObservers: [any NSObjectProtocol] = []
    @ObservationIgnored private let center: ShortcutCenter
    @ObservationIgnored private let notifications: NotificationCenter

    init(center: ShortcutCenter, notifications: NotificationCenter = .default) {
        self.center = center
        self.notifications = notifications
    }

    /// The notifications that end a recording: the user turned to another
    /// application, or to another window.
    static let interruptions: [Notification.Name] = [
        NSApplication.didResignActiveNotification,
        NSWindow.didResignKeyNotification,
    ]

    /// English keys of what the recorder says, on screen and to VoiceOver.
    static let invalidNotice = "Include ⌃, ⌥ or ⌘ in the shortcut."
    static let interruptionNotice = "Recording stopped when you left this window. The shortcut was not changed."

    func toggle(_ id: ShortcutID) {
        if recordingID == id {
            stop()
        } else {
            start(id)
        }
    }

    func start(_ id: ShortcutID) {
        stop()
        recordingID = id
        message = nil
        interruptedID = nil
        center.setSuspended(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Local monitors run on the main thread; NSEvent is not Sendable,
            // so the hop is asserted rather than dispatched.
            nonisolated(unsafe) let event = event
            let consumed = MainActor.assumeIsolated { self?.handle(event) ?? false }
            return consumed ? nil : event
        }
        interruptionObservers = Self.interruptions.map { name in
            notifications.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // Delivered on the main queue, as asked for above.
                MainActor.assumeIsolated { self?.interrupt() }
            }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        for observer in interruptionObservers { notifications.removeObserver(observer) }
        interruptionObservers = []
        if recordingID != nil { center.setSuspended(false) }
        recordingID = nil
    }

    /// The user walked away mid-recording: end it, give the shortcuts
    /// back, and leave a word on the row and for VoiceOver.
    private func interrupt() {
        guard let id = recordingID else { return }
        stop()
        interruptedID = id
        MonoAnnouncement.post(key: Self.interruptionNotice)
    }

    /// Returns true when the event was consumed by the recorder.
    private func handle(_ event: NSEvent) -> Bool {
        guard let id = recordingID else { return false }
        return take(KeyCombo(event: event), for: id)
    }

    /// What a combination typed during a recording does. Separate from the
    /// event so that it can be tested without one.
    @discardableResult
    func take(_ combo: KeyCombo, for id: ShortcutID) -> Bool {
        guard recordingID == id else { return false }

        if combo.modifiers.isEmpty {
            switch Int(combo.keyCode) {
            case kVK_Escape:
                stop()
                return true
            case kVK_Delete, kVK_ForwardDelete:
                stop()
                center.setCombo(nil, for: id)
                return true
            default:
                break
            }
        }

        guard combo.isValidGlobalShortcut else {
            message = Bundle.main.localizedString(forKey: Self.invalidNotice, value: nil, table: nil)
            // The focus is on the button, the sentence appears under it.
            MonoAnnouncement.post(key: Self.invalidNotice)
            return true
        }
        stop()
        center.setCombo(combo, for: id)
        return true
    }
}

struct ShortcutsPane: View {
    let center: ShortcutCenter
    @ViewState private var recorder: ShortcutRecorder?

    var body: some View {
        let groups = ShortcutsPaneSupport.groups(center.bindings)
        SettingsForm {
            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                Section {
                    ForEach(group.bindings) { binding in
                        ShortcutRow(binding: binding, center: center, recorder: recorder)
                    }
                } header: {
                    Text(LocalizedStringKey(group.title))
                } footer: {
                    if index == groups.count - 1 { footnote }
                }
            }
            if groups.isEmpty {
                Section {
                    SettingsRow(
                        "No shortcut is available",
                        subtitle: "Shortcuts appear here when their module is on.",
                        symbol: "keyboard"
                    )
                } footer: {
                    footnote
                }
            }
        }
        .onAppear { if recorder == nil { recorder = ShortcutRecorder(center: center) } }
        .onDisappear { recorder?.stop() }
    }

    private var footnote: some View {
        SettingsFootnote("Global shortcuts work in every app and need no permission; while MONO holds a combination, the application in front does not receive it. A module's shortcuts are held only while the module is on. Click a shortcut, then type the new one. Press ⎋ to cancel or ⌫ to remove it.")
    }
}

/// The shortcuts as the pane lists them: MONO's own first, then one group
/// per module in the catalogue's order. Pure, unit-tested.
@MainActor
enum ShortcutsPaneSupport {
    struct Group: Identifiable, Equatable {
        /// The owner's identifier, or "mono" for the application's own.
        let id: String
        /// English key of the heading.
        let title: String
        let bindings: [ShortcutBinding]
    }

    static func groups(_ bindings: [ShortcutBinding]) -> [Group] {
        var groups: [Group] = []
        let own = bindings.filter { $0.definition.owner == nil }
        if !own.isEmpty { groups.append(Group(id: "mono", title: "MONO", bindings: own)) }
        for descriptor in ModuleCatalog.all {
            let owned = bindings.filter { $0.definition.owner == descriptor.id }
            if !owned.isEmpty {
                groups.append(Group(id: descriptor.id.rawValue, title: descriptor.title, bindings: owned))
            }
        }
        // An owner the catalogue does not know: listed all the same.
        let known = Set(ModuleCatalog.all.map(\.id))
        let orphans = bindings.filter { binding in binding.definition.owner.map { !known.contains($0) } ?? false }
        if !orphans.isEmpty { groups.append(Group(id: "other", title: "Other", bindings: orphans)) }
        return groups
    }

    /// What VoiceOver reads as the value of a shortcut's button: the
    /// combination as key names, or that there is none, or that MONO is
    /// waiting for one. English keys for the two sentences.
    static func accessibilityValue(combo: KeyCombo?, isRecording: Bool) -> String {
        if isRecording { return Bundle.main.localizedString(forKey: "Type shortcut…", value: nil, table: nil) }
        guard let combo else { return Bundle.main.localizedString(forKey: "Not assigned", value: nil, table: nil) }
        return KeyComboFormatter.symbols(for: combo).joined(separator: " ")
    }
}

struct ShortcutRow: View {
    let binding: ShortcutBinding
    let center: ShortcutCenter
    let recorder: ShortcutRecorder?

    private var isRecording: Bool { recorder?.recordingID == binding.id }
    private var title: LocalizedStringKey { LocalizedStringKey(binding.definition.title) }

    var body: some View {
        VStack(alignment: .leading, spacing: MonoSpacing.xs) {
            // The title is one element and each control its own (QA-U5).
            HStack(spacing: MonoSpacing.md) {
                // A layout is recognised by its shape before its name; the
                // other commands of Windows keep the same column.
                if let entry = WindowsPaneCopy.entry(for: binding.id) {
                    Group {
                        if let glyph = entry.glyph {
                            WindowsLayoutGlyph(glyph, size: 20)
                        } else {
                            MonoIcon(entry.symbol, scale: .regular).foregroundStyle(MonoColor.textSecondary)
                        }
                    }
                    .frame(width: 24)
                    .accessibilityHidden(true)
                }
                Text(title).font(MonoFont.body).foregroundStyle(MonoColor.textPrimary)
                Spacer(minLength: MonoSpacing.lg)
                Button {
                    recorder?.toggle(binding.id)
                } label: {
                    Group {
                        if isRecording {
                            Text("Type shortcut…").font(MonoFont.callout).foregroundStyle(MonoColor.textPrimary)
                        } else if let combo = binding.combo {
                            ShortcutBadge(KeyComboFormatter.symbols(for: combo))
                        } else {
                            Text("Record").font(MonoFont.callout).foregroundStyle(MonoColor.textSecondary)
                        }
                    }
                    .frame(minWidth: 92, minHeight: 24)
                    .padding(.horizontal, MonoSpacing.xs)
                    .background(
                        isRecording ? MonoColor.fillPressed : MonoColor.fillSubtle.opacity(0.6),
                        in: MonoRadius.shape(MonoRadius.sm)
                    )
                    .overlay(
                        MonoRadius.shape(MonoRadius.sm)
                            .strokeBorder(isRecording ? MonoColor.textSecondary : .clear, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                // The label names the action; the value is what the button
                // shows, which the label used to hide (QA3-14).
                .accessibilityLabel(Text("Shortcut for \(Text(title))"))
                .accessibilityValue(Text(verbatim: ShortcutsPaneSupport.accessibilityValue(
                    combo: binding.combo, isRecording: isRecording
                )))
                .accessibilityHint(Text("Records a new shortcut"))

                if binding.isCustomised {
                    MonoIconButton(
                        symbol: "arrow.uturn.backward",
                        label: "Reset \(Text(title)) to default"
                    ) {
                        recorder?.stop()
                        center.resetToDefault(binding.id)
                    }
                }
            }
            if let warning {
                note(symbol: "exclamationmark.triangle.fill", tint: MonoColor.warning) { warning }
            }
            if isRecording, let message = recorder?.message {
                note(symbol: "exclamationmark.circle", tint: MonoColor.textSecondary) { Text(verbatim: message) }
            } else if recorder?.interruptedID == binding.id {
                note(symbol: "info.circle", tint: MonoColor.textSecondary) {
                    Text(LocalizedStringKey(ShortcutRecorder.interruptionNotice))
                }
            }
        }
    }

    /// A sentence under the row. It says something the user must read
    /// (why a shortcut is inactive, why a key was not taken): primary text.
    private func note(symbol: String, tint: Color, @ViewBuilder text: () -> Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.xs) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            text().fixedSize(horizontal: false, vertical: true)
        }
        .font(MonoFont.caption)
        .foregroundStyle(MonoColor.textPrimary)
    }

    private var warning: Text? {
        switch binding.status {
        case .conflict(let other):
            let title = center.bindings.first { $0.id == other }?.definition.title ?? other.rawValue
            return Text("Already used by “\(Text(LocalizedStringKey(title)))”. This shortcut is inactive.")
        case .rejectedBySystem:
            return Text("macOS refused this shortcut, probably because another app uses it. Choose another.")
        case .active, .unassigned:
            return nil
        }
    }
}

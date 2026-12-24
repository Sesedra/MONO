// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCommand
import MonoCore
import MonoCreative
import MonoIsland
import MonoWindows

// Adapters between two features. A feature module never imports another one;
// what Command needs from Windows, or Windows from the Island, is joined
// here, in the only target that sees both. Each adapter is a few lines and
// carries no state of its own beyond a subscription.

// MARK: - Command → Windows: which window a layout places

/// A layout run from the Command palette must place the window the user was
/// working in before the palette opened: never the palette, never another
/// MONO surface, and not whatever application happens to be in front at the
/// instant Return is pressed.
///
/// Command remembers the application that was in front when its palette
/// opened (`CommandHandle.originApplication`, `nil` while the palette is
/// closed). Windows asks, at every request, whether an application is
/// designated (`WindowsHandle.designatedApplication`). This adapter answers
/// the second with the first: a process identifier, nothing else.
///
/// With the palette closed the answer is `nil` and Windows acts on the
/// application in front, as a global shortcut expects. If the palette was
/// opened over MONO Control, the designated application is MONO itself and
/// Windows refuses, as it always does for MONO's own windows.
@MainActor
enum PaletteWindowTarget {
    static func connect(command: CommandHandle, windows: WindowsHandle) {
        windows.designatedApplication = { [weak command] in
            command?.originApplication?.processIdentifier
        }
    }
}

// MARK: - Island → where the menus are

/// The resting Island asks where the menus are; Windows holds the permission
/// that answers. Read only if it is already granted, never asked for here.
extension MenuBarMenus: IslandMenuLocating {}

// MARK: - Command → the module that uses a permission

/// What the palette offers when a command is blocked by a missing
/// permission.
///
/// Accessibility is asked for by Windows alone, and Windows has its own
/// explanation, with the permission's real state and the system's request
/// (the same panel as its `windows.allowAccess` action). While Windows runs,
/// the palette leads there instead of dropping the user in System Settings.
/// Every other permission, and Accessibility while Windows is off, opens the
/// matching pane of System Settings.
@MainActor
struct PermissionGuide {
    let windows: WindowsHandle
    let creative: CreativeHandle
    let openSystemSettings: @MainActor (PermissionKind) -> Void

    private func isExplainedByItsModule(_ kind: PermissionKind) -> Bool {
        (kind == .accessibility && windows.isRunning) || (kind == .screenRecording && creative.isRunning)
    }

    /// English key of the notice's button.
    func actionTitle(for kind: PermissionKind) -> String {
        isExplainedByItsModule(kind) ? "Allow Access…" : "Open System Settings"
    }

    func proceed(for kind: PermissionKind) {
        if isExplainedByItsModule(kind) {
            // Takes the keyboard from the palette through the arbiter: the
            // palette closes before the explanation is on screen.
            if kind == .screenRecording { creative.explainPermission() } else { windows.explainPermission() }
        } else {
            openSystemSettings(kind)
        }
    }
}

// MARK: - Windows → Island: a confirmation of a placement

public extension ActivityKind {
    /// A window was placed. Presented like any activity without a kind of its own.
    static let windows = ActivityKind(rawValue: "windows")
}

/// Shows on the Island what Windows just did: the layout's name, and whether
/// the application limited the placement or refused it.
///
/// On by default (`WindowsSettings.showsIslandFeedback`), for one reason: a
/// placement asked with a global shortcut has no other place to say "the
/// application limited the size" or "the window did not move". The request
/// is the least intrusive the arbiter knows: lowest priority (it never
/// interrupts anything and waits behind everything), coalesced (ten
/// placements in a row are one line, not a queue), short, dropped in silent
/// mode and when no Island can show it.
///
/// The event carries the layout's localisation key and an outcome. So does
/// the request: no window title, no application name, nothing the user typed.
@MainActor
final class WindowsIslandFeedback {
    static let coalescingKey = "windows.placement"

    private var subscription: EventSubscription?

    init(
        events: ModuleEventBus,
        activities: ActivityArbiter,
        isEnabled: @escaping @MainActor () -> Bool,
        localize: @escaping @MainActor (String) -> String = { Bundle.main.localizedString(forKey: $0, value: nil, table: nil) }
    ) {
        // Owned by Windows, so the module manager ends nothing here: the
        // subscription belongs to the app and lives as long as it does.
        // Events only arrive while Windows runs.
        subscription = events.subscribe(WindowDidPlaceEvent.self) { [weak activities] event in
            guard isEnabled(), let activities else { return }
            activities.submit(Self.request(for: event, localize: localize))
        }
    }

    func stop() {
        subscription?.cancel()
        subscription = nil
    }

    /// The activity for one placement. Pure.
    static func request(
        for event: WindowDidPlaceEvent,
        localize: @MainActor (String) -> String = { $0 }
    ) -> ActivityRequest {
        let symbol: String
        let tone: ActivityTone
        let value: String?
        let duration: Duration
        switch event.outcome {
        case .placed:
            (symbol, tone, value, duration) = ("checkmark.rectangle", .positive, nil, .milliseconds(1500))
        case .constrained:
            // It moved; its application kept another size. Said in a word,
            // because a tone alone is a colour.
            (symbol, tone, value, duration) = ("rectangle.dashed", .neutral, localize("Limited"), .milliseconds(2500))
        case .failed:
            (symbol, tone, value, duration) = ("exclamationmark.triangle", .warning, localize("Not placed"), .milliseconds(2500))
        }
        return ActivityRequest(
            // Windows' own: withdrawn by the module manager when Windows stops.
            source: .windows,
            kind: .windows,
            priority: .low,
            symbolName: symbol,
            // The layout's localisation key, as the event carries it.
            title: event.layoutTitle,
            value: value,
            tone: tone,
            duration: duration,
            coalescingKey: coalescingKey
        )
    }
}

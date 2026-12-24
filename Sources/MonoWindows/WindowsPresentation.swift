// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import SwiftUI

// What the Windows views show for a given state of their models, as plain
// values: which glyph a layout is, where a preview falls on the displays,
// which word a line of a report gets. Nothing here moves a window or reads
// one; the views ask, and the tests ask the same questions.

// MARK: - Layouts as shapes

public extension UnitRect {
    /// The rectangle as the design system draws it: a region of the usable
    /// area, origin at the top left (which is how `UnitRect` counts too).
    var layoutShape: MonoLayoutShape {
        let rect = clamped
        return MonoLayoutShape(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
    }
}

public extension WindowLayout {
    var layoutShape: MonoLayoutShape { glyphRect.layoutShape }
}

public extension WindowPlacement {
    var layoutShape: MonoLayoutShape { glyphRect.layoutShape }
}

// MARK: - Application icons

/// Where a view gets the icon of an application named by its bundle
/// identifier. The live one asks the system; snapshot scenes supply drawings.
public struct WindowsApplicationIcons: Sendable {
    public let icon: @MainActor @Sendable (String) -> NSImage?

    public init(icon: @escaping @MainActor @Sendable (String) -> NSImage?) {
        self.icon = icon
    }

    /// The icon of the installed application, looked up when a row is drawn
    /// and kept for the next time. Nothing about the application is stored
    /// beyond the bundle identifier the profile already holds.
    public static let live = WindowsApplicationIcons { bundleID in
        if let cached = LiveCache.shared.object(forKey: bundleID as NSString) { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        LiveCache.shared.setObject(image, forKey: bundleID as NSString)
        return image
    }

    @MainActor
    private enum LiveCache {
        static let shared: NSCache<NSString, NSImage> = {
            let cache = NSCache<NSString, NSImage>()
            cache.countLimit = 48
            return cache
        }()
    }
}

private struct WindowsApplicationIconsKey: EnvironmentKey {
    static let defaultValue = WindowsApplicationIcons.live
}

public extension EnvironmentValues {
    var windowsApplicationIcons: WindowsApplicationIcons {
        get { self[WindowsApplicationIconsKey.self] }
        set { self[WindowsApplicationIconsKey.self] = newValue }
    }
}

// MARK: - Picker

/// What the picker says under its grid about the selected layout.
public enum WindowsPickerStatus: Equatable, Sendable {
    /// Where the window would go. Nothing has moved.
    case preview(destination: String?)
    /// The layout cannot apply here. `reason` is a localisation key.
    case cannotApply(reason: String)
    /// Return was pressed and the window did not move. `reason` is a key.
    case notPlaced(reason: String)

    /// English key of the small heading.
    public var heading: String {
        switch self {
        case .preview: "Preview"
        case .cannotApply: "Not available here"
        case .notPlaced: "The window was not placed"
        }
    }
}

public enum WindowsPresentation {
    public static let pickerColumns = 5

    // MARK: Displays

    /// The displays as the system arranges them now.
    @MainActor
    public static func currentDisplays() -> [MonoDisplayDescriptor] {
        NSScreen.screens.enumerated().map { index, screen in
            MonoDisplayDescriptor(
                id: "\(index)", name: screen.localizedName, frame: screen.frame, visibleFrame: screen.visibleFrame
            )
        }
    }

    public static func descriptors(for displays: [WindowDisplay]) -> [MonoDisplayDescriptor] {
        displays.map {
            MonoDisplayDescriptor(id: "\($0.id)", name: $0.name, frame: $0.frame, visibleFrame: $0.visibleFrame)
        }
    }

    /// The display a frame belongs to: the one that holds its centre, else
    /// the one it overlaps most.
    public static func display(
        holding frame: CGRect, in displays: [MonoDisplayDescriptor]
    ) -> MonoDisplayDescriptor? {
        let centre = CGPoint(x: frame.midX, y: frame.midY)
        if let holder = displays.first(where: { $0.frame.contains(centre) }) { return holder }
        var best: (display: MonoDisplayDescriptor, area: CGFloat)?
        for display in displays {
            let overlap = display.frame.intersection(frame)
            guard !overlap.isNull else { continue }
            let area = overlap.width * overlap.height
            if area > (best?.area ?? 0) { best = (display, area) }
        }
        return best?.display
    }

    /// A frame of the screen (AppKit coordinates) as a region of the usable
    /// area of its display, for the schematic of the displays.
    public static func target(for frame: CGRect?, in displays: [MonoDisplayDescriptor]) -> MonoDisplayTarget? {
        guard let frame, frame.width > 0, frame.height > 0,
              let display = display(holding: frame, in: displays)
        else { return nil }
        let usable = display.visibleFrame.intersection(display.frame)
        guard usable.width > 0, usable.height > 0 else { return nil }
        let unit = CGRect(
            x: (frame.minX - usable.minX) / usable.width,
            y: (frame.minY - usable.minY) / usable.height,
            width: frame.width / usable.width,
            height: frame.height / usable.height
        )
        return MonoDisplayTarget(displayID: display.id, shape: MonoLayoutShape(appKitUnitRect: unit))
    }

    /// "Studio Display · 1 707 × 1 415": where and how large, in points.
    public static func destinationText(
        for frame: CGRect?, in displays: [MonoDisplayDescriptor], locale: Locale = .current
    ) -> String? {
        guard let frame, frame.width > 0, frame.height > 0 else { return nil }
        let style = IntegerFormatStyle<Int>.number.locale(locale)
        let size = "\(Int(frame.width.rounded()).formatted(style)) × \(Int(frame.height.rounded()).formatted(style))"
        guard let name = display(holding: frame, in: displays)?.name, !name.isEmpty, displays.count > 1 else {
            return size
        }
        return "\(name) · \(size)"
    }

    public static func pickerStatus(
        previewFrame: CGRect?, previewIssue: WindowsIssue?, failure: WindowsIssue?,
        displays: [MonoDisplayDescriptor], locale: Locale = .current
    ) -> WindowsPickerStatus {
        if let failure { return .notPlaced(reason: failure.reason) }
        if let previewIssue { return .cannotApply(reason: previewIssue.reason) }
        return .preview(destination: destinationText(for: previewFrame, in: displays, locale: locale))
    }

    @MainActor
    public static func pickerItems(
        rows: [[WindowLayout]], keys: @MainActor (WindowLayout) -> [String] = { _ in [] }
    ) -> [MonoLayoutPickerItem<WindowLayout>] {
        rows.joined().map {
            MonoLayoutPickerItem(id: $0, title: LocalizedStringKey($0.title), shape: $0.layoutShape, keys: keys($0))
        }
    }

    /// What VoiceOver hears when the cursor of the grid moves: the layout,
    /// then where it would go or why it cannot.
    public static func pickerAnnouncement(
        layoutTitle: String, status: WindowsPickerStatus, localize: (String) -> String
    ) -> String {
        switch status {
        case .preview(let destination):
            [localize(layoutTitle), destination].compactMap { $0 }.joined(separator: ", ")
        case .cannotApply(let reason), .notPlaced(let reason):
            "\(localize(layoutTitle)), \(localize(reason))"
        }
    }

    // MARK: Reports

    /// The word a line of a report gets. Four ways of not being placed are
    /// kept apart: the application is not running, it shows no window, its
    /// window cannot be placed as it is, or the placement was tried and
    /// failed. Only the last one is a failure.
    public static func outcome(for issue: WindowsIssue) -> MonoPlacementOutcome {
        switch issue {
        case .applicationNotRunning:
            .notRunning
        case .noWindow, .otherSpace, .applicationHidden, .notRegularApplication:
            .windowNotFound
        case .minimised, .fullScreen, .displayMissing, .noDisplay, .noOtherDisplay, .ownWindow, .notAWindow,
             .nothingToRestore, .nothingToUndo:
            .incompatible
        case .permissionMissing, .windowClosed, .targetChanged, .notResponding, .notMovable, .refused, .system:
            .failed
        }
    }

    public static func outcome(for outcome: PlacementOutcome) -> MonoPlacementOutcome {
        switch outcome {
        case .placed: .placed
        case .constrained: .constrained
        case .failed(let issue): self.outcome(for: issue)
        }
    }

    /// Localisation key of the sentence under a line that did not go as
    /// asked. `nil` for a window placed exactly.
    public static func detail(for outcome: PlacementOutcome) -> String? {
        switch outcome {
        case .placed: nil
        case .constrained(let limits): (limits.min() ?? .position).explanation
        case .failed(let issue): issue.reason
        }
    }

    /// What is said when the report replaces the preview.
    public static func reportAnnouncement(_ outcomes: [MonoPlacementOutcome], localize: (String) -> String) -> String {
        let summary = MonoPlacementSummary(outcomes: outcomes)
        var parts = [String(format: localize("%lld of %lld windows placed"), summary.moved, summary.total)]
        if summary.constrained > 0 { parts.append(String(format: localize("%lld limited by the app"), summary.constrained)) }
        if summary.windowNotFound > 0 { parts.append(String(format: localize("%lld without a window"), summary.windowNotFound)) }
        if summary.notRunning > 0 { parts.append(String(format: localize("%lld not running"), summary.notRunning)) }
        if summary.incompatible > 0 { parts.append(String(format: localize("%lld that cannot be placed"), summary.incompatible)) }
        if summary.failed > 0 { parts.append(String(format: localize("%lld failed"), summary.failed)) }
        return parts.joined(separator: ", ")
    }
}

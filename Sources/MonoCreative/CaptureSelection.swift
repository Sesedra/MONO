// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoDesignSystem
import Observation

/// What the user is choosing on screen.
public enum CaptureTarget: String, CaseIterable, Sendable {
    case area, window, display

    /// Localisation key.
    public var title: String {
        switch self {
        case .area: "Area"
        case .window: "Window"
        case .display: "Display"
        }
    }

    public var symbolName: String {
        switch self {
        case .area: "rectangle.dashed"
        case .window: "macwindow"
        case .display: "display"
        }
    }
}

public enum CaptureSelectionResult: Equatable, Sendable {
    /// AppKit global coordinates.
    case area(CGRect)
    case window(UInt32)
    case display(UInt32)
}

/// A key the selection understands.
public enum CaptureKey: Equatable, Sendable {
    /// Moves the area (or the choice). `large`: ten points at a time.
    case move(dx: Int, dy: Int, large: Bool)
    /// Moves the right and bottom edges. The top left corner stays.
    case resize(dx: Int, dy: Int, large: Bool)
    case next, previous
    /// A, W and D: what is being chosen.
    case target(CaptureTarget)
    case confirm, cancel

    public init?(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, characters: String? = nil) {
        let flags = modifiers.intersection([.command, .control, .option, .shift])
        let arrows: [UInt16: (Int, Int)] = [123: (-1, 0), 124: (1, 0), 125: (0, -1), 126: (0, 1)]
        if let (dx, dy) = arrows[keyCode], flags.isSubset(of: [.shift, .option]) {
            let large = flags.contains(.shift)
            self = flags.contains(.option)
                ? .resize(dx: dx, dy: dy, large: large)
                : .move(dx: dx, dy: dy, large: large)
            return
        }
        switch (keyCode, flags) {
        case (48, []): self = .next
        case (48, [.shift]): self = .previous
        case (36, []), (76, []): self = .confirm
        case (53, _): self = .cancel
        default:
            guard flags.isEmpty else { return nil }
            switch characters?.lowercased() {
            case "a": self = .target(.area)
            case "w": self = .target(.window)
            case "d": self = .target(.display)
            default: return nil
            }
        }
    }
}

/// The state of the selection, shared by the windows that cover the
/// displays. All behaviour is here: the windows pass events and draw.
@MainActor
@Observable
public final class CaptureSelectionModel {
    public private(set) var target: CaptureTarget
    public let displays: [CaptureDisplay]
    /// Front to back. `nil` until the system has answered: the selection of
    /// an area does not wait for it.
    public private(set) var windows: [CaptureWindow]?

    /// The area drawn so far, in AppKit global coordinates.
    public private(set) var area: CGRect?
    public private(set) var windowID: UInt32?
    public private(set) var displayID: UInt32?
    public private(set) var isDragging = false

    /// Called once, with `nil` when the user backed out.
    @ObservationIgnored public var onFinish: (@MainActor (CaptureSelectionResult?) -> Void)?
    @ObservationIgnored private var drag: Drag?
    @ObservationIgnored private var lastPoint: CGPoint?
    /// Space is held while drawing: the area follows the pointer whole.
    @ObservationIgnored public var isSpaceHeld = false
    @ObservationIgnored private var isFinished = false
    /// VoiceOver: the drawing is silent.
    @ObservationIgnored public var announce: @MainActor (String) -> Void = { MonoAnnouncement.post($0, priority: .high) }

    private enum Drag {
        case drawing(from: CGPoint)
        case moving(grab: CGPoint, original: CGRect)
    }

    /// Under this, a press and release was a click, not an area.
    static let minimumSide: CGFloat = 4

    public init(target: CaptureTarget, displays: [CaptureDisplay], windows: [CaptureWindow]? = nil, pointer: CGPoint? = nil) {
        self.target = target
        self.displays = displays
        self.windows = windows
        self.pointer = pointer
        origin = pointer.flatMap { CaptureGeometry.display(at: $0, in: displays) } ?? displays.first
        proposeChoice()
    }

    /// The choice shown before the pointer moves: what is under it.
    private func proposeChoice() {
        switch target {
        case .area: break
        case .window: windowID = (pointer.flatMap { window(at: $0) } ?? windows?.first)?.id
        case .display:
            displayID = (pointer.flatMap { CaptureGeometry.display(at: $0, in: displays) } ?? origin)?.id
        }
    }

    public func supply(windows: [CaptureWindow]) {
        self.windows = windows
        guard target == .window else { return }
        proposeChoice()
        // The pointer may not move again: the outline must not wait for it.
        onChoiceSupplied?()
    }

    /// The choice changed without an event of the user.
    @ObservationIgnored var onChoiceSupplied: (@MainActor () -> Void)?

    public func choose(_ target: CaptureTarget) {
        guard target != self.target, !isDragging else { return }
        self.target = target
        proposeChoice()
        MonoAnnouncement.post(key: target.title)
    }

    @ObservationIgnored private var pointer: CGPoint?

    /// Where the keyboard's first area appears.
    @ObservationIgnored private let origin: CaptureDisplay?

    private var bounds: CGRect {
        displays.dropFirst().reduce(displays.first?.frame ?? .zero) { $0.union($1.frame) }
    }

    public var window: CaptureWindow? { windows?.first { $0.id == windowID } }
    public var display: CaptureDisplay? { displays.first { $0.id == displayID } }

    /// What would be captured, for the outline.
    public var highlight: CGRect? {
        switch target {
        case .area: area
        case .window: window?.frame
        case .display: display?.frame
        }
    }

    /// The size of the result, in points.
    public var dimensions: String? { highlight.map { CaptureGeometry.dimensions($0.size) } }

    /// The same, in the pixels of the sharpest display touched.
    public var pixelDimensions: String? {
        guard let highlight, let plan = CaptureGeometry.plan(for: highlight, on: displays), plan.scale > 1 else { return nil }
        return CaptureGeometry.dimensions(plan.size) + " px"
    }

    public var canConfirm: Bool {
        guard let highlight else { return false }
        return displays.contains { !$0.frame.intersection(highlight).isEmpty }
    }

    // MARK: Pointer

    public func pointerMoved(to point: CGPoint) {
        pointer = point
        switch target {
        case .area: break
        case .window:
            // Over the desktop the last window stays chosen: Return still works.
            if let hovered = window(at: point), hovered.id != windowID { windowID = hovered.id }
        case .display:
            if let hovered = displays.first(where: { $0.frame.contains(point) }), hovered.id != displayID {
                displayID = hovered.id
            }
        }
    }

    public func pointerDown(at point: CGPoint, clickCount: Int = 1) {
        guard target == .area else {
            pointerMoved(to: point)
            if target == .display || window(at: point) != nil { confirm() }
            return
        }
        if let area, area.contains(point) {
            if clickCount >= 2 {
                confirm()
                return
            }
            drag = .moving(grab: point, original: area)
        } else {
            drag = .drawing(from: clamped(point))
        }
        isDragging = true
        lastPoint = point
    }

    public func pointerDragged(to point: CGPoint) {
        defer { lastPoint = point }
        switch drag {
        case .drawing(var start):
            if isSpaceHeld, let lastPoint {
                start = clamped(CGPoint(x: start.x + point.x - lastPoint.x, y: start.y + point.y - lastPoint.y))
                drag = .drawing(from: start)
            }
            let end = clamped(point)
            let rect = CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y).standardized
            area = CGRect(
                x: rect.minX.rounded(), y: rect.minY.rounded(), width: rect.width.rounded(), height: rect.height.rounded()
            )
        case .moving(let grab, let original):
            area = kept(original.offsetBy(dx: (point.x - grab.x).rounded(), dy: (point.y - grab.y).rounded()))
        case nil: break
        }
    }

    public func pointerUp(at point: CGPoint) {
        pointerDragged(to: point)
        drag = nil
        isDragging = false
        if let area, area.width < Self.minimumSide || area.height < Self.minimumSide { self.area = nil }
    }

    // MARK: Keyboard

    @discardableResult
    public func handle(_ key: CaptureKey) -> Bool {
        switch key {
        case .cancel: finish(nil)
        case .target(let target): choose(target)
        case .confirm:
            // The first Return with nothing drawn shows an area to adjust.
            if target == .area, area == nil { proposeArea() } else { confirm() }
        case .next: step(1)
        case .previous: step(-1)
        case .move(let dx, let dy, let large):
            guard target == .area else {
                step(dx + -dy > 0 ? 1 : -1)
                return true
            }
            guard let area else {
                proposeArea()
                return true
            }
            let unit: CGFloat = large ? 10 : 1
            self.area = kept(area.offsetBy(dx: CGFloat(dx) * unit, dy: CGFloat(dy) * unit))
            announceArea()
        case .resize(let dx, let dy, let large):
            guard target == .area else { return true }
            guard let area else {
                proposeArea()
                return true
            }
            let unit: CGFloat = large ? 10 : 1
            // The top left corner stays: down (dy < 0) makes it taller.
            let width = min(max(area.width + CGFloat(dx) * unit, Self.minimumSide), bounds.maxX - area.minX)
            let height = min(max(area.height - CGFloat(dy) * unit, Self.minimumSide), area.maxY - bounds.minY)
            self.area = CGRect(x: area.minX, y: area.maxY - height, width: width, height: height)
            announceArea()
        }
        return true
    }

    /// Return, a double click inside the area, or the button.
    public func confirm() {
        guard canConfirm else { return }
        switch target {
        case .area: area.map { finish(.area($0)) }
        case .window: windowID.map { finish(.window($0)) }
        case .display: displayID.map { finish(.display($0)) }
        }
    }

    public func cancel() { finish(nil) }

    private func finish(_ result: CaptureSelectionResult?) {
        guard !isFinished else { return }
        isFinished = true
        let callback = onFinish
        onFinish = nil
        callback?(result)
    }

    private func step(_ offset: Int) {
        func neighbour<ID: Equatable>(_ ids: [ID], _ current: ID?) -> ID? {
            guard !ids.isEmpty else { return nil }
            guard let current, let index = ids.firstIndex(of: current) else { return ids.first }
            return ids[(index + offset + ids.count) % ids.count]
        }
        switch target {
        case .area: break
        case .window:
            windowID = neighbour((windows ?? []).map(\.id), windowID)
            if let window { announce("\(window.applicationName), \(CaptureGeometry.dimensions(window.frame.size))") }
        case .display:
            displayID = neighbour(displays.map(\.id), displayID)
            if let display { announce("\(display.name), \(CaptureGeometry.dimensions(display.frame.size))") }
        }
    }

    private func proposeArea() {
        guard let frame = origin?.frame else { return }
        area = CGRect(
            x: (frame.midX - frame.width / 4).rounded(), y: (frame.midY - frame.height / 4).rounded(),
            width: (frame.width / 2).rounded(), height: (frame.height / 2).rounded()
        )
        announceArea()
    }

    private func announceArea() {
        if let dimensions { announce(dimensions) }
    }

    private func window(at point: CGPoint) -> CaptureWindow? { windows?.first { $0.frame.contains(point) } }

    private func clamped(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(point.x, bounds.minX), bounds.maxX), y: min(max(point.y, bounds.minY), bounds.maxY))
    }

    /// The area at the same size, moved back inside the displays' bounds.
    private func kept(_ rect: CGRect) -> CGRect {
        CGRect(
            x: min(max(rect.minX, bounds.minX), max(bounds.maxX - rect.width, bounds.minX)),
            y: min(max(rect.minY, bounds.minY), max(bounds.maxY - rect.height, bounds.minY)),
            width: rect.width, height: rect.height
        )
    }
}

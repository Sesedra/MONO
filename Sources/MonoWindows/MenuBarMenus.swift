// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import ApplicationServices

// Where the menus of the application in front are, so that the resting Island
// never hides one (decision D55, taken by the owner). The second and last
// file of MONO that talks to the Accessibility API; it lives here because
// Windows is the module that holds the permission.
//
// It reads two attributes of the menu titles, their position and their size,
// after going from the application to its menu bar to the titles
// (kAXMenuBarAttribute, kAXChildrenAttribute). It never reads a title, never
// opens a menu, writes nothing, and never asks for the permission: without
// it, the answer is "not known".

@MainActor
public final class MenuBarMenus {
    /// One message to an application that does not answer costs this much, on
    /// a background thread, and the answer is then "not known".
    nonisolated static let messagingTimeout: Float = 0.25
    /// All the titles of one application, whatever each message takes.
    nonisolated static let readingLimit: Duration = .seconds(1)
    /// An application that has just opened, or a document that changes its
    /// menus: one more look, once, never a timer that repeats.
    static let secondLook: Duration = .milliseconds(900)

    /// Frames in AppKit coordinates. `nil`: not known.
    public private(set) var frames: [CGRect]?
    private let isAllowed: @MainActor () -> Bool
    private let owner: @MainActor () -> pid_t?
    private let read: @Sendable (pid_t) async -> [CGRect]?
    private var onChange: (@MainActor () -> Void)?
    private var reading: Task<Void, Never>?
    /// Whose menus `frames` are.
    private var pid: pid_t?

    /// - Parameter isAllowed: whether MONO already holds the permission.
    public convenience init(isAllowed: @escaping @MainActor () -> Bool) {
        self.init(isAllowed: isAllowed, owner: {
            guard let application = NSWorkspace.shared.menuBarOwningApplication, !application.isTerminated,
                  application.processIdentifier != ProcessInfo.processInfo.processIdentifier
            else { return nil }
            return application.processIdentifier
        }, read: { pid in await Self.titleFrames(of: pid) })
    }

    init(
        isAllowed: @escaping @MainActor () -> Bool, owner: @escaping @MainActor () -> pid_t?,
        read: @escaping @Sendable (pid_t) async -> [CGRect]?
    ) {
        self.isAllowed = isAllowed
        self.owner = owner
        self.read = read
    }

    var isReading: Bool { reading != nil }

    public func start(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        refresh()
    }

    public func stop() {
        reading?.cancel()
        reading = nil
        onChange = nil
        frames = nil
        pid = nil
    }

    public func refresh() {
        guard onChange != nil else { return }
        reading?.cancel()
        reading = nil
        guard let first = askOwner() else { return }
        reading = Task { [weak self, read] in
            for look in 0..<2 {
                if look > 0 { try? await Task.sleep(for: Self.secondLook) }
                // Asked again: the notification of a switch may come before
                // the menu bar has changed hands.
                guard !Task.isCancelled, let pid = look == 0 ? first : self?.askOwner() else { return }
                let found = await read(pid)
                guard !Task.isCancelled, let self else { return }
                let top = NSScreen.screens.first?.frame.maxY ?? 0
                self.publish(found?.map { CGRect(x: $0.minX, y: top - $0.maxY, width: $0.width, height: $0.height) })
            }
            self?.reading = nil
        }
    }

    /// Who has the menu bar now. The positions of another application's menus
    /// are forgotten at once: not known until read, never taken for the next.
    private func askOwner() -> pid_t? {
        let current = isAllowed() ? owner() : nil
        if current != pid || current == nil {
            pid = current
            publish(nil)
        }
        return current
    }

    private func publish(_ new: [CGRect]?) {
        guard new != frames else { return }
        frames = new
        onChange?()
    }

    // MARK: Through the Accessibility API

    /// Positions of the menu titles, origin at the top left of the primary
    /// display. `nil` if anything at all could not be read: a menu that is not
    /// known must not be taken for an empty place.
    @concurrent
    private nonisolated static func titleFrames(of pid: pid_t) async -> [CGRect]? {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, messagingTimeout)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXMenuBarAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        // Checked just above: the value is an AXUIElement.
        let bar = value as! AXUIElement
        AXUIElementSetMessagingTimeout(bar, messagingTimeout)
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(bar, kAXChildrenAttribute as CFString, &children) == .success,
              let titles = children as? [AXUIElement], !titles.isEmpty
        else { return nil }
        var frames: [CGRect] = []
        let limit = ContinuousClock.now + readingLimit
        for title in titles {
            guard ContinuousClock.now < limit, let frame = frame(of: title) else { return nil }
            // A title the system does not draw has no width.
            if frame.width > 0 { frames.append(frame) }
        }
        return frames.isEmpty ? nil : frames
    }

    private nonisolated static func frame(of title: AXUIElement) -> CGRect? {
        AXUIElementSetMessagingTimeout(title, messagingTimeout)
        var values: CFArray?
        let names = [kAXPositionAttribute, kAXSizeAttribute] as CFArray
        guard AXUIElementCopyMultipleAttributeValues(title, names, .stopOnError, &values) == .success,
              let pair = values as? [CFTypeRef], pair.count == 2,
              CFGetTypeID(pair[0]) == AXValueGetTypeID(), CFGetTypeID(pair[1]) == AXValueGetTypeID()
        else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        // Checked just above: both are AXValues.
        guard AXValueGetValue(pair[0] as! AXValue, .cgPoint, &origin),
              AXValueGetValue(pair[1] as! AXValue, .cgSize, &size)
        else { return nil }
        return CGRect(origin: origin, size: size)
    }
}

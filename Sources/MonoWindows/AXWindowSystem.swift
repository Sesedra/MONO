// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import ApplicationServices
import CoreGraphics

// The file of MONO that moves windows through the Accessibility API. One other,
// MenuBarMenus.swift, reads where the menus are.
//
// NOT EXERCISED ON THE BUILD MACHINE. MONO has no Accessibility permission
// there and none may be granted, so nothing below has been run against a
// real window. The engine above it is tested against a fake window system;
// this file is verified by the manual procedure in docs/windows.md.
//
// Public API only, audited against the headers of the installed SDK
// (HIServices: AXUIElement.h, AXAttributeConstants.h, AXRoleConstants.h,
// AXError.h, AXValue.h):
//
//   AXUIElementCreateApplication, AXUIElementSetMessagingTimeout,
//   AXUIElementCopyAttributeValue, AXUIElementCopyMultipleAttributeValues,
//   AXUIElementIsAttributeSettable, AXUIElementSetAttributeValue,
//   AXValueCreate, AXValueGetValue, AXValueGetType.
//
// Attributes read: kAXFocusedWindowAttribute, kAXMainWindowAttribute,
// kAXWindowsAttribute, kAXRoleAttribute, kAXSubroleAttribute,
// kAXPositionAttribute, kAXSizeAttribute, kAXMinimizedAttribute, and
// "AXFullScreen". The last one has no constant in the SDK headers; windows
// list it among their own attributes. MONO only reads it, to recognise a
// full-screen window and leave it alone; it never writes it.
//
// Attributes written: kAXPositionAttribute and kAXSizeAttribute. Nothing else.
//
// Never used: the window's title, value, document or children; actions
// (press, raise); observers; synthetic events; `_AXUIElementGetWindow` or
// any other private symbol.

/// Boxes an `AXUIElement` so that two references to the same window compare
/// equal, as `CFEqual` defines it.
private final class AXElementBox: Hashable {
    let element: AXUIElement

    init(_ element: AXUIElement) { self.element = element }

    static func == (left: AXElementBox, right: AXElementBox) -> Bool { CFEqual(left.element, right.element) }

    func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }
}

/// The window system backed by AppKit and the Accessibility API.
@MainActor
public final class AXWindowSystem: WindowSystem {
    /// How long one message to an application may take before MONO gives up
    /// on it. An application that does not answer costs one timeout, after
    /// which the engine stops sending to it.
    public static let messagingTimeout: Float = 0.5

    /// Name of the full-screen attribute. Not declared in the SDK headers.
    private static let fullScreenAttribute = "AXFullScreen"

    public let ownPID: pid_t = ProcessInfo.processInfo.processIdentifier

    public init() {}

    // MARK: Without any permission

    public func displays() -> [WindowDisplay] {
        NSScreen.screens.enumerated().map { index, screen in
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            let id = number?.uint32Value ?? 0
            return WindowDisplay(
                id: id,
                uuid: CGDisplayCreateUUIDFromDisplayID(id).map {
                    CFUUIDCreateString(nil, $0.takeRetainedValue()) as String
                },
                frame: screen.frame,
                visibleFrame: screen.visibleFrame,
                safeAreaTop: screen.safeAreaInsets.top,
                backingScale: screen.backingScaleFactor,
                isPrimary: index == 0,
                isBuiltIn: CGDisplayIsBuiltin(id) != 0,
                name: screen.localizedName
            )
        }
    }

    public func frontmostApplication() -> WindowApplication? {
        NSWorkspace.shared.frontmostApplication.map(Self.describe)
    }

    public func runningApplications() -> [WindowApplication] {
        NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }.map(Self.describe)
    }

    public func application(pid: pid_t) -> WindowApplication? {
        guard let application = NSRunningApplication(processIdentifier: pid), !application.isTerminated else { return nil }
        return Self.describe(application)
    }

    /// Reads the window server's list of on-screen windows for the order of
    /// their owners. Only the owner's process identifier and the layer are
    /// read; `kCGWindowName` is never requested (and the system withholds it
    /// without Screen Recording anyway).
    public func applicationsFrontToBack() -> [WindowApplication] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        var seen: Set<pid_t> = []
        var result: [WindowApplication] = []
        for entry in list {
            guard (entry[kCGWindowLayer as String] as? Int) == 0,
                  let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                  seen.insert(pid).inserted,
                  let application = application(pid: pid), application.isRegular
            else { continue }
            result.append(application)
        }
        return result
    }

    public func activate(pid: pid_t) {
        NSRunningApplication(processIdentifier: pid)?.activate()
    }

    private static func describe(_ application: NSRunningApplication) -> WindowApplication {
        WindowApplication(
            pid: application.processIdentifier,
            bundleID: application.bundleIdentifier,
            isRegular: application.activationPolicy == .regular,
            isHidden: application.isHidden
        )
    }

    // MARK: Through the Accessibility API

    public func focusedWindow(of pid: pid_t) throws(WindowSystemError) -> WindowReference? {
        let application = applicationElement(pid)
        for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            do {
                let value = try copy(attribute, of: application)
                guard CFGetTypeID(value) == AXUIElementGetTypeID() else { continue }
                // Checked just above: the value is an AXUIElement.
                return reference(value as! AXUIElement, pid: pid)
            } catch {
                // No focused window: try the main one, then report none.
                if error == .unsupported { continue }
                throw error
            }
        }
        return nil
    }

    public func windows(of pid: pid_t) throws(WindowSystemError) -> [WindowReference] {
        let application = applicationElement(pid)
        let value: CFTypeRef
        do {
            value = try copy(kAXWindowsAttribute, of: application)
        } catch {
            if error == .unsupported { return [] }
            throw error
        }
        guard let elements = value as? [AnyObject] else { return [] }
        return elements.compactMap { item in
            guard CFGetTypeID(item) == AXUIElementGetTypeID() else { return nil }
            return reference(item as! AXUIElement, pid: pid)
        }
    }

    public func snapshot(of window: WindowReference) throws(WindowSystemError) -> WindowSnapshot {
        let element = try element(of: window)
        let values = try copyMultiple(
            [
                kAXRoleAttribute, kAXSubroleAttribute, kAXPositionAttribute, kAXSizeAttribute,
                kAXMinimizedAttribute, Self.fullScreenAttribute,
            ],
            of: element
        )
        guard values.count == 6, let position = Self.point(values[2]), let size = Self.size(values[3]) else {
            throw .unsupported
        }
        let role = values[0] as? String
        let subrole = values[1] as? String
        return WindowSnapshot(
            frame: CGRect(origin: position, size: size),
            kind: Self.kind(role: role, subrole: subrole),
            isMinimised: (values[4] as? Bool) ?? false,
            isFullScreen: (values[5] as? Bool) ?? false,
            canMove: isSettable(kAXPositionAttribute, of: element),
            canResize: isSettable(kAXSizeAttribute, of: element)
        )
    }

    public func frame(of window: WindowReference) throws(WindowSystemError) -> CGRect {
        let element = try element(of: window)
        let values = try copyMultiple([kAXPositionAttribute, kAXSizeAttribute], of: element)
        guard values.count == 2, let position = Self.point(values[0]), let size = Self.size(values[1]) else {
            throw .unsupported
        }
        return CGRect(origin: position, size: size)
    }

    public func setPosition(_ position: CGPoint, of window: WindowReference) throws(WindowSystemError) {
        var point = position
        guard let value = AXValueCreate(.cgPoint, &point) else { throw .failure(code: AXError.failure.rawValue) }
        try set(kAXPositionAttribute, to: value, of: try element(of: window))
    }

    public func setSize(_ size: CGSize, of window: WindowReference) throws(WindowSystemError) {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { throw .failure(code: AXError.failure.rawValue) }
        try set(kAXSizeAttribute, to: value, of: try element(of: window))
    }

    // MARK: Plumbing

    private func applicationElement(_ pid: pid_t) -> AXUIElement {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, Self.messagingTimeout)
        return element
    }

    /// The timeout belongs to the element object, not to the window it
    /// designates (AXUIElement.h), so it is set on every element MONO keeps.
    private func reference(_ element: AXUIElement, pid: pid_t) -> WindowReference {
        AXUIElementSetMessagingTimeout(element, Self.messagingTimeout)
        return WindowReference(pid: pid, element: AnyHashable(AXElementBox(element)))
    }

    private func element(of window: WindowReference) throws(WindowSystemError) -> AXUIElement {
        guard let box = window.element.base as? AXElementBox else { throw .invalidElement }
        return box.element
    }

    private func copy(_ attribute: String, of element: AXUIElement) throws(WindowSystemError) -> CFTypeRef {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        if let failure = Self.translate(error) { throw failure }
        guard let value else { throw .unsupported }
        return value
    }

    /// One round trip for several attributes. A missing attribute comes back
    /// as an `AXValue` of type error, which the readers below treat as absent.
    private func copyMultiple(_ attributes: [String], of element: AXUIElement) throws(WindowSystemError) -> [AnyObject] {
        var values: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(
            element, attributes as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &values
        )
        if let failure = Self.translate(error) { throw failure }
        return (values as? [AnyObject]) ?? []
    }

    private func set(_ attribute: String, to value: AXValue, of element: AXUIElement) throws(WindowSystemError) {
        if let failure = Self.translate(AXUIElementSetAttributeValue(element, attribute as CFString, value)) {
            throw failure
        }
    }

    private func isSettable(_ attribute: String, of element: AXUIElement) -> Bool {
        var settable: DarwinBoolean = false
        let error = AXUIElementIsAttributeSettable(element, attribute as CFString, &settable)
        return error == .success && settable.boolValue
    }

    private static func translate(_ error: AXError) -> WindowSystemError? {
        switch error {
        case .success: nil
        case .apiDisabled: .notTrusted
        case .invalidUIElement: .invalidElement
        case .cannotComplete: .noAnswer
        case .attributeUnsupported, .noValue: .unsupported
        default: .failure(code: error.rawValue)
        }
    }

    private static func axValue(_ object: AnyObject, type: AXValueType) -> AXValue? {
        guard CFGetTypeID(object) == AXValueGetTypeID() else { return nil }
        // Checked just above: the object is an AXValue.
        let value = object as! AXValue
        return AXValueGetType(value) == type ? value : nil
    }

    private static func point(_ object: AnyObject) -> CGPoint? {
        guard let value = axValue(object, type: .cgPoint) else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value, .cgPoint, &point) ? point : nil
    }

    private static func size(_ object: AnyObject) -> CGSize? {
        guard let value = axValue(object, type: .cgSize) else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value, .cgSize, &size) ? size : nil
    }

    /// Roles and subroles from AXRoleConstants.h.
    static func kind(role: String?, subrole: String?) -> WindowKind {
        guard role == kAXWindowRole else { return .notPlaceable }
        switch subrole {
        case kAXStandardWindowSubrole: return .standard
        case kAXDialogSubrole, kAXFloatingWindowSubrole: return .auxiliary
        case kAXSystemDialogSubrole, kAXSystemFloatingWindowSubrole: return .notPlaceable
        // Some applications declare no subrole for their main windows.
        default: return .standard
        }
    }
}

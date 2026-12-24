// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation

// Everything MONO Windows asks of macOS goes through `WindowSystem`. The
// engine, the picker and the profiles never see an `AXUIElement`; tests drive
// them with a fake window system, and the real one (`AXWindowSystem`) is the
// only file that moves a window through the Accessibility API.
//
// What the protocol does not offer matters as much as what it does: there is
// no way to read a window's title, its content or its document, no way to
// post an event, and no way to act on anything but a window's position and
// size.

/// A running application, as far as Windows needs to know it.
public struct WindowApplication: Equatable, Hashable, Sendable {
    public var pid: pid_t
    public var bundleID: String?
    /// An ordinary application with a Dock icon (`activationPolicy == .regular`).
    public var isRegular: Bool
    public var isHidden: Bool

    public init(pid: pid_t, bundleID: String?, isRegular: Bool = true, isHidden: Bool = false) {
        self.pid = pid
        self.bundleID = bundleID
        self.isRegular = isRegular
        self.isHidden = isHidden
    }
}

/// An opaque reference to one window of one process. Two references are
/// equal when they designate the same window. Never persisted.
public struct WindowReference: Hashable {
    public let pid: pid_t
    /// The system's own handle (an `AXUIElement` in production, compared
    /// with `CFEqual`; a number in tests).
    public let element: AnyHashable

    public init(pid: pid_t, element: AnyHashable) {
        self.pid = pid
        self.element = element
    }
}

/// What kind of element a reference points at.
public enum WindowKind: Equatable, Sendable {
    /// A document or application window.
    case standard
    /// A dialog or a floating panel: still a window the user can place.
    case auxiliary
    /// A sheet, a system dialog, a popover, or not a window at all.
    case notPlaceable
}

/// The state of a window, read in one go. `frame` is in Accessibility
/// coordinates (top-left origin, y down).
public struct WindowSnapshot: Equatable, Sendable {
    public var frame: CGRect
    public var kind: WindowKind
    public var isMinimised: Bool
    public var isFullScreen: Bool
    /// The application declares the position settable.
    public var canMove: Bool
    /// The application declares the size settable.
    public var canResize: Bool

    public init(
        frame: CGRect,
        kind: WindowKind = .standard,
        isMinimised: Bool = false,
        isFullScreen: Bool = false,
        canMove: Bool = true,
        canResize: Bool = true
    ) {
        self.frame = frame
        self.kind = kind
        self.isMinimised = isMinimised
        self.isFullScreen = isFullScreen
        self.canMove = canMove
        self.canResize = canResize
    }
}

public enum WindowSystemError: Error, Equatable, Sendable {
    /// `kAXErrorAPIDisabled`: MONO is not, or no longer, trusted.
    case notTrusted
    /// `kAXErrorInvalidUIElement`: the window or the application is gone.
    case invalidElement
    /// `kAXErrorCannotComplete`: no answer within the messaging timeout.
    case noAnswer
    /// The element does not have the attribute, or it has no value.
    case unsupported
    /// Any other `AXError`, by its code.
    case failure(code: Int32)

    var issue: WindowsIssue {
        switch self {
        case .notTrusted: .permissionMissing
        case .invalidElement: .windowClosed
        case .noAnswer: .notResponding
        case .unsupported: .notAWindow
        case .failure(let code): .system(code: code)
        }
    }
}

/// The window server, as MONO Windows sees it.
@MainActor
public protocol WindowSystem: AnyObject {
    /// MONO's own process. Its windows are never placed.
    var ownPID: pid_t { get }

    /// The displays attached now. Needs no permission.
    func displays() -> [WindowDisplay]
    /// The application in front. Needs no permission.
    func frontmostApplication() -> WindowApplication?
    /// Every running application. Needs no permission.
    func runningApplications() -> [WindowApplication]
    /// The application behind a process identifier, if it still runs.
    func application(pid: pid_t) -> WindowApplication?
    /// Regular applications that have a window on screen, front to back.
    /// Needs no permission and reads no window title.
    func applicationsFrontToBack() -> [WindowApplication]

    /// The window of `pid` that has the keyboard, or its main window.
    /// `nil` when the application has none.
    func focusedWindow(of pid: pid_t) throws(WindowSystemError) -> WindowReference?
    /// The windows of `pid` on the current Space, front to back as the
    /// application reports them.
    func windows(of pid: pid_t) throws(WindowSystemError) -> [WindowReference]
    func snapshot(of window: WindowReference) throws(WindowSystemError) -> WindowSnapshot
    /// The frame alone, in Accessibility coordinates.
    func frame(of window: WindowReference) throws(WindowSystemError) -> CGRect
    func setPosition(_ position: CGPoint, of window: WindowReference) throws(WindowSystemError)
    func setSize(_ size: CGSize, of window: WindowReference) throws(WindowSystemError)

    /// Brings an application to the front. Used only to give the keyboard
    /// back to the application a picker was summoned over.
    func activate(pid: pid_t)
}

/// Draws translucent rectangles on the real screen to show where windows
/// would go. The rectangles ignore the pointer and never take the keyboard.
@MainActor
public protocol WindowsOverlayPresenting: AnyObject {
    /// Replaces what is shown. Frames are in AppKit coordinates.
    func show(_ frames: [CGRect])
    func hide()
    var isVisible: Bool { get }
}

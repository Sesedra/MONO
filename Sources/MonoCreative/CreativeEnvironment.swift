// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import MonoCore

// Everything Creative needs from outside the module, behind protocols: tests
// use fakes, so that none of them reads a pixel of the screen, shows a system
// prompt or touches the user's clipboard.

/// Why a capture did not happen.
public enum CreativeCaptureError: Error, Equatable, Sendable {
    /// macOS refused: the permission is missing, or was withdrawn meanwhile.
    case permissionMissing
    case cancelled
    /// The window was closed, or the display unplugged, before it was read.
    case targetGone
    /// ScreenCaptureKit's own error code. A number, never a description.
    case system(Int)
}

/// Reads the screen. The live one is `ScreenCaptureKitSource`.
@MainActor
public protocol CreativeScreenReading: AnyObject {
    func displays() -> [CaptureDisplay]
    func pointerLocation() -> CGPoint
    /// Windows of other applications on the current Space, front to back.
    func windows() async throws -> [CaptureWindow]
    /// MONO's own windows are never in the image.
    func image(of piece: CapturePiece, showsPointer: Bool) async throws -> CGImage
    func image(ofWindow id: UInt32, showsPointer: Bool) async throws -> (image: CGImage, scale: CGFloat)
}

/// Shows the windows in which the user chooses what to capture. They exist
/// only between `show` and `hide`.
@MainActor
public protocol CaptureSelecting: AnyObject {
    func show(_ model: CaptureSelectionModel)
    func hide()
    /// Answers a capture that succeeded, over the part of the screen it took.
    func shutter(over rect: CGRect)
    /// Removes whatever `shutter` left on screen, now.
    func cancelShutter()
    /// A display was connected, removed or rearranged during the selection.
    var onDisplayChange: (@MainActor () -> Void)? { get set }
}

/// macOS's own colour sampler.
@MainActor
public protocol CreativeColorSampling: AnyObject {
    /// `nil` when the user pressed Escape.
    func sample() async -> CreativeColor.Conversion?
}

/// Writes to the pasteboard. There is deliberately no way to read it here.
@MainActor
public protocol CreativePasteboardWriting: AnyObject {
    func copyColor(_ text: String)
    /// Marked so that clipboard histories, MONO's included, leave it out.
    func copyPrivateText(_ text: String)
    func copyPrivateImage(_ png: Data)
}

/// The system's open and save panels. The path chosen is used and forgotten:
/// never logged, never stored.
@MainActor
public protocol CreativeFileChoosing: AnyObject {
    func chooseImage() async -> URL?
    func chooseDestination(suggestedName: String, kind: CreativeFileKind) async -> URL?
}

public enum CreativeFileKind: Sendable { case png, text }

/// The way to the Shelf, given by the app shell. Creative does not know the
/// Shelf module.
public struct CreativeShelfPort {
    /// False while the Shelf is off: the button says so.
    public var isAvailable: @MainActor () -> Bool
    /// Hands over PNG data and a file name. `false` when the Shelf refused.
    public var add: @MainActor (_ png: Data, _ name: String) async -> Bool

    public init(
        isAvailable: @escaping @MainActor () -> Bool, add: @escaping @MainActor (_ png: Data, _ name: String) async -> Bool
    ) {
        self.isAvailable = isAvailable
        self.add = add
    }
}

public struct CreativeEnvironment {
    public var screen: any CreativeScreenReading
    public var sampler: any CreativeColorSampling
    public var pasteboard: any CreativePasteboardWriting
    public var files: any CreativeFileChoosing
    public var recognizer: any CreativeTextRecognizing
    public var makeSelector: @MainActor () -> any CaptureSelecting
    public var makePanel: @MainActor () -> any CreativePanelPresenting
    /// Opens System Settings ▸ Privacy & Security ▸ Screen Recording.
    public var openPermissionSettings: @MainActor () -> Void
    /// Fixed words and numbers only.
    public var log: @MainActor (String) -> Void

    public init(
        screen: any CreativeScreenReading,
        sampler: any CreativeColorSampling,
        pasteboard: any CreativePasteboardWriting,
        files: any CreativeFileChoosing,
        recognizer: any CreativeTextRecognizing,
        makeSelector: @escaping @MainActor () -> any CaptureSelecting,
        makePanel: @escaping @MainActor () -> any CreativePanelPresenting,
        openPermissionSettings: @escaping @MainActor () -> Void = {},
        log: @escaping @MainActor (String) -> Void = { _ in }
    ) {
        self.screen = screen
        self.sampler = sampler
        self.pasteboard = pasteboard
        self.files = files
        self.recognizer = recognizer
        self.makeSelector = makeSelector
        self.makePanel = makePanel
        self.openPermissionSettings = openPermissionSettings
        self.log = log
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import CoreGraphics
import MonoCore
@preconcurrency import ScreenCaptureKit

/// The one file of MONO that reads the screen.
///
/// It takes still images (`SCScreenshotManager`, macOS 14), one per call, and
/// never opens a stream: nothing is captured before a call or after it. It
/// never asks for the permission either: `PermissionCenter` does, and the
/// service checks it before any call here. (`SCShareableContent` would show
/// macOS's prompt by itself if it were called without the permission.)
///
/// **Not exercised by any test**: this host has no Screen Recording
/// permission. What the tests cover is the geometry given to it.
@MainActor
public final class ScreenCaptureKitSource: CreativeScreenReading {
    public init() {}

    public func displays() -> [CaptureDisplay] {
        NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return CaptureDisplay(
                id: id.uint32Value, name: screen.localizedName, frame: screen.frame, scale: screen.backingScaleFactor
            )
        }
    }

    public func pointerLocation() -> CGPoint { NSEvent.mouseLocation }

    /// The height that turns AppKit's coordinates into Core Graphics': that
    /// of the display with the menu bar, which AppKit lists first.
    private var primaryHeight: CGFloat { NSScreen.screens.first?.frame.maxY ?? 0 }

    public func windows() async throws -> [CaptureWindow] {
        let content = try await shareableContent()
        // The front-to-back order, from AppKit: window numbers only.
        let order = (NSWindow.windowNumbers(options: .allApplications) ?? []).map(\.uint32Value)
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let own = ProcessInfo.processInfo.processIdentifier
        let height = primaryHeight
        return content.windows
            .filter { window in
                // Layer 0: ordinary windows, not the Dock, menus or overlays.
                window.windowLayer == 0 && window.isOnScreen && rank[window.windowID] != nil
                    && window.frame.width >= 40 && window.frame.height >= 40
                    && window.owningApplication.map { $0.processID != own } ?? false
            }
            .sorted { rank[$0.windowID, default: .max] < rank[$1.windowID, default: .max] }
            .map { window in
                CaptureWindow(
                    id: window.windowID, applicationName: window.owningApplication?.applicationName ?? "",
                    frame: CaptureGeometry.flipped(window.frame, primaryHeight: height)
                )
            }
    }

    public func image(of piece: CapturePiece, showsPointer: Bool) async throws -> CGImage {
        let content = try await shareableContent()
        guard let display = content.displays.first(where: { $0.displayID == piece.displayID }) else {
            throw CreativeCaptureError.targetGone
        }
        let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
        let configuration = Self.configuration(pixels: piece.pixelSize, showsPointer: showsPointer)
        configuration.sourceRect = piece.sourceRect
        return try await take(filter, configuration)
    }

    public func image(ofWindow id: UInt32, showsPointer: Bool) async throws -> (image: CGImage, scale: CGFloat) {
        let content = try await shareableContent()
        guard let window = content.windows.first(where: { $0.windowID == id }) else {
            throw CreativeCaptureError.targetGone
        }
        // The window alone, whole even when others cover it.
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(filter.pointPixelScale)
        let size = CGSize(
            width: (filter.contentRect.width * scale).rounded(), height: (filter.contentRect.height * scale).rounded()
        )
        let configuration = Self.configuration(pixels: size, showsPointer: showsPointer)
        configuration.ignoreShadowsSingleWindow = true
        return (try await take(filter, configuration), scale)
    }

    private static func configuration(pixels: CGSize, showsPointer: Bool) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = max(Int(pixels.width), 1)
        configuration.height = max(Int(pixels.height), 1)
        configuration.captureResolution = .best
        configuration.showsCursor = showsPointer
        return configuration
    }

    private func shareableContent() async throws -> SCShareableContent {
        // The guard that keeps this file from ever causing a system prompt.
        guard CGPreflightScreenCaptureAccess() else { throw CreativeCaptureError.permissionMissing }
        do {
            return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw Self.translate(error)
        }
    }

    private func take(_ filter: SCContentFilter, _ configuration: SCStreamConfiguration) async throws -> CGImage {
        do {
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        } catch {
            throw Self.translate(error)
        }
    }

    /// The system's error as Creative's: a code, never a description.
    nonisolated static func translate(_ error: any Error) -> CreativeCaptureError {
        let error = error as NSError
        guard error.domain == SCStreamErrorDomain else { return .system(error.code) }
        return switch SCStreamError.Code(rawValue: error.code) {
        case .userDeclined: .permissionMissing
        case .noCaptureSource, .noDisplayList, .noWindowList: .targetGone
        default: .system(error.code)
        }
    }
}

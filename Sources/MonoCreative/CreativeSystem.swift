// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import UniformTypeIdentifiers

/// `NSColorSampler`: macOS's own magnifier. It needs no permission, because
/// macOS shows the screen and hands over one colour.
@MainActor
public final class SystemColorSampler: CreativeColorSampling {
    /// Kept while the sampler is up.
    private var sampler: NSColorSampler?

    public init() {}

    public func sample() async -> CreativeColor.Conversion? {
        let sampler = NSColorSampler()
        self.sampler = sampler
        defer { self.sampler = nil }
        guard let color = await sampler.sample() else { return nil }
        // In the space of the display it was read on (Display P3 on most
        // Macs): converted to sRGB here, explicitly.
        return CreativeColor.converting(color)
    }
}

/// Writes to a pasteboard, and never reads one.
@MainActor
public final class CreativePasteboard: CreativePasteboardWriting {
    /// The markers of nspasteboard.org. Clipboard histories that respect them
    /// skip the content; MONO's own refuses either one before reading
    /// anything else (`PasteboardReader`, tested in `CreativePrivacyTests`).
    public static let privateMarkers = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"]

    private let pasteboard: NSPasteboard

    public init(_ pasteboard: NSPasteboard = .general) { self.pasteboard = pasteboard }

    public func copyColor(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    public func copyPrivateText(_ text: String) {
        writePrivately { $0.setString(text, forType: .string) }
    }

    public func copyPrivateImage(_ png: Data) {
        writePrivately { $0.setData(png, forType: .png) }
    }

    private func writePrivately(_ fill: (NSPasteboardItem) -> Void) {
        // Stays on this Mac: Universal Clipboard does not send it to the
        // user's other devices.
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        let item = NSPasteboardItem()
        fill(item)
        for marker in Self.privateMarkers { item.setData(Data(), forType: NSPasteboard.PasteboardType(marker)) }
        pasteboard.writeObjects([item])
    }
}

/// The system's open and save panels, above the Creative panel.
@MainActor
public final class CreativeFilePanels: CreativeFileChoosing {
    public init() {}

    public func chooseImage() async -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        return await run(panel) ? panel.url : nil
    }

    public func chooseDestination(suggestedName: String, kind: CreativeFileKind) async -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [kind == .png ? .png : .plainText]
        panel.nameFieldStringValue = suggestedName
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        return await run(panel) ? panel.url : nil
    }

    private func run(_ panel: NSSavePanel) async -> Bool {
        panel.level = .modalPanel
        // The user asked for this dialog from a panel that does not activate
        // MONO; the dialog needs an active application to be typed in.
        NSApp.activate()
        return await withCheckedContinuation { continuation in
            panel.begin { continuation.resume(returning: $0 == .OK) }
        }
    }
}

public extension CreativeEnvironment {
    /// The production environment. The app shell sets
    /// `openPermissionSettings`.
    @MainActor
    static func live(
        motion: @escaping @MainActor () -> MonoMotionPreference = { .system },
        transparency: @escaping @MainActor () -> MonoTransparencyPreference = { .system }
    ) -> CreativeEnvironment {
        CreativeEnvironment(
            screen: ScreenCaptureKitSource(),
            sampler: SystemColorSampler(),
            pasteboard: CreativePasteboard(),
            files: CreativeFilePanels(),
            recognizer: VisionTextRecognizer(),
            makeSelector: { CaptureOverlayController(motion: motion, transparency: transparency) },
            makePanel: { CreativePanelController(motion: motion, transparency: transparency) },
            // Fixed words and error numbers, written by this module.
            log: { MonoLog.creative.info("\($0, privacy: .public)") }
        )
    }
}

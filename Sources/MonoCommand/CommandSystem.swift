// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import UniformTypeIdentifiers

/// `NSWorkspace` behind `CommandWorkspace`.
@MainActor
public final class SystemCommandWorkspace: CommandWorkspace {
    /// `NSImage` is not `Sendable`; the icon is created on a background
    /// thread and only handed over, never shared.
    private struct IconBox: @unchecked Sendable {
        let image: NSImage
    }

    private var typeIcons: [String: NSImage] = [:]

    public init() {}

    public var ownProcessIdentifier: Int32 { ProcessInfo.processInfo.processIdentifier }

    public func frontmostApplication() -> CommandAppReference? {
        NSWorkspace.shared.frontmostApplication.map {
            CommandAppReference(processIdentifier: $0.processIdentifier, bundleIdentifier: $0.bundleIdentifier)
        }
    }

    public func activate(_ application: CommandAppReference) {
        NSRunningApplication(processIdentifier: application.processIdentifier)?.activate()
    }

    public func openApplication(atPath path: String) async -> Bool {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        return await withCheckedContinuation { continuation in
            NSWorkspace.shared.openApplication(
                at: URL(fileURLWithPath: path, isDirectory: true), configuration: configuration
            ) { _, error in
                continuation.resume(returning: error == nil)
            }
        }
    }

    public func openFile(atPath path: String) async -> Bool {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        return await withCheckedContinuation { continuation in
            NSWorkspace.shared.open(URL(fileURLWithPath: path), configuration: configuration) { _, error in
                continuation.resume(returning: error == nil)
            }
        }
    }

    public func revealInFinder(path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    public func applicationIcon(atPath path: String) async -> NSImage? {
        await Task.detached(priority: .userInitiated) {
            IconBox(image: NSWorkspace.shared.icon(forFile: path))
        }.value.image
    }

    public func fileTypeIcon(forName name: String, isFolder: Bool) -> NSImage? {
        let key = isFolder ? "/" : (name as NSString).pathExtension.lowercased()
        if let icon = typeIcons[key] { return icon }
        let type: UTType = isFolder ? .folder : (UTType(filenameExtension: key) ?? .data)
        let icon = NSWorkspace.shared.icon(for: type)
        if typeIcons.count >= 64 { typeIcons.removeAll() }
        typeIcons[key] = icon
        return icon
    }
}

/// The general pasteboard, write only.
@MainActor
public final class SystemCommandPasteboard: CommandPasteboardWriting {
    public init() {}

    public func write(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}

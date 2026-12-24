// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

#if DEBUG
import AppKit
import MonoCore
import MonoDesignSystem
import MonoIsland
import SwiftUI

/// Development aid, compiled into Debug builds only.
///
/// `open "mono://debug/snapshots?dir=<folder>"` walks through MONO's real
/// windows and writes each one to a PNG, rendered by the app itself. It
/// exists because screen capture needs a Screen Recording permission that a
/// build machine may not have. Limits: translucent materials and the window
/// shadow are not reproduced (the layer tree is rendered without the
/// compositor), so these images document layout and content, not final pixels.
@MainActor
enum DebugSnapshots {
    static func write(_ window: NSWindow, to url: URL, includeFrame: Bool = true, backdrop: NSColor? = nil) {
        guard let content = window.contentView else { return }
        let view = includeFrame ? (content.superview ?? content) : content
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        var output = rep
        if let backdrop {
            // Stand-in for what the compositor would put behind a translucent window.
            let canvas = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: rep.pixelsWide, pixelsHigh: rep.pixelsHigh,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            )!
            canvas.size = rep.size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: canvas)
            backdrop.setFill()
            NSRect(origin: .zero, size: rep.size).fill()
            rep.draw(in: NSRect(origin: .zero, size: rep.size))
            NSGraphicsContext.restoreGraphicsState()
            output = canvas
        }
        guard let data = output.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: url)
    }

    static func layerTree(_ layer: CALayer?, depth: Int = 0) -> String {
        guard let layer else { return "" }
        var line = String(repeating: "  ", count: depth)
        line += "\(type(of: layer)) frame=\(layer.frame.integral) op=\(layer.opacity) hidden=\(layer.isHidden)"
        if let color = layer.backgroundColor { line += " bg=\(color.components ?? [])" }
        if layer.cornerRadius > 0 { line += " r=\(layer.cornerRadius)" }
        if let filters = layer.filters, !filters.isEmpty { line += " filters=\(filters)" }
        if layer.compositingFilter != nil { line += " comp=\(layer.compositingFilter!)" }
        if layer.mask != nil { line += " masked" }
        if layer.contents != nil { line += " contents" }
        var out = line + "\n"
        for sub in layer.sublayers ?? [] { out += layerTree(sub, depth: depth + 1) }
        return out
    }

    static func pause(_ seconds: Double = 0.7) async {
        try? await Task.sleep(for: .seconds(seconds))
    }
}

extension AppController {
    func runDebugSnapshots(into directory: URL) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let settings = debugServices.settings
            let originalAppearance = settings.appearance

            for (appearance, suffix) in [(AppAppearance.dark, "dark"), (AppAppearance.light, "light")] {
                settings.appearance = appearance
                await DebugSnapshots.pause(0.5)
                let sections: [SettingsSection] = appearance == .dark ? SettingsSection.allCases : [.general, .island]
                for section in sections {
                    showSettings(section)
                    await DebugSnapshots.pause()
                    if let window = debugSettingsWindow {
                        DebugSnapshots.write(window, to: directory.appendingPathComponent("settings-\(section.rawValue)-\(suffix).png"))
                    }
                }
            }
            settings.appearance = .dark
            debugSettingsWindow?.close()

            for step in OnboardingStep.allCases {
                showOnboarding(at: step)
                await DebugSnapshots.pause()
                if let window = debugOnboardingWindow {
                    DebugSnapshots.write(window, to: directory.appendingPathComponent("onboarding-\(step.rawValue + 1)-\(step).png"))
                }
            }
            debugOnboardingWindow?.close()

            // The quick panel lives in a popover whose text is vibrant, which an
            // off-screen render cannot reproduce. Host the same view, with the
            // same live services, in a plain window instead.
            let quickPanel = QuickPanelView(services: debugServices, openSettings: { _ in }, quit: {})
                .monoEnvironment()
                .background(Color(nsColor: .windowBackgroundColor))
            let quickHost = NSHostingController(rootView: quickPanel)
            let quickWindow = NSWindow(contentViewController: quickHost)
            quickWindow.styleMask = [.borderless]
            quickWindow.setFrameOrigin(NSPoint(x: -4000, y: -4000))
            quickWindow.orderFrontRegardless()
            await DebugSnapshots.pause()
            DebugSnapshots.write(quickWindow, to: directory.appendingPathComponent("quick-panel.png"), includeFrame: false)
            quickWindow.close()

            // Island: drive the real controller through its states.
            let island = debugServices.island
            @MainActor func islandShot(_ name: String) async {
                await DebugSnapshots.pause(0.9)
                if let panel = NSApp.windows.first(where: { $0.accessibilityLabel() == "MONO Island" && $0.isVisible }) {
                    DebugSnapshots.write(panel, to: directory.appendingPathComponent("island-\(name).png"), includeFrame: false, backdrop: NSColor(white: 0.42, alpha: 1))
                }
            }
            if island.isRunning {
                let islandSettings = debugServices.islandSettings
                let originalResting = islandSettings.restingStyle
                islandSettings.restingStyle = .compact
                await islandShot("compact")
                island.toggleExpanded()
                await DebugSnapshots.pause(1.2)
                await islandShot("expanded")
                if let panel = NSApp.windows.first(where: { $0.accessibilityLabel() == "MONO Island" && $0.isVisible }) {
                    try? DebugSnapshots.layerTree(panel.contentView?.layer)
                        .write(to: directory.appendingPathComponent("island-expanded-layers.txt"), atomically: true, encoding: .utf8)
                }
                island.toggleExpanded()
                await DebugSnapshots.pause(0.8)
                if let battery = island.battery {
                    island.debugPresent(IslandController.powerActivity(for: battery))
                }
                await islandShot("activity")
                await DebugSnapshots.pause(3.2)
                islandSettings.restingStyle = .minimal
                await islandShot("idle")
                islandSettings.restingStyle = originalResting
            }

            settings.appearance = originalAppearance
            // The folder was chosen by whoever opened the URL: it is not logged (QA3-61).
            MonoLog.app.info("debug snapshots written")
            try? "done".write(to: directory.appendingPathComponent(".done"), atomically: true, encoding: .utf8)
        }
    }
}
#endif

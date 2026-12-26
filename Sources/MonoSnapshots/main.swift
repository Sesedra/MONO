// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoDesignSystem
import SwiftUI

// MonoSnapshots — a development tool, never shipped in MONO.app.
//
// Renders SwiftUI views off screen to PNG files so that layout and content
// can be reviewed without launching MONO, without a Screen Recording
// permission, and without touching the user's preferences.
//
//   swift run MonoSnapshots <output-folder> [name-filter]
//   swift run MonoSnapshots --motion-cost     (see MotionCost.swift)
//   swift run MonoSnapshots --surface-cost    (see SurfaceCost.swift; also --idle-cost)
//   swift run MonoSnapshots --bench [filter]  (see InteractionBench.swift, scripts/dev/motion.sh)
//
// Each scene is rendered in dark and light unless it says otherwise.
// Limits: translucent materials, vibrancy and window shadows are not
// reproduced, and system controls draw in their inactive style. These images
// document layout, hierarchy and content; they are not final pixels.

@MainActor
func render(_ scene: SnapshotScene, scheme: ColorScheme, to folder: URL) {
    let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
    let backdrop = scene.backdrop ?? Color(nsColor: .windowBackgroundColor)
    let root = scene.makeView()
        .monoEnvironment()
        .environment(\.colorScheme, scheme)
        .background(backdrop)
    let host = NSHostingView(rootView: root)
    host.appearance = appearance

    let size = scene.size ?? host.fittingSize
    let window = NSWindow(
        contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size),
        styleMask: [.borderless], backing: .buffered, defer: false
    )
    window.appearance = appearance
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.setContentSize(size)
    window.orderFrontRegardless()

    // Let SwiftUI lay out, run `onAppear` and settle short animations.
    RunLoop.main.run(until: Date().addingTimeInterval(scene.settle))
    host.layoutSubtreeIfNeeded()

    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
        host.cacheDisplay(in: host.bounds, to: rep)
        let suffix = scene.schemes.count > 1 ? (scheme == .dark ? "-dark" : "-light") : ""
        let url = folder.appendingPathComponent("\(scene.name)\(suffix).png")
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print("wrote \(url.lastPathComponent) (\(Int(size.width))×\(Int(size.height)))")
    }
    window.orderOut(nil)
    window.contentView = nil
}

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "--motion-cost" {
    MotionCost.run(filter: arguments.dropFirst().first, changes: arguments.dropFirst(2).first.flatMap(Int.init) ?? 6)
}
if arguments.first == "--motion-hands" { MotionCost.hands() }
if arguments.first == "--surface-cost" { SurfaceCost.run(Array(arguments.dropFirst())) }
if arguments.first == "--idle-cost" { SurfaceCost.runIdle(arguments.dropFirst().first) }
if arguments.first == "--endure" { InteractionBench.endure(Array(arguments.dropFirst())) }
if arguments.first == "--bench" { InteractionBench.run(Array(arguments.dropFirst())) }
guard let outputPath = arguments.first else {
    print("usage: MonoSnapshots <output-folder> [name-filter]")
    print("scenes:")
    for scene in SnapshotScenes.all { print("  \(scene.name)") }
    exit(2)
}
let folder = URL(fileURLWithPath: outputPath)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let filter = arguments.dropFirst().first

let application = NSApplication.shared
application.setActivationPolicy(.accessory)

var count = 0
for scene in SnapshotScenes.all where filter.map({ scene.name.contains($0) }) ?? true {
    for scheme in scene.schemes {
        render(scene, scheme: scheme, to: folder)
        count += 1
    }
}
print("\(count) image(s) in \(folder.path)")
exit(count > 0 ? 0 : 1)

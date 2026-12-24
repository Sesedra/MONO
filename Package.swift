// swift-tools-version: 6.0
// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later
// MONO — modular monolith. One package, one target per module.
// See docs/architecture.md for the dependency rules.

import PackageDescription

let package = Package(
    name: "MONO",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MONO", targets: ["MONO"]),
    ],
    dependencies: [
        // The one third-party dependency: installs signed updates (D47).
        // Exact on purpose; `Package.resolved` holds its revision.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1"),
    ],
    targets: [
        // Foundation layer: no dependency on any other MONO module.
        .target(name: "MonoCore"),
        .target(name: "MonoDesignSystem"),

        // Service layer: depends on MonoCore only.
        .target(name: "MonoStorage", dependencies: ["MonoCore"],
                linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "MonoPermissions", dependencies: ["MonoCore"]),
        .target(name: "MonoShortcuts", dependencies: ["MonoCore"]),
        // The one reader of system metrics, shared by Monitor and the Island.
        .target(name: "MonoMetrics", dependencies: ["MonoCore"]),
        // The one way out to the network (docs/network.md). Only MonoApp sees it.
        .target(name: "MonoNetwork", dependencies: ["MonoCore"]),

        // The one module that sees Sparkle (docs/secure-updates.md).
        .target(name: "MonoUpdates", dependencies: ["MonoCore", .product(name: "Sparkle", package: "Sparkle")]),

        // Feature layer: depends on MonoCore + MonoDesignSystem, never on another feature.
        .target(name: "MonoIsland", dependencies: ["MonoCore", "MonoDesignSystem"]),
        // Clipboard also stores records, so it sees the storage service.
        .target(name: "MonoClipboard", dependencies: ["MonoCore", "MonoDesignSystem", "MonoStorage"]),
        // Command keeps favourites and recents, so it sees the storage service.
        .target(name: "MonoCommand", dependencies: ["MonoCore", "MonoDesignSystem", "MonoStorage"]),
        .target(name: "MonoWindows", dependencies: ["MonoCore", "MonoDesignSystem"]),
        // Monitor reads the shared metrics service; it owns no sampler.
        .target(name: "MonoMonitor", dependencies: ["MonoCore", "MonoDesignSystem", "MonoMetrics"]),
        .target(name: "MonoShelf", dependencies: ["MonoCore", "MonoDesignSystem", "MonoStorage"]),
        .target(name: "MonoCreative", dependencies: ["MonoCore", "MonoDesignSystem", "MonoStorage"]),

        // Application shell: the only target allowed to see everything.
        .target(name: "MonoApp", dependencies: [
            "MonoCore", "MonoDesignSystem", "MonoStorage",
            "MonoPermissions", "MonoShortcuts", "MonoIsland", "MonoClipboard",
            "MonoCommand", "MonoWindows", "MonoMetrics", "MonoMonitor", "MonoShelf",
            "MonoCreative", "MonoNetwork", "MonoUpdates",
        ]),
        .executableTarget(name: "MONO", dependencies: ["MonoApp"], linkerSettings: [
            // Where scripts/build.sh puts Sparkle.framework.
            .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
        ]),

        // Development tool: renders views off screen to PNG. Not part of MONO.app.
        .executableTarget(name: "MonoSnapshots", dependencies: [
            "MonoApp", "MonoCore", "MonoDesignSystem", "MonoStorage",
            "MonoPermissions", "MonoShortcuts", "MonoIsland", "MonoClipboard",
            "MonoCommand", "MonoWindows", "MonoMetrics", "MonoMonitor", "MonoShelf",
            "MonoCreative", "MonoUpdates",
        ]),
        // Development tool: seeds a folder with synthetic clipboard items and
        // prints timings. Not part of MONO.app. See docs/clipboard.md.
        .executableTarget(name: "MonoClipboardBench", dependencies: ["MonoClipboard", "MonoCore"]),

        .testTarget(name: "MonoCoreTests", dependencies: ["MonoCore"]),
        .testTarget(name: "MonoDesignSystemTests", dependencies: ["MonoDesignSystem"]),
        .testTarget(name: "MonoStorageTests", dependencies: ["MonoStorage", "MonoCore"]),
        .testTarget(name: "MonoPermissionsTests", dependencies: ["MonoPermissions", "MonoCore"]),
        .testTarget(name: "MonoShortcutsTests", dependencies: ["MonoShortcuts", "MonoCore"]),
        .testTarget(name: "MonoNetworkTests", dependencies: ["MonoNetwork", "MonoCore"]),
        .testTarget(name: "MonoUpdatesTests", dependencies: ["MonoUpdates", "MonoCore", .product(name: "Sparkle", package: "Sparkle")]),
        .testTarget(name: "MonoMetricsTests", dependencies: ["MonoMetrics"]),
        .testTarget(name: "MonoIslandTests", dependencies: ["MonoIsland", "MonoCore"]),
        .testTarget(name: "MonoClipboardTests", dependencies: ["MonoClipboard", "MonoCore", "MonoStorage"]),
        .testTarget(name: "MonoCommandTests", dependencies: ["MonoCommand", "MonoCore", "MonoStorage"]),
        .testTarget(name: "MonoWindowsTests", dependencies: ["MonoWindows", "MonoCore"]),
        .testTarget(name: "MonoMonitorTests", dependencies: ["MonoMonitor", "MonoMetrics", "MonoCore"]),
        .testTarget(name: "MonoShelfTests", dependencies: ["MonoShelf", "MonoCore", "MonoStorage"]),
        .testTarget(name: "MonoCreativeTests", dependencies: ["MonoCreative", "MonoCore", "MonoStorage"]),
        .testTarget(name: "MonoAppTests", dependencies: ["MonoApp", "MonoCore", "MonoStorage", "MonoNetwork", "MonoUpdates"]),
    ],
    swiftLanguageModes: [.v6]
)

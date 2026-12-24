// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoApp
import MonoCore
import MonoCreative
import MonoDesignSystem
import MonoIsland
import SwiftUI

// Scenes for: creative. Synthetic throughout: the images are drawn here, no
// screen is read, no permission asked, no clipboard touched.
extension SnapshotScenes {
    static var creative: [SnapshotScene] {
        let island = MonoColor.islandBackground
        return [
            panel("creative-launcher") { .launcher(launcher(recent: CreativeSamples.colors)) },
            panel("creative-launcher-first") { .launcher(launcher(recent: [])) },
            panel("creative-studio") { .studio(CreativeSamples.studio()) },
            panel("creative-studio-editing") {
                let model = CreativeSamples.studio()
                model.beginEditing()
                return .studio(model)
            },
            panel("creative-studio-invalid") {
                let model = CreativeSamples.studio()
                model.type("FF5C9", in: .hex)
                return .studio(model)
            },
            panel("creative-studio-undo") {
                let model = CreativeSamples.studio(color: CreativeColor(red: 0x10, green: 0x28, blue: 0x60, alpha: 0xB0))
                model.library.deletePalette(model.library.palettes[0].id)
                return .studio(model)
            },
            panel("creative-preview") { .preview(CreativeSamples.preview()) },
            panel("creative-text-done", settle: 1.6) { .text(CreativeSamples.text(CreativeSamples.notice)) },
            panel("creative-text-reading") { .text(CreativeSamples.text(CreativeSamples.notice, delay: 60)) },
            panel("creative-text-empty", settle: 1) { .text(CreativeSamples.text(CreativeSamples.landscape, lines: [])) },
            panel("creative-text-ready") { .text(CreativeSamples.text(nil)) },
            panel("creative-permission") { .permission(CreativeSamples.permission()) },
            panel("creative-permission-revoked") { .permission(CreativeSamples.permission(revoked: true)) },
            panel("creative-failure") {
                .failure(CreativeFailureModel(message: "Nothing was kept. The display may have changed while you were choosing."))
            },
            SnapshotScene("creative-selection", size: CGSize(width: 1000, height: 620), schemes: [.dark]) {
                CaptureSelectionPreview(model: CreativeSamples.selection(), frame: CreativeSamples.screen)
                    .background(Image(decorative: CreativeSamples.landscape, scale: 1).resizable())
            },
            SnapshotScene("creative-pane", size: CGSize(width: 640, height: 1180)) {
                CreativePane(creative: CreativeSamples.handle(), isOn: { true }, languages: ["en-US", "fr-FR"])
            },
            SnapshotScene("creative-island", schemes: [.dark], backdrop: island) {
                VStack(alignment: .leading, spacing: MonoSpacing.md) {
                    ForEach([true, false], id: \.self) { hasColors in
                        let widget = CreativeSamples.widget(hasColors: hasColors)
                        HStack(spacing: MonoSpacing.md) {
                            IslandWidgetPreview(widget: widget, width: 189)
                            IslandWidgetPreview(widget: widget, part: .compact(height: 32), width: 40)
                        }
                        IslandWidgetPreview(widget: widget, part: .detail, width: 390)
                    }
                }
                .padding(MonoSpacing.md)
            },
        ]
    }

    private static func panel(
        _ name: String, settle: TimeInterval = 0.8, _ content: @escaping @MainActor () -> CreativePanelContent
    ) -> SnapshotScene {
        SnapshotScene(name, settle: settle) { CreativePanelView(content: content()).padding(MonoSpacing.xl) }
    }

    private static func launcher(recent: [CreativeColor]) -> CreativeLauncherModel {
        let model = CreativeLauncherModel(recent: recent, offersClipboard: !recent.isEmpty)
        model.onSettings = {}
        return model
    }
}

@MainActor
private enum CreativeSamples {
    static let colors = ["FF5C9A", "2F6FED", "3BA776", "FF8A3D", "6B4DE6", "F2C94C", "0F766E", "E5E7EB", "B42318"]
        .compactMap { CreativeColorParser.parse($0) }
    static let screen = CGRect(x: 0, y: 0, width: 1000, height: 620)
    /// Models hold their owners weakly; the scenes keep them alive.
    private static var kept: [AnyObject] = []

    private final class Permissions: PermissionProviding {
        func status(of kind: PermissionKind) -> PermissionStatus { .notGranted }
    }

    private final class Nowhere: CreativePasteboardWriting, CreativeFileChoosing {
        func copyColor(_ text: String) {}
        func copyPrivateText(_ text: String) {}
        func copyPrivateImage(_ png: Data) {}
        func chooseImage() async -> URL? { nil }
        func chooseDestination(suggestedName: String, kind: CreativeFileKind) async -> URL? { nil }
    }

    private struct Recognizer: CreativeTextRecognizing {
        let lines: [RecognisedLine]
        let delay: Double
        func supportedLanguages() -> [String] { ["en-US", "fr-FR"] }
        func recognise(
            _ image: CGImage, options: TextRecognitionOptions, progress: @escaping @Sendable (Double) -> Void
        ) async throws -> [RecognisedLine] {
            if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
            return lines
        }
    }

    static func library(hasColors: Bool = true) -> CreativeLibrary {
        let library = CreativeLibrary(store: InMemoryPreferences())
        guard hasColors else { return library }
        for color in colors.reversed() { library.record(color, limit: 24) }
        library.addPalette(named: "Autumn poster", colors: ["FF8A3D", "F2C94C", "B42318", "1F2937", "E5E7EB"].compactMap { CreativeColorParser.parse($0) })
        library.addPalette(named: "Interface", colors: Array(colors[1...4]))
        return library
    }

    static func studio(color: CreativeColor? = nil) -> CreativeStudioModel {
        let model = CreativeStudioModel(
            color: color, library: library(), settings: CreativeSettings(store: InMemoryPreferences()),
            pasteboard: Nowhere(), clipboardColor: { nil }
        )
        model.onSettings = {}
        return model
    }

    static func preview() -> CreativePreviewModel {
        CreativePreviewModel(
            image: CreativeImage(cgImage: landscape, scale: 2, origin: .capture(.area)), fileName: "Capture",
            pasteboard: Nowhere(), files: Nowhere(), shelf: CreativeShelfPort(isAvailable: { true }) { _, _ in true }
        )
    }

    static func text(_ image: CGImage?, lines: [RecognisedLine]? = nil, delay: Double = 0) -> CreativeTextModel {
        let model = CreativeTextModel(
            recognizer: Recognizer(lines: lines ?? noticeLines, delay: delay),
            settings: CreativeSettings(store: InMemoryPreferences()), pasteboard: Nowhere(), files: Nowhere(), fileName: "Text"
        )
        model.onSettings = {}
        kept.append(model)
        if let image { model.read(CreativeImage(cgImage: image, scale: 2, origin: .file)) }
        return model
    }

    static func permission(revoked: Bool = false) -> CreativePermissionModel {
        CreativePermissionModel(permissions: Permissions(), wasRevoked: revoked, openSettings: {})
    }

    static func handle(hasColors: Bool = true) -> CreativeHandle {
        CreativeHandle(
            settings: CreativeSettings(store: InMemoryPreferences()), library: library(hasColors: hasColors),
            permissions: Permissions(), openScreenRecordingSettings: {}
        )
    }

    static func widget(hasColors: Bool) -> CreativeIslandWidget {
        CreativeIslandWidget(preview: handle(hasColors: hasColors))
    }

    static func selection() -> CaptureSelectionModel {
        let model = CaptureSelectionModel(
            target: .area, displays: [CaptureDisplay(id: 1, name: "Display", frame: screen, scale: 2)]
        )
        model.pointerDown(at: CGPoint(x: 300, y: 200))
        model.pointerUp(at: CGPoint(x: 740, y: 448))
        return model
    }

    // MARK: Drawings

    static let landscape: CGImage = draw(880, 496) { context, size in
        func color(_ hex: String) -> CGColor {
            let c = CreativeColorParser.parse(hex)?.components ?? .black
            return CGColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: 1)
        }
        context.setFillColor(color("463466"))
        context.fill(CGRect(origin: .zero, size: size))
        context.setFillColor(color("FF6B2C"))
        context.fillEllipse(in: CGRect(x: 560, y: 220, width: 170, height: 170))
        for (hex, top) in [("B7A0FF", 200.0), ("0B3A78", 110.0)] {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: top - 60))
            path.addCurve(
                to: CGPoint(x: size.width, y: top + 30), control1: CGPoint(x: 260, y: top + 130),
                control2: CGPoint(x: 560, y: top - 210)
            )
            path.addLine(to: CGPoint(x: size.width, y: 0))
            path.addLine(to: .zero)
            context.setFillColor(color(hex))
            context.addPath(path)
            context.fillPath()
        }
    }

    private static let noticeRows = ["OPENING HOURS", "Monday to Friday", "9:00 – 18:00", "Saturday", "10:00 – 16:00", "Closed on Sunday"]

    static let notice: CGImage = draw(600, 600) { context, size in
        context.setFillColor(.white)
        context.fill(CGRect(origin: .zero, size: size))
        for (index, row) in noticeRows.enumerated() {
            context.textPosition = CGPoint(x: 50, y: size.height - 90 - CGFloat(index) * 80)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: row, attributes: [
                .font: NSFont.systemFont(ofSize: index == 0 ? 38 : 30, weight: index == 0 ? .semibold : .regular),
                .foregroundColor: NSColor.black,
            ])), context)
        }
    }

    static let noticeLines = noticeRows.enumerated().map { index, row in
        RecognisedLine(text: row, box: CGRect(
            x: 45 / 600, y: (60 + Double(index) * 80) / 600, width: Double(row.count) * 18 / 600, height: 42 / 600
        ))
    }

    private static func draw(_ width: Int, _ height: Int, _ body: (CGContext, CGSize) -> Void) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        body(context, CGSize(width: width, height: height))
        return context.makeImage()!
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

// Generates Resources/MONO.icns from code, so the icon has no binary source
// of truth. Usage: swift scripts/make-icon.swift <output-directory>
//
// The mark is a circle, half filled, white on black. In the open half, the
// colours of the Island. Three drawings, because one does not survive every
// size: under 24 pixels a thicker, larger mark on whole pixels and no colour;
// up to 64 a larger mark with a hint of it; the full drawing above.
//
// The plate is the macOS grid: 824 points on 1024, continuous corners. macOS
// 26 cuts it again to its own shape (measured: the same insets as the
// system's applications); macOS 14 and 15 show it as it is drawn here.
import AppKit
import SwiftUI

let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Resources")
let iconset = FileManager.default.temporaryDirectory
    .appendingPathComponent("MONO-\(ProcessInfo.processInfo.processIdentifier).iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [
        CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, alpha,
    ])!
}

func gradient(_ colors: [CGColor], _ stops: [CGFloat]? = nil) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors as CFArray, locations: stops)!
}

func render(pixels: Int) -> Data {
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    let size = CGFloat(pixels)
    let isTiny = pixels < 24, isSmall = pixels <= 64
    let margin = isTiny ? 1 : isSmall ? (size * 100 / 1024).rounded() : size * 100 / 1024
    let plate = CGRect(x: 0, y: 0, width: size, height: size).insetBy(dx: margin, dy: margin)
    let shape = RoundedRectangle(cornerRadius: plate.width * 0.225, style: .continuous).path(in: plate).cgPath

    // The soft shadow of the macOS template, only where it can be seen.
    if !isSmall {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -size * 10 / 1024), blur: size * 20 / 1024, color: color(0x000000, 0.3))
        context.addPath(shape)
        context.setFillColor(color(0x0A0A0A))
        context.fillPath()
        context.restoreGState()
    }
    context.saveGState()
    context.addPath(shape)
    context.clip()
    // Graphite above, black below: the plate stays readable on a dark Dock.
    context.drawLinearGradient(
        gradient([color(0x3A3A3E), color(0x161618), color(0x050506)], [0, 0.5, 1]),
        start: CGPoint(x: plate.midX, y: plate.maxY), end: CGPoint(x: plate.midX, y: plate.minY), options: []
    )
    if !isTiny {
        // An edge of light, brighter above.
        let width = max(size * 5 / 1024, 1)
        context.addPath(shape)
        context.setLineWidth(width * 2)
        context.replacePathWithStrokedPath()
        context.clip()
        context.drawLinearGradient(
            gradient([color(0xFFFFFF, 0.34), color(0xFFFFFF, 0.06)]),
            start: CGPoint(x: plate.midX, y: plate.maxY), end: CGPoint(x: plate.midX, y: plate.minY), options: []
        )
    }
    context.restoreGState()

    let diameter = isTiny ? plate.width - 2 * (plate.width * 0.15).rounded()
        : isSmall ? plate.width - 2 * (plate.width * 0.18).rounded() : plate.width * 0.6
    let mark = CGRect(x: plate.midX - diameter / 2, y: plate.midY - diameter / 2, width: diameter, height: diameter)
    let line = isTiny ? max(1, (diameter / 7).rounded()) : isSmall ? max(1, diameter / 9) : diameter / 13
    let center = CGPoint(x: mark.midX, y: mark.midY)

    // The open half: the colours of the Island, lit from its rim.
    if !isTiny {
        context.saveGState()
        context.addArc(center: center, radius: diameter / 2 - line / 2, startAngle: .pi / 2, endAngle: -.pi / 2, clockwise: true)
        context.closePath()
        context.clip()
        context.setFillColor(color(0x08080A))
        context.fill(mark)
        let lights: [(UInt32, CGPoint)] = [
            (0x37DCC6, CGPoint(x: 0.80, y: 1.00)), (0x7C6CFF, CGPoint(x: 1.05, y: 0.50)), (0xFF5C9A, CGPoint(x: 0.76, y: 0.00)),
        ]
        for (hex, place) in lights {
            let spot = CGPoint(x: mark.minX + place.x * diameter, y: mark.minY + place.y * diameter)
            context.setBlendMode(.screen)
            context.drawRadialGradient(
                gradient([color(hex, 0.95), color(hex, 0.45), color(hex, 0)], [0, 0.45, 1]),
                startCenter: spot, startRadius: 0, endCenter: spot, endRadius: diameter * 0.44, options: []
            )
        }
        context.restoreGState()
    }

    context.setStrokeColor(color(0xF7F7F9))
    context.setFillColor(color(0xF7F7F9))
    context.setLineWidth(line)
    context.strokeEllipse(in: mark.insetBy(dx: line / 2, dy: line / 2))
    context.addArc(center: center, radius: diameter / 2 - line / 2, startAngle: .pi / 2, endAngle: .pi * 3 / 2, clockwise: false)
    context.closePath()
    context.fillPath()

    let rep = NSBitmapImageRep(cgImage: context.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
    try render(pixels: points * scale).write(to: iconset.appendingPathComponent(name))
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconset.path, "-o", output.appendingPathComponent("MONO.icns").path]
try process.run()
process.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
exit(process.terminationStatus)

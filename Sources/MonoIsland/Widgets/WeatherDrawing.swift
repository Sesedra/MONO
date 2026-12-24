// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoDesignSystem
import SwiftUI

/// The paint of a weather tile: one flat sky per condition.
struct WeatherSky: Equatable {
    var condition: WeatherCondition
    var isNight: Bool

    init(_ moment: WeatherMoment) { self.init(condition: moment.condition, isNight: !moment.isDay) }

    init(condition: WeatherCondition, isNight: Bool) {
        self.condition = condition
        self.isNight = isNight
    }

    var canvas: PlayfulColor {
        if condition == .storm { return PlayfulPalette.stormSky }
        if isNight { return PlayfulPalette.nightSky }
        return switch condition {
        case .overcast, .fog: PlayfulPalette.greySky
        case .snow: PlayfulPalette.snowSky
        default: PlayfulPalette.daySky
        }
    }

    var ink: PlayfulColor { isNight || condition == .storm ? PlayfulPalette.paper : PlayfulPalette.ink }

    var falling: MonoFalling.Mark? {
        switch condition {
        case .rain, .storm: .rain
        case .snow: .snow
        default: nil
        }
    }

    var fallingColor: PlayfulColor {
        if condition == .snow { return PlayfulPalette.white }
        return ink == PlayfulPalette.paper ? PlayfulPalette.daySky : PlayfulPalette.rainDrop
    }
}

/// A marshmallow, dressed for the weather. Drawn once per condition.
struct WeatherCharacter: View {
    let condition: WeatherCondition
    let isNight: Bool

    private static let ink = PlayfulPalette.ink.color
    private static let paper = PlayfulPalette.paper.color
    private static let coral = PlayfulPalette.coral.color
    private static let sun = PlayfulPalette.sun.color

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 100
            context.translateBy(x: (size.width - 100 * scale) / 2, y: (size.height - 100 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            Self.draw(condition, isNight: isNight, in: &context)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private static func draw(_ condition: WeatherCondition, isNight: Bool, in context: inout GraphicsContext) {
        switch condition {
        case .clear where isNight: moon(&context)
        case .clear: sunshine(&context)
        case .cloudy:
            if isNight { moon(&context) } else { sunshine(&context) }
            cloud(&context, at: CGPoint(x: 34, y: 27), color: PlayfulPalette.white.color)
        case .overcast: cloud(&context, at: CGPoint(x: 50, y: 22), color: PlayfulPalette.white.color)
        case .storm: bolt(&context)
        default: break
        }
        body(&context)
        face(condition, isNight: isNight, &context)
        switch condition {
        case .rain, .storm: umbrella(&context)
        case .snow: woollens(&context)
        case .fog: mist(&context)
        case .clear where isNight, .cloudy where isNight: nightcap(&context)
        default: break
        }
    }

    private static func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat = 0) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: radius)
    }

    private static func dot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
    }

    private static func line(_ points: [CGPoint]) -> Path { Path { $0.addLines(points) } }

    // MARK: Somebody

    private static func body(_ context: inout GraphicsContext) {
        context.fill(Path(ellipseIn: CGRect(x: 26, y: 92, width: 48, height: 6)), with: .color(ink.opacity(0.18)))
        for x in [CGFloat(40), 54] {
            context.fill(box(x, 80, 5, 10), with: .color(ink))
            context.fill(box(x - 2, 87, 10, 7, 3), with: .color(sun))
        }
        context.fill(box(33, 48, 34, 35, 10), with: .color(paper))
        context.fill(box(33, 76, 34, 7, 5), with: .color(PlayfulPalette.paperShade.color))
    }

    private static func face(_ condition: WeatherCondition, isNight: Bool, _ context: inout GraphicsContext) {
        let pen = StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round)
        func mouth(_ bend: CGFloat) {
            context.stroke(Path {
                $0.move(to: CGPoint(x: 45, y: 71))
                $0.addQuadCurve(to: CGPoint(x: 55, y: 71), control: CGPoint(x: 50, y: 71 + bend))
            }, with: .color(ink), style: pen)
        }
        if isNight, !condition.isWet, condition != .fog {
            for x in [CGFloat(42), 58] {
                context.stroke(Path {
                    $0.move(to: CGPoint(x: x - 4, y: 62))
                    $0.addQuadCurve(to: CGPoint(x: x + 4, y: 62), control: CGPoint(x: x, y: 66))
                }, with: .color(ink), style: pen)
            }
            context.fill(dot(50, 72, 2.2), with: .color(ink))
            return
        }
        if condition == .clear {
            // Sunglasses.
            context.fill(box(36, 57, 12.5, 9, 4), with: .color(ink))
            context.fill(box(51.5, 57, 12.5, 9, 4), with: .color(ink))
            context.stroke(line([CGPoint(x: 34, y: 59), CGPoint(x: 66, y: 59)]), with: .color(ink), style: pen)
            mouth(6)
            return
        }
        let radius: CGFloat = condition == .storm ? 3.4 : 2.5
        for x in [CGFloat(42), 58] { context.fill(dot(x, 62, radius), with: .color(ink)) }
        switch condition {
        case .rain: mouth(-5)
        case .storm: context.fill(dot(50, 73, 3), with: .color(ink))
        case .snow: break // Behind the scarf.
        case .cloudy: mouth(4)
        default: mouth(0)
        }
    }

    // MARK: Dressed

    private static func umbrella(_ context: inout GraphicsContext) {
        context.stroke(line([CGPoint(x: 50, y: 8), CGPoint(x: 50, y: 48)]), with: .color(ink), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
        let dome = Path {
            $0.move(to: CGPoint(x: 14, y: 42))
            $0.addCurve(to: CGPoint(x: 86, y: 42), control1: CGPoint(x: 18, y: 2), control2: CGPoint(x: 82, y: 2))
            // The scalloped edge, back from right to left.
            for x in stride(from: CGFloat(68), through: 14, by: -18) {
                $0.addQuadCurve(to: CGPoint(x: x, y: 42), control: CGPoint(x: x + 9, y: 35))
            }
            $0.closeSubpath()
        }
        context.fill(dome, with: .color(coral))
        for x in [CGFloat(32), 50, 68] {
            context.stroke(Path {
                $0.move(to: CGPoint(x: 50, y: 12))
                $0.addQuadCurve(to: CGPoint(x: x, y: 42), control: CGPoint(x: 50 + (x - 50) * 1.05, y: 22))
            }, with: .color(PlayfulPalette.coralShade.color), lineWidth: 1.6)
        }
    }

    private static func woollens(_ context: inout GraphicsContext) {
        context.fill(Path {
            $0.move(to: CGPoint(x: 33, y: 52))
            $0.addCurve(to: CGPoint(x: 67, y: 52), control1: CGPoint(x: 33, y: 28), control2: CGPoint(x: 67, y: 28))
            $0.closeSubpath()
        }, with: .color(coral))
        context.fill(box(30, 49, 40, 7, 3.5), with: .color(PlayfulPalette.coralShade.color))
        context.fill(dot(50, 32, 5), with: .color(paper))
        context.fill(box(31, 68, 38, 8, 4), with: .color(sun))
        context.fill(box(58, 70, 8, 18, 3), with: .color(PlayfulPalette.sunShade.color))
    }

    private static func nightcap(_ context: inout GraphicsContext) {
        context.fill(Path {
            $0.move(to: CGPoint(x: 34, y: 52))
            $0.addQuadCurve(to: CGPoint(x: 76, y: 46), control: CGPoint(x: 50, y: 16))
            $0.addQuadCurve(to: CGPoint(x: 66, y: 52), control: CGPoint(x: 66, y: 40))
            $0.closeSubpath()
        }, with: .color(coral))
        context.fill(box(31, 48, 38, 7, 3.5), with: .color(paper))
        context.fill(dot(77, 49, 4), with: .color(paper))
    }

    // MARK: Around

    private static func sunshine(_ context: inout GraphicsContext) {
        let centre = CGPoint(x: 74, y: 24)
        for step in 0..<10 {
            let angle = CGFloat(step) * .pi / 5
            context.stroke(line([
                CGPoint(x: centre.x + cos(angle) * 17, y: centre.y + sin(angle) * 17),
                CGPoint(x: centre.x + cos(angle) * 22, y: centre.y + sin(angle) * 22),
            ]), with: .color(sun), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
        context.fill(dot(centre.x, centre.y, 13), with: .color(sun))
    }

    private static func moon(_ context: inout GraphicsContext) {
        context.fill(dot(74, 22, 13).subtracting(dot(68, 18, 11)), with: .color(sun))
        for (x, y) in [(CGFloat(22), CGFloat(18)), (38, 34), (90, 44)] { context.fill(dot(x, y, 1.6), with: .color(paper)) }
    }

    private static func cloud(_ context: inout GraphicsContext, at centre: CGPoint, color: Color) {
        context.fill(
            box(centre.x - 25, centre.y - 1, 50, 14, 7).union(dot(centre.x - 9, centre.y, 10)).union(dot(centre.x + 7, centre.y - 4, 13)),
            with: .color(color)
        )
    }

    private static func bolt(_ context: inout GraphicsContext) {
        context.fill(Path {
            $0.addLines([
                CGPoint(x: 90, y: 46), CGPoint(x: 78, y: 66), CGPoint(x: 86, y: 66), CGPoint(x: 80, y: 84),
                CGPoint(x: 97, y: 60), CGPoint(x: 88, y: 60), CGPoint(x: 96, y: 46),
            ])
            $0.closeSubpath()
        }, with: .color(sun))
    }

    private static func mist(_ context: inout GraphicsContext) {
        for (x, y, width) in [(CGFloat(8), CGFloat(50), CGFloat(60)), (30, 68, 64), (12, 82, 70)] {
            context.fill(box(x, y, width, 6, 3), with: .color(PlayfulPalette.white.color.opacity(0.92)))
        }
    }
}

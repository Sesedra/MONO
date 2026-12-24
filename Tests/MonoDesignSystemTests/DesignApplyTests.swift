// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import Testing
@testable import MonoDesignSystem

// Design pass of iteration 03, wave 2: the contrast helper and the figures
// it gives for the pairs this pass changed, announcements, and the options
// added to shared components.

@Suite("Design system · contrast: the helper, and the pairs it is used on")
struct ContrastTests {
    private let snow = MonoRGBA(hex: 0xF5F5F7)
    private let silver = MonoRGBA(hex: 0xA1A1AA)
    private let tile = MonoRGBA(red: 1, green: 1, blue: 1, alpha: 0.09)

    /// The surfaces a standard component can sit on. `windowBackgroundColor`
    /// resolves to white in the light appearance, and a real window draws it
    /// at about #ECECEC: the light pairs are measured on both.
    @MainActor
    private func surfaces(_ theme: MonoTheme, _ scheme: ColorScheme) -> [Color] {
        [theme.background, theme.surfaceOpaque] + (scheme == .light ? [Color(white: 236.0 / 255)] : [])
    }

    @Test("the helper gives the figures of the QA registry for the Island's colours")
    func knownFigures() {
        #expect(abs(MonoContrast.ratio(.white, .black) - 21) < 0.001)
        #expect(abs(MonoContrast.ratio(of: snow, on: [.black]) - 19.29) < 0.02)
        #expect(abs(MonoContrast.ratio(of: silver, on: [.black]) - 8.19) < 0.02)
        #expect(abs(MonoContrast.ratio(of: silver, on: [.black, tile]) - 7.00) < 0.03)
        // A translucent colour is composited first.
        let half = MonoRGBA(red: 1, green: 1, blue: 1, alpha: 0.5)
        #expect(MonoContrast.composite(half, over: .black) == MonoRGBA(red: 0.5, green: 0.5, blue: 0.5))
        #expect(MonoContrast.flatten([]) == .black)
    }

    @Test("QA3-10: the count badge reads at 4.5:1 on a tile at rest, hovered and pressed; it did not before")
    @MainActor
    func countBadge() {
        let theme = MonoTheme.island
        for surface in [theme.surfaceRaised, theme.surfaceRaisedHover, theme.surfaceRaisedPressed] {
            let layers = [theme.background, surface, theme.fillHover]
            #expect(MonoContrast.ratio(of: theme.textPrimary, on: layers, scheme: .dark) >= MonoContrast.text)
        }
        // What it replaced: 4.44:1 at rest, as the registry computed.
        let before = MonoContrast.ratio(
            of: theme.textSecondary, on: [theme.background, theme.surfaceRaised, theme.fillHover], scheme: .dark
        )
        #expect(before < MonoContrast.text)
        #expect(abs(before - 4.44) < 0.05)
    }

    @Test("the destructive button: its label on its red wash, in light and dark, at rest, hovered and pressed",
          arguments: [ColorScheme.light, .dark])
    @MainActor
    func destructiveLabel(scheme: ColorScheme) {
        let theme = MonoTheme.standard
        for surface in surfaces(theme, scheme) {
            for wash in [theme.toneWashOpacity, 0.26, 0.34] {
                let ratio = MonoContrast.ratio(
                    of: theme.textPrimary, on: [surface, theme.critical.opacity(wash)], scheme: scheme
                )
                #expect(ratio >= MonoContrast.text, "label on a \(wash) wash, \(scheme): \(ratio)")
            }
        }
        // What it replaced, and why: red text on the neutral fill in dark.
        let before = MonoContrast.ratio(
            of: theme.criticalText, on: [theme.background, theme.fillSubtle], scheme: .dark
        )
        #expect(before < MonoContrast.text)
    }

    @Test("QA3-11: the battery's outline is a graphic at 3:1, level known or not")
    @MainActor
    func batteryOutline() {
        let island = MonoTheme.island
        for known in [true, false] {
            let opacity = MonoBatteryIndicator.outlineOpacity(isLevelKnown: known, context: .island)
            let outline = island.textPrimary.opacity(opacity)
            #expect(MonoContrast.ratio(of: outline, on: [island.background], scheme: .dark) >= MonoContrast.graphic)
            #expect(
                MonoContrast.ratio(of: outline, on: [island.background, island.surfaceRaised], scheme: .dark)
                    >= MonoContrast.graphic
            )
        }
        let standard = MonoTheme.standard
        for scheme in [ColorScheme.light, .dark] {
            for known in [true, false] {
                let opacity = MonoBatteryIndicator.outlineOpacity(isLevelKnown: known, context: .standard)
                for surface in surfaces(standard, scheme) {
                    let ratio = MonoContrast.ratio(
                        of: standard.textPrimary.opacity(opacity), on: [surface], scheme: scheme
                    )
                    #expect(ratio >= MonoContrast.graphic, "outline, known \(known), \(scheme): \(ratio)")
                }
            }
        }
        // An unknown level stays quieter than a known one.
        #expect(MonoBatteryIndicator.outlineOpacity(isLevelKnown: false, context: .island)
            < MonoBatteryIndicator.outlineOpacity(isLevelKnown: true, context: .island))
    }

    @Test("the cursor of the layout picker and of the history: an outline at 3:1 against its fill and its surface",
          arguments: [ColorScheme.light, .dark])
    @MainActor
    func selectionOutline(scheme: ColorScheme) {
        let theme = MonoTheme.standard
        for surface in surfaces(theme, scheme) {
            // Against the surface around it, and against the fill inside it.
            #expect(MonoContrast.ratio(of: theme.selectionStroke, on: [surface], scheme: scheme) >= MonoContrast.graphic)
            #expect(
                MonoContrast.ratio(of: theme.selectionStroke, on: [surface, theme.fillSelected], scheme: scheme)
                    >= MonoContrast.graphic
            )
            // The fill alone is not a mark: far under 3:1, which is why
            // the outline and the Return cap exist.
            let fill = MonoContrast.flatten([
                MonoContrast.resolve(surface, scheme: scheme), MonoContrast.resolve(theme.fillSelected, scheme: scheme),
            ])
            #expect(MonoContrast.ratio(fill, MonoContrast.resolve(surface, scheme: scheme)) < 2)
        }
    }

    @Test("what must be read to act is primary text: on the highlight, on a wash, on the opaque panel",
          arguments: [ColorScheme.light, .dark])
    @MainActor
    func primaryText(scheme: ColorScheme) {
        let theme = MonoTheme.standard
        for surface in surfaces(theme, scheme) {
            let stacks: [[Color]] = [
                [surface], [surface, theme.fillSelected], [surface, theme.fillSelectedHover],
                [surface, theme.wash(.caution)], [surface, theme.wash(.critical)], [surface, theme.fillSubtle],
            ]
            for stack in stacks {
                #expect(MonoContrast.ratio(of: theme.textPrimary, on: stack, scheme: scheme) >= MonoContrast.text)
            }
        }
    }
}

@Suite("Design system · announcements and component options", .serialized)
@MainActor
struct AnnouncementTests {
    @Test("an announcement is trimmed, and nothing is posted for nothing")
    func posting() {
        var heard: [String] = []
        MonoAnnouncement.recorder = { heard.append($0) }
        defer { MonoAnnouncement.recorder = nil }
        MonoAnnouncement.post("  Copied \n")
        MonoAnnouncement.post("")
        MonoAnnouncement.post("   ")
        MonoAnnouncement.post(key: "A key with no translation here")
        #expect(heard == ["Copied", "A key with no translation here"])
    }

    @Test("QA3-37: a value that is not a number is drawn as empty, never handed to a frame")
    func nonFiniteValues() {
        #expect(monoClamp(.nan) == 0)
        #expect(monoClamp(.infinity) == 0)
        #expect(monoClamp(-.infinity) == 0)
        #expect(monoClamp(1.4) == 1)
        #expect(monoClamp(-0.2) == 0)
        #expect(monoClamp(0.37) == 0.37)
    }

    @Test("a report tells an application that is not running from a window that cannot be placed")
    func incompatibleOutcome() {
        let outcomes: [MonoPlacementOutcome] = [.placed, .incompatible, .notRunning]
        let summary = MonoPlacementSummary(outcomes: outcomes)
        #expect(summary.incompatible == 1)
        #expect(summary.moved == 1)
        #expect(summary.tone == .caution)
        #expect(summary.confirmation.outcome == .partial)
        #expect(MonoPlacementOutcome.incompatible.tone == .neutral)
        #expect(!MonoPlacementOutcome.incompatible.didPlace)
        let breakdown = MonoPlacementReport.breakdown(summary, profileName: nil)
        #expect(breakdown?.components(separatedBy: " · ").count == 2)
    }

    @Test("Reduce Motion: the highlight of an outlined cursor jumps like any other, and the tokens become short eases")
    func reduceMotion() throws {
        let view = MonoGlideView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let style = MonoGlideStyle(fill: .white, stroke: .black, lineWidth: MonoStroke.selection, radius: 10)
        let spring = MonoMotion.cursor.parameters
        view.apply(rects: [CGRect(x: 0, y: 0, width: 100, height: 80)], style: style, spring: spring, generation: 0, reduceMotion: true)
        view.apply(rects: [CGRect(x: 120, y: 0, width: 100, height: 80)], style: style, spring: spring, generation: 0, reduceMotion: true)
        let region = try #require(view.layer?.sublayers?.first)
        #expect(region.frame == CGRect(x: 120, y: 0, width: 100, height: 80))
        #expect(region.animation(forKey: "mono.position") == nil)
        #expect(region.animation(forKey: "mono.bounds") == nil)
        let inner = try #require(region.sublayers?.first)
        #expect(inner.borderWidth == MonoStroke.selection)
        // The palette's intents are tokens: reduced, they differ from the springs.
        for motion in [MonoMotion.paletteOpen, .paletteClose, .cursor, .preview] {
            #expect(motion.animation(reduceMotion: true) != motion.animation(reduceMotion: false))
        }
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import MonoCore
import Testing
@testable import MonoIsland

// QA, iteration 02. Geometry invariants over a grid of displays, modes,
// states and compositions. These are simulations over `ScreenDescriptor`
// values. They are not validation on hardware: no notched Mac was available.

@Suite("QA · Island geometry over a grid of screens")
struct IslandGeometryQATests {
    struct Arrangement: CustomStringConvertible {
        let name: String
        let screens: [ScreenDescriptor]
        var description: String { name }
    }

    static func screen(
        id: UInt32, x: CGFloat = 0, y: CGFloat = 0, width: CGFloat, height: CGFloat, scale: CGFloat,
        menuBar: CGFloat = 24, notch: (safeTop: CGFloat, width: CGFloat)? = nil,
        builtIn: Bool = false, primary: Bool = false
    ) -> ScreenDescriptor {
        let frame = CGRect(x: x, y: y, width: width, height: height)
        let side = notch.map { ((width - $0.width) / 2).rounded(.down) }
        return ScreenDescriptor(
            id: id, frame: frame,
            visibleFrame: CGRect(x: x, y: y, width: width, height: height - menuBar),
            safeAreaTop: notch?.safeTop ?? 0,
            auxiliaryTopLeftWidth: side, auxiliaryTopRightWidth: side.map { width - (notch?.width ?? 0) - $0 },
            backingScale: scale, isBuiltIn: builtIn, isPrimary: primary, uuid: "QA-\(id)", name: "QA \(id)"
        )
    }

    static let arrangements: [Arrangement] = {
        var list: [Arrangement] = []
        for scale in [CGFloat(1), 2, 3] {
            let suffix = " @\(Int(scale))x"
            list.append(Arrangement(name: "notched 14-inch" + suffix, screens: [
                screen(id: 1, width: 1512, height: 982, scale: scale, menuBar: 38, notch: (32, 185), builtIn: true, primary: true),
            ]))
            list.append(Arrangement(name: "notched 16-inch, scaled 'more space'" + suffix, screens: [
                screen(id: 1, width: 2056, height: 1329, scale: scale, menuBar: 44, notch: (38, 230), builtIn: true, primary: true),
            ]))
            list.append(Arrangement(name: "notched, odd width" + suffix, screens: [
                screen(id: 1, width: 1470.5, height: 956, scale: scale, menuBar: 37, notch: (32, 179), builtIn: true, primary: true),
            ]))
            list.append(Arrangement(name: "notchless built-in" + suffix, screens: [
                screen(id: 2, width: 1440, height: 900, scale: scale, builtIn: true, primary: true),
            ]))
            list.append(Arrangement(name: "notchless, menu bar hidden" + suffix, screens: [
                screen(id: 2, width: 1440, height: 900, scale: scale, menuBar: 0, builtIn: true, primary: true),
            ]))
            list.append(Arrangement(name: "external primary right of a notched built-in" + suffix, screens: [
                screen(id: 3, x: 1512, width: 2560, height: 1440, scale: scale, primary: true),
                screen(id: 1, width: 1512, height: 982, scale: 2, menuBar: 0, notch: (32, 185), builtIn: true),
            ]))
            list.append(Arrangement(name: "external primary left of a notched built-in, negative origin" + suffix, screens: [
                screen(id: 3, x: -3840, y: -200, width: 3840, height: 2160, scale: scale, primary: true),
                screen(id: 1, width: 1512, height: 982, scale: 2, menuBar: 0, notch: (32, 185), builtIn: true),
            ]))
            list.append(Arrangement(name: "external above a notchless built-in" + suffix, screens: [
                screen(id: 2, width: 1440, height: 900, scale: 2, builtIn: true, primary: true),
                screen(id: 3, x: -240, y: 900, width: 1920, height: 1080, scale: scale, menuBar: 0),
            ]))
            list.append(Arrangement(name: "clamshell, one external" + suffix, screens: [
                screen(id: 3, width: 1920, height: 1080, scale: scale, menuBar: 25, primary: true),
            ]))
            list.append(Arrangement(name: "very wide 32:9" + suffix, screens: [
                screen(id: 4, width: 5120, height: 1440, scale: scale, primary: true),
            ]))
            list.append(Arrangement(name: "tall rotated display" + suffix, screens: [
                screen(id: 5, width: 1080, height: 1920, scale: scale, primary: true),
            ]))
            list.append(Arrangement(name: "small 1024 × 640" + suffix, screens: [
                screen(id: 6, width: 1024, height: 640, scale: scale, builtIn: true, primary: true),
            ]))
        }
        return list
    }()

    static let states: [IslandState] = [
        .disabled, .hidden, .idle, .compact, .hover, .expanded, .pinned, .dismissing,
        .activity(ActivityRequest(source: nil, kind: .system, symbolName: "circle", title: "x")),
    ]
    static let modes = IslandDisplayMode.allCases
    static let bodies: [CGFloat] = [
        IslandLayout.expandedBodyHeight(boardHeight: IslandLayout.emptyBoardHeight),
        IslandLayout.expandedBodyHeight,
        IslandLayout.expandedBodyHeight(boardHeight: 5 * 84 + 4 * 10),
    ]

    private static func isOnPixelGrid(_ value: CGFloat, scale: CGFloat) -> Bool {
        let scaled = value * scale
        return abs(scaled - scaled.rounded()) < 0.001
    }

    @Test("placement: where the Island goes, for every arrangement and mode", arguments: arrangements)
    func placementRules(arrangement: Arrangement) {
        let screens = arrangement.screens
        for mode in Self.modes {
            let placement = IslandLayout.placement(screens: screens, mode: mode)
            if mode == .menuBarOnly {
                #expect(placement == nil)
                continue
            }
            let notched = screens.first(where: \.hasNotch)
            let primary = screens.first(where: \.isPrimary)!
            guard let placement else {
                #expect(mode == .notch && notched == nil, "\(mode): no placement")
                continue
            }
            let host = screens.first { $0.id == placement.screenID }!
            #expect(placement.screenFrame == host.frame)
            #expect(host.frame.contains(placement.anchor), "the anchor lies on its display")
            #expect(placement.anchor.maxY == host.frame.maxY, "the anchor touches the top edge")
            #expect(abs(placement.anchor.midX - host.frame.midX) <= 1, "the anchor is centred")
            // Nothing is ever drawn behind hardware: a display with a housing means notch mode.
            #expect((placement.mode == .notch) == host.hasNotch)
            switch mode {
            case .auto, .onDemand: #expect(host.id == (notched ?? primary).id)
            case .notch: #expect(host.hasNotch)
            case .floating: #expect(host.id == primary.id)
            case .menuBarOnly: break
            }
            // It rests only where the menu bar is, or around a housing.
            if mode == .onDemand { #expect(placement.presence == .onDemand) }
            if placement.mode == .floating, host.isMenuBarHidden { #expect(placement.presence == .onDemand) }
            if placement.mode == .notch, mode != .onDemand { #expect(placement.presence == .resting) }
            // A resting floating tab stays out of full-screen Spaces.
            if placement.mode == .floating, placement.presence == .resting {
                #expect(!IslandPanel.joinsFullScreenSpaces(placement))
            }
        }
    }

    @Test("surface and window: on the display, attached to the top, on the pixel grid, never more than a margin apart",
          arguments: arrangements)
    func framesHold(arrangement: Arrangement) {
        for mode in Self.modes {
            guard let placement = IslandLayout.placement(screens: arrangement.screens, mode: mode) else { continue }
            let screen = placement.screenFrame
            let scale = placement.backingScale
            for resting in IslandRestingStyle.allCases {
                for state in Self.states {
                    for body in Self.bodies {
                        let size = IslandLayout.size(for: state, resting: resting, placement: placement, expandedBodyHeight: body)
                        let surface = IslandLayout.frame(for: size, placement: placement)
                        let margin = IslandLayout.panelMargin(for: state)
                        let window = IslandLayout.panelFrame(for: size, margin: margin, placement: placement)
                        let context = "\(mode) \(state.logDescription) \(resting) body \(body)"

                        guard state.isVisible else {
                            #expect(size == .zero && surface == .zero && window == .zero, "\(context): nothing shown, nothing sized")
                            continue
                        }
                        #expect(size.width > 0 && size.height > 0, "\(context)")
                        // On its display, attached to the top edge.
                        #expect(surface.maxY == screen.maxY, "\(context): not attached to the top edge")
                        #expect(surface.minX >= screen.minX - 0.5 && surface.maxX <= screen.maxX + 0.5, "\(context): off its display")
                        #expect(surface.minY >= screen.minY, "\(context): taller than its display")
                        #expect(surface.width <= screen.width - 2 * IslandLayout.screenEdgeMargin + 0.5 || surface.width <= placement.anchor.width + 0.5)
                        // Centred on the anchor (these displays are wide enough not to clamp).
                        #expect(abs(surface.midX - placement.anchor.midX) <= 1, "\(context): not centred on the housing")
                        // Pixel aligned.
                        #expect(Self.isOnPixelGrid(surface.minX, scale: scale), "\(context): x off the pixel grid")
                        #expect(Self.isOnPixelGrid(size.width, scale: scale) && Self.isOnPixelGrid(size.height, scale: scale), "\(context): size off the pixel grid")
                        // Notch mode: the surface always covers the housing, never less.
                        if placement.mode == .notch {
                            #expect(surface.minX <= placement.anchor.minX + 0.5 && surface.maxX >= placement.anchor.maxX - 0.5, "\(context)")
                            #expect(surface.height >= placement.anchor.height - 0.5, "\(context)")
                        }
                        // The window is the surface plus a small margin, never a sheet.
                        #expect(window.contains(surface), "\(context): the window clips the surface")
                        #expect(window.maxY == screen.maxY, "\(context)")
                        #expect(window.width - surface.width <= 2 * IslandLayout.expandedPanelMargin.width + 0.001, "\(context)")
                        #expect(window.height - surface.height <= IslandLayout.expandedPanelMargin.height + 0.001, "\(context)")
                        if !state.showsOpenSurface {
                            #expect(window.width - surface.width <= 2 * IslandLayout.collapsedPanelMargin.width + 0.001, "\(context)")
                            #expect(window.height - surface.height <= IslandLayout.collapsedPanelMargin.height + 0.001, "\(context)")
                            // At rest the window is a sliver of the display.
                            #expect(window.width * window.height < screen.width * screen.height * 0.02, "\(context)")
                        }
                        #expect(window.minX >= screen.minX && window.maxX <= screen.maxX, "\(context): the window spills onto a neighbouring display")
                    }
                }
            }
        }
    }

    @Test("nothing interactive behind the housing: side strips and open content stay clear of it", arguments: arrangements)
    func clearOfHousing(arrangement: Arrangement) {
        for mode in Self.modes {
            guard let placement = IslandLayout.placement(screens: arrangement.screens, mode: mode) else { continue }
            for resting in IslandRestingStyle.allCases {
                for state in Self.states where state.isVisible {
                    let size = IslandLayout.size(for: state, resting: resting, placement: placement, idle: .beside)
                    let surface = IslandLayout.frame(for: size, placement: placement)
                    let context = "\(mode) \(state.logDescription) \(resting)"
                    if state.showsOpenSurface {
                        let content = IslandLayout.expandedContentFrame(for: size, placement: placement)
                        #expect(surface.contains(content), "\(context): content outside the surface")
                        #expect(content.width > 200 && content.height > 40, "\(context): no room for content")
                        if placement.mode == .notch {
                            #expect(!content.intersects(placement.anchor), "\(context): content behind the housing")
                            #expect(content.maxY <= placement.anchor.minY, "\(context): content beside the housing")
                        }
                    } else {
                        let sides = IslandLayout.sideFrames(for: size, placement: placement)
                        for side in [sides.leading, sides.trailing] where side.width > 0 {
                            #expect(surface.contains(side), "\(context): a side strip leaves the surface")
                            if placement.mode == .notch {
                                #expect(!side.insetBy(dx: 0.01, dy: 0.01).intersects(placement.anchor), "\(context): a side strip behind the housing")
                            }
                        }
                        #expect(sides.leading.maxX <= sides.trailing.minX + 0.001, "\(context): the two sides overlap")
                        if state == .compact {
                            #expect(sides.leading.width >= 22 && sides.trailing.width >= 22, "\(context): no room for a glyph")
                        }
                        if state.logDescription.hasPrefix("activity") {
                            #expect(sides.leading.width >= 40 && sides.trailing.width >= 40, "\(context): no room beside the housing")
                        }
                        if placement.mode == .notch, state == .idle {
                            // "Nothing" at the notch: exactly the housing, no strip to draw in.
                            #expect(surface == placement.anchor || abs(surface.width - placement.anchor.width) < 1)
                            #expect(sides.leading.width == 0 && sides.trailing.width == 0)
                        }
                    }
                }
            }
        }
    }

    @Test("growing and shrinking: the window has the room first and gives it back afterwards", arguments: arrangements)
    func transitions(arrangement: Arrangement) {
        guard let placement = IslandLayout.placement(screens: arrangement.screens, mode: .auto) else { return }
        func window(_ state: IslandState) -> CGRect {
            let size = IslandLayout.size(for: state, resting: .compact, placement: placement)
            return IslandLayout.panelFrame(for: size, margin: IslandLayout.panelMargin(for: state), placement: placement)
        }
        let visible = Self.states.filter(\.isVisible)
        for from in visible {
            for to in visible {
                let current = window(from)
                let target = window(to)
                let plan = IslandLayout.panelTransition(from: current, to: target)
                #expect(plan.immediate.contains(current) && plan.immediate.contains(target))
                // Never larger than both ends need.
                #expect(plan.immediate == current.union(target))
                if let settled = plan.settled {
                    #expect(settled == target)
                } else {
                    #expect(plan.immediate == target)
                }
            }
            // From nowhere (hidden, or another display): straight to the target.
            let jump = IslandLayout.panelTransition(from: nil, to: window(from))
            #expect(jump.immediate == window(from) && jump.settled == nil)
        }
    }

    @Test("displays too small for the open Island clamp it instead of overflowing", arguments: [
        CGSize(width: 800, height: 600), CGSize(width: 640, height: 480), CGSize(width: 400, height: 300), CGSize(width: 320, height: 200),
    ])
    func tinyDisplays(size: CGSize) {
        let tiny = Self.screen(id: 9, width: size.width, height: size.height, scale: 2, primary: true)
        for mode in [IslandDisplayMode.auto, .floating, .onDemand] {
            let placement = IslandLayout.placement(screens: [tiny], mode: mode)!
            for state in Self.states where state.isVisible {
                let surfaceSize = IslandLayout.size(for: state, resting: .compact, placement: placement, expandedBodyHeight: 900)
                let surface = IslandLayout.frame(for: surfaceSize, placement: placement)
                #expect(tiny.frame.contains(surface), "\(state.logDescription) on \(size)")
                #expect(surface.width <= size.width - 2 * IslandLayout.screenEdgeMargin + 0.5 || surface.width <= placement.anchor.width)
                #expect(surface.height <= size.height - 2 * IslandLayout.screenEdgeMargin + 0.5)
            }
        }
    }

    @Test("values a display could misreport do not produce a housing, a NaN or a negative size")
    func hostileScreenValues() {
        var odd = Self.screen(id: 1, width: 1512, height: 982, scale: 0, menuBar: 38, notch: (32, 185), builtIn: true, primary: true)
        #expect(IslandLayout.placement(screens: [odd], mode: .auto)?.backingScale == 0)
        let placement = IslandLayout.placement(screens: [odd], mode: .auto)!
        let size = IslandLayout.size(for: .expanded, resting: .compact, placement: placement)
        #expect(size.width.isFinite && size.height.isFinite && size.width > 0)
        #expect(IslandLayout.frame(for: size, placement: placement).minX.isFinite)

        // Auxiliary areas wider than the display: not a housing.
        odd.auxiliaryTopLeftWidth = 1000
        odd.auxiliaryTopRightWidth = 1000
        #expect(odd.notchRect == nil)
        // A safe area with no auxiliary areas: not a housing.
        odd.auxiliaryTopLeftWidth = nil
        #expect(odd.notchRect == nil)
        #expect(IslandLayout.placement(screens: [odd], mode: .notch) == nil)
        // Zero-width auxiliary areas: the "housing" would be the whole width.
        odd.auxiliaryTopLeftWidth = 0
        odd.auxiliaryTopRightWidth = 0
        #expect(odd.notchRect == nil)
        // No display at all.
        for mode in IslandDisplayMode.allCases { #expect(IslandLayout.placement(screens: [], mode: mode) == nil) }
        // A menu bar taller than any real one is capped; a missing one falls back.
        let tall = Self.screen(id: 2, width: 1440, height: 900, scale: 2, menuBar: 300, primary: true)
        #expect(tall.menuBarHeight == 40)
        #expect(Self.screen(id: 2, width: 1440, height: 900, scale: 2, menuBar: 5, primary: true).menuBarHeight == 24)
    }

    @Test("a display chosen by the user is used in every mode that allows it, and ignored while absent")
    func chosenDisplay() {
        let builtIn = Self.screen(id: 1, width: 1512, height: 982, scale: 2, menuBar: 38, notch: (32, 185), builtIn: true, primary: true)
        let external = Self.screen(id: 3, x: 1512, width: 2560, height: 1440, scale: 1, menuBar: 0)
        let chosen = IslandScreenPreference.display(uuid: "QA-3")
        #expect(IslandLayout.placement(screens: [builtIn, external], mode: .auto, preference: chosen)?.screenID == 3)
        #expect(IslandLayout.placement(screens: [builtIn, external], mode: .floating, preference: chosen)?.screenID == 3)
        // No menu bar on that display (it is not the primary one): never resting.
        #expect(IslandLayout.placement(screens: [builtIn, external], mode: .auto, preference: chosen)?.presence == .onDemand)
        // Notch mode on a display without a housing: hidden, not elsewhere.
        #expect(IslandLayout.placement(screens: [builtIn, external], mode: .notch, preference: chosen) == nil)
        // Unplugged: back to the automatic rule.
        #expect(IslandLayout.placement(screens: [builtIn], mode: .auto, preference: chosen)?.screenID == 1)
        #expect(IslandLayout.placement(screens: [builtIn], mode: .notch, preference: chosen)?.screenID == 1)
    }
}

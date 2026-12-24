// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import MonoCore
import Testing
@testable import MonoIsland

@MainActor
@Suite("Island: at rest")
struct IslandIdleTests {
    private func title(_ x: CGFloat, _ width: CGFloat, on screen: ScreenDescriptor) -> CGRect {
        CGRect(x: x, y: screen.frame.maxY - 27, width: width, height: 22)
    }

    private func hasRoom(_ screen: ScreenDescriptor, menus: [CGRect]?, items: MenuBarReading = .items(minX: 1200)) -> Bool? {
        var screen = screen
        screen.menus = menus
        screen.menuBar = items
        return IslandLayout.placement(screens: [screen], mode: .auto)?.hasRoomBeside
    }

    // MARK: Never over a menu

    @Test("room beside the housing is claimed only when the menus and the status items are both known and clear")
    func room() {
        let screen = Screens.notched // The housing covers 663…848.
        let short = [title(10, 40, on: screen), title(50, 300, on: screen)]
        #expect(hasRoom(screen, menus: short) == true)
        // Not known is not free.
        #expect(hasRoom(screen, menus: nil) == false)
        #expect(hasRoom(screen, menus: []) == false)
        #expect(hasRoom(screen, menus: short, items: .unknown) == false)
        #expect(hasRoom(screen, menus: short, items: .hidden) == false)
        // The ears cover 635…876, with 8 points clear on each side.
        #expect(hasRoom(screen, menus: short + [title(560, 67, on: screen)]) == true)
        #expect(hasRoom(screen, menus: short + [title(560, 68, on: screen)]) == false)
        #expect(hasRoom(screen, menus: short, items: .items(minX: 884)) == true)
        #expect(hasRoom(screen, menus: short, items: .items(minX: 883)) == false)
        // Many menus: they go on past the housing.
        #expect(hasRoom(screen, menus: short + [title(850, 60, on: screen)]) == false)
    }

    @Test("without a housing, the same rule around a tab of 64 points")
    func roomWithoutHousing() {
        let screen = Screens.notchless // The tab covers 688…752.
        #expect(hasRoom(screen, menus: [title(10, 400, on: screen)]) == true)
        #expect(hasRoom(screen, menus: [title(10, 675, on: screen)]) == false)
        #expect(hasRoom(screen, menus: nil) == false)
    }

    @Test("whatever the menus, the resting surface touches no title (2 000 generated menu bars)", arguments: [true, false])
    func neverOverAMenu(notched: Bool) throws {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<2_000 {
            var screen = notched ? Screens.notched : Screens.notchless
            var x: CGFloat = 10
            var menus: [CGRect] = []
            for _ in 0..<Int.random(in: 1...16, using: &random) {
                let width = CGFloat(Int.random(in: 24...110, using: &random))
                // macOS never draws a title under the housing.
                if let housing = screen.notchRect, x + width > housing.minX, x < housing.maxX { x = housing.maxX }
                menus.append(title(x, width, on: screen))
                x += width
            }
            screen.menus = menus
            screen.menuBar = .items(minX: max(x + 20, screen.frame.maxX - 300))
            let placement = try #require(IslandLayout.placement(screens: [screen], mode: .auto))
            let form: IslandIdleForm = placement.hasRoomBeside ? .beside : .edge
            let size = IslandLayout.size(for: .compact, resting: .compact, placement: placement, idle: form)
            let surface = IslandLayout.frame(for: size, placement: placement)
            #expect(!menus.contains { $0.intersects(surface) }, "\(form) over \(menus)")
        }
    }

    @Test("no step between the glass and the Island: its sides are never inside the housing's, whose real depth is a little more than reported")
    func continuity() throws {
        let placement = try #require(IslandLayout.placement(screens: [Screens.notched], mode: .auto))
        let glass = CGSize(width: 185, height: 35)
        let states: [(IslandState, IslandIdleForm)] = [(.compact, .edge), (.compact, .beside), (.hover, .edge), (.hover, .beside), (.activity(activity()), .edge)]
        for (state, form) in states {
            let size = IslandLayout.size(for: state, resting: .compact, placement: placement, idle: form)
            #expect(size.height >= glass.height, "\(state) \(form)")
            let shape = IslandShape(shoulderRadius: IslandLayout.restingShoulder(for: size, placement: placement), bottomRadius: 11)
            let path = shape.path(in: CGRect(origin: .zero, size: size))
            let left = (size.width - glass.width) / 2
            // The glass has round corners of about ten points itself.
            for y in stride(from: CGFloat(1), through: glass.height - 10, by: 1) {
                #expect(path.contains(CGPoint(x: left + 0.2, y: y)), "\(state) \(form) at \(y)")
                #expect(path.contains(CGPoint(x: left + glass.width - 0.2, y: y)), "\(state) \(form) at \(y)")
            }
            // And under it, where the corners of the glass end.
            #expect(path.contains(CGPoint(x: left + 6, y: glass.height - 0.5)), "\(state) \(form)")
        }
    }

    // MARK: The running Island

    @Test("a mark appears with what is under way, beside the housing if there is room, and leaves with it")
    func follows() async {
        let rig = IslandRig(screens: [with(items: 1200)], builtIns: false)
        rig.menus.frames = [title(10, 300, on: Screens.notched)]
        let music = ProbeWidget("music", compact: .none)
        rig.registry.register(music)
        rig.controller.start()
        #expect(rig.menus.isStarted)
        #expect(rig.controller.model.idleForm == .edge && rig.controller.model.idleMark == nil)
        #expect(rig.controller.model.surfaceSize.width == 185)

        music.compactPresence = .prominent
        #expect(await eventually { rig.controller.model.surfaceSize.width == 241 })
        #expect(rig.controller.model.idleForm == .beside && rig.controller.model.idleMark?.label == "music")

        // Another application, with menus up to the housing.
        rig.menus.move(to: [title(10, 640, on: Screens.notched)])
        #expect(rig.controller.model.idleForm == .edge)
        #expect(rig.controller.model.surfaceSize == CGSize(width: 185, height: 41))
        #expect(rig.controller.model.idleMark?.label == "music")
        // The permission was withdrawn, or the application does not answer.
        rig.menus.move(to: [title(10, 300, on: Screens.notched)])
        #expect(rig.controller.model.idleForm == .beside)
        rig.menus.move(to: nil)
        #expect(rig.controller.model.idleForm == .edge)

        music.compactPresence = .none
        #expect(await eventually { rig.controller.model.idleMark == nil })
        rig.controller.stop()
        #expect(!rig.menus.isStarted)
    }

    @Test("menus read on one display say nothing about another")
    func otherDisplay() {
        var external = Screens.external(primary: false)
        external.menuBar = .items(minX: 3000)
        let rig = IslandRig(screens: [external], builtIns: false)
        rig.menus.frames = [title(10, 300, on: Screens.notched)]
        rig.controller.start()
        #expect(rig.controller.model.placement?.hasRoomBeside == false)
        rig.controller.stop()
    }

    @Test("the battery speaks when it charges or runs out, and is silent otherwise")
    func battery() async {
        let rig = IslandRig(battery: .battery(60, pluggedIn: false))
        rig.controller.start()
        #expect(rig.controller.model.idleMark == nil)
        rig.power.emit(.battery(60, pluggedIn: true, charging: true))
        #expect(rig.controller.model.idleMark?.hue == .energy)
        #expect(rig.batteryWidget?.compactPresence == .standard)
        rig.power.emit(.battery(100, pluggedIn: true))
        #expect(rig.controller.model.idleMark == nil)
        rig.power.emit(.battery(4, pluggedIn: false))
        #expect(rig.controller.model.idleMark?.hue == .alert)
        #expect(rig.batteryWidget?.compactPresence == .prominent)
        rig.controller.stop()
    }

    @Test("the open Island has the size it always had")
    func openIsUnchanged() throws {
        let placement = try #require(IslandLayout.placement(screens: [Screens.notched], mode: .auto))
        for form in [IslandIdleForm.edge, .beside] {
            #expect(IslandLayout.size(for: .expanded, resting: .compact, placement: placement, idle: form, expandedBodyHeight: 300) == CGSize(width: 460, height: 332))
        }
    }

    private func with(items minX: CGFloat) -> ScreenDescriptor {
        var screen = Screens.notched
        screen.menuBar = .items(minX: minX)
        return screen
    }
}

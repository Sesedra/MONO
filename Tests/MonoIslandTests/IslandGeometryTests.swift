// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import MonoCore
import Testing
@testable import MonoIsland

@Suite("Island geometry")
struct IslandGeometryTests {
    // MARK: Notch detection

    @Test("the housing is derived from the safe area and the auxiliary strips")
    func notchRect() throws {
        let notch = try #require(Screens.notched.notchRect)
        #expect(notch == CGRect(x: 663, y: 950, width: 185, height: 32))
        #expect(Screens.notched.hasNotch)
    }

    @Test("a display without a housing has no notch")
    func noNotch() {
        #expect(Screens.notchless.notchRect == nil)
        #expect(!Screens.notchless.hasNotch)
    }

    @Test("inconsistent system values are not mistaken for a notch")
    func implausibleValues() {
        var screen = Screens.notched
        screen.auxiliaryTopLeftWidth = 800
        screen.auxiliaryTopRightWidth = 800
        #expect(screen.notchRect == nil)

        var noStrips = Screens.notched
        noStrips.auxiliaryTopLeftWidth = nil
        #expect(noStrips.notchRect == nil)

        var noSafeArea = Screens.notched
        noSafeArea.safeAreaTop = 0
        #expect(noSafeArea.notchRect == nil)
    }

    @Test("the notch follows a display that is not at the origin")
    func offsetDisplay() throws {
        var screen = Screens.notched
        screen.frame.origin = CGPoint(x: -1512, y: 200)
        let notch = try #require(screen.notchRect)
        #expect(notch.minX == CGFloat(-849))
        #expect(notch.maxY == screen.frame.maxY)
    }

    @Test("menu bar height is measured, with a sane fallback when it is hidden")
    func menuBarHeight() {
        #expect(Screens.notchless.menuBarHeight == 24)
        var fullScreen = Screens.notchless
        fullScreen.visibleFrame = fullScreen.frame
        #expect(fullScreen.menuBarHeight == 24)
        #expect(Screens.notched.menuBarHeight == 38)
    }

    // MARK: Placement, mode by mode

    func place(
        _ screens: [ScreenDescriptor], _ mode: IslandDisplayMode,
        _ preference: IslandScreenPreference = .automatic
    ) -> IslandPlacement? {
        IslandLayout.placement(screens: screens, mode: mode, preference: preference)
    }

    @Test("auto: a notched display hosts the Island around its housing")
    func autoNotched() throws {
        let placement = try #require(place([Screens.notched], .auto))
        #expect(placement.mode == .notch)
        #expect(placement.screenID == 1)
        #expect(placement.anchor == Screens.notched.notchRect)
        #expect(placement.presence == .resting)
    }

    @Test("auto: without a housing the Island is a tab inside the menu bar strip, centred")
    func autoNotchless() throws {
        let placement = try #require(place([Screens.notchless], .auto))
        #expect(placement.mode == .floating)
        #expect(placement.anchor.midX == Screens.notchless.frame.midX)
        #expect(placement.anchor.maxY == Screens.notchless.frame.maxY)
        #expect(placement.anchor.height == 24)
        #expect(placement.presence == .resting)
    }

    @Test("auto: the built-in notch wins even when an external display is primary")
    func autoExternalPrimary() throws {
        let placement = try #require(place([Screens.external(primary: true), Screens.notchedSecondary], .auto))
        #expect(placement.mode == .notch)
        #expect(placement.screenID == 1)
    }

    @Test("auto, lid closed: the Island floats on the external display")
    func autoClamshell() throws {
        let placement = try #require(place([Screens.external(primary: true)], .auto))
        #expect(placement.mode == .floating)
        #expect(placement.screenID == 3)
        #expect(placement.anchor.midX == Screens.external(primary: true).frame.midX)
        #expect(placement.presence == .resting)
    }

    @Test("notch: only on a display with a housing, hidden otherwise")
    func notchMode() throws {
        #expect(try #require(place([Screens.notched], .notch)).mode == .notch)
        #expect(try #require(place([Screens.external(primary: true), Screens.notchedSecondary], .notch)).screenID == 1)
        #expect(place([Screens.notchless], .notch) == nil)
        #expect(place([Screens.external(primary: true)], .notch) == nil)
        #expect(place([Screens.notchlessMenuBarHidden], .notch) == nil)
    }

    @Test("floating: a tab on the main display; on a notched display it still uses the notch")
    func floatingMode() throws {
        let tab = try #require(place([Screens.notchless], .floating))
        #expect(tab.mode == .floating)
        #expect(tab.presence == .resting)

        // Nothing may be drawn behind hardware.
        let notched = try #require(place([Screens.notched], .floating))
        #expect(notched.mode == .notch)
        #expect(notched.anchor == Screens.notched.notchRect)

        // With an external main display, the tab goes there.
        let external = try #require(place([Screens.external(primary: true), Screens.notchedSecondary], .floating))
        #expect(external.mode == .floating)
        #expect(external.screenID == 3)

        let clamshell = try #require(place([Screens.external(primary: true)], .floating))
        #expect(clamshell.mode == .floating)
        #expect(clamshell.screenID == 3)
    }

    @Test("on demand: the same place as auto, without a resting surface")
    func onDemandMode() throws {
        let screenSets: [[ScreenDescriptor]] = [
            [Screens.notched], [Screens.notchless], [Screens.external(primary: true), Screens.notchedSecondary],
            [Screens.external(primary: true)], [Screens.notchlessMenuBarHidden],
        ]
        for screens in screenSets {
            let auto = try #require(place(screens, .auto))
            let onDemand = try #require(place(screens, .onDemand))
            #expect(onDemand.presence == .onDemand)
            #expect(onDemand.screenID == auto.screenID)
            #expect(onDemand.mode == auto.mode)
            #expect(onDemand.anchor == auto.anchor)
        }
    }

    @Test("menu bar only: no panel on any arrangement of displays")
    func menuBarOnlyMode() {
        let screenSets: [[ScreenDescriptor]] = [
            [Screens.notched], [Screens.notchless], [Screens.external(primary: true), Screens.notchedSecondary],
            [Screens.external(primary: true)], [Screens.notchlessMenuBarHidden],
        ]
        for screens in screenSets {
            #expect(place(screens, .menuBarOnly) == nil)
            #expect(place(screens, .menuBarOnly, .display(uuid: "UUID-NOTCHED")) == nil)
        }
    }

    @Test("a floating tab that would cover app content (menu bar hidden, full-screen Space) becomes on-demand")
    func menuBarHidden() throws {
        #expect(Screens.notchlessMenuBarHidden.isMenuBarHidden)
        #expect(!Screens.notchless.isMenuBarHidden)
        #expect(!Screens.notched.isMenuBarHidden)

        for mode in [IslandDisplayMode.auto, .floating] {
            let placement = try #require(place([Screens.notchlessMenuBarHidden], mode))
            #expect(placement.mode == .floating)
            #expect(placement.presence == .onDemand)
            // It still knows where to appear when summoned.
            #expect(placement.anchor.maxY == Screens.notchless.frame.maxY)
            #expect(placement.anchor.height == 24)
        }

        // Only the display that hosts the Island matters.
        var external = Screens.external(primary: true)
        external.visibleFrame = external.frame
        #expect(try #require(place([external, Screens.notchedSecondary], .auto)).presence == .resting)
        #expect(try #require(place([external, Screens.notchedSecondary], .floating)).presence == .onDemand)
    }

    @Test("the notch is never treated as covering app content")
    func notchKeepsResting() throws {
        var fullScreen = Screens.notched
        fullScreen.visibleFrame = fullScreen.frame
        #expect(try #require(place([fullScreen], .auto)).presence == .resting)
    }

    @Test("only one Island, whatever the displays")
    func onlyOne() {
        // The API returns one placement; this pins the choice among several candidates.
        var second = Screens.notched
        second.id = 7
        second.isBuiltIn = false
        second.frame.origin.x = 3000
        #expect(place([second, Screens.notched], .auto)?.screenID == 1)
        #expect(place([second], .auto)?.screenID == 7)
    }

    @Test("no display, no placement")
    func noScreens() {
        for mode in IslandDisplayMode.allCases { #expect(place([], mode) == nil) }
    }

    // MARK: Screen preference

    @Test("a chosen display hosts the Island: around its notch, or as a tab")
    func chosenDisplay() throws {
        let screens = [Screens.external(primary: true), Screens.notchedSecondary]
        let onExternal = try #require(place(screens, .auto, .display(uuid: "UUID-EXTERNAL")))
        #expect(onExternal.screenID == 3)
        #expect(onExternal.mode == .floating)

        let onBuiltIn = try #require(place(screens, .floating, .display(uuid: "UUID-NOTCHED")))
        #expect(onBuiltIn.screenID == 1)
        #expect(onBuiltIn.mode == .notch)

        // Notch mode on a chosen display without a housing: hidden, not elsewhere.
        #expect(place(screens, .notch, .display(uuid: "UUID-EXTERNAL")) == nil)
        #expect(try #require(place(screens, .notch, .display(uuid: "UUID-NOTCHED"))).screenID == 1)
    }

    @Test("a chosen display that is not connected falls back to automatic")
    func chosenDisplayAbsent() {
        let screens = [Screens.external(primary: true), Screens.notchedSecondary]
        for mode in IslandDisplayMode.allCases {
            #expect(place(screens, mode, .display(uuid: "UUID-GONE")) == place(screens, mode))
            #expect(place([Screens.notchless], mode, .display(uuid: "UUID-EXTERNAL")) == place([Screens.notchless], mode))
        }
    }

    @Test("a display without a stable identifier is never matched by accident")
    func missingIdentifier() {
        var anonymous = Screens.external(primary: false)
        anonymous.uuid = nil
        let screens = [Screens.notchless, anonymous]
        #expect(place(screens, .auto, .display(uuid: ""))?.screenID == 2)
    }

    // MARK: Sizes

    var notch: IslandPlacement { IslandLayout.placement(screens: [Screens.notched], mode: .auto)! }
    var floating: IslandPlacement { IslandLayout.placement(screens: [Screens.notchless], mode: .auto)! }
    let sample = activity("Charging")

    @Test("idle in notch mode is exactly the housing: nothing shows beyond the hardware")
    func idleMatchesNotch() {
        #expect(IslandLayout.size(for: .idle, resting: .minimal, placement: notch) == CGSize(width: 185, height: 32))
    }

    @Test("hidden states have no size")
    func hiddenStates() {
        #expect(IslandLayout.size(for: .disabled, resting: .compact, placement: notch) == .zero)
        #expect(IslandLayout.size(for: .hidden, resting: .compact, placement: floating) == .zero)
        #expect(IslandLayout.frame(for: .zero, placement: notch) == .zero)
        #expect(IslandLayout.panelFrame(for: .zero, margin: CGSize(width: 6, height: 6), placement: notch) == .zero)
        #expect(IslandLayout.sideFrames(for: .zero, placement: notch).leading == .zero)
        #expect(IslandLayout.expandedContentFrame(for: .zero, placement: notch) == .zero)
    }

    @Test("states grow in order: resting < with ears < activity < expanded", arguments: [IslandMode.notch, .floating])
    func ordering(mode: IslandMode) {
        let placement = mode == .notch ? notch : floating
        let idle = IslandLayout.size(for: .idle, resting: .compact, placement: placement)
        let compact = IslandLayout.size(for: .compact, resting: .compact, placement: placement, idle: .beside)
        let activity = IslandLayout.size(for: .activity(sample), resting: .compact, placement: placement)
        let expanded = IslandLayout.size(for: .expanded, resting: .compact, placement: placement)

        #expect(idle.width < compact.width)
        #expect(compact.width < activity.width)
        #expect(activity.width < expanded.width)
        #expect(expanded.height > activity.height)
        #expect(compact.height == placement.anchor.height + (mode == .notch ? IslandLayout.housingExcess : 0))
    }

    @Test("pinned and dismissing are the size of expanded: the surface does not move while content fades")
    func openSizes() {
        for placement in [notch, floating] {
            let expanded = IslandLayout.size(for: .expanded, resting: .compact, placement: placement, expandedBodyHeight: 200)
            #expect(IslandLayout.size(for: .pinned, resting: .compact, placement: placement, expandedBodyHeight: 200) == expanded)
            #expect(IslandLayout.size(for: .dismissing, resting: .compact, placement: placement, expandedBodyHeight: 200) == expanded)
        }
    }

    @Test("hover grows slightly from whichever resting style is in use")
    func hover() {
        let compact = IslandLayout.size(for: .compact, resting: .compact, placement: floating)
        let hoverCompact = IslandLayout.size(for: .hover, resting: .compact, placement: floating)
        let idle = IslandLayout.size(for: .idle, resting: .minimal, placement: floating)
        let hoverIdle = IslandLayout.size(for: .hover, resting: .minimal, placement: floating)

        #expect(hoverCompact.width == compact.width + IslandLayout.hoverGrowth.width)
        #expect(hoverCompact.height == compact.height + IslandLayout.hoverGrowth.height)
        #expect(hoverIdle.width == idle.width + IslandLayout.hoverGrowth.width)
    }

    @Test("at rest: as wide as the housing with a line under it, or a small ear on each side")
    func resting() {
        #expect(IslandLayout.size(for: .compact, resting: .compact, placement: notch) == CGSize(width: 185, height: 41))
        #expect(IslandLayout.size(for: .compact, resting: .compact, placement: notch, idle: .beside) == CGSize(width: 241, height: 35))
        #expect(IslandLayout.size(for: .compact, resting: .compact, placement: floating) == IslandLayout.floatingEdge)
        #expect(IslandLayout.size(for: .compact, resting: .compact, placement: floating, idle: .beside) == CGSize(width: 64, height: 24))
        // "Nothing" on a display without a housing keeps only what a pointer can find.
        #expect(IslandLayout.size(for: .idle, resting: .minimal, placement: floating) == IslandLayout.floatingEdge)
    }

    @Test("no surface is wider or taller than a small display")
    func clampsToScreen() {
        let tiny = ScreenDescriptor(
            id: 9, frame: CGRect(x: 0, y: 0, width: 400, height: 300),
            visibleFrame: CGRect(x: 0, y: 0, width: 400, height: 276), isPrimary: true
        )
        let placement = IslandLayout.placement(screens: [tiny], mode: .auto)!
        let states: [IslandState] = [.idle, .compact, .hover, .activity(sample), .expanded, .pinned, .dismissing]
        for state in states {
            let size = IslandLayout.size(for: state, resting: .compact, placement: placement, expandedBodyHeight: 900)
            #expect(size.width <= 400 - 2 * IslandLayout.screenEdgeMargin)
            #expect(size.height <= 300 - 2 * IslandLayout.screenEdgeMargin)
            #expect(tiny.frame.contains(IslandLayout.frame(for: size, placement: placement)))
        }
    }

    // MARK: Composition

    func item(_ id: String, _ span: IslandWidgetSpan, _ height: CGFloat = 54) -> IslandComposer.Item {
        IslandComposer.Item(id: IslandWidgetID(rawValue: id), span: span, height: height)
    }

    @Test("the widget area is as tall as its rows and their spacing, which follows the density")
    func boardHeight() {
        let items = [item("a", .half), item("b", .half), item("c", .full, 60)]
        #expect(IslandLayout.boardHeight(items: items, density: .regular, showsDetail: false) == CGFloat(122))
        #expect(IslandLayout.boardHeight(items: items, density: .compact, showsDetail: false) == CGFloat(120))
        #expect(IslandLayout.boardHeight(items: items, density: .comfortable, showsDetail: false) == CGFloat(124))
        #expect(IslandLayout.boardHeight(items: [], density: .regular, showsDetail: false) == IslandLayout.emptyBoardHeight)
    }

    @Test("a detail replaces the rows with its bar and a fixed area per density")
    func detailHeight() {
        let items = [item("a", .half)]
        for density in IslandDensity.allCases {
            #expect(IslandLayout.boardHeight(items: items, density: density, showsDetail: true)
                == IslandLayout.detailBarHeight + IslandLayout.detailBarSpacing + IslandLayout.detailHeight(for: density))
        }
        #expect(IslandLayout.detailHeight(for: .compact) < IslandLayout.detailHeight(for: .regular))
        #expect(IslandLayout.detailHeight(for: .regular) < IslandLayout.detailHeight(for: .comfortable))
    }

    @Test("the expanded height is the top inset, the header, the widget area and the padding")
    func expandedHeight() {
        let board = IslandLayout.boardHeight(items: [item("a", .half), item("b", .full)], density: .regular, showsDetail: false)
        let body = IslandLayout.expandedBodyHeight(boardHeight: board)
        #expect(body == IslandLayout.expandedTopPadding + IslandLayout.expandedHeaderHeight
            + IslandLayout.expandedHeaderSpacing + board + IslandLayout.expandedBottomPadding)

        let onNotch = IslandLayout.size(for: .expanded, resting: .compact, placement: notch, expandedBodyHeight: body)
        #expect(onNotch.height == 32 + body)
        let onTab = IslandLayout.size(for: .expanded, resting: .compact, placement: floating, expandedBodyHeight: body)
        #expect(onTab.height == IslandLayout.floatingExpandedTopInset + body)

        // Beside the housing, the header costs nothing in height.
        #expect(IslandLayout.headerSitsBesideHousing(notch) && !IslandLayout.headerSitsBesideHousing(floating))
        #expect(IslandLayout.expandedBodyHeight(boardHeight: board, placement: notch)
            == IslandLayout.expandedHeaderSpacing + board + IslandLayout.expandedBottomPadding)
        #expect(IslandLayout.expandedBodyHeight(boardHeight: board, placement: floating) == body)

        // More widgets, taller Island.
        let more = IslandLayout.expandedBodyHeight(boardHeight: IslandLayout.boardHeight(
            items: [item("a", .half), item("b", .full), item("c", .full)], density: .regular, showsDetail: false
        ))
        #expect(more > body)
    }

    // MARK: Frames

    @Test("the surface is centred on the anchor and attached to the top edge")
    func frame() {
        for placement in [notch, floating] {
            for state in [IslandState.idle, .compact, .hover, .activity(sample), .expanded, .pinned, .dismissing] {
                let size = IslandLayout.size(for: state, resting: .compact, placement: placement)
                let frame = IslandLayout.frame(for: size, placement: placement)
                #expect(abs(frame.midX - placement.anchor.midX) <= 0.5)
                #expect(frame.maxY == placement.screenFrame.maxY)
                #expect(placement.screenFrame.contains(frame))
            }
        }
    }

    @Test("an anchor near a screen edge keeps the surface on its display")
    func edgeClamp() {
        var screen = Screens.notched
        screen.auxiliaryTopLeftWidth = 20
        screen.auxiliaryTopRightWidth = 1512 - 20 - 185
        let placement = IslandLayout.placement(screens: [screen], mode: .notch)!
        let size = IslandLayout.size(for: .expanded, resting: .compact, placement: placement)
        let frame = IslandLayout.frame(for: size, placement: placement)
        #expect(frame.minX >= screen.frame.minX)
        #expect(frame.maxX <= screen.frame.maxX)
    }

    @Test("sizes and positions land on device pixels", arguments: [CGFloat(1), 2, 3])
    func pixelAlignment(scale: CGFloat) {
        var screen = Screens.notched
        screen.backingScale = scale
        screen.auxiliaryTopLeftWidth = 663.3
        screen.auxiliaryTopRightWidth = 663.9
        let placement = IslandLayout.placement(screens: [screen], mode: .notch)!
        for state in [IslandState.idle, .compact, .hover, .activity(sample), .expanded, .pinned, .dismissing] {
            // A composed height that is not a whole number of points.
            let size = IslandLayout.size(for: state, resting: .compact, placement: placement, expandedBodyHeight: 187.3)
            let frame = IslandLayout.frame(for: size, placement: placement)
            for value in [size.width, size.height, frame.minX] {
                let pixels = value * scale
                #expect(abs(pixels - pixels.rounded()) < 0.0001)
            }
        }
    }

    @Test("the window is the surface plus its margin, and never rises above the screen")
    func panelFrame() {
        for state in [IslandState.compact, .hover, .activity(sample), .expanded, .pinned, .dismissing] {
            let size = IslandLayout.size(for: state, resting: .compact, placement: floating)
            let margin = IslandLayout.panelMargin(for: state)
            let surface = IslandLayout.frame(for: size, placement: floating)
            let panel = IslandLayout.panelFrame(for: size, margin: margin, placement: floating)

            #expect(panel.maxY == floating.screenFrame.maxY)
            #expect(panel.width == surface.width + 2 * margin.width)
            #expect(panel.height == surface.height + margin.height)
            #expect(panel.contains(surface))
            // Never a large transparent window: the margin is a few points.
            #expect(margin.width <= 26 && margin.height <= 32)
        }
        #expect(IslandLayout.panelMargin(for: .compact) == IslandLayout.collapsedPanelMargin)
        #expect(IslandLayout.panelMargin(for: .pinned) == IslandLayout.expandedPanelMargin)
        #expect(IslandLayout.panelMargin(for: .dismissing) == IslandLayout.expandedPanelMargin)
    }

    @Test("the window grows before the surface grows and shrinks after it has settled")
    func panelTransition() {
        func panel(_ state: IslandState) -> CGRect {
            IslandLayout.panelFrame(
                for: IslandLayout.size(for: state, resting: .compact, placement: floating),
                margin: IslandLayout.panelMargin(for: state), placement: floating
            )
        }
        let compact = panel(.compact)
        let expanded = panel(.expanded)

        // Opening: all the room at once, nothing to give back.
        let opening = IslandLayout.panelTransition(from: compact, to: expanded)
        #expect(opening.immediate == expanded)
        #expect(opening.settled == nil)

        // Closing: the window keeps its size while the surface shrinks, then follows.
        let closing = IslandLayout.panelTransition(from: expanded, to: compact)
        #expect(closing.immediate == expanded)
        #expect(closing.settled == compact)

        // From the resting edge, taller than an activity on a housing: room for both, then the target.
        func onNotch(_ state: IslandState) -> CGRect {
            IslandLayout.panelFrame(
                for: IslandLayout.size(for: state, resting: .compact, placement: notch),
                margin: IslandLayout.panelMargin(for: state), placement: notch
            )
        }
        let activity = onNotch(.activity(sample))
        let hover = onNotch(.hover)
        let sideways = IslandLayout.panelTransition(from: hover, to: activity)
        #expect(sideways.immediate.contains(hover) && sideways.immediate.contains(activity))
        #expect(sideways.settled == activity)

        // Dismissing keeps the open frame: no resize while the content fades.
        let fading = IslandLayout.panelTransition(from: panel(.pinned), to: panel(.dismissing))
        #expect(fading.immediate == panel(.pinned) && fading.settled == nil)

        // Not on screen, or moving to another display: straight to the target.
        let appearing = IslandLayout.panelTransition(from: nil, to: compact)
        #expect(appearing.immediate == compact && appearing.settled == nil)
    }

    // MARK: Nothing behind the housing

    @Test("expanded content starts below the housing in notch mode")
    func topInset() {
        #expect(IslandLayout.expandedTopInset(for: notch) == 32)
        #expect(IslandLayout.expandedTopInset(for: floating) == IslandLayout.floatingExpandedTopInset)
    }

    @Test("the controls of the open Island never overlap the housing")
    func expandedContentClearOfNotch() throws {
        let housing = try #require(Screens.notched.notchRect)
        for bodyHeight in [CGFloat(120), 180, 320] {
            let size = IslandLayout.size(for: .pinned, resting: .compact, placement: notch, expandedBodyHeight: bodyHeight)
            let surface = IslandLayout.frame(for: size, placement: notch)
            let content = IslandLayout.expandedContentFrame(for: size, placement: notch)
            #expect(!content.intersects(housing))
            #expect(content.maxY <= housing.minY)
            #expect(surface.contains(content))
            #expect(content.width > 0 && content.height > 0)
        }
    }

    @Test("the two sides of the resting Island lie on either side of the housing, never under it")
    func sidesClearOfNotch() throws {
        let housing = try #require(Screens.notched.notchRect)
        for state in [IslandState.compact, .hover, .activity(sample)] {
            let size = IslandLayout.size(for: state, resting: .compact, placement: notch, idle: .beside)
            let surface = IslandLayout.frame(for: size, placement: notch)
            let sides = IslandLayout.sideFrames(for: size, placement: notch)
            #expect(!sides.leading.intersects(housing))
            #expect(!sides.trailing.intersects(housing))
            #expect(sides.leading.maxX <= housing.minX)
            #expect(sides.trailing.minX >= housing.maxX)
            #expect(surface.contains(sides.leading) && surface.contains(sides.trailing))
            #expect(sides.leading.width >= 22 && sides.trailing.width >= 22)
        }
    }

    @Test("in floating mode the two sides are the halves of the tab")
    func sidesFloating() {
        let size = IslandLayout.size(for: .compact, resting: .compact, placement: floating)
        let sides = IslandLayout.sideFrames(for: size, placement: floating)
        #expect(sides.leading.width == sides.trailing.width)
        #expect(sides.leading.maxX == sides.trailing.minX)
        #expect(sides.leading.width + sides.trailing.width == size.width - 2 * IslandLayout.compactSidePadding)
    }

    // MARK: Full-screen Spaces

    @Test("the window follows into full-screen Spaces only where it cannot rest over an app")
    func fullScreenSpaces() {
        #expect(IslandPanel.joinsFullScreenSpaces(notch))
        #expect(!IslandPanel.joinsFullScreenSpaces(floating))
        #expect(IslandPanel.joinsFullScreenSpaces(IslandLayout.placement(screens: [Screens.notchlessMenuBarHidden], mode: .auto)!))
        #expect(IslandPanel.joinsFullScreenSpaces(IslandLayout.placement(screens: [Screens.notchless], mode: .onDemand)!))
    }
}

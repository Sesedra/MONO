// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoCore
import Testing
@testable import MonoIsland

/// Display modes and screens, through the running controller. The displays
/// are simulated `ScreenDescriptor` values: these tests check the rules, not
/// what a real notched Mac or a real full-screen Space reports.
@MainActor
@Suite("Island display modes")
struct IslandDisplayModeTests {
    @Test("auto: around the notch where there is one, a resting tab otherwise")
    func auto() {
        let notched = IslandRig(screens: [Screens.notched])
        notched.controller.start()
        #expect(notched.controller.model.placement?.mode == .notch)
        #expect(notched.controller.state == .compact)
        notched.controller.stop()

        let notchless = IslandRig()
        notchless.controller.start()
        #expect(notchless.controller.model.placement?.mode == .floating)
        #expect(notchless.controller.state == .compact)
        notchless.controller.stop()
    }

    @Test("notch: hidden on a Mac without one; changing the mode brings the Island back")
    func notchOnly() async {
        let rig = IslandRig { $0.displayMode = .notch }
        rig.controller.start()
        #expect(rig.controller.state == .hidden)
        #expect(rig.controller.model.placement == nil)
        // Nothing to summon either.
        rig.controller.toggleExpanded()
        #expect(rig.controller.state == .hidden)
        // The widgets still run.
        #expect(rig.controller.startedWidgetIDs == [.battery, .system])

        rig.settings.displayMode = .floating
        #expect(await eventually { rig.controller.state == .compact })
        #expect(rig.controller.model.placement?.mode == .floating)

        rig.settings.displayMode = .notch
        #expect(await eventually { rig.controller.state == .hidden })
        rig.controller.stop()
    }

    @Test("floating on a notched Mac still wraps the notch")
    func floatingOnNotched() {
        let rig = IslandRig(screens: [Screens.notched]) { $0.displayMode = .floating }
        rig.controller.start()
        #expect(rig.controller.model.placement?.mode == .notch)
        #expect(rig.controller.state == .compact)
        rig.controller.stop()
    }

    @Test("on demand: nothing at rest; summoned it opens, closed it disappears")
    func onDemand() async {
        let rig = IslandRig { $0.displayMode = .onDemand }
        rig.controller.start()
        #expect(rig.controller.state == .hidden)
        #expect(rig.controller.model.surfaceSize == .zero)
        #expect(rig.controller.model.placement?.presence == .onDemand)
        // It can show activities, so it presents them.
        #expect(rig.arbiter.hasPresenter)

        // Summoned from the keyboard (iteration 03: only then is Escape taken).
        rig.controller.toggleExpanded(engagingKeyboard: true)
        #expect(rig.controller.state == .pinned)
        #expect(rig.controller.model.surfaceSize.height > 100)
        #expect(rig.escape.isActive)

        rig.escape.press()
        #expect(rig.controller.state == .dismissing)
        #expect(await eventually { rig.controller.state == .hidden })
        #expect(rig.controller.model.surfaceSize == .zero)
        rig.controller.stop()
    }

    @Test("on demand: an activity appears from nothing and leaves nothing behind")
    func onDemandActivity() async {
        let rig = IslandRig(screens: [Screens.notched]) { $0.displayMode = .onDemand }
        rig.controller.start()
        #expect(rig.controller.state == .hidden)

        let request = activity("copied", duration: .milliseconds(60))
        rig.controller.submit(request)
        #expect(rig.controller.state == .activity(request))
        #expect(rig.controller.model.surfaceSize.width > Screens.notched.notchRect!.width)
        #expect(await eventually { rig.controller.state == .hidden })
        #expect(rig.controller.activeTimerCount == 0)
        rig.controller.stop()
    }

    @Test("menu bar only: no panel, no presenter; the widgets run and are visible while the popover shows them")
    func menuBarOnly() async {
        let probe = ProbeWidget("probe")
        let rig = IslandRig { $0.displayMode = .menuBarOnly }
        rig.registry.register(probe)
        rig.controller.start()

        #expect(rig.controller.state == .hidden)
        #expect(rig.controller.model.placement == nil)
        #expect(!rig.controller.hasPanel)
        #expect(!rig.controller.isActivityPresenter)
        #expect(!rig.arbiter.hasPresenter)
        #expect(rig.controller.submit(activity()) == .dropped(.noPresenter))
        rig.power.emit(.battery(60, pluggedIn: true, charging: true))
        #expect(rig.arbiter.current == nil)

        // No Island to open.
        rig.controller.toggleExpanded()
        rig.controller.open()
        #expect(rig.controller.state == .hidden)

        // Widgets still run, with real data.
        #expect(rig.controller.startedWidgetIDs.map(\.rawValue) == ["battery", "system", "probe"])
        #expect(rig.controller.model.widgets.count == 3)
        #expect(rig.feed.state.isPluggedIn)
        #expect(probe.log == ["start"])
        #expect(rig.sampler.sampleCount == 0)

        // The popover opens.
        rig.controller.setMenuBarContentVisible(true)
        #expect(probe.log == ["start", "visible"])
        #expect(rig.systemWidget?.isSampling == true)
        #expect(rig.sampler.sampleCount == 1)
        rig.controller.setMenuBarContentVisible(true)
        #expect(probe.log == ["start", "visible"])

        // It closes.
        rig.controller.setMenuBarContentVisible(false)
        #expect(probe.log == ["start", "visible", "hidden"])
        #expect(rig.systemWidget?.isSampling == false)
        let frozen = rig.sampler.sampleCount
        await settle(.milliseconds(80))
        #expect(rig.sampler.sampleCount == frozen)

        // Leaving the mode gives the Island back, live.
        rig.settings.displayMode = .auto
        #expect(await eventually { rig.controller.state == .compact })
        #expect(rig.arbiter.hasPresenter)
        #expect(probe.log == ["start", "visible", "hidden"])
        rig.controller.stop()
    }

    @Test("the popover and the Island both count as showing the widgets")
    func menuBarAndIslandVisibility() async {
        let probe = ProbeWidget("probe")
        let rig = IslandRig(builtIns: false)
        rig.registry.register(probe)
        rig.controller.start()

        rig.controller.setMenuBarContentVisible(true)
        rig.controller.toggleExpanded()
        rig.controller.setMenuBarContentVisible(false)
        #expect(probe.isVisible)
        #expect(probe.log == ["start", "visible"])

        rig.controller.setMenuBarContentVisible(true)
        rig.controller.toggleExpanded()
        #expect(await eventually { rig.controller.state == .compact })
        #expect(probe.isVisible)

        rig.controller.setMenuBarContentVisible(false)
        #expect(probe.log == ["start", "visible", "hidden"])

        // A stop while the popover is open hides and stops.
        rig.controller.setMenuBarContentVisible(true)
        rig.controller.stop()
        #expect(probe.log == ["start", "visible", "hidden", "visible", "hidden", "stop"])
    }

    @Test("when the menu bar disappears a floating Island stops resting, and rests again when it returns")
    func menuBarHidden() async {
        let rig = IslandRig()
        rig.controller.start()
        #expect(rig.controller.state == .compact)

        // A full-screen Space: nothing is reserved at the top any more.
        rig.display.screens = [Screens.notchlessMenuBarHidden]
        rig.controller.activeSpaceDidChange()
        #expect(rig.controller.state == .hidden)
        #expect(rig.controller.model.placement?.presence == .onDemand)

        // It can still be summoned there, and goes away again.
        rig.controller.toggleExpanded()
        #expect(rig.controller.state == .pinned)
        rig.controller.toggleExpanded()
        #expect(await eventually { rig.controller.state == .hidden })

        // And it still shows activities.
        let request = activity("in full screen")
        rig.controller.submit(request)
        #expect(rig.controller.state == .activity(request))
        rig.controller.send(.timerFired(.activity(request.id)))
        #expect(rig.controller.state == .hidden)

        // Back to a desktop Space.
        rig.display.screens = [Screens.notchless]
        rig.controller.activeSpaceDidChange()
        #expect(rig.controller.state == .compact)
        #expect(rig.controller.model.placement?.presence == .resting)
        rig.controller.stop()
        #expect(!rig.controller.hasPendingTask)
    }

    @Test("the Space is looked at once more after it has settled, in case the screen reported late")
    func spaceRecheck() async {
        let rig = IslandRig()
        rig.controller.start()
        rig.controller.activeSpaceDidChange()
        #expect(rig.controller.state == .compact)
        #expect(rig.controller.hasPendingTask)

        // The visible frame changes only after the notification.
        rig.display.screens = [Screens.notchlessMenuBarHidden]
        #expect(await eventually(timeout: .seconds(20)) { rig.controller.state == .hidden })
        #expect(!rig.controller.hasPendingTask)
        rig.controller.stop()
    }

    @Test("an open Island is not closed by the menu bar disappearing; it lands hidden afterwards")
    func menuBarHiddenWhileOpen() async {
        let rig = IslandRig()
        rig.controller.start()
        rig.controller.toggleExpanded()
        rig.display.screens = [Screens.notchlessMenuBarHidden]
        rig.controller.refreshPlacement()
        #expect(rig.controller.state == .pinned)
        rig.controller.toggleExpanded()
        #expect(await eventually { rig.controller.state == .hidden })
        rig.controller.stop()
    }

    @Test("displays coming and going move the Island: notch, clamshell, external primary")
    func displayChanges() {
        let rig = IslandRig(screens: [Screens.notched])
        rig.controller.start()
        #expect(rig.controller.model.placement?.screenID == 1)

        // An external display becomes primary: the notch still wins.
        rig.display.screens = [Screens.external(primary: true), Screens.notchedSecondary]
        rig.controller.refreshPlacement()
        #expect(rig.controller.model.placement?.screenID == 1)
        #expect(rig.controller.model.placement?.mode == .notch)

        // Lid closed.
        rig.display.screens = [Screens.external(primary: true)]
        rig.controller.refreshPlacement()
        #expect(rig.controller.model.placement?.screenID == 3)
        #expect(rig.controller.model.placement?.mode == .floating)
        #expect(rig.controller.state == .compact)

        // Lid open again.
        rig.display.screens = [Screens.external(primary: true), Screens.notchedSecondary]
        rig.controller.refreshPlacement()
        #expect(rig.controller.model.placement?.screenID == 1)
        rig.controller.stop()
    }

    @Test("a chosen display is used while connected and the choice survives its absence")
    func screenPreference() async {
        let rig = IslandRig(screens: [Screens.external(primary: true), Screens.notchedSecondary]) {
            $0.screenPreference = .display(uuid: "UUID-EXTERNAL")
        }
        rig.controller.start()
        #expect(rig.controller.model.placement?.screenID == 3)
        #expect(rig.controller.model.placement?.mode == .floating)

        // The chosen display is unplugged: automatic takes over.
        rig.display.screens = [Screens.notched]
        rig.controller.refreshPlacement()
        #expect(rig.controller.model.placement?.screenID == 1)
        #expect(rig.settings.screenPreference == .display(uuid: "UUID-EXTERNAL"))

        // It comes back: so does the Island.
        rig.display.screens = [Screens.external(primary: true), Screens.notchedSecondary]
        rig.controller.refreshPlacement()
        #expect(rig.controller.model.placement?.screenID == 3)

        // Changing the preference applies live.
        rig.settings.screenPreference = .automatic
        #expect(await eventually { rig.controller.model.placement?.screenID == 1 })
        rig.settings.screenPreference = .display(uuid: "UUID-NOTCHED")
        await settle()
        #expect(rig.controller.model.placement?.screenID == 1)
        rig.controller.stop()
    }

    @Test("wake recomputes the placement")
    func wake() {
        let rig = IslandRig(screens: [Screens.notched])
        rig.controller.start()
        rig.controller.systemWillSleep()
        rig.display.screens = [Screens.external(primary: true)]
        rig.controller.systemDidWake()
        #expect(rig.controller.model.placement?.screenID == 3)
        #expect(rig.controller.state == .compact)
        rig.controller.stop()
    }

    @Test("dismiss and restore work through the controller, in every resting mode")
    func dismissRestore() {
        let rig = IslandRig()
        rig.controller.start()
        #expect(!rig.controller.model.isHiddenByUser)
        rig.controller.dismiss()
        #expect(rig.controller.state == .hidden)
        #expect(rig.controller.model.isHiddenByUser)
        rig.controller.restore()
        #expect(rig.controller.state == .compact)
        #expect(!rig.controller.model.isHiddenByUser)

        // Hidden for another reason is not "hidden by the user".
        rig.display.screens = [Screens.notchlessMenuBarHidden]
        rig.controller.refreshPlacement()
        #expect(rig.controller.state == .hidden)
        #expect(!rig.controller.model.isHiddenByUser)

        // The toggle un-hides.
        rig.controller.dismiss()
        rig.controller.toggleExpanded()
        #expect(rig.controller.state == .pinned)
        #expect(!rig.controller.model.isHiddenByUser)
        rig.controller.stop()
        #expect(!rig.controller.model.isHiddenByUser)
    }
}

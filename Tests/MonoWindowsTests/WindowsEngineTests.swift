// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import MonoCore
import Testing
@testable import MonoWindows

@MainActor
private func makeEngine(_ system: FakeWindowSystem, gap: CGFloat = 0) -> (WindowsEngine, FakePermissions) {
    let permissions = FakePermissions(system: system)
    return (WindowsEngine(system: system, permissions: permissions, gap: { gap }), permissions)
}

@MainActor
@Suite("Windows engine: placing")
struct WindowsEnginePlacementTests {
    let system = FakeWindowSystem()
    var usable: CGRect { system.displayList[0].usableArea }

    @Test("a window is placed exactly, and the report says so")
    func placed() {
        let window = system.frontWindow()
        let (engine, _) = makeEngine(system)
        let report = engine.placeFrontWindow(.leftHalf)
        #expect(report.outcome == .placed)
        #expect(report.title == "Left Half")
        #expect(report.reachedWindow)
        #expect(system.appKitFrame(of: window) == CGRect(x: 0, y: 70, width: 720, height: 805))
        #expect(report.actionResult == .success())
    }

    @Test("every layout lands where the geometry says, on every arrangement", arguments: Displays.arrangements.map(\.name))
    func everyLayout(name: String) throws {
        let displays = try #require(Displays.arrangements.first { $0.name == name }).displays
        for display in displays {
            for layout in WindowLayout.allCases where layout.unitRect != nil {
                let system = FakeWindowSystem(displays: displays)
                let start = CGRect(x: display.usableArea.minX + 20, y: display.usableArea.minY + 20, width: 300, height: 200)
                let window = system.frontWindow(appKitFrame: start)
                let (engine, _) = makeEngine(system)
                let report = engine.placeFrontWindow(layout)
                let expected = WindowLayoutGeometry.frame(for: try #require(layout.unitRect), in: display.usableArea)
                #expect(report.outcome == .placed, "\(layout) on \(name)")
                #expect(system.appKitFrame(of: window) == expected, "\(layout) on \(name)")
                // The position sent is the top-left corner in Accessibility coordinates.
                let arrangement = DisplayArrangement(displays)
                #expect(window.frame.origin == arrangement.accessibilityRect(fromAppKit: expected).origin)
            }
        }
    }

    @Test("the order is size, position, read; no second size when the first one took")
    func order() {
        let window = system.frontWindow()
        let (engine, _) = makeEngine(system)
        system.resetCalls()
        _ = engine.placeFrontWindow(.rightHalf)
        let target = CGRect(x: 720, y: 70, width: 720, height: 805)
        let position = system.arrangement.accessibilityRect(fromAppKit: target).origin
        #expect(system.calls == [
            .focusedWindow(200), .snapshot(window.id),
            .snapshot(window.id),
            .setSize(window.id, target.size), .setPosition(window.id, position), .frame(window.id),
        ])
    }

    @Test("a window going to a larger display is sized again once it has arrived")
    func sizeAgainAcrossDisplays() throws {
        let system = FakeWindowSystem(displays: [Displays.laptop(), Displays.external(at: CGPoint(x: 1440, y: 0))])
        let window = system.frontWindow(appKitFrame: CGRect(x: 100, y: 100, width: 700, height: 500))
        let (engine, _) = makeEngine(system)
        system.resetCalls()
        let report = engine.placeFrontWindow(.nextDisplay)
        // Left to right: the laptop, then the external display.
        let external = system.displayList[1].usableArea
        let expected = WindowLayoutGeometry.transposed(
            CGRect(x: 100, y: 100, width: 700, height: 500), from: system.displayList[0].usableArea, to: external
        )
        #expect(expected.width > 1440 * 0.8)
        #expect(report.outcome == .placed)
        #expect(system.appKitFrame(of: window) == expected)
        let sizes = system.calls.filter { if case .setSize = $0 { true } else { false } }
        #expect(sizes.count == 1, "the first size fits the laptop: one request is enough here")

        // Now a destination wider than the source display can hold.
        window.frame = system.arrangement.accessibilityRect(fromAppKit: CGRect(x: 0, y: 70, width: 1440, height: 805))
        system.resetCalls()
        #expect(engine.placeFrontWindow(.nextDisplay).outcome == .placed)
        #expect(system.appKitFrame(of: window) == external)
        let again = system.calls.filter { if case .setSize = $0 { true } else { false } }
        #expect(again.count == 2, "cut to the laptop's width first, then sized again on the external display")
    }

    @Test("a window already at its destination receives nothing")
    func alreadyThere() {
        let window = system.frontWindow(appKitFrame: CGRect(x: 0, y: 70, width: 720, height: 805))
        let (engine, _) = makeEngine(system)
        #expect(engine.placeFrontWindow(.leftHalf).outcome == .placed)
        #expect(system.writes(to: window).isEmpty)
        #expect(!engine.canUndo)
    }

    @Test("a minimum width is reported, and the window is settled against the edge instead of hanging off it")
    func minimumSize() {
        let window = system.frontWindow()
        window.minSize = CGSize(width: 900, height: 300)
        let (engine, _) = makeEngine(system)
        let report = engine.placeFrontWindow(.rightHalf)
        #expect(report.outcome == .constrained([.minimumWidth]))
        #expect(system.appKitFrame(of: window) == CGRect(x: 540, y: 70, width: 900, height: 805))
        #expect(usable.encloses(system.appKitFrame(of: window)))
        #expect(report.actionResult == .success(message: "The application keeps this window wider than the layout"))
    }

    @Test("a minimum height on a bottom layout keeps the window above the Dock")
    func minimumHeight() {
        let window = system.frontWindow()
        window.minSize = CGSize(width: 200, height: 600)
        let (engine, _) = makeEngine(system)
        #expect(engine.placeFrontWindow(.bottomRight).outcome == .constrained([.minimumHeight]))
        let frame = system.appKitFrame(of: window)
        #expect(frame.minY == 70 && frame.height == 600 && frame.maxX == 1440)
    }

    @Test("a maximum size is reported; the window stays at the layout's top-left corner")
    func maximumSize() {
        let window = system.frontWindow()
        window.maxSize = CGSize(width: 600, height: 500)
        let (engine, _) = makeEngine(system)
        #expect(engine.placeFrontWindow(.maximise).outcome == .constrained([.maximumWidth, .maximumHeight]))
        #expect(system.appKitFrame(of: window) == CGRect(x: 0, y: 375, width: 600, height: 500))
    }

    @Test("a window that sizes in steps is close, and reported as limited rather than placed")
    func sizeSteps() {
        let window = system.frontWindow()
        window.sizeStep = 17
        let (engine, _) = makeEngine(system)
        let outcome = engine.placeFrontWindow(.leftHalf).outcome
        #expect(outcome == .constrained([.maximumWidth, .maximumHeight]))
        #expect(system.appKitFrame(of: window).width == 714)
    }

    @Test("a window that cannot be resized is moved, keeps its size, and the report says why")
    func fixedSize() {
        let window = system.frontWindow(appKitFrame: CGRect(x: 300, y: 300, width: 480, height: 320))
        window.canResize = false
        let (engine, _) = makeEngine(system)
        let report = engine.placeFrontWindow(.topRight)
        #expect(report.outcome == .constrained([.fixedSize]))
        #expect(system.appKitFrame(of: window) == CGRect(x: 720, y: 555, width: 480, height: 320))
        #expect(!system.calls.contains { if case .setSize = $0 { true } else { false } })
    }

    @Test("a window that cannot be moved is left alone and reported")
    func notMovable() {
        let window = system.frontWindow()
        window.canMove = false
        let (engine, _) = makeEngine(system)
        let report = engine.placeFrontWindow(.leftHalf)
        #expect(report.outcome == .failed(.notMovable))
        #expect(system.writes(to: window).isEmpty)
        #expect(report.actionResult == .failed(message: "The application does not let this window be moved"))
    }

    @Test("an application that answers yes and does nothing is a failure, not a success")
    func ignoresRequests() {
        let window = system.frontWindow()
        window.ignoresRequests = true
        let before = window.frame
        let (engine, _) = makeEngine(system)
        #expect(engine.placeFrontWindow(.leftHalf).outcome == .failed(.refused))
        #expect(window.frame == before)
        #expect(!engine.canUndo)
    }

    @Test("an error on the size does not stop the move; a total refusal carries the system's code")
    func sizeError() {
        let window = system.frontWindow(appKitFrame: CGRect(x: 300, y: 300, width: 480, height: 320))
        window.sizeError = .failure(code: -25200)
        let (engine, _) = makeEngine(system)
        #expect(engine.placeFrontWindow(.topLeft).outcome == .constrained([.maximumWidth, .maximumHeight]))
        #expect(system.appKitFrame(of: window).origin == CGPoint(x: 0, y: 555))

        window.ignoresRequests = true
        #expect(engine.placeFrontWindow(.bottomRight).outcome == .failed(.system(code: -25200)))
    }

    @Test("an application that does not answer costs a bounded number of messages")
    func timeout() {
        let window = system.frontWindow()
        system.silent = [200]
        let (engine, _) = makeEngine(system)
        system.resetCalls()
        let report = engine.placeFrontWindow(.leftHalf)
        #expect(report.outcome == .failed(.notResponding))
        #expect(system.accessibilityCalls.count == 1, "the first unanswered message ends the attempt")
        #expect(system.writes(to: window).isEmpty)

        // It stops answering after the target was captured: one more message, then stop.
        system.silent = []
        guard case .success(let target) = engine.captureTarget() else {
            Issue.record("the target should be captured")
            return
        }
        system.silent = [200]
        system.resetCalls()
        #expect(engine.place(.layout(.rightHalf), on: target).outcome == .failed(.notResponding))
        #expect(system.accessibilityCalls.count == 1)
        #expect(report.actionResult == .failed(message: "The application did not answer"))
    }

    @Test("it stops answering in the middle: no further message is sent")
    func timeoutMidway() {
        let window = system.frontWindow()
        let (engine, _) = makeEngine(system)
        guard case .success(let target) = engine.captureTarget() else {
            Issue.record("the target should be captured")
            return
        }
        system.resetCalls()
        // The snapshot is answered, the next request is not.
        system.silentAfterCalls = 1
        let report = engine.place(.layout(.leftHalf), on: target)
        #expect(report.outcome == .failed(.notResponding))
        #expect(system.accessibilityCalls.count == 2, "snapshot, one unanswered request, nothing after")
        #expect(system.appKitFrame(of: window) == CGRect(x: 200, y: 200, width: 800, height: 500))
    }

    @Test("full-screen and minimised windows are not placeable, with the reason")
    func notPlaceable() {
        let window = system.frontWindow()
        let (engine, _) = makeEngine(system)
        window.isFullScreen = true
        var report = engine.placeFrontWindow(.leftHalf)
        #expect(report.outcome == .failed(.fullScreen))
        #expect(report.actionResult == .unavailable(reason: "The window is in full screen"))
        window.isFullScreen = false
        window.isMinimised = true
        report = engine.placeFrontWindow(.leftHalf)
        #expect(report.outcome == .failed(.minimised))
        window.isMinimised = false
        window.kind = .notPlaceable
        #expect(engine.placeFrontWindow(.leftHalf).outcome == .failed(.notAWindow))
        #expect(system.writes(to: window).isEmpty)

        // It became full screen between capture and placement.
        window.kind = .standard
        guard case .success(let target) = engine.captureTarget() else { return }
        window.isFullScreen = true
        #expect(engine.place(.layout(.leftHalf), on: target).outcome == .failed(.fullScreen))
        #expect(system.writes(to: window).isEmpty)
    }

    @Test("dialogs and floating panels are windows the user can place")
    func auxiliaryWindows() {
        let window = system.frontWindow()
        window.kind = .auxiliary
        let (engine, _) = makeEngine(system)
        #expect(engine.placeFrontWindow(.centre).outcome == .placed)
    }

    @Test("centre keeps the size; maximise is the usable area, never the whole display")
    func centreAndMaximise() {
        let window = system.frontWindow(appKitFrame: CGRect(x: 10, y: 80, width: 801, height: 500))
        let (engine, _) = makeEngine(system)
        #expect(engine.placeFrontWindow(.centre).outcome == .placed)
        #expect(system.appKitFrame(of: window).size == CGSize(width: 801, height: 500))
        #expect(abs(system.appKitFrame(of: window).midX - usable.midX) <= 1)
        #expect(engine.placeFrontWindow(.maximise).outcome == .placed)
        #expect(system.appKitFrame(of: window) == usable)
        #expect(!window.isFullScreen)
    }

    @Test("the gap setting is applied")
    func gap() {
        let window = system.frontWindow()
        let (engine, _) = makeEngine(system, gap: 10)
        #expect(engine.placeFrontWindow(.maximise).outcome == .placed)
        #expect(system.appKitFrame(of: window) == usable.insetBy(dx: 10, dy: 10))
    }

    @Test("never under the camera housing")
    func notch() {
        let system = FakeWindowSystem(displays: [Displays.notched()])
        var display = system.displayList[0]
        // Menu bar hidden: the system reports the whole height as visible.
        display.visibleFrame = display.frame
        system.displayList = [display]
        let window = system.frontWindow()
        let (engine, _) = makeEngine(system)
        for layout in [WindowLayout.maximise, .topHalf, .topLeft, .topRight, .leftHalf] {
            #expect(engine.placeFrontWindow(layout).outcome == .placed)
            #expect(system.appKitFrame(of: window).maxY <= 982 - 38)
            #expect(window.frame.minY >= 38, "Accessibility y is measured from the top of the display")
        }
    }

    @Test("with one display, moving to another display is unavailable and nothing moves")
    func noOtherDisplay() {
        let window = system.frontWindow()
        let (engine, _) = makeEngine(system)
        let report = engine.placeFrontWindow(.nextDisplay)
        #expect(report.outcome == .failed(.noOtherDisplay))
        #expect(report.actionResult == .unavailable(reason: "There is no other display"))
        #expect(system.writes(to: window).isEmpty)
    }

    @Test("next and previous display move across negative coordinates and back")
    func displayMoves() {
        let system = FakeWindowSystem(displays: [Displays.laptop(), Displays.external(at: CGPoint(x: -2560, y: 100))])
        let start = CGRect(x: 0, y: 70, width: 720, height: 805)
        let window = system.frontWindow(appKitFrame: start)
        let (engine, _) = makeEngine(system)
        // Reading order: the external display (left), then the laptop.
        #expect(engine.placeFrontWindow(.previousDisplay).outcome == .placed)
        let external = system.displayList[1].usableArea
        #expect(system.appKitFrame(of: window) == CGRect(x: -2560, y: external.minY, width: 1280, height: external.height))
        #expect(window.frame.minX == -2560)
        #expect(engine.placeFrontWindow(.nextDisplay).outcome == .placed)
        #expect(system.appKitFrame(of: window) == start)
    }
}

@MainActor
@Suite("Windows engine: the target")
struct WindowsEngineTargetTests {
    let system = FakeWindowSystem()

    @Test("without the permission nothing is asked of any application")
    func permissionMissing() {
        system.frontWindow()
        system.trusted = false
        let (engine, permissions) = makeEngine(system)
        let report = engine.placeFrontWindow(.leftHalf)
        #expect(report.outcome == .failed(.permissionMissing))
        #expect(!report.reachedWindow)
        #expect(report.actionResult == .permissionRequired(.accessibility))
        #expect(system.accessibilityCalls.isEmpty)
        #expect(permissions.requests.isEmpty, "the engine reads the permission, it never asks for it")
        #expect(engine.restoreFrontWindow().outcome == .failed(.permissionMissing))
        #expect(engine.undoLastPlacement().outcome == .failed(.permissionMissing))
        #expect(system.accessibilityCalls.isEmpty)
    }

    @Test("the permission is read at every action: granted later, it works; revoked later, it stops")
    func permissionChanges() {
        let window = system.frontWindow()
        system.trusted = false
        let (engine, _) = makeEngine(system)
        #expect(engine.placeFrontWindow(.leftHalf).outcome == .failed(.permissionMissing))
        system.trusted = true
        #expect(engine.placeFrontWindow(.leftHalf).outcome == .placed)
        system.trusted = false
        system.resetCalls()
        #expect(engine.placeFrontWindow(.rightHalf).outcome == .failed(.permissionMissing))
        #expect(system.accessibilityCalls.isEmpty)
        #expect(system.appKitFrame(of: window).minX == 0)
    }

    @Test("revoked between two messages: the attempt ends there and says so")
    func revokedMidway() {
        system.frontWindow()
        let (engine, _) = makeEngine(system)
        guard case .success(let target) = engine.captureTarget() else { return }
        system.resetCalls()
        // The engine's own check passes, then the first message is refused.
        system.revokeAfterCalls = 1
        let report = engine.place(.layout(.leftHalf), on: target)
        #expect(report.outcome == .failed(.permissionMissing))
        #expect(report.actionResult == .permissionRequired(.accessibility))
        #expect(system.accessibilityCalls.count == 2)
    }

    @Test("MONO in front: its own windows are never placed")
    func ownWindowInFront() {
        let own = system.addWindow(pid: system.ownPID, appKitFrame: CGRect(x: 100, y: 100, width: 600, height: 400))
        system.frontmostPID = system.ownPID
        let (engine, _) = makeEngine(system)
        let report = engine.placeFrontWindow(.leftHalf)
        #expect(report.outcome == .failed(.ownWindow))
        #expect(report.actionResult == .unavailable(reason: "MONO does not move its own windows"))
        #expect(system.accessibilityCalls.isEmpty)
        #expect(system.writes(to: own).isEmpty)
        #expect(engine.quickAvailability() == .unavailable(reason: "MONO does not move its own windows"))
    }

    @Test("a reference to one of MONO's windows is refused even if it reaches the engine")
    func ownWindowReference() {
        let own = system.addWindow(pid: system.ownPID, appKitFrame: CGRect(x: 100, y: 100, width: 600, height: 400))
        let (engine, _) = makeEngine(system)
        let forged = WindowTarget(
            window: own.ref,
            application: WindowApplication(pid: system.ownPID, bundleID: Fixture.monoBundleID),
            frame: CGRect(x: 100, y: 100, width: 600, height: 400)
        )
        #expect(engine.place(.layout(.maximise), on: forged).outcome == .failed(.ownWindow))
        #expect(system.accessibilityCalls.isEmpty)

        // A second copy of MONO (another process, same bundle identifier).
        system.launch(Fixture.monoBundleID, pid: 77)
        let twin = system.addWindow(pid: 77, appKitFrame: CGRect(x: 100, y: 100, width: 600, height: 400))
        let other = WindowTarget(
            window: twin.ref, application: WindowApplication(pid: 77, bundleID: Fixture.monoBundleID),
            frame: CGRect(x: 100, y: 100, width: 600, height: 400)
        )
        #expect(engine.place(.layout(.maximise), on: other).outcome == .failed(.ownWindow))
        #expect(system.writes.isEmpty)
    }

    @Test("nothing in front, a background application, or an application without a window: no window to place")
    func noTarget() {
        let (engine, _) = makeEngine(system)
        #expect(engine.placeFrontWindow(.leftHalf).outcome == .failed(.noWindow))
        #expect(engine.quickAvailability() == .unavailable(reason: "No window to place"))

        system.launch("com.example.agent", pid: 300, regular: false)
        system.frontmostPID = 300
        #expect(engine.placeFrontWindow(.leftHalf).outcome == .failed(.notRegularApplication))
        #expect(system.accessibilityCalls.isEmpty)

        system.launch(Fixture.editor, pid: 200)
        system.frontmostPID = 200
        let report = engine.placeFrontWindow(.leftHalf)
        #expect(report.outcome == .failed(.noWindow))
        #expect(report.actionResult == .unavailable(reason: "No window to place"))
        #expect(engine.quickAvailability() == .available, "availability does not message the application")
    }

    @Test("the window closed after it was chosen: nothing else is moved in its place")
    func vanished() {
        let chosen = system.frontWindow()
        let bystander = system.addWindow(pid: 200, appKitFrame: CGRect(x: 400, y: 300, width: 500, height: 300), focus: false)
        let (engine, _) = makeEngine(system)
        guard case .success(let target) = engine.captureTarget() else { return }
        #expect(target.window == chosen.ref)

        chosen.isClosed = true
        system.focused[200] = bystander.id
        let report = engine.place(.layout(.leftHalf), on: target)
        #expect(report.outcome == .failed(.windowClosed))
        #expect(report.actionResult == .failed(message: "The window was closed before it could be placed"))
        #expect(system.writes.isEmpty)
        #expect(system.appKitFrame(of: bystander) == CGRect(x: 400, y: 300, width: 500, height: 300))
    }

    @Test("the window closes while it is being placed: the attempt stops and reports it")
    func vanishedMidway() {
        let chosen = system.frontWindow()
        let (engine, _) = makeEngine(system)
        guard case .success(let target) = engine.captureTarget() else { return }
        system.resetCalls()
        system.closeAfterCalls = (chosen.id, 2)
        #expect(engine.place(.layout(.leftHalf), on: target).outcome == .failed(.windowClosed))
        #expect(system.accessibilityCalls.count == 3)
    }

    @Test("the application quit, or its process identifier now belongs to another application")
    func changedTarget() {
        system.frontWindow()
        let (engine, _) = makeEngine(system)
        guard case .success(let target) = engine.captureTarget() else { return }

        system.quit(pid: 200)
        #expect(engine.place(.layout(.leftHalf), on: target).outcome == .failed(.windowClosed))

        // The same pid, reused by a different application with a window of the same number.
        system.launch(Fixture.browser, pid: 200)
        let stranger = system.addWindow(pid: 200, appKitFrame: CGRect(x: 50, y: 90, width: 640, height: 480))
        let forged = WindowTarget(window: stranger.ref, application: target.application, frame: target.frame)
        system.resetCalls()
        let report = engine.place(.layout(.leftHalf), on: forged)
        #expect(report.outcome == .failed(.targetChanged))
        #expect(report.actionResult == .failed(message: "The window changed before it could be placed"))
        #expect(system.accessibilityCalls.isEmpty)
        #expect(system.appKitFrame(of: stranger) == CGRect(x: 50, y: 90, width: 640, height: 480))
    }

    @Test("the target is the window that was focused when it was captured, whatever comes to the front afterwards")
    func captureBeforeFocusMoves() {
        let chosen = system.frontWindow()
        let (engine, _) = makeEngine(system)
        guard case .success(let target) = engine.captureTarget() else { return }

        // Another application comes forward (a notification, a click).
        system.launch(Fixture.browser, pid: 400)
        let intruder = system.addWindow(pid: 400, appKitFrame: CGRect(x: 300, y: 200, width: 700, height: 500))
        system.frontmostPID = 400

        #expect(engine.place(.layout(.rightHalf), on: target).outcome == .placed)
        #expect(system.appKitFrame(of: chosen).minX == 720)
        #expect(system.writes(to: intruder).isEmpty)
    }

    @Test("a display disconnected between capture and placement: the window is placed on a display that exists")
    func displayDisconnected() {
        let system = FakeWindowSystem(displays: [Displays.laptop(), Displays.external(at: CGPoint(x: 1440, y: 0))])
        let onExternal = CGRect(x: 1600, y: 200, width: 900, height: 600)
        let window = system.frontWindow(appKitFrame: onExternal)
        let (engine, _) = makeEngine(system)
        guard case .success(let target) = engine.captureTarget() else { return }
        guard case .success(let previewed) = engine.previewFrame(for: .layout(.leftHalf), target: target) else { return }
        #expect(previewed.minX == 1440)

        // Unplugged: macOS brings the window back onto the remaining display.
        system.displayList = [Displays.laptop()]
        window.frame = system.arrangement.accessibilityRect(fromAppKit: CGRect(x: 300, y: 150, width: 900, height: 600))

        guard case .success(let refreshed) = engine.previewFrame(for: .layout(.leftHalf), target: target) else { return }
        #expect(system.displayList[0].usableArea.encloses(refreshed), "the stale capture is measured against the nearest remaining display")

        let report = engine.place(.layout(.leftHalf), on: target)
        #expect(report.outcome == .placed)
        #expect(system.appKitFrame(of: window) == CGRect(x: 0, y: 70, width: 720, height: 805))
        #expect(engine.place(.layout(.nextDisplay), on: target).outcome == .failed(.noOtherDisplay))
    }

    @Test("no display at all: nothing is sent")
    func noDisplay() {
        let window = system.frontWindow()
        let (engine, _) = makeEngine(system)
        guard case .success(let target) = engine.captureTarget() else { return }
        system.displayList = []
        #expect(engine.place(.layout(.leftHalf), on: target).outcome == .failed(.noDisplay))
        #expect(system.writes(to: window).isEmpty)
    }

    @Test("the preview computes a frame and never touches the window")
    func previewIsPure() {
        let window = system.frontWindow()
        let (engine, _) = makeEngine(system)
        guard case .success(let target) = engine.captureTarget() else { return }
        system.resetCalls()
        for layout in WindowLayout.allCases {
            _ = engine.previewFrame(for: .layout(layout), target: target)
        }
        #expect(system.calls.isEmpty)
        #expect(engine.previewFrame(for: .layout(.nextDisplay), target: target) == .failure(.noOtherDisplay))
        #expect(engine.previewFrame(for: .layout(.topRight), target: target) == .success(CGRect(x: 720, y: 473, width: 720, height: 402)))
        #expect(system.writes(to: window).isEmpty)
    }

    @Test("availability is cheap: no message to any application, and the permission is not re-read for every action listed")
    func availability() {
        system.frontWindow()
        let (engine, permissions) = makeEngine(system)
        for _ in 0..<40 { #expect(engine.quickAvailability() == .available) }
        #expect(system.accessibilityCalls.isEmpty)
        #expect(permissions.currentReads == 1)
        system.trusted = false
        // An action always reads the permission afresh, and refreshes what availability knows.
        #expect(engine.placeFrontWindow(.leftHalf).outcome == .failed(.permissionMissing))
        #expect(engine.quickAvailability() == .permissionRequired(.accessibility))
    }
}

@MainActor
@Suite("Windows engine: restore and undo")
struct WindowsEngineHistoryTests {
    let system = FakeWindowSystem()
    let start = CGRect(x: 200, y: 200, width: 800, height: 500)

    @Test("restore returns to the frame before the first placement, however many followed")
    func restore() {
        let window = system.frontWindow(appKitFrame: start)
        let (engine, _) = makeEngine(system)
        _ = engine.placeFrontWindow(.leftHalf)
        _ = engine.placeFrontWindow(.topRight)
        _ = engine.placeFrontWindow(.maximise)
        let report = engine.restoreFrontWindow()
        #expect(report.outcome == .placed)
        #expect(report.title == "Restore Previous Position")
        #expect(system.appKitFrame(of: window) == start)
        // Back to where it was before MONO: nothing left to restore.
        #expect(engine.restoreFrontWindow().outcome == .failed(.nothingToRestore))
        #expect(engine.restoreFrontWindow().actionResult == .unavailable(reason: "MONO has not moved this window"))
    }

    @Test("undo reverts the most recent change, step by step")
    func undo() {
        let window = system.frontWindow(appKitFrame: start)
        let (engine, _) = makeEngine(system)
        _ = engine.placeFrontWindow(.leftHalf)
        let leftHalf = system.appKitFrame(of: window)
        _ = engine.placeFrontWindow(.topRight)
        #expect(engine.undoLastPlacement().outcome == .placed)
        #expect(system.appKitFrame(of: window) == leftHalf)
        #expect(engine.undoLastPlacement().outcome == .placed)
        #expect(system.appKitFrame(of: window) == start)
        let empty = engine.undoLastPlacement()
        #expect(empty.outcome == .failed(.nothingToUndo))
        #expect(empty.actionResult == .unavailable(reason: "Nothing to undo"))
        #expect(!engine.canUndo)
    }

    @Test("undo reverts a restore too")
    func undoRestore() {
        let window = system.frontWindow(appKitFrame: start)
        let (engine, _) = makeEngine(system)
        _ = engine.placeFrontWindow(.rightHalf)
        let rightHalf = system.appKitFrame(of: window)
        _ = engine.restoreFrontWindow()
        #expect(system.appKitFrame(of: window) == start)
        #expect(engine.undoLastPlacement().outcome == .placed)
        #expect(system.appKitFrame(of: window) == rightHalf)
        // The restore was undone: the original position can be restored again.
        #expect(engine.restoreFrontWindow().outcome == .placed)
        #expect(system.appKitFrame(of: window) == start)
    }

    @Test("a window the user moved by hand since gets a new original position")
    func movedByHand() {
        let window = system.frontWindow(appKitFrame: start)
        let (engine, _) = makeEngine(system)
        _ = engine.placeFrontWindow(.leftHalf)
        let byHand = CGRect(x: 333, y: 222, width: 640, height: 480)
        window.frame = system.arrangement.accessibilityRect(fromAppKit: byHand)
        _ = engine.placeFrontWindow(.rightHalf)
        _ = engine.restoreFrontWindow()
        #expect(system.appKitFrame(of: window) == byHand)
    }

    @Test("undo acts on the window MONO changed last, not on whatever is in front")
    func undoTargetsTheChangedWindow() {
        let first = system.frontWindow(appKitFrame: start)
        let (engine, _) = makeEngine(system)
        _ = engine.placeFrontWindow(.leftHalf)
        system.launch(Fixture.browser, pid: 400)
        system.frontmostPID = 400
        let second = system.addWindow(pid: 400, appKitFrame: CGRect(x: 50, y: 100, width: 600, height: 400))
        #expect(engine.undoLastPlacement().outcome == .placed)
        #expect(system.appKitFrame(of: first) == start)
        #expect(system.writes(to: second).isEmpty)
    }

    @Test("a closed window is forgotten: undo skips it and nothing else moves")
    func closedWindow() {
        let window = system.frontWindow(appKitFrame: start)
        let other = system.addWindow(pid: 200, appKitFrame: CGRect(x: 50, y: 100, width: 600, height: 400), focus: false)
        let (engine, _) = makeEngine(system)
        _ = engine.placeFrontWindow(.leftHalf)
        #expect(engine.historyCounts.windows == 1)
        window.isClosed = true
        system.focused[200] = other.id
        system.resetCalls()
        #expect(engine.undoLastPlacement().outcome == .failed(.nothingToUndo))
        #expect(engine.historyCounts.windows == 0 && engine.historyCounts.undoGroups == 0)
        #expect(system.writes.isEmpty)
        #expect(engine.restoreFrontWindow().outcome == .failed(.nothingToRestore))
    }

    @Test("an application that quit takes its history with it")
    func quitApplication() {
        system.frontWindow(appKitFrame: start)
        let (engine, _) = makeEngine(system)
        _ = engine.placeFrontWindow(.leftHalf)
        system.quit(pid: 200)
        #expect(engine.undoLastPlacement().outcome == .failed(.nothingToUndo))
        #expect(engine.historyCounts.windows == 0)
    }

    @Test("the history is bounded")
    func bounded() {
        let (engine, _) = makeEngine(system)
        system.launch(Fixture.editor, pid: 200)
        system.frontmostPID = 200
        for index in 0..<(WindowHistory.maximumWindows + 20) {
            system.addWindow(pid: 200, appKitFrame: CGRect(x: 100 + CGFloat(index), y: 200, width: 500, height: 300))
            #expect(engine.placeFrontWindow(index.isMultiple(of: 2) ? .leftHalf : .rightHalf).outcome == .placed)
        }
        #expect(engine.historyCounts.windows <= WindowHistory.maximumWindows)
        #expect(engine.historyCounts.undoGroups <= WindowHistory.maximumUndoGroups)
    }

    @Test("a restore to a display that is gone brings the window onto one that exists")
    func restoreAfterDisconnect() {
        let system = FakeWindowSystem(displays: [Displays.laptop(), Displays.external(at: CGPoint(x: 1440, y: 0))])
        let window = system.frontWindow(appKitFrame: CGRect(x: 2000, y: 300, width: 900, height: 600))
        let (engine, _) = makeEngine(system)
        _ = engine.placeFrontWindow(.previousDisplay)
        #expect(system.displayList[0].frame.intersects(system.appKitFrame(of: window)))
        system.displayList = [Displays.laptop()]
        #expect(engine.restoreFrontWindow().outcome.isPlacedOrConstrained)
        #expect(system.displayList[0].usableArea.encloses(system.appKitFrame(of: window)))
    }

    @Test("reset forgets everything")
    func reset() {
        system.frontWindow(appKitFrame: start)
        let (engine, _) = makeEngine(system)
        _ = engine.placeFrontWindow(.leftHalf)
        engine.reset()
        #expect(engine.historyCounts.windows == 0 && !engine.canUndo)
    }

    @Test("timings are recorded for placements and for refusals")
    func diagnostics() {
        system.frontWindow(appKitFrame: start)
        var tick: TimeInterval = 0
        let engine = WindowsEngine(system: system, permissions: FakePermissions(system: system), now: {
            tick += 0.004
            return tick
        })
        _ = engine.placeFrontWindow(.leftHalf)
        _ = engine.placeFrontWindow(.rightHalf)
        #expect(engine.diagnostics.placements == 2)
        #expect((engine.diagnostics.lastDuration ?? 0) > 0)
        #expect(engine.diagnostics.meanDuration != nil)
        #expect(engine.diagnostics.longestDuration >= engine.diagnostics.lastDuration ?? 0)
        system.trusted = false
        _ = engine.placeFrontWindow(.leftHalf)
        #expect(engine.diagnostics.refusals == 1)
        #expect(engine.diagnostics.lastRefusalDuration != nil)
        #expect(engine.diagnostics.placements == 2)
    }
}

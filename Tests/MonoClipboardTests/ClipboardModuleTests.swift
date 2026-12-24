// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import Testing
@testable import MonoClipboard

@MainActor
final class Counter {
    var value = 0
}

@MainActor
@Suite("Pasteboard monitor")
struct ClipboardMonitorTests {
    let pasteboard = FakePasteboard()
    let scheduler = ManualScheduler()

    @Test("a tick reports a change once, and only when the count moved")
    func detectsChanges() {
        let monitor = ClipboardMonitor(pasteboard: pasteboard, scheduler: scheduler, secondsSinceUserInput: { 0 })
        let changes = Counter()
        monitor.onChange = { changes.value += 1 }
        monitor.start(adoptCurrentContent: true)

        scheduler.tick()
        #expect(changes.value == 0)
        pasteboard.copy("a")
        scheduler.tick()
        scheduler.tick()
        #expect(changes.value == 1)
        #expect(monitor.tickCount == 3)
    }

    @Test("content already on the pasteboard at start is adopted, not reported")
    func adoptsAtStart() {
        pasteboard.copy("copied before MONO was listening")
        let monitor = ClipboardMonitor(pasteboard: pasteboard, scheduler: scheduler, secondsSinceUserInput: { 0 })
        let changes = Counter()
        monitor.onChange = { changes.value += 1 }
        pasteboard.copy("copied between creation and start")
        monitor.start(adoptCurrentContent: true)
        scheduler.tick()
        #expect(changes.value == 0)
    }

    @Test("the poll is fast while the user is active and slows down when idle")
    func adaptiveCadence() {
        let idle = Counter()
        let monitor = ClipboardMonitor(pasteboard: pasteboard, scheduler: scheduler, secondsSinceUserInput: { TimeInterval(idle.value) })
        monitor.start(adoptCurrentContent: true)
        #expect(scheduler.activeRepeating.map(\.interval) == [0.5])
        #expect(scheduler.activeRepeating.first?.leeway == 0.1)

        idle.value = 61
        scheduler.tick()
        #expect(scheduler.activeRepeating.map(\.interval) == [3.0])
        #expect(scheduler.activeRepeating.first?.leeway == 1.0)
        #expect(monitor.currentInterval == 3.0)

        idle.value = 2
        scheduler.tick()
        #expect(scheduler.activeRepeating.map(\.interval) == [0.5])
        // Never more than one live timer.
        #expect(scheduler.active.count == 1)
    }

    @Test("stopping cancels the timer; a late tick does nothing")
    func stop() {
        let monitor = ClipboardMonitor(pasteboard: pasteboard, scheduler: scheduler, secondsSinceUserInput: { 0 })
        let changes = Counter()
        monitor.onChange = { changes.value += 1 }
        monitor.start(adoptCurrentContent: true)
        let timer = scheduler.activeRepeating[0]
        monitor.stop()
        #expect(scheduler.active.isEmpty)
        #expect(!monitor.isRunning)
        #expect(monitor.currentInterval == nil)
        pasteboard.copy("after stop")
        timer.handler()
        #expect(changes.value == 0)
    }

    @Test("the dispatch-based timer fires on the main actor and stops when cancelled")
    func dispatchScheduler() async throws {
        let scheduler = DispatchClipboardScheduler()
        let fired = Counter()
        let timer = scheduler.schedule(every: 0.02, leeway: 0.001, repeats: true) { fired.value += 1 }
        // Adapted twice in iteration 03 (QA3-26). A fixed 150 ms wait failed
        // when other builds kept the machine busy; so did a ten-second
        // deadline, at a load average of 35: another test held the main
        // thread for longer than that, the timer's missed firings were
        // delivered as one, and the deadline had passed at the first look.
        // The wait is now counted in turns of the main actor, each of which
        // lets the timer fire, not in seconds.
        var turns = 0
        while fired.value < 2, turns < 1_000 {
            try await Task.sleep(for: .milliseconds(20))
            turns += 1
        }
        #expect(fired.value >= 2)
        timer.cancel()
        let atCancel = fired.value
        try await Task.sleep(for: .milliseconds(100))
        #expect(fired.value == atCancel)
    }
}

@MainActor
@Suite("Clipboard module")
struct ClipboardModuleTests {
    let harness = ClipboardHarness()

    // MARK: Capture

    @Test("a copy is stored, published as an event and offered to the Island")
    func capture() async throws {
        try await harness.start()
        await harness.userCopies("Lunch at 12:30 with Aïcha")

        let items = await harness.items()
        #expect(items.map(\.preview) == ["Lunch at 12:30 with Aïcha"])
        #expect(items.first?.sourceName == "Editor")
        #expect(harness.captureEvents == [ClipboardDidCaptureEvent(itemID: items[0].id, kind: .text)])
        #expect(harness.handle.itemCount == 1)
        #expect(harness.handle.latest?.kind == .text)

        let activity = try #require(harness.activities.current)
        #expect(activity.kind == .clipboard)
        #expect(activity.source == .clipboard)
        #expect(activity.priority == .low)
        #expect(activity.coalescingKey == "clipboard.copy")
        #expect(activity.title == "Copied")
        #expect(activity.symbolName == ClipboardContentKind.text.symbolName)
        await harness.stop()
    }

    @Test("events and activities never carry the copied content")
    func noContentLeaves() async throws {
        try await harness.start()
        await harness.userCopies("UNIQUECONTENT-8842 should stay in the store")
        await harness.userCopies("#12AB34")

        #expect(harness.colorEvents == [ClipboardDidDetectColorEvent(hex: "#12AB34")])
        var published = harness.captureEvents.map { String(describing: $0) }
        published += [harness.activities.current].compactMap { $0 }.map { String(describing: $0) }
        published += harness.activities.pending.map { String(describing: $0) }
        #expect(!published.joined().contains("UNIQUECONTENT"))
        // By default the facade gives kind and time only.
        #expect(harness.handle.latest?.preview == nil)
        await harness.stop()
    }

    @Test("each kind gets its own symbol; a new copy replaces the previous activity")
    func activityPerKind() async throws {
        try await harness.start()
        await harness.userCopies("plain")
        let first = try #require(harness.activities.current)
        await harness.userCopies("https://example.com/a")
        let second = try #require(harness.activities.current)
        #expect(second.id != first.id)
        #expect(second.symbolName == "link")
        #expect(harness.activities.pending.isEmpty)
        await harness.stop()
    }

    @Test("with Island feedback off, the copy is stored but no activity is submitted")
    func feedbackOff() async throws {
        harness.settings.showsIslandFeedback = false
        try await harness.start()
        await harness.userCopies("quiet")
        #expect(harness.handle.itemCount == 1)
        #expect(harness.activities.current == nil)
        #expect(harness.captureEvents.count == 1)
        await harness.stop()
    }

    @Test("what was on the pasteboard before the module started is not captured")
    func contentBeforeStartIsIgnored() async throws {
        harness.pasteboard.copy("copied before Clipboard was switched on")
        try await harness.start()
        await harness.tick()
        #expect(harness.handle.itemCount == 0)
        await harness.stop()
    }

    @Test("copying the same thing again moves it to the top")
    func deduplication() async throws {
        try await harness.start()
        await harness.userCopies("one")
        await harness.userCopies("two")
        await harness.userCopies("one")
        #expect(await harness.items().map(\.preview) == ["one", "two"])
        #expect(harness.handle.itemCount == 2)
        #expect(harness.captureEvents.count == 3)
        #expect(harness.captureEvents[0].itemID == harness.captureEvents[2].itemID)
        await harness.stop()
    }

    @Test("re-using an item writes it to the pasteboard and is not captured again")
    func noCaptureLoop() async throws {
        try await harness.start()
        await harness.userCopies("first")
        await harness.userCopies("second")
        let first = try #require(await harness.items().last)
        let eventsBefore = harness.captureEvents.count

        harness.now.addTimeInterval(5)
        #expect(await harness.handle.copy(first))
        #expect(harness.pasteboard.writes.last == ClipboardContent(kind: .text, body: .text("first")))
        #expect(harness.pasteboard.types().contains(PasteboardTypeName.monoOwnWrite))

        await harness.tick()
        await harness.tick()
        #expect(harness.captureEvents.count == eventsBefore)
        #expect(harness.handle.itemCount == 2)
        // It moved to the top because it was used.
        #expect(await harness.items().map(\.preview) == ["first", "second"])
        #expect(harness.module?.service?.skipCounts[.ownWrite] == nil)
        await harness.stop()
    }

    @Test("MONO's marker alone prevents the loop, even if the change count was not adopted")
    func markerPreventsLoop() async throws {
        try await harness.start()
        // As after a relaunch: the pasteboard still holds something MONO wrote.
        harness.pasteboard.write(ClipboardContent(kind: .text, body: .text("written by MONO earlier")))
        await harness.tick()
        #expect(harness.handle.itemCount == 0)
        #expect(harness.module?.service?.skipCounts[.ownWrite] == 1)
        await harness.stop()
    }

    // MARK: Privacy

    @Test("concealed, transient and auto-generated copies are not stored and publish nothing", arguments: [
        PasteboardTypeName.concealed, PasteboardTypeName.transient, PasteboardTypeName.autoGenerated,
    ])
    func markers(marker: String) async throws {
        try await harness.start()
        await harness.userCopies("hunter2", markers: [marker])
        #expect(harness.handle.itemCount == 0)
        #expect(harness.captureEvents.isEmpty)
        #expect(harness.activities.current == nil)
        #expect(!harness.directory.containsBytes("hunter2"))
        await harness.stop()
    }

    @Test("password managers are excluded by default; the list is live")
    func excludedApps() async throws {
        try await harness.start()
        harness.frontmost = ClipboardSourceApp(bundleID: "com.1password.1password", name: "1Password")
        await harness.userCopies("from a password manager")
        #expect(harness.handle.itemCount == 0)
        #expect(harness.module?.service?.skipCounts[.excludedApp] == 1)

        harness.frontmost = ClipboardSourceApp(bundleID: "com.example.bank", name: "Bank")
        await harness.userCopies("allowed for now")
        #expect(harness.handle.itemCount == 1)

        harness.settings.addExcludedApp("com.example.bank")
        await harness.userCopies("excluded from now on")
        #expect(harness.handle.itemCount == 1)

        harness.settings.removeExcludedApp("com.example.bank")
        await harness.userCopies("allowed again")
        #expect(harness.handle.itemCount == 2)
        await harness.stop()
    }

    @Test("likely secrets are not stored at all")
    func sensitiveContent() async throws {
        try await harness.start()
        await harness.userCopies("5555 5555 5555 4444")
        await harness.userCopies("-----BEGIN OPENSSH PRIVATE KEY-----\nSECRETKEYBODY\n-----END OPENSSH PRIVATE KEY-----")
        #expect(harness.handle.itemCount == 0)
        #expect(harness.captureEvents.isEmpty)
        #expect(!harness.directory.containsBytes("SECRETKEYBODY"))
        #expect(!harness.directory.containsBytes("5555 5555"))

        harness.settings.filtersSensitiveContent = false
        await harness.userCopies("4242 4242 4242 4242")
        #expect(harness.handle.itemCount == 1)
        await harness.stop()
    }

    @Test("kinds switched off are not captured")
    func kindsOff() async throws {
        harness.settings.capturesLinks = false
        harness.settings.capturesImages = false
        try await harness.start()
        await harness.userCopies("https://example.com")
        harness.pasteboard.put([PasteboardTypeName.png: TestImage.data()])
        await harness.tick()
        await harness.userCopies("text still works")
        #expect(await harness.items().map(\.kind) == [.text])
        await harness.stop()
    }

    @Test("images are stored as files with a thumbnail; oversized ones are skipped")
    func images() async throws {
        try await harness.start()
        harness.pasteboard.put([PasteboardTypeName.png: TestImage.data(width: 120, height: 80)])
        await harness.tick()
        let item = try #require(await harness.items().first)
        #expect(item.kind == .image)
        #expect(item.pixelWidth == 120)
        #expect(harness.directory.fileNames(in: "Clipboard/blobs").count == 2)
        #expect(harness.captureEvents.last?.kind == .image)

        harness.settings.maxImageMegabytes = 1
        harness.pasteboard.put([PasteboardTypeName.png: Data(repeating: 7, count: 2 * 1024 * 1024)])
        await harness.tick()
        #expect(harness.handle.itemCount == 1)
        #expect(harness.module?.service?.skipCounts[.tooLarge] == 1)
        await harness.stop()
    }

    @Test("when macOS refuses pasteboard reads, nothing is read and the facade says why")
    func accessDenied() async throws {
        try await harness.start()
        harness.pasteboard.access = .denied
        await harness.userCopies("not readable")
        #expect(harness.handle.itemCount == 0)
        #expect(harness.handle.availability == .deniedBySystem)
        #expect(harness.pasteboard.contentReads == 0)

        harness.pasteboard.access = .allowed
        await harness.userCopies("readable again")
        #expect(harness.handle.availability == .available)
        #expect(harness.handle.itemCount == 1)
        await harness.stop()
    }

    // MARK: Pause

    @Test("pausing stops the monitor at once; what is copied meanwhile is never captured")
    func pause() async throws {
        try await harness.start()
        #expect(harness.scheduler.activeRepeating.count == 1)

        harness.handle.setPaused(true)
        #expect(harness.scheduler.active.isEmpty)
        #expect(harness.handle.isPaused)
        #expect(harness.settings.isPaused)
        harness.pasteboard.copy("copied during the pause")

        harness.handle.setPaused(false)
        #expect(harness.scheduler.activeRepeating.count == 1)
        await harness.tick()
        #expect(harness.handle.itemCount == 0)

        await harness.userCopies("copied after the pause")
        #expect(harness.handle.itemCount == 1)
        await harness.stop()
    }

    @Test("a timed pause resumes by itself")
    func autoResume() async throws {
        try await harness.start()
        harness.handle.setPaused(true, for: 300)
        #expect(harness.scheduler.activeRepeating.isEmpty)
        #expect(harness.scheduler.activeOneShot.map(\.interval) == [300])
        #expect(harness.handle.pausedUntil == harness.now.addingTimeInterval(300))

        harness.now.addTimeInterval(300)
        harness.scheduler.fireOneShots()
        #expect(!harness.handle.isPaused)
        #expect(harness.handle.pausedUntil == nil)
        #expect(!harness.settings.isPaused)
        #expect(harness.scheduler.activeRepeating.count == 1)
        #expect(harness.scheduler.activeOneShot.isEmpty)
        await harness.stop()
    }

    @Test("the toggle action uses the configured auto-resume delay")
    func togglePauseAction() async throws {
        harness.settings.autoResumeMinutes = 15
        try await harness.start()
        #expect(await harness.actions.run(ClipboardModule.ActionID.togglePause) == .success(message: "Clipboard capture paused"))
        #expect(harness.handle.isPaused)
        #expect(harness.scheduler.activeOneShot.map(\.interval) == [900])
        #expect(await harness.actions.run(ClipboardModule.ActionID.togglePause) == .success(message: "Clipboard capture resumed"))
        #expect(!harness.handle.isPaused)
        #expect(harness.scheduler.activeOneShot.isEmpty)
        await harness.stop()
    }

    @Test("a pause survives a restart; a timed pause that ended while MONO was off is lifted")
    func pauseAcrossRestart() async throws {
        try await harness.start()
        harness.handle.setPaused(true)
        await harness.stop()
        #expect(harness.handle.isPaused)

        try await harness.start()
        #expect(harness.scheduler.active.isEmpty)
        harness.handle.setPaused(true, for: 60)
        await harness.stop()

        harness.now.addTimeInterval(3600)
        try await harness.start()
        #expect(!harness.handle.isPaused)
        #expect(harness.scheduler.activeRepeating.count == 1)
        await harness.stop()
    }

    @Test("pausing from the settings object alone is picked up by the running module")
    func pauseFromSettings() async throws {
        try await harness.start()
        harness.settings.isPaused = true
        // Observation delivers on the next turn of the main actor.
        for _ in 0..<20 where !harness.scheduler.active.isEmpty { await Task.yield() }
        #expect(harness.scheduler.active.isEmpty)
        #expect(harness.handle.isPaused)
        await harness.stop()
    }

    // MARK: Lifecycle

    @Test("stop leaves no timer, no shortcut, no action and no service")
    func stopReleasesEverything() async throws {
        try await harness.start()
        #expect(harness.handle.isRunning)
        #expect(harness.shortcuts.registered[.showClipboardHistory]?.defaultCombo == KeyCombo(keyCode: 9, modifiers: [.control, .option]))
        #expect(harness.shortcuts.registered[.showClipboardHistory]?.owner == .clipboard)
        // Iteration 03 added `clipboard.pause` and `clipboard.resume`.
        #expect(Set(harness.actions.actions.map(\.id)) == [
            "clipboard.showHistory", "clipboard.togglePause", "clipboard.pause", "clipboard.resume", "clipboard.clear",
        ])
        #expect(harness.actions.actions.allSatisfy { $0.owner == .clipboard })
        harness.handle.setPaused(true, for: 600)
        harness.handle.showPanel()

        let service = try #require(harness.module?.service)
        await harness.stop()

        #expect(harness.scheduler.active.isEmpty)
        #expect(!service.hasLiveTimer)
        #expect(!service.monitor.isRunning)
        #expect(harness.shortcuts.registered.isEmpty)
        #expect(harness.actions.actions.isEmpty)
        #expect(!harness.actions.perform("clipboard.showHistory"))
        #expect(!harness.handle.isRunning)
        #expect(harness.panels.allSatisfy { !$0.isVisible })
        #expect(harness.scope.activeCount == 0)

        // A copy made after stop reaches nothing.
        harness.pasteboard.copy("after stop")
        harness.scheduler.tick()
        await service.drain()
        #expect(harness.captureEvents.isEmpty)
        #expect(!harness.directory.containsBytes("after stop"))
    }

    @Test("cancelling the scope alone also stops the monitor")
    func scopeStopsMonitor() async throws {
        try await harness.start()
        harness.scope.cancelAll()
        #expect(harness.scheduler.active.isEmpty)
        #expect(!harness.handle.isRunning)
        await harness.stop()
    }

    @Test("suspend stops the monitor and resume restarts it; a copy made just before sleep is still captured")
    func suspendAndResume() async throws {
        try await harness.start()
        harness.handle.setPaused(true, for: 600)
        harness.handle.setPaused(false)
        harness.pasteboard.copy("copied right before sleep")

        await harness.module?.suspend()
        #expect(harness.scheduler.active.isEmpty)
        #expect(harness.module?.service?.hasLiveTimer == false)
        harness.scheduler.tick()
        await harness.drain()
        #expect(harness.handle.itemCount == 0)

        await harness.module?.resume()
        #expect(harness.scheduler.activeRepeating.count == 1)
        await harness.tick()
        #expect(harness.handle.itemCount == 1)
        await harness.stop()
    }

    @Test("a timed pause that ends during sleep is lifted on wake")
    func timedPauseAcrossSleep() async throws {
        try await harness.start()
        harness.handle.setPaused(true, for: 120)
        await harness.module?.suspend()
        #expect(harness.scheduler.active.isEmpty)
        harness.now.addTimeInterval(600)
        await harness.module?.resume()
        #expect(!harness.handle.isPaused)
        #expect(harness.scheduler.activeRepeating.count == 1)
        await harness.stop()
    }

    @Test("when the database cannot be opened the module fails to start cleanly")
    func failedStart() async throws {
        // A folder sits where the database file should be.
        try FileManager.default.createDirectory(
            at: harness.storageURL.appendingPathComponent("clipboard.sqlite"), withIntermediateDirectories: true
        )
        let manager = ModuleManager(
            preferences: harness.preferences, permissions: FakePermissions(), shortcuts: harness.shortcuts,
            events: harness.events, activities: harness.activities, actions: harness.actions
        )
        let descriptor = ModuleDescriptor(
            id: .clipboard, title: "Clipboard", summary: "", symbolName: "doc.on.clipboard", availability: .available
        )
        let harness = harness
        manager.register(descriptor) { harness.makeModule() }
        await manager.setEnabled(.clipboard, true)

        guard case .failed(let message) = manager.state(of: .clipboard) else {
            Issue.record("expected the module to fail, got \(manager.state(of: .clipboard))")
            return
        }
        #expect(!message.isEmpty)
        #expect(!manager.hasLiveInstance(.clipboard))
        #expect(!harness.handle.isRunning)
        #expect(harness.scheduler.active.isEmpty)
        #expect(harness.shortcuts.registered.isEmpty)
        #expect(harness.actions.actions.isEmpty)
    }

    @Test("through the module manager: enable starts the monitor, disable stops it, sleep suspends it")
    func managerLifecycle() async throws {
        let manager = ModuleManager(
            preferences: harness.preferences, permissions: FakePermissions(), shortcuts: harness.shortcuts,
            events: harness.events, activities: harness.activities, actions: harness.actions
        )
        let descriptor = ModuleDescriptor(
            id: .clipboard, title: "Clipboard", summary: "", symbolName: "doc.on.clipboard", availability: .available
        )
        let harness = harness
        manager.register(descriptor) { harness.makeModule() }
        #expect(harness.scheduler.timers.isEmpty)

        await manager.setEnabled(.clipboard, true)
        #expect(manager.state(of: .clipboard) == .running)
        #expect(harness.scheduler.activeRepeating.count == 1)
        #expect(harness.shortcuts.registered[.showClipboardHistory] != nil)

        await manager.suspendAll()
        #expect(manager.state(of: .clipboard) == .suspended)
        #expect(harness.scheduler.active.isEmpty)
        await manager.resumeAll()
        #expect(harness.scheduler.activeRepeating.count == 1)

        await manager.setEnabled(.clipboard, false)
        #expect(manager.state(of: .clipboard) == .disabled)
        #expect(harness.scheduler.active.isEmpty)
        #expect(harness.shortcuts.registered.isEmpty)
        #expect(harness.actions.actions.isEmpty)
        #expect(!harness.handle.isRunning)
    }

    // MARK: Retention

    @Test("retention is applied after each capture and when the limit changes")
    func retention() async throws {
        harness.settings.maxItems = 3
        try await harness.start()
        for index in 1...5 { await harness.userCopies("item \(index)") }
        #expect(await harness.items().map(\.preview) == ["item 5", "item 4", "item 3"])

        let favourite = try #require(await harness.items().last)
        await harness.handle.setFavourite(favourite, true)
        for index in 6...9 { await harness.userCopies("item \(index)") }
        #expect(await harness.items().map(\.preview) == ["item 9", "item 8", "item 7", "item 3"])

        harness.settings.maxItems = 1
        for _ in 0..<50 where harness.handle.itemCount != 2 {
            await Task.yield()
            await harness.drain()
        }
        #expect(await harness.items().map(\.preview) == ["item 9", "item 3"])
        await harness.stop()
    }

    @Test("items older than the maximum age disappear at the next start")
    func retentionByAgeAtStart() async throws {
        harness.settings.maxAgeDays = 7
        try await harness.start()
        await harness.userCopies("AGEDMARKER from last week")
        await harness.stop()
        #expect(harness.directory.containsBytes("AGEDMARKER"))

        harness.now.addTimeInterval(8 * 86_400)
        try await harness.start()
        #expect(harness.handle.itemCount == 0)
        #expect(!harness.directory.containsBytes("AGEDMARKER"))
        await harness.stop()
    }

    // MARK: Facade

    @Test("the facade serves recent items, favourites, deletion and clearing")
    func facade() async throws {
        try await harness.start()
        for index in 1...12 { await harness.userCopies("entry \(index)") }
        #expect(harness.handle.itemCount == 12)
        #expect(harness.handle.recent.count == 10)
        #expect(await harness.handle.recentItems(limit: 3).map(\.preview) == ["entry 12", "entry 11", "entry 10"])
        #expect(await harness.handle.recentItems(limit: 12).count == 12)

        let latest = try #require(harness.handle.recent.first)
        let revision = harness.handle.revision
        await harness.handle.setFavourite(latest, true)
        #expect(harness.handle.recent.first?.isFavourite == true)
        #expect(harness.handle.revision > revision)

        await harness.handle.delete(latest)
        #expect(harness.handle.itemCount == 11)
        #expect(harness.handle.latest?.itemID != latest.id)
        #expect(!harness.directory.containsBytes("entry 12"))

        await harness.handle.clear()
        #expect(harness.handle.itemCount == 0)
        #expect(harness.handle.latest == nil)
        #expect(harness.handle.recent.isEmpty)
        #expect(!harness.directory.containsBytes("entry "))
        await harness.stop()
    }

    @Test("the latest-item summary shows text only when the user allowed previews")
    func latestSummaryPrivacy() async throws {
        try await harness.start()
        await harness.userCopies("Quarterly numbers: do not share")
        #expect(harness.handle.latest?.kind == .text)
        #expect(harness.handle.latest?.date == harness.now)
        #expect(harness.handle.latest?.preview == nil)

        harness.settings.showsPreviewOnIsland = true
        for _ in 0..<50 where harness.handle.latest?.preview == nil {
            await Task.yield()
            await harness.drain()
        }
        #expect(harness.handle.latest?.preview == "Quarterly numbers: do not share")

        harness.pasteboard.put([PasteboardTypeName.png: TestImage.data()])
        await harness.tick()
        #expect(harness.handle.latest?.kind == .image)
        #expect(harness.handle.latest?.preview == nil)
        await harness.stop()
    }

    @Test("clearing works while the module is off: the folder is removed")
    func clearWhileStopped() async throws {
        try await harness.start()
        await harness.userCopies("OFFLINEMARKER left on disk")
        await harness.stop()
        #expect(harness.directory.containsBytes("OFFLINEMARKER"))
        #expect(await harness.handle.storageByteCount() > 0)

        // A file MONO did not create sits next to the history folder.
        let bystander = harness.directory.url.appendingPathComponent("unrelated.txt")
        try Data("BYSTANDER".utf8).write(to: bystander)

        await harness.handle.clear()
        #expect(!FileManager.default.fileExists(atPath: harness.storageURL.path))
        #expect(await harness.handle.storageByteCount() == 0)
        #expect(!harness.directory.containsBytes("OFFLINEMARKER"))
        #expect(FileManager.default.fileExists(atPath: bystander.path))

        // And the module starts again on an empty history.
        try await harness.start()
        #expect(harness.handle.itemCount == 0)
        await harness.stop()
    }

    @Test("the clear action asks first and respects the answer")
    func clearAction() async throws {
        try await harness.start()
        await harness.userCopies("keep or clear")

        // Awaited since iteration 03: the action says whether it erased.
        harness.confirmClearAnswer = false
        #expect(await harness.actions.run(ClipboardModule.ActionID.clear) == .cancelled)
        #expect(harness.confirmClearCount == 1)
        #expect(harness.handle.itemCount == 1)

        harness.confirmClearAnswer = true
        #expect(await harness.actions.run(ClipboardModule.ActionID.clear).isSuccess)
        #expect(harness.handle.itemCount == 0)
        await harness.stop()
    }

    @Test("the shortcut toggles the panel; the show action opens it")
    func panelCommands() async throws {
        try await harness.start()
        let shortcut = try #require(harness.shortcuts.handlers[.showClipboardHistory])
        shortcut()
        #expect(harness.panels.count == 1)
        #expect(harness.handle.isPanelVisible)
        shortcut()
        #expect(!harness.handle.isPanelVisible)
        // Awaited since iteration 03: an action answers with a result.
        #expect(await harness.actions.run(ClipboardModule.ActionID.showHistory) == .success())
        #expect(harness.handle.isPanelVisible)
        #expect(harness.panels.count == 1)
        #expect(harness.panels[0].showCount == 2)
        await harness.stop()
    }

    @Test("choosing an item in the panel copies it and closes the panel")
    func panelActivation() async throws {
        try await harness.start()
        await harness.userCopies("alpha")
        await harness.userCopies("beta")
        harness.handle.showPanel()
        let model = harness.panels[0].model
        await model.waitForLoad()
        #expect(model.items.map(\.preview) == ["beta", "alpha"])

        model.handle(.moveDown)
        model.handle(.activate)
        for _ in 0..<50 where harness.handle.isPanelVisible {
            await Task.yield()
            await harness.drain()
        }
        #expect(!harness.handle.isPanelVisible)
        #expect(harness.pasteboard.writes.last?.body == .text("alpha"))
        await harness.tick()
        #expect(harness.handle.itemCount == 2)
        await harness.stop()
    }
}

@MainActor
@Suite("Clipboard settings")
struct ClipboardSettingsTests {
    @Test("defaults are privacy-first")
    func defaults() {
        let settings = ClipboardSettings(store: InMemoryPreferences())
        #expect(!settings.isPaused)
        #expect(settings.filtersSensitiveContent)
        #expect(!settings.showsPreviewOnIsland)
        #expect(settings.showsIslandFeedback)
        #expect(settings.maxItems == 500)
        #expect(settings.maxAgeDays == 30)
        #expect(settings.excludedBundleIDs.contains("com.1password.1password"))
        #expect(settings.excludedBundleIDs.contains("com.apple.Passwords"))
        #expect(settings.capturePolicy.enabledKinds == Set(ClipboardContentKind.allCases))
        #expect(settings.retentionPolicy == ClipboardRetentionPolicy(maxItems: 500, maxAge: 30 * 86_400, maxTotalBytes: 250 * 1024 * 1024))
    }

    @Test("every setting persists and is read back by a new instance")
    func persistence() {
        let store = InMemoryPreferences()
        let first = ClipboardSettings(store: store)
        first.isPaused = true
        first.pauseResumeDate = Date(timeIntervalSince1970: 1_900_000_000)
        first.autoResumeMinutes = 60
        first.capturesText = false
        first.capturesLinks = false
        first.capturesImages = false
        first.capturesFiles = false
        first.detectsColors = false
        first.keepsRichText = false
        first.filtersSensitiveContent = false
        first.maxItems = 1000
        first.maxAgeDays = 0
        first.maxImageMegabytes = 20
        first.maxTextKilobytes = 64
        first.maxTotalMegabytes = 100
        first.showsIslandFeedback = false
        first.showsPreviewOnIsland = true
        first.addExcludedApp("com.example.bank")
        first.removeExcludedApp("com.bitwarden.desktop")

        let second = ClipboardSettings(store: store)
        #expect(second.isPaused)
        #expect(second.pauseResumeDate == Date(timeIntervalSince1970: 1_900_000_000))
        #expect(second.autoResumeMinutes == 60)
        #expect(second.capturePolicy.enabledKinds.isEmpty)
        #expect(!second.keepsRichText)
        #expect(!second.filtersSensitiveContent)
        #expect(second.maxItems == 1000)
        #expect(second.retentionPolicy.maxAge == nil)
        #expect(second.capturePolicy.maxImageBytes == 20 * 1024 * 1024)
        #expect(second.capturePolicy.maxTextBytes == 64 * 1024)
        #expect(second.retentionPolicy.maxTotalBytes == 100 * 1024 * 1024)
        #expect(!second.showsIslandFeedback)
        #expect(second.showsPreviewOnIsland)
        #expect(second.excludedBundleIDs.contains("com.example.bank"))
        #expect(!second.excludedBundleIDs.contains("com.bitwarden.desktop"))
        #expect(second.excludedBundleIDs == first.excludedBundleIDs)
    }

    @Test("an emptied exclusion list stays empty; defaults can be restored")
    func excludedAppsList() {
        let store = InMemoryPreferences()
        let settings = ClipboardSettings(store: store)
        for bundleID in settings.excludedBundleIDs { settings.removeExcludedApp(bundleID) }
        #expect(ClipboardSettings(store: store).excludedBundleIDs.isEmpty)

        settings.addExcludedApp("  com.example.one ")
        settings.addExcludedApp("com.example.one")
        settings.addExcludedApp("")
        #expect(settings.excludedBundleIDs == ["com.example.one"])

        settings.restoreDefaultExcludedApps()
        #expect(ClipboardSettings(store: store).excludedBundleIDs == ClipboardSettings.defaultExcludedBundleIDs)
    }
}

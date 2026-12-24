// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoClipboard
import MonoCommand
import MonoCore
import MonoDesignSystem
import MonoIsland
import MonoShortcuts
import MonoWindows
import SwiftUI
import Testing
@testable import MonoApp

// What the design pass B of iteration 03 put in the app shell, checked
// without a screen: the sentences (that they are true to what the documents
// state, and that French has every one of them), the lists the panes draw,
// what the recorder and the tour say, and the contrast of text that moved.

/// The repository, found from this file's location.
private let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// The French table as the build merges it.
private func frenchTable() -> [String: String] {
    let folder = repository.appendingPathComponent("Resources/fr.lproj")
    var table: [String: String] = [:]
    for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    where name == "Localizable.strings" || (name.hasPrefix("Localizable+") && name.hasSuffix(".strings")) {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)),
              let parsed = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]
        else { continue }
        table.merge(parsed) { first, _ in first }
    }
    return table
}

@Suite("Design pass B · the sentences of the app shell")
@MainActor
struct DesignPassBCopyTests {
    /// English keys the new panes, the tour, the quick panel and the panels
    /// show, gathered from the values the views read.
    static var keysOfThisPass: [String] {
        var keys: [String] = []
        for family in WindowsPaneCopy.families {
            keys.append(family.title)
            keys += family.entries.map(\.title)
        }
        for isOn in [false, true] {
            for status in [PermissionStatus.granted, .denied, .notGranted, .notDetermined] {
                let note = WindowsPaneCopy.permissionNote(isOn: isOn, status: status)
                keys += [note.title, note.detail]
            }
        }
        keys += OneTimeCodeHandling.allCases.map(ClipboardPaneCopy.sensitiveFootnote(for:))
        keys += ModuleCatalog.all.map(OnboardingCopy.benefit(of:))
        keys += ModuleCatalog.all.compactMap { OnboardingCopy.needs(of: $0.id) }
        keys += OnboardingStep.allCases.map(\.title)
        keys += [ShortcutRecorder.invalidNotice, ShortcutRecorder.interruptionNotice]
        keys.append(ClipboardStorageNotice.title)
        keys += [ClipboardStoreHealth.readOnly, .diskFull, .failing].compactMap(ClipboardStorageNotice.message(for:))
        keys += PermissionKind.allCases.map(PermissionCopy.rationale(for:))
        // Written in the views themselves.
        keys += [
            "One-time codes", "A verification code copied on its own, or the short message that carries one.",
            "Keep", "Forget after a delay", "Never record", "Forget a code after",
            "It is recorded, usable at once, then removed from the history by itself. A favourite is kept.",
            "1 minute", "2 minutes", "5 minutes", "10 minutes", "30 minutes", "1 hour",
            "Every item, favourites included, is removed from MONO's history and from its files. This cannot be undone. Backups and snapshots made earlier are not MONO's to change.",
            "Removes every item and image from MONO's history, favourites included.",
            "The history is kept in the folder above, readable by your account only. MONO marks it as excluded from Time Machine backups; local snapshots still include it. MONO does not encrypt it: FileVault, if it is on, is the only protection at rest.",
            "Remove %@ from the excluded applications",
            "MONO stores what it keeps in your account on this Mac. Nothing leaves it but what you turn on in Connections. Your own backups and snapshots may copy those files.",
            "It is off until you turn it on. MONO sends its history nowhere, does not encrypt it, and removes it from its own files when you clear it.",
            "Show %@ in Finder",
            "Removes MONO's preferences, shortcuts and stored files, then relaunches MONO as new. Copies in backups or snapshots are not MONO's to remove.",
            "Your settings and shortcuts return to their defaults, and MONO removes its clipboard history, Command's favourites and recents, and Windows' work profiles. This cannot be undone.",
            "Reduced makes MONO's panels, the menu bar panel and this window's sidebar solid. Title bars and menus stay the system's.",
            "When hidden, MONO Control stays within reach: its shortcut, the Command palette, or opening MONO again from Finder.",
            "Move %@ up", "Move %@ down", "Other", "Shortcut for %@", "Records a new shortcut", "Reset %@ to default",
            "Global shortcuts work in every app and need no permission; while MONO holds a combination, the application in front does not receive it. A module's shortcuts are held only while the module is on. Click a shortcut, then type the new one. Press ⎋ to cancel or ⌫ to remove it.",
            "If you refuse, Windows moves nothing, the resting Island shows its mark as a thin line, and everything else works as before. Clipboard gains nothing from the permission and never pastes into other applications. You can withdraw it at any time in System Settings.",
            "Change a shortcut", "Every layout can have one. They are held while Windows is on.",
            "Every layout can have one. While Windows is off, MONO holds none of them.",
            "Maximise fills the space between the menu bar and the Dock; it does not enter full screen. Centre keeps the window's size. A shortcut places the window in front at once; the picker shows where it would go first.",
            "Not assigned", "Layouts and shortcuts", "Permission",
            "Two are on to begin with. Turn on what you would use: a tool that is off does nothing at all.",
            "None is asked now. macOS asks when you first use what needs one. You can refuse and keep the rest.", "Back (⌘[)", "Go to the last step", "Step %lld of %lld",
            "Version %@", "Records nothing", "Holds no shortcut", "Will ask for Accessibility", "Ready",
            "See Why…", "See why %@ could not start", "No active shortcut", "Copies are not being saved",
            "Capture resumed", "Capture is paused", "Clear search (esc)", "Clear", "Pause", "Resume",
            "Pause capture (⌘P)", "Resume capture (⌘P)",
            "MONO Control", "MONO Clipboard", "MONO Command", "MONO Windows", "MONO Island", "Welcome to MONO",
            "Window of %@", "What you copy appears here, in a history kept on this Mac.",
        ]
        keys += Set(ShortcutBadge.keyNames.values)
        return keys
    }

    @Test("French has every sentence of the new panes, the tour, the quick panel and the panels")
    func frenchCoverage() {
        let french = frenchTable()
        #expect(french.count > 600)
        for key in Self.keysOfThisPass {
            #expect(french[key] != nil, "no French entry for: \(key)")
        }
    }

    /// What MONO may not say: that something is erased from the Mac or
    /// securely, that the history cannot leave the Mac, that MONO encrypts.
    /// docs/clipboard.md ("What deleting guarantees") and docs/security.md.
    static let overclaims = [
        "securely", "secure erase", "secure deletion", "deleted from this mac", "erased from this mac",
        "never leaves this mac", "stays on this mac", "cannot be recovered", "permanently erased",
        "effacement sécurisé", "de manière sécurisée", "ne quitte jamais ce mac", "reste sur ce mac",
        "encrypted by mono", "chiffré par mono",
    ]

    @Test("no sentence of the app shell or of the panels' views promises more than MONO's documents do")
    func noOverclaimInTheViews() throws {
        // The files of this pass. The clear confirmation raised by the
        // Clipboard service is not among them (QA3-03, its other half).
        let folders = ["Sources/MonoApp"]
        let files = [
            "Sources/MonoClipboard/ClipboardPanelViews.swift", "Sources/MonoWindows/WindowsPanelViews.swift",
            "Sources/MonoWindows/WindowsProfileEditor.swift", "Sources/MonoCommand/CommandPaletteViews.swift",
        ]
        var paths = files
        for folder in folders {
            let names = try FileManager.default.contentsOfDirectory(atPath: repository.appendingPathComponent(folder).path)
            paths += names.filter { $0.hasSuffix(".swift") }.map { "\(folder)/\($0)" }
        }
        #expect(paths.count > 20)
        for path in paths {
            let text = try String(contentsOf: repository.appendingPathComponent(path), encoding: .utf8).lowercased()
            for phrase in Self.overclaims {
                #expect(!text.contains(phrase), "\(path) says “\(phrase)”")
            }
        }
    }

    @Test("no sentence of this pass, in English or in French, promises more either")
    func noOverclaimInTheStrings() {
        let french = frenchTable()
        for key in Self.keysOfThisPass {
            for text in [key, french[key] ?? ""] {
                for phrase in Self.overclaims {
                    #expect(!text.lowercased().contains(phrase), "“\(phrase)” in: \(text)")
                }
            }
        }
        // The French fragment of this pass, whole.
        let fragment = (try? String(
            contentsOf: repository.appendingPathComponent("Resources/fr.lproj/Localizable+DesignB.strings"), encoding: .utf8
        )) ?? ""
        #expect(!fragment.isEmpty)
        for phrase in Self.overclaims {
            #expect(!fragment.lowercased().contains(phrase), "Localizable+DesignB.strings says “\(phrase)”")
        }
    }

    @Test("QA3-02, 03, 04, 05: the dead sentences are gone from the tables")
    func deadSentences() {
        let french = frenchTable()
        for key in [
            "It is off until you turn it on. Its history never leaves this Mac and can be cleared at any time.",
            "Everything MONO stores stays on this Mac.",
            "Deletes every item and image, favourites included.",
            "The history stays on this Mac, readable by your account only, and is excluded from Time Machine. It is not encrypted beyond FileVault.",
            "MONO grows one module at a time. Two are ready today; the others are in development and say so.",
            "Your settings and shortcuts return to their defaults. This cannot be undone.",
            "What you copy appears here. It stays on this Mac.",
        ] {
            #expect(french[key] == nil, "still in a French table: \(key)")
        }
    }

    @Test("QA3-08: the one-time-code footnote states the limits of the rule, and the cost of each choice")
    func oneTimeCodeCopy() {
        let keep = ClipboardPaneCopy.sensitiveFootnote(for: .keep)
        let expire = ClipboardPaneCopy.sensitiveFootnote(for: .expire)
        let skip = ClipboardPaneCopy.sensitiveFootnote(for: .skip)
        #expect(Set([keep, expire, skip]).count == 3)
        for text in [expire, skip] {
            #expect(text.contains("a guess"))
            #expect(text.contains("six digits copied alone"))
            #expect(text.contains("four or five digits"))
            #expect(text.contains("ordinary six-digit number"))
        }
        #expect(expire.contains("removed after the delay"))
        #expect(skip.contains("never recorded"))
        #expect(!keep.contains("recognised by its shape"), "nothing is recognised when codes are kept")
        // The delays offered are within what the setting accepts, and hold its default.
        let delays = ClipboardPaneCopy.codeDelays.map(\.value)
        #expect(delays.allSatisfy { (1...60).contains($0) })
        #expect(delays.contains(5) && delays == delays.sorted())
        #expect(ClipboardSettings(store: InMemoryPreferences()).oneTimeCodeHandling == .expire)
    }

    @Test("QA-D3: a step of the tour is announced with its place and its title")
    func stepAnnouncement() {
        let plain: (String) -> String = { $0 }
        #expect(OnboardingStep.modules.announcement(localize: plain) == "Step 3 of 5. Choose your tools")
        #expect(OnboardingStep.ready.announcement(localize: plain) == "Step 5 of 5. Try it now")
        let french = frenchTable()
        let said = OnboardingStep.modules.announcement { french[$0] ?? $0 }
        #expect(said.hasPrefix("Étape 3 sur 5") || said.contains("3"), "\(said)")
        #expect(Set(OnboardingStep.allCases.map(\.title)).count == OnboardingStep.allCases.count)
    }
}

@Suite("Design pass B · what the panes list")
@MainActor
struct DesignPassBPaneTests {
    @Test("the Windows pane lists every shortcut of Windows once, by family")
    func layoutFamilies() {
        let listed = WindowsPaneCopy.families.flatMap(\.entries).map(\.shortcut)
        let declared = WindowsModule.shortcuts.map(\.id)
        #expect(Set(listed) == Set(declared))
        #expect(listed.count == declared.count, "a shortcut is listed twice")
        #expect(WindowsPaneCopy.families.map(\.title) == [
            "Picker", "Halves", "Thirds", "Quarters", "Whole window", "Displays", "Going back",
        ])
        // A layout is drawn; a command has a symbol.
        for entry in WindowsPaneCopy.families.flatMap(\.entries) {
            let isLayout = WindowLayout.allCases.contains { $0.shortcutID == entry.shortcut }
            #expect((entry.glyph != nil) == isLayout, "\(entry.title)")
            #expect(!entry.symbol.isEmpty)
            #expect(WindowsPaneCopy.entry(for: entry.shortcut) == entry)
        }
        #expect(WindowsPaneCopy.entry(for: .toggleIsland) == nil)
    }

    @Test("the permission's note says what the state means for Windows now")
    func permissionNote() {
        let off = WindowsPaneCopy.permissionNote(isOn: false, status: .denied)
        #expect(off.title == "Windows is off")
        #expect(off.detail.contains("Nothing in MONO uses this permission"))
        #expect(WindowsPaneCopy.permissionNote(isOn: false, status: .notDetermined) == off)
        // Off with the permission granted earlier: the resting Island still
        // reads where the menus are, and the pane does not say otherwise.
        let offButGranted = WindowsPaneCopy.permissionNote(isOn: false, status: .granted)
        #expect(offButGranted.title == off.title)
        #expect(offButGranted.detail.contains("The Island uses the permission"))
        #expect(!offButGranted.detail.contains("Nothing in MONO"))

        let granted = WindowsPaneCopy.permissionNote(isOn: true, status: .granted)
        let refused = WindowsPaneCopy.permissionNote(isOn: true, status: .denied)
        let pending = WindowsPaneCopy.permissionNote(isOn: true, status: .notDetermined)
        #expect(WindowsPaneCopy.permissionNote(isOn: true, status: .notGranted) == pending)
        #expect(Set([off.title, granted.title, refused.title, pending.title]).count == 4)
        #expect(Set([off.symbol, granted.symbol, refused.symbol, pending.symbol]).count == 4, "a glyph per state, not a colour")
        #expect(pending.detail.contains("no window is moved"))
        #expect(refused.detail.contains("moves nothing"))
        // Windows asks for it; once granted, the Island reads where the menus are (D55).
        #expect(PermissionCopy.users(of: .accessibility) == [.windows, .island])
        #expect(PermissionCopy.rationale(for: .accessibility).contains("never their names"))
        for note in [off, granted, refused, pending] {
            #expect(!note.detail.contains("Clipboard") && !note.title.contains("Clipboard"))
        }
    }

    @Test("Shortcuts are grouped by owner: MONO's own first, then the modules in the catalogue's order")
    func shortcutGroups() {
        let center = ShortcutCenter(backend: StubBackend(), preferences: InMemoryPreferences())
        for layout in [WindowLayout.leftHalf, .leftThird] { center.register(layout.shortcut) {} }
        center.register(CommandModule.showShortcut) {}
        center.register(IslandModule.toggleShortcut) {}
        center.register(AppServices.openControlShortcut) {}
        let groups = ShortcutsPaneSupport.groups(center.bindings)
        #expect(groups.map(\.id) == ["mono", "island", "command", "windows"])
        #expect(groups.map(\.title) == ["MONO", "Island", "Command", "Windows"])
        #expect(groups.map(\.bindings.count) == [1, 1, 1, 2])
        #expect(groups.flatMap(\.bindings).count == center.bindings.count, "every shortcut is listed once")
        #expect(ShortcutsPaneSupport.groups([]).isEmpty)
    }

    @Test("QA3-14: the value of a shortcut's button is its combination, that it has none, or that MONO is listening")
    func shortcutValue() {
        let combo = KeyCombo(keyCode: 34, modifiers: [.control, .option])
        let value = ShortcutsPaneSupport.accessibilityValue(combo: combo, isRecording: false)
        #expect(value == KeyComboFormatter.symbols(for: combo).joined(separator: " "))
        #expect(ShortcutsPaneSupport.accessibilityValue(combo: nil, isRecording: false) == "Not assigned")
        #expect(ShortcutsPaneSupport.accessibilityValue(combo: combo, isRecording: true) == "Type shortcut…")
    }

    @Test("QA-D11, QA-U6: an interrupted recording leaves a word on its row until the next recording")
    func interruptedRecordingIsSaid() async {
        let center = ShortcutCenter(backend: StubBackend(), preferences: InMemoryPreferences())
        center.register(IslandModule.toggleShortcut) {}
        center.register(CommandModule.showShortcut) {}
        let before = center.bindings.first { $0.id == .showCommandPalette }?.combo
        let notifications = NotificationCenter()
        let recorder = ShortcutRecorder(center: center, notifications: notifications)

        recorder.start(.showCommandPalette)
        #expect(recorder.interruptedID == nil)
        notifications.post(name: NSWindow.didResignKeyNotification, object: nil)
        for _ in 0..<200 where recorder.recordingID != nil { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(recorder.recordingID == nil && !center.isSuspended)
        #expect(recorder.interruptedID == .showCommandPalette, "the row says the recording stopped")
        #expect(center.bindings.first { $0.id == .showCommandPalette }?.combo == before, "and that nothing changed")

        // Ended by the user (Escape, a second click): nothing to say.
        recorder.start(.toggleIsland)
        #expect(recorder.interruptedID == nil, "a new recording clears the word")
        recorder.stop()
        #expect(recorder.interruptedID == nil)
    }

    @Test("QA-D3: a key without a modifier is refused with a sentence; a valid one is taken and ends the recording")
    func recorderMessages() {
        let center = ShortcutCenter(backend: StubBackend(), preferences: InMemoryPreferences())
        center.register(IslandModule.toggleShortcut) {}
        let recorder = ShortcutRecorder(center: center)
        recorder.start(.toggleIsland)
        #expect(recorder.take(KeyCombo(keyCode: 0, modifiers: []), for: .toggleIsland))
        #expect(recorder.message == ShortcutRecorder.invalidNotice)
        #expect(recorder.recordingID == .toggleIsland, "the recording goes on")
        let combo = KeyCombo(keyCode: 0, modifiers: [.control, .option])
        #expect(recorder.take(combo, for: .toggleIsland))
        #expect(recorder.recordingID == nil && !center.isSuspended)
        #expect(center.bindings.first { $0.id == .toggleIsland }?.combo == combo)
        // Not recording: nothing is taken.
        #expect(!recorder.take(combo, for: .toggleIsland))
    }

    @Test("QA3-06: MONO Control and the history panel say the same thing of a storage that fails")
    func storageSentences() {
        for health in [ClipboardStoreHealth.healthy, .readOnly, .diskFull, .failing] {
            #expect(ClipboardStorageCopy.message(for: health) == ClipboardStorageNotice.message(for: health))
        }
    }
}

@Suite("Design pass B · contrast of the text that informs")
@MainActor
struct DesignPassBContrastTests {
    /// The window background as a window draws it in light (about #ECECEC),
    /// and as the system resolves it (white): both are tested.
    private func surfaces(_ scheme: ColorScheme) -> [[Color]] {
        scheme == .light
            ? [[MonoColor.windowBackground], [Color(white: 0.925)]]
            : [[MonoColor.windowBackground]]
    }

    @Test("what must be read to act is in the primary colour: 4.5:1 and more on the window, light and dark")
    func primaryOnTheWindow() {
        // The permission's note, the notes under a shortcut, the reason a
        // module failed: all moved from secondary to primary in this pass.
        for scheme in [ColorScheme.light, .dark] {
            for surface in surfaces(scheme) {
                let ratio = MonoContrast.ratio(of: MonoColor.textPrimary, on: surface, scheme: scheme)
                #expect(ratio >= MonoContrast.text, "\(scheme): \(ratio)")
            }
        }
    }

    @Test("QA3-13: secondary text, which replaced tertiary where it informs, is the stronger of the two")
    func secondaryOverTertiary() {
        for scheme in [ColorScheme.light, .dark] {
            for surface in surfaces(scheme) {
                let secondary = MonoContrast.ratio(of: MonoColor.textSecondary, on: surface, scheme: scheme)
                let tertiary = MonoContrast.ratio(of: MonoColor.textTertiary, on: surface, scheme: scheme)
                #expect(secondary > tertiary, "\(scheme): \(secondary) against \(tertiary)")
                // The system's secondary label: 3:1 at the least. It never
                // carries a state alone (docs/design-system.md).
                #expect(secondary >= MonoContrast.graphic, "\(scheme): \(secondary)")
            }
        }
        // In dark, where MONO's panels are mostly seen, it passes as text.
        let dark = MonoContrast.ratio(of: MonoColor.textSecondary, on: [MonoColor.windowBackground], scheme: .dark)
        #expect(dark >= MonoContrast.text, "\(dark)")
    }

    @Test("the glyph of a module that failed is seen: 3:1 and more on the window")
    func failureGlyph() {
        for scheme in [ColorScheme.light, .dark] {
            for surface in surfaces(scheme) {
                // The quick panel draws it in the tone's text colour.
                let ratio = MonoContrast.ratio(of: MonoTheme.standard.criticalText, on: surface, scheme: scheme)
                #expect(ratio >= MonoContrast.graphic, "\(scheme): \(ratio)")
            }
        }
    }
}

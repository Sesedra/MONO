// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import Testing
@testable import MonoDesignSystem

// Design system pieces of the design pass B (iteration 03): how a keyboard
// panel leaves, the overlay with several destinations, key caps as words.

@Suite("Design system · panel exit, overlay, key names (pass B)")
@MainActor
struct DesignPassBSystemTests {
    @Test("a panel's exit: a fade of the close token's settling time for a dismissal, nothing otherwise")
    func exitPlan() {
        let fade = MonoPanelExit.plan(isDismissal: true, reduceMotion: false)
        #expect(fade == .fade(MonoMotion.paletteClose.settlingTime))
        if case .fade(let duration) = fade {
            // Shorter than the gap between two keystrokes of a fast typist.
            #expect(duration > 0 && duration <= 0.15)
        }
        #expect(MonoPanelExit.plan(isDismissal: false, reduceMotion: false) == .immediate, "launched, replaced, stopped")
        #expect(MonoPanelExit.plan(isDismissal: true, reduceMotion: true) == .immediate, "Reduce Motion: at once")
        #expect(MonoPanelExit.plan(isDismissal: false, reduceMotion: true) == .immediate)
    }

    @Test("a presence starts neither presented nor leaving; nothing fades before a panel was shown")
    func presence() {
        let presence = MonoPanelPresence()
        #expect(!presence.isPresented && !presence.isLeaving && presence.surfaceSize == .zero)
        let fade = MonoPanelExitFade()
        #expect(!fade.isRunning)
        fade.cancel()
        #expect(!fade.isRunning)
    }

    @Test("the overlay's rectangle: AppKit's screen coordinates to a view covering the display")
    func overlayRect() {
        let screen = CGRect(x: 1512, y: -200, width: 2560, height: 1440)
        let rect = MonoPlacementOverlay.rect(
            forScreenRect: CGRect(x: 1512, y: -200, width: 1280, height: 1440), inScreenFrame: screen
        )
        #expect(rect == CGRect(x: 0, y: 0, width: 1280, height: 1440))
        let top = MonoPlacementOverlay.rect(
            forScreenRect: CGRect(x: 2000, y: 740, width: 600, height: 400), inScreenFrame: screen
        )
        #expect(top == CGRect(x: 488, y: 100, width: 600, height: 400))
    }

    @Test("QA3-78: key caps are read as words, in the interface language")
    func spokenKeys() {
        let plain: (String) -> String = { $0 }
        #expect(ShortcutBadge.spokenLabel(for: ["⌃", "⌥", "←"], localize: plain) == "Control Option Left Arrow")
        #expect(ShortcutBadge.spokenLabel(for: ["⌘", "↩"], localize: plain) == "Command key Return")
        #expect(ShortcutBadge.spokenLabel(for: ["⌃", "⇧", "Space"], localize: plain) == "Control Shift Space")
        #expect(ShortcutBadge.spokenLabel(for: ["esc"], localize: plain) == "Escape")
        // A letter, a digit or a word it does not know is read as it is.
        #expect(ShortcutBadge.spokenLabel(for: ["⌘", "K"], localize: plain) == "Command key K")
        #expect(ShortcutBadge.spokenLabel(for: [], localize: plain).isEmpty)
        let french = ["Control": "Contrôle", "Option": "Option", "Left Arrow": "Flèche gauche"]
        #expect(ShortcutBadge.spokenLabel(for: ["⌃", "⌥", "←"]) { french[$0] ?? $0 } == "Contrôle Option Flèche gauche")
        // No glyph is left to the screen reader's guess.
        for glyph in ["⌃", "⌥", "⇧", "⌘", "↩", "⎋", "⇥", "⌫", "←", "→", "↑", "↓"] {
            #expect(ShortcutBadge.keyNames[glyph] != nil, "\(glyph)")
        }
    }

    @Test("QA-D8: the motion preference says what a view would read")
    func reducedMotionOutsideAView() {
        #expect(MonoMotionPreference.reduced.reducesMotion)
        // `.system` follows macOS, whatever it is on this Mac.
        #expect(MonoMotionPreference.system.reducesMotion == NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

// Every place where SwiftUI animates inside the Island, with the reason it is
// accepted. The Island is one large tree and SwiftUI updates all of it at
// each frame of any animation (docs/performance.md): a fade nobody noticed
// cost 0.9 s of processor time for one passage of the pointer.
//
// A new animation there fails this test. Make the movement in a layer
// (`MonoLayerFill` in Interaction.swift is the pattern), or, if SwiftUI must
// make it, measure it with scripts/dev/motion.sh and add it here with the
// reason. An entry accepts one line, or as many as it says. One whose line has
// gone must be removed: it would let the old way back in unseen.
//
// Evidence class: real source, read. It proves which calls are written, not
// what they cost.

private struct Accepted {
    let file: String
    /// Found in the line.
    let text: String
    let reason: String
    let count: Int
    init(_ file: String, _ text: String, _ reason: String, count: Int = 1) {
        self.file = file
        self.text = text
        self.reason = reason
        self.count = count
    }
}

enum IslandMotionScan {
    /// Files of the design system that hold nothing the Island shows: the
    /// palette and the panels.
    static let notOnTheIsland: Set<String> = ["Components+Palette.swift", "Components+Panels.swift"]

    static func isDrawnOnTheIsland(_ file: SourceFile) -> Bool {
        switch file.target {
        case "MonoIsland": true
        case "MonoDesignSystem": !notOnTheIsland.contains(file.name)
        case "MonoApp": file.name.contains("IslandWidget")
        // The Shelf's tile on the Island is made of these.
        case "MonoShelf": ["ShelfDrawings.swift", "ShelfMotion.swift"].contains(file.name)
        default: false
        }
    }

    /// Calls that make SwiftUI draw frame by frame. `layer.animation(forKey:)`
    /// and `motion.animation(reduceMotion:)` do not: the first asks a layer,
    /// the second only makes the value that one of these calls takes.
    static let pattern = #"""
    (?<!\bmotion)\.animation\((?!forKey|keyPath|reduceMotion:)|\bmonoAnimation\(|\bwith(Mono)?Animation\s*[({<]|\b(keyframe|phase)Animator\(|\bsymbolEffect\(|TimelineView\(\.animation|\bnumericText\b|\bmonoSpringy\(
    """#

    static func lines(in file: SourceFile) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        return file.code.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                !line.contains("func ")
                    && expression.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
            }
    }
}

@Suite("QA · source rules: what SwiftUI animates on the Island")
struct IslandMotionRulesTests {
    private static let accepted: [Accepted] = [
        // The surface: rare, asked for, and the whole tree changes anyway.
        Accepted("IslandViews.swift", "value: state)", "the Island opens, closes, or shows an activity"),
        Accepted("IslandViews.swift", "value: size)", "same movement: its size"),
        Accepted("IslandViews.swift", "monoAnimation(.event, value: hasArrived)", "an activity arrives, once; the Island is closed and its tree small"),
        Accepted("IslandIdle.swift", "monoAnimation(.transition, value: mark)", "at rest: a tree of a few views, on an event"),
        Accepted("IslandIdle.swift", "monoAnimation(.transition, value: form)", "at rest: a tree of a few views, on an event"),
        Accepted("IslandExpandedViews.swift", "monoAnimation(.content, value: detailed?.widget.id)", "a detail opens or closes, by hand"),
        Accepted("IslandExpandedViews.swift", "monoAnimation(.selection, value: isPinned)", "pin and unpin, by hand"),
        Accepted("IslandMenuBarView.swift", "monoAnimation(.layout, value: detail)", "the menu bar popover, not the Island"),
        // One event, not the pointer.
        Accepted("FlipCalendarWidget.swift", "withAnimation(.spring(response: 0.62", "the leaf falls, once a day"),
        Accepted("ClockWidget.swift", "withAnimation(MonoMotion.event.spring)", "the hand moves, once a minute at most"),
        Accepted("WeatherWidget.swift", ".keyframeAnimator(initialValue: CGFloat(0)", "the character hops when clicked"),
        Accepted("LookAwayWidget.swift", "monoAnimation(.event, value: isOpen)", "the eye opens or closes, some twenty minutes apart"),
        Accepted("LookAwayWidget.swift", "monoAnimation(.event, value: restEnd)", "a rest begins or ends"),
        Accepted("Playful.swift", "content.keyframeAnimator(", "a blink, at most once a minute"),
        Accepted("Playful.swift", ".animation(", "numerals land once, when they appear"),
        Accepted("Expressive.swift", "withAnimation(.easeOut(duration: 0.55)) { rise = 1 }", "the history rises once, when it appears"),
        Accepted("Motion.swift", "content.animation(motion.animation(", "how monoAnimation is made: its callers are what is listed"),
        Accepted("Motion.swift", "try withAnimation(", "how withMonoAnimation is made"),
        Accepted("Motion.swift", ".animation(reduceMotion ? animation : animation.delay(", "tiles arrive one after the other, at opening"),
        // A press: the button is down, and it is over in 100 ms.
        Accepted("Playful.swift", "value: configuration.isPressed)", "a press"),
        Accepted("Expressive.swift", "value: configuration.isPressed)", "a press"),
        Accepted("Interaction.swift", "monoAnimation(.feedback, value: isPressed)", "a press", count: 3),
        Accepted("Interaction.swift", "monoAnimation(.selection, value: ", "a selection changes, by hand", count: 2),
        Accepted("Interaction.swift", "monoAnimation(.hover, value: isOn)", "the focus ring: with the keyboard, not the pointer"),
        Accepted("Interaction.swift", "if surface == .island { content } else", "asks first: none on the Island"),
        Accepted("Interaction.swift", "monoAnimation(.hover, value: state.isHovered)", "monoHoverHighlight: checked below, nothing on the Island uses it"),
        // The pointer: in a layer.
        Accepted("NowPlayingViews.swift", ".monoSpringy(", "a swell, made by a layer (MonoSpringBox)"),
        Accepted("Lyrics.swift", ".monoSpringy(", "a swell, made by a layer (MonoSpringBox)"),
        Accepted("LookAwayWidget.swift", ".monoSpringy(", "a swell, made by a layer (MonoSpringBox)"),
        Accepted("FocusTimerWidget.swift", ".monoSpringy(", "a swell, made by a layer (MonoSpringBox)"),
        Accepted("Components+Media.swift", "monoAnimation(.content, value: image != nil)", "the cover arrives, once a track"),
        Accepted("Components+Media.swift", "monoAnimation(.selection, value: isPlaying)", "the still bars of the level mark: play and pause"),
        // Values.
        Accepted("Components+Gauges.swift", "monoAnimation(.gauge, value: value)", "a meter in steps, not used on the open Island's samples"),
        Accepted("Components+Gauges.swift", "monoAnimation(.gauge, value: level)", "the battery's glyph, when the level changes"),
        // In shared files, for windows and lists.
        Accepted("Components+Lists.swift", "monoAnimation(.selection, value: isSelected)", "a row or a chip is chosen, by hand", count: 2),
        Accepted("Components+Lists.swift", "monoAnimation(.selection, value: isPresented)", "\"Copied\", after a click"),
        Accepted("Components+Lists.swift", "monoAnimation(.hover, value: isLit)", "the handle of a list being reordered: the settings"),
        Accepted("Components+Lists.swift", "monoAnimation(.feedback, value: isLifted)", "a row being dragged: the settings"),
        Accepted("ShelfDrawings.swift", "value: isFanned)", "the pile opens under a drag"),
        Accepted("ShelfDrawings.swift", "value: entries.map(\\.id))", "files come and go"),
        Accepted("ShelfDrawings.swift", "value: state.isIdle)", "the drop zone answers a drag"),
        Accepted("ShelfMotion.swift", "hasLanded = true", "a card lands, once"),
        Accepted("ShelfMotion.swift", "value: isHeld)", "a card is held"),
        Accepted("ShelfMotion.swift", "value: isHovered)", "cards of the Shelf's panel"),
    ]

    private static func unexpected(in files: [SourceFile]) -> [String] {
        files.filter(IslandMotionScan.isDrawnOnTheIsland).flatMap { file in
            // The most precise first: a vague entry must not take its line.
            let entries = accepted.filter { $0.file == file.name }.sorted { $0.text.count > $1.text.count }
            var left = entries.map(\.count)
            return IslandMotionScan.lines(in: file).compactMap { line -> String? in
                if let entry = entries.indices.first(where: { left[$0] > 0 && line.contains(entries[$0].text) }) {
                    left[entry] -= 1
                    return nil
                }
                return "\(file.path): \(line)"
            }
        }
    }

    @Test("SwiftUI animates nothing on the Island that is not in the list, with its reason")
    func onlyAcceptedAnimations() {
        #expect(Self.unexpected(in: SourceTree.files) == [])
    }

    @Test("every entry of the list still has its line")
    func noStaleEntry() {
        let stale = Self.accepted.filter { entry in
            let lines = SourceTree.files.filter { $0.name == entry.file && IslandMotionScan.isDrawnOnTheIsland($0) }
                .flatMap(IslandMotionScan.lines(in:))
            return lines.filter { $0.contains(entry.text) }.count < entry.count
        }
        #expect(stale.map { "\($0.file): \($0.text)" } == [])
    }

    @Test("the scan sees the patterns that were expensive, and lets layers alone")
    func scanSees() {
        func planted(_ code: String, _ path: String = "Sources/MonoIsland/Widgets/Planted.swift") -> [String] {
            Self.unexpected(in: [SourceFile(path: path, code: code)])
        }
        for code in [
            ".monoAnimation(.hover, value: isHovered)", ".animation(.easeOut(duration: 0.15), value: isHovered)",
            "withAnimation { glow = 1 }", "withMonoAnimation(.hover, reduceMotion: false) {", ".monoSpringy(hover: 1.1)",
            "TimelineView(.animation) { _ in", ".contentTransition(.numericText())", ".symbolEffect(.bounce, value: count)",
            ".phaseAnimator([0, 1]) {",
            ".animation(reduceMotion ? nil : spring, value: isHovered)",
        ] {
            #expect(planted(code).count == 1, "\(code)")
        }
        #expect(planted("let animation = motion.animation(").isEmpty, "a layer's, written on two lines")
        #expect(planted("ring.animation(forKey: \"mono.ring\")").isEmpty)
        #expect(planted("let spring = MonoMotion.hover.animation(reduceMotion: reduceMotion)").isEmpty)
        #expect(planted("withAnimation { step += 1 }", "Sources/MonoApp/Onboarding.swift").isEmpty, "a window is not the Island")
    }

    @Test("the same words written once more are seen")
    func oneMore() {
        let line = ".monoSpringy(hover: 1.05)"
        #expect(Self.unexpected(in: [SourceFile(path: "Sources/MonoIsland/Widgets/NowPlayingViews.swift", code: line)]).isEmpty)
        #expect(Self.unexpected(in: [SourceFile(path: "Sources/MonoIsland/Widgets/NowPlayingViews.swift", code: line + "\n" + line)]).count == 1)
    }

    @Test("nothing on the Island uses the hover highlight that SwiftUI fades")
    func noHoverHighlight() {
        let files = SourceTree.files.filter { $0.target == "MonoIsland" || ($0.target == "MonoApp" && $0.name.contains("IslandWidget")) }
        #expect(SourceTree.occurrences(of: "monoHoverHighlight(", in: files) == [])
    }

    @Test("what the Island draws by hand on a timer: nothing faster than the player's second")
    func noFastTimeline() {
        let files = SourceTree.files(inTarget: "MonoIsland")
        for file in files {
            for line in file.code.components(separatedBy: "\n") where line.contains("TimelineView(.periodic") {
                #expect(line.contains("by: 1)") || line.contains("by: 60)"), "\(file.path): \(line)")
            }
        }
    }
}

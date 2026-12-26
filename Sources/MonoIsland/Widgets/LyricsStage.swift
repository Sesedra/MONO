// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoDesignSystem
import SwiftUI

// The words that follow the song, as layers. SwiftUI hands over the words and
// the position; from then on a line that begins evaluates no view. One alarm
// is set for the next line, and only while somebody can see it.

struct LyricsStage: NSViewRepresentable {
    let document: LyricsDocument
    let state: NowPlayingState
    /// How much later than written the words are sung.
    let shift: TimeInterval
    let onSeek: ((TimeInterval) -> Void)?

    func makeNSView(context: Context) -> LyricsStageView { LyricsStageView() }

    func updateNSView(_ view: LyricsStageView, context: Context) {
        view.reduceMotion = context.environment.monoReduceMotion
        view.onSeek = onSeek
        view.show(document, state: state, shift: shift)
        view.isLive = context.environment.islandIsLive
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: LyricsStageView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

/// How the lines stand around the one being sung. Pure.
enum LyricsStageLayout {
    static let fontSize: CGFloat = 19
    static let spacing: CGFloat = 10
    /// Where the current line begins: one line is seen above it.
    static let focus: CGFloat = 38
    static let restingScale: CGFloat = 0.9
    /// Lines kept ready before and after the current one.
    static let before = 2, after = 5
    /// The line lights up a little before it is sung: the eye arrives first.
    static let lead: TimeInterval = 0.15

    static func opacity(of index: Int, current: Int) -> Float {
        switch index - current {
        case 0: 1
        case 1: 0.45
        case 2...: 0.28
        default: 0.22
        }
    }

    /// Lines leave one after the other, from the top.
    static func delay(of index: Int, current: Int) -> TimeInterval { Double(max(0, min(index - current + 1, 4))) * 0.035 }
}

final class LyricsStageView: MonoLoopingView {
    private struct Line {
        let layer: CATextLayer
        let height: CGFloat
    }

    var reduceMotion = false
    var onSeek: ((TimeInterval) -> Void)?
    private var document: LyricsDocument?
    private var state = NowPlayingState.nothing
    private var shift: TimeInterval = 0
    private var lines: [Int: Line] = [:]
    private var heights: [Int: CGFloat] = [:]
    /// Lines whose height was asked of the text system, for tests.
    var measuredLines: Int { heights.count }
    /// The line being sung; -1 before the first.
    private(set) var current = -1
    private var drawnWidth: CGFloat = 0
    private var alarm: Task<Void, Never>?
    private var hovered: Int?
    private var journeys = 0
    /// Times the alarm was set, for tests.
    private(set) var alarms = 0
    /// Replaced in tests.
    var now: () -> Date = { Date() }
    private let edges = CAGradientLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // The words come out of the dark and go back to it.
        edges.colors = [0, 1, 1, 0].map { NSColor(white: 0, alpha: $0).cgColor }
        edges.locations = [0, 0.16, 0.72, 1]
        edges.startPoint = CGPoint(x: 0.5, y: 0)
        edges.endPoint = CGPoint(x: 0.5, y: 1)
        layer?.mask = edges
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: What is shown

    func show(_ document: LyricsDocument, state: NowPlayingState, shift: TimeInterval = 0) {
        let isNew = document != self.document
        guard isNew || state.position != self.state.position || state.isPlaying != self.state.isPlaying
                || state.track?.duration != self.state.track?.duration || shift != self.shift else { return }
        // The hand on the setting is obeyed to the letter.
        let isShifted = shift != self.shift
        self.document = document
        self.state = state
        self.shift = shift
        if isNew {
            clear()
            // The old line may lie beyond the last of these words.
            current = -1
        }
        follow(animated: !isNew, holdsLine: !isShifted)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        edges.frame = bounds
        CATransaction.commit()
        guard bounds.width != drawnWidth else { return }
        drawnWidth = bounds.width
        clear()
        follow(animated: false)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        for line in lines.values { line.layer.contentsScale = window?.backingScaleFactor ?? 2 }
    }

    override func visibilityDidChange() { follow(animated: false) }
    override func clockDidJump() { follow(animated: false) }

    private func clear() {
        for line in lines.values { line.layer.removeFromSuperlayer() }
        lines = [:]
        heights = [:]
        hovered = nil
    }

    // MARK: Following

    private var elapsed: TimeInterval? { state.elapsed(at: now()).map { $0 - shift + LyricsStageLayout.lead } }

    /// Goes to the line of the moment, and sets the alarm for the next one.
    private func follow(animated: Bool, holdsLine: Bool = true) {
        alarm?.cancel()
        alarm = nil
        guard let document, drawnWidth > 0 else { return }
        // Not known yet: before the first line.
        guard let elapsed else { return place(-1, animated: animated && isSeen) }
        var index = document.index(at: elapsed) ?? -1
        // A correction of a fraction of a second does not send the words back
        // to a line that is over.
        if holdsLine, state.isPlaying, index == current - 1, let start = document.lines[current].time, start - elapsed < 0.6 { index = current }
        place(index, animated: animated && isSeen)
        guard isSeen, state.isPlaying, let next = document.nextChange(after: elapsed) else { return }
        // At its end the song waits for the player: a line written after it
        // would ring again and again.
        if let end = state.track?.duration, let reached = state.elapsed(at: now()), reached >= end { return }
        alarms += 1
        alarm = Task { [weak self] in
            try? await Task.sleep(for: .seconds(next - elapsed + 0.005), tolerance: .milliseconds(8))
            guard !Task.isCancelled else { return }
            self?.follow(animated: true)
        }
    }

    private func place(_ index: Int, animated: Bool) {
        guard let document, index != current || lines.isEmpty else { return }
        let old = current
        current = index
        // Before the first line, it waits at its place, unlit.
        let anchor = max(index, 0), oldAnchor = max(old, 0)
        let range = max(0, anchor - LyricsStageLayout.before)...min(document.lines.count - 1, anchor + LyricsStageLayout.after)
        // A song that is moved elsewhere fades there: gliding over forty lines
        // says nothing.
        let glides = animated && abs(anchor - oldAnchor) <= 3
        let motion = MonoLayerMotion(.layout, reduceMotion: reduceMotion)
        journeys += 1

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (key, line) in lines where !range.contains(key) && !(glides && abs(key - anchor) <= LyricsStageLayout.after + 3) {
            line.layer.removeFromSuperlayer()
            lines[key] = nil
        }
        // Every line still held moves, those on their way out too.
        for key in Set(range).union(lines.keys).sorted() {
            let isNew = lines[key] == nil
            let line = lines[key] ?? make(key)
            let layer = line.layer
            let top = top(of: key, from: anchor)
            // Every line in between is measured: only for a short way.
            let distance = glides ? self.top(of: key, from: oldAnchor) - top : 0
            let opacity = LyricsStageLayout.opacity(of: key, current: index)
            let scale = key == index ? 1 : LyricsStageLayout.restingScale
            let shown = isNew ? nil : layer.presentation()
            let oldOpacity = isNew ? 0 : shown?.opacity ?? layer.opacity
            let oldScale = (shown ?? layer).value(forKeyPath: "transform.scale")
            layer.position = CGPoint(x: 0, y: monoSnapped(top) + line.height / 2)
            layer.opacity = opacity
            layer.setValue(scale, forKeyPath: "transform.scale")
            guard animated else {
                layer.removeAllAnimations()
                continue
            }
            let start = layer.convertTime(CACurrentMediaTime(), from: nil)
                + (glides && !reduceMotion ? LyricsStageLayout.delay(of: key, current: index) : 0)
            func add(_ keyPath: String, from: Any?, to: Any?, key: String, isAdditive: Bool = false) {
                let animation = motion.animation(keyPath: keyPath, from: from, to: to)
                animation.isAdditive = isAdditive
                animation.beginTime = start
                animation.fillMode = .backwards
                // It moves by itself, not under the hand.
                animation.monoFrameRate(.glide)
                layer.add(animation, forKey: key)
            }
            if glides, !reduceMotion, distance != 0 {
                // Added to the journey under way: neither place nor speed jumps.
                add("position.y", from: distance, to: CGFloat(0), key: "mono.lyrics.\(journeys)", isAdditive: true)
            }
            if oldOpacity != opacity { add("opacity", from: oldOpacity, to: opacity, key: "mono.light") }
            if !reduceMotion, !isNew { add("transform.scale", from: oldScale, to: scale, key: "mono.swell") }
        }
        CATransaction.commit()
        NSAccessibility.post(element: self, notification: .valueChanged)
    }

    // MARK: Lines

    private static let font = NSFont.systemFont(ofSize: LyricsStageLayout.fontSize, weight: .bold)

    private func attributed(_ index: Int) -> NSAttributedString {
        let text = document?.lines[index].text ?? ""
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        return NSAttributedString(string: text.isEmpty ? "♪" : text, attributes: [
            .font: Self.font, .foregroundColor: NSColor(MonoPalette.snow), .paragraphStyle: style,
        ])
    }

    private func height(of index: Int) -> CGFloat {
        if let height = heights[index] { return height }
        let box = attributed(index).boundingRect(
            with: CGSize(width: drawnWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        // Two lines at most: the next ones must be seen coming.
        let single = ceil(Self.font.ascender - Self.font.descender + Self.font.leading)
        let height = min(ceil(box.height), single * 2 + 2)
        heights[index] = height
        return height
    }

    /// Top of a line when `anchor` is the one at the focus.
    private func top(of index: Int, from anchor: Int) -> CGFloat {
        var top = LyricsStageLayout.focus
        if index > anchor { for line in anchor..<index { top += height(of: line) + LyricsStageLayout.spacing } }
        if index < anchor { for line in index..<anchor { top -= height(of: line) + LyricsStageLayout.spacing } }
        return top
    }

    private func make(_ index: Int) -> Line {
        let layer = CATextLayer()
        layer.string = attributed(index)
        layer.isWrapped = true
        layer.truncationMode = .end
        layer.alignmentMode = .natural
        layer.contentsScale = window?.backingScaleFactor ?? 2
        layer.anchorPoint = CGPoint(x: 0, y: 0.5)
        let line = Line(layer: layer, height: height(of: index))
        layer.bounds = CGRect(x: 0, y: 0, width: drawnWidth, height: line.height)
        self.layer?.addSublayer(layer)
        lines[index] = line
        return line
    }

    // MARK: The hand

    override func hitTest(_ point: NSPoint) -> NSView? { onSeek == nil ? nil : super.hitTest(point) }

    /// The line at a point of the view. Only what can be read answers.
    func line(at point: CGPoint) -> Int? {
        guard bounds.contains(point), let document else { return nil }
        let anchor = max(current, 0)
        return lines.keys.first { key in
            guard document.lines[key].time != nil else { return false }
            let top = top(of: key, from: anchor)
            return point.y >= top - LyricsStageLayout.spacing / 2 && point.y < top + height(of: key) + LyricsStageLayout.spacing / 2
        }
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard let index = line(at: convert(event.locationInWindow, from: nil)), let time = document?.lines[index].time else { return }
        onSeek?(max(0, time + shift))
    }

    // Not passed on: the Island would take it for the pointer leaving it.
    override func mouseEntered(with event: NSEvent) {}
    override func mouseMoved(with event: NSEvent) { light(onSeek == nil ? nil : line(at: convert(event.locationInWindow, from: nil))) }
    override func mouseExited(with event: NSEvent) { light(nil) }

    private func light(_ index: Int?) {
        guard index != hovered else { return }
        let motion = MonoLayerMotion(.hover, reduceMotion: reduceMotion)
        for (key, isLit) in [(hovered, false), (index, true)] {
            guard let key, key != current, let layer = lines[key]?.layer else { continue }
            let opacity = isLit ? 0.8 : LyricsStageLayout.opacity(of: key, current: current)
            let old = layer.presentation()?.opacity ?? layer.opacity
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.opacity = opacity
            CATransaction.commit()
            layer.add(motion.animation(keyPath: "opacity", from: old, to: opacity), forKey: "mono.light")
        }
        hovered = index
    }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityLabel() -> String? { Bundle.main.localizedString(forKey: "Lyrics", value: nil, table: nil) }
    override func accessibilityValue() -> Any? {
        guard let document, document.lines.indices.contains(current) else { return "" }
        return document.lines[current].text
    }
}

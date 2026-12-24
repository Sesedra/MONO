// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoDesignSystem
import SwiftUI

// Lyrics of the track that is playing, as the player itself holds them: Music
// answers with the text stored in the library. Nothing is kept after the
// track, written to disk or logged. Nothing is looked up online either, but in
// an experimental build where the user agreed to it (`OnlineLyrics`).

public struct LyricsLine: Equatable, Sendable {
    /// Seconds from the start of the track. `nil` when the text has no times.
    public let time: TimeInterval?
    public let text: String
}

public struct LyricsDocument: Equatable, Sendable {
    public let lines: [LyricsLine]
    /// Every line has a time: the current one can be shown. Plain text has
    /// none, and MONO does not pretend to follow it.
    public let isTimed: Bool

    /// Longer than any song; a player's answer is not trusted to be short.
    static let maximumCharacters = 40_000

    /// Plain text, or LRC (`[mm:ss.xx]` in front of each line, several times
    /// for a repeated line, `[offset:±ms]`). `nil` when there is nothing to show.
    public init?(_ source: String) {
        let text = source.prefix(Self.maximumCharacters)
            .replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var timed: [LyricsLine] = []
        var plain: [LyricsLine] = []
        var offset: TimeInterval = 0
        for raw in text.components(separatedBy: "\n") {
            var rest = Substring(raw).drop(while: \.isWhitespace)
            var times: [TimeInterval] = []
            var hadTag = false
            while rest.first == "[", let end = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<end]
                if let time = Self.time(tag) {
                    times.append(time)
                } else if tag.lowercased().hasPrefix("offset:"), let value = Double(tag.dropFirst(7).trimmingCharacters(in: .whitespaces)) {
                    offset = value / 1000
                } else if !Self.isMetadata(tag) {
                    break // "[Chorus]" is part of the words.
                }
                hadTag = true
                rest = rest[rest.index(after: end)...].drop(while: \.isWhitespace)
            }
            let words = rest.trimmingCharacters(in: .whitespaces)
            if times.isEmpty {
                if !hadTag || !words.isEmpty { plain.append(LyricsLine(time: nil, text: words)) }
            } else {
                timed += times.map { LyricsLine(time: $0, text: words) }
            }
        }
        // A positive offset shows the words earlier.
        let ordered = timed.enumerated()
            .map { ($0.offset, LyricsLine(time: max(0, ($0.element.time ?? 0) - offset), text: $0.element.text)) }
            .sorted { ($0.1.time ?? 0, $0.0) < ($1.1.time ?? 0, $1.0) }
            .map(\.1)
        if ordered.contains(where: { !$0.text.isEmpty }) {
            lines = ordered
            isTimed = true
            return
        }
        while plain.first?.text.isEmpty == true { plain.removeFirst() }
        while plain.last?.text.isEmpty == true { plain.removeLast() }
        guard !plain.isEmpty else { return nil }
        lines = plain
        isTimed = false
    }

    /// The line being sung at `time`; `nil` before the first one.
    public func index(at time: TimeInterval) -> Int? {
        guard isTimed else { return nil }
        var low = 0, high = lines.count
        while low < high {
            let middle = (low + high) / 2
            if (lines[middle].time ?? 0) <= time { low = middle + 1 } else { high = middle }
        }
        return low == 0 ? nil : low - 1
    }

    private static func time(_ tag: Substring) -> TimeInterval? {
        let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isNumber || $0 == ".") } })
        else { return nil }
        let numbers = parts.compactMap { Double($0) }
        guard numbers.count == parts.count else { return nil }
        let seconds = numbers.reduce(0) { $0 * 60 + $1 }
        return seconds.isFinite && seconds < 86_400 ? seconds : nil
    }

    private static func isMetadata(_ tag: Substring) -> Bool {
        ["ti:", "ar:", "al:", "au:", "by:", "re:", "ve:", "length:", "la:", "#"].contains { tag.lowercased().hasPrefix($0) }
    }
}

/// What the lyrics area shows.
public enum LyricsState: Equatable, Sendable {
    case loading
    case none
    case ready(LyricsDocument)
}

// MARK: - Views

struct LyricsView: View {
    let lyrics: LyricsState
    let state: NowPlayingState
    var credit: String?
    var looksOnline = false

    static let height: CGFloat = 148

    var body: some View {
        Group {
            switch lyrics {
            case .loading:
                message(looksOnline ? "Looking for the words…" : "Looking in Music…")
            case .none where looksOnline:
                message("No lyrics were found for this song.")
            case .none:
                message(state.player == .spotify
                    ? "Spotify does not share its lyrics."
                    : "Music has no lyrics stored for this song.")
            case .ready(let document):
                if document.isTimed, state.position != nil {
                    TimedLyrics(document: document, state: state)
                } else {
                    PlainLyrics(document: document)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .overlay(alignment: .bottomTrailing) {
            if let credit {
                Text("Words: \(credit)").monoTextStyle(.caption).foregroundStyle(MonoHue.media.label)
            }
        }
    }

    private func message(_ text: LocalizedStringKey) -> some View {
        Text(text).monoTextStyle(.callout).foregroundStyle(MonoHue.media.label)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The words follow the song: the current line in full light, its neighbours
/// dimmed, the whole column gliding by one line. The view is evaluated when a
/// line starts, not in between.
private struct TimedLyrics: View {
    let document: LyricsDocument
    let state: NowPlayingState
    @Environment(\.monoReduceMotion) private var reduceMotion
    @Environment(\.islandIsLive) private var isLive

    private static let step: CGFloat = 27
    private static let reach = 2

    var body: some View {
        if state.isPlaying && isLive {
            TimelineView(.explicit(changes)) { timeline in column(at: timeline.date) }
        } else {
            column(at: .now)
        }
    }

    /// The moments the next lines start, from the position known now.
    private var changes: [Date] {
        guard let position = state.position else { return [.now] }
        let now = Date.now
        let elapsed = position.seconds(at: now, isPlaying: true, duration: state.track?.duration)
        return [now] + document.lines.compactMap(\.time).filter { $0 > elapsed }
            .map { now.addingTimeInterval($0 - elapsed + 0.02) }
    }

    private func column(at date: Date) -> some View {
        let current = document.index(at: state.elapsed(at: date) ?? 0) ?? -1
        let shown = max(0, current - Self.reach)...max(0, min(document.lines.count - 1, current + Self.reach))
        return ZStack {
            ForEach(Array(shown), id: \.self) { index in
                let distance = abs(index - current)
                Text(verbatim: document.lines[index].text.isEmpty ? "♪" : document.lines[index].text)
                    .monoTextStyle(.title)
                    .foregroundStyle(distance == 0 ? MonoPalette.snow : MonoHue.media.label)
                    .opacity(distance == 0 ? 1 : (distance == 1 ? 0.5 : 0.18))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .offset(y: CGFloat(index - current) * Self.step)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(MonoMotion.transition.animation(reduceMotion: reduceMotion), value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Lyrics"))
        .accessibilityValue(Text(verbatim: document.lines.indices.contains(current) ? document.lines[current].text : ""))
    }
}

/// Text without times: the reader scrolls it.
private struct PlainLyrics: View {
    let document: LyricsDocument

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: MonoSpacing.xs) {
                ForEach(Array(document.lines.enumerated()), id: \.offset) { _, line in
                    Text(verbatim: line.text.isEmpty ? " " : line.text)
                        .monoText(.bodyEmphasised)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.vertical, MonoSpacing.xs)
        }
        .scrollIndicators(.never)
        .accessibilityLabel(Text("Lyrics"))
    }
}

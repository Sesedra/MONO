// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoDesignSystem
import SwiftUI

// Lyrics of the track that is playing. A file the user gave for the song comes
// first: it is their choice. Then what the player holds: Music answers with
// the text stored in the library, never with the words Apple Music streams.
// The player's words are not kept, written to disk or logged. Nothing is
// looked up online, but in an experimental build where the user agreed to it
// (`OnlineLyrics`).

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
                    // "inf" is a number too, and no clock can wait for it.
                    if abs(value) < 86_400_000 { offset = value / 1000 }
                } else if !Self.isMetadata(tag) {
                    break // "[Chorus]" is part of the words.
                }
                hadTag = true
                rest = rest[rest.index(after: end)...].drop(while: \.isWhitespace)
            }
            // "Enhanced" files also time each word, between angle brackets.
            let words = String(rest).replacing(/<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>/, with: "")
                .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ").trimmingCharacters(in: .whitespaces)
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

    /// When the line after the one of `time` begins; `nil` after the last.
    public func nextChange(after time: TimeInterval) -> TimeInterval? {
        guard isTimed else { return nil }
        let next = (index(at: time) ?? -1) + 1
        return next < lines.count ? lines[next].time : nil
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

/// Whose words are on screen.
public enum LyricsOrigin: Equatable, Sendable {
    case player
    /// A file the user gave for this song.
    case file
    /// Found online, and by whom.
    case online(String)
}

/// What the lyrics area shows.
public enum LyricsState: Equatable, Sendable {
    case loading
    case none
    case ready(LyricsDocument)
}

// MARK: - Views

struct LyricsView: View {
    let widget: NowPlayingWidget

    /// Room for the words; what is said when there are none needs less.
    static func height(for lyrics: LyricsState) -> CGFloat {
        if case .ready = lyrics { 148 } else { 84 }
    }

    var body: some View {
        let shown = widget.shownLyrics
        Group {
            switch shown.state {
            case .loading:
                Text(widget.looksOnline ? "Looking for the words…" : "Looking in Music…")
                    .monoTextStyle(.callout).foregroundStyle(MonoHue.media.label)
            case .none:
                LyricsAbsence(widget: widget)
            case .ready(let document):
                let state = widget.state
                Group {
                    // A song that begins has no position for an instant: the
                    // words wait for it at their place.
                    if document.isTimed, state.position != nil || state.canControl {
                        LyricsStage(
                            document: document, state: state, shift: widget.lyricsShift,
                            onSeek: state.canSeek ? { widget.perform(.seek(to: $0)) } : nil
                        )
                    } else {
                        PlainLyrics(document: document)
                    }
                }
                .overlay(alignment: .bottomTrailing) { LyricsFootnote(widget: widget, origin: shown.origin) }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height(for: shown.state))
    }
}

/// No words: why, and the two things that can be done about it.
private struct LyricsAbsence: View {
    let widget: NowPlayingWidget

    private var reason: LocalizedStringKey {
        if widget.importProblem == .notLyrics { return "This file holds no lyrics MONO can read." }
        if widget.importProblem == .notSaved { return "The lyrics could not be saved." }
        if widget.looksOnline { return "No lyrics were found for this song." }
        if widget.state.player == .spotify { return "Spotify does not share its lyrics." }
        // Music answers the same for words it streams and for none at all.
        return widget.mayAskPlayer
            ? "Music does not pass the lyrics of this song on to MONO."
            : "Enable the controls to read the lyrics kept in Music."
    }

    var body: some View {
        VStack(spacing: MonoSpacing.sm) {
            Text(reason).monoTextStyle(.callout).foregroundStyle(MonoHue.media.label)
            HStack(spacing: MonoSpacing.sm) {
                if let player = widget.state.player {
                    LyricsButton(symbol: "arrow.up.forward.app", action: widget.openPlayer) {
                        player == .spotify ? Text("Open Spotify") : Text("Open Music")
                    }
                }
                if widget.canImportLyrics {
                    LyricsButton(symbol: "square.and.arrow.down", action: widget.importLyrics) { Text("Import a File…") }
                        .help("An LRC or TXT file, kept on this Mac for this song")
                }
            }
        }
    }
}

/// The capsule of the Lyrics button, for what goes with it.
private struct LyricsButton<Label: View>: View {
    let symbol: String
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) {
            HStack(spacing: MonoSpacing.xs) {
                MonoIcon(symbol, scale: .micro)
                label.monoTextStyle(.captionEmphasised)
            }
            .foregroundStyle(MonoHue.media.label)
            .padding(.horizontal, MonoSpacing.md)
            .frame(height: 24)
            .background(MonoHue.media.track, in: Capsule())
        }
        .buttonStyle(.plain)
        .monoSpringy(hover: 1.05)
    }
}

private struct LyricsShiftIsOpenKey: EnvironmentKey { static let defaultValue = false }

public extension EnvironmentValues {
    /// Shows the setting of the timing at once: galleries only.
    var lyricsShiftIsOpen: Bool {
        get { self[LyricsShiftIsOpenKey.self] }
        set { self[LyricsShiftIsOpenKey.self] = newValue }
    }
}

/// Whose words these are, and the way to change them.
private struct LyricsFootnote: View {
    let widget: NowPlayingWidget
    let origin: LyricsOrigin
    @ViewState private var isShifting = false
    @Environment(\.lyricsShiftIsOpen) private var isHeldOpen

    var body: some View {
        HStack(spacing: MonoSpacing.xs) {
            if isShifting || isHeldOpen, widget.canShiftLyrics {
                shifting
            } else {
                source
            }
        }
    }

    /// Words earlier, by how much, words later.
    @ViewBuilder
    private var shifting: some View {
        MonoIconButton(symbol: "minus", label: "Words earlier", size: .small) { widget.shiftLyrics(by: -NowPlayingWidget.lyricsShiftStep) }
            .buttonRepeatBehavior(.enabled)
        Button(action: widget.resetLyricsShift) {
            Text(verbatim: LyricsShiftText.string(widget.lyricsShift))
                .monoTextStyle(.captionEmphasised).monospacedDigit().foregroundStyle(MonoHue.media.label)
                .frame(width: 52, height: 22)
        }
        .buttonStyle(.plain)
        .help("Back to the times of the file")
        .accessibilityLabel(Text("Shift of the lyrics"))
        .accessibilityValue(Text(verbatim: LyricsShiftText.string(widget.lyricsShift)))
        MonoIconButton(symbol: "plus", label: "Words later", size: .small) { widget.shiftLyrics(by: NowPlayingWidget.lyricsShiftStep) }
            .buttonRepeatBehavior(.enabled)
        MonoIconButton(symbol: "checkmark", label: "Done", size: .small) { isShifting = false }
    }

    @ViewBuilder
    private var source: some View {
        Group {
            switch origin {
            case _ where widget.importProblem != nil:
                Text("This file could not be used").monoTextStyle(.caption).foregroundStyle(MonoHue.media.label)
            case .player: EmptyView()
            case .file: Text("Your file").monoTextStyle(.caption).foregroundStyle(MonoHue.media.label)
            case .online(let credit): Text("Words: \(credit)").monoTextStyle(.caption).foregroundStyle(MonoHue.media.label)
            }
            if widget.canShiftLyrics {
                MonoIconButton(
                    symbol: "timer", label: "Adjust the timing for this song", size: .small, isActive: widget.lyricsShift != 0
                ) { isShifting = true }
            }
            if origin == .file {
                MonoIconButton(symbol: "xmark", label: "Remove your lyrics file", size: .small, action: widget.removeImportedLyrics)
            } else if widget.canImportLyrics {
                MonoIconButton(symbol: "square.and.arrow.down", label: "Import a lyrics file", size: .small, action: widget.importLyrics)
            }
        }
    }
}

/// "+0.25 s", in the user's own way of writing numbers.
enum LyricsShiftText {
    static func string(_ seconds: TimeInterval, locale: Locale = .current) -> String {
        let number = seconds.formatted(.number.precision(.fractionLength(0...2)).sign(strategy: .always(includingZero: false)).locale(locale))
        return "\(number)\u{00A0}s"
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

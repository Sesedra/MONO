// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoDesignSystem
import SwiftUI

// Views of the Now Playing widget, built from the design system's media
// components. They read their colours from the surface context, so they are
// right on the Island's black and in the menu bar popover alike; the Island
// provides the tile around them.

// MARK: - Compact

/// The level mark, and the title when the Island gives it room.
struct NowPlayingCompactView: View {
    let widget: NowPlayingWidget
    let context: IslandWidgetContext
    @Environment(\.islandIsLive) private var isLive
    @Environment(\.monoReduceMotion) private var reduceMotion

    var body: some View {
        let state = widget.state
        HStack(spacing: IslandCompactStyle.glyphSpacing) {
            // At rest the mark is a still image (uneven bars: something is
            // playing). It moves only under the pointer.
            MonoLevelIndicator(isPlaying: state.isPlaying, height: IslandCompactStyle.glyphHeight)
                .environment(\.monoReduceMotion, reduceMotion || !isLive)
            if context.width >= 96, let title = state.track?.title {
                Text(verbatim: title)
                    .font(IslandCompactStyle.labelFont)
                    .monoTextColor(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel(state))
    }

    private func accessibilityLabel(_ state: NowPlayingState) -> Text {
        guard let title = state.track?.title else { return Text("Now Playing") }
        return state.isPlaying ? Text("Now playing: \(title)") : Text("Paused: \(title)")
    }
}

// MARK: - Expanded

/// Artwork, title and artist, the position in the track, and the transport
/// controls (or the button that asks for them).
struct NowPlayingExpandedView: View {
    let widget: NowPlayingWidget
    let context: IslandWidgetContext
    @Environment(\.islandIsLive) private var isLive
    @Environment(\.monoReduceMotion) private var reduceMotion

    var body: some View {
        let state = widget.state
        VStack(spacing: 0) {
            player(state)
            if widget.isShowingLyrics {
                let shown = widget.shownLyrics
                LyricsView(lyrics: shown.state, state: state, credit: shown.credit, looksOnline: widget.looksOnline)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Now Playing")
    }

    private func player(_ state: NowPlayingState) -> some View {
        HStack(spacing: MonoSpacing.md) {
            MonoArtwork(
                image: state.artwork.map { Image(decorative: $0.image, scale: 1) },
                size: artworkSide
            )
            VStack(alignment: .leading, spacing: context.density == .compact ? 0 : 1) {
                HStack(spacing: MonoSpacing.sm) {
                    titleText(state)
                    // Says "playing" before the controls are read. Still
                    // while paused, while leaving, and with reduced motion.
                    MonoLevelIndicator(isPlaying: state.isPlaying, height: 10)
                        .environment(\.monoReduceMotion, reduceMotion || !isLive)
                }
                subtitleText(state)
                NowPlayingProgressRow(state: state) { seconds in widget.perform(.seek(to: seconds)) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: MonoSpacing.xs) {
                trailing(state)
                if widget.canShowLyrics {
                    Button { widget.toggleLyrics() } label: {
                        HStack(spacing: MonoSpacing.xs) {
                            MonoIcon("quote.bubble", scale: .micro)
                            Text("Lyrics").monoTextStyle(.captionEmphasised)
                        }
                        .foregroundStyle(widget.showsLyrics ? MonoPalette.void : MonoHue.media.label)
                        .padding(.horizontal, MonoSpacing.sm)
                        .frame(height: 20)
                        .background(widget.showsLyrics ? MonoHue.media.accent : MonoHue.media.track, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .monoSpringy(hover: 1.05)
                    .accessibilityAddTraits(widget.showsLyrics ? .isSelected : [])
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: IslandPlayerRow.height(for: context.density))
    }

    private var artworkSide: CGFloat {
        switch context.density {
        case .compact: 48
        case .regular: 60
        case .comfortable: 72
        }
    }

    private func titleText(_ state: NowPlayingState) -> some View {
        Group {
            if let title = state.track?.title {
                Text(verbatim: title)
            } else {
                // No title from the player: say at least which app is playing.
                Text(LocalizedStringKey(state.player?.displayName ?? "Now Playing"))
            }
        }
        .monoText(.title2)
        .lineLimit(1)
        .truncationMode(.tail)
    }

    @ViewBuilder
    private func subtitleText(_ state: NowPlayingState) -> some View {
        let parts = [state.track?.artist, state.track?.album].compactMap { $0 }
        Group {
            if parts.isEmpty {
                if state.track?.title != nil, let player = state.player {
                    Text(LocalizedStringKey(player.displayName))
                }
            } else {
                Text(verbatim: parts.joined(separator: " — "))
            }
        }
        .monoTextStyle(.callout)
        .foregroundStyle(MonoHue.media.label)
        .lineLimit(1)
        .truncationMode(.tail)
    }

    @ViewBuilder
    private func trailing(_ state: NowPlayingState) -> some View {
        if let unlock = widget.unlockAction {
            NowPlayingUnlockButton(action: unlock)
        } else {
            MonoTransportControls(
                isPlaying: state.isPlaying,
                size: context.density == .compact ? .compact : .regular,
                onPrevious: { widget.perform(.previous) },
                onPlayPause: { widget.perform(.playPause) },
                onNext: { widget.perform(.next) }
            )
            // Controls that cannot act look like it, and take no click.
            .disabled(!state.canControl)
            .opacity(state.canControl ? 1 : MonoOpacity.disabled)
        }
    }
}

// MARK: - Progress

/// Elapsed time, a bar and the duration. Absent when the position or the
/// duration is unknown (a stream, or Music before controls are allowed).
struct NowPlayingProgressRow: View {
    let state: NowPlayingState
    let onSeek: (TimeInterval) -> Void
    @Environment(\.islandIsLive) private var isLive

    var body: some View {
        if state.progress(at: Date()) != nil, let duration = state.track?.duration {
            if state.isPlaying && isLive {
                // Ticks once a second, and only while this view is on screen
                // and the Island is open.
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    NowPlayingProgressLine(state: state, date: timeline.date, duration: duration, onSeek: onSeek)
                }
            } else {
                NowPlayingProgressLine(state: state, date: Date(), duration: duration, onSeek: onSeek)
            }
        }
    }
}

/// One reading of the position. The bar can be dragged only when seeking is
/// really possible; the seek is sent once, when the drag ends.
private struct NowPlayingProgressLine: View {
    let state: NowPlayingState
    let date: Date
    let duration: TimeInterval
    let onSeek: (TimeInterval) -> Void
    /// Where the pointer has dragged the position to, while it is dragging.
    @ViewState private var scrubbed: Double?

    var body: some View {
        let progress = scrubbed ?? state.progress(at: date) ?? 0
        let elapsed = scrubbed.map { $0 * duration } ?? state.elapsed(at: date) ?? 0
        HStack(spacing: MonoSpacing.tight) {
            MonoTimeText(.duration(elapsed))
            Group {
                if state.canSeek {
                    MonoProgressBar(
                        value: Binding(get: { progress }, set: { scrubbed = $0 }),
                        step: duration > 0 ? min(0.25, 10 / duration) : 0.05,
                        tone: .custom(MonoHue.media.accent)
                    ) { isEditing in
                        guard !isEditing, let target = scrubbed else { return }
                        onSeek(target * duration)
                        scrubbed = nil
                    }
                } else {
                    MonoProgressBar(value: progress, tone: .custom(MonoHue.media.accent))
                }
            }
            .accessibilityLabel("Playback position")
            .accessibilityValue(Text(verbatim: "\(NowPlayingFormat.time(elapsed)) / \(NowPlayingFormat.time(duration))"))
            MonoTimeText(.duration(duration))
        }
        .frame(height: 16)
    }
}

// MARK: - Controls

/// Replaces the transport controls until the user has allowed them.
struct NowPlayingUnlockButton: View {
    let action: IslandWidgetAction

    private var help: LocalizedStringKey {
        action.id == "nowPlaying.enableControls"
            ? "macOS asks once before MONO can control this app."
            : "Open System Settings"
    }

    var body: some View {
        Button {
            action.perform()
        } label: {
            HStack(spacing: MonoSpacing.xs) {
                MonoIcon(action.symbolName, scale: .small)
                Text(LocalizedStringKey(action.title)).lineLimit(1)
            }
        }
        .buttonStyle(.mono(.secondary))
        .fixedSize()
        .disabled(!action.isEnabled)
        .help(help)
    }
}

/// The player's own row, whatever stands below it.
enum IslandPlayerRow {
    static func height(for density: IslandDensity) -> CGFloat {
        switch density {
        case .compact: 52
        case .regular: 62
        case .comfortable: 76
        }
    }
}

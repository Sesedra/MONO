// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoDesignSystem
import Observation
import SwiftUI

// The pages of the open Island. With many widgets on, a single column would
// hang far down the display: past `IslandLayout.pageHeightLimit` the rows are
// shared out between pages that slide sideways, one at a time.

/// Which page is on screen, and how far a swipe has pulled it.
@MainActor
@Observable
public final class IslandPager {
    public internal(set) var page = 0
    public internal(set) var count = 1
    /// Points the strip is displaced by a swipe in progress.
    public internal(set) var drag: CGFloat = 0
    @ObservationIgnored var onSelect: (@MainActor (Int) -> Void)?
    /// The strip on screen. Told directly, so that following a swipe is not
    /// the business of any SwiftUI view.
    @ObservationIgnored weak var strip: IslandPageStripView?

    public init() {}

    /// The strip follows the fingers.
    func pull(by distance: CGFloat) {
        guard drag != distance else { return }
        drag = distance
        strip?.place(animated: false)
    }

    /// Comes to rest on a page.
    func settle(on page: Int) {
        if self.page != page { self.page = page }
        if drag != 0 { drag = 0 }
        strip?.place(animated: true)
    }
}

/// Reads two-finger swipes and wheel notches. No views, no clock: testable.
struct IslandPageScroll {
    enum Phase: Sendable { case began, changed, ended, cancelled, momentum, wheel, other }

    struct Input {
        var phase: Phase
        /// As the system gives them: the direction the content should move in.
        var deltaX: CGFloat
        var deltaY: CGFloat
        var time: TimeInterval
    }

    enum Outcome: Equatable {
        case ignored
        /// The strip follows the fingers.
        case dragged(CGFloat)
        /// The fingers left: go to this page (possibly the same one).
        case settled(Int)
    }

    /// Movement before a swipe is called horizontal or vertical.
    static let decisionDistance: CGFloat = 4
    /// Share of a page after which a slow swipe turns it.
    static let turningShare: CGFloat = 0.28
    /// Points per second above which a short flick turns it.
    static let flickSpeed: CGFloat = 350
    /// One notch, one page: a wheel sends several events per gesture.
    static let wheelPause: TimeInterval = 0.3

    private enum Tracking { case idle, undecided, horizontal, vertical }
    private var tracking = Tracking.idle
    private var travel = CGSize.zero
    private var speed: CGFloat = 0
    private var lastTime: TimeInterval = 0
    private var lastWheel: TimeInterval = -.infinity

    mutating func reset() { tracking = .idle }

    mutating func handle(_ input: Input, page: Int, count: Int, stride: CGFloat) -> Outcome {
        guard count > 1, stride > 0 else {
            tracking = .idle
            return .ignored
        }
        switch input.phase {
        case .began:
            tracking = .undecided
            travel = .zero
            speed = 0
            lastTime = input.time
            return follow(input, page: page, count: count, stride: stride)
        case .changed:
            return follow(input, page: page, count: count, stride: stride)
        case .ended, .cancelled:
            let wasHorizontal = tracking == .horizontal
            tracking = .idle
            guard wasHorizontal else { return .ignored }
            guard input.phase == .ended else { return .settled(page) }
            // Fingers that stopped before they left were not flicking.
            let flick = input.time - lastTime < 0.1 ? speed : 0
            var target = page
            if travel.width < -stride * Self.turningShare || (flick < -Self.flickSpeed && travel.width < 0) {
                target += 1
            } else if travel.width > stride * Self.turningShare || (flick > Self.flickSpeed && travel.width > 0) {
                target -= 1
            }
            return .settled(min(max(target, 0), count - 1))
        case .wheel:
            let delta = abs(input.deltaX) > abs(input.deltaY) ? input.deltaX : input.deltaY
            guard delta != 0, input.time - lastWheel >= Self.wheelPause else { return .ignored }
            let target = min(max(page + (delta < 0 ? 1 : -1), 0), count - 1)
            guard target != page else { return .ignored }
            lastWheel = input.time
            return .settled(target)
        case .momentum, .other:
            return .ignored
        }
    }

    private mutating func follow(_ input: Input, page: Int, count: Int, stride: CGFloat) -> Outcome {
        guard tracking == .undecided || tracking == .horizontal else { return .ignored }
        travel.width += input.deltaX
        travel.height += input.deltaY
        let elapsed = input.time - lastTime
        if elapsed > 0 {
            speed = speed * 0.4 + input.deltaX / elapsed * 0.6
            lastTime = input.time
        }
        if tracking == .undecided {
            guard max(abs(travel.width), abs(travel.height)) >= Self.decisionDistance else { return .ignored }
            guard abs(travel.width) > abs(travel.height) else {
                tracking = .vertical
                return .ignored
            }
            tracking = .horizontal
        }
        let isAgainstEdge = (page == 0 && travel.width > 0) || (page == count - 1 && travel.width < 0)
        // Nothing beyond the last page: it resists.
        let offset = isAgainstEdge ? travel.width * 0.2 : travel.width
        return .dragged(min(max(offset, -stride), stride))
    }
}

extension IslandPageScroll.Input {
    init(_ event: NSEvent) {
        let phase: IslandPageScroll.Phase
        if event.momentumPhase != [] {
            phase = .momentum
        } else if event.phase.contains(.began) {
            phase = .began
        } else if event.phase.contains(.changed) {
            phase = .changed
        } else if event.phase.contains(.ended) {
            phase = .ended
        } else if event.phase.contains(.cancelled) {
            phase = .cancelled
        } else {
            phase = event.phase == [] ? .wheel : .other
        }
        self.init(phase: phase, deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY, time: event.timestamp)
    }
}

// MARK: - Views

/// A page that is not on screen is still: no looping drawing, no clicks,
/// nothing for VoiceOver to land on.
struct IslandPagePresence: ViewModifier {
    let pager: IslandPager
    let index: Int
    @Environment(\.islandIsLive) private var isLive

    func body(content: Content) -> some View {
        let isCurrent = pager.page == index
        content
            .environment(\.islandIsLive, isLive && isCurrent)
            .allowsHitTesting(isCurrent)
            .accessibilityHidden(!isCurrent)
    }
}

/// One dot per page, the current one drawn out. A click goes to that page.
struct IslandPageDots: View {
    let pager: IslandPager
    @Environment(\.monoTheme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<pager.count, id: \.self) { index in
                let isCurrent = index == pager.page
                Button { pager.onSelect?(index) } label: {
                    IslandPageDot(index: index, page: pager.page, color: isCurrent ? theme.textPrimary : theme.textTertiary)
                        .frame(
                            width: IslandPageDotGeometry.width(of: index, on: pager.page), height: IslandLayout.pageDotsHeight
                        )
                        .padding(.horizontal, MonoSpacing.xs)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: IslandLayout.pageDotsHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Pages"))
        .accessibilityValue(Text("Page \(pager.page + 1) of \(pager.count)"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: pager.onSelect?(pager.page + 1)
            case .decrement: pager.onSelect?(pager.page - 1)
            @unknown default: break
            }
        }
    }
}

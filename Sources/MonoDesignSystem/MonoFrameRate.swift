// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import QuartzCore

/// How many frames a movement is worth. A Core Animation that says nothing
/// runs at the display's full rate, 120 times a second on ProMotion, for as
/// long as it lasts: fine for the answer to a click, a waste for a wave that
/// never stops. The call site names the kind of movement:
///
///     animation.monoFrameRate(.loop)
///
/// It is a request. The system arbitrates between everything on the display
/// and lowers the rate itself (Low Power Mode, heat, a 60 Hz display), and the
/// animation keeps its request when its window changes display: so a request
/// holds for any display, and never depends on the one it was made on.
///
/// Rules checked on macOS 26.7 with Core Animation's own renderer (`FrameRateTests`):
/// - every rate asked for divides both 60 and 120, for even frames on both;
/// - the preferred rate is always given: 8 to 15 without one ran at 40;
/// - in a `CAAnimationGroup` the group's request counts, not its children's;
/// - one animation without a request, on screen at the same time, takes the
///   renderer back to the full rate: every loop needs its call.
///
/// Discrete keyframes (a sprite's pictures) ask for no frame between two
/// values and need nothing. SwiftUI animations offer no such request.
public enum MonoFrameRate: Equatable, Sendable {
    /// Short, and caused by the hand or an event: a press, a selection that
    /// glides, a burst. The display's own rate, whatever it is.
    case answer
    /// Quick, but not under the hand: rain, a light that sweeps, a gauge going
    /// to its new value. 60 a second.
    case glide
    /// Small or soft, and without end: level bars, waves, a breathing light, a
    /// hop. 30 a second: up to 60 points a second, that is 2 points a frame.
    /// A hard-edged mark that goes faster is a `glide`.
    case loop
    /// A slow line that only says how much is left or done: the lowest rate at
    /// which its end never jumps a whole pixel of a Retina display.
    /// - Parameters:
    ///   - points: how far the end travels.
    ///   - seconds: in how long.
    case countdown(points: CGFloat, over: TimeInterval)

    /// Divisors of 60 and of 120.
    static let countdownRates: [Float] = [5, 10, 15, 20, 30, 60]

    /// What is asked of Core Animation.
    public var range: CAFrameRateRange {
        switch self {
        case .answer:
            return .default
        case .glide:
            return CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        case .loop:
            return CAFrameRateRange(minimum: 24, maximum: 40, preferred: 30)
        case .countdown(let points, let seconds):
            // Two pixels to a point: the finest display, since the window may
            // go to one. On an ordinary display the step is half a pixel.
            let pixels = seconds > 0 ? Float(abs(points) * 2 / seconds) : 0
            let rate = Self.countdownRates.first { $0 >= pixels } ?? 60
            return CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
        }
    }
}

public extension CAAnimation {
    /// Asks for the frames this kind of movement is worth. On a group, call it
    /// on the group. Before `add(_:forKey:)`, which copies the animation.
    func monoFrameRate(_ kind: MonoFrameRate) { preferredFrameRateRange = kind.range }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import MonoCore

public enum IslandState: Equatable, Sendable {
    /// The module is off. No window exists.
    case disabled
    /// Nothing is on screen: the user hid it, no display can host it, or the
    /// Island is in an on-demand mode and nobody summoned it.
    case hidden
    /// At rest, showing nothing. In notch mode it is exactly the housing.
    case idle
    /// At rest, showing the compact widgets.
    case compact
    /// The pointer is over it and it has not opened (yet).
    case hover
    /// Open because the pointer is there. Closes when the pointer leaves.
    case expanded
    /// Open and staying open wherever the pointer is.
    case pinned
    /// Showing a transient activity chosen by the `ActivityArbiter`.
    case activity(ActivityRequest)
    /// Closing: the open surface is still there while its content fades.
    /// Lasts one timer and can be reversed.
    case dismissing

    public var isVisible: Bool {
        switch self {
        case .disabled, .hidden: false
        default: true
        }
    }

    /// Open and usable: `expanded` or `pinned`.
    public var isOpen: Bool { self == .expanded || self == .pinned }

    /// The open surface is on screen: open, or on its way out.
    public var showsOpenSurface: Bool { isOpen || self == .dismissing }
}

public extension IslandState {
    /// The state's name, for logs. An activity is reduced to its kind: its
    /// title and value can be a track name or the title of a calendar event,
    /// and those never go to the system log.
    var logDescription: String {
        switch self {
        case .activity(let request): "activity(\(request.kind.rawValue))"
        default: String(describing: self)
        }
    }
}

/// What the current display and mode allow the Island to be.
public enum IslandPresence: Equatable, Sendable {
    /// No display can host it (or the mode has no panel). Always hidden.
    case none
    /// No resting surface: it appears for activities and when summoned, then
    /// goes back to hidden.
    case onDemand
    /// It rests on screen (`idle` or `compact`).
    case resting
}

public enum IslandOpenTrigger: String, CaseIterable, Sendable, PreferenceValue {
    case hover
    case click
}

public enum IslandRestingStyle: String, CaseIterable, Sendable, PreferenceValue {
    /// Rest as `idle`: invisible in notch mode, a blank tab in floating mode.
    case minimal
    /// Rest as `compact`: the compact widgets are always visible.
    case compact
}

public struct IslandConfiguration: Equatable, Sendable {
    /// Bounds of the user-facing settings, in their units.
    public static let hoverDelayRange = 0...600
    public static let defaultHoverDelay = 110
    public static let activityDurationRange = 1.5...6.0
    public static let defaultActivityDuration = 2.8

    public var openTrigger: IslandOpenTrigger = .hover
    public var restingStyle: IslandRestingStyle = .compact
    /// How long the pointer must rest before a hover opens the Island. This is
    /// intent detection (crossing the notch on the way to a menu must not open
    /// it), not a decorative delay. A click always opens immediately.
    public var hoverIntentDelay: Duration = .milliseconds(IslandConfiguration.defaultHoverDelay)
    /// A pointer that slips off a hovered Island and comes back within this
    /// time never left, as far as the Island is concerned.
    public var hoverExitGrace: Duration = .milliseconds(90)
    /// Grace period after the pointer leaves an open Island.
    public var collapseDelay: Duration = .milliseconds(220)
    /// Length of `dismissing`: the content fade that precedes the shrink.
    public var dismissDuration: Duration = .milliseconds(160)
    /// Used for activities that do not ask for a duration of their own.
    public var activityDuration: Duration = .milliseconds(2800)

    public init() {}
}

public enum IslandTimer: Hashable, Sendable {
    case hoverIntent
    case hoverExit
    case collapse
    case dismiss
    /// One timer per activity, so a timer that fires late for an activity
    /// that was replaced meanwhile can be told apart and ignored.
    case activity(UUID)
}

public enum IslandEvent: Equatable, Sendable {
    /// The module started.
    case enabled(IslandPresence)
    case disabled
    /// Displays, mode or menu bar visibility changed what the Island can be.
    case presenceChanged(IslandPresence)
    case configurationChanged(IslandConfiguration)
    /// The user asked to hide the Island until further notice.
    case dismiss
    case restore
    case pointerEntered
    case pointerExited
    /// The pointer is over the Island and moving fast: it is passing through.
    case pointerTravelling
    case clicked
    /// Keyboard shortcut or command: open (pinned) if closed, close if open.
    case toggleExpanded
    /// Open pinned, whatever the current state. Never closes.
    case summon
    /// The pin control.
    case setPinned(Bool)
    /// Close now (Escape, the settings button).
    case collapse
    case timerFired(IslandTimer)
    /// The arbiter's current activity changed. `nil`: nothing to show.
    case activityChanged(ActivityRequest?)
    case systemWillSleep
    /// The user is driving the open Island: it was opened from the keyboard
    /// (its shortcut, a command), or a mouse button went down inside it.
    /// Ignored unless the Island is open.
    case userEngaged
    /// The user turned to something else: a click outside the Island, another
    /// application coming forward, another MONO surface taking the keyboard.
    case userTurnedAway
}

public enum IslandEffect: Equatable, Sendable {
    case startTimer(IslandTimer, Duration)
    case cancelTimer(IslandTimer)
    /// The activity's time is up (or the user took over): tell the arbiter.
    case finishActivity(UUID)
}

/// The Island's behaviour as a pure state machine: events in, new state and
/// effects out. No clocks, no windows, no arbiter — the controller executes
/// the effects and feeds timer expirations and arbiter changes back as events.
public struct IslandStateMachine: Equatable, Sendable {
    private enum HoverIntent: Equatable, Sendable {
        /// No intent timer is running.
        case none
        /// The timer is running.
        case pending
        /// The timer fired while the pointer had briefly slipped off.
        case elapsed
    }

    public private(set) var state: IslandState = .disabled
    public private(set) var configuration: IslandConfiguration
    public private(set) var isPointerInside = false
    public private(set) var presence: IslandPresence = .none
    /// The activity whose time is running, on screen or not.
    public private(set) var activity: ActivityRequest?
    /// The user asked to hide the Island; it stays hidden until restored or summoned.
    public private(set) var isUserDismissed = false
    /// The user is driving the open Island, so a key press may be meant for
    /// it. This is the only condition under which MONO takes Escape from the
    /// application in front (decision D21).
    ///
    /// True from `userEngaged`, or from a click on the Island that opens it or
    /// lands on it while open; false again as soon as the pointer leaves the
    /// Island, the user turns away (`userTurnedAway`), or the Island stops
    /// being open for any reason. An Island that merely opened under the
    /// pointer, or that was pinned and then left, is never engaged.
    public private(set) var isKeyboardEngaged = false
    private var isEnabled = false
    private var hoverIntent = HoverIntent.none
    /// True when `dismissing` began because the pointer left: coming back
    /// reopens. An explicit close (Escape, toggle) is not undone by the pointer.
    private var isDismissalPointerReversible = false

    public init(configuration: IslandConfiguration = IslandConfiguration()) {
        self.configuration = configuration
    }

    /// Where the Island goes when nothing is happening.
    private var resting: IslandState {
        guard isEnabled else { return .disabled }
        guard presence == .resting, !isUserDismissed else { return .hidden }
        return configuration.restingStyle == .compact ? .compact : .idle
    }

    private var isAtRest: Bool { state == .idle || state == .compact }

    /// Something may be put on screen (an activity, the open Island).
    private var canAppear: Bool { isEnabled && presence != .none && !isUserDismissed }

    private static let interactionTimers: [IslandEffect] = [
        .cancelTimer(.hoverIntent), .cancelTimer(.hoverExit), .cancelTimer(.collapse), .cancelTimer(.dismiss),
    ]

    public mutating func handle(_ event: IslandEvent) -> [IslandEffect] {
        let effects = transition(event)
        // Engagement never outlives the open state, whichever way out was
        // taken. Done here, outside the switch, so no transition can forget
        // it: this is what gives Escape back on every path.
        if !state.isOpen { isKeyboardEngaged = false }
        return effects
    }

    private mutating func transition(_ event: IslandEvent) -> [IslandEffect] {
        var effects: [IslandEffect] = []

        switch event {
        case .enabled(let newPresence):
            isEnabled = true
            presence = newPresence
            isPointerInside = false
            hoverIntent = .none
            state = resting

        case .disabled:
            effects += Self.interactionTimers
            if let activity { effects.append(.cancelTimer(.activity(activity.id))) }
            activity = nil
            isEnabled = false
            isPointerInside = false
            isUserDismissed = false
            hoverIntent = .none
            presence = .none
            state = .disabled

        case .presenceChanged(let newPresence):
            guard isEnabled else { break }
            presence = newPresence
            if newPresence == .none {
                forgetPointer()
                state = .hidden
                effects += Self.interactionTimers
            } else {
                switch state {
                case .hidden, .idle, .compact:
                    state = resting
                case .hover where !resting.isVisible:
                    forgetPointer()
                    state = resting
                    effects += [.cancelTimer(.hoverIntent), .cancelTimer(.hoverExit)]
                default:
                    // Open, closing or showing an activity: it finishes what it
                    // is doing and lands on the new resting state by itself.
                    break
                }
            }

        case .configurationChanged(let newConfiguration):
            configuration = newConfiguration
            guard isEnabled else { break }
            if isAtRest { state = resting }

        case .dismiss:
            guard isEnabled else { break }
            isUserDismissed = true
            forgetPointer()
            state = .hidden
            effects += Self.interactionTimers

        case .restore:
            guard isEnabled else { break }
            isUserDismissed = false
            if state == .hidden { state = resting }

        case .pointerEntered:
            guard state.isVisible else { break }
            isPointerInside = true
            effects += [.cancelTimer(.collapse), .cancelTimer(.hoverExit)]
            switch state {
            case .idle, .compact:
                state = .hover
                armHoverIntent(&effects)
            case .hover:
                // Back within the exit grace.
                switch hoverIntent {
                case .elapsed where configuration.openTrigger == .hover:
                    open(as: .expanded, &effects)
                case .none:
                    armHoverIntent(&effects)
                case .pending, .elapsed:
                    break
                }
            case .dismissing where isDismissalPointerReversible:
                state = .expanded
                effects.append(.cancelTimer(.dismiss))
            default:
                break
            }

        case .pointerExited:
            guard state.isVisible else { break }
            isPointerInside = false
            // Leaving the Island is turning away from it.
            isKeyboardEngaged = false
            switch state {
            case .hover:
                // Not at rest yet: a brief exit-and-return must not count.
                effects.append(.startTimer(.hoverExit, configuration.hoverExitGrace))
            case .expanded:
                effects.append(.startTimer(.collapse, configuration.collapseDelay))
            default:
                break
            }

        case .pointerTravelling:
            // Still moving fast: the pointer has not settled, so the wait
            // starts again. A pointer that crosses the Island never opens it,
            // however long the crossing takes.
            guard state == .hover, isPointerInside, configuration.openTrigger == .hover, hoverIntent != .none
            else { break }
            armHoverIntent(&effects)

        case .clicked:
            guard isEnabled else { break }
            switch state {
            case .idle, .compact, .hover, .activity:
                open(as: .expanded, &effects)
            case .dismissing:
                state = .expanded
                effects.append(.cancelTimer(.dismiss))
            default:
                // Clicks inside an open Island belong to its controls.
                break
            }
            if state.isVisible {
                // A click is proof of where the pointer is, even when AppKit
                // sent no entered event first (a window that appears under a
                // stationary pointer gets none): the next exit then starts
                // the collapse grace like any other (QA-I3).
                isPointerInside = true
            }
            if state.isOpen { isKeyboardEngaged = true }

        case .toggleExpanded:
            guard isEnabled else { break }
            if state.isOpen {
                beginDismissal(byPointer: false, &effects)
            } else if presence != .none {
                // Summoned from elsewhere: the pointer is not here to hold it open.
                isUserDismissed = false
                open(as: .pinned, &effects)
            }

        case .summon:
            guard isEnabled, presence != .none, state != .pinned else { break }
            isUserDismissed = false
            open(as: .pinned, &effects)

        case .setPinned(true):
            guard state == .expanded || state == .dismissing else { break }
            state = .pinned
            effects += [.cancelTimer(.collapse), .cancelTimer(.dismiss)]

        case .setPinned(false):
            guard state == .pinned else { break }
            state = .expanded
            if !isPointerInside {
                effects.append(.startTimer(.collapse, configuration.collapseDelay))
            }

        case .collapse:
            guard state.isOpen else { break }
            beginDismissal(byPointer: false, &effects)

        case .timerFired(.hoverIntent):
            guard state == .hover, configuration.openTrigger == .hover, hoverIntent == .pending else { break }
            if isPointerInside {
                open(as: .expanded, &effects)
            } else {
                hoverIntent = .elapsed
            }

        case .timerFired(.hoverExit):
            guard state == .hover, !isPointerInside else { break }
            hoverIntent = .none
            state = resting
            effects.append(.cancelTimer(.hoverIntent))

        case .timerFired(.collapse):
            guard state == .expanded, !isPointerInside else { break }
            beginDismissal(byPointer: true, &effects)

        case .timerFired(.dismiss):
            guard state == .dismissing else { break }
            if let activity, canAppear {
                // An activity arrived while the Island was open and its time
                // is not up: it gets what is left of it.
                hoverIntent = .none
                state = .activity(activity)
            } else {
                // Closed under the pointer: highlight, but do not reopen.
                state = settledState()
            }

        case .timerFired(.activity(let id)):
            // A timer for an activity that was replaced meanwhile is ignored.
            guard activity?.id == id else { break }
            effects += [.cancelTimer(.activity(id)), .finishActivity(id)]
            endActivity(&effects)

        case .activityChanged(nil):
            guard let current = activity else { break }
            effects.append(.cancelTimer(.activity(current.id)))
            endActivity(&effects)

        case .activityChanged(let request?):
            guard isEnabled, request.id != activity?.id else { break }
            if let previous = activity { effects.append(.cancelTimer(.activity(previous.id))) }
            activity = request
            // The clock runs whether or not the activity can be shown, so the
            // arbiter's queue always drains.
            effects.append(.startTimer(.activity(request.id), request.duration ?? configuration.activityDuration))
            switch state {
            case .idle, .compact, .hover, .activity:
                show(request, &effects)
            case .hidden where canAppear:
                show(request, &effects)
            default:
                // Open or closing: never interrupted. Hidden by the user or
                // with no display: stays hidden.
                break
            }

        case .systemWillSleep:
            guard isEnabled else { break }
            forgetPointer()
            if let current = activity {
                effects += [.cancelTimer(.activity(current.id)), .finishActivity(current.id)]
                activity = nil
            }
            effects += Self.interactionTimers
            if state.isVisible { state = resting }

        case .userEngaged:
            guard state.isOpen else { break }
            isKeyboardEngaged = true

        case .userTurnedAway:
            isKeyboardEngaged = false
        }

        return effects
    }

    // MARK: Helpers

    private mutating func forgetPointer() {
        isPointerInside = false
        hoverIntent = .none
    }

    private mutating func armHoverIntent(_ effects: inout [IslandEffect]) {
        guard configuration.openTrigger == .hover else {
            hoverIntent = .none
            return
        }
        hoverIntent = .pending
        effects.append(.startTimer(.hoverIntent, configuration.hoverIntentDelay))
    }

    private mutating func open(as target: IslandState, _ effects: inout [IslandEffect]) {
        if case .activity(let request) = state {
            // The user took over from the activity on screen: it is done.
            effects += [.cancelTimer(.activity(request.id)), .finishActivity(request.id)]
            activity = nil
        }
        hoverIntent = .none
        state = target
        effects += Self.interactionTimers
    }

    private mutating func beginDismissal(byPointer: Bool, _ effects: inout [IslandEffect]) {
        isDismissalPointerReversible = byPointer
        state = .dismissing
        effects += [.cancelTimer(.collapse), .startTimer(.dismiss, configuration.dismissDuration)]
    }

    /// Rest, or `hover` when the pointer is still over a resting surface.
    private mutating func settledState() -> IslandState {
        let rest = resting
        hoverIntent = .none
        guard rest.isVisible else {
            isPointerInside = false
            return rest
        }
        return isPointerInside ? .hover : rest
    }

    private mutating func show(_ request: ActivityRequest, _ effects: inout [IslandEffect]) {
        hoverIntent = .none
        state = .activity(request)
        effects += [.cancelTimer(.hoverIntent), .cancelTimer(.hoverExit)]
    }

    private mutating func endActivity(_ effects: inout [IslandEffect]) {
        activity = nil
        guard case .activity = state else { return }
        state = settledState()
        // The pointer was waiting over the activity: let the hover proceed.
        if state == .hover { armHoverIntent(&effects) }
    }
}

/// Tells a pointer that is passing over the Island from one that is settling
/// on it, from successive positions. Pure: the caller supplies the samples.
public struct IslandPointerMotion: Equatable, Sendable {
    /// Above this speed, in points per second, the pointer is travelling.
    public static let travellingSpeed: CGFloat = 900
    /// Samples further apart than this are unrelated: the pointer paused.
    public static let maximumSampleGap: TimeInterval = 0.2

    private var lastLocation: CGPoint?
    private var lastTime: TimeInterval = 0

    public init() {}

    public mutating func reset() {
        lastLocation = nil
        lastTime = 0
    }

    /// Records a position and returns whether the pointer is travelling.
    /// The first sample, and one that follows a pause, never count.
    public mutating func record(_ location: CGPoint, at time: TimeInterval) -> Bool {
        defer {
            lastLocation = location
            lastTime = time
        }
        guard let lastLocation else { return false }
        let elapsed = time - lastTime
        guard elapsed > 0, elapsed <= Self.maximumSampleGap else { return false }
        let distance = hypot(location.x - lastLocation.x, location.y - lastLocation.y)
        return distance / elapsed > Self.travellingSpeed
    }
}

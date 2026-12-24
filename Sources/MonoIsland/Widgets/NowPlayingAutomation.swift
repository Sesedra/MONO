// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreServices
import Foundation
import MonoCore
import os

// Apple events to Music and Spotify: the only public way to control another
// player, read its position and fetch its artwork. Every call here needs the
// user's Automation consent for that player. See docs/integrations.md.
//
// Three rules make this safe:
// 1. The target is always a process identifier of an app that is already
//    running, so an event can never launch a player.
// 2. Every event is sent with `kAEDoNotPromptForUserConsent`: a send can fail
//    for lack of consent, it can never show a prompt. The consent prompt
//    appears from one place only, `access(to:askingUser: true)`, which the
//    user triggers with "Enable Controls".
// 3. Nothing runs on the main thread: a slow or hung player cannot freeze the
//    Island.

/// A running player.
public struct PlayerTarget: Equatable, Sendable {
    public let player: MediaPlayerID
    public let processIdentifier: pid_t

    public init(player: MediaPlayerID, processIdentifier: pid_t) {
        self.player = player
        self.processIdentifier = processIdentifier
    }
}

public enum PlayerCommandResult: Equatable, Sendable {
    case sent
    /// The system refused for lack of Automation consent.
    case notPermitted
    case failed
}

/// Talks to a running player. The real implementation sends Apple events;
/// tests record the calls.
public protocol PlayerAutomating: Sendable {
    /// Reads the Automation consent for `target`. With `askingUser` the system
    /// may show its consent prompt and this returns once the user has answered.
    func access(to target: PlayerTarget, askingUser: Bool) async -> MediaControlAccess
    func send(_ command: MediaCommand, to target: PlayerTarget) async -> PlayerCommandResult
    /// Seconds into the current track.
    func position(of target: PlayerTarget) async -> TimeInterval?
    /// The player's state and current track, for when no notification has been seen yet.
    func snapshot(of target: PlayerTarget) async -> PlayerUpdate?
    /// Encoded image bytes of the current track's artwork, straight from the
    /// player's reply (no network). `nil` when the player has none to give.
    func artworkData(of target: PlayerTarget) async -> Data?
    /// The lyrics the player holds for the current track (no network).
    func lyrics(of target: PlayerTarget) async -> String?
}

public extension PlayerAutomating {
    func lyrics(of target: PlayerTarget) async -> String? { nil }
}

// MARK: - Event construction (pure)

/// Builds the Apple events MONO sends. Nothing here sends anything.
///
/// Codes for Music were read from its scripting definition on disk
/// (`Music.app/Contents/Resources/com.apple.Music.sdef`). Codes for Spotify
/// come from its published dictionary and could not be checked on the build
/// Mac, where Spotify is not installed.
enum PlayerAppleEvents {
    static func code(_ string: String) -> FourCharCode {
        string.utf8.prefix(4).reduce(FourCharCode(0)) { ($0 << 8) | FourCharCode($1) }
    }

    static let directObject = code("----")
    static let errorNumber = code("errn")
    static let coreSuite = code("core")
    static let getData = code("getd")
    static let setData = code("setd")
    static let dataKeyword = code("data")

    static let currentTrack = code("pTrk")
    static let playerPosition = code("pPos")
    static let playerState = code("pPlS")
    static let statePlaying = code("kPSP")
    static let statePaused = code("kPSp")
    static let stateStopped = code("kPSS")
    static let name = code("pnam")
    static let artist = code("pArt")
    static let album = code("pAlb")
    static let duration = code("pDur")
    static let artworkClass = code("cArt")
    static let rawData = code("pRaw")
    static let streamTitle = code("pStT")
    static let lyrics = code("pLyr")

    static func suite(for player: MediaPlayerID) -> FourCharCode {
        switch player {
        case .music: code("hook")
        case .spotify: code("spfy")
        }
    }

    /// Property holding a stable identifier of a track.
    static func trackIdentifier(for player: MediaPlayerID) -> FourCharCode {
        switch player {
        case .music: code("pPIS") // persistent ID, hexadecimal text
        case .spotify: code("ID  ") // "spotify:track:…"
        }
    }

    /// Event identifier of a transport command. `nil` for seeking, which is a
    /// property write, not a command.
    static func commandID(for command: MediaCommand, player: MediaPlayerID) -> FourCharCode? {
        switch command {
        case .playPause: return code("PlPs")
        case .next: return code("Next")
        case .previous:
            // Music's "back track" restarts the track, or goes to the previous
            // one when already at the start: what its own button does.
            return player == .music ? code("Back") : code("Prev")
        case .seek: return nil
        }
    }

    static func address(_ target: PlayerTarget) -> NSAppleEventDescriptor {
        NSAppleEventDescriptor(processIdentifier: target.processIdentifier)
    }

    static func event(_ eventClass: FourCharCode, _ eventID: FourCharCode, to target: PlayerTarget) -> NSAppleEventDescriptor {
        NSAppleEventDescriptor(
            eventClass: eventClass, eventID: eventID, targetDescriptor: address(target),
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID)
        )
    }

    /// `property <code> of <container>`; the container defaults to the application.
    static func property(_ property: FourCharCode, of container: NSAppleEventDescriptor? = nil) -> NSAppleEventDescriptor? {
        specifier(
            desiredClass: code("prop"), container: container, form: code("prop"),
            key: NSAppleEventDescriptor(typeCode: property)
        )
    }

    /// `<class> <index> of <container>`, one-based.
    static func element(_ elementClass: FourCharCode, index: Int32, of container: NSAppleEventDescriptor?) -> NSAppleEventDescriptor? {
        specifier(
            desiredClass: elementClass, container: container, form: code("indx"),
            key: NSAppleEventDescriptor(int32: index)
        )
    }

    private static func specifier(
        desiredClass: FourCharCode, container: NSAppleEventDescriptor?, form: FourCharCode, key: NSAppleEventDescriptor
    ) -> NSAppleEventDescriptor? {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: desiredClass), forKeyword: code("want"))
        record.setDescriptor(container ?? NSAppleEventDescriptor.null(), forKeyword: code("from"))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: form), forKeyword: code("form"))
        record.setDescriptor(key, forKeyword: code("seld"))
        return record.coerce(toDescriptorType: code("obj "))
    }

    static func command(_ command: MediaCommand, to target: PlayerTarget) -> NSAppleEventDescriptor? {
        if case .seek(let seconds) = command {
            guard let position = property(playerPosition) else { return nil }
            let event = event(coreSuite, setData, to: target)
            event.setParam(position, forKeyword: directObject)
            event.setParam(NSAppleEventDescriptor(double: max(0, seconds)), forKeyword: dataKeyword)
            return event
        }
        guard let id = commandID(for: command, player: target.player) else { return nil }
        return event(suite(for: target.player), id, to: target)
    }

    static func get(_ specifier: NSAppleEventDescriptor?, from target: PlayerTarget) -> NSAppleEventDescriptor? {
        guard let specifier else { return nil }
        let event = event(coreSuite, getData, to: target)
        event.setParam(specifier, forKeyword: directObject)
        return event
    }

    /// Music's persistent ID is hexadecimal text in the dictionary and a
    /// signed 64-bit number in the notification. Bring the first to the second.
    static func musicPersistentID(fromHex hex: String) -> NSNumber? {
        guard let bits = UInt64(hex, radix: 16) else { return nil }
        return NSNumber(value: Int64(bitPattern: bits))
    }
}

// MARK: - Consent

/// Asks the system about a player's consent: one question at a time for each
/// player, however many ask, on a thread of its own. A player that never
/// answers costs that one thread and nothing else: those who wait are told
/// "unknown" after a moment, and the next to ask join the same question.
final class PlayerConsentQuestions: Sendable {
    struct Key: Hashable, Sendable {
        let process: pid_t
        let prompts: Bool
    }

    static let shared = PlayerConsentQuestions()

    private typealias Waiter = CheckedContinuation<MediaControlAccess, Never>
    private let waiting = OSAllocatedUnfairLock(initialState: [Key: [UUID: Waiter]]())

    /// Questions the system has not answered yet.
    var pendingCount: Int { waiting.withLock { $0.count } }

    func ask(
        _ key: Key, timeout: TimeInterval?, _ question: @escaping @Sendable () -> MediaControlAccess
    ) async -> MediaControlAccess {
        let id = UUID()
        return await withCheckedContinuation { waiter in
            let isFirst = waiting.withLock { state in
                let isFirst = state[key] == nil
                state[key, default: [:]][id] = waiter
                return isFirst
            }
            if isFirst {
                let thread = Thread { [self] in
                    let answer = question()
                    let answered = waiting.withLock { $0.removeValue(forKey: key) } ?? [:]
                    for waiter in answered.values { waiter.resume(returning: answer) }
                }
                thread.name = "studio.sedra.mono.nowplaying.consent"
                thread.qualityOfService = .userInitiated
                thread.start()
            }
            guard let timeout else { return }
            Task { [self] in
                try? await Task.sleep(for: .seconds(timeout))
                let late = waiting.withLock { $0[key]?.removeValue(forKey: id) }
                late?.resume(returning: .unknown)
            }
        }
    }
}

// MARK: - The real thing

/// Sends Apple events to a running player, off the main thread.
public final class AppleEventPlayerAutomation: PlayerAutomating {
    /// Serial: events to a player go out in the order they were asked for.
    private let queue = DispatchQueue(label: "studio.sedra.mono.nowplaying.appleevents", qos: .userInitiated)
    /// Seconds to wait for a player's reply before giving up.
    private static let timeout: TimeInterval = 2

    public init() {}

    private func onQueue<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }

    public func access(to target: PlayerTarget, askingUser: Bool) async -> MediaControlAccess {
        let work: @Sendable () -> MediaControlAccess = {
            let address = PlayerAppleEvents.address(target)
            let wildcard = PlayerAppleEvents.code("****")
            // Sends no event. Shows the consent prompt only when `askingUser`.
            // `aeDesc` points inside `address`, which must outlive the call.
            let status: OSStatus = withExtendedLifetime(address) {
                guard let descriptor = address.aeDesc else { return OSStatus(procNotFound) }
                return AEDeterminePermissionToAutomateTarget(descriptor, wildcard, wildcard, askingUser)
            }
            switch Int(status) {
            case Int(noErr): return .granted
            case Int(errAEEventWouldRequireUserConsent): return .notDetermined
            case Int(errAEEventNotPermitted): return .denied
            default: return .unknown // procNotFound: the player has just quit
            }
        }
        // Never on the serial queue, and never on a shared one: with a player
        // that does not answer, this call waits for good (seen on a real Mac).
        // The prompt, too, can stay up for as long as the user likes.
        return await PlayerConsentQuestions.shared.ask(
            PlayerConsentQuestions.Key(process: target.processIdentifier, prompts: askingUser),
            timeout: askingUser ? nil : 3, work
        )
    }

    public func send(_ command: MediaCommand, to target: PlayerTarget) async -> PlayerCommandResult {
        await onQueue {
            guard let event = PlayerAppleEvents.command(command, to: target) else { return .failed }
            switch Self.deliver(event) {
            case .success: return .sent
            case .failure(let failure): return failure == .notPermitted ? .notPermitted : .failed
            }
        }
    }

    public func position(of target: PlayerTarget) async -> TimeInterval? {
        await onQueue {
            Self.number(PlayerAppleEvents.property(PlayerAppleEvents.playerPosition), from: target)
        }
    }

    public func snapshot(of target: PlayerTarget) async -> PlayerUpdate? {
        await onQueue { Self.readSnapshot(of: target) }
    }

    public func artworkData(of target: PlayerTarget) async -> Data? {
        // Spotify only publishes an artwork URL; fetching it would need the network.
        guard target.player == .music else { return nil }
        return await onQueue {
            let track = PlayerAppleEvents.property(PlayerAppleEvents.currentTrack)
            let artwork = PlayerAppleEvents.element(PlayerAppleEvents.artworkClass, index: 1, of: track)
            let rawData = PlayerAppleEvents.property(PlayerAppleEvents.rawData, of: artwork)
            guard case .success(let value) = Self.fetch(rawData, from: target) else { return nil }
            let data = value.data
            return data.isEmpty || data.count > NowPlayingArtwork.maximumByteCount ? nil : data
        }
    }

    public func lyrics(of target: PlayerTarget) async -> String? {
        // Spotify's dictionary has no lyrics.
        guard target.player == .music else { return nil }
        return await onQueue {
            let track = PlayerAppleEvents.property(PlayerAppleEvents.currentTrack)
            return Self.text(PlayerAppleEvents.property(PlayerAppleEvents.lyrics, of: track), from: target)
        }
    }

    // MARK: Sending

    private enum Failure: Error { case notPermitted, other }

    private static var sendOptions: NSAppleEventDescriptor.SendOptions {
        [.waitForReply, .neverInteract, .dontRecord,
         NSAppleEventDescriptor.SendOptions(rawValue: UInt(kAEDoNotPromptForUserConsent))]
    }

    private static func deliver(_ event: NSAppleEventDescriptor) -> Result<NSAppleEventDescriptor, Failure> {
        do {
            let reply = try event.sendEvent(options: sendOptions, timeout: timeout)
            if let error = reply.paramDescriptor(forKeyword: PlayerAppleEvents.errorNumber), error.int32Value != 0 {
                return .failure(classify(Int(error.int32Value)))
            }
            return .success(reply)
        } catch {
            return .failure(classify((error as NSError).code))
        }
    }

    private static func classify(_ status: Int) -> Failure {
        let isConsent = status == Int(errAEEventNotPermitted) || status == Int(errAEEventWouldRequireUserConsent)
        if !isConsent {
            // The status code only: never what was asked or answered.
            MonoLog.island.debug("now playing: Apple event failed (\(status, privacy: .public))")
        }
        return isConsent ? .notPermitted : .other
    }

    private static func fetch(
        _ specifier: NSAppleEventDescriptor?, from target: PlayerTarget
    ) -> Result<NSAppleEventDescriptor, Failure> {
        guard let event = PlayerAppleEvents.get(specifier, from: target) else { return .failure(.other) }
        return deliver(event).flatMap { reply in
            guard let value = reply.paramDescriptor(forKeyword: PlayerAppleEvents.directObject) else {
                return .failure(.other)
            }
            return .success(value)
        }
    }

    private static func number(_ specifier: NSAppleEventDescriptor?, from target: PlayerTarget) -> Double? {
        guard case .success(let value) = fetch(specifier, from: target),
              let double = value.coerce(toDescriptorType: PlayerAppleEvents.code("doub"))?.doubleValue,
              double.isFinite
        else { return nil }
        return double
    }

    private static func text(_ specifier: NSAppleEventDescriptor?, from target: PlayerTarget) -> String? {
        guard case .success(let value) = fetch(specifier, from: target) else { return nil }
        return value.stringValue
    }

    /// Reads the player's state and current track, then hands them to the same
    /// parser as the notifications, so both paths normalise identically.
    private static func readSnapshot(of target: PlayerTarget) -> PlayerUpdate? {
        typealias Codes = PlayerAppleEvents
        guard case .success(let stateValue) = fetch(Codes.property(Codes.playerState), from: target) else { return nil }
        let state: String
        switch stateValue.enumCodeValue {
        case Codes.stateStopped: state = "Stopped"
        case Codes.statePaused: state = "Paused"
        default: state = "Playing" // playing, fast forwarding, rewinding
        }
        var info: [AnyHashable: Any] = ["Player State": state]
        guard state != "Stopped" else {
            return PlayerNotificationParser.parse(player: target.player, userInfo: info)
        }

        let track = Codes.property(Codes.currentTrack)
        info["Name"] = text(Codes.property(Codes.name, of: track), from: target)
        info["Artist"] = text(Codes.property(Codes.artist, of: track), from: target)
        info["Album"] = text(Codes.property(Codes.album, of: track), from: target)
        let duration = number(Codes.property(Codes.duration, of: track), from: target)
        let identifier = text(Codes.property(Codes.trackIdentifier(for: target.player), of: track), from: target)
        let position = number(Codes.property(Codes.playerPosition), from: target)

        switch target.player {
        case .music:
            // The dictionary gives seconds; the notification gives milliseconds.
            info["Total Time"] = duration.map { NSNumber(value: $0 * 1000) }
            info["PersistentID"] = identifier.flatMap(Codes.musicPersistentID(fromHex:))
            info["Stream Title"] = text(Codes.property(Codes.streamTitle), from: target)
        case .spotify:
            // Already milliseconds.
            info["Duration"] = duration.map { NSNumber(value: $0) }
            info["Track ID"] = identifier
        }
        var update = PlayerNotificationParser.parse(player: target.player, userInfo: info)
        update?.position = position.flatMap { $0 >= 0 ? $0 : nil }
        return update
    }
}

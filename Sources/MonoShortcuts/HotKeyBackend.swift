// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Carbon.HIToolbox
import MonoCore

public struct HotKeyToken: Hashable, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
}

/// The system facility that turns a key combination into a callback.
/// Abstracted so the shortcut logic can be tested without touching global state.
@MainActor
public protocol HotKeyBackend: AnyObject {
    /// Returns `nil` when the system refuses the combination.
    func register(_ combo: KeyCombo, handler: @escaping @MainActor () -> Void) -> HotKeyToken?
    func unregister(_ token: HotKeyToken)
}

/// Global hot keys through Carbon's `RegisterEventHotKey`.
///
/// This is the one public API that delivers system-wide shortcuts without
/// Accessibility or Input Monitoring permission, which is why MONO uses it
/// (Rectangle, Maccy and Raycast-style launchers rely on it too). The event
/// handler is installed with the first hot key and removed with the last, so
/// nothing is hooked while no shortcut is bound.
@MainActor
public final class CarbonHotKeyBackend: HotKeyBackend {
    private struct Registration {
        let reference: EventHotKeyRef
        let handler: @MainActor () -> Void
    }

    private static let signature: OSType = 0x4D4F_4E4F // 'MONO'

    private var registrations: [UInt32: Registration] = [:]
    private var nextIdentifier: UInt32 = 1
    private var eventHandler: EventHandlerRef?

    public init() {}

    public func register(_ combo: KeyCombo, handler: @escaping @MainActor () -> Void) -> HotKeyToken? {
        guard installEventHandlerIfNeeded() else { return nil }
        let identifier = nextIdentifier
        nextIdentifier += 1

        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            combo.keyCode,
            Self.carbonModifiers(combo.modifiers),
            EventHotKeyID(signature: Self.signature, id: identifier),
            GetApplicationEventTarget(),
            0,
            &reference
        )
        guard status == noErr, let reference else {
            MonoLog.shortcuts.error("RegisterEventHotKey failed with status \(status)")
            removeEventHandlerIfUnused()
            return nil
        }
        registrations[identifier] = Registration(reference: reference, handler: handler)
        return HotKeyToken(rawValue: identifier)
    }

    public func unregister(_ token: HotKeyToken) {
        guard let registration = registrations.removeValue(forKey: token.rawValue) else { return }
        UnregisterEventHotKey(registration.reference)
        removeEventHandlerIfUnused()
    }

    fileprivate func handleHotKey(identifier: UInt32) {
        registrations[identifier]?.handler()
    }

    private func installEventHandlerIfNeeded() -> Bool {
        guard eventHandler == nil else { return true }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)
        )
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            carbonHotKeyHandler,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
        return status == noErr
    }

    private func removeEventHandlerIfUnused() {
        guard registrations.isEmpty, let eventHandler else { return }
        RemoveEventHandler(eventHandler)
        self.eventHandler = nil
    }

    static func carbonModifiers(_ modifiers: KeyCombo.Modifiers) -> UInt32 {
        var result: UInt32 = 0
        if modifiers.contains(.command) { result |= UInt32(cmdKey) }
        if modifiers.contains(.option) { result |= UInt32(optionKey) }
        if modifiers.contains(.control) { result |= UInt32(controlKey) }
        if modifiers.contains(.shift) { result |= UInt32(shiftKey) }
        return result
    }
}

/// Carbon delivers hot key events on the main thread through the application
/// event target, so hopping to the main actor is an assertion, not a dispatch.
private func carbonHotKeyHandler(
    _: EventHandlerCallRef?, event: EventRef?, userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr else { return status }
    let identifier = hotKeyID.id
    // The backend outlives its registrations: it removes this handler before it is released.
    nonisolated(unsafe) let pointer = userData
    MainActor.assumeIsolated {
        Unmanaged<CarbonHotKeyBackend>.fromOpaque(pointer).takeUnretainedValue()
            .handleHotKey(identifier: identifier)
    }
    return noErr
}

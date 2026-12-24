// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import IOKit.ps

/// The Mac's power situation, as reported by IOKit power sources.
public struct BatteryState: Equatable, Sendable {
    /// False on Macs without an internal battery.
    public var hasBattery: Bool
    /// 0…100. `nil` without a battery.
    public var level: Int?
    public var isCharging: Bool
    /// The battery reports it is full.
    public var isCharged: Bool
    /// Running from the power adapter (charging or not).
    public var isPluggedIn: Bool
    /// Minutes of battery left. `nil` while the system is still estimating,
    /// or when plugged in.
    public var minutesRemaining: Int?
    /// Minutes until full. `nil` while estimating, or when not charging.
    public var minutesToFull: Int?
    public var adapterWatts: Int?
    public var isLowPowerMode: Bool

    public init(
        hasBattery: Bool,
        level: Int?,
        isCharging: Bool,
        isCharged: Bool,
        isPluggedIn: Bool,
        minutesRemaining: Int? = nil,
        minutesToFull: Int? = nil,
        adapterWatts: Int? = nil,
        isLowPowerMode: Bool = false
    ) {
        self.hasBattery = hasBattery
        self.level = level
        self.isCharging = isCharging
        self.isCharged = isCharged
        self.isPluggedIn = isPluggedIn
        self.minutesRemaining = minutesRemaining
        self.minutesToFull = minutesToFull
        self.adapterWatts = adapterWatts
        self.isLowPowerMode = isLowPowerMode
    }

    /// A Mac with no battery, running from the wall.
    public static let desktop = BatteryState(
        hasBattery: false, level: nil, isCharging: false, isCharged: false, isPluggedIn: true
    )

    public var isLow: Bool {
        guard let level else { return false }
        return level <= 20 && !isPluggedIn
    }

    /// Builds a state from IOKit power source descriptions
    /// (`IOPSGetPowerSourceDescription`) and the optional adapter details
    /// (`IOPSCopyExternalPowerAdapterDetails`). Pure, so it is unit-tested
    /// with recorded dictionaries.
    public static func parse(
        sources: [[String: Any]], adapter: [String: Any]?, lowPowerMode: Bool
    ) -> BatteryState {
        let watts = (adapter?[kIOPSPowerAdapterWattsKey] as? NSNumber)?.intValue
        guard let battery = sources.first(where: { ($0[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType }),
              (battery[kIOPSIsPresentKey] as? Bool) ?? true
        else {
            var state = BatteryState.desktop
            state.adapterWatts = watts
            state.isLowPowerMode = lowPowerMode
            return state
        }

        let current = (battery[kIOPSCurrentCapacityKey] as? NSNumber)?.doubleValue
        let maximum = (battery[kIOPSMaxCapacityKey] as? NSNumber)?.doubleValue
        var level: Int?
        if let current, let maximum, maximum > 0 {
            level = min(100, max(0, Int((current / maximum * 100).rounded())))
        }

        let isPluggedIn = (battery[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
        let isCharging = (battery[kIOPSIsChargingKey] as? Bool) ?? false
        let isCharged = (battery[kIOPSIsChargedKey] as? Bool) ?? false

        // IOKit reports -1 while it is still computing an estimate.
        func minutes(_ key: String) -> Int? {
            guard let value = (battery[key] as? NSNumber)?.intValue, value > 0 else { return nil }
            return value
        }

        return BatteryState(
            hasBattery: true,
            level: level,
            isCharging: isCharging,
            isCharged: isCharged,
            isPluggedIn: isPluggedIn,
            minutesRemaining: isPluggedIn ? nil : minutes(kIOPSTimeToEmptyKey),
            minutesToFull: isCharging ? minutes(kIOPSTimeToFullChargeKey) : nil,
            adapterWatts: watts,
            isLowPowerMode: lowPowerMode
        )
    }
}

/// A live source of `BatteryState`. The system implementation is event
/// driven; tests substitute a fake.
@MainActor
public protocol PowerSourceProviding: AnyObject {
    var current: BatteryState { get }
    func start(onChange: @escaping @MainActor (BatteryState) -> Void)
    func stop()
}

/// Battery state from IOKit, pushed by the system.
///
/// `IOPSNotificationCreateRunLoopSource` calls back when any power source
/// attribute changes (level, charger, estimates). There is no timer and no
/// polling: between notifications this object does nothing.
@MainActor
public final class SystemPowerSource: PowerSourceProviding {
    public private(set) var current: BatteryState
    private var runLoopSource: CFRunLoopSource?
    private var lowPowerObserver: (any NSObjectProtocol)?
    private var handler: (@MainActor (BatteryState) -> Void)?

    public init() {
        current = Self.read()
    }

    public func start(onChange: @escaping @MainActor (BatteryState) -> Void) {
        guard runLoopSource == nil else { return }
        handler = onChange
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource(powerSourceDidChange, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = source
        }
        lowPowerObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    public func stop() {
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
            CFRunLoopSourceInvalidate(runLoopSource)
        }
        runLoopSource = nil
        if let lowPowerObserver { NotificationCenter.default.removeObserver(lowPowerObserver) }
        lowPowerObserver = nil
        handler = nil
    }

    /// Re-reads the power sources now (used after wake).
    public func refresh() {
        let updated = Self.read()
        guard updated != current else { return }
        current = updated
        handler?(updated)
    }

    static func read() -> BatteryState {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { return .desktop }
        let sources = list.compactMap {
            IOPSGetPowerSourceDescription(blob, $0)?.takeUnretainedValue() as? [String: Any]
        }
        let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any]
        return BatteryState.parse(
            sources: sources,
            adapter: adapter,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
    }
}

/// IOKit invokes this on the run loop the source was added to: the main one.
private func powerSourceDidChange(context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    nonisolated(unsafe) let pointer = context
    MainActor.assumeIsolated {
        Unmanaged<SystemPowerSource>.fromOpaque(pointer).takeUnretainedValue().refresh()
    }
}

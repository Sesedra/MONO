// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import IOKit.ps

/// The battery and where the Mac gets its power, as IOKit's public power
/// source descriptions say. No wattage, no temperature, no health figure.
///
/// The Island keeps a reader of its own (`MonoIsland/Power.swift`), older
/// than this module: features cannot import each other, and this one is
/// what Monitor reads.
public struct PowerReading: Equatable, Sendable {
    /// False on a Mac without an internal battery.
    public var hasBattery: Bool
    /// 0…1. `nil` without a battery.
    public var level: Double?
    public var isCharging: Bool
    public var isCharged: Bool
    /// Running from the adapter, charging or not.
    public var isPluggedIn: Bool
    /// `nil` while macOS is still estimating, and when plugged in.
    public var minutesToEmpty: Int?
    /// `nil` while macOS is still estimating, and when not charging.
    public var minutesToFull: Int?
    public var isLowPowerMode: Bool

    public init(
        hasBattery: Bool, level: Double? = nil, isCharging: Bool = false, isCharged: Bool = false,
        isPluggedIn: Bool = true, minutesToEmpty: Int? = nil, minutesToFull: Int? = nil, isLowPowerMode: Bool = false
    ) {
        self.hasBattery = hasBattery
        self.level = level
        self.isCharging = isCharging
        self.isCharged = isCharged
        self.isPluggedIn = isPluggedIn
        self.minutesToEmpty = minutesToEmpty
        self.minutesToFull = minutesToFull
        self.isLowPowerMode = isLowPowerMode
    }

    /// From the dictionaries of `IOPSGetPowerSourceDescription`. Pure.
    public static func parse(_ sources: [[String: Any]], isLowPowerMode: Bool) -> PowerReading {
        guard let battery = sources.first(where: { $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType }),
              battery[kIOPSIsPresentKey] as? Bool ?? true
        else { return PowerReading(hasBattery: false, isLowPowerMode: isLowPowerMode) }

        var level: Double?
        if let current = (battery[kIOPSCurrentCapacityKey] as? NSNumber)?.doubleValue,
           let maximum = (battery[kIOPSMaxCapacityKey] as? NSNumber)?.doubleValue, maximum > 0 {
            level = min(max(current / maximum, 0), 1)
        }
        // -1 while macOS is still computing an estimate.
        func minutes(_ key: String) -> Int? {
            (battery[key] as? NSNumber).map(\.intValue).flatMap { $0 > 0 ? $0 : nil }
        }
        let isPluggedIn = battery[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
        let isCharging = battery[kIOPSIsChargingKey] as? Bool ?? false
        return PowerReading(
            hasBattery: true, level: level, isCharging: isCharging,
            isCharged: battery[kIOPSIsChargedKey] as? Bool ?? false, isPluggedIn: isPluggedIn,
            minutesToEmpty: isPluggedIn ? nil : minutes(kIOPSTimeToEmptyKey),
            minutesToFull: isCharging ? minutes(kIOPSTimeToFullChargeKey) : nil,
            isLowPowerMode: isLowPowerMode
        )
    }
}

/// Says when anything about the power sources changed. Pushed by the
/// system: no timer.
@MainActor
final class PowerObserver {
    private var runLoopSource: CFRunLoopSource?
    private var lowPowerObserver: (any NSObjectProtocol)?
    private var onChange: (@MainActor () -> Void)?

    /// The caller keeps the observer alive until `stop()`.
    func start(_ onChange: @escaping @MainActor () -> Void) {
        stop()
        self.onChange = onChange
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource(powerSourcesDidChange, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = source
        }
        lowPowerObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            // Delivered on the main queue, as requested above.
            MainActor.assumeIsolated { self?.fire() }
        }
    }

    func stop() {
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
            CFRunLoopSourceInvalidate(runLoopSource)
        }
        runLoopSource = nil
        if let lowPowerObserver { NotificationCenter.default.removeObserver(lowPowerObserver) }
        lowPowerObserver = nil
        onChange = nil
    }

    fileprivate func fire() { onChange?() }

    static func read() -> PowerReading? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        let sources = list.compactMap { IOPSGetPowerSourceDescription(blob, $0)?.takeUnretainedValue() as? [String: Any] }
        return PowerReading.parse(sources, isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled)
    }
}

/// IOKit calls this on the run loop the source was added to: the main one.
private func powerSourcesDidChange(context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    nonisolated(unsafe) let pointer = context
    MainActor.assumeIsolated {
        Unmanaged<PowerObserver>.fromOpaque(pointer).takeUnretainedValue().fire()
    }
}

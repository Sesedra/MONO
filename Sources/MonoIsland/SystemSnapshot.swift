// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin
import Foundation

/// A minimal, real picture of the machine for the expanded Island.
public struct SystemSnapshot: Equatable, Sendable {
    /// 0…1 across all cores. `nil` until two samples exist to diff.
    public var cpuUsage: Double?
    public var memoryUsed: UInt64
    public var memoryTotal: UInt64
    /// Free space on the boot volume, in bytes (not counting purgeable space).
    public var storageAvailable: Int64?
    public var storageTotal: Int64?

    public init(
        cpuUsage: Double?, memoryUsed: UInt64, memoryTotal: UInt64,
        storageAvailable: Int64? = nil, storageTotal: Int64? = nil
    ) {
        self.cpuUsage = cpuUsage
        self.memoryUsed = memoryUsed
        self.memoryTotal = memoryTotal
        self.storageAvailable = storageAvailable
        self.storageTotal = storageTotal
    }
}

/// Cumulative CPU ticks since boot, as reported by the kernel.
public struct CPUTicks: Equatable, Sendable {
    public var user: UInt64
    public var system: UInt64
    public var idle: UInt64
    public var nice: UInt64

    public init(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }

    /// Share of non-idle time between two readings. `nil` when no time passed
    /// or the counters went backwards (they wrap after a very long uptime).
    public static func usage(from previous: CPUTicks, to current: CPUTicks) -> Double? {
        guard current.user >= previous.user, current.system >= previous.system,
              current.idle >= previous.idle, current.nice >= previous.nice
        else { return nil }
        let busy = (current.user - previous.user) + (current.system - previous.system) + (current.nice - previous.nice)
        let total = busy + (current.idle - previous.idle)
        guard total > 0 else { return nil }
        return Double(busy) / Double(total)
    }
}

@MainActor
public protocol SystemSampling: AnyObject {
    /// Takes one sample. Cheap: three kernel calls and one volume query.
    func sample() -> SystemSnapshot
    /// Forgets the previous CPU reading so the next usage is `nil` rather
    /// than an average over the whole time the Island was closed.
    func reset()
}

/// Reads CPU, memory and storage through public Mach and Foundation APIs.
/// It owns no timer: the Island samples only while it is expanded.
@MainActor
public final class SystemSampler: SystemSampling {
    private var previousTicks: CPUTicks?
    /// Free space barely moves in the seconds the Island stays open, and the
    /// volume query is the costliest of the readings: take it once per opening.
    private var storage: (available: Int64, total: Int64)?

    public init() {}

    public func reset() {
        previousTicks = nil
        storage = nil
    }

    public func sample() -> SystemSnapshot {
        let ticks = Self.readCPUTicks()
        var usage: Double?
        if let previousTicks, let ticks { usage = CPUTicks.usage(from: previousTicks, to: ticks) }
        previousTicks = ticks

        if storage == nil { storage = Self.readStorage() }
        return SystemSnapshot(
            cpuUsage: usage,
            memoryUsed: Self.readMemoryUsed() ?? 0,
            memoryTotal: ProcessInfo.processInfo.physicalMemory,
            storageAvailable: storage?.available,
            storageTotal: storage?.total
        )
    }

    static func readCPUTicks() -> CPUTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return CPUTicks(
            user: UInt64(info.cpu_ticks.0), system: UInt64(info.cpu_ticks.1),
            idle: UInt64(info.cpu_ticks.2), nice: UInt64(info.cpu_ticks.3)
        )
    }

    /// App memory + wired + compressed: the figure Activity Monitor calls "Memory Used".
    static func readMemoryUsed() -> UInt64? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS else { return nil }
        let app = UInt64(stats.internal_page_count) - min(UInt64(stats.internal_page_count), UInt64(stats.purgeable_count))
        let pages = app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        return pages * UInt64(pageSize)
    }

    /// Free and total space of the boot volume, from `statfs`.
    ///
    /// This is the plain free space. Foundation's "available for important
    /// usage" figure (free plus what the system could purge) looks nicer but
    /// is computed by a system service: measured here, it blocked the main
    /// thread for about 25 ms per call and left tens of megabytes of
    /// short-lived allocations behind, at every opening of the Island.
    /// `statfs` is one cheap system call.
    static func readStorage() -> (available: Int64, total: Int64)? {
        var info = statfs()
        guard statfs("/", &info) == 0 else { return nil }
        let blockSize = Int64(info.f_bsize)
        return (Int64(info.f_bavail) * blockSize, Int64(info.f_blocks) * blockSize)
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin
import Foundation

/// The kernel's public counters. No packet is captured, no process is
/// listed, no request is made.
@MainActor
public final class SystemMetricsSource: MetricsSource {
    private var pressureSource: (any DispatchSourceMemoryPressure)?
    private let host = mach_host_self()
    private let powerObserver = PowerObserver()
    private let links = NetworkLinkReader()

    public init() {}

    // MARK: Processor

    public func processorTicks() -> [ProcessorTicks] {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info
        else { return [] }
        // The kernel allocated the array in this process: give it back.
        defer {
            vm_deallocate(
                mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride)
            )
        }
        return (0..<Int(count)).map { core in
            func ticks(_ state: Int32) -> UInt64 {
                UInt64(UInt32(bitPattern: info[core * Int(CPU_STATE_MAX) + Int(state)]))
            }
            return ProcessorTicks(
                busy: ticks(CPU_STATE_USER) + ticks(CPU_STATE_SYSTEM) + ticks(CPU_STATE_NICE),
                idle: ticks(CPU_STATE_IDLE)
            )
        }
    }

    // MARK: Memory

    public func memory() -> (used: UInt64, total: UInt64)? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        var pageSize: vm_size_t = 0
        guard result == KERN_SUCCESS, host_page_size(host, &pageSize) == KERN_SUCCESS else { return nil }
        let anonymous = UInt64(stats.internal_page_count)
        let application = anonymous - min(anonymous, UInt64(stats.purgeable_count))
        let pages = application + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        return (pages * UInt64(pageSize), ProcessInfo.processInfo.physicalMemory)
    }

    public func startPressure(_ handler: @escaping @MainActor (MemoryPressure) -> Void) {
        stopPressure()
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler { [weak source] in
            // The source was created on the main queue.
            MainActor.assumeIsolated {
                guard let event = source?.data else { return }
                handler(event.contains(.critical) ? .critical : event.contains(.warning) ? .warning : .normal)
            }
        }
        source.activate()
        pressureSource = source
    }

    public func stopPressure() {
        pressureSource?.cancel()
        pressureSource = nil
    }

    // MARK: Storage

    /// Local volumes the Finder shows. `MNT_NOWAIT` answers from what the
    /// kernel already knows: a disk that hangs cannot hang MONO, and network
    /// volumes are left out.
    public func volumes() -> [VolumeReading] {
        let expected = getfsstat(nil, 0, MNT_NOWAIT)
        guard expected > 0 else { return [] }
        // Room for a volume mounted between the two calls.
        var mounts = Array(repeating: statfs(), count: Int(expected) + 2)
        let size = Int32(mounts.count * MemoryLayout<statfs>.stride)
        let count = getfsstat(&mounts, size, MNT_NOWAIT)
        guard count > 0 else { return [] }
        let found = mounts.prefix(Int(count)).compactMap { Self.volume($0) }
        return found.sorted { first, second in
            if first.isStartup != second.isStartup { return first.isStartup }
            return first.name.localizedStandardCompare(second.name) == .orderedAscending
        }
    }

    private static func volume(_ mount: statfs) -> VolumeReading? {
        let flags = Int32(bitPattern: mount.f_flags)
        guard flags & MNT_LOCAL != 0, flags & MNT_DONTBROWSE == 0, mount.f_blocks > 0 else { return nil }
        var name = mount.f_mntonname
        let path = withUnsafeBytes(of: &name) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        let block = UInt64(mount.f_bsize)
        return VolumeReading(
            id: path, name: FileManager.default.displayName(atPath: path),
            available: UInt64(mount.f_bavail) * block, total: UInt64(mount.f_blocks) * block,
            isStartup: path == "/"
        )
    }

    // MARK: Power

    public func power() -> PowerReading? { PowerObserver.read() }
    public func startPower(_ handler: @escaping @MainActor () -> Void) { powerObserver.start(handler) }
    public func stopPower() { powerObserver.stop() }

    // MARK: Network

    public func interfaceInfo() -> [String: NetworkInterfaceInfo] { links.interfaces() }
    public func primaryInterface() -> String? { links.primary() }

    /// The 64-bit counters of the routing socket's interface list
    /// (`getifaddrs` has 32-bit ones, which wrap every 4 GB).
    public func interfaces() -> [InterfaceCounters] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &length, nil, 0) == 0, length > 0 else { return [] }
        length += 1024 // an interface may appear between the two calls
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &length, nil, 0) == 0 else { return [] }

        var found: [InterfaceCounters] = []
        buffer.withUnsafeBytes { bytes in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { return }
                defer { offset += Int(header.ifm_msglen) }
                guard Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= length else { continue }
                let message = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                guard message.ifm_flags & IFF_UP != 0, message.ifm_flags & IFF_LOOPBACK == 0 else { continue }
                var raw = [CChar](repeating: 0, count: Int(IFNAMSIZ))
                guard if_indextoname(UInt32(message.ifm_index), &raw) != nil else { continue }
                let name = String(decoding: raw.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                let isPhysical = Self.isPhysical(name)
                // Apple's peer-to-peer and bridge interfaces repeat or
                // carry nothing the user calls their network.
                guard isPhysical || Self.isTunnel(name) else { continue }
                found.append(InterfaceCounters(
                    name: name, received: message.ifm_data.ifi_ibytes, sent: message.ifm_data.ifi_obytes,
                    isPhysical: isPhysical
                ))
            }
        }
        return found
    }

    public nonisolated static func isTunnel(_ name: String) -> Bool {
        name.hasPrefix("utun") || name.hasPrefix("ppp") || name.hasPrefix("ipsec")
    }

    /// `en0`, `en1`…: Ethernet, Wi-Fi, USB and Thunderbolt adapters.
    static func isPhysical(_ name: String) -> Bool {
        name.hasPrefix("en") && name.dropFirst(2).allSatisfy(\.isNumber) && name.count > 2
    }
}

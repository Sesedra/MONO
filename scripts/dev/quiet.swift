// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

// How quiet a process is: what the kernel counted for it over some seconds.
//
//   quiet <pid> [seconds]   (default 30)
//
// CPU is processor time over real time. "Wake-ups" are the times the process
// took a processor out of idle: a timer shows here even when its work is too
// short to show in CPU. Energy is the kernel's own estimate for the process;
// it leaves out what the window server draws on its behalf, and is zero where
// the kernel does not count it. No privilege is needed for one's own processes.
import Darwin
import Foundation

let arguments = CommandLine.arguments
guard let pid = arguments.dropFirst().first.flatMap({ Int32($0) }) else {
    FileHandle.standardError.write(Data("usage: quiet <pid> [seconds]\n".utf8))
    exit(2)
}
let seconds = arguments.dropFirst(2).first.flatMap(Double.init) ?? 30

func read() -> rusage_info_v6 {
    var usage = rusage_info_v6()
    let status = withUnsafeMutablePointer(to: &usage) { pointer in
        pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
    }
    guard status == 0 else {
        FileHandle.standardError.write(Data("quiet: cannot read pid \(pid)\n".utf8))
        exit(1)
    }
    return usage
}

// The kernel counts in Mach time units, not in nanoseconds.
var timebase = mach_timebase_info_data_t()
mach_timebase_info(&timebase)
let unit = Double(timebase.numer) / Double(timebase.denom)

let before = read(), start = ProcessInfo.processInfo.systemUptime
Thread.sleep(forTimeInterval: seconds)
let after = read(), elapsed = ProcessInfo.processInfo.systemUptime - start

let cpu = Double(after.ri_user_time + after.ri_system_time - before.ri_user_time - before.ri_system_time) * unit / 1e9
let wakeups = after.ri_pkg_idle_wkups + after.ri_interrupt_wkups - before.ri_pkg_idle_wkups - before.ri_interrupt_wkups
let energy = Double(after.ri_energy_nj - before.ri_energy_nj) / 1e6
print(String(
    format: "%.0f s: CPU %.3f %%, wake-ups %.2f/s, energy %.2f mW, footprint %.1f MB",
    elapsed, cpu / elapsed * 100, Double(wakeups) / elapsed, energy / elapsed, Double(after.ri_phys_footprint) / 1_048_576
))

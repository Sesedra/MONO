// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

// Prints what the kernel accounts to one process, on one line:
//
//   procstat <pid>   →   <cpu nanoseconds> <physical footprint bytes> <resident bytes>
//                        <threads> <open files> <wake-ups>
//
// CPU time is user + system since the process started: the difference
// between two readings, divided by the time between them, is the average
// CPU use over that time, exact where `top` only samples. The physical
// footprint is the figure Activity Monitor calls "Memory" and `vmmap
// --summary` calls "Physical footprint"; the resident size is what `ps`
// calls RSS. They are different things and are reported separately.
//
// Works for processes of the same user, without any privilege.
import Darwin
import Foundation

guard let pid = CommandLine.arguments.dropFirst().first.flatMap({ Int32($0) }) else {
    FileHandle.standardError.write(Data("usage: procstat <pid>\n".utf8))
    exit(2)
}

var usage = rusage_info_v4()
let status = withUnsafeMutablePointer(to: &usage) { pointer in
    pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
        proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
    }
}
guard status == 0 else {
    FileHandle.standardError.write(Data("procstat: cannot read pid \(pid) (errno \(errno))\n".utf8))
    exit(1)
}

// The kernel counts CPU time in Mach time units; on Apple silicon one unit
// is not one nanosecond.
var timebase = mach_timebase_info_data_t()
mach_timebase_info(&timebase)
let units = usage.ri_user_time + usage.ri_system_time
let nanoseconds = units / UInt64(timebase.denom) * UInt64(timebase.numer)
    + (units % UInt64(timebase.denom)) * UInt64(timebase.numer) / UInt64(timebase.denom)

// Threads and open files: what an orphan task or a forgotten observer leaves.
var task = proc_taskinfo()
let size = Int32(MemoryLayout<proc_taskinfo>.size)
let threads = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, size) == size ? Int(task.pti_threadnum) : -1
let files = Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)) / MemoryLayout<proc_fdinfo>.size

print("\(nanoseconds) \(usage.ri_phys_footprint) \(usage.ri_resident_size) \(threads) \(files) \(usage.ri_pkg_idle_wkups + usage.ri_interrupt_wkups)")

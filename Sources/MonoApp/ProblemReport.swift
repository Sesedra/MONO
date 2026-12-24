// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin
import Foundation
import MonoCore

/// The address of the public form for problems, with two of its fields
/// already filled in: the version of MONO, and the processor with the version
/// of macOS. Nothing else goes in it. MONO connects to nothing: the browser
/// opens the page, and the person reads, completes and submits it.
///
/// The names of the parameters are the `id`s of the fields in
/// `.github/ISSUE_TEMPLATE/bug.yml` (a test compares them).
enum ProblemReport {
    static func address(version: String, build: String, system: OperatingSystemVersion, isAppleSilicon: Bool) -> URL? {
        let macOS = "macOS \(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
        let fields = [
            ("template", "bug.yml"),
            ("version", "\(version) (\(build))"),
            ("system", "\(isAppleSilicon ? "Apple Silicon" : "Intel"), \(macOS)"),
        ]
        let query = fields.map { "\($0.0)=\(encoded($0.1))" }.joined(separator: "&")
        return URL(string: "\(MonoProject.newIssue)?\(query)")
    }

    static func address(info: AppInfo) -> URL? {
        address(
            version: info.version, build: info.build,
            system: ProcessInfo.processInfo.operatingSystemVersion, isAppleSilicon: isAppleSilicon
        )
    }

    /// Everything but letters, digits and `-._~` is escaped. `URLComponents`
    /// would leave a `+`, which a form reads as a space.
    private static func encoded(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// The Mac's own processor, also when MONO runs through Rosetta.
    private static var isAppleSilicon: Bool {
        var answer: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &answer, &size, nil, 0) == 0 && answer == 1
    }
}

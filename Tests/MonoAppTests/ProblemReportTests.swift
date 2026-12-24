// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
@testable import MonoApp
import MonoCore
import Testing

@Suite("Report a problem · the address of the form")
struct ProblemReportTests {
    private static let system = OperatingSystemVersion(majorVersion: 26, minorVersion: 7, patchVersion: 5)

    private static func address(version: String = "0.5.0-beta.1", build: String = "7", isAppleSilicon: Bool = true) throws -> URL {
        try #require(ProblemReport.address(version: version, build: build, system: system, isAppleSilicon: isAppleSilicon))
    }

    @Test("the whole address, written out")
    func whole() throws {
        #expect(try Self.address().absoluteString
            == "https://github.com/Sesedra/MONO/issues/new?template=bug.yml&version=0.5.0-beta.1%20%287%29&system=Apple%20Silicon%2C%20macOS%2026.7.5")
        #expect(try Self.address(isAppleSilicon: false).absoluteString.hasSuffix("&system=Intel%2C%20macOS%2026.7.5"))
    }

    @Test("a strange version stays inside its field", arguments: ["1+2", "1&title=x", "1#x", "1%20", "é \n/?=", "@evil.example/"])
    func encoding(version: String) throws {
        let url = try Self.address(version: version)
        #expect(url.host() == "github.com" && url.scheme == "https" && url.path() == "/Sesedra/MONO/issues/new")
        #expect(url.user() == nil && url.fragment() == nil && !url.absoluteString.contains("+"))
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.map(\.name) == ["template", "version", "system"])
        #expect(items[1].value == "\(version) (7)")
    }

    @Test("on this Mac: three parameters, and nothing about the person or the machine's name")
    func nothingPersonal() throws {
        let url = try #require(ProblemReport.address(info: AppInfo()))
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.map(\.name) == ["template", "version", "system"])
        let system = try #require(items[2].value)
        #expect(system.wholeMatch(of: /(Apple Silicon|Intel), macOS \d+\.\d+\.\d+/) != nil)
        #expect(!url.absoluteString.contains(NSHomeDirectory()))
    }

    @Test("the form exists and has the fields the address fills in")
    func form() throws {
        let form = try String(contentsOf: SourceTree.root.appendingPathComponent(".github/ISSUE_TEMPLATE/bug.yml"), encoding: .utf8)
        for field in ["version", "system"] { #expect(form.contains("- type: input\n    id: \(field)\n"), "\(field)") }
    }
}

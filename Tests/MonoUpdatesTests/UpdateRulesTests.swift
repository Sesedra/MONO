// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Sparkle
import Testing
@testable import MonoUpdates

@Suite struct ReleaseVersionTests {
    @Test func theOrderIsTheOneOfSemanticVersions() throws {
        let ordered = try ["0.4.0", "0.5.0-alpha", "0.5.0-alpha.1", "0.5.0-beta.2", "0.5.0-beta.11", "0.5.0", "v0.5.1", "0.10.0", "1"]
            .map { try #require(ReleaseVersion($0)) }
        #expect(ordered == ordered.sorted() && Set(ordered).count == ordered.count)
        #expect(ReleaseVersion("v1.2") == ReleaseVersion("1.2.0+build.7"))
    }

    @Test(arguments: ["", "v", "latest", "1.2.3.4", "1..2", "-1", "1.x", "9999999999", "1.0-", "1.0-é", "1.0.0-a b"])
    func whatIsNotAVersionIsRefused(_ text: String) { #expect(ReleaseVersion(text) == nil) }
}

@Suite struct UpdateConfigurationTests {
    private static let key = Data(repeating: 1, count: 32).base64EncodedString()
    private static func info(
        key: String = key, feed: String = "https://mono.example/appcast.xml", archives: String = "https://github.com/A/B/releases/download/"
    ) -> [String: Any] { ["SUPublicEDKey": key, "SUFeedURL": feed, "MonoUpdateArchives": archives] }

    @Test(arguments: ["", "__UPDATE_PUBLIC_KEY__", "AAAA", "not base64"])
    func aCopyWithoutARealKeyHasNoUpdates(_ key: String) { #expect(UpdateConfiguration(info: Self.info(key: key)) == nil) }

    @Test func encryptedOrOnThisVeryMac() {
        #expect(UpdateConfiguration(info: Self.info())?.staysOnThisMac == false)
        #expect(UpdateConfiguration(info: Self.info(feed: "http://mono.example/appcast.xml")) == nil)
        #expect(UpdateConfiguration(info: Self.info(feed: "http://127.0.0.1.example.com/a.xml")) == nil)
        #expect(UpdateConfiguration(info: Self.info(feed: "http://127.0.0.1:8123/a.xml"))?.staysOnThisMac == true)
        #expect(UpdateConfiguration(info: Self.info(archives: "https://github.com/A/B")) == nil)
        #expect(UpdateConfiguration(info: [:]) == nil)
    }

    @Test(arguments: [
        ("https://github.com/A/B/releases/download/v1/MONO.dmg", true),
        ("https://github.com/A/B/releases/download/../../../X/Y/MONO.dmg", false),
        ("https://github.com/A/B/releases/download/%2e%2e/MONO.dmg", false),
        ("https://github.com/A/B/releases/download/v1/MONO.dmg?x=1", false),
        ("https://github.com/A/Bad/releases/download/v1/MONO.dmg", false),
        ("https://user@github.com/A/B/releases/download/v1/MONO.dmg", false),
        ("http://github.com/A/B/releases/download/v1/MONO.dmg", false),
    ])
    func theFileComesFromTheDeclaredPlace(_ address: String, _ isAllowed: Bool) throws {
        let configuration = try #require(UpdateConfiguration(info: Self.info()))
        #expect(configuration.allows(URL(string: address)) == isAllowed)
        #expect(!configuration.allows(nil))
    }
}

@Suite struct UpdateProblemTests {
    private static func sparkle(_ code: SUError, _ cause: NSError? = nil) -> NSError {
        NSError(domain: SUSparkleErrorDomain, code: Int(code.rawValue), userInfo: cause.map { [NSUnderlyingErrorKey: $0] } ?? [:])
    }
    private static func network(_ code: Int) -> NSError { NSError(domain: NSURLErrorDomain, code: code) }

    @Test func eachCauseHasItsProblem() {
        let cases: [(NSError, UpdateProblem.Stage, UpdateProblem)] = [
            (Self.sparkle(.downloadError, Self.network(NSURLErrorNotConnectedToInternet)), .checking, .offline),
            (Self.sparkle(.downloadError, Self.network(NSURLErrorCannotConnectToHost)), .checking, .feedUnreadable),
            (Self.sparkle(.appcastParseError, Self.sparkle(.validationError)), .checking, .feedUnreadable),
            (Self.network(NSURLErrorNetworkConnectionLost), .downloading, .downloadFailed),
            (Self.sparkle(.installationError, Self.sparkle(.installationError, Self.sparkle(.validationError))), .preparing, .badSignature),
            (Self.sparkle(.unarchivingError), .preparing, .installationFailed),
            (Self.sparkle(.downgradeError), .preparing, .installationFailed),
            (Self.sparkle(.runningTranslocated), .checking, .notInstallable),
            (Self.sparkle(.runningFromDiskImageError), .checking, .notInstallable),
            (Self.sparkle(.installationWriteNoPermissionError), .preparing, .notInstallable),
            (Self.sparkle(.unarchivingError, NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))), .preparing, .diskFull),
            (NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError), .downloading, .diskFull),
        ]
        for (error, stage, problem) in cases { #expect(UpdateProblem(error, during: stage) == problem, "\(error) \(stage)") }
    }

    @Test func lowDataModeIsNamed() {
        let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet, userInfo: [
            NSURLErrorNetworkUnavailableReasonKey: URLError.NetworkUnavailableReason.constrained.rawValue,
        ])
        #expect(UpdateProblem(Self.sparkle(.downloadError, error), during: .downloading) == .lowData)
    }
}

@Suite struct UpdateSiteTests {
    private let offer = UpdateOffer(version: "1", build: "2", bytes: 1_000)

    @Test func onlyAnApplicationThatCanBeReplaced() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mono-site-\(UUID().uuidString)")
        let app = folder.appendingPathComponent("MONO.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        #expect(UpdateSite(bundle: app).problem(for: offer) == nil)
        #expect(UpdateSite(bundle: folder).problem(for: offer) == .notInstallable, "not an application")
        #expect(UpdateSite(bundle: app).problem(for: UpdateOffer(version: "1", build: "2", bytes: .max)) == .diskFull)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        #expect(UpdateSite(bundle: app).problem(for: offer) == .notInstallable, "a folder it may not write to")
        #expect(UpdateSite(bundle: URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/y/d/MONO.app")).problem(for: offer) == .notInstallable)
    }
}

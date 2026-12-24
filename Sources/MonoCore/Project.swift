// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Where MONO lives in public, in one place.
public enum MonoProject {
    /// The official site.
    public static let siteHost = "mono.sedra.studio"
    public static let site = "https://\(siteHost)"
    /// The signed list of versions, on the site.
    /// `Resources/Info.plist` holds the same address (a test compares them).
    public static let feedPath = "/appcast.xml"
    public static let feed = site + feedPath
    public static let repositoryPath = "/Sesedra/MONO"
    public static let repository = "https://github.com\(repositoryPath)"
    /// Where a person finds every version: the way out when MONO cannot
    /// update itself.
    public static let releases = "https://github.com\(repositoryPath)/releases"
    /// Where a person writes a new issue.
    public static let newIssue = "https://github.com\(repositoryPath)/issues/new"
    /// Where every published file of every version is.
    public static let archivesPath = "\(repositoryPath)/releases/download/"
    public static let archives = "https://github.com" + archivesPath

    /// The User-Agent of every question MONO asks: the application, its
    /// version, a public address. Never anything about the user.
    public static func identification(version: String) -> String { "MONO/\(version) (+\(site))" }
}

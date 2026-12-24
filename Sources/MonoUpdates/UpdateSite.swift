// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Whether MONO can be replaced where it is. Looked at before a download, so
/// that nobody waits for a file that cannot be installed, and so that macOS
/// never asks for an administrator's password on behalf of an update.
public struct UpdateSite: Sendable {
    let bundle: URL
    /// Room for the archive, the application unpacked from it and the copy put aside.
    static let roomPerArchiveByte: Int64 = 8
    static let minimumRoom: Int64 = 200_000_000

    public init(bundle: URL = Bundle.main.bundleURL) { self.bundle = bundle }

    public func problem(for offer: UpdateOffer) -> UpdateProblem? {
        let folder = bundle.deletingLastPathComponent().path
        guard bundle.pathExtension == "app", !bundle.path.contains("/AppTranslocation/"),
              access(bundle.path, W_OK) == 0, access(folder, W_OK) == 0
        else { return .notInstallable }
        let needed = Self.room(for: offer.bytes)
        for place in [folder, NSHomeDirectory()] {
            if let free = Self.free(at: place), free < needed { return .diskFull }
        }
        return nil
    }

    static func room(for bytes: Int64?) -> Int64 {
        let (room, isTooMuch) = max(bytes ?? 0, 0).multipliedReportingOverflow(by: roomPerArchiveByte)
        return isTooMuch ? .max : max(room, minimumRoom)
    }

    private static func free(at path: String) -> Int64? {
        var facts = statfs()
        guard statfs(path, &facts) == 0 else { return nil }
        return Int64(clamping: UInt64(facts.f_bavail) * UInt64(facts.f_bsize))
    }
}

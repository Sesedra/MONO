// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

/// Independent review of 2026-12-24. See `IslandStabilisationQATests`.
@Suite("What MONO says of the Accessibility permission: stabilisation review")
struct PermissionClaimsQATests {
    @Test("SQ-3: no text says that Windows alone uses it, since the Island reads the menus with it")
    func windowsAlone() {
        let claims = SourceTree.files.filter { $0.code.contains("used by Windows alone") }.map(\.path)
        #expect(claims.isEmpty)
    }
}

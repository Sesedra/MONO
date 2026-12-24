// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Security

/// How this copy is signed, for one question: will macOS recognise the next
/// version as the same application, and keep the permissions the user gave?
public enum CodeSignature {
    /// Signed ad hoc, a copy is known by its exact contents: the next version
    /// is a stranger. With any certificate, ours or Apple's, it is not.
    public static let isAdHoc: Bool = {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return true }
        var file: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file else { return true }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(file, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let flags = (info as? [CFString: Any])?[kSecCodeInfoFlags] as? UInt32
        else { return true }
        return SecCodeSignatureFlags(rawValue: flags).contains(.adhoc)
    }()
}

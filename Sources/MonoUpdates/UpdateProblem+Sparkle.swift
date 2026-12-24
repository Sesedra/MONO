// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Sparkle

extension UpdateProblem {
    enum Stage { case checking, downloading, preparing }

    /// One sentence for the user out of a chain of errors. Sparkle wraps the
    /// cause several times: all of it is read.
    init(_ error: any Error, during stage: Stage) {
        let causes = Self.causes(of: error as NSError)
        func holds(_ domain: String, _ codes: Set<Int>) -> Bool {
            causes.contains { $0.domain == domain && codes.contains($0.code) }
        }
        func sparkle(_ codes: SUError...) -> Bool { holds(SUSparkleErrorDomain, Set(codes.map { Int($0.rawValue) })) }

        if holds(NSPOSIXErrorDomain, [Int(ENOSPC), Int(EDQUOT)]) || holds(NSCocoaErrorDomain, [NSFileWriteOutOfSpaceError]) {
            self = .diskFull
        } else if sparkle(.runningFromDiskImageError, .runningTranslocated, .installationWriteNoPermissionError, .authenticationFailure)
            || holds(NSCocoaErrorDomain, [NSFileWriteNoPermissionError, NSFileWriteVolumeReadOnlyError]) {
            self = .notInstallable
        } else if sparkle(.validationError, .signatureError) {
            // A list that is badly signed is not read; a file is thrown away.
            self = stage == .checking ? .feedUnreadable : .badSignature
        } else if causes.contains(where: { ($0 as? URLError)?.networkUnavailableReason == .constrained }) {
            self = .lowData
        } else if holds(NSURLErrorDomain, [NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff]) {
            self = .offline
        } else {
            self = switch stage {
            case .checking: .feedUnreadable
            case .downloading: .downloadFailed
            case .preparing: .installationFailed
            }
        }
    }

    private static func causes(of error: NSError, depth: Int = 0) -> [NSError] {
        guard depth < 8 else { return [error] }
        var next = error.userInfo[NSMultipleUnderlyingErrorsKey] as? [NSError] ?? []
        if let one = error.userInfo[NSUnderlyingErrorKey] as? NSError { next.append(one) }
        return [error] + next.flatMap { causes(of: $0, depth: depth + 1) }
    }
}

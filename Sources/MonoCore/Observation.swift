// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Observation

/// Handle for an observation started with `observeContinuously`.
@MainActor
public final class ObservationToken {
    private var isCancelled = false
    private let track: @MainActor () -> Void
    private let onChange: @MainActor () -> Void

    fileprivate init(track: @escaping @MainActor () -> Void, onChange: @escaping @MainActor () -> Void) {
        self.track = track
        self.onChange = onChange
    }

    public func cancel() { isCancelled = true }

    fileprivate func arm() {
        guard !isCancelled else { return }
        withObservationTracking {
            track()
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, !self.isCancelled else { return }
                self.onChange()
                self.arm()
            }
        }
    }
}

/// Calls `onChange` every time an `@Observable` property read inside `track`
/// changes, until the returned token is cancelled or released.
///
/// `withObservationTracking` fires once; this re-arms it. Changes made in the
/// same turn of the run loop are coalesced into one callback.
@MainActor
public func observeContinuously(
    _ track: @escaping @MainActor () -> Void,
    onChange: @escaping @MainActor () -> Void
) -> ObservationToken {
    let token = ObservationToken(track: track, onChange: onChange)
    token.arm()
    return token
}

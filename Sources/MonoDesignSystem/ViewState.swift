// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// View-local state. Use `@ViewState` wherever you would write `@State`.
///
/// Why this exists: in the macOS 26+ SDK, the `@State` attribute resolves to a
/// macro whose compiler plugin (`SwiftUIMacros`) ships with Xcode but not with
/// the Command Line Tools. MONO must build with the Command Line Tools alone,
/// so it names the underlying property wrapper type directly. Behaviour is
/// identical: this is `SwiftUI.State`, not a reimplementation.
public typealias ViewState = SwiftUI.State

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoCore
import os

extension MonoLog {
    /// Counts, timings and outcomes only: never a file name, a path, a colour or recognised text.
    static let creative = Logger(subsystem: subsystem, category: "creative")
}

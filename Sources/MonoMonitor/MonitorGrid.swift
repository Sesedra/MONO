// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoDesignSystem

/// How the panel arranges its tiles. Pure.
enum MonitorGrid {
    /// The processor takes a row; the others go two by two, and one left
    /// alone takes the width.
    static func rows(_ metrics: [MonitorMetric]) -> [[MonitorMetric]] {
        var rows: [[MonitorMetric]] = metrics.contains(.cpu) ? [[.cpu]] : []
        let others = metrics.filter { $0 != .cpu }
        for start in stride(from: 0, to: others.count, by: 2) {
            rows.append(Array(others[start..<min(start + 2, others.count)]))
        }
        return rows
    }

    /// Where an arrow key leads. It stops at the edges. With no cursor yet,
    /// any arrow gives the first tile.
    static func metric(from current: MonitorMetric?, moving direction: MonoMoveDirection, in rows: [[MonitorMetric]]) -> MonitorMetric? {
        guard let current, let row = rows.firstIndex(where: { $0.contains(current) }),
              let column = rows[row].firstIndex(of: current)
        else { return rows.first?.first }
        switch direction {
        case .left: return column > 0 ? rows[row][column - 1] : current
        case .right: return column + 1 < rows[row].count ? rows[row][column + 1] : current
        case .up, .down:
            let next = direction == .up ? row - 1 : row + 1
            guard rows.indices.contains(next) else { return current }
            return rows[next][min(column, rows[next].count - 1)]
        }
    }
}

// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoCore
import Observation

/// The Island's battery state, shared by everything that needs it: the
/// battery widget (to show it) and the controller (to announce the charger).
///
/// It outlives the Island module, like the widget registry, so the built-in
/// battery widget can be created once. The running Island binds it to a
/// `PowerSourceProviding`; the source itself is started only while someone
/// holds the feed, and stopped with the last release.
@MainActor
@Observable
public final class IslandPowerFeed {
    public typealias Listener = @MainActor (_ previous: BatteryState, _ current: BatteryState) -> Void

    public private(set) var state: BatteryState = .desktop
    /// True while a source is bound and running: `state` is live.
    public private(set) var isLive = false

    @ObservationIgnored private var source: (any PowerSourceProviding)?
    @ObservationIgnored private var holders = 0
    @ObservationIgnored private var listeners: [UInt64: Listener] = [:]
    @ObservationIgnored private var nextToken: UInt64 = 1
    @ObservationIgnored private var isRefreshing = false

    public init() {}

    #if DEBUG
    /// A feed that already says `state`, for off-screen renders.
    public init(previewing state: BatteryState) {
        self.state = state
        isLive = true
    }
    #endif

    // MARK: Diagnostics (used by tests)

    public var holderCount: Int { holders }
    public var listenerCount: Int { listeners.count }
    public var isBound: Bool { source != nil }

    // MARK: Binding (the running Island)

    func bind(_ source: any PowerSourceProviding) {
        unbind()
        self.source = source
        state = source.current
        if holders > 0 { startSource() }
    }

    func unbind() {
        stopSource()
        source = nil
    }

    /// Re-reads the source now (after wake). What changed while the Mac
    /// slept is not news: listeners are not told.
    func refresh() {
        guard let source, isLive else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        (source as? SystemPowerSource)?.refresh()
        update(source.current)
    }

    // MARK: Holding (whoever needs live values)

    public func acquire() {
        holders += 1
        if holders == 1 { startSource() }
    }

    public func release() {
        guard holders > 0 else { return }
        holders -= 1
        if holders == 0 { stopSource() }
    }

    /// Calls `listener` on every change while the feed is live.
    func addListener(_ listener: @escaping Listener) -> UInt64 {
        let token = nextToken
        nextToken += 1
        listeners[token] = listener
        return token
    }

    func removeListener(_ token: UInt64) {
        listeners[token] = nil
    }

    // MARK: Internals

    private func startSource() {
        guard let source, !isLive else { return }
        isLive = true
        source.start { [weak self] state in self?.update(state) }
        // Not a change to announce: this is where the feed starts from.
        state = source.current
    }

    private func stopSource() {
        guard isLive else { return }
        isLive = false
        source?.stop()
    }

    private func update(_ new: BatteryState) {
        let previous = state
        guard previous != new else { return }
        state = new
        guard !isRefreshing else { return }
        for listener in listeners.values { listener(previous, new) }
    }
}

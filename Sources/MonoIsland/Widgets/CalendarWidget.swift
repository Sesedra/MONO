// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoCore
import MonoDesignSystem
import Observation
import SwiftUI

/// The clock of the resting Island, and the next calendar event once the
/// user has allowed Calendar access.
///
/// Without access nothing is read: no event store exists, and the widget is
/// `.locked` with the action that fits (ask, or open System Settings when the
/// system will not ask again). The time needs no permission and always shows.
///
/// With access it reads today's and tomorrow's events when the calendar
/// database changes, at midnight and when the clock is set, and re-evaluates
/// at each event's start and end with a one-shot timer. Nothing polls.
@MainActor
@Observable
public final class CalendarWidget: IslandWidget {
    public let id = IslandWidgetID.calendar
    public let title = "Calendar"
    public let symbolName = "calendar"
    public let priority = 60

    /// Calendar access as last read from the system.
    public private(set) var access: PermissionStatus
    public private(set) var next: CalendarNextEvent?

    /// Raise a high-priority Island activity shortly before an event starts.
    @ObservationIgnored public var announcesUpcomingEvents: Bool {
        didSet { if announcesUpcomingEvents != oldValue { evaluate() } }
    }

    @ObservationIgnored private let permissions: any PermissionProviding
    @ObservationIgnored private let arbiter: ActivityArbiter?
    @ObservationIgnored private let announcementLead: TimeInterval
    @ObservationIgnored private let makeStore: @MainActor () -> any CalendarEventStoring
    @ObservationIgnored private let scheduler: any WidgetScheduling
    @ObservationIgnored private let notifications: NotificationCenter
    @ObservationIgnored private let calendar: () -> Calendar
    @ObservationIgnored private let openCalendarApp: @MainActor () -> Void
    @ObservationIgnored private let openPrivacySettings: @MainActor () -> Void
    @ObservationIgnored private let refreshPermissions: (@MainActor () -> Void)?
    @ObservationIgnored private var permissionCheck: Task<Void, Never>?

    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var store: (any CalendarEventStoring)?
    @ObservationIgnored private var events: [CalendarEventSummary] = []
    @ObservationIgnored private var announced: Set<String> = []
    @ObservationIgnored private var transitionTimer: WidgetScheduledWork?
    @ObservationIgnored private var reloadTimer: WidgetScheduledWork?
    @ObservationIgnored private var clockObservers: [any NSObjectProtocol] = []
    @ObservationIgnored private var permissionObservation: ObservationToken?
    @ObservationIgnored private var requestTask: Task<Void, Never>?

    public static let calendarBundleIdentifier = "com.apple.iCal"
    /// System Settings ▸ Privacy & Security ▸ Calendars.
    public static let privacySettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars"
    )!

    /// - Parameters:
    ///   - permissions: read for the Calendar status, and asked once when the
    ///     user presses "Allow Calendar Access".
    ///   - arbiter: where the "starts soon" activity goes. `nil`: none.
    ///   - makeStore: `nil` uses EventKit. Called only after access is granted.
    ///   - refreshPermissions: asks the provider to read the system's answer
    ///     again, without prompting. A provider that caches (`PermissionCenter`
    ///     re-reads only when MONO becomes active, which a menu bar app rarely
    ///     does) would otherwise keep showing a consent the user has just
    ///     given or withdrawn in System Settings.
    public init(
        permissions: any PermissionProviding,
        arbiter: ActivityArbiter? = nil,
        announcesUpcomingEvents: Bool = false,
        announcementLead: TimeInterval = 5 * 60,
        makeStore: (@MainActor () -> any CalendarEventStoring)? = nil,
        scheduler: (any WidgetScheduling)? = nil,
        notifications: NotificationCenter = .default,
        calendar: @escaping () -> Calendar = { .autoupdatingCurrent },
        openCalendarApp: (@MainActor () -> Void)? = nil,
        openPrivacySettings: (@MainActor () -> Void)? = nil,
        refreshPermissions: (@MainActor () -> Void)? = nil
    ) {
        self.permissions = permissions
        self.arbiter = arbiter
        self.announcesUpcomingEvents = announcesUpcomingEvents
        self.announcementLead = announcementLead
        self.makeStore = makeStore ?? { EventKitCalendarStore() }
        self.scheduler = scheduler ?? TaskWidgetScheduler()
        self.notifications = notifications
        self.calendar = calendar
        self.openCalendarApp = openCalendarApp ?? {
            guard let url = NSWorkspace.shared.urlForApplication(
                withBundleIdentifier: CalendarWidget.calendarBundleIdentifier
            ) else { return }
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
        self.openPrivacySettings = openPrivacySettings ?? {
            NSWorkspace.shared.open(CalendarWidget.privacySettingsURL)
        }
        self.refreshPermissions = refreshPermissions
        // A pure read: it never prompts.
        access = permissions.status(of: .calendar)
    }

    // MARK: Contract

    public var availability: IslandWidgetAvailability {
        switch access {
        case .granted:
            next == nil ? .empty(message: "No upcoming events") : .available
        case .notDetermined:
            .locked(message: "Calendar access needed")
        case .denied, .notGranted:
            .locked(message: "Calendar access is off")
        }
    }

    /// The clock is always worth a place at rest; an event about to start
    /// takes the leading side.
    public var compactPresence: IslandCompactPresence {
        next?.phase == .imminent ? .prominent : .standard
    }

    public var hue: MonoHue? { .neutral }

    /// Two lines of text need a little more than the default compact tile.
    public func expandedHeight(for density: IslandDensity) -> CGFloat {
        if availability.isAvailable { return IslandExpressiveTile.height(for: density) }
        return switch density {
        case .compact: 52
        case .regular: 56
        case .comfortable: 64
        }
    }

    public func makeCompactView(context: IslandWidgetContext) -> AnyView {
        AnyView(CalendarCompactView(widget: self, context: context))
    }

    public func makeExpandedView(context: IslandWidgetContext) -> AnyView {
        AnyView(CalendarExpandedView(widget: self, context: context))
    }

    public var actions: [IslandWidgetAction] {
        [
            IslandWidgetAction(id: "calendar.open", title: "Open Calendar", symbolName: "calendar") { [weak self] in
                self?.openCalendarApp()
            },
        ]
    }

    public var unlockAction: IslandWidgetAction? {
        switch access {
        case .granted:
            return nil
        case .notDetermined:
            return IslandWidgetAction(
                id: "calendar.allowAccess", title: "Allow Calendar Access", symbolName: "calendar.badge.plus"
            ) { [weak self] in self?.requestAccess() }
        case .denied, .notGranted:
            // Refused, restricted or write-only: the system will not ask
            // again, so the only way forward is System Settings.
            return IslandWidgetAction(
                id: "calendar.openPrivacySettings", title: "Open System Settings", symbolName: "gearshape"
            ) { [weak self] in self?.openPrivacySettings() }
        }
    }

    // MARK: Lifetime

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        // `PermissionCenter` is observable: this fires when it re-reads the
        // system (MONO becoming active after a visit to System Settings).
        permissionObservation = observeContinuously({ [weak self] in
            _ = self?.permissions.status(of: .calendar)
        }, onChange: { [weak self] in
            self?.permissionMayHaveChanged()
        })
        // Pushed by the system: midnight, the clock being set, a new time zone.
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            clockObservers.append(notifications.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            })
        }
        reload()
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false
        permissionObservation?.cancel()
        permissionObservation = nil
        for observer in clockObservers { notifications.removeObserver(observer) }
        clockObservers.removeAll()
        requestTask?.cancel()
        requestTask = nil
        forgetEverything()
    }

    public func setVisible(_ visible: Bool) {
        permissionCheck?.cancel()
        permissionCheck = nil
        guard isStarted, visible else { return }
        // The Island opened: ask the system, not the cache, after the first frame.
        permissionCheck = Task { [weak self] in
            try? await Task.sleep(for: IslandOpening.dataDelay)
            guard !Task.isCancelled, let self, self.isStarted else { return }
            self.permissionCheck = nil
            self.refreshPermissions?()
            self.permissionMayHaveChanged()
        }
    }

    // MARK: Permission

    /// The user pressed "Allow Calendar Access": the one place a prompt comes from.
    func requestAccess() {
        guard isStarted, requestTask == nil else { return }
        let permissions = permissions
        requestTask = Task { @MainActor [weak self] in
            _ = await permissions.request(.calendar)
            guard let self, !Task.isCancelled else { return }
            self.requestTask = nil
            self.reload()
        }
    }

    private func permissionMayHaveChanged() {
        guard isStarted, permissions.status(of: .calendar) != access else { return }
        reload()
    }

    // MARK: Reading

    /// Re-reads the permission and, only if granted, today's and tomorrow's events.
    private func reload() {
        guard isStarted else { return }
        reloadTimer?.cancel()
        reloadTimer = nil

        // Every reload follows an event (the database changed, the day
        // changed, a timer for an event): a good moment to learn that access
        // was withdrawn, before reading anything.
        refreshPermissions?()
        let status = permissions.status(of: .calendar)
        if status != access { access = status }
        guard status.isGranted else {
            forgetEverything()
            return
        }

        if store == nil {
            let created = makeStore()
            created.startObserving { [weak self] in self?.storeDidChange() }
            store = created
        }
        let now = scheduler.now
        events = store?.events(in: CalendarPlanner.window(now: now, calendar: calendar())) ?? []
        announced.formIntersection(events.map(\.id))
        evaluate()
    }

    /// Drops the store and every event read from it.
    private func forgetEverything() {
        transitionTimer?.cancel()
        transitionTimer = nil
        reloadTimer?.cancel()
        reloadTimer = nil
        store?.stopObserving()
        store = nil
        events = []
        announced = []
        if next != nil { next = nil }
    }

    /// The database changes in bursts while it syncs: read once they settle.
    private func storeDidChange() {
        guard isStarted, reloadTimer == nil else { return }
        reloadTimer = scheduler.scheduleOnce(at: scheduler.now.addingTimeInterval(0.5)) { [weak self] in
            self?.reload()
        }
    }

    /// Chooses the event to show from what was last read, and arms one timer
    /// for the next moment the choice can change.
    private func evaluate() {
        guard isStarted, access.isGranted else { return }
        let now = scheduler.now
        let updated = CalendarPlanner.nextEvent(in: events, now: now, calendar: calendar())
        if updated != next { next = updated }
        announceIfDue(now)

        transitionTimer?.cancel()
        transitionTimer = CalendarPlanner.nextTransition(
            in: events, after: now, announcementLead: announcesUpcomingEvents ? announcementLead : nil
        ).map { date in
            scheduler.scheduleOnce(at: date) { [weak self] in self?.evaluate() }
        }
    }

    private func announceIfDue(_ now: Date) {
        guard announcesUpcomingEvents, let arbiter,
              let event = CalendarPlanner.eventToAnnounce(in: events, now: now, lead: announcementLead),
              !announced.contains(event.id)
        else { return }
        announced.insert(event.id)
        let countdown = CalendarCountdown.make(for: CalendarNextEvent(event: event, phase: .imminent), now: now)
        arbiter.submit(ActivityRequest(
            source: .island,
            kind: .calendar,
            priority: .high,
            symbolName: "calendar",
            title: event.title.isEmpty ? "Untitled event" : event.title,
            isTitleVerbatim: !event.title.isEmpty,
            value: countdown.text(),
            coalescingKey: "calendar.upcoming"
        ))
    }

    // MARK: Test access

    var hasStore: Bool { store != nil }
    var hasPendingRequest: Bool { requestTask != nil }
    var observerCount: Int { clockObservers.count + (permissionObservation == nil ? 0 : 1) }
    func waitForRequest() async { await requestTask?.value }
}

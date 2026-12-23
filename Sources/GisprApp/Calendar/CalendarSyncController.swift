import AppKit
import EventKit
import Foundation
import GisprCore
import Observation

private final class NotificationObserverBag: @unchecked Sendable {
    var storeObserver: NSObjectProtocol?
    var wakeObserver: NSObjectProtocol?

    deinit {
        if let storeObserver {
            NotificationCenter.default.removeObserver(storeObserver)
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
    }
}

@MainActor
@Observable
final class CalendarSyncController {
    private(set) var calendars: [CalendarSourceInfo] = []
    private(set) var upcomingEvents: [CalendarEvent] = []
    private(set) var activeReminderEvent: CalendarEvent?
    private(set) var lastRefreshedAt: Date?

    private let provider: CalendarProvider
    private let permissions: PermissionsManager
    private let settingsProvider: @MainActor () -> AppSettings
    private let activeCalendarEventIDProvider: @MainActor () -> String?

    @ObservationIgnored private var rawEvents: [CalendarEvent] = []
    @ObservationIgnored private var dismissedEventIDs: Set<String> = []
    @ObservationIgnored private var snoozedUntilByEventID: [String: Date] = [:]
    @ObservationIgnored private var scheduleTask: Task<Void, Never>?
    @ObservationIgnored private let observerBag = NotificationObserverBag()

    init(
        provider: CalendarProvider = EventKitCalendarProvider(),
        permissions: PermissionsManager,
        settingsProvider: @escaping @MainActor () -> AppSettings,
        activeCalendarEventIDProvider: @escaping @MainActor () -> String?
    ) {
        self.provider = provider
        self.permissions = permissions
        self.settingsProvider = settingsProvider
        self.activeCalendarEventIDProvider = activeCalendarEventIDProvider
        registerObservers()
    }

    deinit {
        scheduleTask?.cancel()
    }

    var todayEvents: [CalendarEvent] {
        let calendar = Calendar.current
        return upcomingEvents.filter { calendar.isDateInToday($0.startDate) }
    }

    var nextImminentEvent: CalendarEvent? {
        let now = Date()
        let horizon = now.addingTimeInterval(3600)
        return upcomingEvents.first { event in
            event.startDate <= horizon && event.endDate > now && (!settingsProvider().reminderOnlyForRealMeetings || event.isRealMeeting)
        }
    }

    func refresh() async {
        permissions.refresh()
        let settings = settingsProvider()
        guard settings.calendarSyncEnabled, permissions.calendarAuthorized else {
            calendars = []
            rawEvents = []
            upcomingEvents = []
            activeReminderEvent = nil
            scheduleTask?.cancel()
            return
        }

        let now = Date()
        let end = now.addingTimeInterval(24 * 3600)
        let fetchedCalendars = await provider.listCalendars()
        let fetchedEvents = await provider.fetchEvents(from: now.addingTimeInterval(-3600), to: end)

        calendars = fetchedCalendars
        rawEvents = fetchedEvents
        lastRefreshedAt = now
        recomputeDerivedState(now: now)
    }

    func applySettingsChange() {
        let settings = settingsProvider()
        guard settings.calendarSyncEnabled, permissions.calendarAuthorized else {
            upcomingEvents = []
            activeReminderEvent = nil
            scheduleTask?.cancel()
            return
        }
        recomputeDerivedState(now: Date())
        if calendars.isEmpty {
            Task { @MainActor [weak self] in
                await self?.refresh()
            }
        }
    }

    func dismissReminder(for eventID: String) {
        dismissedEventIDs.insert(eventID)
        snoozedUntilByEventID.removeValue(forKey: eventID)
        if activeReminderEvent?.id == eventID {
            activeReminderEvent = nil
        }
        recomputeDerivedState(now: Date())
    }

    func snoozeReminder(for eventID: String, minutes: Int = 5) {
        snoozedUntilByEventID[eventID] = Date().addingTimeInterval(TimeInterval(max(1, minutes) * 60))
        if activeReminderEvent?.id == eventID {
            activeReminderEvent = nil
        }
        recomputeDerivedState(now: Date())
    }

    func clearActiveReminderIfMatching(_ eventID: String) {
        dismissedEventIDs.insert(eventID)
        snoozedUntilByEventID.removeValue(forKey: eventID)
        if activeReminderEvent?.id == eventID {
            activeReminderEvent = nil
        }
        recomputeDerivedState(now: Date())
    }

    func evaluateRemindersNow() {
        recomputeDerivedState(now: Date())
    }

    private func recomputeDerivedState(now: Date) {
        let settings = settingsProvider()
        let enabledSet = settings.enabledCalendarIDs.map(Set.init)

        let filtered = CalendarReminderEngine.filterUpcomingEvents(
            rawEvents,
            now: now,
            enabledCalendarIDs: enabledSet,
            skipAllDayAndDeclined: settings.skipAllDayAndDeclinedEvents
        )
        upcomingEvents = filtered

        let activeIDs = Set(filtered.map(\.id))
        dismissedEventIDs = dismissedEventIDs.intersection(activeIDs)
        snoozedUntilByEventID = snoozedUntilByEventID.filter { activeIDs.contains($0.key) }

        activeReminderEvent = CalendarReminderEngine.nextReminderEvent(
            from: filtered,
            now: now,
            leadMinutes: settings.meetingReminderLeadMinutes,
            onlyRealMeetings: settings.reminderOnlyForRealMeetings,
            skipAllDayAndDeclined: settings.skipAllDayAndDeclinedEvents,
            dismissedEventIDs: dismissedEventIDs,
            snoozedUntilByEventID: snoozedUntilByEventID,
            activeCalendarEventID: activeCalendarEventIDProvider()
        )

        scheduleNextTick(from: filtered, now: now, settings: settings)
    }

    private func scheduleNextTick(from events: [CalendarEvent], now: Date, settings: AppSettings) {
        scheduleTask?.cancel()
        let interval = CalendarReminderEngine.nextWakeInterval(
            from: events,
            now: now,
            leadMinutes: settings.meetingReminderLeadMinutes,
            snoozedUntilByEventID: snoozedUntilByEventID,
            defaultInterval: 300
        )

        scheduleTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(interval))
            } catch {
                return
            }
            guard let self else { return }
            if interval >= 299 {
                await self.refresh()
            } else {
                self.recomputeDerivedState(now: Date())
            }
        }
    }

    private func registerObservers() {
        observerBag.storeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refresh()
            }
        }
        observerBag.wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refresh()
            }
        }
    }
}

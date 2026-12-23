import Foundation

public enum CalendarReminderEngine {
    public static func filterUpcomingEvents(
        _ events: [CalendarEvent],
        now: Date,
        enabledCalendarIDs: Set<String>?,
        skipAllDayAndDeclined: Bool
    ) -> [CalendarEvent] {
        events
            .filter { event in
                guard event.endDate > now else { return false }
                if let enabledCalendarIDs, !enabledCalendarIDs.contains(event.calendarID) {
                    return false
                }
                if skipAllDayAndDeclined && (event.isAllDay || event.isDeclined) {
                    return false
                }
                return true
            }
            .sorted { lhs, rhs in
                if lhs.startDate != rhs.startDate {
                    return lhs.startDate < rhs.startDate
                }
                return lhs.title < rhs.title
            }
    }

    public static func nextReminderEvent(
        from events: [CalendarEvent],
        now: Date,
        leadMinutes: Int,
        onlyRealMeetings: Bool,
        skipAllDayAndDeclined: Bool,
        dismissedEventIDs: Set<String>,
        snoozedUntilByEventID: [String: Date],
        activeCalendarEventID: String?
    ) -> CalendarEvent? {
        let leadSeconds = TimeInterval(max(0, leadMinutes) * 60)

        let candidates = events
            .filter { event in
                guard !dismissedEventIDs.contains(event.id) else { return false }
                guard event.id != activeCalendarEventID else { return false }
                guard event.endDate > now else { return false }
                if skipAllDayAndDeclined && (event.isAllDay || event.isDeclined) {
                    return false
                }
                if onlyRealMeetings && !event.isRealMeeting {
                    return false
                }

                if let snoozedUntil = snoozedUntilByEventID[event.id] {
                    return now >= snoozedUntil
                }

                let triggerStart = event.startDate.addingTimeInterval(-leadSeconds)
                let triggerEnd = min(event.endDate, event.startDate.addingTimeInterval(600))
                return now >= triggerStart && now <= triggerEnd
            }
            .sorted { $0.startDate < $1.startDate }

        return candidates.first
    }

    public static func nextWakeInterval(
        from events: [CalendarEvent],
        now: Date,
        leadMinutes: Int,
        snoozedUntilByEventID: [String: Date],
        defaultInterval: TimeInterval = 300
    ) -> TimeInterval {
        let leadSeconds = TimeInterval(max(0, leadMinutes) * 60)
        var earliest = now.addingTimeInterval(defaultInterval)

        for event in events {
            guard event.endDate > now else { continue }
            let candidateDate: Date
            if let snoozedUntil = snoozedUntilByEventID[event.id] {
                candidateDate = snoozedUntil
            } else {
                candidateDate = event.startDate.addingTimeInterval(-leadSeconds)
            }
            if candidateDate > now && candidateDate < earliest {
                earliest = candidateDate
            }
        }

        let delta = earliest.timeIntervalSince(now)
        return min(defaultInterval, max(1, delta))
    }
}

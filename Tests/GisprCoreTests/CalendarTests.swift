import Foundation
import Testing
@testable import GisprCore

struct CalendarTests {
    @Test func extractsMeetingURLAndDetectsPlatform() {
        let meetURL = CalendarEvent.extractMeetingURL(
            url: nil,
            location: "Join: https://meet.google.com/abc-defg-hij.",
            notes: nil
        )
        #expect(meetURL?.absoluteString == "https://meet.google.com/abc-defg-hij")
        #expect(meetURL.map(MeetingVideoPlatform.detect(from:)) == .googleMeet)

        let zoomURL = CalendarEvent.extractMeetingURL(
            url: URL(string: "https://example.com/agenda"),
            location: nil,
            notes: "Video link https://us02web.zoom.us/j/123456789)"
        )
        #expect(zoomURL?.absoluteString == "https://us02web.zoom.us/j/123456789")
        #expect(zoomURL.map(MeetingVideoPlatform.detect(from:)) == .zoom)

        let teamsURL = CalendarEvent.extractMeetingURL(
            url: nil,
            location: nil,
            notes: "Microsoft Teams: https://teams.microsoft.com/l/meetup-join/19%3aabc"
        )
        #expect(teamsURL.map(MeetingVideoPlatform.detect(from:)) == .teams)

        let noneURL = CalendarEvent.extractMeetingURL(
            url: URL(string: "https://example.com/docs"),
            location: "Room 4B",
            notes: "No video call"
        )
        #expect(noneURL == nil)
    }

    @Test func infersTemplateAndRealMeetingStatus() {
        let now = Date()
        let end = now.addingTimeInterval(1800)

        let oneOnOne = CalendarEvent(
            id: "1",
            calendarID: "work",
            calendarName: "Work",
            title: "Weekly Sync with Maya",
            startDate: now,
            endDate: end,
            attendees: [
                CalendarAttendee(displayName: "You", email: "me@example.com", isSelf: true),
                CalendarAttendee(displayName: "Maya Lin", email: "maya@example.com"),
            ]
        )
        #expect(oneOnOne.recommendedTemplate == .oneOnOne)
        #expect(oneOnOne.isRealMeeting)

        let retro = CalendarEvent(
            id: "2",
            calendarID: "work",
            calendarName: "Work",
            title: "Sprint 12 Retro",
            startDate: now,
            endDate: end,
            meetingURL: URL(string: "https://meet.google.com/aaa-bbbb-ccc")
        )
        #expect(retro.recommendedTemplate == .retro)
        #expect(retro.isRealMeeting)

        let interview = CalendarEvent(
            id: "3",
            calendarID: "work",
            calendarName: "Work",
            title: "后端工程师面试",
            startDate: now,
            endDate: end
        )
        #expect(interview.recommendedTemplate == .interview)
        #expect(!interview.isRealMeeting)

        let focusBlock = CalendarEvent(
            id: "4",
            calendarID: "work",
            calendarName: "Work",
            title: "Focus Time",
            startDate: now,
            endDate: end,
            attendees: [CalendarAttendee(displayName: "You", isSelf: true)]
        )
        #expect(!focusBlock.isRealMeeting)
    }

    @Test func reminderEngineFiltersSnoozesSuppressesAndSchedulesWake() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let realSoon = CalendarEvent(
            id: "soon",
            calendarID: "work",
            calendarName: "Work",
            title: "Q2 Planning",
            startDate: now.addingTimeInterval(90),
            endDate: now.addingTimeInterval(1890),
            attendees: [CalendarAttendee(displayName: "Alex", email: "alex@example.com")],
            meetingURL: URL(string: "https://meet.google.com/xyz-uvwx-rst")
        )
        let soloBlock = CalendarEvent(
            id: "solo",
            calendarID: "work",
            calendarName: "Work",
            title: "Deep Work",
            startDate: now.addingTimeInterval(60),
            endDate: now.addingTimeInterval(3600)
        )
        let declined = CalendarEvent(
            id: "declined",
            calendarID: "work",
            calendarName: "Work",
            title: "Optional Sync",
            startDate: now.addingTimeInterval(30),
            endDate: now.addingTimeInterval(1800),
            isDeclined: true,
            meetingURL: URL(string: "https://meet.google.com/dec-line-eee")
        )
        let hiddenCalendar = CalendarEvent(
            id: "hidden",
            calendarID: "holidays",
            calendarName: "Holidays",
            title: "Holiday",
            startDate: now,
            endDate: now.addingTimeInterval(86400),
            isAllDay: true
        )

        let filtered = CalendarReminderEngine.filterUpcomingEvents(
            [realSoon, soloBlock, declined, hiddenCalendar],
            now: now,
            enabledCalendarIDs: ["work"],
            skipAllDayAndDeclined: true
        )
        #expect(filtered.map(\.id) == ["solo", "soon"])

        let reminder = CalendarReminderEngine.nextReminderEvent(
            from: filtered,
            now: now,
            leadMinutes: 2,
            onlyRealMeetings: true,
            skipAllDayAndDeclined: true,
            dismissedEventIDs: [],
            snoozedUntilByEventID: [:],
            activeCalendarEventID: nil
        )
        #expect(reminder?.id == "soon")

        let snoozed = CalendarReminderEngine.nextReminderEvent(
            from: filtered,
            now: now,
            leadMinutes: 2,
            onlyRealMeetings: true,
            skipAllDayAndDeclined: true,
            dismissedEventIDs: [],
            snoozedUntilByEventID: ["soon": now.addingTimeInterval(300)],
            activeCalendarEventID: nil
        )
        #expect(snoozed == nil)

        let wakeSnoozed = CalendarReminderEngine.nextWakeInterval(
            from: [realSoon],
            now: now,
            leadMinutes: 2,
            snoozedUntilByEventID: ["soon": now.addingTimeInterval(120)],
            defaultInterval: 300
        )
        #expect(wakeSnoozed == 120)

        let recordingSuppressed = CalendarReminderEngine.nextReminderEvent(
            from: filtered,
            now: now,
            leadMinutes: 2,
            onlyRealMeetings: true,
            skipAllDayAndDeclined: true,
            dismissedEventIDs: [],
            snoozedUntilByEventID: [:],
            activeCalendarEventID: "soon"
        )
        #expect(recordingSuppressed == nil)

        let dismissedSuppressed = CalendarReminderEngine.nextReminderEvent(
            from: filtered,
            now: now,
            leadMinutes: 2,
            onlyRealMeetings: true,
            skipAllDayAndDeclined: true,
            dismissedEventIDs: ["soon"],
            snoozedUntilByEventID: [:],
            activeCalendarEventID: nil
        )
        #expect(dismissedSuppressed == nil)
    }
}

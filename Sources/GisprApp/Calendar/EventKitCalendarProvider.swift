import AppKit
import EventKit
import Foundation
import GisprCore

final class EventKitCalendarProvider: CalendarProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var store: EKEventStore?

    private func authorizedStoreLocked() -> EKEventStore {
        if let existing = store {
            return existing
        }
        let fresh = EKEventStore()
        store = fresh
        return fresh
    }

    func listCalendars() async -> [CalendarSourceInfo] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            return []
        }

        return lock.withLock {
            var activeStore = authorizedStoreLocked()
            activeStore.refreshSourcesIfNecessary()
            var ekCalendars = activeStore.calendars(for: .event)
            if ekCalendars.isEmpty {
                activeStore = EKEventStore()
                store = activeStore
                activeStore.refreshSourcesIfNecessary()
                ekCalendars = activeStore.calendars(for: .event)
            }
            return ekCalendars
                .map { calendar in
                    CalendarSourceInfo(
                        id: calendar.calendarIdentifier,
                        title: calendar.title,
                        accountTitle: calendar.source?.title ?? "",
                        colorHex: Self.hexString(from: calendar.cgColor),
                        source: .eventKit
                    )
                }
                .sorted { lhs, rhs in
                    if lhs.accountTitle != rhs.accountTitle {
                        return lhs.accountTitle.localizedCaseInsensitiveCompare(rhs.accountTitle) == .orderedAscending
                    }
                    return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
                }
        }
    }

    func fetchEvents(from startDate: Date, to endDate: Date) async -> [CalendarEvent] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            return []
        }

        return lock.withLock {
            var activeStore = authorizedStoreLocked()
            activeStore.refreshSourcesIfNecessary()
            var predicate = activeStore.predicateForEvents(withStart: startDate, end: endDate, calendars: nil)
            var matched = activeStore.events(matching: predicate)
            if matched.isEmpty && activeStore.calendars(for: .event).isEmpty {
                activeStore = EKEventStore()
                store = activeStore
                activeStore.refreshSourcesIfNecessary()
                predicate = activeStore.predicateForEvents(withStart: startDate, end: endDate, calendars: nil)
                matched = activeStore.events(matching: predicate)
            }
            return matched.compactMap { ekEvent -> CalendarEvent? in
                guard let start = ekEvent.startDate,
                      let end = ekEvent.endDate else {
                    return nil
                }

                let attendees = (ekEvent.attendees ?? []).map { participant in
                    let rawName = participant.name ?? ""
                    let email = Self.extractEmail(from: participant.url)
                    let isOrganizer = ekEvent.organizer.map { $0.url == participant.url } ?? false
                    return CalendarAttendee(
                        displayName: rawName,
                        email: email,
                        isSelf: participant.isCurrentUser,
                        isOrganizer: isOrganizer
                    )
                }

                let isDeclined = (ekEvent.attendees ?? []).contains {
                    $0.isCurrentUser && $0.participantStatus == .declined
                }

                let meetingURL = CalendarEvent.extractMeetingURL(
                    url: ekEvent.url,
                    location: ekEvent.location,
                    notes: ekEvent.notes
                )

                let baseID = ekEvent.calendarItemExternalIdentifier ?? ekEvent.eventIdentifier ?? UUID().uuidString
                let instanceID = "\(baseID)@\(Int(start.timeIntervalSince1970))"

                return CalendarEvent(
                    id: instanceID,
                    calendarID: ekEvent.calendar.calendarIdentifier,
                    calendarName: ekEvent.calendar.title,
                    calendarColorHex: Self.hexString(from: ekEvent.calendar.cgColor),
                    title: ekEvent.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                        ? ekEvent.title!
                        : "Untitled Meeting",
                    startDate: start,
                    endDate: end,
                    isAllDay: ekEvent.isAllDay,
                    isDeclined: isDeclined,
                    attendees: attendees,
                    notes: ekEvent.notes ?? "",
                    meetingURL: meetingURL,
                    source: .eventKit
                )
            }
            .sorted { $0.startDate < $1.startDate }
        }
    }

    private static func extractEmail(from url: URL) -> String {
        let raw = url.absoluteString
        if raw.lowercased().hasPrefix("mailto:") {
            return String(raw.dropFirst(7))
        }
        return ""
    }

    private static func hexString(from cgColor: CGColor?) -> String {
        guard let cgColor,
              let nsColor = NSColor(cgColor: cgColor)?.usingColorSpace(.sRGB) else {
            return "#8AB4F8"
        }
        let r = Int(round(nsColor.redComponent * 255))
        let g = Int(round(nsColor.greenComponent * 255))
        let b = Int(round(nsColor.blueComponent * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

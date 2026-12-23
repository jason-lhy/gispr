import Foundation

public enum CalendarAccountSource: String, Codable, Equatable, Hashable, Sendable {
    case eventKit
    case googleOAuth
}

public struct CalendarSourceInfo: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let accountTitle: String
    public let colorHex: String
    public let source: CalendarAccountSource

    public init(
        id: String,
        title: String,
        accountTitle: String = "",
        colorHex: String = "#8AB4F8",
        source: CalendarAccountSource = .eventKit
    ) {
        self.id = id
        self.title = title
        self.accountTitle = accountTitle
        self.colorHex = colorHex
        self.source = source
    }

    public var displayLabel: String {
        let trimmedAccount = accountTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAccount.isEmpty, trimmedAccount.lowercased() != title.lowercased() else {
            return title
        }
        return "\(title) (\(trimmedAccount))"
    }
}

public struct CalendarAttendee: Codable, Equatable, Hashable, Sendable {
    public let displayName: String
    public let email: String
    public let isSelf: Bool
    public let isOrganizer: Bool

    public init(
        displayName: String,
        email: String = "",
        isSelf: Bool = false,
        isOrganizer: Bool = false
    ) {
        self.displayName = displayName
        self.email = email
        self.isSelf = isSelf
        self.isOrganizer = isOrganizer
    }

    public var preferredName: String {
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty {
            return trimmedName
        }
        return email.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum MeetingVideoPlatform: String, Codable, Equatable, Hashable, Sendable {
    case googleMeet
    case zoom
    case teams
    case webex
    case other

    public var shortLabel: String {
        switch self {
        case .googleMeet: "Meet"
        case .zoom: "Zoom"
        case .teams: "Teams"
        case .webex: "Webex"
        case .other: "Video"
        }
    }

    public static func detect(from url: URL) -> MeetingVideoPlatform {
        let host = url.host?.lowercased() ?? ""
        if host.contains("meet.google.com") { return .googleMeet }
        if host.contains("zoom.us") { return .zoom }
        if host.contains("teams.microsoft.com") || host.contains("teams.live.com") { return .teams }
        if host.contains("webex.com") { return .webex }
        return .other
    }
}

public struct CalendarEvent: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let calendarID: String
    public let calendarName: String
    public let calendarColorHex: String
    public let title: String
    public let startDate: Date
    public let endDate: Date
    public let isAllDay: Bool
    public let isDeclined: Bool
    public let attendees: [CalendarAttendee]
    public let notes: String
    public let meetingURL: URL?
    public let source: CalendarAccountSource

    public init(
        id: String,
        calendarID: String,
        calendarName: String,
        calendarColorHex: String = "#8AB4F8",
        title: String,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool = false,
        isDeclined: Bool = false,
        attendees: [CalendarAttendee] = [],
        notes: String = "",
        meetingURL: URL? = nil,
        source: CalendarAccountSource = .eventKit
    ) {
        self.id = id
        self.calendarID = calendarID
        self.calendarName = calendarName
        self.calendarColorHex = calendarColorHex
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.isDeclined = isDeclined
        self.attendees = attendees
        self.notes = notes
        self.meetingURL = meetingURL
        self.source = source
    }

    public var otherAttendees: [CalendarAttendee] {
        attendees.filter { !$0.isSelf }
    }

    public var isRealMeeting: Bool {
        !isAllDay && !isDeclined && (!otherAttendees.isEmpty || meetingURL != nil)
    }

    public var videoPlatform: MeetingVideoPlatform? {
        meetingURL.map(MeetingVideoPlatform.detect(from:))
    }

    public var recommendedTemplate: MeetingSummaryTemplate {
        let lower = title.lowercased()
        if lower.contains("retro") || lower.contains("retrospective") || title.contains("复盘") {
            return .retro
        }
        if lower.contains("interview") || title.contains("面试") {
            return .interview
        }
        if lower.contains("1:1") || lower.contains("1-on-1") || lower.contains("1 on 1") || otherAttendees.count == 1 {
            return .oneOnOne
        }
        return .general
    }

    public static func extractMeetingURL(url: URL?, location: String?, notes: String?) -> URL? {
        let knownDomains = [
            "meet.google.com",
            "zoom.us",
            "teams.microsoft.com",
            "teams.live.com",
            "webex.com",
        ]

        if let url,
           let scheme = url.scheme?.lowercased(),
           scheme == "https" || scheme == "http",
           let host = url.host?.lowercased(),
           knownDomains.contains(where: { host.contains($0) }) {
            return url
        }

        let candidates = [location ?? "", notes ?? ""]
        let pattern = #"https?://[^\s<>"')\]]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }

        for text in candidates where !text.isEmpty {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            let matches = regex.matches(in: text, range: range)
            for match in matches {
                guard let swiftRange = Range(match.range, in: text) else { continue }
                let trimmed = text[swiftRange].trimmingCharacters(in: CharacterSet(charactersIn: ".,;!?)]}>\"'"))
                guard let parsed = URL(string: trimmed),
                      let host = parsed.host?.lowercased(),
                      knownDomains.contains(where: { host.contains($0) }) else {
                    continue
                }
                return parsed
            }
        }
        return nil
    }
}

public struct MeetingContextHint: Equatable, Sendable {
    public let attendees: [String]
    public let agendaNotes: String

    public init(attendees: [String] = [], agendaNotes: String = "") {
        self.attendees = attendees
        self.agendaNotes = agendaNotes
    }

    public var isEmpty: Bool {
        attendees.isEmpty && agendaNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public protocol CalendarProvider: Sendable {
    func listCalendars() async -> [CalendarSourceInfo]
    func fetchEvents(from startDate: Date, to endDate: Date) async -> [CalendarEvent]
}

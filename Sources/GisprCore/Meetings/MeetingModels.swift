import Foundation

public enum MeetingSummaryTemplate: String, CaseIterable, Codable, Equatable, Hashable, Identifiable, Sendable {
    case general
    case oneOnOne
    case interview
    case retro

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .general: "General"
        case .oneOnOne: "1-on-1"
        case .interview: "Interview"
        case .retro: "Retro"
        }
    }

    public var sectionInstructions: String {
        switch self {
        case .general:
            """
            ### Summary
            ### Key Decisions
            ### Action Items
            ### Open Questions
            """
        case .oneOnOne:
            """
            ### Highlights & Check-in
            ### Feedback & Growth
            ### Action Items
            ### Next Topics
            """
        case .interview:
            """
            ### Candidate Overview
            ### Strong Signals
            ### Risks & Concerns
            ### Recommendation
            """
        case .retro:
            """
            ### Summary
            ### What Went Well
            ### What Needs Work
            ### Action Items
            """
        }
    }
}

public struct MeetingQAEntry: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let question: String
    public let answer: String
    public let createdAt: Date
    public let modelID: String

    public init(
        id: UUID = UUID(),
        question: String,
        answer: String,
        createdAt: Date = Date(),
        modelID: String = ""
    ) {
        self.id = id
        self.question = question
        self.answer = answer
        self.createdAt = createdAt
        self.modelID = modelID
    }
}

public enum MeetingSpeakerSource: String, Codable, Equatable, Hashable, Sendable {
    case me
    case remote
    case mixed
}

public struct MeetingTranscriptSegment: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var startSeconds: TimeInterval
    public var endSeconds: TimeInterval
    public var speakerKey: String
    public var source: MeetingSpeakerSource
    public var text: String

    public init(
        id: UUID = UUID(),
        startSeconds: TimeInterval,
        endSeconds: TimeInterval,
        speakerKey: String,
        source: MeetingSpeakerSource,
        text: String
    ) {
        self.id = id
        self.startSeconds = max(0, startSeconds)
        self.endSeconds = max(self.startSeconds, endSeconds)
        self.speakerKey = speakerKey
        self.source = source
        self.text = text
    }
}

public enum MeetingProcessingStage: Equatable, Sendable {
    case preparingAudio
    case transcribingTrack(label: String)
    case transcribing(chunkIndex: Int, totalChunks: Int)
    case summarizing
}

public enum MeetingRecordingState: Equatable, Sendable {
    case idle
    case recording(meetingID: UUID, title: String, startedAt: Date, captureSystemAudio: Bool)
    case processing(meetingID: UUID, stage: MeetingProcessingStage)
    case failed(meetingID: UUID?, message: String)
}

public enum MeetingRecordStatus: Codable, Equatable, Sendable {
    case recording
    case processing
    case completed
    case failed(String)

    public var label: String {
        switch self {
        case .recording: "Recording"
        case .processing: "Processing"
        case .completed: "Completed"
        case .failed: "Failed"
        }
    }
}

public struct MeetingChunk: Codable, Equatable, Sendable {
    public let index: Int
    public let fileName: String
    public let micFileName: String?
    public let systemFileName: String?
    public let startOffsetSeconds: TimeInterval
    public let durationSeconds: TimeInterval

    public init(
        index: Int,
        fileName: String,
        micFileName: String? = nil,
        systemFileName: String? = nil,
        startOffsetSeconds: TimeInterval,
        durationSeconds: TimeInterval
    ) {
        self.index = index
        self.fileName = fileName
        self.micFileName = micFileName
        self.systemFileName = systemFileName
        self.startOffsetSeconds = startOffsetSeconds
        self.durationSeconds = durationSeconds
    }

    public var hasSeparateTracks: Bool {
        micFileName != nil && systemFileName != nil
    }

    private enum CodingKeys: String, CodingKey {
        case index
        case fileName
        case micFileName
        case systemFileName
        case startOffsetSeconds
        case durationSeconds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.index = try container.decode(Int.self, forKey: .index)
        self.fileName = try container.decode(String.self, forKey: .fileName)
        self.micFileName = try container.decodeIfPresent(String.self, forKey: .micFileName)
        self.systemFileName = try container.decodeIfPresent(String.self, forKey: .systemFileName)
        self.startOffsetSeconds = try container.decode(TimeInterval.self, forKey: .startOffsetSeconds)
        self.durationSeconds = try container.decode(TimeInterval.self, forKey: .durationSeconds)
    }
}

public struct MeetingRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var title: String
    public let createdAt: Date
    public var durationSeconds: TimeInterval
    public var captureSystemAudio: Bool
    public var microphoneName: String
    public var summaryTemplate: MeetingSummaryTemplate
    public var chunks: [MeetingChunk]
    public var archivedAudioFileName: String?
    public var transcript: String
    public var transcriptSegments: [MeetingTranscriptSegment]
    public var speakerNames: [String: String]
    public var summaryMarkdown: String
    public var transcriptModelID: String
    public var summaryModelID: String
    public var qaEntries: [MeetingQAEntry]
    public var calendarEventID: String?
    public var calendarName: String?
    public var scheduledStart: Date?
    public var scheduledEnd: Date?
    public var attendees: [CalendarAttendee]
    public var meetingURL: String?
    public var calendarNotes: String
    public var status: MeetingRecordStatus

    public init(
        id: UUID = UUID(),
        title: String,
        createdAt: Date = Date(),
        durationSeconds: TimeInterval = 0,
        captureSystemAudio: Bool = true,
        microphoneName: String = "",
        summaryTemplate: MeetingSummaryTemplate = .general,
        chunks: [MeetingChunk] = [],
        archivedAudioFileName: String? = nil,
        transcript: String = "",
        transcriptSegments: [MeetingTranscriptSegment] = [],
        speakerNames: [String: String] = [:],
        summaryMarkdown: String = "",
        transcriptModelID: String = "",
        summaryModelID: String = "",
        qaEntries: [MeetingQAEntry] = [],
        calendarEventID: String? = nil,
        calendarName: String? = nil,
        scheduledStart: Date? = nil,
        scheduledEnd: Date? = nil,
        attendees: [CalendarAttendee] = [],
        meetingURL: String? = nil,
        calendarNotes: String = "",
        status: MeetingRecordStatus = .recording
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.durationSeconds = durationSeconds
        self.captureSystemAudio = captureSystemAudio
        self.microphoneName = microphoneName
        self.summaryTemplate = summaryTemplate
        self.chunks = chunks
        self.archivedAudioFileName = archivedAudioFileName
        self.transcript = transcript
        self.transcriptSegments = transcriptSegments
        self.speakerNames = speakerNames
        self.summaryMarkdown = summaryMarkdown
        self.transcriptModelID = transcriptModelID
        self.summaryModelID = summaryModelID
        self.qaEntries = qaEntries
        self.calendarEventID = calendarEventID
        self.calendarName = calendarName
        self.scheduledStart = scheduledStart
        self.scheduledEnd = scheduledEnd
        self.attendees = attendees
        self.meetingURL = meetingURL
        self.calendarNotes = calendarNotes
        self.status = status
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case createdAt
        case durationSeconds
        case captureSystemAudio
        case microphoneName
        case summaryTemplate
        case chunks
        case archivedAudioFileName
        case transcript
        case transcriptSegments
        case speakerNames
        case summaryMarkdown
        case transcriptModelID
        case summaryModelID
        case qaEntries
        case calendarEventID
        case calendarName
        case scheduledStart
        case scheduledEnd
        case attendees
        case meetingURL
        case calendarNotes
        case status
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.title = try container.decode(String.self, forKey: .title)
        self.createdAt = try container.decode(Date.self, forKey: .createdAt)
        self.durationSeconds = try container.decodeIfPresent(TimeInterval.self, forKey: .durationSeconds) ?? 0
        self.captureSystemAudio = try container.decodeIfPresent(Bool.self, forKey: .captureSystemAudio) ?? true
        self.microphoneName = try container.decodeIfPresent(String.self, forKey: .microphoneName) ?? ""
        self.summaryTemplate = try container.decodeIfPresent(MeetingSummaryTemplate.self, forKey: .summaryTemplate) ?? .general
        self.chunks = try container.decodeIfPresent([MeetingChunk].self, forKey: .chunks) ?? []
        self.archivedAudioFileName = try container.decodeIfPresent(String.self, forKey: .archivedAudioFileName)
        self.transcript = try container.decodeIfPresent(String.self, forKey: .transcript) ?? ""
        self.transcriptSegments = try container.decodeIfPresent([MeetingTranscriptSegment].self, forKey: .transcriptSegments) ?? []
        self.speakerNames = try container.decodeIfPresent([String: String].self, forKey: .speakerNames) ?? [:]
        self.summaryMarkdown = try container.decodeIfPresent(String.self, forKey: .summaryMarkdown) ?? ""
        self.transcriptModelID = try container.decodeIfPresent(String.self, forKey: .transcriptModelID) ?? ""
        self.summaryModelID = try container.decodeIfPresent(String.self, forKey: .summaryModelID) ?? ""
        self.qaEntries = try container.decodeIfPresent([MeetingQAEntry].self, forKey: .qaEntries) ?? []
        self.calendarEventID = try container.decodeIfPresent(String.self, forKey: .calendarEventID)
        self.calendarName = try container.decodeIfPresent(String.self, forKey: .calendarName)
        self.scheduledStart = try container.decodeIfPresent(Date.self, forKey: .scheduledStart)
        self.scheduledEnd = try container.decodeIfPresent(Date.self, forKey: .scheduledEnd)
        self.attendees = try container.decodeIfPresent([CalendarAttendee].self, forKey: .attendees) ?? []
        self.meetingURL = try container.decodeIfPresent(String.self, forKey: .meetingURL)
        self.calendarNotes = try container.decodeIfPresent(String.self, forKey: .calendarNotes) ?? ""
        self.status = try container.decodeIfPresent(MeetingRecordStatus.self, forKey: .status) ?? .completed
    }

    public func displayName(forSpeakerKey key: String) -> String {
        if let mapped = speakerNames[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !mapped.isEmpty {
            return mapped
        }
        return key
    }

    public var orderedSpeakerKeys: [String] {
        var seen = Set<String>()
        var remote: [String] = []
        var hasMe = false

        for segment in transcriptSegments {
            let key = segment.speakerKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            if key == "Me" || segment.source == .me {
                hasMe = true
                continue
            }
            if seen.insert(key).inserted {
                remote.append(key)
            }
        }

        return (hasMe ? ["Me"] : []) + remote
    }

    public func exportMarkdown() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime]
        let dateString = formatter.string(from: createdAt)
        let durationLabel = Self.formatDuration(durationSeconds)
        let audioMode = captureSystemAudio ? "Microphone + System Audio" : "Microphone only"

        var sections: [String] = [
            "# \(title)",
            "",
            "- Date: \(dateString)",
            "- Duration: \(durationLabel)",
            "- Audio: \(audioMode)",
            "- Template: \(summaryTemplate.displayName)",
        ]

        if let calendarName, !calendarName.isEmpty {
            sections.append("- Calendar: \(calendarName)")
        }
        let attendeeNames = attendees.map(\.preferredName).filter { !$0.isEmpty }
        if !attendeeNames.isEmpty {
            sections.append("- Attendees: \(attendeeNames.joined(separator: ", "))")
        }
        if !microphoneName.isEmpty {
            sections.append("- Microphone: \(microphoneName)")
        }
        if !transcriptModelID.isEmpty {
            sections.append("- Transcript model: `\(transcriptModelID)`")
        }
        if !summaryModelID.isEmpty {
            sections.append("- Summary model: `\(summaryModelID)`")
        }

        if !summaryMarkdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sections.append("")
            sections.append("## Summary")
            sections.append("")
            sections.append(summaryMarkdown.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        if !qaEntries.isEmpty {
            sections.append("")
            sections.append("## Q&A")
            for entry in qaEntries {
                sections.append("")
                sections.append("**Q:** \(entry.question)")
                sections.append("")
                sections.append(entry.answer)
            }
        }

        if !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sections.append("")
            sections.append("## Transcript")
            sections.append("")
            sections.append(transcript.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        sections.append("")
        return sections.joined(separator: "\n")
    }

    public static func togglingTaskCheckbox(in markdown: String, atTaskIndex targetIndex: Int) -> String {
        var lines = markdown.components(separatedBy: "\n")
        var currentTaskIndex = 0

        for idx in lines.indices {
            let line = lines[idx]
            let leadingSpaces = line.prefix { $0 == " " || $0 == "\t" }
            let trimmed = line.dropFirst(leadingSpaces.count)

            let isUnchecked = trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("* [ ] ")
            let isCheckedLower = trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("* [x] ")
            let isCheckedUpper = trimmed.hasPrefix("- [X] ") || trimmed.hasPrefix("* [X] ")

            guard isUnchecked || isCheckedLower || isCheckedUpper else { continue }

            if currentTaskIndex == targetIndex {
                let bullet = trimmed.prefix(1)
                let rest = trimmed.dropFirst(6)
                let toggled = isUnchecked ? "[x]" : "[ ]"
                lines[idx] = "\(leadingSpaces)\(bullet) \(toggled) \(rest)"
                break
            }
            currentTaskIndex += 1
        }

        return lines.joined(separator: "\n")
    }

    public static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, mins, secs)
        }
        return String(format: "%02d:%02d", mins, secs)
    }
}

import Foundation

public enum MeetingProcessingStage: Equatable, Sendable {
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
    public let startOffsetSeconds: TimeInterval
    public let durationSeconds: TimeInterval

    public init(
        index: Int,
        fileName: String,
        startOffsetSeconds: TimeInterval,
        durationSeconds: TimeInterval
    ) {
        self.index = index
        self.fileName = fileName
        self.startOffsetSeconds = startOffsetSeconds
        self.durationSeconds = durationSeconds
    }
}

public struct MeetingRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var title: String
    public let createdAt: Date
    public var durationSeconds: TimeInterval
    public var captureSystemAudio: Bool
    public var chunks: [MeetingChunk]
    public var transcript: String
    public var summaryMarkdown: String
    public var transcriptModelID: String
    public var summaryModelID: String
    public var status: MeetingRecordStatus

    public init(
        id: UUID = UUID(),
        title: String,
        createdAt: Date = Date(),
        durationSeconds: TimeInterval = 0,
        captureSystemAudio: Bool = true,
        chunks: [MeetingChunk] = [],
        transcript: String = "",
        summaryMarkdown: String = "",
        transcriptModelID: String = "",
        summaryModelID: String = "",
        status: MeetingRecordStatus = .recording
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.durationSeconds = durationSeconds
        self.captureSystemAudio = captureSystemAudio
        self.chunks = chunks
        self.transcript = transcript
        self.summaryMarkdown = summaryMarkdown
        self.transcriptModelID = transcriptModelID
        self.summaryModelID = summaryModelID
        self.status = status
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
        ]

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

        if !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sections.append("")
            sections.append("## Transcript")
            sections.append("")
            sections.append(transcript.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        sections.append("")
        return sections.joined(separator: "\n")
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

import Foundation

public struct HistoryEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public let text: String
    public let modelID: String
    public let backend: TranscriptionBackend
    public let audioDurationSeconds: TimeInterval
    public let latencySeconds: TimeInterval

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        text: String,
        modelID: String,
        backend: TranscriptionBackend = .gemini,
        audioDurationSeconds: TimeInterval,
        latencySeconds: TimeInterval
    ) {
        self.id = id
        self.createdAt = createdAt
        self.text = text
        self.modelID = modelID
        self.backend = backend
        self.audioDurationSeconds = audioDurationSeconds
        self.latencySeconds = latencySeconds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.createdAt = try container.decode(Date.self, forKey: .createdAt)
        self.text = try container.decode(String.self, forKey: .text)
        self.modelID = try container.decode(String.self, forKey: .modelID)
        self.backend = try container.decodeIfPresent(TranscriptionBackend.self, forKey: .backend) ?? .gemini
        self.audioDurationSeconds = try container.decode(TimeInterval.self, forKey: .audioDurationSeconds)
        self.latencySeconds = try container.decode(TimeInterval.self, forKey: .latencySeconds)
    }
}

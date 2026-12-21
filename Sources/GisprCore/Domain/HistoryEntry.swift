import Foundation

public struct HistoryEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public let text: String
    public let modelID: String
    public let audioDurationSeconds: TimeInterval
    public let latencySeconds: TimeInterval

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        text: String,
        modelID: String,
        audioDurationSeconds: TimeInterval,
        latencySeconds: TimeInterval
    ) {
        self.id = id
        self.createdAt = createdAt
        self.text = text
        self.modelID = modelID
        self.audioDurationSeconds = audioDurationSeconds
        self.latencySeconds = latencySeconds
    }
}

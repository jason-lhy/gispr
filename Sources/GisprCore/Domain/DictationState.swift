import Foundation

public enum RecordingMode: Equatable, Sendable {
    case pushToTalk
    case handsFree
}

public enum DictationState: Equatable, Sendable {
    case idle
    case recording(mode: RecordingMode, startedAt: Date)
    case transcribing(audioDuration: TimeInterval)
    case injecting(text: String)
    case completed(
        text: String,
        copiedOnly: Bool,
        latencySeconds: TimeInterval,
        backend: TranscriptionBackend,
        usedFallback: Bool
    )
    case failed(message: String)
}

public struct FailedDictation: Equatable, Sendable {
    public let clip: AudioClip
    public let errorMessage: String
    public let failedAt: Date

    public init(clip: AudioClip, errorMessage: String, failedAt: Date = Date()) {
        self.clip = clip
        self.errorMessage = errorMessage
        self.failedAt = failedAt
    }
}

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
    case completed(text: String, copiedOnly: Bool, latencySeconds: TimeInterval)
    case failed(message: String)
}

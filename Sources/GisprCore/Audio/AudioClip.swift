import Foundation

public enum AudioSource: String, Codable, Sendable {
    case microphone
}

public struct AudioClip: Equatable, Sendable {
    public let wavData: Data
    public let durationSeconds: TimeInterval
    public let sampleRate: Int
    public let channelCount: Int
    public let source: AudioSource

    public init(
        wavData: Data,
        durationSeconds: TimeInterval,
        sampleRate: Int = 16_000,
        channelCount: Int = 1,
        source: AudioSource = .microphone
    ) {
        self.wavData = wavData
        self.durationSeconds = durationSeconds
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.source = source
    }
}

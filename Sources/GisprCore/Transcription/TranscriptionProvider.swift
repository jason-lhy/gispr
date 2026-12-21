import Foundation

public struct TranscriptionRequest: Equatable, Sendable {
    public let audio: AudioClip
    public let modelID: String
    public let usesDedicatedTranscribeConfig: Bool
    public let customVocabulary: [String]

    public init(
        audio: AudioClip,
        modelID: String,
        usesDedicatedTranscribeConfig: Bool,
        customVocabulary: [String] = []
    ) {
        self.audio = audio
        self.modelID = modelID
        self.usesDedicatedTranscribeConfig = usesDedicatedTranscribeConfig
        self.customVocabulary = customVocabulary
    }
}

public struct TranscriptionResult: Equatable, Sendable {
    public let text: String
    public let modelID: String
    public let latencySeconds: TimeInterval

    public init(text: String, modelID: String, latencySeconds: TimeInterval) {
        self.text = text
        self.modelID = modelID
        self.latencySeconds = latencySeconds
    }
}

public enum TranscriptionError: Error, Equatable, LocalizedError, Sendable {
    case missingAPIKey
    case unauthorized(String)
    case rateLimited(String)
    case modelUnavailable(modelID: String, message: String)
    case badRequest(String)
    case networkError(String)
    case emptyTranscript
    case invalidResponse(String)

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            "Missing Gemini API key. Add it in Settings."
        case .unauthorized(let message):
            "Invalid Gemini API key: \(message)"
        case .rateLimited(let message):
            "Gemini rate limit hit: \(message)"
        case .modelUnavailable(let modelID, let message):
            "Model \(modelID) unavailable: \(message)"
        case .badRequest(let message):
            "Gemini rejected request: \(message)"
        case .networkError(let message):
            "Network error: \(message)"
        case .emptyTranscript:
            "No speech detected."
        case .invalidResponse(let message):
            "Unexpected Gemini response: \(message)"
        }
    }
}

public protocol TranscriptionProvider: Sendable {
    func transcribe(_ request: TranscriptionRequest, apiKey: String) async throws -> TranscriptionResult
    func validateConnection(modelID: String, apiKey: String) async throws
}

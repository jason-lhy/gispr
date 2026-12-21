import Foundation

public struct TranscriptionRequest: Equatable, Sendable {
    public let audio: AudioClip
    public let modelID: String
    public let usesDedicatedTranscribeConfig: Bool
    public let customVocabulary: [String]
    public let engineMode: TranscriptionEngineMode
    public let localModelVariant: String

    public init(
        audio: AudioClip,
        modelID: String,
        usesDedicatedTranscribeConfig: Bool,
        customVocabulary: [String] = [],
        engineMode: TranscriptionEngineMode = .geminiOnly,
        localModelVariant: String = LocalWhisperModelPreset.largeV3TurboCompact.variantID
    ) {
        self.audio = audio
        self.modelID = modelID
        self.usesDedicatedTranscribeConfig = usesDedicatedTranscribeConfig
        self.customVocabulary = customVocabulary
        self.engineMode = engineMode
        self.localModelVariant = localModelVariant
    }
}

public struct TranscriptionResult: Equatable, Sendable {
    public let text: String
    public let modelID: String
    public let latencySeconds: TimeInterval
    public let backend: TranscriptionBackend
    public let usedFallback: Bool

    public init(
        text: String,
        modelID: String,
        latencySeconds: TimeInterval,
        backend: TranscriptionBackend = .gemini,
        usedFallback: Bool = false
    ) {
        self.text = text
        self.modelID = modelID
        self.latencySeconds = latencySeconds
        self.backend = backend
        self.usedFallback = usedFallback
    }
}

public enum TranscriptionError: Error, Equatable, LocalizedError, Sendable {
    case missingAPIKey
    case unauthorized(String)
    case rateLimited(String)
    case modelUnavailable(modelID: String, message: String)
    case badRequest(String)
    case networkError(String)
    case localModelNotReady(String)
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
        case .localModelNotReady(let message):
            message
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

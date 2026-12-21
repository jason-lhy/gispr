import Foundation

public enum TranscriptionEngineMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case geminiOnly
    case geminiWithLocalFallback
    case localOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .geminiOnly: "Gemini only"
        case .geminiWithLocalFallback: "Gemini + Local Fallback"
        case .localOnly: "Local only (WhisperKit)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .geminiOnly: "Gemini"
        case .geminiWithLocalFallback: "Auto"
        case .localOnly: "Local"
        }
    }

    public var subtitle: String {
        switch self {
        case .geminiOnly: "Always use Gemini API."
        case .geminiWithLocalFallback: "Use Gemini first, fall back to a downloaded WhisperKit model on error or offline."
        case .localOnly: "Transcribe offline on Apple Silicon with zero API calls."
        }
    }
}

public enum LocalWhisperModelPreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case largeV3TurboCompact
    case largeV3Turbo
    case small
    case base

    public var id: String { rawValue }

    public var variantID: String {
        switch self {
        case .largeV3TurboCompact: "openai_whisper-large-v3-v20240930_turbo_632MB"
        case .largeV3Turbo: "openai_whisper-large-v3_turbo_954MB"
        case .small: "openai_whisper-small_216MB"
        case .base: "openai_whisper-base"
        }
    }

    public var displayName: String {
        switch self {
        case .largeV3TurboCompact: "Large v3 Turbo (632 MB, Recommended)"
        case .largeV3Turbo: "Large v3 Turbo (954 MB)"
        case .small: "Small (216 MB, Fast)"
        case .base: "Base (~145 MB, Lightest)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .largeV3TurboCompact: "Whisper Turbo 632MB"
        case .largeV3Turbo: "Whisper Turbo 954MB"
        case .small: "Whisper Small"
        case .base: "Whisper Base"
        }
    }

    public static func displayModelLabel(for modelID: String) -> String {
        allCases.first { $0.variantID == modelID }?.shortLabel ?? modelID
    }

    public var subtitle: String {
        switch self {
        case .largeV3TurboCompact: "Best balance of mixed Chinese-English accuracy and memory."
        case .largeV3Turbo: "Full Turbo Core ML weights with slightly higher quality."
        case .small: "Fast download and low RAM for quick fallback."
        case .base: "Smallest footprint for emergency offline fallback."
        }
    }
}

public enum TranscriptionBackend: String, Codable, Equatable, Sendable {
    case gemini
    case local
}

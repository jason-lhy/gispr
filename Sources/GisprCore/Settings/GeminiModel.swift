import Foundation

public enum GeminiModelPreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case transcribeSmart
    case flashLite
    case flash
    case flash25
    case custom

    public var id: String { rawValue }

    public var defaultModelID: String {
        switch self {
        case .transcribeSmart: "gemini-transcribe-1"
        case .flashLite: "gemini-3.5-flash-lite"
        case .flash: "gemini-3.5-flash"
        case .flash25: "gemini-2.5-flash"
        case .custom: ""
        }
    }

    public var displayName: String {
        switch self {
        case .transcribeSmart: "gemini-transcribe-1 (Smart)"
        case .flashLite: "gemini-3.5-flash-lite"
        case .flash: "gemini-3.5-flash"
        case .flash25: "gemini-2.5-flash"
        case .custom: "Custom model"
        }
    }

    public var subtitle: String {
        switch self {
        case .transcribeSmart: "Dedicated STT with smart filler cleanup and custom vocabulary"
        case .flashLite: "Fast low-cost multimodal transcription"
        case .flash: "Balanced multimodal transcription"
        case .flash25: "Fallback multimodal Flash model"
        case .custom: "Enter any Gemini model ID"
        }
    }

    public static func usesDedicatedTranscribeConfig(forModelID modelID: String) -> Bool {
        modelID.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .hasPrefix("gemini-transcribe")
    }
}

public enum MeetingSummaryModelPreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case flash
    case flashLite
    case flash25

    public var id: String { rawValue }

    public var modelID: String {
        switch self {
        case .flash: "gemini-3.5-flash"
        case .flashLite: "gemini-3.5-flash-lite"
        case .flash25: "gemini-2.5-flash"
        }
    }

    public var displayName: String {
        switch self {
        case .flash: "gemini-3.5-flash (Recommended)"
        case .flashLite: "gemini-3.5-flash-lite"
        case .flash25: "gemini-2.5-flash"
        }
    }

    public var subtitle: String {
        switch self {
        case .flash: "Best structured summary quality and action item extraction"
        case .flashLite: "Fastest and lowest-cost meeting summaries"
        case .flash25: "Stable fallback Flash model for summaries"
        }
    }
}

import Foundation

public enum GeminiModelPreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case transcribeSmart
    case flash38
    case flashLite
    case flash
    case flash25
    case custom

    public var id: String { rawValue }

    public var defaultModelID: String {
        switch self {
        case .transcribeSmart: "gemini-transcribe-1"
        case .flash38: "gemini-3.8-flash"
        case .flashLite: "gemini-3.5-flash-lite"
        case .flash: "gemini-3.5-flash"
        case .flash25: "gemini-2.5-flash"
        case .custom: ""
        }
    }

    public var displayName: String {
        switch self {
        case .transcribeSmart: "gemini-transcribe-1 (Smart)"
        case .flash38: "gemini-3.8-flash"
        case .flashLite: "gemini-3.5-flash-lite"
        case .flash: "gemini-3.5-flash"
        case .flash25: "gemini-2.5-flash"
        case .custom: "Custom model"
        }
    }

    public var subtitle: String {
        switch self {
        case .transcribeSmart: "Dedicated STT with smart filler cleanup and custom vocabulary"
        case .flash38: "Frontier Flash multimodal transcription"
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
    case flash38
    case hydrogen
    case helium
    case neon
    case flash
    case flashLite
    case flash25
    case custom

    public var id: String { rawValue }

    public var modelID: String {
        switch self {
        case .flash38: "gemini-3.8-flash"
        case .hydrogen: "gemini-4-hydrogen"
        case .helium: "gemini-helium"
        case .neon: "gemini-4-neon"
        case .flash: "gemini-3.5-flash"
        case .flashLite: "gemini-3.5-flash-lite"
        case .flash25: "gemini-2.5-flash"
        case .custom: ""
        }
    }

    public var displayName: String {
        switch self {
        case .flash38: "Gemini 3.8 Flash (Recommended)"
        case .hydrogen: "Gemini 4 Hydrogen"
        case .helium: "Gemini Helium"
        case .neon: "Gemini 4 Neon"
        case .flash: "Gemini 3.5 Flash"
        case .flashLite: "Gemini 3.5 Flash-Lite"
        case .flash25: "Gemini 2.5 Flash"
        case .custom: "Custom model"
        }
    }

    public var shortLabel: String {
        switch self {
        case .flash38: "3.8 Flash"
        case .hydrogen: "Hydrogen"
        case .helium: "Helium"
        case .neon: "Neon"
        case .flash: "3.5 Flash"
        case .flashLite: "3.5 Flash-Lite"
        case .flash25: "2.5 Flash"
        case .custom: "Custom"
        }
    }

    public var subtitle: String {
        switch self {
        case .flash38: "Strong structured notes with fast turnaround"
        case .hydrogen: "Fast Gemini 4 reasoning for everyday meeting notes"
        case .helium: "Higher-depth Gemini 4 synthesis for complex discussions"
        case .neon: "Flagship Gemini 4 reasoning for maximum summary quality"
        case .flash: "Previous-generation Flash summary model"
        case .flashLite: "Lowest-cost lightweight meeting summaries"
        case .flash25: "Legacy fallback Flash model"
        case .custom: "Enter any Gemini API model ID (e.g. gemini-4-carbon)"
        }
    }

    public static func displayShortLabel(for modelID: String) -> String {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        return allCases.first { !$0.modelID.isEmpty && $0.modelID == trimmed }?.shortLabel ?? trimmed
    }
}

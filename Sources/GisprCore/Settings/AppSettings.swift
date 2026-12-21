import Foundation

public struct AppSettings: Codable, Equatable, Sendable {
    public var engineMode: TranscriptionEngineMode
    public var localModelPreset: LocalWhisperModelPreset
    public var modelPreset: GeminiModelPreset
    public var customModelID: String
    public var hotkey: HotkeyBinding
    public var customVocabulary: [String]
    public var restoreClipboardAfterPaste: Bool
    public var maxHistoryEntries: Int

    public init(
        engineMode: TranscriptionEngineMode = .geminiWithLocalFallback,
        localModelPreset: LocalWhisperModelPreset = .largeV3TurboCompact,
        modelPreset: GeminiModelPreset = .transcribeSmart,
        customModelID: String = "",
        hotkey: HotkeyBinding = .rightOption,
        customVocabulary: [String] = [],
        restoreClipboardAfterPaste: Bool = true,
        maxHistoryEntries: Int = 50
    ) {
        self.engineMode = engineMode
        self.localModelPreset = localModelPreset
        self.modelPreset = modelPreset
        self.customModelID = customModelID
        self.hotkey = hotkey
        self.customVocabulary = customVocabulary
        self.restoreClipboardAfterPaste = restoreClipboardAfterPaste
        self.maxHistoryEntries = maxHistoryEntries
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.engineMode = try container.decodeIfPresent(TranscriptionEngineMode.self, forKey: .engineMode) ?? .geminiWithLocalFallback
        self.localModelPreset = try container.decodeIfPresent(LocalWhisperModelPreset.self, forKey: .localModelPreset) ?? .largeV3TurboCompact
        self.modelPreset = try container.decodeIfPresent(GeminiModelPreset.self, forKey: .modelPreset) ?? .transcribeSmart
        self.customModelID = try container.decodeIfPresent(String.self, forKey: .customModelID) ?? ""
        self.hotkey = try container.decodeIfPresent(HotkeyBinding.self, forKey: .hotkey) ?? .rightOption
        self.customVocabulary = try container.decodeIfPresent([String].self, forKey: .customVocabulary) ?? []
        self.restoreClipboardAfterPaste = try container.decodeIfPresent(Bool.self, forKey: .restoreClipboardAfterPaste) ?? true
        self.maxHistoryEntries = try container.decodeIfPresent(Int.self, forKey: .maxHistoryEntries) ?? 50
    }

    public var resolvedModelID: String {
        if modelPreset == .custom {
            let trimmed = customModelID.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? GeminiModelPreset.transcribeSmart.defaultModelID : trimmed
        }
        return modelPreset.defaultModelID
    }

    public var usesDedicatedTranscribeConfig: Bool {
        GeminiModelPreset.usesDedicatedTranscribeConfig(forModelID: resolvedModelID)
    }

    public var normalizedVocabulary: [String] {
        Self.normalizeVocabulary(customVocabulary)
    }

    public static func normalizeVocabulary(_ items: [String], limit: Int = 1000) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        result.reserveCapacity(min(items.count, limit))

        for raw in items {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
            if result.count >= limit { break }
        }
        return result
    }
}

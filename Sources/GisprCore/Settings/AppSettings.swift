import Foundation

public struct AppSettings: Codable, Equatable, Sendable {
    public var modelPreset: GeminiModelPreset
    public var customModelID: String
    public var hotkey: HotkeyBinding
    public var customVocabulary: [String]
    public var restoreClipboardAfterPaste: Bool
    public var maxHistoryEntries: Int

    public init(
        modelPreset: GeminiModelPreset = .transcribeSmart,
        customModelID: String = "",
        hotkey: HotkeyBinding = .rightOption,
        customVocabulary: [String] = [],
        restoreClipboardAfterPaste: Bool = true,
        maxHistoryEntries: Int = 50
    ) {
        self.modelPreset = modelPreset
        self.customModelID = customModelID
        self.hotkey = hotkey
        self.customVocabulary = customVocabulary
        self.restoreClipboardAfterPaste = restoreClipboardAfterPaste
        self.maxHistoryEntries = maxHistoryEntries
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

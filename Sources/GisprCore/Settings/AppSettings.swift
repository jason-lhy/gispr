import Foundation

public enum AppLanguage: String, CaseIterable, Codable, Equatable, Hashable, Identifiable, Sendable {
    case english
    case simplifiedChinese

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .english: "English"
        case .simplifiedChinese: "简体中文"
        }
    }
}

public struct TextSnippet: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var trigger: String
    public var replacement: String
    public var isEnabled: Bool

    public init(
        id: UUID = UUID(),
        trigger: String,
        replacement: String,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.trigger = trigger
        self.replacement = replacement
        self.isEnabled = isEnabled
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var appLanguage: AppLanguage
    public var engineMode: TranscriptionEngineMode
    public var localModelPreset: LocalWhisperModelPreset
    public var modelPreset: GeminiModelPreset
    public var customModelID: String
    public var meetingEngineMode: TranscriptionEngineMode
    public var meetingModelPreset: GeminiModelPreset
    public var meetingCustomModelID: String
    public var meetingSummaryModelPreset: MeetingSummaryModelPreset
    public var meetingSummaryCustomModelID: String
    public var hotkeys: [HotkeyBinding]
    public var customVocabulary: [String]
    public var snippets: [TextSnippet]
    public var autoSpaceCJKAndLatin: Bool
    public var stripTrailingPeriodForShortText: Bool
    public var playSoundCues: Bool
    public var preferredMicrophoneUID: String?
    public var adaptStyleToFrontmostApp: Bool
    public var polishLocalWithGemini: Bool
    public var enableSelectionCommandMode: Bool
    public var restoreClipboardAfterPaste: Bool
    public var pauseMediaDuringDictation: Bool
    public var calendarSyncEnabled: Bool
    public var enabledCalendarIDs: [String]?
    public var meetingReminderLeadMinutes: Int
    public var reminderOnlyForRealMeetings: Bool
    public var skipAllDayAndDeclinedEvents: Bool
    public var autoSelectTemplateFromEvent: Bool
    public var injectCalendarContextIntoAI: Bool
    public var compressMeetingAudioAfterTranscription: Bool
    public var meetingAudioRetentionDays: Int
    public var maxHistoryEntries: Int

    public init(
        appLanguage: AppLanguage = .english,
        engineMode: TranscriptionEngineMode = .geminiWithLocalFallback,
        localModelPreset: LocalWhisperModelPreset = .largeV3TurboCompact,
        modelPreset: GeminiModelPreset = .transcribeSmart,
        customModelID: String = "",
        meetingEngineMode: TranscriptionEngineMode = .geminiWithLocalFallback,
        meetingModelPreset: GeminiModelPreset = .transcribeSmart,
        meetingCustomModelID: String = "",
        meetingSummaryModelPreset: MeetingSummaryModelPreset = .flash38,
        meetingSummaryCustomModelID: String = "",
        hotkeys: [HotkeyBinding] = [.rightOption],
        customVocabulary: [String] = [],
        snippets: [TextSnippet] = [],
        autoSpaceCJKAndLatin: Bool = true,
        stripTrailingPeriodForShortText: Bool = false,
        playSoundCues: Bool = true,
        preferredMicrophoneUID: String? = nil,
        adaptStyleToFrontmostApp: Bool = true,
        polishLocalWithGemini: Bool = false,
        enableSelectionCommandMode: Bool = true,
        restoreClipboardAfterPaste: Bool = true,
        pauseMediaDuringDictation: Bool = true,
        calendarSyncEnabled: Bool = true,
        enabledCalendarIDs: [String]? = nil,
        meetingReminderLeadMinutes: Int = 2,
        reminderOnlyForRealMeetings: Bool = true,
        skipAllDayAndDeclinedEvents: Bool = true,
        autoSelectTemplateFromEvent: Bool = true,
        injectCalendarContextIntoAI: Bool = true,
        compressMeetingAudioAfterTranscription: Bool = true,
        meetingAudioRetentionDays: Int = 0,
        maxHistoryEntries: Int = 50
    ) {
        self.appLanguage = appLanguage
        self.engineMode = engineMode
        self.localModelPreset = localModelPreset
        self.modelPreset = modelPreset
        self.customModelID = customModelID
        self.meetingEngineMode = meetingEngineMode
        self.meetingModelPreset = meetingModelPreset
        self.meetingCustomModelID = meetingCustomModelID
        self.meetingSummaryModelPreset = meetingSummaryModelPreset
        self.meetingSummaryCustomModelID = meetingSummaryCustomModelID
        self.hotkeys = Self.normalizeHotkeys(hotkeys)
        self.customVocabulary = customVocabulary
        self.snippets = snippets
        self.autoSpaceCJKAndLatin = autoSpaceCJKAndLatin
        self.stripTrailingPeriodForShortText = stripTrailingPeriodForShortText
        self.playSoundCues = playSoundCues
        self.preferredMicrophoneUID = preferredMicrophoneUID
        self.adaptStyleToFrontmostApp = adaptStyleToFrontmostApp
        self.polishLocalWithGemini = polishLocalWithGemini
        self.enableSelectionCommandMode = enableSelectionCommandMode
        self.restoreClipboardAfterPaste = restoreClipboardAfterPaste
        self.pauseMediaDuringDictation = pauseMediaDuringDictation
        self.calendarSyncEnabled = calendarSyncEnabled
        self.enabledCalendarIDs = enabledCalendarIDs
        self.meetingReminderLeadMinutes = max(0, min(30, meetingReminderLeadMinutes))
        self.reminderOnlyForRealMeetings = reminderOnlyForRealMeetings
        self.skipAllDayAndDeclinedEvents = skipAllDayAndDeclinedEvents
        self.autoSelectTemplateFromEvent = autoSelectTemplateFromEvent
        self.injectCalendarContextIntoAI = injectCalendarContextIntoAI
        self.compressMeetingAudioAfterTranscription = compressMeetingAudioAfterTranscription
        self.meetingAudioRetentionDays = max(0, meetingAudioRetentionDays)
        self.maxHistoryEntries = maxHistoryEntries
    }

    private enum CodingKeys: String, CodingKey {
        case appLanguage
        case engineMode
        case localModelPreset
        case modelPreset
        case customModelID
        case meetingEngineMode
        case meetingModelPreset
        case meetingCustomModelID
        case meetingSummaryModelPreset
        case meetingSummaryCustomModelID
        case hotkeys
        case legacyHotkey = "hotkey"
        case customVocabulary
        case snippets
        case autoSpaceCJKAndLatin
        case stripTrailingPeriodForShortText
        case playSoundCues
        case preferredMicrophoneUID
        case adaptStyleToFrontmostApp
        case polishLocalWithGemini
        case enableSelectionCommandMode
        case restoreClipboardAfterPaste
        case pauseMediaDuringDictation
        case calendarSyncEnabled
        case enabledCalendarIDs
        case meetingReminderLeadMinutes
        case reminderOnlyForRealMeetings
        case skipAllDayAndDeclinedEvents
        case autoSelectTemplateFromEvent
        case injectCalendarContextIntoAI
        case compressMeetingAudioAfterTranscription
        case meetingAudioRetentionDays
        case maxHistoryEntries
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.appLanguage = try container.decodeIfPresent(AppLanguage.self, forKey: .appLanguage) ?? .english
        self.engineMode = try container.decodeIfPresent(TranscriptionEngineMode.self, forKey: .engineMode) ?? .geminiWithLocalFallback
        self.localModelPreset = try container.decodeIfPresent(LocalWhisperModelPreset.self, forKey: .localModelPreset) ?? .largeV3TurboCompact
        self.modelPreset = try container.decodeIfPresent(GeminiModelPreset.self, forKey: .modelPreset) ?? .transcribeSmart
        self.customModelID = try container.decodeIfPresent(String.self, forKey: .customModelID) ?? ""
        self.meetingEngineMode = try container.decodeIfPresent(TranscriptionEngineMode.self, forKey: .meetingEngineMode) ?? .geminiWithLocalFallback
        self.meetingModelPreset = try container.decodeIfPresent(GeminiModelPreset.self, forKey: .meetingModelPreset) ?? .transcribeSmart
        self.meetingCustomModelID = try container.decodeIfPresent(String.self, forKey: .meetingCustomModelID) ?? ""
        self.meetingSummaryModelPreset = try container.decodeIfPresent(MeetingSummaryModelPreset.self, forKey: .meetingSummaryModelPreset) ?? .flash38
        self.meetingSummaryCustomModelID = try container.decodeIfPresent(String.self, forKey: .meetingSummaryCustomModelID) ?? ""

        if let decodedList = try container.decodeIfPresent([HotkeyBinding].self, forKey: .hotkeys),
           !decodedList.isEmpty {
            self.hotkeys = Self.normalizeHotkeys(decodedList)
        } else if let legacy = try container.decodeIfPresent(HotkeyBinding.self, forKey: .legacyHotkey) {
            self.hotkeys = [legacy]
        } else {
            self.hotkeys = [.rightOption]
        }

        self.customVocabulary = try container.decodeIfPresent([String].self, forKey: .customVocabulary) ?? []
        self.snippets = try container.decodeIfPresent([TextSnippet].self, forKey: .snippets) ?? []
        self.autoSpaceCJKAndLatin = try container.decodeIfPresent(Bool.self, forKey: .autoSpaceCJKAndLatin) ?? true
        self.stripTrailingPeriodForShortText = try container.decodeIfPresent(Bool.self, forKey: .stripTrailingPeriodForShortText) ?? false
        self.playSoundCues = try container.decodeIfPresent(Bool.self, forKey: .playSoundCues) ?? true
        self.preferredMicrophoneUID = try container.decodeIfPresent(String.self, forKey: .preferredMicrophoneUID)
        self.adaptStyleToFrontmostApp = try container.decodeIfPresent(Bool.self, forKey: .adaptStyleToFrontmostApp) ?? true
        self.polishLocalWithGemini = try container.decodeIfPresent(Bool.self, forKey: .polishLocalWithGemini) ?? false
        self.enableSelectionCommandMode = try container.decodeIfPresent(Bool.self, forKey: .enableSelectionCommandMode) ?? true
        self.restoreClipboardAfterPaste = try container.decodeIfPresent(Bool.self, forKey: .restoreClipboardAfterPaste) ?? true
        self.pauseMediaDuringDictation = try container.decodeIfPresent(Bool.self, forKey: .pauseMediaDuringDictation) ?? true
        self.calendarSyncEnabled = try container.decodeIfPresent(Bool.self, forKey: .calendarSyncEnabled) ?? true
        self.enabledCalendarIDs = try container.decodeIfPresent([String].self, forKey: .enabledCalendarIDs)
        self.meetingReminderLeadMinutes = try container.decodeIfPresent(Int.self, forKey: .meetingReminderLeadMinutes) ?? 2
        self.reminderOnlyForRealMeetings = try container.decodeIfPresent(Bool.self, forKey: .reminderOnlyForRealMeetings) ?? true
        self.skipAllDayAndDeclinedEvents = try container.decodeIfPresent(Bool.self, forKey: .skipAllDayAndDeclinedEvents) ?? true
        self.autoSelectTemplateFromEvent = try container.decodeIfPresent(Bool.self, forKey: .autoSelectTemplateFromEvent) ?? true
        self.injectCalendarContextIntoAI = try container.decodeIfPresent(Bool.self, forKey: .injectCalendarContextIntoAI) ?? true
        self.compressMeetingAudioAfterTranscription = try container.decodeIfPresent(Bool.self, forKey: .compressMeetingAudioAfterTranscription) ?? true
        self.meetingAudioRetentionDays = max(0, try container.decodeIfPresent(Int.self, forKey: .meetingAudioRetentionDays) ?? 0)
        self.maxHistoryEntries = try container.decodeIfPresent(Int.self, forKey: .maxHistoryEntries) ?? 50
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(appLanguage, forKey: .appLanguage)
        try container.encode(engineMode, forKey: .engineMode)
        try container.encode(localModelPreset, forKey: .localModelPreset)
        try container.encode(modelPreset, forKey: .modelPreset)
        try container.encode(customModelID, forKey: .customModelID)
        try container.encode(meetingEngineMode, forKey: .meetingEngineMode)
        try container.encode(meetingModelPreset, forKey: .meetingModelPreset)
        try container.encode(meetingCustomModelID, forKey: .meetingCustomModelID)
        try container.encode(meetingSummaryModelPreset, forKey: .meetingSummaryModelPreset)
        try container.encode(meetingSummaryCustomModelID, forKey: .meetingSummaryCustomModelID)
        try container.encode(Self.normalizeHotkeys(hotkeys), forKey: .hotkeys)
        try container.encode(customVocabulary, forKey: .customVocabulary)
        try container.encode(snippets, forKey: .snippets)
        try container.encode(autoSpaceCJKAndLatin, forKey: .autoSpaceCJKAndLatin)
        try container.encode(stripTrailingPeriodForShortText, forKey: .stripTrailingPeriodForShortText)
        try container.encode(playSoundCues, forKey: .playSoundCues)
        try container.encodeIfPresent(preferredMicrophoneUID, forKey: .preferredMicrophoneUID)
        try container.encode(adaptStyleToFrontmostApp, forKey: .adaptStyleToFrontmostApp)
        try container.encode(polishLocalWithGemini, forKey: .polishLocalWithGemini)
        try container.encode(enableSelectionCommandMode, forKey: .enableSelectionCommandMode)
        try container.encode(restoreClipboardAfterPaste, forKey: .restoreClipboardAfterPaste)
        try container.encode(pauseMediaDuringDictation, forKey: .pauseMediaDuringDictation)
        try container.encode(calendarSyncEnabled, forKey: .calendarSyncEnabled)
        try container.encodeIfPresent(enabledCalendarIDs, forKey: .enabledCalendarIDs)
        try container.encode(meetingReminderLeadMinutes, forKey: .meetingReminderLeadMinutes)
        try container.encode(reminderOnlyForRealMeetings, forKey: .reminderOnlyForRealMeetings)
        try container.encode(skipAllDayAndDeclinedEvents, forKey: .skipAllDayAndDeclinedEvents)
        try container.encode(autoSelectTemplateFromEvent, forKey: .autoSelectTemplateFromEvent)
        try container.encode(injectCalendarContextIntoAI, forKey: .injectCalendarContextIntoAI)
        try container.encode(compressMeetingAudioAfterTranscription, forKey: .compressMeetingAudioAfterTranscription)
        try container.encode(max(0, meetingAudioRetentionDays), forKey: .meetingAudioRetentionDays)
        try container.encode(maxHistoryEntries, forKey: .maxHistoryEntries)
    }

    public var hotkeysSummary: String {
        hotkeys.map(\.shortLabel).joined(separator: " / ")
    }

    public var resolvedModelID: String {
        if modelPreset == .custom {
            let trimmed = customModelID.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? GeminiModelPreset.transcribeSmart.defaultModelID : trimmed
        }
        return modelPreset.defaultModelID
    }

    public var resolvedMeetingTranscribeModelID: String {
        if meetingModelPreset == .custom {
            let trimmed = meetingCustomModelID.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? GeminiModelPreset.transcribeSmart.defaultModelID : trimmed
        }
        return meetingModelPreset.defaultModelID
    }

    public var resolvedDualTrackMeetingModelID: String {
        let base = resolvedMeetingTranscribeModelID
        if GeminiModelPreset.usesDedicatedTranscribeConfig(forModelID: base) {
            return GeminiModelPreset.flash38.defaultModelID
        }
        return base
    }

    public var resolvedMeetingSummaryModelID: String {
        if meetingSummaryModelPreset == .custom {
            let trimmed = meetingSummaryCustomModelID.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? MeetingSummaryModelPreset.flash38.modelID : trimmed
        }
        return meetingSummaryModelPreset.modelID
    }

    public var usesDedicatedTranscribeConfig: Bool {
        GeminiModelPreset.usesDedicatedTranscribeConfig(forModelID: resolvedModelID)
    }

    public var normalizedVocabulary: [String] {
        Self.normalizeVocabulary(customVocabulary)
    }

    public static func normalizeHotkeys(_ items: [HotkeyBinding]) -> [HotkeyBinding] {
        var seen = Set<HotkeyBinding>()
        var result: [HotkeyBinding] = []
        for item in items {
            guard seen.insert(item).inserted else { continue }
            result.append(item)
        }
        return result.isEmpty ? [.rightOption] : result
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

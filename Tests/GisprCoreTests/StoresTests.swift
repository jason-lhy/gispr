import Foundation
import Testing
@testable import GisprCore

struct StoresTests {
    @Test func settingsStoreRoundTripsAtomically() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SettingsStore(directory: dir)
        #expect(store.load() == AppSettings())

        let snippet = TextSnippet(trigger: "出发", replacement: "触发")
        let updated = AppSettings(
            appLanguage: .simplifiedChinese,
            modelPreset: .custom,
            customModelID: "gemini-3.5-flash-lite",
            meetingEngineMode: .geminiOnly,
            meetingModelPreset: .custom,
            meetingCustomModelID: "gemini-3.5-flash",
            meetingSummaryModelPreset: .custom,
            meetingSummaryCustomModelID: "gemini-4-carbon",
            hotkeys: [.fnKey],
            customVocabulary: ["Gispr", "ScreenCaptureKit"],
            snippets: [snippet],
            autoSpaceCJKAndLatin: false,
            stripTrailingPeriodForShortText: true,
            playSoundCues: false,
            preferredMicrophoneUID: "BuiltInMicrophoneDevice",
            adaptStyleToFrontmostApp: false,
            polishLocalWithGemini: true,
            enableSelectionCommandMode: false,
            restoreClipboardAfterPaste: false,
            pauseMediaDuringDictation: false,
            calendarSyncEnabled: false,
            enabledCalendarIDs: ["work-google"],
            meetingReminderLeadMinutes: 5,
            reminderOnlyForRealMeetings: false,
            skipAllDayAndDeclinedEvents: false,
            autoSelectTemplateFromEvent: false,
            injectCalendarContextIntoAI: false,
            maxHistoryEntries: 25
        )
        try store.save(updated)
        #expect(store.load() == updated)
        #expect(updated.resolvedModelID == "gemini-3.5-flash-lite")
        #expect(updated.resolvedMeetingTranscribeModelID == "gemini-3.5-flash")
        #expect(updated.resolvedMeetingSummaryModelID == "gemini-4-carbon")
        #expect(!updated.usesDedicatedTranscribeConfig)
    }

    @Test func historyStorePrependsAndEnforcesCap() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = HistoryStore(directory: dir)
        _ = try store.append(HistoryEntry(text: "First", modelID: "m", audioDurationSeconds: 1, latencySeconds: 0.2), maxEntries: 2)
        _ = try store.append(HistoryEntry(text: "Second", modelID: "m", audioDurationSeconds: 1, latencySeconds: 0.2), maxEntries: 2)
        let third = try store.append(HistoryEntry(text: "Third", modelID: "m", audioDurationSeconds: 1, latencySeconds: 0.2), maxEntries: 2)

        #expect(third.map(\.text) == ["Third", "Second"])
        #expect(store.load().map(\.text) == ["Third", "Second"])

        let afterDelete = try store.delete(id: third[0].id)
        #expect(afterDelete.map(\.text) == ["Second"])
        #expect(store.load().map(\.text) == ["Second"])

        try store.clear()
        #expect(store.load().isEmpty)
    }

    @Test func decodesLegacyV1SettingsAndHistoryWithoutNewFields() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-legacy-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let legacySettings = """
        {
          "modelPreset": "flashLite",
          "customModelID": "",
          "hotkey": "fnKey",
          "customVocabulary": ["Gispr"],
          "restoreClipboardAfterPaste": false,
          "maxHistoryEntries": 20
        }
        """
        try Data(legacySettings.utf8).write(to: dir.appendingPathComponent("settings.json"))

        let loadedSettings = SettingsStore(directory: dir).load()
        #expect(loadedSettings.modelPreset == .flashLite)
        #expect(loadedSettings.hotkeys == [.fnKey])
        #expect(loadedSettings.customVocabulary == ["Gispr"])
        #expect(loadedSettings.appLanguage == .english)
        #expect(loadedSettings.engineMode == .geminiWithLocalFallback)
        #expect(loadedSettings.localModelPreset == .largeV3TurboCompact)
        #expect(loadedSettings.meetingEngineMode == .geminiWithLocalFallback)
        #expect(loadedSettings.meetingModelPreset == .transcribeSmart)
        #expect(loadedSettings.meetingCustomModelID == "")
        #expect(loadedSettings.meetingSummaryModelPreset == .flash38)
        #expect(loadedSettings.meetingSummaryCustomModelID == "")
        #expect(loadedSettings.pauseMediaDuringDictation == true)
        #expect(loadedSettings.calendarSyncEnabled == true)
        #expect(loadedSettings.enabledCalendarIDs == nil)
        #expect(loadedSettings.meetingReminderLeadMinutes == 2)
        #expect(loadedSettings.reminderOnlyForRealMeetings == true)
        #expect(loadedSettings.skipAllDayAndDeclinedEvents == true)
        #expect(loadedSettings.autoSelectTemplateFromEvent == true)
        #expect(loadedSettings.injectCalendarContextIntoAI == true)
        #expect(loadedSettings.snippets.isEmpty)
        #expect(loadedSettings.autoSpaceCJKAndLatin == true)
        #expect(loadedSettings.stripTrailingPeriodForShortText == false)
        #expect(loadedSettings.playSoundCues == true)
        #expect(loadedSettings.preferredMicrophoneUID == nil)
        #expect(loadedSettings.adaptStyleToFrontmostApp == true)
        #expect(loadedSettings.polishLocalWithGemini == false)
        #expect(loadedSettings.enableSelectionCommandMode == true)

        let legacyHistory = """
        [
          {
            "id": "11111111-1111-1111-1111-111111111111",
            "createdAt": "2026-12-21T01:00:00Z",
            "text": "Legacy note",
            "modelID": "gemini-transcribe-1",
            "audioDurationSeconds": 2.0,
            "latencySeconds": 0.5
          }
        ]
        """
        try Data(legacyHistory.utf8).write(to: dir.appendingPathComponent("history.json"))

        let loadedHistory = HistoryStore(directory: dir).load()
        #expect(loadedHistory.count == 1)
        #expect(loadedHistory[0].text == "Legacy note")
        #expect(loadedHistory[0].backend == .gemini)
    }

    @Test func roundTripsKeyComboAndMouseButtonBindings() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-hotkey-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SettingsStore(directory: dir)
        var settings = AppSettings()
        settings.hotkeys = [.mouseButton(buttonNumber: 3, modifiers: [.option]), .rightOption]
        try store.save(settings)
        #expect(store.load().hotkeys == [.mouseButton(buttonNumber: 3, modifiers: [.option]), .rightOption])

        settings.hotkeys = [.keyCombo(keyCode: 49, modifiers: [.control, .shift])]
        try store.save(settings)
        #expect(store.load().hotkeys == [.keyCombo(keyCode: 49, modifiers: [.control, .shift])])
    }

    @Test func dataDirectoryUsesEnvironmentOverrideWhenNonEmpty() {
        let custom = JSONFileStore<AppSettings>.directory(fromEnvironment: ["GISPR_DATA_DIR": "/tmp/gispr-custom-data"])
        #expect(custom.path == "/tmp/gispr-custom-data")

        let fallback = JSONFileStore<AppSettings>.directory(fromEnvironment: ["GISPR_DATA_DIR": "   "])
        #expect(fallback.lastPathComponent == "Gispr")
    }
}

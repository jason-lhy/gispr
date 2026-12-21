import Foundation
import Testing
@testable import GisprCore

struct StoresTests {
    @Test func settingsStoreRoundTripsAtomically() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SettingsStore(directory: dir)
        #expect(store.load() == AppSettings())

        let updated = AppSettings(
            modelPreset: .custom,
            customModelID: "gemini-3.5-flash-lite",
            hotkey: .fnKey,
            customVocabulary: ["Gispr", "ScreenCaptureKit"],
            restoreClipboardAfterPaste: false,
            maxHistoryEntries: 25
        )
        try store.save(updated)
        #expect(store.load() == updated)
        #expect(updated.resolvedModelID == "gemini-3.5-flash-lite")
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

        try store.clear()
        #expect(store.load().isEmpty)
    }
}

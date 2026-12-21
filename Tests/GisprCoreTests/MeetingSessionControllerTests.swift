import Foundation
import Testing
@testable import GisprCore

@MainActor
struct MeetingSessionControllerTests {
    @Test func recordStopTranscribeAndSummarizeMeeting() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-meet-ctrl-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = MeetingStore(directory: dir)
        let chunks = [
            MeetingChunk(index: 0, fileName: "chunk-000.wav", startOffsetSeconds: 0, durationSeconds: 600),
            MeetingChunk(index: 1, fileName: "chunk-001.wav", startOffsetSeconds: 600, durationSeconds: 120),
        ]
        let capture = FakeMeetingCapture(chunksToReturn: chunks)
        let ai = FakeMeetingAI(
            chunkTexts: ["Speaker 1: Part one.", "Speaker 2: Part two."],
            summary: "### Summary\nTwo parts recorded."
        )
        let controller = MeetingSessionController(
            capture: capture,
            aiService: ai,
            apiKeyReader: TestKeyReader(key: "key-123"),
            settingsProvider: { AppSettings() },
            store: store
        )

        await controller.startMeeting(title: "Product Review")
        #expect(controller.isRecording)
        #expect(controller.meetings.count == 1)

        await controller.stopAndProcessMeeting()
        #expect(controller.state == .idle)
        let record = controller.meetings.first!
        #expect(record.title == "Product Review")
        #expect(record.durationSeconds == 720)
        #expect(record.status == .completed)
        #expect(record.transcript.contains("[00:00]\nSpeaker 1: Part one."))
        #expect(record.transcript.contains("[10:00]\nSpeaker 2: Part two."))
        #expect(record.summaryMarkdown == "### Summary\nTwo parts recorded.")

        let markdown = record.exportMarkdown()
        #expect(markdown.contains("# Product Review"))
        #expect(markdown.contains("## Summary"))
        #expect(markdown.contains("## Transcript"))
    }

    @Test func failedProcessingRetainsChunksAndRetrySucceeds() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-meet-retry-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = MeetingStore(directory: dir)
        let capture = FakeMeetingCapture(chunksToReturn: [
            MeetingChunk(index: 0, fileName: "chunk-000.wav", startOffsetSeconds: 0, durationSeconds: 45),
        ])
        let ai = FakeMeetingAI(chunkTexts: [], summary: "### Summary\nDone.")
        ai.shouldFailTranscribe = true

        let controller = MeetingSessionController(
            capture: capture,
            aiService: ai,
            apiKeyReader: TestKeyReader(key: "key-123"),
            settingsProvider: { AppSettings() },
            store: store
        )

        await controller.startMeeting(title: "Retry Test")
        await controller.stopAndProcessMeeting()

        let failedRecord = controller.meetings.first!
        #expect(failedRecord.chunks.count == 1)
        if case .failed = failedRecord.status {} else {
            Issue.record("Expected failed status")
        }

        ai.shouldFailTranscribe = false
        ai.chunkTexts = ["Speaker 1: Recovered transcript."]
        await controller.retryProcessing(meetingID: failedRecord.id)

        let retried = controller.meetings.first!
        #expect(retried.status == .completed)
        #expect(retried.transcript == "Speaker 1: Recovered transcript.")
        #expect(retried.summaryMarkdown == "### Summary\nDone.")
    }

    @Test func deleteMeetingRemovesRecordAndAudioDirectory() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-meet-del-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = MeetingStore(directory: dir)
        let capture = FakeMeetingCapture(chunksToReturn: [
            MeetingChunk(index: 0, fileName: "chunk-000.wav", startOffsetSeconds: 0, durationSeconds: 5),
        ])
        let controller = MeetingSessionController(
            capture: capture,
            aiService: FakeMeetingAI(chunkTexts: ["Hi"], summary: "### Summary\nHi"),
            apiKeyReader: TestKeyReader(key: "key-123"),
            settingsProvider: { AppSettings() },
            store: store
        )

        await controller.startMeeting(title: "Temp")
        let id = controller.meetings.first!.id
        try FileManager.default.createDirectory(at: store.audioDirectory(for: id), withIntermediateDirectories: true)
        await controller.stopAndProcessMeeting()

        controller.deleteMeeting(id: id)
        #expect(controller.meetings.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.audioDirectory(for: id).path))
    }
}

private final class FakeMeetingCapture: MeetingAudioCaptureProtocol, @unchecked Sendable {
    let chunksToReturn: [MeetingChunk]

    init(chunksToReturn: [MeetingChunk]) {
        self.chunksToReturn = chunksToReturn
    }

    func startCapture(
        outputDirectory: URL,
        captureSystemAudio: Bool,
        onLevels: @escaping @Sendable (Float, Float) -> Void
    ) async throws {
        onLevels(0.5, 0.3)
    }

    func stopCapture() async throws -> [MeetingChunk] {
        chunksToReturn
    }

    func cancelCapture() async {}
}

private final class FakeMeetingAI: MeetingAIService, @unchecked Sendable {
    var chunkTexts: [String]
    var summary: String
    var shouldFailTranscribe = false
    private var chunkCallIndex = 0

    init(chunkTexts: [String], summary: String) {
        self.chunkTexts = chunkTexts
        self.summary = summary
    }

    func transcribeChunk(fileURL: URL, modelID: String, customVocabulary: [String], apiKey: String) async throws -> String {
        if shouldFailTranscribe {
            throw TranscriptionError.networkError("Offline")
        }
        let text = chunkCallIndex < chunkTexts.count ? chunkTexts[chunkCallIndex] : ""
        chunkCallIndex += 1
        return text
    }

    func summarizeMeeting(title: String, transcript: String, modelID: String, apiKey: String) async throws -> String {
        summary
    }
}

private struct TestKeyReader: APIKeyReader {
    let key: String?
    func readAPIKey() -> String? { key }
}

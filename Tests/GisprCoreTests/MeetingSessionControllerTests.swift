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

    @Test func emptyAPIKeyInFallbackModeRoutesDirectlyToLocal() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-meet-fallback-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = MeetingStore(directory: dir)
        let ai = FakeMeetingAI(chunkTexts: ["Should not call Gemini"], summary: "### Summary")
        let localProvider = FakeLocalChunkProvider(text: "Local meeting transcript")
        let controller = MeetingSessionController(
            capture: FakeMeetingCapture(chunksToReturn: [
                MeetingChunk(index: 0, fileName: "chunk-000.wav", startOffsetSeconds: 0, durationSeconds: 10),
            ]),
            aiService: ai,
            localFallbackProvider: localProvider,
            apiKeyReader: TestKeyReader(key: "   "),
            settingsProvider: { AppSettings(engineMode: .localOnly, meetingEngineMode: .geminiWithLocalFallback) },
            store: store
        )

        await controller.startMeeting(title: "Offline Meeting")
        let id = controller.meetings.first!.id
        let audioDir = store.audioDirectory(for: id)
        try FileManager.default.createDirectory(at: audioDir, withIntermediateDirectories: true)
        try WAVEncoder.encodePCM16Mono(samples: [100, -100]).write(to: audioDir.appendingPathComponent("chunk-000.wav"))

        await controller.stopAndProcessMeeting()

        #expect(ai.transcribeCallCount == 0)
        #expect(localProvider.callCount == 1)
        let record = controller.meetings.first!
        #expect(record.transcript == "Local meeting transcript")
        #expect(record.status == .completed)
    }

    @Test func templatesAskMeetingTaskToggleAndLegacyDecode() async throws {
        let legacyJSON = """
        {
          "id": "22222222-2222-2222-2222-222222222222",
          "title": "Old Meeting",
          "createdAt": "2026-12-20T01:00:00Z",
          "durationSeconds": 60,
          "captureSystemAudio": true,
          "chunks": [],
          "transcript": "Hello",
          "summaryMarkdown": "### Action Items\\n- [ ] Ship v2\\n- [x] Sign app",
          "transcriptModelID": "gemini-transcribe-1",
          "summaryModelID": "gemini-3.5-flash",
          "status": { "completed": {} }
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let legacy = try decoder.decode(MeetingRecord.self, from: Data(legacyJSON.utf8))
        #expect(legacy.summaryTemplate == .general)
        #expect(legacy.microphoneName.isEmpty)
        #expect(legacy.qaEntries.isEmpty)

        let toggled = MeetingRecord.togglingTaskCheckbox(in: legacy.summaryMarkdown, atTaskIndex: 0)
        #expect(toggled.contains("- [x] Ship v2"))
        #expect(toggled.contains("- [x] Sign app"))
        let toggledBack = MeetingRecord.togglingTaskCheckbox(in: toggled, atTaskIndex: 1)
        #expect(toggledBack.contains("- [ ] Sign app"))

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-meet-qa-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = MeetingStore(directory: dir)
        let capture = FakeMeetingCapture(chunksToReturn: [
            MeetingChunk(index: 0, fileName: "chunk-000.wav", startOffsetSeconds: 0, durationSeconds: 20),
        ])
        let ai = FakeMeetingAI(chunkTexts: ["Speaker 1: Launch Friday."], summary: "### Action Items\n- [ ] Launch Friday")
        let controller = MeetingSessionController(
            capture: capture,
            aiService: ai,
            apiKeyReader: TestKeyReader(key: "key-123"),
            settingsProvider: { AppSettings(preferredMicrophoneUID: "RazerUID") },
            store: store
        )

        await controller.startMeeting(title: "Sync", template: .oneOnOne, microphoneName: "Razer Seiren V3 Mini")
        #expect(capture.lastPreferredDeviceUID == "RazerUID")
        await controller.stopAndProcessMeeting()

        let recordID = controller.meetings.first!.id
        #expect(controller.meetings.first!.summaryTemplate == .oneOnOne)
        #expect(controller.meetings.first!.microphoneName == "Razer Seiren V3 Mini")

        controller.toggleSummaryTask(meetingID: recordID, taskIndex: 0)
        #expect(controller.meetings.first!.summaryMarkdown.contains("- [x] Launch Friday"))

        await controller.regenerateSummary(meetingID: recordID, template: .retro)
        #expect(controller.meetings.first!.summaryTemplate == .retro)
        #expect(ai.lastTemplate == .retro)

        await controller.askMeeting(meetingID: recordID, question: "When is launch?")
        #expect(controller.meetings.first!.qaEntries.count == 1)
        #expect(controller.meetings.first!.qaEntries[0].answer == "Answer for: When is launch?")
        #expect(controller.meetings.first!.exportMarkdown().contains("## Q&A"))
    }

    @Test func dictationLocalModeDoesNotBlockMeetingGeminiTranscriptionAndSummary() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-meet-decoupled-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = MeetingStore(directory: dir)
        let capture = FakeMeetingCapture(chunksToReturn: [
            MeetingChunk(index: 0, fileName: "chunk-000.wav", startOffsetSeconds: 0, durationSeconds: 30),
        ])
        let ai = FakeMeetingAI(
            chunkTexts: ["Speaker 1: Decoupled meeting transcript."],
            summary: "### Summary\nGenerated via Gemini."
        )
        let localProvider = FakeLocalChunkProvider(text: "Should not use local")
        let controller = MeetingSessionController(
            capture: capture,
            aiService: ai,
            localFallbackProvider: localProvider,
            apiKeyReader: TestKeyReader(key: "key-123"),
            settingsProvider: {
                AppSettings(
                    engineMode: .localOnly,
                    meetingEngineMode: .geminiOnly,
                    meetingModelPreset: .flash38,
                    meetingSummaryModelPreset: .neon
                )
            },
            store: store
        )

        await controller.startMeeting(title: "Gemini Meeting")
        await controller.stopAndProcessMeeting()

        #expect(ai.transcribeCallCount == 1)
        #expect(ai.lastTranscribeModelID == "gemini-3.8-flash")
        #expect(ai.lastSummaryModelID == "gemini-4-neon")
        #expect(localProvider.callCount == 0)

        let record = controller.meetings.first!
        #expect(record.status == .completed)
        #expect(record.transcript == "Speaker 1: Decoupled meeting transcript.")
        #expect(record.transcriptModelID == "gemini-3.8-flash")
        #expect(record.summaryModelID == "gemini-4-neon")
        #expect(record.summaryMarkdown == "### Summary\nGenerated via Gemini.")
    }

    @Test func askMeetingStreamsDeltasAndClearsPendingState() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-meet-stream-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = MeetingStore(directory: dir)
        let capture = FakeMeetingCapture(chunksToReturn: [
            MeetingChunk(index: 0, fileName: "chunk-000.wav", startOffsetSeconds: 0, durationSeconds: 20),
        ])
        let ai = FakeMeetingAI(
            chunkTexts: ["Speaker 1: Launch next Tuesday."],
            summary: "### Summary\nLaunch Tuesday."
        )
        ai.streamingChunks = ["Launch ", "next Tuesday."]

        let controller = MeetingSessionController(
            capture: capture,
            aiService: ai,
            apiKeyReader: TestKeyReader(key: "key-123"),
            settingsProvider: { AppSettings() },
            store: store
        )

        await controller.startMeeting(title: "Stream Test")
        await controller.stopAndProcessMeeting()
        let recordID = controller.meetings.first!.id

        var observedPending: String?
        var observedPartials: [String] = []
        ai.onBeforeFinishStream = {
            await MainActor.run {
                observedPending = controller.pendingAskQuestion
                observedPartials.append(controller.streamingAskAnswer)
            }
        }
        await controller.askMeeting(meetingID: recordID, question: "When is launch?")

        #expect(observedPending == "When is launch?")
        #expect(observedPartials == ["Launch next Tuesday."])
        #expect(controller.pendingAskMeetingID == nil)
        #expect(controller.pendingAskQuestion == nil)
        #expect(controller.streamingAskAnswer.isEmpty)
        #expect(!controller.isAskingQuestion)
        #expect(controller.meetings.first!.qaEntries.count == 1)
        #expect(controller.meetings.first!.qaEntries[0].answer == "Launch next Tuesday.")
    }

    @Test func startMeetingFromCalendarEventPopulatesMetadataAndInjectsAIContext() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-meet-cal-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = MeetingStore(directory: dir)
        let capture = FakeMeetingCapture(chunksToReturn: [
            MeetingChunk(index: 0, fileName: "chunk-000.wav", startOffsetSeconds: 0, durationSeconds: 60),
        ])
        let ai = FakeMeetingAI(
            chunkTexts: ["Maya: Let's review the release checklist."],
            summary: "### Summary\nDone."
        )
        let controller = MeetingSessionController(
            capture: capture,
            aiService: ai,
            apiKeyReader: TestKeyReader(key: "key-123"),
            settingsProvider: { AppSettings(customVocabulary: ["Gispr"]) },
            store: store
        )

        let event = CalendarEvent(
            id: "evt-123",
            calendarID: "work",
            calendarName: "Work (Google)",
            title: "Q2 Sprint Retro",
            startDate: Date(),
            endDate: Date().addingTimeInterval(1800),
            attendees: [
                CalendarAttendee(displayName: "Maya Lin", email: "maya@example.com"),
                CalendarAttendee(displayName: "Alex Chen", email: "alex@example.com"),
            ],
            notes: "Cover latency and Calendar sync.",
            meetingURL: URL(string: "https://meet.google.com/abc-defg-hij")
        )

        await controller.startMeeting(from: event, microphoneName: "Studio Mic")
        #expect(controller.activeCalendarEventID == "evt-123")
        #expect(controller.meetings.first?.summaryTemplate == .retro)
        #expect(controller.meetings.first?.calendarName == "Work (Google)")
        #expect(controller.meetings.first?.attendees.count == 2)

        await controller.stopAndProcessMeeting()
        #expect(controller.activeCalendarEventID == nil)
        #expect(ai.lastVocabulary.contains("Maya Lin"))
        #expect(ai.lastVocabulary.contains("Alex Chen"))
        #expect(ai.lastContext?.attendees == ["Maya Lin", "Alex Chen"])
        #expect(ai.lastContext?.agendaNotes == "Cover latency and Calendar sync.")

        let exported = controller.meetings.first!.exportMarkdown()
        #expect(exported.contains("- Calendar: Work (Google)"))
        #expect(exported.contains("- Attendees: Maya Lin, Alex Chen"))
    }
}

private final class FakeMeetingCapture: MeetingAudioCaptureProtocol, @unchecked Sendable {
    let chunksToReturn: [MeetingChunk]
    var lastPreferredDeviceUID: String?

    init(chunksToReturn: [MeetingChunk]) {
        self.chunksToReturn = chunksToReturn
    }

    func startCapture(
        outputDirectory: URL,
        captureSystemAudio: Bool,
        preferredDeviceUID: String?,
        onLevels: @escaping @Sendable (Float, Float) -> Void
    ) async throws {
        lastPreferredDeviceUID = preferredDeviceUID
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
    var transcribeCallCount = 0
    var lastTranscribeModelID: String?
    var lastSummaryModelID: String?
    var lastTemplate: MeetingSummaryTemplate?
    var lastContext: MeetingContextHint?
    var lastVocabulary: [String] = []
    var streamingChunks: [String]?
    var onBeforeFinishStream: (@Sendable () async -> Void)?
    private var chunkCallIndex = 0

    init(chunkTexts: [String], summary: String) {
        self.chunkTexts = chunkTexts
        self.summary = summary
    }

    func transcribeChunk(fileURL: URL, modelID: String, customVocabulary: [String], apiKey: String) async throws -> String {
        transcribeCallCount += 1
        lastTranscribeModelID = modelID
        lastVocabulary = customVocabulary
        if shouldFailTranscribe {
            throw TranscriptionError.networkError("Offline")
        }
        let text = chunkCallIndex < chunkTexts.count ? chunkTexts[chunkCallIndex] : ""
        chunkCallIndex += 1
        return text
    }

    func summarizeMeeting(
        title: String,
        transcript: String,
        template: MeetingSummaryTemplate,
        context: MeetingContextHint?,
        modelID: String,
        apiKey: String
    ) async throws -> String {
        lastTemplate = template
        lastContext = context
        lastSummaryModelID = modelID
        return summary
    }

    func askMeeting(
        title: String,
        transcript: String,
        question: String,
        history: [MeetingQAEntry],
        modelID: String,
        apiKey: String
    ) async throws -> String {
        "Answer for: \(question)"
    }

    func askMeetingStreaming(
        title: String,
        transcript: String,
        question: String,
        history: [MeetingQAEntry],
        modelID: String,
        apiKey: String,
        onDelta: @escaping @Sendable (String) async -> Void
    ) async throws -> String {
        guard let streamingChunks else {
            let answer = "Answer for: \(question)"
            await onDelta(answer)
            return answer
        }
        var accumulated = ""
        for chunk in streamingChunks {
            accumulated.append(chunk)
            await onDelta(chunk)
        }
        if let onBeforeFinishStream {
            await onBeforeFinishStream()
        }
        return accumulated
    }
}

private final class FakeLocalChunkProvider: TranscriptionProvider, @unchecked Sendable {
    let text: String
    var callCount = 0
    init(text: String) { self.text = text }
    func transcribe(_ request: TranscriptionRequest, apiKey: String) async throws -> TranscriptionResult {
        callCount += 1
        return TranscriptionResult(text: text, modelID: "whisper-local", latencySeconds: 0.2, backend: .local)
    }
    func validateConnection(modelID: String, apiKey: String) async throws {}
}

private struct TestKeyReader: APIKeyReader {
    let key: String?
    func readAPIKey() -> String? { key }
}

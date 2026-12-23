import Foundation
import Observation

public protocol MeetingAudioCaptureProtocol: Sendable {
    func startCapture(
        outputDirectory: URL,
        captureSystemAudio: Bool,
        preferredDeviceUID: String?,
        onLevels: @escaping @Sendable (Float, Float) -> Void
    ) async throws
    func stopCapture() async throws -> [MeetingChunk]
    func cancelCapture() async
}

@MainActor
@Observable
public final class MeetingSessionController {
    public private(set) var state: MeetingRecordingState = .idle
    public private(set) var meetings: [MeetingRecord]
    public private(set) var micLevel: Float = 0
    public private(set) var systemAudioLevel: Float = 0
    public var captureSystemAudio = true
    public var selectedTemplate: MeetingSummaryTemplate = .general
    public private(set) var isAskingQuestion = false
    public private(set) var askErrorMessage: String?
    public private(set) var pendingAskMeetingID: UUID?
    public private(set) var pendingAskQuestion: String?
    public private(set) var streamingAskAnswer: String = ""
    public private(set) var activeCalendarEventID: String?

    private let capture: MeetingAudioCaptureProtocol
    private let aiService: MeetingAIService
    private let localFallbackProvider: TranscriptionProvider?
    private let apiKeyReader: APIKeyReader
    private let settingsProvider: @MainActor () -> AppSettings
    private let store: MeetingStorage
    private let askModelID: String

    private var activeMeetingID: UUID?

    public init(
        capture: MeetingAudioCaptureProtocol,
        aiService: MeetingAIService,
        localFallbackProvider: TranscriptionProvider? = nil,
        apiKeyReader: APIKeyReader,
        settingsProvider: @escaping @MainActor () -> AppSettings,
        store: MeetingStorage,
        askModelID: String = "gemini-3.8-flash"
    ) {
        self.capture = capture
        self.aiService = aiService
        self.localFallbackProvider = localFallbackProvider
        self.apiKeyReader = apiKeyReader
        self.settingsProvider = settingsProvider
        self.store = store
        self.askModelID = askModelID
        self.meetings = store.loadAll()
    }

    public var isRecording: Bool {
        if case .recording = state { return true }
        return false
    }

    public var isProcessing: Bool {
        if case .processing = state { return true }
        return false
    }

    public func startMeeting(
        from event: CalendarEvent,
        microphoneName: String = ""
    ) async {
        let settings = settingsProvider()
        let template = settings.autoSelectTemplateFromEvent ? event.recommendedTemplate : selectedTemplate
        await startMeeting(
            title: event.title,
            template: template,
            microphoneName: microphoneName,
            calendarEvent: event
        )
    }

    public func startMeeting(
        title: String? = nil,
        template: MeetingSummaryTemplate? = nil,
        microphoneName: String = "",
        calendarEvent: CalendarEvent? = nil
    ) async {
        switch state {
        case .recording, .processing:
            return
        case .idle, .failed:
            break
        }

        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedTitle = trimmed.isEmpty ? Self.defaultTitle(for: Date()) : trimmed
        let resolvedTemplate = template ?? selectedTemplate
        let meetingID = UUID()
        let includeSystem = captureSystemAudio
        let outputDir = store.audioDirectory(for: meetingID)
        let preferredDeviceUID = settingsProvider().preferredMicrophoneUID

        let record = MeetingRecord(
            id: meetingID,
            title: resolvedTitle,
            createdAt: Date(),
            captureSystemAudio: includeSystem,
            microphoneName: microphoneName,
            summaryTemplate: resolvedTemplate,
            calendarEventID: calendarEvent?.id,
            calendarName: calendarEvent?.calendarName,
            scheduledStart: calendarEvent?.startDate,
            scheduledEnd: calendarEvent?.endDate,
            attendees: calendarEvent?.attendees ?? [],
            meetingURL: calendarEvent?.meetingURL?.absoluteString,
            calendarNotes: calendarEvent?.notes ?? "",
            status: .recording
        )

        do {
            try await capture.startCapture(
                outputDirectory: outputDir,
                captureSystemAudio: includeSystem,
                preferredDeviceUID: preferredDeviceUID
            ) { [weak self] mic, system in
                Task { @MainActor [weak self] in
                    guard let self, self.isRecording else { return }
                    self.micLevel = mic
                    self.systemAudioLevel = system
                }
            }
            activeMeetingID = meetingID
            activeCalendarEventID = calendarEvent?.id
            micLevel = 0
            systemAudioLevel = 0
            if let updated = try? store.upsert(record) {
                meetings = updated
            } else {
                meetings.insert(record, at: 0)
            }
            state = .recording(
                meetingID: meetingID,
                title: resolvedTitle,
                startedAt: record.createdAt,
                captureSystemAudio: includeSystem
            )
        } catch {
            state = .failed(meetingID: nil, message: "Could not start recording: \(error.localizedDescription)")
        }
    }

    public func stopAndProcessMeeting() async {
        guard let meetingID = activeMeetingID,
              case .recording = state else {
            return
        }

        activeMeetingID = nil
        activeCalendarEventID = nil
        micLevel = 0
        systemAudioLevel = 0

        let chunks: [MeetingChunk]
        do {
            chunks = try await capture.stopCapture()
        } catch {
            markFailed(meetingID: meetingID, message: "Failed to finalize audio: \(error.localizedDescription)")
            return
        }

        guard !chunks.isEmpty else {
            meetings = (try? store.delete(id: meetingID)) ?? meetings.filter { $0.id != meetingID }
            state = .failed(meetingID: nil, message: "No meeting audio was captured.")
            return
        }

        guard var record = meetings.first(where: { $0.id == meetingID }) else {
            state = .idle
            return
        }

        record.chunks = chunks
        record.durationSeconds = chunks.reduce(0) { $0 + $1.durationSeconds }
        record.status = .processing
        saveRecord(record)

        await processRecord(record)
    }

    public func cancelMeeting() async {
        guard let meetingID = activeMeetingID else { return }
        activeMeetingID = nil
        activeCalendarEventID = nil
        micLevel = 0
        systemAudioLevel = 0
        await capture.cancelCapture()
        if let updated = try? store.delete(id: meetingID) {
            meetings = updated
        } else {
            meetings.removeAll { $0.id == meetingID }
        }
        state = .idle
    }

    public func retryProcessing(meetingID: UUID) async {
        guard !isRecording, !isProcessing,
              var record = meetings.first(where: { $0.id == meetingID }) else {
            return
        }
        record.status = .processing
        saveRecord(record)
        await processRecord(record)
    }

    public func regenerateSummary(
        meetingID: UUID,
        template: MeetingSummaryTemplate? = nil
    ) async {
        guard !isRecording, !isProcessing,
              var record = meetings.first(where: { $0.id == meetingID }),
              !record.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }

        let apiKey = (apiKeyReader.readAPIKey() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            state = .failed(meetingID: meetingID, message: TranscriptionError.missingAPIKey.localizedDescription)
            return
        }

        let currentSettings = settingsProvider()
        let resolvedTemplate = template ?? record.summaryTemplate
        let resolvedSummaryModelID = currentSettings.resolvedMeetingSummaryModelID
        let contextHint = Self.contextHint(for: record, settings: currentSettings)
        state = .processing(meetingID: meetingID, stage: .summarizing)
        do {
            let summary = try await aiService.summarizeMeeting(
                title: record.title,
                transcript: record.transcript,
                template: resolvedTemplate,
                context: contextHint,
                modelID: resolvedSummaryModelID,
                apiKey: apiKey
            )
            record.summaryTemplate = resolvedTemplate
            record.summaryMarkdown = summary
            record.summaryModelID = resolvedSummaryModelID
            record.status = .completed
            saveRecord(record)
            state = .idle
        } catch {
            markFailed(meetingID: meetingID, message: error.localizedDescription)
        }
    }

    public func askMeeting(meetingID: UUID, question: String) async {
        let trimmedQuestion = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuestion.isEmpty,
              !isAskingQuestion,
              let initialRecord = meetings.first(where: { $0.id == meetingID }) else {
            return
        }
        guard !initialRecord.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            askErrorMessage = "No transcript available to query yet."
            return
        }

        let apiKey = (apiKeyReader.readAPIKey() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            askErrorMessage = TranscriptionError.missingAPIKey.localizedDescription
            return
        }

        isAskingQuestion = true
        askErrorMessage = nil
        pendingAskMeetingID = meetingID
        pendingAskQuestion = trimmedQuestion
        streamingAskAnswer = ""
        defer {
            isAskingQuestion = false
            pendingAskMeetingID = nil
            pendingAskQuestion = nil
            streamingAskAnswer = ""
        }

        do {
            let answer = try await aiService.askMeetingStreaming(
                title: initialRecord.title,
                transcript: initialRecord.transcript,
                question: trimmedQuestion,
                history: initialRecord.qaEntries,
                modelID: askModelID,
                apiKey: apiKey
            ) { [weak self] delta in
                await MainActor.run {
                    guard let self, self.pendingAskMeetingID == meetingID else { return }
                    self.streamingAskAnswer.append(delta)
                }
            }
            guard var record = meetings.first(where: { $0.id == meetingID }) else { return }
            record.qaEntries.append(
                MeetingQAEntry(
                    question: trimmedQuestion,
                    answer: answer,
                    modelID: askModelID
                )
            )
            saveRecord(record)
        } catch {
            askErrorMessage = error.localizedDescription
        }
    }

    public func clearAskError() {
        askErrorMessage = nil
    }

    public func toggleSummaryTask(meetingID: UUID, taskIndex: Int) {
        guard var record = meetings.first(where: { $0.id == meetingID }) else { return }
        let updatedMarkdown = MeetingRecord.togglingTaskCheckbox(in: record.summaryMarkdown, atTaskIndex: taskIndex)
        guard updatedMarkdown != record.summaryMarkdown else { return }
        record.summaryMarkdown = updatedMarkdown
        saveRecord(record)
    }

    public func audioDirectoryURL(for meetingID: UUID) -> URL {
        store.audioDirectory(for: meetingID)
    }

    public func renameMeeting(id: UUID, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var record = meetings.first(where: { $0.id == id }) else { return }
        record.title = trimmed
        saveRecord(record)
    }

    public func deleteMeeting(id: UUID) {
        if activeMeetingID == id { return }
        if let updated = try? store.delete(id: id) {
            meetings = updated
        } else {
            meetings.removeAll { $0.id == id }
        }
    }

    private func processRecord(_ initialRecord: MeetingRecord) async {
        var record = initialRecord
        let currentSettings = settingsProvider()
        let apiKey = (apiKeyReader.readAPIKey() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let audioDir = store.audioDirectory(for: record.id)
        let totalChunks = record.chunks.count

        guard totalChunks > 0 else {
            markFailed(meetingID: record.id, message: "No saved audio chunks found.")
            return
        }

        var transcriptSections: [String] = []
        var usedModelID = ""
        var usedLocalForAnyChunk = false

        for (offset, chunk) in record.chunks.enumerated() {
            state = .processing(
                meetingID: record.id,
                stage: .transcribing(chunkIndex: offset + 1, totalChunks: totalChunks)
            )
            let chunkURL = audioDir.appendingPathComponent(chunk.fileName)

            do {
                let (text, modelID, isLocal) = try await transcribeSingleChunk(
                    url: chunkURL,
                    chunkDuration: chunk.durationSeconds,
                    settings: currentSettings,
                    extraVocabulary: Self.extraVocabulary(for: record, settings: currentSettings),
                    apiKey: apiKey
                )
                if !text.isEmpty {
                    if totalChunks > 1 {
                        let stamp = MeetingRecord.formatDuration(chunk.startOffsetSeconds)
                        transcriptSections.append("[\(stamp)]\n\(text)")
                    } else {
                        transcriptSections.append(text)
                    }
                }
                usedModelID = modelID
                if isLocal { usedLocalForAnyChunk = true }
            } catch {
                record.transcript = transcriptSections.joined(separator: "\n\n")
                record.transcriptModelID = usedModelID
                saveRecord(record)
                markFailed(meetingID: record.id, message: error.localizedDescription)
                return
            }
        }

        let fullTranscript = transcriptSections.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        record.transcript = fullTranscript
        record.transcriptModelID = usedModelID

        guard !fullTranscript.isEmpty else {
            record.summaryMarkdown = ""
            record.status = .completed
            saveRecord(record)
            state = .idle
            return
        }

        if currentSettings.meetingEngineMode == .localOnly || apiKey.isEmpty {
            if currentSettings.meetingEngineMode == .localOnly {
                record.summaryMarkdown = "Meetings engine is set to Local. Switch Meetings to Gemini or Auto (or click Regenerate with a Gemini API key) to generate structured notes."
            } else if usedLocalForAnyChunk || apiKey.isEmpty {
                record.summaryMarkdown = "Add a Gemini API key in Settings to generate structured meeting notes."
            }
            record.status = .completed
            saveRecord(record)
            state = .idle
            return
        }

        let resolvedSummaryModelID = currentSettings.resolvedMeetingSummaryModelID
        let contextHint = Self.contextHint(for: record, settings: currentSettings)
        state = .processing(meetingID: record.id, stage: .summarizing)
        do {
            let summary = try await aiService.summarizeMeeting(
                title: record.title,
                transcript: fullTranscript,
                template: record.summaryTemplate,
                context: contextHint,
                modelID: resolvedSummaryModelID,
                apiKey: apiKey
            )
            record.summaryMarkdown = summary
            record.summaryModelID = resolvedSummaryModelID
            record.status = .completed
            saveRecord(record)
            state = .idle
        } catch {
            record.status = .failed("Summary failed (transcript saved): \(error.localizedDescription)")
            saveRecord(record)
            state = .failed(meetingID: record.id, message: "Summary failed (transcript saved): \(error.localizedDescription)")
        }
    }

    private func transcribeSingleChunk(
        url: URL,
        chunkDuration: TimeInterval,
        settings: AppSettings,
        extraVocabulary: [String],
        apiKey: String
    ) async throws -> (text: String, modelID: String, isLocal: Bool) {
        let localProvider = self.localFallbackProvider
        let service = self.aiService
        let combinedVocabulary = AppSettings.normalizeVocabulary(settings.normalizedVocabulary + extraVocabulary)

        let meetingModelID = settings.resolvedMeetingTranscribeModelID
        let routed: RoutedOutcome<(text: String, modelID: String)>
        do {
            routed = try await EngineFallbackRouter.route(
                mode: settings.meetingEngineMode,
                apiKey: apiKey,
                runGemini: { key in
                    let text = try await service.transcribeChunk(
                        fileURL: url,
                        modelID: meetingModelID,
                        customVocabulary: combinedVocabulary,
                        apiKey: key
                    )
                    return (text: text, modelID: meetingModelID)
                },
                runLocal: {
                    guard let localProvider else {
                        throw TranscriptionError.localModelNotReady("Local model provider unavailable.")
                    }
                    let clip = AudioClip(wavData: try Data(contentsOf: url), durationSeconds: chunkDuration)
                    let request = TranscriptionRequest(
                        audio: clip,
                        modelID: settings.localModelPreset.variantID,
                        usesDedicatedTranscribeConfig: false,
                        customVocabulary: combinedVocabulary,
                        engineMode: .localOnly,
                        localModelVariant: settings.localModelPreset.variantID
                    )
                    let result = try await localProvider.transcribe(request, apiKey: "")
                    return (text: result.text, modelID: result.modelID)
                }
            )
        } catch TranscriptionError.emptyTranscript {
            return ("", meetingModelID, false)
        }

        return (routed.value.text, routed.value.modelID, routed.backend == .local)
    }

    private static func extraVocabulary(for record: MeetingRecord, settings: AppSettings) -> [String] {
        guard settings.injectCalendarContextIntoAI else { return [] }
        return record.attendees.map(\.preferredName).filter { !$0.isEmpty }
    }

    private static func contextHint(for record: MeetingRecord, settings: AppSettings) -> MeetingContextHint? {
        guard settings.injectCalendarContextIntoAI else { return nil }
        let hint = MeetingContextHint(
            attendees: record.attendees.map(\.preferredName).filter { !$0.isEmpty },
            agendaNotes: record.calendarNotes
        )
        return hint.isEmpty ? nil : hint
    }

    private func saveRecord(_ record: MeetingRecord) {
        if let updated = try? store.upsert(record) {
            meetings = updated
        } else if let idx = meetings.firstIndex(where: { $0.id == record.id }) {
            meetings[idx] = record
        } else {
            meetings.insert(record, at: 0)
        }
    }

    private func markFailed(meetingID: UUID, message: String) {
        if var record = meetings.first(where: { $0.id == meetingID }) {
            record.status = .failed(message)
            saveRecord(record)
        }
        state = .failed(meetingID: meetingID, message: message)
    }

    private static func defaultTitle(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return "Meeting \(formatter.string(from: date))"
    }
}

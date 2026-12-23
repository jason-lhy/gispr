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
    public private(set) var streamingSummaryMeetingID: UUID?
    public private(set) var streamingSummaryMarkdown: String = ""
    public private(set) var activeCalendarEventID: String?

    private let capture: MeetingAudioCaptureProtocol
    private let aiService: MeetingAIService
    private let localFallbackProvider: TranscriptionProvider?
    private let localSegmentProvider: LocalMeetingSegmentProvider?
    private let localSpeakerDiarizer: LocalSpeakerDiarizer?
    private let audioExporter: MeetingAudioExporting
    private let maxSinglePassWindowSeconds: TimeInterval
    private let apiKeyReader: APIKeyReader
    private let settingsProvider: @MainActor () -> AppSettings
    private let store: MeetingStorage
    private let askModelID: String

    private var activeMeetingID: UUID?

    public init(
        capture: MeetingAudioCaptureProtocol,
        aiService: MeetingAIService,
        localFallbackProvider: TranscriptionProvider? = nil,
        localSegmentProvider: LocalMeetingSegmentProvider? = nil,
        localSpeakerDiarizer: LocalSpeakerDiarizer? = nil,
        audioExporter: MeetingAudioExporting = AVFoundationMeetingAudioExporter(),
        maxSinglePassWindowSeconds: TimeInterval = 2700,
        apiKeyReader: APIKeyReader,
        settingsProvider: @escaping @MainActor () -> AppSettings,
        store: MeetingStorage,
        askModelID: String = "gemini-3.8-flash"
    ) {
        self.capture = capture
        self.aiService = aiService
        self.localFallbackProvider = localFallbackProvider
        self.localSegmentProvider = localSegmentProvider
        self.localSpeakerDiarizer = localSpeakerDiarizer
        self.audioExporter = audioExporter
        self.maxSinglePassWindowSeconds = max(60, maxSinglePassWindowSeconds)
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
        do {
            let (summary, modelID) = try await generateSummaryStreaming(
                for: record,
                template: resolvedTemplate,
                settings: currentSettings,
                apiKey: apiKey
            )
            record.summaryTemplate = resolvedTemplate
            record.summaryMarkdown = summary
            record.summaryModelID = modelID
            record.status = .completed
            saveRecord(record)
            state = .idle
        } catch {
            markFailed(meetingID: meetingID, message: error.localizedDescription)
        }
    }

    private func generateSummaryStreaming(
        for record: MeetingRecord,
        template: MeetingSummaryTemplate,
        settings: AppSettings,
        apiKey: String
    ) async throws -> (summary: String, modelID: String) {
        let resolvedSummaryModelID = settings.resolvedMeetingSummaryModelID
        let contextHint = Self.contextHint(for: record, settings: settings)
        let meetingID = record.id

        state = .processing(meetingID: meetingID, stage: .summarizing)
        streamingSummaryMeetingID = meetingID
        streamingSummaryMarkdown = ""
        defer {
            streamingSummaryMeetingID = nil
            streamingSummaryMarkdown = ""
        }

        let summary = try await aiService.summarizeMeetingStreaming(
            title: record.title,
            transcript: record.transcript,
            template: template,
            context: contextHint,
            modelID: resolvedSummaryModelID,
            apiKey: apiKey
        ) { [weak self] delta in
            await MainActor.run {
                guard let self, self.streamingSummaryMeetingID == meetingID else { return }
                self.streamingSummaryMarkdown.append(delta)
            }
        }
        return (summary, resolvedSummaryModelID)
    }

    private func archiveCompletedAudioIfNeeded(for record: inout MeetingRecord, settings: AppSettings) {
        guard settings.compressMeetingAudioAfterTranscription,
              record.archivedAudioFileName == nil,
              !record.chunks.isEmpty else {
            return
        }

        let audioDir = store.audioDirectory(for: record.id)
        let fm = FileManager.default
        let mixedWAVs = record.chunks
            .map { audioDir.appendingPathComponent($0.fileName) }
            .filter { fm.fileExists(atPath: $0.path) }
        guard !mixedWAVs.isEmpty else { return }

        guard let exported = try? audioExporter.exportTrack(
            wavFiles: mixedWAVs,
            outputDirectory: audioDir,
            baseName: "meeting"
        ), exported.mimeType == "audio/mp4" else {
            return
        }

        guard let attrs = try? fm.attributesOfItem(atPath: exported.url.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value,
              size > 0 else {
            return
        }

        record.archivedAudioFileName = exported.url.lastPathComponent
        var filesToRemove = Set<URL>()
        for chunk in record.chunks {
            filesToRemove.insert(audioDir.appendingPathComponent(chunk.fileName))
            if let micName = chunk.micFileName {
                filesToRemove.insert(audioDir.appendingPathComponent(micName))
            }
            if let sysName = chunk.systemFileName {
                filesToRemove.insert(audioDir.appendingPathComponent(sysName))
            }
        }
        for fileURL in filesToRemove where fileURL != exported.url {
            try? fm.removeItem(at: fileURL)
        }
    }

    public func totalAudioStorageBytes() -> Int64 {
        var total: Int64 = 0
        for meeting in meetings {
            total += Self.directoryByteSize(store.audioDirectory(for: meeting.id))
        }
        return total
    }

    @discardableResult
    public func cleanupExpiredAudio(
        retentionDays: Int? = nil,
        now: Date = Date()
    ) -> (cleanedMeetings: Int, freedBytes: Int64) {
        let days = retentionDays ?? settingsProvider().meetingAudioRetentionDays
        guard days > 0 else { return (0, 0) }
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        let fm = FileManager.default

        var cleanedCount = 0
        var freedBytes: Int64 = 0

        for var record in meetings {
            guard record.status == .completed,
                  record.createdAt < cutoff else {
                continue
            }
            let dir = store.audioDirectory(for: record.id)
            guard fm.fileExists(atPath: dir.path) else { continue }
            let size = Self.directoryByteSize(dir)
            try? fm.removeItem(at: dir)
            record.archivedAudioFileName = nil
            record.chunks = []
            saveRecord(record)
            cleanedCount += 1
            freedBytes += size
        }

        return (cleanedCount, freedBytes)
    }

    private static func directoryByteSize(_ directory: URL) -> Int64 {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path),
              let enumerator = fm.enumerator(
                  at: directory,
                  includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize else {
                continue
            }
            total += Int64(size)
        }
        return total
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

    public func renameSpeaker(meetingID: UUID, speakerKey: String, newName: String) {
        let key = speakerKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, var record = meetings.first(where: { $0.id == meetingID }) else { return }

        let oldDisplay = record.displayName(forSpeakerKey: key)
        let trimmedNew = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedNew.isEmpty || trimmedNew == key {
            record.speakerNames.removeValue(forKey: key)
        } else {
            record.speakerNames[key] = trimmedNew
        }

        if !record.transcriptSegments.isEmpty {
            record.transcript = MeetingTranscriptFormatter.render(
                segments: record.transcriptSegments,
                speakerNames: record.speakerNames
            )
        } else {
            let newDisplay = record.displayName(forSpeakerKey: key)
            record.transcript = MeetingTranscriptFormatter.renameSpeakerInPlainTranscript(
                record.transcript,
                from: oldDisplay,
                to: newDisplay
            )
        }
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

        let hasDualTracks = record.captureSystemAudio && record.chunks.allSatisfy(\.hasSeparateTracks)
        if hasDualTracks {
            await processDualTrackRecord(record, settings: currentSettings, apiKey: apiKey, audioDir: audioDir)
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
        archiveCompletedAudioIfNeeded(for: &record, settings: currentSettings)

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

        do {
            let (summary, modelID) = try await generateSummaryStreaming(
                for: record,
                template: record.summaryTemplate,
                settings: currentSettings,
                apiKey: apiKey
            )
            record.summaryMarkdown = summary
            record.summaryModelID = modelID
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

    private func processDualTrackRecord(
        _ initialRecord: MeetingRecord,
        settings: AppSettings,
        apiKey: String,
        audioDir: URL
    ) async {
        var record = initialRecord
        state = .processing(meetingID: record.id, stage: .preparingAudio)

        let micWAVs = record.chunks.compactMap { chunk in
            chunk.micFileName.map { audioDir.appendingPathComponent($0) }
        }
        let sysWAVs = record.chunks.compactMap { chunk in
            chunk.systemFileName.map { audioDir.appendingPathComponent($0) }
        }

        let micEnergy = AudioTrackAnalyzer.analyzeWAVFiles(micWAVs)
        let sysEnergy = AudioTrackAnalyzer.analyzeWAVFiles(sysWAVs)
        let micHasSpeech = micEnergy.hasSpeech()
        let sysHasSpeech = sysEnergy.hasSpeech()

        guard micHasSpeech || sysHasSpeech else {
            record.transcriptSegments = []
            record.transcript = ""
            record.summaryMarkdown = ""
            record.status = .completed
            saveRecord(record)
            state = .idle
            return
        }

        let windows = Self.partitionChunksIntoWindows(record.chunks, maxWindowSeconds: maxSinglePassWindowSeconds)
        let extraVocabulary = Self.extraVocabulary(for: record, settings: settings)
        let combinedVocabulary = AppSettings.normalizeVocabulary(settings.normalizedVocabulary + extraVocabulary)
        let remoteAttendees = settings.injectCalendarContextIntoAI
            ? record.attendees.filter { !$0.isSelf }.map(\.preferredName).filter { !$0.isEmpty }
            : []
        let expectedRemoteCount = remoteAttendees.isEmpty ? nil : remoteAttendees.count

        let service = self.aiService
        let exporter = self.audioExporter
        let segProvider = self.localSegmentProvider
        let fallbackProvider = self.localFallbackProvider
        let diarizer = self.localSpeakerDiarizer
        let meetingID = record.id
        let chunks = record.chunks
        let dualTrackModelID = settings.resolvedDualTrackMeetingModelID
        let localVariantID = settings.localModelPreset.variantID

        let routed: RoutedOutcome<(mic: [MeetingTranscriptSegment], system: [MeetingTranscriptSegment], modelID: String)>
        do {
            routed = try await EngineFallbackRouter.route(
                mode: settings.meetingEngineMode,
                apiKey: apiKey,
                runGemini: { [weak self] key in
                    let exportDir = FileManager.default.temporaryDirectory
                        .appendingPathComponent("gispr-export-\(meetingID.uuidString)-\(UUID().uuidString)", isDirectory: true)
                    defer { try? FileManager.default.removeItem(at: exportDir) }

                    var allMicSegments: [MeetingTranscriptSegment] = []
                    var allSysSegments: [MeetingTranscriptSegment] = []

                    for (windowIndex, window) in windows.enumerated() {
                        let windowStartOffset = window.first?.startOffsetSeconds ?? 0
                        let windowDuration = window.reduce(0) { $0 + $1.durationSeconds }
                        let windowMicWAVs = window.compactMap { $0.micFileName.map { audioDir.appendingPathComponent($0) } }
                        let windowSysWAVs = window.compactMap { $0.systemFileName.map { audioDir.appendingPathComponent($0) } }
                        let runMic = micHasSpeech && AudioTrackAnalyzer.analyzeWAVFiles(windowMicWAVs).hasSpeech()
                        let runSys = sysHasSpeech && AudioTrackAnalyzer.analyzeWAVFiles(windowSysWAVs).hasSpeech()

                        if runMic && runSys {
                            await MainActor.run { [weak self] in
                                self?.state = .processing(meetingID: meetingID, stage: .transcribingTrack(label: "Both"))
                            }
                            async let micTask = Self.transcribeGeminiTrack(
                                wavs: windowMicWAVs,
                                exportDir: exportDir,
                                baseName: "window-\(windowIndex)-mic",
                                windowStartOffset: windowStartOffset,
                                windowDuration: windowDuration,
                                role: .microphone,
                                vocabulary: combinedVocabulary,
                                expectedRemoteCount: nil,
                                remoteAttendees: [],
                                modelID: dualTrackModelID,
                                apiKey: key,
                                exporter: exporter,
                                service: service
                            )
                            async let sysTask = Self.transcribeGeminiTrack(
                                wavs: windowSysWAVs,
                                exportDir: exportDir,
                                baseName: "window-\(windowIndex)-sys",
                                windowStartOffset: windowStartOffset,
                                windowDuration: windowDuration,
                                role: .systemAudio,
                                vocabulary: combinedVocabulary,
                                expectedRemoteCount: expectedRemoteCount,
                                remoteAttendees: remoteAttendees,
                                modelID: dualTrackModelID,
                                apiKey: key,
                                exporter: exporter,
                                service: service
                            )
                            let (micWindowSegs, sysWindowSegs) = try await (micTask, sysTask)
                            allMicSegments.append(contentsOf: micWindowSegs)
                            allSysSegments.append(contentsOf: sysWindowSegs)
                        } else if runMic {
                            await MainActor.run { [weak self] in
                                self?.state = .processing(meetingID: meetingID, stage: .transcribingTrack(label: "Me"))
                            }
                            let micWindowSegs = try await Self.transcribeGeminiTrack(
                                wavs: windowMicWAVs,
                                exportDir: exportDir,
                                baseName: "window-\(windowIndex)-mic",
                                windowStartOffset: windowStartOffset,
                                windowDuration: windowDuration,
                                role: .microphone,
                                vocabulary: combinedVocabulary,
                                expectedRemoteCount: nil,
                                remoteAttendees: [],
                                modelID: dualTrackModelID,
                                apiKey: key,
                                exporter: exporter,
                                service: service
                            )
                            allMicSegments.append(contentsOf: micWindowSegs)
                        } else if runSys {
                            await MainActor.run { [weak self] in
                                self?.state = .processing(meetingID: meetingID, stage: .transcribingTrack(label: "Others"))
                            }
                            let sysWindowSegs = try await Self.transcribeGeminiTrack(
                                wavs: windowSysWAVs,
                                exportDir: exportDir,
                                baseName: "window-\(windowIndex)-sys",
                                windowStartOffset: windowStartOffset,
                                windowDuration: windowDuration,
                                role: .systemAudio,
                                vocabulary: combinedVocabulary,
                                expectedRemoteCount: expectedRemoteCount,
                                remoteAttendees: remoteAttendees,
                                modelID: dualTrackModelID,
                                apiKey: key,
                                exporter: exporter,
                                service: service
                            )
                            allSysSegments.append(contentsOf: sysWindowSegs)
                        }
                    }

                    return (mic: allMicSegments, system: allSysSegments, modelID: dualTrackModelID)
                },
                runLocal: { [weak self] in
                    guard segProvider != nil || fallbackProvider != nil else {
                        throw TranscriptionError.localModelNotReady("Local model provider unavailable.")
                    }

                    let localWorkDir = FileManager.default.temporaryDirectory
                        .appendingPathComponent("gispr-local-\(meetingID.uuidString)-\(UUID().uuidString)", isDirectory: true)
                    defer { try? FileManager.default.removeItem(at: localWorkDir) }

                    var allMicSegments: [MeetingTranscriptSegment] = []
                    var allSysSegments: [MeetingTranscriptSegment] = []

                    if micHasSpeech {
                        await MainActor.run { [weak self] in
                            self?.state = .processing(meetingID: meetingID, stage: .transcribingTrack(label: "Me"))
                        }
                        let compactedMic = try SilenceCompactor.compactWAVFiles(
                            micWAVs,
                            outputDirectory: localWorkDir,
                            baseName: "mic"
                        )
                        let rawMicPieces: [TimedTranscriptPiece]
                        if compactedMic.didCompact, let singleURL = compactedMic.wavFiles.first {
                            let compactedDur = compactedMic.timeMap?.compactedDurationSeconds ?? 0
                            let pieces = try await Self.transcribeLocalTrackChunk(
                                url: singleURL,
                                duration: compactedDur,
                                variant: localVariantID,
                                vocabulary: combinedVocabulary,
                                segmentProvider: segProvider,
                                fallbackProvider: fallbackProvider
                            )
                            rawMicPieces = SilenceCompactor.remapPieces(pieces, using: compactedMic.timeMap)
                        } else {
                            var collected: [TimedTranscriptPiece] = []
                            for chunk in chunks {
                                guard let micName = chunk.micFileName else { continue }
                                let url = audioDir.appendingPathComponent(micName)
                                guard AudioTrackAnalyzer.analyzeWAVFiles([url]).hasSpeech() else { continue }
                                let pieces = try await Self.transcribeLocalTrackChunk(
                                    url: url,
                                    duration: chunk.durationSeconds,
                                    variant: localVariantID,
                                    vocabulary: combinedVocabulary,
                                    segmentProvider: segProvider,
                                    fallbackProvider: fallbackProvider
                                )
                                for piece in pieces {
                                    collected.append(
                                        TimedTranscriptPiece(
                                            startSeconds: chunk.startOffsetSeconds + piece.startSeconds,
                                            endSeconds: chunk.startOffsetSeconds + piece.endSeconds,
                                            text: piece.text
                                        )
                                    )
                                }
                            }
                            rawMicPieces = collected
                        }

                        for piece in rawMicPieces {
                            allMicSegments.append(
                                MeetingTranscriptSegment(
                                    startSeconds: piece.startSeconds,
                                    endSeconds: piece.endSeconds,
                                    speakerKey: "Me",
                                    source: .me,
                                    text: piece.text
                                )
                            )
                        }
                    }

                    if sysHasSpeech {
                        await MainActor.run { [weak self] in
                            self?.state = .processing(meetingID: meetingID, stage: .transcribingTrack(label: "Others"))
                        }
                        let compactedSys = try SilenceCompactor.compactWAVFiles(
                            sysWAVs,
                            outputDirectory: localWorkDir,
                            baseName: "sys"
                        )
                        let sysPiecesOnTimeline: [TimedTranscriptPiece]
                        if compactedSys.didCompact, let singleURL = compactedSys.wavFiles.first {
                            let compactedDur = compactedSys.timeMap?.compactedDurationSeconds ?? 0
                            sysPiecesOnTimeline = try await Self.transcribeLocalTrackChunk(
                                url: singleURL,
                                duration: compactedDur,
                                variant: localVariantID,
                                vocabulary: combinedVocabulary,
                                segmentProvider: segProvider,
                                fallbackProvider: fallbackProvider
                            )
                        } else {
                            var collected: [TimedTranscriptPiece] = []
                            for chunk in chunks {
                                guard let sysName = chunk.systemFileName else { continue }
                                let url = audioDir.appendingPathComponent(sysName)
                                guard AudioTrackAnalyzer.analyzeWAVFiles([url]).hasSpeech() else { continue }
                                let pieces = try await Self.transcribeLocalTrackChunk(
                                    url: url,
                                    duration: chunk.durationSeconds,
                                    variant: localVariantID,
                                    vocabulary: combinedVocabulary,
                                    segmentProvider: segProvider,
                                    fallbackProvider: fallbackProvider
                                )
                                for piece in pieces {
                                    collected.append(
                                        TimedTranscriptPiece(
                                            startSeconds: chunk.startOffsetSeconds + piece.startSeconds,
                                            endSeconds: chunk.startOffsetSeconds + piece.endSeconds,
                                            text: piece.text
                                        )
                                    )
                                }
                            }
                            sysPiecesOnTimeline = collected
                        }

                        var diarizationSpans: [DiarizationSpan] = []
                        if let diarizer, !sysPiecesOnTimeline.isEmpty {
                            await MainActor.run { [weak self] in
                                self?.state = .processing(meetingID: meetingID, stage: .transcribingTrack(label: "Diarizing"))
                            }
                            diarizationSpans = (try? await diarizer.diarize(
                                wavURLs: compactedSys.wavFiles,
                                expectedSpeakerCount: nil
                            )) ?? []
                        }

                        let assigned = TranscriptMerger.assignSpeakers(
                            to: sysPiecesOnTimeline,
                            diarizationSpans: diarizationSpans,
                            fallbackSpeaker: "Others"
                        )
                        allSysSegments = SilenceCompactor.remapSegments(assigned, using: compactedSys.timeMap)
                    }

                    return (mic: allMicSegments, system: allSysSegments, modelID: localVariantID)
                }
            )
        } catch {
            markFailed(meetingID: record.id, message: error.localizedDescription)
            return
        }

        let mergedSegments = TranscriptMerger.merge(
            micSegments: routed.value.mic,
            systemSegments: routed.value.system,
            micEnergy: micEnergy,
            systemEnergy: sysEnergy
        )
        let fullTranscript = MeetingTranscriptFormatter.render(
            segments: mergedSegments,
            speakerNames: record.speakerNames
        )

        record.transcriptSegments = mergedSegments
        record.transcript = fullTranscript
        record.transcriptModelID = routed.value.modelID
        archiveCompletedAudioIfNeeded(for: &record, settings: settings)

        guard !fullTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            record.summaryMarkdown = ""
            record.status = .completed
            saveRecord(record)
            state = .idle
            return
        }

        if settings.meetingEngineMode == .localOnly || apiKey.isEmpty {
            if settings.meetingEngineMode == .localOnly {
                record.summaryMarkdown = "Meetings engine is set to Local. Switch Meetings to Gemini or Auto (or click Regenerate with a Gemini API key) to generate structured notes."
            } else if routed.backend == .local || apiKey.isEmpty {
                record.summaryMarkdown = "Add a Gemini API key in Settings to generate structured meeting notes."
            }
            record.status = .completed
            saveRecord(record)
            state = .idle
            return
        }

        do {
            let (summary, modelID) = try await generateSummaryStreaming(
                for: record,
                template: record.summaryTemplate,
                settings: settings,
                apiKey: apiKey
            )
            record.summaryMarkdown = summary
            record.summaryModelID = modelID
            record.status = .completed
            saveRecord(record)
            state = .idle
        } catch {
            record.status = .failed("Summary failed (transcript saved): \(error.localizedDescription)")
            saveRecord(record)
            state = .failed(meetingID: record.id, message: "Summary failed (transcript saved): \(error.localizedDescription)")
        }
    }

    private static func transcribeGeminiTrack(
        wavs: [URL],
        exportDir: URL,
        baseName: String,
        windowStartOffset: TimeInterval,
        windowDuration: TimeInterval,
        role: MeetingAudioTrackRole,
        vocabulary: [String],
        expectedRemoteCount: Int?,
        remoteAttendees: [String],
        modelID: String,
        apiKey: String,
        exporter: MeetingAudioExporting,
        service: MeetingAIService
    ) async throws -> [MeetingTranscriptSegment] {
        let compacted = try SilenceCompactor.compactWAVFiles(
            wavs,
            outputDirectory: exportDir,
            baseName: baseName
        )
        let exported = try exporter.exportTrack(
            wavFiles: compacted.wavFiles,
            outputDirectory: exportDir,
            baseName: baseName
        )
        let hint = MeetingTrackTranscriptionHint(
            role: role,
            customVocabulary: vocabulary,
            expectedRemoteParticipantCount: expectedRemoteCount,
            attendeeNames: remoteAttendees,
            trackDurationSeconds: compacted.timeMap?.compactedDurationSeconds ?? windowDuration
        )
        do {
            let segments = try await service.transcribeTrackSegments(
                fileURL: exported.url,
                mimeType: exported.mimeType,
                modelID: modelID,
                hint: hint,
                apiKey: apiKey
            )
            let remapped = SilenceCompactor.remapSegments(segments, using: compacted.timeMap)
            return offsetSegments(remapped, by: windowStartOffset)
        } catch TranscriptionError.emptyTranscript {
            return []
        }
    }

    private static func transcribeLocalTrackChunk(
        url: URL,
        duration: TimeInterval,
        variant: String,
        vocabulary: [String],
        segmentProvider: LocalMeetingSegmentProvider?,
        fallbackProvider: TranscriptionProvider?
    ) async throws -> [TimedTranscriptPiece] {
        do {
            if let segmentProvider {
                return try await segmentProvider.transcribeSegments(
                    wavURL: url,
                    variant: variant,
                    customVocabulary: vocabulary
                )
            }
            guard let fallbackProvider else {
                throw TranscriptionError.localModelNotReady("Local model provider unavailable.")
            }
            let clip = AudioClip(wavData: try Data(contentsOf: url), durationSeconds: duration)
            let request = TranscriptionRequest(
                audio: clip,
                modelID: variant,
                usesDedicatedTranscribeConfig: false,
                customVocabulary: vocabulary,
                engineMode: .localOnly,
                localModelVariant: variant
            )
            let result = try await fallbackProvider.transcribe(request, apiKey: "")
            let cleaned = TextPostProcessor.clean(result.text)
            guard !cleaned.isEmpty else { return [] }
            return [TimedTranscriptPiece(startSeconds: 0, endSeconds: duration, text: cleaned)]
        } catch TranscriptionError.emptyTranscript {
            return []
        }
    }

    private static func partitionChunksIntoWindows(
        _ chunks: [MeetingChunk],
        maxWindowSeconds: TimeInterval
    ) -> [[MeetingChunk]] {
        guard !chunks.isEmpty else { return [] }
        var windows: [[MeetingChunk]] = []
        var current: [MeetingChunk] = []
        var currentDuration: TimeInterval = 0

        for chunk in chunks {
            if !current.isEmpty && currentDuration + chunk.durationSeconds > maxWindowSeconds {
                windows.append(current)
                current = [chunk]
                currentDuration = chunk.durationSeconds
            } else {
                current.append(chunk)
                currentDuration += chunk.durationSeconds
            }
        }
        if !current.isEmpty {
            windows.append(current)
        }
        return windows
    }

    private static func offsetSegments(
        _ segments: [MeetingTranscriptSegment],
        by offset: TimeInterval
    ) -> [MeetingTranscriptSegment] {
        guard offset > 0 else { return segments }
        return segments.map { seg in
            var copy = seg
            copy.startSeconds += offset
            copy.endSeconds += offset
            return copy
        }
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

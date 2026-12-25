import Foundation
import os
import Testing
@testable import GisprCore

private final class DualRequestLog: Sendable {
    private let lock = OSAllocatedUnfairLock<[URLRequest]>(initialState: [])

    func append(_ request: URLRequest) {
        lock.withLock { $0.append(request) }
    }

    var all: [URLRequest] {
        lock.withLock { $0 }
    }
}

struct DualTrackTranscriptTests {
    @Test func audioTrackAnalyzerDetectsSpeechVsSilence() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-energy-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let silentURL = dir.appendingPathComponent("silent.wav")
        try WAVEncoder.encodePCM16Mono(samples: Array(repeating: 0, count: 16_000), sampleRate: 16_000).write(to: silentURL)

        let loudSamples = (0..<16_000).map { idx -> Int16 in
            Int16(sin(Double(idx) * 0.1) * 12_000)
        }
        let loudURL = dir.appendingPathComponent("loud.wav")
        try WAVEncoder.encodePCM16Mono(samples: loudSamples, sampleRate: 16_000).write(to: loudURL)

        let silentProfile = AudioTrackAnalyzer.analyzeWAVFiles([silentURL])
        let loudProfile = AudioTrackAnalyzer.analyzeWAVFiles([loudURL])

        #expect(!silentProfile.hasSpeech())
        #expect(silentProfile.activeSpeechDurationSeconds == 0)
        #expect(loudProfile.hasSpeech())
        #expect(loudProfile.averageRMS(from: 0, to: 1) > 0.1)
    }

    @Test func avFoundationExporterProducesValidAACFileFromMultipleWAVChunks() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-export-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let tone = (0..<16_000).map { Int16(sin(Double($0) * 0.12) * 8_000) }
        let chunk0 = dir.appendingPathComponent("chunk-000.wav")
        let chunk1 = dir.appendingPathComponent("chunk-001.wav")
        try WAVEncoder.encodePCM16Mono(samples: tone, sampleRate: 16_000).write(to: chunk0)
        try WAVEncoder.encodePCM16Mono(samples: tone, sampleRate: 16_000).write(to: chunk1)

        let exporter = AVFoundationMeetingAudioExporter()
        let exported = try exporter.exportTrack(
            wavFiles: [chunk0, chunk1],
            outputDirectory: dir,
            baseName: "meeting-sys"
        )

        #expect(exported.mimeType == "audio/mp4")
        #expect(exported.url.pathExtension == "m4a")
        let data = try Data(contentsOf: exported.url)
        #expect(data.count > 1000)
    }

    @Test func transcriptMergerInterleavesDeduplicatesBleedAndCoalesces() {
        let micSegments = [
            MeetingTranscriptSegment(startSeconds: 0, endSeconds: 2, speakerKey: "Me", source: .me, text: "Let's start the sprint review."),
            // Acoustic bleed matching Speaker 1 in English
            MeetingTranscriptSegment(startSeconds: 3.2, endSeconds: 6.0, speakerKey: "Me", source: .me, text: "Sounds good, let's check the metrics first."),
            // Acoustic bleed matching Speaker 2 in Chinese
            MeetingTranscriptSegment(startSeconds: 10.1, endSeconds: 12.2, speakerKey: "Me", source: .me, text: "这周的发布进展很顺利。"),
            // Genuine user follow-up right after Speaker 2
            MeetingTranscriptSegment(startSeconds: 15.0, endSeconds: 16.5, speakerKey: "Me", source: .me, text: "Got it."),
            MeetingTranscriptSegment(startSeconds: 17.0, endSeconds: 19.0, speakerKey: "Me", source: .me, text: "I'll update the release notes."),
        ]
        let sysSegments = [
            MeetingTranscriptSegment(startSeconds: 3.0, endSeconds: 6.0, speakerKey: "Speaker 1", source: .remote, text: "Sounds good, let's check the metrics first"),
            MeetingTranscriptSegment(startSeconds: 10.0, endSeconds: 12.0, speakerKey: "Speaker 2", source: .remote, text: "这周的发布进展很顺利"),
        ]

        // System louder than mic during bleed windows (3s..6s, 10s..12s), mic louder at 0s and 15s+
        var micWindows = Array(repeating: Float(0.02), count: 80)
        var sysWindows = Array(repeating: Float(0.10), count: 80)
        for i in 0..<8 { micWindows[i] = 0.20; sysWindows[i] = 0.00 }
        for i in 60..<80 { micWindows[i] = 0.20; sysWindows[i] = 0.00 }

        let merged = TranscriptMerger.merge(
            micSegments: micSegments,
            systemSegments: sysSegments,
            micEnergy: AudioTrackEnergyProfile(windowDurationSeconds: 0.25, rmsWindows: micWindows),
            systemEnergy: AudioTrackEnergyProfile(windowDurationSeconds: 0.25, rmsWindows: sysWindows)
        )

        #expect(merged.count == 4)
        #expect(merged[0].speakerKey == "Me")
        #expect(merged[1].speakerKey == "Speaker 1")
        #expect(merged[2].speakerKey == "Speaker 2")
        #expect(merged[3].speakerKey == "Me")
        #expect(merged[3].text == "Got it. I'll update the release notes.")
    }

    @Test func transcriptMergerKeepsGenuineMicSpeechWhenMicDominatesSystem() {
        let micSegments = [
            MeetingTranscriptSegment(startSeconds: 2.0, endSeconds: 4.0, speakerKey: "Me", source: .me, text: "Okay agreed"),
        ]
        let sysSegments = [
            MeetingTranscriptSegment(startSeconds: 2.0, endSeconds: 4.0, speakerKey: "Speaker 1", source: .remote, text: "Okay agreed"),
        ]
        let micEnergy = AudioTrackEnergyProfile(windowDurationSeconds: 0.25, rmsWindows: Array(repeating: 0.25, count: 20))
        let sysEnergy = AudioTrackEnergyProfile(windowDurationSeconds: 0.25, rmsWindows: Array(repeating: 0.05, count: 20))

        let merged = TranscriptMerger.merge(
            micSegments: micSegments,
            systemSegments: sysSegments,
            micEnergy: micEnergy,
            systemEnergy: sysEnergy
        )
        #expect(merged.count == 2)
        #expect(merged[0].speakerKey == "Me")
        #expect(merged[1].speakerKey == "Speaker 1")
    }

    @Test func geminiServiceTranscribesStructuredDualTrackSegmentsAndRoutesTranscribeSmart() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-gemini-dt-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let audioURL = dir.appendingPathComponent("sys.m4a")
        try Data(repeating: 1, count: 200).write(to: audioURL)

        let log = DualRequestLog()
        let service = GeminiMeetingService(
            transport: { request in
                log.append(request)
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                let fencedJSON = """
                ```json
                {
                  "segments": [
                    {"startSeconds": 0.5, "endSeconds": 3.0, "speaker": "Speaker 1", "text": "Let's check latency."},
                    {"startSeconds": "00:05", "endSeconds": "00:09", "speaker": "Speaker 2", "text": "CPU looks fine."},
                    {"startSeconds": 10.0, "endSeconds": 11.0, "speaker": "Me", "text": "Mislabelled remote voice."}
                  ]
                }
                ```
                """
                let data = try JSONSerialization.data(withJSONObject: [
                    "candidates": [["content": ["parts": [["text": fencedJSON]]]]],
                ])
                return (data, response)
            },
            inlineByteThreshold: 4096
        )

        let segments = try await service.transcribeTrackSegments(
            fileURL: audioURL,
            mimeType: "audio/mp4",
            modelID: "gemini-transcribe-1",
            hint: MeetingTrackTranscriptionHint(
                role: .systemAudio,
                customVocabulary: ["Gispr"],
                expectedRemoteParticipantCount: 2,
                attendeeNames: ["Maya Lin", "Alex Chen"],
                trackDurationSeconds: 60
            ),
            apiKey: "test-key"
        )

        #expect(log.all[0].url?.absoluteString.contains("/models/gemini-3.8-flash:generateContent") == true)
        let bodyJSON = try JSONSerialization.jsonObject(with: try #require(log.all[0].httpBody)) as? [String: Any]
        let contents = bodyJSON?["contents"] as? [[String: Any]]
        let parts = contents?.first?["parts"] as? [[String: Any]]
        let inlineData = parts?.first?["inlineData"] as? [String: Any]
        let genConfig = bodyJSON?["generationConfig"] as? [String: Any]
        let bodyText = String(data: log.all[0].httpBody ?? Data(), encoding: .utf8) ?? ""
        #expect(inlineData?["mimeType"] as? String == "audio/mp4")
        #expect(genConfig?["responseMimeType"] as? String == "application/json")
        #expect(bodyText.contains("Expected remote participants: approximately 2."))
        #expect(bodyText.contains("Maya Lin"))

        #expect(segments.count == 3)
        #expect(segments[0].speakerKey == "Speaker 1")
        #expect(segments[0].source == .remote)
        #expect(segments[1].startSeconds == 5)
        #expect(segments[1].endSeconds == 9)
        #expect(segments[1].speakerKey == "Speaker 2")
        #expect(segments[2].speakerKey == "Speaker 1")
        #expect(segments[2].source == .remote)
    }

    @Test func legacyMeetingChunkAndRecordDecodeCleanly() throws {
        let legacyJSON = """
        {
          "id": "33333333-3333-3333-3333-333333333333",
          "title": "Legacy Dual Check",
          "createdAt": "2026-12-20T01:00:00Z",
          "durationSeconds": 60,
          "captureSystemAudio": true,
          "chunks": [{"index": 0, "fileName": "chunk-000.wav", "startOffsetSeconds": 0, "durationSeconds": 60}],
          "transcript": "Speaker 1: Hello",
          "summaryMarkdown": "",
          "transcriptModelID": "gemini-transcribe-1",
          "summaryModelID": "",
          "status": { "completed": {} }
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(MeetingRecord.self, from: Data(legacyJSON.utf8))
        #expect(decoded.chunks[0].hasSeparateTracks == false)
        #expect(decoded.transcriptSegments.isEmpty)
        #expect(decoded.speakerNames.isEmpty)
    }

    @Test func silenceCompactorSkipsDenseSpeechAndCompactsLongSilenceWithBoundarySafety() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-compact-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // Dense speech -> no compaction
        let denseProfile = AudioTrackEnergyProfile(
            windowDurationSeconds: 0.25,
            rmsWindows: Array(repeating: Float(0.2), count: 80)
        )
        #expect(SilenceCompactor.buildTimeMap(from: denseProfile) == nil)

        // 20s track: speech at 0..2s, silence at 2..12s (10s gap), speech at 12..14s, silence at 14..20s
        let sampleRate = 16_000
        var samples = Array(repeating: Int16(0), count: 20 * sampleRate)
        for idx in 0..<(2 * sampleRate) {
            samples[idx] = Int16(sin(Double(idx) * 0.1) * 10_000)
        }
        for idx in (12 * sampleRate)..<(14 * sampleRate) {
            samples[idx] = Int16(sin(Double(idx) * 0.1) * 10_000)
        }
        let wavURL = dir.appendingPathComponent("mic.wav")
        try WAVEncoder.encodePCM16Mono(samples: samples, sampleRate: sampleRate).write(to: wavURL)

        let compacted = try SilenceCompactor.compactWAVFiles(
            [wavURL],
            outputDirectory: dir,
            baseName: "mic"
        )
        #expect(compacted.didCompact)
        let timeMap = try #require(compacted.timeMap)
        #expect(timeMap.spans.count == 2)
        // Span 0: 0.0 -> 2.5 (with 0.5s trailing pad), Span 1: 11.5 -> 14.5 (with 0.5s both pads)
        #expect(abs(timeMap.compactedDurationSeconds - 5.5) < 0.01)

        let outData = try Data(contentsOf: compacted.wavFiles[0])
        let origData = try Data(contentsOf: wavURL)
        #expect(outData.count < origData.count)
        let outSamples = WAVEncoder.decodePCM16MonoToFloats(outData)
        #expect(abs(Double(outSamples.count) / Double(sampleRate) - 5.5) < 0.05)

        // Verify range mostly in span 0 (1.5..2.8 across cut at 2.5) stays clamped inside span 0 (1.5..2.5)
        let boundarySpan0 = timeMap.mapRange(start: 1.5, end: 2.8)
        #expect(abs(boundarySpan0.start - 1.5) < 0.01)
        #expect(abs(boundarySpan0.end - 2.5) < 0.01)

        // Verify range mostly in span 1 (2.0..3.5 across cut at 2.5) stays clamped inside span 1 (11.5..12.5)
        let boundarySpan1 = timeMap.mapRange(start: 2.0, end: 3.5)
        #expect(abs(boundarySpan1.start - 11.5) < 0.01)
        #expect(abs(boundarySpan1.end - 12.5) < 0.01)

        // Segment strictly inside span 1 (3.0..5.0 compacted -> 12.0..14.0 original)
        let span1Mapped = timeMap.mapRange(start: 3.0, end: 5.0)
        #expect(abs(span1Mapped.start - 12.0) < 0.01)
        #expect(abs(span1Mapped.end - 14.0) < 0.01)
    }

    @Test func assignSpeakersMapsClusterIDsSequentiallyWithFallback() {
        let pieces = [
            TimedTranscriptPiece(startSeconds: 0.0, endSeconds: 2.0, text: "First voice."),
            TimedTranscriptPiece(startSeconds: 2.5, endSeconds: 4.5, text: "Second voice."),
            TimedTranscriptPiece(startSeconds: 5.0, endSeconds: 6.0, text: "Nearest neighbor."),
            TimedTranscriptPiece(startSeconds: 8.0, endSeconds: 10.0, text: "Third voice."),
            TimedTranscriptPiece(startSeconds: 10.5, endSeconds: 12.0, text: "First voice again."),
        ]
        let spans = [
            DiarizationSpan(startSeconds: 0.0, endSeconds: 2.2, speakerIndex: 5),
            DiarizationSpan(startSeconds: 2.4, endSeconds: 4.2, speakerIndex: 2),
            DiarizationSpan(startSeconds: 7.9, endSeconds: 10.1, speakerIndex: 9),
            DiarizationSpan(startSeconds: 10.4, endSeconds: 12.2, speakerIndex: 5),
        ]

        let assigned = TranscriptMerger.assignSpeakers(to: pieces, diarizationSpans: spans)
        #expect(assigned.map(\.speakerKey) == ["Speaker 1", "Speaker 2", "Speaker 2", "Speaker 3", "Speaker 1"])

        let fallback = TranscriptMerger.assignSpeakers(to: pieces, diarizationSpans: [])
        #expect(fallback.allSatisfy { $0.speakerKey == "Others" && $0.source == .remote })
    }
}

@MainActor
struct DualTrackControllerTests {
    @Test func geminiDualTrackMergesMeAndTwoRemoteParticipantsAndRenames() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-dt-ctrl-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = MeetingStore(directory: dir)
        let chunks = [
            MeetingChunk(
                index: 0,
                fileName: "chunk-000.wav",
                micFileName: "chunk-000-mic.wav",
                systemFileName: "chunk-000-sys.wav",
                startOffsetSeconds: 0,
                durationSeconds: 10
            ),
        ]
        let ai = FakeDualTrackAI(
            micSegments: [
                MeetingTranscriptSegment(startSeconds: 0, endSeconds: 2, speakerKey: "Me", source: .me, text: "Welcome everyone."),
            ],
            sysSegments: [
                MeetingTranscriptSegment(startSeconds: 2.5, endSeconds: 5, speakerKey: "Speaker 1", source: .remote, text: "Thanks for hosting."),
                MeetingTranscriptSegment(startSeconds: 6, endSeconds: 8, speakerKey: "Speaker 2", source: .remote, text: "Ready to review."),
            ]
        )
        let controller = MeetingSessionController(
            capture: FakeDualTrackCapture(chunks: chunks, micLoud: true, sysLoud: true),
            aiService: ai,
            audioExporter: WAVConcatMeetingAudioExporter(),
            apiKeyReader: DualTestKeyReader(key: "key-123"),
            settingsProvider: { AppSettings(meetingEngineMode: .geminiOnly, meetingModelPreset: .transcribeSmart) },
            store: store
        )

        let event = CalendarEvent(
            id: "evt-dt",
            calendarID: "work",
            calendarName: "Work",
            title: "Three-Person Sync",
            startDate: Date(),
            endDate: Date().addingTimeInterval(1800),
            attendees: [
                CalendarAttendee(displayName: "Jason", email: "jason@example.com", isSelf: true),
                CalendarAttendee(displayName: "Maya Lin", email: "maya@example.com"),
                CalendarAttendee(displayName: "Alex Chen", email: "alex@example.com"),
            ]
        )

        await controller.startMeeting(from: event)
        await controller.stopAndProcessMeeting()

        let record = controller.meetings.first!
        #expect(record.status == .completed)
        #expect(record.transcriptModelID == "gemini-3.8-flash")
        #expect(record.transcriptSegments.count == 3)
        #expect(record.orderedSpeakerKeys == ["Me", "Speaker 1", "Speaker 2"])
        #expect(record.transcript.contains("Me: Welcome everyone."))
        #expect(record.transcript.contains("Speaker 1: Thanks for hosting."))
        #expect(record.transcript.contains("Speaker 2: Ready to review."))
        #expect(ai.lastSystemHint?.expectedRemoteParticipantCount == 2)
        #expect(ai.lastSystemHint?.attendeeNames == ["Maya Lin", "Alex Chen"])

        controller.renameSpeaker(meetingID: record.id, speakerKey: "Speaker 1", newName: "Maya Lin")
        let renamed = controller.meetings.first!
        #expect(renamed.displayName(forSpeakerKey: "Speaker 1") == "Maya Lin")
        #expect(renamed.transcript.contains("Maya Lin: Thanks for hosting."))
        #expect(!renamed.transcript.contains("Speaker 1:"))
    }

    @Test func silentMicTrackSkipsMicAPICall() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-dt-silent-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = MeetingStore(directory: dir)
        let chunks = [
            MeetingChunk(
                index: 0,
                fileName: "chunk-000.wav",
                micFileName: "chunk-000-mic.wav",
                systemFileName: "chunk-000-sys.wav",
                startOffsetSeconds: 0,
                durationSeconds: 10
            ),
        ]
        let ai = FakeDualTrackAI(
            micSegments: [],
            sysSegments: [
                MeetingTranscriptSegment(startSeconds: 1, endSeconds: 4, speakerKey: "Speaker 1", source: .remote, text: "Only remote spoke."),
            ]
        )
        let controller = MeetingSessionController(
            capture: FakeDualTrackCapture(chunks: chunks, micLoud: false, sysLoud: true),
            aiService: ai,
            audioExporter: WAVConcatMeetingAudioExporter(),
            apiKeyReader: DualTestKeyReader(key: "key-123"),
            settingsProvider: { AppSettings(meetingEngineMode: .geminiOnly) },
            store: store
        )

        await controller.startMeeting(title: "Listen Only")
        await controller.stopAndProcessMeeting()

        #expect(ai.transcribeTrackCallCount == 1)
        #expect(ai.rolesCalled == [.systemAudio])
        #expect(controller.meetings.first?.transcript.contains("Speaker 1: Only remote spoke.") == true)
    }

    @Test func localOnlyDualTrackSeparatesMeAndOthers() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-dt-local-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = MeetingStore(directory: dir)
        let chunks = [
            MeetingChunk(
                index: 0,
                fileName: "chunk-000.wav",
                micFileName: "chunk-000-mic.wav",
                systemFileName: "chunk-000-sys.wav",
                startOffsetSeconds: 0,
                durationSeconds: 10
            ),
        ]
        let localSegments = FakeLocalSegmentProvider()
        let controller = MeetingSessionController(
            capture: FakeDualTrackCapture(chunks: chunks, micLoud: true, sysLoud: true),
            aiService: FakeDualTrackAI(micSegments: [], sysSegments: []),
            localSegmentProvider: localSegments,
            audioExporter: WAVConcatMeetingAudioExporter(),
            apiKeyReader: DualTestKeyReader(key: ""),
            settingsProvider: { AppSettings(meetingEngineMode: .localOnly) },
            store: store
        )

        await controller.startMeeting(title: "Offline Dual")
        await controller.stopAndProcessMeeting()

        let record = controller.meetings.first!
        #expect(record.status == .completed)
        #expect(localSegments.callCount == 2)
        #expect(record.transcriptSegments.count == 2)
        #expect(record.transcript.contains("Me: Local mic line."))
        #expect(record.transcript.contains("Others: Local remote line."))
    }

    @Test func renameSpeakerWorksOnLegacyPlainTranscript() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-dt-legacy-rename-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = MeetingStore(directory: dir)
        let legacy = MeetingRecord(
            title: "Legacy",
            transcript: "[00:00]\nSpeaker 1: First turn.\n\n[00:10]\nSpeaker 2: Second turn.",
            status: .completed
        )
        _ = try? store.upsert(legacy)

        let controller = MeetingSessionController(
            capture: FakeDualTrackCapture(chunks: [], micLoud: false, sysLoud: false),
            aiService: FakeDualTrackAI(micSegments: [], sysSegments: []),
            apiKeyReader: DualTestKeyReader(key: ""),
            settingsProvider: { AppSettings() },
            store: store
        )

        controller.renameSpeaker(meetingID: legacy.id, speakerKey: "Speaker 1", newName: "Maya")
        let updated = controller.meetings.first!
        #expect(updated.transcript.contains("Maya: First turn."))
        #expect(updated.transcript.contains("Speaker 2: Second turn."))
    }

    @Test func geminiDualTrackRunsTracksInParallelAndRemapsCompactedTimestamps() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-dt-parallel-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = MeetingStore(directory: dir)
        let chunks = [
            MeetingChunk(
                index: 0,
                fileName: "chunk-000.wav",
                micFileName: "chunk-000-mic.wav",
                systemFileName: "chunk-000-sys.wav",
                startOffsetSeconds: 0,
                durationSeconds: 20
            ),
        ]
        let ai = ParallelTrackingDualTrackAI()
        let controller = MeetingSessionController(
            capture: SparseDualTrackCapture(chunks: chunks),
            aiService: ai,
            audioExporter: WAVConcatMeetingAudioExporter(),
            apiKeyReader: DualTestKeyReader(key: "key-123"),
            settingsProvider: { AppSettings(meetingEngineMode: .geminiOnly) },
            store: store
        )

        await controller.startMeeting(title: "Parallel Compacted")
        await controller.stopAndProcessMeeting()

        #expect(ai.maxConcurrency >= 2)
        // Compacted mic has speech at 0..2s and 12..14s -> span 1 starts at 2.5 compacted (11.5 original)
        let record = controller.meetings.first!
        let micSeg = record.transcriptSegments.first { $0.speakerKey == "Me" }!
        #expect(abs(micSeg.startSeconds - 12.0) < 0.1)
        // Compacted mic duration (~5.5s) passed to Gemini instead of full 20s
        #expect((ai.lastMicHint?.trackDurationSeconds ?? 99) < 8.0)
    }

    @Test func localOnlyDualTrackUsesSpeakerDiarizerToSeparateMultipleRemoteSpeakers() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-dt-diar-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = MeetingStore(directory: dir)
        let chunks = [
            MeetingChunk(
                index: 0,
                fileName: "chunk-000.wav",
                micFileName: "chunk-000-mic.wav",
                systemFileName: "chunk-000-sys.wav",
                startOffsetSeconds: 0,
                durationSeconds: 10
            ),
        ]
        let localSegments = MultiRemoteLocalSegmentProvider()
        let diarizer = FakeLocalSpeakerDiarizer(spans: [
            DiarizationSpan(startSeconds: 1.0, endSeconds: 3.0, speakerIndex: 7),
            DiarizationSpan(startSeconds: 4.0, endSeconds: 6.0, speakerIndex: 3),
        ])
        let controller = MeetingSessionController(
            capture: FakeDualTrackCapture(chunks: chunks, micLoud: true, sysLoud: true),
            aiService: FakeDualTrackAI(micSegments: [], sysSegments: []),
            localSegmentProvider: localSegments,
            localSpeakerDiarizer: diarizer,
            audioExporter: WAVConcatMeetingAudioExporter(),
            apiKeyReader: DualTestKeyReader(key: ""),
            settingsProvider: { AppSettings(meetingEngineMode: .localOnly) },
            store: store
        )

        await controller.startMeeting(title: "Offline 3-Person")
        await controller.stopAndProcessMeeting()

        let record = controller.meetings.first!
        #expect(record.status == .completed)
        #expect(diarizer.callCount == 1)
        #expect(record.orderedSpeakerKeys == ["Me", "Speaker 1", "Speaker 2"])
        #expect(record.transcript.contains("Me: My local turn."))
        #expect(record.transcript.contains("Speaker 1: Remote voice A."))
        #expect(record.transcript.contains("Speaker 2: Remote voice B."))
    }

    @Test func streamingSummaryEmitsDeltasAndClearsStateOnInitialAndRegenerate() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-sum-stream-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = MeetingStore(directory: dir)
        let chunks = [
            MeetingChunk(
                index: 0,
                fileName: "chunk-000.wav",
                micFileName: "chunk-000-mic.wav",
                systemFileName: "chunk-000-sys.wav",
                startOffsetSeconds: 0,
                durationSeconds: 10
            ),
        ]
        let ai = StreamingSummaryFakeAI(chunks: ["### Summary\n", "Streamed bullet."])
        let controller = MeetingSessionController(
            capture: FakeDualTrackCapture(chunks: chunks, micLoud: true, sysLoud: false),
            aiService: ai,
            audioExporter: WAVConcatMeetingAudioExporter(),
            apiKeyReader: DualTestKeyReader(key: "key-123"),
            settingsProvider: { AppSettings(meetingEngineMode: .geminiOnly) },
            store: store
        )

        var seenInitialPartial = ""
        ai.onBeforeFinishStream = {
            await MainActor.run {
                seenInitialPartial = controller.streamingSummaryMarkdown
            }
        }

        await controller.startMeeting(title: "Stream Summary")
        await controller.stopAndProcessMeeting()

        #expect(seenInitialPartial == "### Summary\nStreamed bullet.")
        #expect(controller.streamingSummaryMeetingID == nil)
        #expect(controller.streamingSummaryMarkdown.isEmpty)
        let recordID = controller.meetings.first!.id
        #expect(controller.meetings.first!.summaryMarkdown == "### Summary\nStreamed bullet.")

        ai.chunks = ["### Summary\n", "Regenerated live."]
        var seenRegenPartial = ""
        ai.onBeforeFinishStream = {
            await MainActor.run {
                seenRegenPartial = controller.streamingSummaryMarkdown
            }
        }
        await controller.regenerateSummary(meetingID: recordID)
        #expect(seenRegenPartial == "### Summary\nRegenerated live.")
        #expect(controller.streamingSummaryMeetingID == nil)
        #expect(controller.meetings.first!.summaryMarkdown == "### Summary\nRegenerated live.")
    }

    @Test func archivalCompressionReplacesRawWAVChunksWithM4A() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-archive-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = MeetingStore(directory: dir)
        let chunks = [
            MeetingChunk(
                index: 0,
                fileName: "chunk-000.wav",
                micFileName: "chunk-000-mic.wav",
                systemFileName: "chunk-000-sys.wav",
                startOffsetSeconds: 0,
                durationSeconds: 3
            ),
        ]
        let ai = FakeDualTrackAI(
            micSegments: [MeetingTranscriptSegment(startSeconds: 0, endSeconds: 1, speakerKey: "Me", source: .me, text: "Archive check.")],
            sysSegments: []
        )
        let controller = MeetingSessionController(
            capture: LoudLongDualTrackCapture(chunks: chunks, durationSeconds: 3),
            aiService: ai,
            audioExporter: AVFoundationMeetingAudioExporter(),
            apiKeyReader: DualTestKeyReader(key: "key-123"),
            settingsProvider: { AppSettings(meetingEngineMode: .geminiOnly, compressMeetingAudioAfterTranscription: true) },
            store: store
        )

        await controller.startMeeting(title: "Compress Test")
        let audioDir = store.audioDirectory(for: controller.meetings.first!.id)
        let rawSizeBefore = try FileManager.default.contentsOfDirectory(at: audioDir, includingPropertiesForKeys: [.fileSizeKey])
            .reduce(Int64(0)) { sum, url in
                sum + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }

        await controller.stopAndProcessMeeting()

        let record = controller.meetings.first!
        #expect(record.archivedAudioFileName == "meeting.m4a")
        #expect(FileManager.default.fileExists(atPath: audioDir.appendingPathComponent("meeting.m4a").path))
        #expect(!FileManager.default.fileExists(atPath: audioDir.appendingPathComponent("chunk-000.wav").path))
        #expect(!FileManager.default.fileExists(atPath: audioDir.appendingPathComponent("chunk-000-mic.wav").path))
        #expect(!FileManager.default.fileExists(atPath: audioDir.appendingPathComponent("chunk-000-sys.wav").path))
        let archivedSize = controller.totalAudioStorageBytes()
        #expect(archivedSize > 0)
        #expect(archivedSize < rawSizeBefore / 4)
    }

    @Test func keepRawWAVWhenCompressionDisabled() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-keepwav-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = MeetingStore(directory: dir)
        let chunks = [
            MeetingChunk(
                index: 0,
                fileName: "chunk-000.wav",
                micFileName: "chunk-000-mic.wav",
                systemFileName: "chunk-000-sys.wav",
                startOffsetSeconds: 0,
                durationSeconds: 1
            ),
        ]
        let ai = FakeDualTrackAI(
            micSegments: [MeetingTranscriptSegment(startSeconds: 0, endSeconds: 1, speakerKey: "Me", source: .me, text: "Keep raw.")],
            sysSegments: []
        )
        let controller = MeetingSessionController(
            capture: LoudLongDualTrackCapture(chunks: chunks, durationSeconds: 1),
            aiService: ai,
            audioExporter: AVFoundationMeetingAudioExporter(),
            apiKeyReader: DualTestKeyReader(key: "key-123"),
            settingsProvider: { AppSettings(meetingEngineMode: .geminiOnly, compressMeetingAudioAfterTranscription: false) },
            store: store
        )

        await controller.startMeeting(title: "Keep WAV")
        await controller.stopAndProcessMeeting()

        let record = controller.meetings.first!
        let audioDir = store.audioDirectory(for: record.id)
        #expect(record.archivedAudioFileName == nil)
        #expect(FileManager.default.fileExists(atPath: audioDir.appendingPathComponent("chunk-000.wav").path))
        #expect(FileManager.default.fileExists(atPath: audioDir.appendingPathComponent("chunk-000-mic.wav").path))
    }

    @Test func retentionCleanupDeletesExpiredAudioAndPreservesNotes() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-retain-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = MeetingStore(directory: dir)
        let now = Date()
        let oldMeeting = MeetingRecord(
            title: "Old Meeting",
            createdAt: now.addingTimeInterval(-45 * 86_400),
            chunks: [MeetingChunk(index: 0, fileName: "chunk-000.wav", startOffsetSeconds: 0, durationSeconds: 10)],
            archivedAudioFileName: "meeting.m4a",
            transcript: "Preserved old transcript.",
            summaryMarkdown: "### Summary\nPreserved old summary.",
            status: .completed
        )
        let recentMeeting = MeetingRecord(
            title: "Recent Meeting",
            createdAt: now.addingTimeInterval(-2 * 86_400),
            chunks: [MeetingChunk(index: 0, fileName: "chunk-000.wav", startOffsetSeconds: 0, durationSeconds: 10)],
            archivedAudioFileName: "meeting.m4a",
            transcript: "Recent transcript.",
            summaryMarkdown: "### Summary\nRecent summary.",
            status: .completed
        )
        _ = try store.upsert(oldMeeting)
        _ = try store.upsert(recentMeeting)

        let oldDir = store.audioDirectory(for: oldMeeting.id)
        let recentDir = store.audioDirectory(for: recentMeeting.id)
        try FileManager.default.createDirectory(at: oldDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: recentDir, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 4096).write(to: oldDir.appendingPathComponent("meeting.m4a"))
        try Data(repeating: 2, count: 4096).write(to: recentDir.appendingPathComponent("meeting.m4a"))

        let controller = MeetingSessionController(
            capture: FakeDualTrackCapture(chunks: [], micLoud: false, sysLoud: false),
            aiService: FakeDualTrackAI(micSegments: [], sysSegments: []),
            apiKeyReader: DualTestKeyReader(key: ""),
            settingsProvider: { AppSettings(meetingAudioRetentionDays: 30) },
            store: store
        )

        #expect(controller.totalAudioStorageBytes() == 8192)
        let result = controller.cleanupExpiredAudio(now: now)
        #expect(result.cleanedMeetings == 1)
        #expect(result.freedBytes == 4096)
        #expect(!FileManager.default.fileExists(atPath: oldDir.path))
        #expect(FileManager.default.fileExists(atPath: recentDir.path))

        let updatedOld = controller.meetings.first { $0.id == oldMeeting.id }!
        #expect(updatedOld.archivedAudioFileName == nil)
        #expect(updatedOld.chunks.isEmpty)
        #expect(updatedOld.transcript == "Preserved old transcript.")
        #expect(updatedOld.summaryMarkdown == "### Summary\nPreserved old summary.")
    }

    @Test func legacySettingsDecodeArchivalDefaults() throws {
        let json = """
        {
          "engineMode": "geminiOnly",
          "modelPreset": "transcribeSmart",
          "customModelID": ""
        }
        """
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(decoded.compressMeetingAudioAfterTranscription == true)
        #expect(decoded.meetingAudioRetentionDays == 0)
    }
}

private final class FakeDualTrackCapture: MeetingAudioCaptureProtocol, @unchecked Sendable {
    let chunks: [MeetingChunk]
    let micLoud: Bool
    let sysLoud: Bool
    private var outputDir: URL?

    init(chunks: [MeetingChunk], micLoud: Bool, sysLoud: Bool) {
        self.chunks = chunks
        self.micLoud = micLoud
        self.sysLoud = sysLoud
    }

    func startCapture(
        outputDirectory: URL,
        captureSystemAudio: Bool,
        preferredDeviceUID: String?,
        onLevels: @escaping @Sendable (Float, Float) -> Void
    ) async throws {
        self.outputDir = outputDirectory
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let loud = (0..<8_000).map { Int16(sin(Double($0) * 0.1) * 10_000) }
        let silent = Array(repeating: Int16(0), count: 8_000)
        for chunk in chunks {
            if let micName = chunk.micFileName {
                try WAVEncoder.encodePCM16Mono(samples: micLoud ? loud : silent, sampleRate: 16_000)
                    .write(to: outputDirectory.appendingPathComponent(micName))
            }
            if let sysName = chunk.systemFileName {
                try WAVEncoder.encodePCM16Mono(samples: sysLoud ? loud : silent, sampleRate: 16_000)
                    .write(to: outputDirectory.appendingPathComponent(sysName))
            }
            try WAVEncoder.encodePCM16Mono(samples: loud, sampleRate: 16_000)
                .write(to: outputDirectory.appendingPathComponent(chunk.fileName))
        }
    }

    func stopCapture() async throws -> [MeetingChunk] { chunks }
    func cancelCapture() async {}
}

private final class FakeDualTrackAI: MeetingAIService, @unchecked Sendable {
    let micSegments: [MeetingTranscriptSegment]
    let sysSegments: [MeetingTranscriptSegment]
    var transcribeTrackCallCount = 0
    var rolesCalled: [MeetingAudioTrackRole] = []
    var lastSystemHint: MeetingTrackTranscriptionHint?

    init(micSegments: [MeetingTranscriptSegment], sysSegments: [MeetingTranscriptSegment]) {
        self.micSegments = micSegments
        self.sysSegments = sysSegments
    }

    func transcribeChunk(fileURL: URL, modelID: String, customVocabulary: [String], apiKey: String) async throws -> String { "" }

    func transcribeTrackSegments(
        fileURL: URL,
        mimeType: String,
        modelID: String,
        hint: MeetingTrackTranscriptionHint,
        apiKey: String
    ) async throws -> [MeetingTranscriptSegment] {
        transcribeTrackCallCount += 1
        rolesCalled.append(hint.role)
        if hint.role == .systemAudio {
            lastSystemHint = hint
            return sysSegments
        }
        return micSegments
    }

    func summarizeMeeting(
        title: String,
        transcript: String,
        template: MeetingSummaryTemplate,
        context: MeetingContextHint?,
        modelID: String,
        apiKey: String
    ) async throws -> String {
        "### Summary\nDual track summary."
    }

    func askMeeting(
        title: String,
        transcript: String,
        question: String,
        history: [MeetingQAEntry],
        modelID: String,
        apiKey: String
    ) async throws -> String {
        "Answer"
    }
}

private final class FakeLocalSegmentProvider: LocalMeetingSegmentProvider, @unchecked Sendable {
    var callCount = 0

    func transcribeSegments(
        wavURL: URL,
        variant: String,
        customVocabulary: [String]
    ) async throws -> [TimedTranscriptPiece] {
        callCount += 1
        if wavURL.lastPathComponent.contains("-mic") {
            return [TimedTranscriptPiece(startSeconds: 0.5, endSeconds: 2.0, text: "Local mic line.")]
        }
        return [TimedTranscriptPiece(startSeconds: 3.0, endSeconds: 5.0, text: "Local remote line.")]
    }
}

private struct DualTestKeyReader: APIKeyReader {
    let key: String?
    func readAPIKey() -> String? { key }
}

private final class SparseDualTrackCapture: MeetingAudioCaptureProtocol, @unchecked Sendable {
    let chunks: [MeetingChunk]
    init(chunks: [MeetingChunk]) { self.chunks = chunks }

    func startCapture(
        outputDirectory: URL,
        captureSystemAudio: Bool,
        preferredDeviceUID: String?,
        onLevels: @escaping @Sendable (Float, Float) -> Void
    ) async throws {
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let sampleRate = 16_000
        var sparseMic = Array(repeating: Int16(0), count: 20 * sampleRate)
        for idx in 0..<(2 * sampleRate) {
            sparseMic[idx] = Int16(sin(Double(idx) * 0.1) * 10_000)
        }
        for idx in (12 * sampleRate)..<(14 * sampleRate) {
            sparseMic[idx] = Int16(sin(Double(idx) * 0.1) * 10_000)
        }
        let loudSys = (0..<(20 * sampleRate)).map { Int16(sin(Double($0) * 0.08) * 10_000) }
        for chunk in chunks {
            if let micName = chunk.micFileName {
                try WAVEncoder.encodePCM16Mono(samples: sparseMic, sampleRate: sampleRate)
                    .write(to: outputDirectory.appendingPathComponent(micName))
            }
            if let sysName = chunk.systemFileName {
                try WAVEncoder.encodePCM16Mono(samples: loudSys, sampleRate: sampleRate)
                    .write(to: outputDirectory.appendingPathComponent(sysName))
            }
            try WAVEncoder.encodePCM16Mono(samples: loudSys, sampleRate: sampleRate)
                .write(to: outputDirectory.appendingPathComponent(chunk.fileName))
        }
    }

    func stopCapture() async throws -> [MeetingChunk] { chunks }
    func cancelCapture() async {}
}

private final class ParallelTrackingDualTrackAI: MeetingAIService, @unchecked Sendable {
    private let stateLock = OSAllocatedUnfairLock<(active: Int, maxActive: Int, micHint: MeetingTrackTranscriptionHint?)>(
        initialState: (0, 0, nil)
    )

    var maxConcurrency: Int { stateLock.withLock { $0.maxActive } }
    var lastMicHint: MeetingTrackTranscriptionHint? { stateLock.withLock { $0.micHint } }

    func transcribeChunk(fileURL: URL, modelID: String, customVocabulary: [String], apiKey: String) async throws -> String { "" }

    func transcribeTrackSegments(
        fileURL: URL,
        mimeType: String,
        modelID: String,
        hint: MeetingTrackTranscriptionHint,
        apiKey: String
    ) async throws -> [MeetingTranscriptSegment] {
        stateLock.withLock { state in
            state.active += 1
            if state.active > state.maxActive { state.maxActive = state.active }
            if hint.role == .microphone { state.micHint = hint }
        }
        defer {
            stateLock.withLock { $0.active -= 1 }
        }
        // Hold the first track until the second arrives, so slow machines still observe the overlap.
        let deadline = ContinuousClock.now + .seconds(10)
        while maxConcurrency < 2, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(1))
        }
        if hint.role == .microphone {
            // In compacted timeline: span 0 is 0..2.5s, span 1 is 2.5..5.5s (11.5..14.5s orig)
            return [MeetingTranscriptSegment(startSeconds: 3.0, endSeconds: 4.5, speakerKey: "Me", source: .me, text: "Late reply.")]
        }
        return [MeetingTranscriptSegment(startSeconds: 1.0, endSeconds: 2.5, speakerKey: "Speaker 1", source: .remote, text: "Early question.")]
    }

    func summarizeMeeting(
        title: String,
        transcript: String,
        template: MeetingSummaryTemplate,
        context: MeetingContextHint?,
        modelID: String,
        apiKey: String
    ) async throws -> String { "### Summary\nDone." }

    func askMeeting(
        title: String,
        transcript: String,
        question: String,
        history: [MeetingQAEntry],
        modelID: String,
        apiKey: String
    ) async throws -> String { "Answer" }
}

private final class MultiRemoteLocalSegmentProvider: LocalMeetingSegmentProvider, @unchecked Sendable {
    func transcribeSegments(
        wavURL: URL,
        variant: String,
        customVocabulary: [String]
    ) async throws -> [TimedTranscriptPiece] {
        if wavURL.lastPathComponent.contains("-mic") {
            return [TimedTranscriptPiece(startSeconds: 0.0, endSeconds: 0.8, text: "My local turn.")]
        }
        return [
            TimedTranscriptPiece(startSeconds: 1.1, endSeconds: 2.8, text: "Remote voice A."),
            TimedTranscriptPiece(startSeconds: 4.1, endSeconds: 5.8, text: "Remote voice B."),
        ]
    }
}

private final class FakeLocalSpeakerDiarizer: LocalSpeakerDiarizer, @unchecked Sendable {
    let spans: [DiarizationSpan]
    var callCount = 0
    init(spans: [DiarizationSpan]) { self.spans = spans }

    func diarize(wavURLs: [URL], expectedSpeakerCount: Int?) async throws -> [DiarizationSpan] {
        callCount += 1
        return spans
    }
}

private final class StreamingSummaryFakeAI: MeetingAIService, @unchecked Sendable {
    var chunks: [String]
    var onBeforeFinishStream: (@Sendable () async -> Void)?

    init(chunks: [String]) {
        self.chunks = chunks
    }

    func transcribeChunk(fileURL: URL, modelID: String, customVocabulary: [String], apiKey: String) async throws -> String { "" }

    func transcribeTrackSegments(
        fileURL: URL,
        mimeType: String,
        modelID: String,
        hint: MeetingTrackTranscriptionHint,
        apiKey: String
    ) async throws -> [MeetingTranscriptSegment] {
        [MeetingTranscriptSegment(startSeconds: 0, endSeconds: 2, speakerKey: "Me", source: .me, text: "Hello.")]
    }

    func summarizeMeeting(
        title: String,
        transcript: String,
        template: MeetingSummaryTemplate,
        context: MeetingContextHint?,
        modelID: String,
        apiKey: String
    ) async throws -> String {
        chunks.joined()
    }

    func summarizeMeetingStreaming(
        title: String,
        transcript: String,
        template: MeetingSummaryTemplate,
        context: MeetingContextHint?,
        modelID: String,
        apiKey: String,
        onDelta: @escaping @Sendable (String) async -> Void
    ) async throws -> String {
        var accumulated = ""
        for chunk in chunks {
            accumulated.append(chunk)
            await onDelta(chunk)
        }
        if let onBeforeFinishStream {
            await onBeforeFinishStream()
        }
        return accumulated
    }

    func askMeeting(
        title: String,
        transcript: String,
        question: String,
        history: [MeetingQAEntry],
        modelID: String,
        apiKey: String
    ) async throws -> String { "Answer" }
}

private final class LoudLongDualTrackCapture: MeetingAudioCaptureProtocol, @unchecked Sendable {
    let chunks: [MeetingChunk]
    let durationSeconds: Int

    init(chunks: [MeetingChunk], durationSeconds: Int) {
        self.chunks = chunks
        self.durationSeconds = durationSeconds
    }

    func startCapture(
        outputDirectory: URL,
        captureSystemAudio: Bool,
        preferredDeviceUID: String?,
        onLevels: @escaping @Sendable (Float, Float) -> Void
    ) async throws {
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let samples = (0..<(durationSeconds * 16_000)).map { Int16(sin(Double($0) * 0.1) * 10_000) }
        let wav = WAVEncoder.encodePCM16Mono(samples: samples, sampleRate: 16_000)
        for chunk in chunks {
            try wav.write(to: outputDirectory.appendingPathComponent(chunk.fileName))
            if let micName = chunk.micFileName {
                try wav.write(to: outputDirectory.appendingPathComponent(micName))
            }
            if let sysName = chunk.systemFileName {
                try wav.write(to: outputDirectory.appendingPathComponent(sysName))
            }
        }
    }

    func stopCapture() async throws -> [MeetingChunk] { chunks }
    func cancelCapture() async {}
}

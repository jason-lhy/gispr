import Foundation
import os
import Testing
@testable import GisprCore

private final class RequestLog: Sendable {
    private let lock = OSAllocatedUnfairLock<[URLRequest]>(initialState: [])

    func append(_ request: URLRequest) {
        lock.withLock { $0.append(request) }
    }

    var all: [URLRequest] {
        lock.withLock { $0 }
    }
}

struct GeminiMeetingServiceTests {
    @Test func sendsInlineVerbatimDiarizationRequestForSmallChunk() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-meet-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let wavURL = dir.appendingPathComponent("chunk-000.wav")
        try WAVEncoder.encodePCM16Mono(samples: Array(repeating: 100, count: 200)).write(to: wavURL)

        let log = RequestLog()
        let service = GeminiMeetingService(
            transport: { request in
                log.append(request)
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                let payload = #"{"candidates":[{"content":{"parts":[{"text":"Speaker 1: Hello team."}]}}]}"#
                return (Data(payload.utf8), response)
            },
            inlineByteThreshold: 4096
        )

        let text = try await service.transcribeChunk(
            fileURL: wavURL,
            modelID: "gemini-transcribe-1",
            customVocabulary: ["Gispr"],
            apiKey: "test-key"
        )

        #expect(text == "Speaker 1: Hello team.")
        #expect(log.all.count == 1)
        let body = try JSONSerialization.jsonObject(with: try #require(log.all[0].httpBody)) as? [String: Any]
        let genConfig = body?["generationConfig"] as? [String: Any]
        let audioConfig = genConfig?["audioTranscriptionConfig"] as? [String: Any]
        #expect(audioConfig?["mode"] as? String == "VERBATIM")
        #expect(audioConfig?["diarization"] as? Bool == true)
        #expect(audioConfig?["customVocabulary"] == nil)
    }

    @Test func usesResumableFilesAPIUploadAndDeletesAfterTranscription() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-upload-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let wavURL = dir.appendingPathComponent("chunk-000.wav")
        try WAVEncoder.encodePCM16Mono(samples: Array(repeating: 100, count: 200)).write(to: wavURL)

        let log = RequestLog()
        let service = GeminiMeetingService(
            transport: { request in
                log.append(request)
                let url = request.url!.absoluteString
                if url.contains("/upload/v1beta/files") {
                    let response = HTTPURLResponse(
                        url: request.url!,
                        statusCode: 200,
                        httpVersion: nil,
                        headerFields: ["X-Goog-Upload-URL": "https://upload.example/session-1"]
                    )!
                    return (Data(), response)
                }
                if url == "https://upload.example/session-1" {
                    let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    let payload = #"{"file":{"name":"files/abc123","uri":"https://generativelanguage.googleapis.com/v1beta/files/abc123"}}"#
                    return (Data(payload.utf8), response)
                }
                if request.httpMethod == "DELETE" {
                    let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (Data(), response)
                }
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                let payload = #"{"candidates":[{"content":{"parts":[{"text":"Speaker 1: Big chunk."}]}}]}"#
                return (Data(payload.utf8), response)
            },
            inlineByteThreshold: 10
        )

        let text = try await service.transcribeChunk(
            fileURL: wavURL,
            modelID: "gemini-transcribe-1",
            customVocabulary: [],
            apiKey: "test-key"
        )

        #expect(text == "Speaker 1: Big chunk.")
        let startReq = log.all[0]
        #expect(startReq.value(forHTTPHeaderField: "X-Goog-Upload-Protocol") == "resumable")
        #expect(startReq.value(forHTTPHeaderField: "X-Goog-Upload-Command") == "start")
        let uploadReq = log.all[1]
        #expect(uploadReq.value(forHTTPHeaderField: "X-Goog-Upload-Command") == "upload, finalize")
        let genBody = try JSONSerialization.jsonObject(with: try #require(log.all[2].httpBody)) as? [String: Any]
        let contents = genBody?["contents"] as? [[String: Any]]
        let parts = contents?.first?["parts"] as? [[String: Any]]
        let fileData = parts?.first?["fileData"] as? [String: Any]
        #expect(fileData?["fileUri"] as? String == "https://generativelanguage.googleapis.com/v1beta/files/abc123")

        try await Task.sleep(for: .milliseconds(50))
        #expect(log.all.contains { $0.httpMethod == "DELETE" && $0.url?.absoluteString.hasSuffix("/files/abc123") == true })
    }

    @Test func summarizeMeetingSendsTranscriptAndReturnsMarkdown() async throws {
        let log = RequestLog()
        let service = GeminiMeetingService(
            transport: { request in
                log.append(request)
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                let data = try JSONSerialization.data(withJSONObject: [
                    "candidates": [["content": ["parts": [["text": "### Summary\nAgreed to ship v2."]]]]],
                ])
                return (data, response)
            }
        )

        let summary = try await service.summarizeMeeting(
            title: "Weekly Sync",
            transcript: "Speaker 1: Let's ship v2.",
            template: .retro,
            modelID: "gemini-3.5-flash",
            apiKey: "test-key"
        )

        #expect(summary == "### Summary\nAgreed to ship v2.")
        #expect(log.all[0].url?.absoluteString.contains("/models/gemini-3.5-flash:generateContent") == true)
        let reqBody = String(data: log.all[0].httpBody ?? Data(), encoding: .utf8) ?? ""
        #expect(reqBody.contains("What Went Well"))
    }

    @Test func askMeetingGroundsAnswerInTranscriptAndHistory() async throws {
        let log = RequestLog()
        let service = GeminiMeetingService(
            transport: { request in
                log.append(request)
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                let data = try JSONSerialization.data(withJSONObject: [
                    "candidates": [["content": ["parts": [["text": "Friday at 3pm."]]]]],
                ])
                return (data, response)
            }
        )

        let answer = try await service.askMeeting(
            title: "Launch Prep",
            transcript: "Speaker 1: Ship Friday at 3pm.",
            question: "When do we ship?",
            history: [MeetingQAEntry(question: "Who spoke?", answer: "Speaker 1")],
            modelID: "gemini-3.5-flash-lite",
            apiKey: "test-key"
        )

        #expect(answer == "Friday at 3pm.")
        let reqBody = String(data: log.all[0].httpBody ?? Data(), encoding: .utf8) ?? ""
        #expect(reqBody.contains("Ship Friday at 3pm."))
        #expect(reqBody.contains("Prior Q&A:"))
        #expect(reqBody.contains("When do we ship?"))
    }
}

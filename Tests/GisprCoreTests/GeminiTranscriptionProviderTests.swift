import Foundation
import os
import Testing
@testable import GisprCore

private final class LockedBox<T: Sendable>: Sendable {
    private let lock: OSAllocatedUnfairLock<T?>

    init(_ initial: T? = nil) {
        self.lock = OSAllocatedUnfairLock(initialState: initial)
    }

    var value: T? {
        get { lock.withLock { $0 } }
        set { lock.withLock { $0 = newValue } }
    }
}

struct GeminiTranscriptionProviderTests {
    private let sampleClip = AudioClip(
        wavData: WAVEncoder.encodePCM16Mono(samples: Array(repeating: 100, count: 1600)),
        durationSeconds: 0.1
    )

    @Test func buildsDedicatedTranscribeSmartRequestWithVocabulary() async throws {
        let capturedRequest = LockedBox<URLRequest>()
        let provider = GeminiTranscriptionProvider(
            transport: { request in
                capturedRequest.value = request
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                let payload = #"{"candidates":[{"content":{"parts":[{"text":"  你好，Gispr v1 已经跑通了。  "}]}}]}"#
                return (Data(payload.utf8), response)
            },
            clock: { 10.0 }
        )

        let result = try await provider.transcribe(
            TranscriptionRequest(
                audio: sampleClip,
                modelID: "gemini-transcribe-1",
                usesDedicatedTranscribeConfig: true,
                customVocabulary: ["Gispr", "  ", "Gemini", "Gispr"]
            ),
            apiKey: "test-key"
        )

        #expect(result.text == "你好，Gispr v1 已经跑通了。")
        #expect(result.modelID == "gemini-transcribe-1")

        let req = try #require(capturedRequest.value)
        #expect(req.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/models/gemini-transcribe-1:generateContent")
        #expect(req.value(forHTTPHeaderField: "x-goog-api-key") == "test-key")

        let json = try JSONSerialization.jsonObject(with: try #require(req.httpBody)) as? [String: Any]
        let genConfig = json?["generationConfig"] as? [String: Any]
        let audioConfig = genConfig?["audioTranscriptionConfig"] as? [String: Any]
        #expect(audioConfig?["mode"] as? String == "SMART")
        #expect(audioConfig?["customVocabulary"] as? [String] == ["Gispr", "Gemini"])
        #expect(audioConfig?["languageCodes"] == nil)
        #expect(json?["systemInstruction"] == nil)
    }

    @Test func omitsCustomVocabularyWhenEmptyOnDedicatedTranscribe() async throws {
        let capturedBody = LockedBox<Data>()
        let provider = GeminiTranscriptionProvider(
            transport: { request in
                capturedBody.value = request.httpBody
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (Data(#"{"candidates":[{"content":{"parts":[{"text":"Hello world."}]}}]}"#.utf8), response)
            }
        )

        _ = try await provider.transcribe(
            TranscriptionRequest(
                audio: sampleClip,
                modelID: "gemini-transcribe-1",
                usesDedicatedTranscribeConfig: true,
                customVocabulary: []
            ),
            apiKey: "test-key"
        )

        let json = try JSONSerialization.jsonObject(with: try #require(capturedBody.value)) as? [String: Any]
        let genConfig = json?["generationConfig"] as? [String: Any]
        let audioConfig = genConfig?["audioTranscriptionConfig"] as? [String: Any]
        #expect(audioConfig?["mode"] as? String == "SMART")
        #expect(audioConfig?["customVocabulary"] == nil)
    }

    @Test func buildsFlashMultimodalRequestAndStripsCodeFence() async throws {
        let capturedBody = LockedBox<Data>()
        let provider = GeminiTranscriptionProvider(
            transport: { request in
                capturedBody.value = request.httpBody
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                let payload = #"{"candidates":[{"content":{"parts":[{"text":"```\nWe should ship Gispr today.\n```"}]}}]}"#
                return (Data(payload.utf8), response)
            }
        )

        let result = try await provider.transcribe(
            TranscriptionRequest(
                audio: sampleClip,
                modelID: "gemini-3.5-flash-lite",
                usesDedicatedTranscribeConfig: false,
                customVocabulary: ["Gispr"]
            ),
            apiKey: "test-key"
        )

        #expect(result.text == "We should ship Gispr today.")

        let json = try JSONSerialization.jsonObject(with: try #require(capturedBody.value)) as? [String: Any]
        let systemInstruction = json?["systemInstruction"] as? [String: Any]
        let parts = systemInstruction?["parts"] as? [[String: Any]]
        let systemText = parts?.first?["text"] as? String ?? ""
        #expect(systemText.contains("Gispr"))
        let genConfig = json?["generationConfig"] as? [String: Any]
        #expect(genConfig?["temperature"] as? Double == 0.0)
        #expect(genConfig?["audioTranscriptionConfig"] == nil)
    }

    @Test func throwsEmptyTranscriptWhenResponseHasNoText() async {
        let provider = GeminiTranscriptionProvider(
            transport: { request in
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (Data(#"{"candidates":[{"content":{"parts":[{"text":"   \n  "}]}}]}"#.utf8), response)
            }
        )

        await #expect(throws: TranscriptionError.emptyTranscript) {
            try await provider.transcribe(
                TranscriptionRequest(audio: sampleClip, modelID: "gemini-transcribe-1", usesDedicatedTranscribeConfig: true),
                apiKey: "test-key"
            )
        }
    }

    @Test func mapsHTTPErrorStatuses() async {
        let cases: [(Int, String, TranscriptionError)] = [
            (401, "API key invalid", .unauthorized("API key invalid")),
            (429, "Quota exceeded", .rateLimited("Quota exceeded")),
            (404, "Model not found", .modelUnavailable(modelID: "gemini-bad", message: "Model not found")),
        ]

        for (status, message, expected) in cases {
            let provider = GeminiTranscriptionProvider(
                transport: { request in
                    let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
                    let payload = #"{"error":{"code":\#(status),"message":"\#(message)","status":"ERROR"}}"#
                    return (Data(payload.utf8), response)
                }
            )

            await #expect(throws: expected) {
                try await provider.transcribe(
                    TranscriptionRequest(audio: sampleClip, modelID: "gemini-bad", usesDedicatedTranscribeConfig: false),
                    apiKey: "test-key"
                )
            }
        }
    }

    @Test func validateConnectionUsesGETModelEndpoint() async throws {
        let capturedRequest = LockedBox<URLRequest>()
        let provider = GeminiTranscriptionProvider(
            transport: { request in
                capturedRequest.value = request
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (Data(#"{"name":"models/gemini-transcribe-1"}"#.utf8), response)
            }
        )

        try await provider.validateConnection(modelID: "gemini-transcribe-1", apiKey: "my-secret")
        let req = try #require(capturedRequest.value)
        #expect(req.httpMethod == "GET")
        #expect(req.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/models/gemini-transcribe-1")
        #expect(req.value(forHTTPHeaderField: "x-goog-api-key") == "my-secret")
    }
}

import Foundation
import Testing
@testable import GisprCore

struct GeminiClientTests {
    @Test func propagatesCancellationErrorWithoutWrapping() async {
        let client = GeminiClient { _ in
            throw CancellationError()
        }

        do {
            _ = try await client.generateContent(
                modelID: "gemini-3.5-flash-lite",
                body: ["contents": []],
                apiKey: "key",
                timeout: 10
            )
            Issue.record("Expected CancellationError")
        } catch is CancellationError {
            // Expected
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test func mapsHTTP400ModelUnsupportedAndNonHTTPResponse() async {
        let modelErrorClient = GeminiClient { request in
            let body: [String: Any] = [
                "error": ["message": "Model foo is not found for API version v1beta"]
            ]
            let data = try JSONSerialization.data(withJSONObject: body)
            let response = HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil)!
            return (data, response)
        }

        do {
            _ = try await modelErrorClient.generateContent(
                modelID: "foo",
                body: ["contents": []],
                apiKey: "key",
                timeout: 10
            )
            Issue.record("Expected modelUnavailable")
        } catch TranscriptionError.modelUnavailable(let modelID, let message) {
            #expect(modelID == "foo")
            #expect(message.contains("not found"))
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        let nonHTTPClient = GeminiClient { request in
            (Data(), URLResponse(url: request.url!, mimeType: nil, expectedContentLength: 0, textEncodingName: nil))
        }

        do {
            try await nonHTTPClient.getModel(modelID: "gemini-3.5-flash", apiKey: "key")
            Issue.record("Expected invalidResponse")
        } catch TranscriptionError.invalidResponse {
            // Expected
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test func decodeCandidateTextExcludesThoughtParts() throws {
        let json = """
        {
          "candidates": [
            {
              "content": {
                "parts": [
                  { "thought": true, "text": "internal plan" },
                  { "text": "### Summary\\nFinal answer" }
                ]
              }
            }
          ]
        }
        """
        let decoded = try GeminiClient.decodeCandidateText(from: Data(json.utf8))
        #expect(decoded == "### Summary\nFinal answer")
    }

    @Test func streamGenerateContentParsesSSEChunksAndExcludesThoughts() async throws {
        final class DeltaRecorder: @unchecked Sendable {
            var chunks: [String] = []
        }
        let recorder = DeltaRecorder()
        let client = GeminiClient(
            transport: { _ in
                Issue.record("Should use streamTransport instead of unary transport")
                throw TranscriptionError.invalidResponse("Unexpected unary call")
            },
            streamTransport: { request in
                #expect(request.url?.absoluteString.contains(":streamGenerateContent?alt=sse") == true)
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                let stream = AsyncThrowingStream<String, Error> { continuation in
                    continuation.yield(#"data: {"candidates":[{"content":{"parts":[{"thought":true,"text":"thinking"}]}}]}"#)
                    continuation.yield("")
                    continuation.yield(#"data: {"candidates":[{"content":{"parts":[{"text":"Hello "}]}}]}"#)
                    continuation.yield(#"data: {"candidates":[{"content":{"parts":[{"text":"world!"}]}}]}"#)
                    continuation.yield("data: [DONE]")
                    continuation.finish()
                }
                return (stream, response)
            }
        )

        let full = try await client.streamGenerateContent(
            modelID: "gemini-3.8-flash",
            body: ["contents": []],
            apiKey: "key",
            timeout: 10
        ) { delta in
            recorder.chunks.append(delta)
        }

        #expect(recorder.chunks == ["Hello ", "world!"])
        #expect(full == "Hello world!")
    }
}

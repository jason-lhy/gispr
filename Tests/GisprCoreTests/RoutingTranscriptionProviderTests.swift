import Foundation
import os
import Testing
@testable import GisprCore

struct RoutingTranscriptionProviderTests {
    private let sampleClip = AudioClip(
        wavData: WAVEncoder.encodePCM16Mono(samples: Array(repeating: 100, count: 1600)),
        durationSeconds: 0.1
    )

    @Test func geminiOnlyDoesNotCallLocalOnFailure() async {
        let local = StubProvider(result: .success(TranscriptionResult(text: "Local", modelID: "local", latencySeconds: 0.2, backend: .local)))
        let router = RoutingTranscriptionProvider(
            gemini: StubProvider(result: .failure(.networkError("Offline"))),
            local: local
        )

        await #expect(throws: TranscriptionError.networkError("Offline")) {
            try await router.transcribe(makeRequest(mode: .geminiOnly), apiKey: "key")
        }
        #expect(local.callCount == 0)
    }

    @Test func localOnlyBypassesGeminiAndWorksWithoutAPIKey() async throws {
        let gemini = StubProvider(result: .failure(.unauthorized("No key")))
        let local = StubProvider(result: .success(TranscriptionResult(text: "Offline text", modelID: "small", latencySeconds: 0.4, backend: .local)))
        let router = RoutingTranscriptionProvider(gemini: gemini, local: local)

        let result = try await router.transcribe(makeRequest(mode: .localOnly), apiKey: "")
        #expect(result.text == "Offline text")
        #expect(result.backend == .local)
        #expect(!result.usedFallback)
        #expect(gemini.callCount == 0)
        #expect(local.callCount == 1)
    }

    @Test func fallbackUsesLocalWhenGeminiFails() async throws {
        let router = RoutingTranscriptionProvider(
            gemini: StubProvider(result: .failure(.rateLimited("429"))),
            local: StubProvider(result: .success(TranscriptionResult(text: "Fallback text", modelID: "turbo", latencySeconds: 0.6, backend: .local)))
        )

        let result = try await router.transcribe(makeRequest(mode: .geminiWithLocalFallback), apiKey: "key")
        #expect(result.text == "Fallback text")
        #expect(result.backend == .local)
        #expect(result.usedFallback)
    }

    @Test func fallbackUsesLocalWhenAPIKeyMissingAndLocalReady() async throws {
        let gemini = StubProvider(result: .failure(.missingAPIKey))
        let router = RoutingTranscriptionProvider(
            gemini: gemini,
            local: StubProvider(result: .success(TranscriptionResult(text: "No-key local", modelID: "turbo", latencySeconds: 0.5, backend: .local)))
        )

        let result = try await router.transcribe(makeRequest(mode: .geminiWithLocalFallback), apiKey: "  ")
        #expect(result.text == "No-key local")
        #expect(result.backend == .local)
        #expect(result.usedFallback)
        #expect(gemini.callCount == 0)
    }

    @Test func fallbackThrowsMissingAPIKeyWhenNoKeyAndLocalNotReady() async {
        let router = RoutingTranscriptionProvider(
            gemini: StubProvider(result: .failure(.missingAPIKey)),
            local: StubProvider(result: .failure(.localModelNotReady("Download first")))
        )

        await #expect(throws: TranscriptionError.missingAPIKey) {
            try await router.transcribe(makeRequest(mode: .geminiWithLocalFallback), apiKey: "")
        }
    }

    @Test func fallbackDoesNotTriggerOnEmptyTranscript() async {
        let local = StubProvider(result: .success(TranscriptionResult(text: "Should not run", modelID: "turbo", latencySeconds: 0.3, backend: .local)))
        let router = RoutingTranscriptionProvider(
            gemini: StubProvider(result: .failure(.emptyTranscript)),
            local: local
        )

        await #expect(throws: TranscriptionError.emptyTranscript) {
            try await router.transcribe(makeRequest(mode: .geminiWithLocalFallback), apiKey: "key")
        }
        #expect(local.callCount == 0)
    }

    @Test func fallbackRethrowsOriginalGeminiErrorWhenLocalNotReady() async {
        let router = RoutingTranscriptionProvider(
            gemini: StubProvider(result: .failure(.networkError("Timed out"))),
            local: StubProvider(result: .failure(.localModelNotReady("Missing model")))
        )

        await #expect(throws: TranscriptionError.networkError("Timed out")) {
            try await router.transcribe(makeRequest(mode: .geminiWithLocalFallback), apiKey: "key")
        }
    }

    private func makeRequest(mode: TranscriptionEngineMode) -> TranscriptionRequest {
        TranscriptionRequest(
            audio: sampleClip,
            modelID: "gemini-transcribe-1",
            usesDedicatedTranscribeConfig: true,
            engineMode: mode,
            localModelVariant: LocalWhisperModelPreset.largeV3TurboCompact.variantID
        )
    }
}

private final class StubProvider: TranscriptionProvider, Sendable {
    private let result: Result<TranscriptionResult, TranscriptionError>
    private let countLock = OSAllocatedUnfairLock(initialState: 0)

    var callCount: Int {
        countLock.withLock { $0 }
    }

    init(result: Result<TranscriptionResult, TranscriptionError>) {
        self.result = result
    }

    func transcribe(_ request: TranscriptionRequest, apiKey: String) async throws -> TranscriptionResult {
        countLock.withLock { $0 += 1 }
        return try result.get()
    }

    func validateConnection(modelID: String, apiKey: String) async throws {}
}

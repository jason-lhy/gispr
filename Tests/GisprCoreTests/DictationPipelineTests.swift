import Foundation
import Testing
@testable import GisprCore

struct DictationPipelineTests {
    @Test func rejectsMissingAPIKeyInGeminiOnlyMode() async {
        let clip = AudioClip(wavData: Data(repeating: 1, count: 100), durationSeconds: 1.0)
        let pipeline = DictationPipeline(provider: StubTranscriptionProvider(result: .failure(.emptyTranscript)))
        var settings = AppSettings()
        settings.engineMode = .geminiOnly

        do {
            _ = try await pipeline.process(clip: clip, settings: settings, context: nil, apiKey: "   ")
            Issue.record("Expected missingAPIKey")
        } catch TranscriptionError.missingAPIKey {
            // Expected
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test func appliesCommandModeRefinerAndFormattingWithoutHardwareFakes() async throws {
        let clip = AudioClip(wavData: Data(repeating: 1, count: 100), durationSeconds: 1.0)
        let refiner = StubRefiner(result: .success("Please review Gispr2。"))
        let pipeline = DictationPipeline(
            provider: StubTranscriptionProvider(
                result: .success(TranscriptionResult(text: "make polite", modelID: "m", latencySeconds: 0.3, backend: .gemini))
            ),
            refiner: refiner
        )
        var settings = AppSettings()
        settings.autoSpaceCJKAndLatin = true
        settings.snippets = [TextSnippet(trigger: "Gispr2", replacement: "Gispr")]

        let context = ActiveAppContext(
            bundleIdentifier: "com.tinyspeck.slackmacgap",
            appName: "Slack",
            selectedText: "check gispr"
        )
        let output = try await pipeline.process(clip: clip, settings: settings, context: context, apiKey: "key-123")

        #expect(output.text == "Please review Gispr")
        #expect(output.backend == .gemini)
        #expect(DictationPipeline.sanitizedSelection("a") == nil)
        #expect(DictationPipeline.sanitizedSelection("ok") == "ok")
    }

    @Test func fallsBackToRawLocalTranscriptWhenPolishFails() async throws {
        let clip = AudioClip(wavData: Data(repeating: 1, count: 100), durationSeconds: 1.0)
        let refiner = StubRefiner(result: .failure(TranscriptionError.networkError("offline")))
        let pipeline = DictationPipeline(
            provider: StubTranscriptionProvider(
                result: .success(TranscriptionResult(text: "本地出发。", modelID: "small", latencySeconds: 0.2, backend: .local))
            ),
            refiner: refiner
        )
        var settings = AppSettings()
        settings.engineMode = .localOnly
        settings.polishLocalWithGemini = true
        settings.snippets = [TextSnippet(trigger: "出发", replacement: "触发")]

        let output = try await pipeline.process(clip: clip, settings: settings, context: nil, apiKey: "key-123")
        #expect(output.text == "本地触发。")
        #expect(output.backend == .local)
    }
}

private struct StubTranscriptionProvider: TranscriptionProvider {
    let result: Result<TranscriptionResult, TranscriptionError>
    func transcribe(_ request: TranscriptionRequest, apiKey: String) async throws -> TranscriptionResult {
        try result.get()
    }
    func validateConnection(modelID: String, apiKey: String) async throws {}
}

private struct StubRefiner: TextRefinementProvider {
    let result: Result<String, Error>
    func refine(
        transcript: String,
        selectedText: String?,
        appStyle: AppContextStyle,
        vocabulary: [String],
        apiKey: String
    ) async throws -> String {
        try result.get()
    }
}

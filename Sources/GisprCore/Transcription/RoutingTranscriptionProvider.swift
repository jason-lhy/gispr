import Foundation

public struct RoutingTranscriptionProvider: TranscriptionProvider {
    private let gemini: TranscriptionProvider
    private let local: TranscriptionProvider

    public init(gemini: TranscriptionProvider, local: TranscriptionProvider) {
        self.gemini = gemini
        self.local = local
    }

    public func transcribe(_ request: TranscriptionRequest, apiKey: String) async throws -> TranscriptionResult {
        let routed = try await EngineFallbackRouter.route(
            mode: request.engineMode,
            apiKey: apiKey,
            runGemini: { key in
                try await gemini.transcribe(request, apiKey: key)
            },
            runLocal: {
                try await local.transcribe(request, apiKey: "")
            }
        )

        return TranscriptionResult(
            text: routed.value.text,
            modelID: routed.value.modelID,
            latencySeconds: routed.value.latencySeconds,
            backend: routed.backend,
            usedFallback: routed.usedFallback
        )
    }

    public func validateConnection(modelID: String, apiKey: String) async throws {
        try await gemini.validateConnection(modelID: modelID, apiKey: apiKey)
    }
}

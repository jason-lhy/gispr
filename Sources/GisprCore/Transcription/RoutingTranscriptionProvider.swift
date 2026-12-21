import Foundation

public struct RoutingTranscriptionProvider: TranscriptionProvider {
    private let gemini: TranscriptionProvider
    private let local: TranscriptionProvider

    public init(gemini: TranscriptionProvider, local: TranscriptionProvider) {
        self.gemini = gemini
        self.local = local
    }

    public func transcribe(_ request: TranscriptionRequest, apiKey: String) async throws -> TranscriptionResult {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)

        switch request.engineMode {
        case .geminiOnly:
            return try await gemini.transcribe(request, apiKey: trimmedKey)

        case .localOnly:
            let result = try await local.transcribe(request, apiKey: "")
            return TranscriptionResult(
                text: result.text,
                modelID: result.modelID,
                latencySeconds: result.latencySeconds,
                backend: .local,
                usedFallback: false
            )

        case .geminiWithLocalFallback:
            guard !trimmedKey.isEmpty else {
                do {
                    let localResult = try await local.transcribe(request, apiKey: "")
                    return TranscriptionResult(
                        text: localResult.text,
                        modelID: localResult.modelID,
                        latencySeconds: localResult.latencySeconds,
                        backend: .local,
                        usedFallback: true
                    )
                } catch TranscriptionError.localModelNotReady {
                    throw TranscriptionError.missingAPIKey
                }
            }

            do {
                let geminiResult = try await gemini.transcribe(request, apiKey: trimmedKey)
                return TranscriptionResult(
                    text: geminiResult.text,
                    modelID: geminiResult.modelID,
                    latencySeconds: geminiResult.latencySeconds,
                    backend: .gemini,
                    usedFallback: false
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch TranscriptionError.emptyTranscript {
                throw TranscriptionError.emptyTranscript
            } catch let primaryError {
                do {
                    let localResult = try await local.transcribe(request, apiKey: "")
                    return TranscriptionResult(
                        text: localResult.text,
                        modelID: localResult.modelID,
                        latencySeconds: localResult.latencySeconds,
                        backend: .local,
                        usedFallback: true
                    )
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    throw primaryError
                }
            }
        }
    }

    public func validateConnection(modelID: String, apiKey: String) async throws {
        try await gemini.validateConnection(modelID: modelID, apiKey: apiKey)
    }
}

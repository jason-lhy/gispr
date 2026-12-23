import Foundation
import GisprCore

struct WhisperKitTranscriptionProvider: TranscriptionProvider {
    let localModels: LocalModelManager

    func transcribe(_ request: TranscriptionRequest, apiKey: String) async throws -> TranscriptionResult {
        let samples = WAVEncoder.decodePCM16MonoToFloats(request.audio.wavData)
        guard !samples.isEmpty else {
            throw TranscriptionError.emptyTranscript
        }

        let startedAt = Date().timeIntervalSince1970
        let joined: String
        do {
            joined = try await localModels.transcribeSamples(
                samples,
                variant: request.localModelVariant,
                customVocabulary: request.customVocabulary
            )
        } catch let error as TranscriptionError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw TranscriptionError.networkError("Local transcription failed: \(error.localizedDescription)")
        }
        let latency = max(0, Date().timeIntervalSince1970 - startedAt)

        let cleaned = TextPostProcessor.clean(joined)
        guard !cleaned.isEmpty else {
            throw TranscriptionError.emptyTranscript
        }

        return TranscriptionResult(
            text: cleaned,
            modelID: request.localModelVariant,
            latencySeconds: latency,
            backend: .local,
            usedFallback: false
        )
    }

    func validateConnection(modelID: String, apiKey: String) async throws {}
}

extension WhisperKitTranscriptionProvider: LocalMeetingSegmentProvider {
    func transcribeSegments(
        wavURL: URL,
        variant: String,
        customVocabulary: [String]
    ) async throws -> [TimedTranscriptPiece] {
        let data = try Data(contentsOf: wavURL)
        let samples = WAVEncoder.decodePCM16MonoToFloats(data)
        guard !samples.isEmpty else { return [] }

        do {
            return try await localModels.transcribeSamplesWithTimestamps(
                samples,
                variant: variant,
                customVocabulary: customVocabulary
            )
        } catch let error as TranscriptionError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw TranscriptionError.networkError("Local transcription failed: \(error.localizedDescription)")
        }
    }
}

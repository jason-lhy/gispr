import Foundation

struct RoutedOutcome<Value: Sendable>: Sendable {
    let value: Value
    let backend: TranscriptionBackend
    let usedFallback: Bool
}

enum EngineFallbackRouter {
    static func route<Value: Sendable>(
        isolation: isolated (any Actor)? = #isolation,
        mode: TranscriptionEngineMode,
        apiKey: String,
        runGemini: (String) async throws -> Value,
        runLocal: () async throws -> Value
    ) async throws -> RoutedOutcome<Value> {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)

        switch mode {
        case .geminiOnly:
            let value = try await runGemini(trimmedKey)
            return RoutedOutcome(value: value, backend: .gemini, usedFallback: false)

        case .localOnly:
            let value = try await runLocal()
            return RoutedOutcome(value: value, backend: .local, usedFallback: false)

        case .geminiWithLocalFallback:
            guard !trimmedKey.isEmpty else {
                do {
                    let value = try await runLocal()
                    return RoutedOutcome(value: value, backend: .local, usedFallback: true)
                } catch is CancellationError {
                    throw CancellationError()
                } catch TranscriptionError.localModelNotReady {
                    throw TranscriptionError.missingAPIKey
                }
            }

            do {
                let value = try await runGemini(trimmedKey)
                return RoutedOutcome(value: value, backend: .gemini, usedFallback: false)
            } catch is CancellationError {
                throw CancellationError()
            } catch TranscriptionError.emptyTranscript {
                throw TranscriptionError.emptyTranscript
            } catch let primaryError {
                do {
                    let value = try await runLocal()
                    return RoutedOutcome(value: value, backend: .local, usedFallback: true)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    throw primaryError
                }
            }
        }
    }
}

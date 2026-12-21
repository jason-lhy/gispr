import Foundation

public struct DictationOutput: Equatable, Sendable {
    public let text: String
    public let modelID: String
    public let latencySeconds: TimeInterval
    public let backend: TranscriptionBackend
    public let usedFallback: Bool

    public init(
        text: String,
        modelID: String,
        latencySeconds: TimeInterval,
        backend: TranscriptionBackend,
        usedFallback: Bool
    ) {
        self.text = text
        self.modelID = modelID
        self.latencySeconds = latencySeconds
        self.backend = backend
        self.usedFallback = usedFallback
    }
}

public struct DictationPipeline: Sendable {
    private let provider: TranscriptionProvider
    private let refiner: TextRefinementProvider?

    public init(
        provider: TranscriptionProvider,
        refiner: TextRefinementProvider? = nil
    ) {
        self.provider = provider
        self.refiner = refiner
    }

    public func process(
        clip: AudioClip,
        settings: AppSettings,
        context: ActiveAppContext?,
        apiKey: String
    ) async throws -> DictationOutput {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if settings.engineMode == .geminiOnly && trimmedKey.isEmpty {
            throw TranscriptionError.missingAPIKey
        }

        let request = TranscriptionRequest(
            audio: clip,
            modelID: settings.resolvedModelID,
            usesDedicatedTranscribeConfig: settings.usesDedicatedTranscribeConfig,
            customVocabulary: settings.normalizedVocabulary,
            engineMode: settings.engineMode,
            localModelVariant: settings.localModelPreset.variantID
        )

        let result = try await provider.transcribe(request, apiKey: trimmedKey)
        try Task.checkCancellation()

        let effectiveStyle = settings.adaptStyleToFrontmostApp ? (context?.style ?? .neutral) : .neutral
        let selectedText = settings.enableSelectionCommandMode
            ? Self.sanitizedSelection(context?.selectedText)
            : nil

        var candidateText = result.text
        if let refiner, !trimmedKey.isEmpty {
            let shouldRefine = selectedText != nil
                || (result.backend == .local && settings.polishLocalWithGemini)
            if shouldRefine,
               let refined = try? await refiner.refine(
                   transcript: result.text,
                   selectedText: selectedText,
                   appStyle: effectiveStyle,
                   vocabulary: settings.normalizedVocabulary,
                   apiKey: trimmedKey
               ),
               !refined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                candidateText = refined
            }
        }
        try Task.checkCancellation()

        let formattedText = TextPostProcessor.format(
            candidateText,
            snippets: settings.snippets,
            autoSpaceCJKAndLatin: settings.autoSpaceCJKAndLatin,
            stripTrailingPeriodForShortText: settings.stripTrailingPeriodForShortText,
            appStyle: effectiveStyle
        )
        guard !formattedText.isEmpty else {
            throw TranscriptionError.emptyTranscript
        }

        return DictationOutput(
            text: formattedText,
            modelID: result.modelID,
            latencySeconds: result.latencySeconds,
            backend: result.backend,
            usedFallback: result.usedFallback
        )
    }

    public func validateConnection(modelID: String, apiKey: String) async throws {
        try await provider.validateConnection(modelID: modelID, apiKey: apiKey)
    }

    public static func sanitizedSelection(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              trimmed.count >= 2,
              trimmed.count <= 8_000 else {
            return nil
        }
        return trimmed
    }
}

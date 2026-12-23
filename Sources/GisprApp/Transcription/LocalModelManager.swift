import Foundation
import GisprCore
import Observation
import WhisperKit

@MainActor
@Observable
final class LocalModelManager {
    enum Status: Equatable {
        case idle
        case downloading(variant: String, progress: Double)
        case loading(variant: String, startedAt: Date)
        case ready(variant: String)
        case failed(message: String)
    }

    let modelsBaseURL: URL
    private(set) var downloadedVariants: Set<String> = []
    private(set) var loadedVariant: String?
    private(set) var status: Status = .idle

    @ObservationIgnored private var whisperKit: WhisperKit?
    @ObservationIgnored private var activeTask: Task<Void, Never>?

    init(modelsBaseURL: URL = JSONFileStore<AppSettings>.defaultDirectory().appendingPathComponent("Models", isDirectory: true)) {
        self.modelsBaseURL = modelsBaseURL
        refreshDownloadedModels()
    }

    func isDownloaded(_ variant: String) -> Bool {
        downloadedVariants.contains(variant)
    }

    func isLoaded(_ variant: String) -> Bool {
        loadedVariant == variant && whisperKit != nil
    }

    var isBusy: Bool {
        switch status {
        case .downloading, .loading: true
        case .idle, .ready, .failed: false
        }
    }

    func refreshDownloadedModels() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: modelsBaseURL.path) else {
            downloadedVariants = []
            return
        }

        var found = Set<String>()
        for preset in LocalWhisperModelPreset.allCases {
            if modelFolderURL(for: preset.variantID) != nil {
                found.insert(preset.variantID)
            }
        }
        downloadedVariants = found
    }

    func modelFolderURL(for variant: String) -> URL? {
        let fm = FileManager.default
        let standardPath = modelsBaseURL
            .appendingPathComponent("models/argmaxinc/whisperkit-coreml/\(variant)", isDirectory: true)
        if isCompleteModelFolder(standardPath) {
            return standardPath
        }

        guard let enumerator = fm.enumerator(
            at: modelsBaseURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        for case let url as URL in enumerator {
            guard url.lastPathComponent == variant, isCompleteModelFolder(url) else {
                continue
            }
            return url
        }
        return nil
    }

    func downloadAndLoad(variant: String) async {
        guard !isBusy else { return }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try FileManager.default.createDirectory(at: self.modelsBaseURL, withIntermediateDirectories: true)
                self.status = .downloading(variant: variant, progress: 0)

                let downloadedFolder = try await WhisperKit.download(
                    variant: variant,
                    downloadBase: self.modelsBaseURL,
                    progressCallback: { [weak self] progress in
                        let fraction = progress.fractionCompleted
                        Task { @MainActor [weak self] in
                            guard let self, case .downloading(let active, _) = self.status, active == variant else { return }
                            self.status = .downloading(variant: variant, progress: fraction)
                        }
                    }
                )

                try Task.checkCancellation()
                self.refreshDownloadedModels()
                _ = try await self.loadFromFolder(variant: variant, folder: downloadedFolder)
            } catch is CancellationError {
                self.refreshDownloadedModels()
                self.status = .idle
            } catch {
                self.refreshDownloadedModels()
                self.status = .failed(message: error.localizedDescription)
            }
            self.activeTask = nil
        }
        activeTask = task
        await task.value
    }

    func cancelActiveOperation() {
        activeTask?.cancel()
        activeTask = nil
        if isBusy {
            status = .idle
        }
    }

    func transcribeSamples(
        _ samples: [Float],
        variant: String,
        customVocabulary: [String]
    ) async throws -> String {
        let kit = try await loadIfDownloaded(variant: variant)
        let detectedLanguage = try? await kit.detectLangauge(audioArray: samples).language

        var promptTokens: [Int]?
        if let tokenizer = kit.tokenizer,
           let prompt = TextPostProcessor.whisperConditioningPrompt(
               language: detectedLanguage,
               vocabulary: customVocabulary
           ) {
            let encoded = tokenizer.encode(text: prompt)
                .filter { $0 < tokenizer.specialTokens.specialTokenBegin }
            if !encoded.isEmpty {
                promptTokens = encoded
            }
        }

        let options = DecodingOptions(
            task: .transcribe,
            language: detectedLanguage,
            temperature: 0.0,
            usePrefillPrompt: true,
            detectLanguage: detectedLanguage == nil,
            skipSpecialTokens: true,
            withoutTimestamps: true,
            wordTimestamps: false,
            promptTokens: promptTokens
        )

        let segments = try await kit.transcribe(audioArray: samples, decodeOptions: options)
        return segments.map(\.text).joined(separator: " ")
    }

    func transcribeSamplesWithTimestamps(
        _ samples: [Float],
        variant: String,
        customVocabulary: [String]
    ) async throws -> [TimedTranscriptPiece] {
        let kit = try await loadIfDownloaded(variant: variant)
        let detectedLanguage = try? await kit.detectLangauge(audioArray: samples).language

        var promptTokens: [Int]?
        if let tokenizer = kit.tokenizer,
           let prompt = TextPostProcessor.whisperConditioningPrompt(
               language: detectedLanguage,
               vocabulary: customVocabulary
           ) {
            let encoded = tokenizer.encode(text: prompt)
                .filter { $0 < tokenizer.specialTokens.specialTokenBegin }
            if !encoded.isEmpty {
                promptTokens = encoded
            }
        }

        let options = DecodingOptions(
            task: .transcribe,
            language: detectedLanguage,
            temperature: 0.0,
            usePrefillPrompt: true,
            detectLanguage: detectedLanguage == nil,
            skipSpecialTokens: true,
            withoutTimestamps: false,
            wordTimestamps: false,
            promptTokens: promptTokens
        )

        let results = try await kit.transcribe(audioArray: samples, decodeOptions: options)
        return results.flatMap(\.segments).compactMap { segment in
            guard segment.noSpeechProb <= 0.75 else { return nil }
            let cleaned = TextPostProcessor.clean(segment.text)
            guard !cleaned.isEmpty else { return nil }
            return TimedTranscriptPiece(
                startSeconds: TimeInterval(segment.start),
                endSeconds: TimeInterval(segment.end),
                text: cleaned
            )
        }
    }

    func loadIfDownloaded(variant: String) async throws -> WhisperKit {
        if let whisperKit, loadedVariant == variant {
            return whisperKit
        }
        guard let folder = modelFolderURL(for: variant) else {
            throw TranscriptionError.localModelNotReady(
                "Local model not downloaded. Download it in Settings → API & Model."
            )
        }
        return try await loadFromFolder(variant: variant, folder: folder)
    }

    func loadSelected(variant: String) async {
        guard !isBusy else { return }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                _ = try await self.loadIfDownloaded(variant: variant)
            } catch is CancellationError {
                self.status = .idle
            } catch {
                self.status = .failed(message: error.localizedDescription)
            }
            self.activeTask = nil
        }
        activeTask = task
        await task.value
    }

    func unloadModel() async {
        if let existing = whisperKit {
            await existing.unloadModels()
        }
        whisperKit = nil
        loadedVariant = nil
        status = .idle
    }

    func deleteModel(variant: String) async {
        if loadedVariant == variant {
            await unloadModel()
        }
        if let folder = modelFolderURL(for: variant) {
            try? FileManager.default.removeItem(at: folder)
        }
        refreshDownloadedModels()
        if case .failed = status {
            status = .idle
        }
    }

    private func loadFromFolder(variant: String, folder: URL) async throws -> WhisperKit {
        if let existing = whisperKit {
            await existing.unloadModels()
            whisperKit = nil
            loadedVariant = nil
        }

        status = .loading(variant: variant, startedAt: Date())
        let config = WhisperKitConfig(
            downloadBase: modelsBaseURL,
            modelFolder: folder.path,
            tokenizerFolder: modelsBaseURL,
            computeOptions: ModelComputeOptions(
                melCompute: .cpuOnly,
                audioEncoderCompute: .cpuAndGPU,
                textDecoderCompute: .cpuAndGPU
            ),
            verbose: false,
            logLevel: .error,
            prewarm: false,
            load: true,
            download: false
        )
        let kit = try await WhisperKit(config)
        whisperKit = kit
        loadedVariant = variant
        downloadedVariants.insert(variant)
        status = .ready(variant: variant)
        return kit
    }

    private func isCompleteModelFolder(_ folder: URL) -> Bool {
        let fm = FileManager.default
        let encoder = folder.appendingPathComponent("AudioEncoder.mlmodelc").path
        let decoder = folder.appendingPathComponent("TextDecoder.mlmodelc").path
        return fm.fileExists(atPath: encoder) && fm.fileExists(atPath: decoder)
    }
}

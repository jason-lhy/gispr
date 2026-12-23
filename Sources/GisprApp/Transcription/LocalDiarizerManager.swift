import ArgmaxCore
import CoreML
import Foundation
import GisprCore
import Observation
import SpeakerKit

@MainActor
@Observable
final class LocalDiarizerManager {
    enum Status: Equatable {
        case idle
        case downloading(progress: Double)
        case loading(startedAt: Date)
        case ready
        case failed(message: String)
    }

    let modelsBaseURL: URL
    private(set) var isDownloaded: Bool = false
    private(set) var isLoaded: Bool = false
    private(set) var status: Status = .idle

    @ObservationIgnored private var speakerKit: SpeakerKit?
    @ObservationIgnored private var activeTask: Task<Void, Never>?

    init(modelsBaseURL: URL = JSONFileStore<AppSettings>.defaultDirectory().appendingPathComponent("Models", isDirectory: true)) {
        self.modelsBaseURL = modelsBaseURL
        refreshDownloadedState()
    }

    var isBusy: Bool {
        switch status {
        case .downloading, .loading: true
        case .idle, .ready, .failed: false
        }
    }

    var repoFolderURL: URL {
        modelsBaseURL.appendingPathComponent("models/argmaxinc/speakerkit-coreml", isDirectory: true)
    }

    private var segmenterModelInfo: ModelInfo {
        ModelInfo.segmenter(computeUnits: .cpuOnly)
    }

    private var embedderModelInfo: ModelInfo {
        ModelInfo.embedder(computeUnits: .cpuAndGPU)
    }

    private var pldaModelInfo: ModelInfo {
        ModelInfo.plda()
    }

    func refreshDownloadedState() {
        let root = repoFolderURL
        let hasSegmenter = folderContainsModelBundle(segmenterModelInfo.modelURL(baseURL: root))
        let hasEmbedder = folderContainsModelBundle(embedderModelInfo.modelURL(baseURL: root))
        let hasPLDA = folderContainsModelBundle(pldaModelInfo.modelURL(baseURL: root))
        isDownloaded = hasSegmenter && hasEmbedder && hasPLDA
    }

    func downloadAndLoad() async {
        guard !isBusy else { return }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try FileManager.default.createDirectory(at: self.modelsBaseURL, withIntermediateDirectories: true)
                self.status = .downloading(progress: 0)

                let config = PyannoteConfig(
                    downloadBase: self.modelsBaseURL.path,
                    download: true,
                    load: false,
                    verbose: false,
                    logLevel: .error
                )
                let diarizer = SpeakerKitDiarizer.pyannote(
                    config: config,
                    segmenterModelInfo: self.segmenterModelInfo,
                    embedderModelInfo: self.embedderModelInfo,
                    pldaModelInfo: self.pldaModelInfo
                )

                let progressHandler: @Sendable (Progress) -> Void = { [weak self] progress in
                    let fraction = progress.fractionCompleted
                    Task { @MainActor [weak self] in
                        guard let self, case .downloading = self.status else { return }
                        self.status = .downloading(progress: fraction)
                    }
                }
                try await (diarizer as ModelManager).downloadModels(progressCallback: progressHandler)

                try Task.checkCancellation()
                self.status = .loading(startedAt: Date())
                try await diarizer.loadModels()

                let kitConfig = PyannoteConfig(
                    downloadBase: self.modelsBaseURL.path,
                    download: false,
                    load: false,
                    verbose: false,
                    logLevel: .error,
                    diarizer: diarizer
                )
                let kit = try await SpeakerKit(kitConfig)
                self.speakerKit = kit
                self.refreshDownloadedState()
                self.isDownloaded = true
                self.isLoaded = true
                self.status = .ready
            } catch is CancellationError {
                self.refreshDownloadedState()
                self.status = .idle
            } catch {
                self.refreshDownloadedState()
                self.status = .failed(message: error.localizedDescription)
            }
            self.activeTask = nil
        }
        activeTask = task
        await task.value
    }

    func loadSelected() async {
        guard !isBusy else { return }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                _ = try await self.loadIfDownloaded()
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

    func loadIfDownloaded() async throws -> SpeakerKit {
        if let speakerKit, isLoaded {
            return speakerKit
        }
        refreshDownloadedState()
        guard isDownloaded else {
            throw SpeakerKitError.modelUnavailable("Speaker diarization model not downloaded.")
        }

        status = .loading(startedAt: Date())
        let config = PyannoteConfig(
            downloadBase: modelsBaseURL.path,
            modelFolder: repoFolderURL.path,
            download: false,
            load: false,
            verbose: false,
            logLevel: .error
        )
        let diarizer = SpeakerKitDiarizer.pyannote(
            config: config,
            segmenterModelInfo: segmenterModelInfo,
            embedderModelInfo: embedderModelInfo,
            pldaModelInfo: pldaModelInfo
        )
        try await diarizer.loadModels()

        let kitConfig = PyannoteConfig(
            downloadBase: modelsBaseURL.path,
            modelFolder: repoFolderURL.path,
            download: false,
            load: false,
            verbose: false,
            logLevel: .error,
            diarizer: diarizer
        )
        let kit = try await SpeakerKit(kitConfig)
        speakerKit = kit
        isLoaded = true
        status = .ready
        return kit
    }

    func unloadModels() async {
        if let existing = speakerKit {
            await existing.unloadModels()
        }
        speakerKit = nil
        isLoaded = false
        status = .idle
    }

    func deleteModels() async {
        await unloadModels()
        if FileManager.default.fileExists(atPath: repoFolderURL.path) {
            try? FileManager.default.removeItem(at: repoFolderURL)
        }
        refreshDownloadedState()
        if case .failed = status {
            status = .idle
        }
    }

    func cancelActiveOperation() {
        activeTask?.cancel()
        activeTask = nil
        if isBusy {
            status = .idle
        }
    }

    func diarizeSamples(
        _ samples: [Float],
        expectedSpeakerCount: Int?
    ) async throws -> [DiarizationSpan] {
        let kit = try await loadIfDownloaded()
        let options = PyannoteDiarizationOptions(numberOfSpeakers: expectedSpeakerCount)
        let result = try await kit.diarize(audioArray: samples, options: options)
        return result.segments.compactMap { segment in
            guard let speakerId = segment.speaker.speakerId else { return nil }
            return DiarizationSpan(
                startSeconds: TimeInterval(segment.startTime),
                endSeconds: TimeInterval(segment.endTime),
                speakerIndex: speakerId
            )
        }
    }

    private func folderContainsModelBundle(_ folder: URL) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: folder.path),
              let contents = try? fm.contentsOfDirectory(atPath: folder.path) else {
            return false
        }
        return contents.contains { $0.hasSuffix(".mlmodelc") || $0.hasSuffix(".mlpackage") }
    }
}

struct SpeakerKitDiarizerProvider: LocalSpeakerDiarizer {
    let diarizerManager: LocalDiarizerManager

    func diarize(
        wavURLs: [URL],
        expectedSpeakerCount: Int?
    ) async throws -> [DiarizationSpan] {
        let available = await MainActor.run { diarizerManager.isDownloaded }
        guard available else { return [] }

        var samples: [Float] = []
        for url in wavURLs {
            guard let data = try? Data(contentsOf: url) else { continue }
            samples.append(contentsOf: WAVEncoder.decodePCM16MonoToFloats(data))
        }
        guard !samples.isEmpty else { return [] }

        return try await diarizerManager.diarizeSamples(
            samples,
            expectedSpeakerCount: expectedSpeakerCount
        )
    }
}

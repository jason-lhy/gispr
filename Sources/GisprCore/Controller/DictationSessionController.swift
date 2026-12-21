import Foundation
import Observation

public enum InjectionOutcome: Equatable, Sendable {
    case pasted
    case copiedToClipboardOnly(reason: String)
}

public protocol AudioRecorderProtocol: Sendable {
    func startRecording(onLevel: @escaping @Sendable (Float) -> Void) throws
    func stopRecording() throws -> AudioClip
    func cancelRecording()
}

public protocol TextInjectorProtocol: Sendable {
    func inject(text: String, restoreClipboard: Bool) async -> InjectionOutcome
}

public protocol APIKeyReader: Sendable {
    func readAPIKey() -> String?
}

public protocol MediaPlaybackControllerProtocol: Sendable {
    func pauseIfPlaying() async -> Bool
    func resume() async
}

public enum SoundCue: Equatable, Sendable {
    case recordingStarted
    case recordingStopped
    case recordingCancelled
}

public protocol SoundCuePlayerProtocol: Sendable {
    func play(_ cue: SoundCue)
}

@MainActor
@Observable
public final class DictationSessionController {
    public private(set) var state: DictationState = .idle
    public private(set) var audioLevel: Float = 0
    public private(set) var settings: AppSettings
    public private(set) var history: [HistoryEntry]
    public private(set) var lastFailedDictation: FailedDictation?

    private let recorder: AudioRecorderProtocol
    private let provider: TranscriptionProvider
    private let injector: TextInjectorProtocol
    private let apiKeyReader: APIKeyReader
    private let settingsStore: SettingsStorage
    private let historyStore: HistoryStorage
    private let mediaController: MediaPlaybackControllerProtocol?
    private let soundPlayer: SoundCuePlayerProtocol?
    private let resetCompletedDelay: Duration
    private let resetFailedDelay: Duration
    private let minimumAudioDuration: TimeInterval
    private let minimumAudioRMS: Float

    private var hotkeyMachine = HotkeyStateMachine()
    private var resetTask: Task<Void, Never>?
    private var transcriptionTask: Task<Void, Never>?
    private var isMediaPausedByUs = false
    private var mediaWorkTask: Task<Void, Never>?

    public init(
        recorder: AudioRecorderProtocol,
        provider: TranscriptionProvider,
        injector: TextInjectorProtocol,
        apiKeyReader: APIKeyReader,
        settingsStore: SettingsStorage,
        historyStore: HistoryStorage,
        mediaController: MediaPlaybackControllerProtocol? = nil,
        soundPlayer: SoundCuePlayerProtocol? = nil,
        resetCompletedDelay: Duration = .milliseconds(1600),
        resetFailedDelay: Duration = .milliseconds(5000),
        minimumAudioDuration: TimeInterval = 0.2,
        minimumAudioRMS: Float = 0.003
    ) {
        self.recorder = recorder
        self.provider = provider
        self.injector = injector
        self.apiKeyReader = apiKeyReader
        self.settingsStore = settingsStore
        self.historyStore = historyStore
        self.mediaController = mediaController
        self.soundPlayer = soundPlayer
        self.resetCompletedDelay = resetCompletedDelay
        self.resetFailedDelay = resetFailedDelay
        self.minimumAudioDuration = minimumAudioDuration
        self.minimumAudioRMS = minimumAudioRMS
        self.settings = settingsStore.load()
        self.history = historyStore.load()
    }

    public func handleHotkeyEvent(_ event: HotkeyEvent) {
        let action = hotkeyMachine.handle(event)
        switch action {
        case .none:
            break
        case .startRecording(let mode):
            startRecording(mode: mode)
        case .stopAndTranscribe:
            stopAndTranscribe()
        case .cancelRecording:
            cancel()
        }
    }

    public func toggleHandsFreeRecording() {
        switch state {
        case .recording:
            hotkeyMachine.reset()
            stopAndTranscribe()
        case .idle, .completed, .failed:
            hotkeyMachine.enterHandsFreeFromUI()
            startRecording(mode: .handsFree)
        case .transcribing, .injecting:
            break
        }
    }

    public func stopFromUI() {
        guard case .recording = state else { return }
        hotkeyMachine.reset()
        stopAndTranscribe()
    }

    public func cancel() {
        let wasRecording: Bool
        if case .recording = state {
            wasRecording = true
        } else {
            wasRecording = false
        }
        resetTask?.cancel()
        resetTask = nil
        transcriptionTask?.cancel()
        transcriptionTask = nil
        recorder.cancelRecording()
        audioLevel = 0
        hotkeyMachine.reset()
        state = .idle
        if wasRecording {
            playCueIfEnabled(.recordingCancelled)
        }
        resumeMediaIfNeeded()
    }

    public func updateSettings(_ newSettings: AppSettings) {
        settings = newSettings
        try? settingsStore.save(newSettings)
    }

    public func setEngineMode(_ mode: TranscriptionEngineMode) {
        guard settings.engineMode != mode else { return }
        var updated = settings
        updated.engineMode = mode
        updateSettings(updated)
    }

    public func clearHistory() {
        history = []
        try? historyStore.clear()
    }

    public func deleteHistoryEntry(id: UUID) {
        if let updated = try? historyStore.delete(id: id) {
            history = updated
        } else {
            history.removeAll { $0.id == id }
        }
    }

    public func retryLastFailedDictation() {
        guard let failed = lastFailedDictation else { return }
        switch state {
        case .recording, .transcribing, .injecting:
            return
        case .idle, .completed, .failed:
            break
        }
        resetTask?.cancel()
        resetTask = nil
        transcribeClip(failed.clip)
    }

    public func dismissFailedDictation() {
        lastFailedDictation = nil
    }

    public func testConnection() async throws {
        guard let apiKey = apiKeyReader.readAPIKey(), !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TranscriptionError.missingAPIKey
        }
        try await provider.validateConnection(modelID: settings.resolvedModelID, apiKey: apiKey)
    }

    public func waitForPendingWork() async {
        await transcriptionTask?.value
        await mediaWorkTask?.value
    }

    private func startRecording(mode: RecordingMode) {
        switch state {
        case .transcribing, .injecting:
            hotkeyMachine.reset()
            return
        case .recording:
            return
        case .idle, .completed, .failed:
            break
        }

        resetTask?.cancel()
        resetTask = nil

        if settings.engineMode == .geminiOnly, !hasAPIKey() {
            hotkeyMachine.reset()
            showFailure(TranscriptionError.missingAPIKey.localizedDescription)
            return
        }

        do {
            try recorder.startRecording { [weak self] level in
                Task { @MainActor [weak self] in
                    guard let self, case .recording = self.state else { return }
                    self.audioLevel = level
                }
            }
            audioLevel = 0
            state = .recording(mode: mode, startedAt: Date())
            playCueIfEnabled(.recordingStarted)
            beginMediaPauseIfNeeded()
        } catch {
            hotkeyMachine.reset()
            showFailure("Microphone error: \(error.localizedDescription)")
        }
    }

    private func stopAndTranscribe() {
        guard case .recording = state else { return }

        let clip: AudioClip
        do {
            clip = try recorder.stopRecording()
        } catch {
            audioLevel = 0
            showFailure("Recording failed: \(error.localizedDescription)")
            resumeMediaIfNeeded()
            return
        }

        audioLevel = 0
        playCueIfEnabled(.recordingStopped)

        guard clip.durationSeconds >= minimumAudioDuration, clip.wavData.count > 44 else {
            state = .idle
            resumeMediaIfNeeded()
            return
        }

        if let rms = WAVEncoder.rmsLevel(ofWAVData: clip.wavData), rms < minimumAudioRMS {
            state = .idle
            resumeMediaIfNeeded()
            return
        }

        transcribeClip(clip)
        resumeMediaIfNeeded()
    }

    private func transcribeClip(_ clip: AudioClip) {
        let currentSettings = settings
        let apiKey = (apiKeyReader.readAPIKey() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if currentSettings.engineMode == .geminiOnly && apiKey.isEmpty {
            let message = TranscriptionError.missingAPIKey.localizedDescription
            lastFailedDictation = FailedDictation(clip: clip, errorMessage: message)
            showFailure(message)
            return
        }

        let request = TranscriptionRequest(
            audio: clip,
            modelID: currentSettings.resolvedModelID,
            usesDedicatedTranscribeConfig: currentSettings.usesDedicatedTranscribeConfig,
            customVocabulary: currentSettings.normalizedVocabulary,
            engineMode: currentSettings.engineMode,
            localModelVariant: currentSettings.localModelPreset.variantID
        )

        state = .transcribing(audioDuration: clip.durationSeconds)

        transcriptionTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await self.provider.transcribe(request, apiKey: apiKey)
                guard !Task.isCancelled else { return }

                let formattedText = TextPostProcessor.format(
                    result.text,
                    snippets: currentSettings.snippets,
                    autoSpaceCJKAndLatin: currentSettings.autoSpaceCJKAndLatin,
                    stripTrailingPeriodForShortText: currentSettings.stripTrailingPeriodForShortText
                )
                guard !formattedText.isEmpty else {
                    throw TranscriptionError.emptyTranscript
                }

                self.lastFailedDictation = nil
                self.state = .injecting(text: formattedText)
                let outcome = await self.injector.inject(
                    text: formattedText,
                    restoreClipboard: currentSettings.restoreClipboardAfterPaste
                )
                guard !Task.isCancelled else { return }

                let entry = HistoryEntry(
                    text: formattedText,
                    modelID: result.modelID,
                    backend: result.backend,
                    audioDurationSeconds: clip.durationSeconds,
                    latencySeconds: result.latencySeconds
                )
                if let updated = try? self.historyStore.append(entry, maxEntries: currentSettings.maxHistoryEntries) {
                    self.history = updated
                } else {
                    self.history.insert(entry, at: 0)
                }

                let copiedOnly: Bool
                switch outcome {
                case .pasted: copiedOnly = false
                case .copiedToClipboardOnly: copiedOnly = true
                }

                self.state = .completed(
                    text: formattedText,
                    copiedOnly: copiedOnly,
                    latencySeconds: result.latencySeconds,
                    backend: result.backend,
                    usedFallback: result.usedFallback
                )
                self.scheduleReset(after: self.resetCompletedDelay)
            } catch is CancellationError {
                self.state = .idle
            } catch TranscriptionError.emptyTranscript {
                self.lastFailedDictation = nil
                self.showFailure(TranscriptionError.emptyTranscript.localizedDescription)
            } catch {
                let message = error.localizedDescription
                self.lastFailedDictation = FailedDictation(clip: clip, errorMessage: message)
                self.showFailure(message)
            }
        }
    }

    private func hasAPIKey() -> Bool {
        guard let apiKey = apiKeyReader.readAPIKey() else { return false }
        return !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func playCueIfEnabled(_ cue: SoundCue) {
        guard settings.playSoundCues else { return }
        soundPlayer?.play(cue)
    }

    private func beginMediaPauseIfNeeded() {
        guard settings.pauseMediaDuringDictation, let mediaController else { return }
        let previous = mediaWorkTask
        mediaWorkTask = Task { @MainActor [weak self] in
            await previous?.value
            guard let self else { return }
            guard case .recording = self.state else { return }
            guard !self.isMediaPausedByUs else { return }
            let paused = await mediaController.pauseIfPlaying()
            if paused {
                if case .recording = self.state {
                    self.isMediaPausedByUs = true
                } else {
                    await mediaController.resume()
                }
            }
        }
    }

    private func resumeMediaIfNeeded() {
        guard let mediaController else { return }
        let previous = mediaWorkTask
        mediaWorkTask = Task { @MainActor [weak self] in
            await previous?.value
            guard let self else { return }
            if case .recording = self.state { return }
            guard self.isMediaPausedByUs else { return }
            self.isMediaPausedByUs = false
            await mediaController.resume()
        }
    }

    private func showFailure(_ message: String) {
        state = .failed(message: message)
        scheduleReset(after: resetFailedDelay)
    }

    private func scheduleReset(after delay: Duration) {
        resetTask?.cancel()
        resetTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled else { return }
            switch self.state {
            case .completed, .failed:
                self.state = .idle
            case .idle, .recording, .transcribing, .injecting:
                break
            }
        }
    }
}

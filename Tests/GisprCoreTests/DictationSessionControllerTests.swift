import Foundation
import Testing
@testable import GisprCore

@MainActor
struct DictationSessionControllerTests {
    @Test func pushToTalkTranscribesPastesAndSavesHistory() async {
        let clip = AudioClip(wavData: Data(repeating: 1, count: 100), durationSeconds: 1.2)
        let recorder = FakeRecorder(clipToReturn: clip)
        let provider = FakeProvider(result: .success(TranscriptionResult(text: "Hello Gispr", modelID: "gemini-transcribe-1", latencySeconds: 0.42)))
        let injector = FakeInjector(outcome: .pasted)
        let controller = makeController(recorder: recorder, provider: provider, injector: injector, apiKey: "key-123")

        controller.handleHotkeyEvent(.hotkeyDown(at: 1.0))
        #expect(recorder.startCount == 1)
        if case .recording(let mode, _) = controller.state {
            #expect(mode == .pushToTalk)
        } else {
            Issue.record("Expected recording state")
        }

        controller.handleHotkeyEvent(.hotkeyUp(at: 2.0))
        await controller.waitForPendingWork()

        #expect(injector.injectedTexts == ["Hello Gispr"])
        #expect(injector.restoreFlags == [true])
        #expect(controller.history.count == 1)
        #expect(controller.history.first?.text == "Hello Gispr")
        #expect(controller.state == .completed(text: "Hello Gispr", copiedOnly: false, latencySeconds: 0.42, backend: .gemini, usedFallback: false))
    }

    @Test func accessibilityFallbackReportsCopiedOnly() async {
        let clip = AudioClip(wavData: Data(repeating: 1, count: 100), durationSeconds: 1.0)
        let controller = makeController(
            recorder: FakeRecorder(clipToReturn: clip),
            provider: FakeProvider(result: .success(TranscriptionResult(text: "Copied text", modelID: "gemini-transcribe-1", latencySeconds: 0.3))),
            injector: FakeInjector(outcome: .copiedToClipboardOnly(reason: "No accessibility")),
            apiKey: "key-123"
        )

        controller.handleHotkeyEvent(.hotkeyDown(at: 1.0))
        controller.handleHotkeyEvent(.hotkeyUp(at: 1.8))
        await controller.waitForPendingWork()

        #expect(controller.state == .completed(text: "Copied text", copiedOnly: true, latencySeconds: 0.3, backend: .gemini, usedFallback: false))
    }

    @Test func escapeCancelSkipsTranscription() async {
        let clip = AudioClip(wavData: Data(repeating: 1, count: 100), durationSeconds: 1.0)
        let recorder = FakeRecorder(clipToReturn: clip)
        let provider = FakeProvider(result: .success(TranscriptionResult(text: "Should not run", modelID: "gemini-transcribe-1", latencySeconds: 0.2)))
        let controller = makeController(recorder: recorder, provider: provider, injector: FakeInjector(outcome: .pasted), apiKey: "key-123")

        controller.handleHotkeyEvent(.hotkeyDown(at: 1.0))
        controller.handleHotkeyEvent(.escapePressed)
        await controller.waitForPendingWork()

        #expect(recorder.cancelCount == 1)
        #expect(provider.callCount == 0)
        #expect(controller.state == .idle)
    }

    @Test func missingAPIKeyShowsFailureWithoutRecording() {
        let recorder = FakeRecorder(clipToReturn: AudioClip(wavData: Data(repeating: 1, count: 100), durationSeconds: 1.0))
        let controller = makeController(
            recorder: recorder,
            provider: FakeProvider(result: .failure(.emptyTranscript)),
            injector: FakeInjector(outcome: .pasted),
            apiKey: nil
        )

        controller.handleHotkeyEvent(.hotkeyDown(at: 1.0))
        #expect(recorder.startCount == 0)
        #expect(controller.state == .failed(message: TranscriptionError.missingAPIKey.localizedDescription))
    }

    @Test func localOnlyModeRecordsWithoutGeminiAPIKey() async {
        let clip = AudioClip(wavData: Data(repeating: 1, count: 100), durationSeconds: 1.0)
        let recorder = FakeRecorder(clipToReturn: clip)
        let provider = FakeProvider(result: .success(TranscriptionResult(text: "Local note", modelID: "small", latencySeconds: 0.35, backend: .local)))
        let controller = makeController(recorder: recorder, provider: provider, injector: FakeInjector(outcome: .pasted), apiKey: nil)
        controller.setEngineMode(.localOnly)

        controller.handleHotkeyEvent(.hotkeyDown(at: 1.0))
        controller.handleHotkeyEvent(.hotkeyUp(at: 2.0))
        await controller.waitForPendingWork()

        #expect(recorder.startCount == 1)
        #expect(controller.history.first?.backend == .local)
        #expect(controller.state == .completed(text: "Local note", copiedOnly: false, latencySeconds: 0.35, backend: .local, usedFallback: false))
    }

    @Test func shortAudioClipReturnsIdleWithoutCallingProvider() async {
        let clip = AudioClip(wavData: Data(repeating: 1, count: 100), durationSeconds: 0.1)
        let provider = FakeProvider(result: .success(TranscriptionResult(text: "Too short", modelID: "gemini-transcribe-1", latencySeconds: 0.1)))
        let controller = makeController(
            recorder: FakeRecorder(clipToReturn: clip),
            provider: provider,
            injector: FakeInjector(outcome: .pasted),
            apiKey: "key-123"
        )

        controller.handleHotkeyEvent(.hotkeyDown(at: 1.0))
        controller.handleHotkeyEvent(.hotkeyUp(at: 1.5))
        await controller.waitForPendingWork()

        #expect(provider.callCount == 0)
        #expect(controller.state == .idle)
    }

    @Test func providerFailureSetsFailedState() async {
        let clip = AudioClip(wavData: Data(repeating: 1, count: 100), durationSeconds: 1.0)
        let controller = makeController(
            recorder: FakeRecorder(clipToReturn: clip),
            provider: FakeProvider(result: .failure(.rateLimited("Slow down"))),
            injector: FakeInjector(outcome: .pasted),
            apiKey: "key-123"
        )

        controller.handleHotkeyEvent(.hotkeyDown(at: 1.0))
        controller.handleHotkeyEvent(.hotkeyUp(at: 1.5))
        await controller.waitForPendingWork()

        #expect(controller.state == .failed(message: TranscriptionError.rateLimited("Slow down").localizedDescription))
        #expect(controller.lastFailedDictation?.clip == clip)
    }

    @Test func providerFailureRetainsAudioAndRetrySucceeds() async {
        let clip = AudioClip(wavData: Data(repeating: 7, count: 120), durationSeconds: 1.5)
        let provider = FakeProvider(result: .failure(.networkError("Offline")))
        let injector = FakeInjector(outcome: .pasted)
        let controller = makeController(
            recorder: FakeRecorder(clipToReturn: clip),
            provider: provider,
            injector: injector,
            apiKey: "key-123"
        )

        controller.handleHotkeyEvent(.hotkeyDown(at: 1.0))
        controller.handleHotkeyEvent(.hotkeyUp(at: 2.0))
        await controller.waitForPendingWork()

        #expect(controller.lastFailedDictation?.clip == clip)

        provider.result = .success(TranscriptionResult(text: "Recovered note", modelID: "gemini-transcribe-1", latencySeconds: 0.5))
        controller.retryLastFailedDictation()
        await controller.waitForPendingWork()

        #expect(controller.lastFailedDictation == nil)
        #expect(injector.injectedTexts == ["Recovered note"])
        #expect(controller.history.count == 1)
        #expect(controller.state == .completed(text: "Recovered note", copiedOnly: false, latencySeconds: 0.5, backend: .gemini, usedFallback: false))
    }

    @Test func emptyTranscriptDoesNotRetainRetryableAudio() async {
        let clip = AudioClip(wavData: Data(repeating: 2, count: 100), durationSeconds: 1.0)
        let controller = makeController(
            recorder: FakeRecorder(clipToReturn: clip),
            provider: FakeProvider(result: .failure(.emptyTranscript)),
            injector: FakeInjector(outcome: .pasted),
            apiKey: "key-123"
        )

        controller.handleHotkeyEvent(.hotkeyDown(at: 1.0))
        controller.handleHotkeyEvent(.hotkeyUp(at: 2.0))
        await controller.waitForPendingWork()

        #expect(controller.lastFailedDictation == nil)
        #expect(controller.state == .failed(message: TranscriptionError.emptyTranscript.localizedDescription))
    }

    @Test func dismissFailedDictationClearsRetainedAudio() async {
        let clip = AudioClip(wavData: Data(repeating: 3, count: 100), durationSeconds: 1.0)
        let controller = makeController(
            recorder: FakeRecorder(clipToReturn: clip),
            provider: FakeProvider(result: .failure(.networkError("Timeout"))),
            injector: FakeInjector(outcome: .pasted),
            apiKey: "key-123"
        )

        controller.handleHotkeyEvent(.hotkeyDown(at: 1.0))
        controller.handleHotkeyEvent(.hotkeyUp(at: 2.0))
        await controller.waitForPendingWork()

        #expect(controller.lastFailedDictation != nil)
        controller.dismissFailedDictation()
        #expect(controller.lastFailedDictation == nil)
    }

    @Test func retryUsesUpdatedModelSettingsAfterModelFailure() async {
        let clip = AudioClip(wavData: Data(repeating: 4, count: 100), durationSeconds: 1.2)
        let provider = FakeProvider(result: .failure(.modelUnavailable(modelID: "gemini-transcribe-1", message: "Not found")))
        let controller = makeController(
            recorder: FakeRecorder(clipToReturn: clip),
            provider: provider,
            injector: FakeInjector(outcome: .pasted),
            apiKey: "key-123"
        )

        controller.handleHotkeyEvent(.hotkeyDown(at: 1.0))
        controller.handleHotkeyEvent(.hotkeyUp(at: 2.0))
        await controller.waitForPendingWork()

        var updated = controller.settings
        updated.modelPreset = .flashLite
        controller.updateSettings(updated)

        provider.result = .success(TranscriptionResult(text: "Retried on Flash", modelID: "gemini-3.5-flash-lite", latencySeconds: 0.4))
        controller.retryLastFailedDictation()
        await controller.waitForPendingWork()

        #expect(provider.lastRequestedModelID == "gemini-3.5-flash-lite")
        #expect(controller.history.first?.modelID == "gemini-3.5-flash-lite")
        #expect(controller.lastFailedDictation == nil)
    }

    @Test func pausesAndResumesMediaDuringPushToTalkWhenEnabled() async {
        let clip = AudioClip(wavData: Data(repeating: 5, count: 100), durationSeconds: 1.0)
        let media = FakeMediaController(wasPlaying: true)
        let controller = makeController(
            recorder: FakeRecorder(clipToReturn: clip),
            provider: FakeProvider(result: .success(TranscriptionResult(text: "Media test", modelID: "gemini-transcribe-1", latencySeconds: 0.2))),
            injector: FakeInjector(outcome: .pasted),
            apiKey: "key-123",
            mediaController: media,
            pauseMediaDuringDictation: true
        )

        controller.handleHotkeyEvent(.hotkeyDown(at: 1.0))
        await controller.waitForPendingWork()
        #expect(media.pauseCallCount == 1)
        #expect(media.resumeCallCount == 0)

        controller.handleHotkeyEvent(.hotkeyUp(at: 2.0))
        await controller.waitForPendingWork()
        #expect(media.pauseCallCount == 1)
        #expect(media.resumeCallCount == 1)
    }

    @Test func doesNotPauseMediaWhenSettingDisabled() async {
        let clip = AudioClip(wavData: Data(repeating: 5, count: 100), durationSeconds: 1.0)
        let media = FakeMediaController(wasPlaying: true)
        let controller = makeController(
            recorder: FakeRecorder(clipToReturn: clip),
            provider: FakeProvider(result: .success(TranscriptionResult(text: "No pause", modelID: "gemini-transcribe-1", latencySeconds: 0.2))),
            injector: FakeInjector(outcome: .pasted),
            apiKey: "key-123",
            mediaController: media,
            pauseMediaDuringDictation: false
        )

        controller.handleHotkeyEvent(.hotkeyDown(at: 1.0))
        controller.handleHotkeyEvent(.hotkeyUp(at: 2.0))
        await controller.waitForPendingWork()

        #expect(media.pauseCallCount == 0)
        #expect(media.resumeCallCount == 0)
    }

    @Test func doesNotResumeMediaWhenNothingWasPlaying() async {
        let clip = AudioClip(wavData: Data(repeating: 5, count: 100), durationSeconds: 1.0)
        let media = FakeMediaController(wasPlaying: false)
        let controller = makeController(
            recorder: FakeRecorder(clipToReturn: clip),
            provider: FakeProvider(result: .success(TranscriptionResult(text: "Silent", modelID: "gemini-transcribe-1", latencySeconds: 0.2))),
            injector: FakeInjector(outcome: .pasted),
            apiKey: "key-123",
            mediaController: media,
            pauseMediaDuringDictation: true
        )

        controller.handleHotkeyEvent(.hotkeyDown(at: 1.0))
        await controller.waitForPendingWork()
        controller.handleHotkeyEvent(.hotkeyUp(at: 2.0))
        await controller.waitForPendingWork()

        #expect(media.pauseCallCount == 1)
        #expect(media.resumeCallCount == 0)
    }

    @Test func resumesMediaWhenRecordingCancelledWithEscape() async {
        let clip = AudioClip(wavData: Data(repeating: 5, count: 100), durationSeconds: 1.0)
        let media = FakeMediaController(wasPlaying: true)
        let controller = makeController(
            recorder: FakeRecorder(clipToReturn: clip),
            provider: FakeProvider(result: .success(TranscriptionResult(text: "Cancelled", modelID: "gemini-transcribe-1", latencySeconds: 0.2))),
            injector: FakeInjector(outcome: .pasted),
            apiKey: "key-123",
            mediaController: media,
            pauseMediaDuringDictation: true
        )

        controller.handleHotkeyEvent(.hotkeyDown(at: 1.0))
        await controller.waitForPendingWork()
        #expect(media.pauseCallCount == 1)
        #expect(media.resumeCallCount == 0)

        controller.handleHotkeyEvent(.escapePressed)
        await controller.waitForPendingWork()
        #expect(media.resumeCallCount == 1)
        #expect(controller.state == .idle)
    }

    @Test func resumesMediaIfStopArrivesWhilePauseIsInFlight() async {
        let clip = AudioClip(wavData: Data(repeating: 5, count: 100), durationSeconds: 1.0)
        let media = FakeMediaController(wasPlaying: true, pauseDelay: .milliseconds(80))
        let controller = makeController(
            recorder: FakeRecorder(clipToReturn: clip),
            provider: FakeProvider(result: .success(TranscriptionResult(text: "Quick tap", modelID: "gemini-transcribe-1", latencySeconds: 0.2))),
            injector: FakeInjector(outcome: .pasted),
            apiKey: "key-123",
            mediaController: media,
            pauseMediaDuringDictation: true
        )

        controller.handleHotkeyEvent(.hotkeyDown(at: 1.0))
        try? await Task.sleep(for: .milliseconds(15))
        controller.handleHotkeyEvent(.hotkeyUp(at: 1.05))
        await controller.waitForPendingWork()

        #expect(media.pauseCallCount == 1)
        #expect(media.resumeCallCount == 1)
    }

    @Test func quickTapBeforePauseStartsSkipsMediaIPC() async {
        let clip = AudioClip(wavData: Data(repeating: 5, count: 100), durationSeconds: 1.0)
        let media = FakeMediaController(wasPlaying: true)
        let controller = makeController(
            recorder: FakeRecorder(clipToReturn: clip),
            provider: FakeProvider(result: .success(TranscriptionResult(text: "Tap", modelID: "gemini-transcribe-1", latencySeconds: 0.2))),
            injector: FakeInjector(outcome: .pasted),
            apiKey: "key-123",
            mediaController: media,
            pauseMediaDuringDictation: true
        )

        controller.handleHotkeyEvent(.hotkeyDown(at: 1.0))
        controller.handleHotkeyEvent(.hotkeyUp(at: 1.05))
        await controller.waitForPendingWork()

        #expect(media.pauseCallCount == 0)
        #expect(media.resumeCallCount == 0)
    }

    @Test func silentWAVClipSkipsTranscriptionAndResumesMedia() async {
        let silentWAV = WAVEncoder.encodePCM16Mono(samples: Array(repeating: 0, count: 16_000), sampleRate: 16_000)
        let clip = AudioClip(wavData: silentWAV, durationSeconds: 1.0)
        let provider = FakeProvider(result: .success(TranscriptionResult(text: "Should not run", modelID: "m", latencySeconds: 0.1)))
        let media = FakeMediaController(wasPlaying: true)
        let controller = makeController(
            recorder: FakeRecorder(clipToReturn: clip),
            provider: provider,
            injector: FakeInjector(outcome: .pasted),
            apiKey: "key-123",
            mediaController: media,
            pauseMediaDuringDictation: true
        )

        controller.handleHotkeyEvent(.hotkeyDown(at: 1.0))
        await controller.waitForPendingWork()
        controller.handleHotkeyEvent(.hotkeyUp(at: 2.0))
        await controller.waitForPendingWork()

        #expect(provider.callCount == 0)
        #expect(media.resumeCallCount == 1)
        #expect(controller.state == .idle)
    }

    @Test func deleteHistoryEntryRemovesSingleItem() async {
        let clip = AudioClip(wavData: Data(repeating: 1, count: 100), durationSeconds: 1.0)
        let provider = FakeProvider(result: .success(TranscriptionResult(text: "First", modelID: "m", latencySeconds: 0.1)))
        let controller = makeController(
            recorder: FakeRecorder(clipToReturn: clip),
            provider: provider,
            injector: FakeInjector(outcome: .pasted),
            apiKey: "key-123"
        )

        controller.handleHotkeyEvent(.hotkeyDown(at: 1.0))
        controller.handleHotkeyEvent(.hotkeyUp(at: 2.0))
        await controller.waitForPendingWork()

        provider.result = .success(TranscriptionResult(text: "Second", modelID: "m", latencySeconds: 0.1))
        controller.handleHotkeyEvent(.hotkeyDown(at: 3.0))
        controller.handleHotkeyEvent(.hotkeyUp(at: 4.0))
        await controller.waitForPendingWork()

        #expect(controller.history.map(\.text) == ["Second", "First"])
        let firstID = controller.history[1].id
        controller.deleteHistoryEntry(id: firstID)
        #expect(controller.history.map(\.text) == ["Second"])
    }

    @Test func playsSoundCuesAndAppliesFormattingRules() async {
        let clip = AudioClip(wavData: Data(repeating: 1, count: 100), durationSeconds: 1.0)
        let soundPlayer = FakeSoundCuePlayer()
        let injector = FakeInjector(outcome: .pasted)
        let controller = makeController(
            recorder: FakeRecorder(clipToReturn: clip),
            provider: FakeProvider(result: .success(TranscriptionResult(text: "按事件出发Gispr。", modelID: "m", latencySeconds: 0.2))),
            injector: injector,
            apiKey: "key-123",
            soundPlayer: soundPlayer
        )
        var updated = controller.settings
        updated.snippets = [TextSnippet(trigger: "出发", replacement: "触发")]
        updated.autoSpaceCJKAndLatin = true
        updated.stripTrailingPeriodForShortText = true
        controller.updateSettings(updated)

        controller.handleHotkeyEvent(.hotkeyDown(at: 1.0))
        controller.handleHotkeyEvent(.hotkeyUp(at: 2.0))
        await controller.waitForPendingWork()

        #expect(soundPlayer.played == [.recordingStarted, .recordingStopped])
        #expect(injector.injectedTexts == ["按事件触发 Gispr"])
        #expect(controller.history.first?.text == "按事件触发 Gispr")

        controller.handleHotkeyEvent(.hotkeyDown(at: 3.0))
        controller.handleHotkeyEvent(.escapePressed)
        #expect(soundPlayer.played == [.recordingStarted, .recordingStopped, .recordingStarted, .recordingCancelled])

        updated.playSoundCues = false
        controller.updateSettings(updated)
        controller.handleHotkeyEvent(.hotkeyDown(at: 5.0))
        controller.handleHotkeyEvent(.hotkeyUp(at: 6.0))
        await controller.waitForPendingWork()
        #expect(soundPlayer.played.count == 4)
    }

    @Test func commandModeRefinesSelectedTextAndTracksSelectionLength() async {
        let clip = AudioClip(wavData: Data(repeating: 1, count: 100), durationSeconds: 1.0)
        let context = ActiveAppContext(
            bundleIdentifier: "com.linear",
            appName: "Linear",
            selectedText: "fix login bug",
            isEditableFocus: true
        )
        let refiner = FakeTextRefiner(result: .success("Please fix the login bug."))
        let injector = FakeInjector(outcome: .pasted)
        let controller = makeController(
            recorder: FakeRecorder(clipToReturn: clip),
            provider: FakeProvider(result: .success(TranscriptionResult(text: "rewrite politely", modelID: "m", latencySeconds: 0.2))),
            injector: injector,
            apiKey: "key-123",
            contextProvider: FakeContextProvider(context: context),
            refiner: refiner
        )

        controller.handleHotkeyEvent(.hotkeyDown(at: 1.0))
        let deadline = ContinuousClock.now + .seconds(10)
        while controller.activeSelectionLength == 0, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(controller.activeSelectionLength == "fix login bug".count)

        controller.handleHotkeyEvent(.hotkeyUp(at: 2.0))
        await controller.waitForPendingWork()

        #expect(controller.activeSelectionLength == 0)
        #expect(refiner.callCount == 1)
        #expect(refiner.lastSelectedText == "fix login bug")
        #expect(injector.injectedTexts == ["Please fix the login bug."])
    }

    @Test func localPolishRefinesLocalTranscriptAndFallsBackOnError() async {
        let clip = AudioClip(wavData: Data(repeating: 1, count: 100), durationSeconds: 1.0)
        let refiner = FakeTextRefiner(result: .success("明天四点开会"))
        let injector = FakeInjector(outcome: .pasted)
        let controller = makeController(
            recorder: FakeRecorder(clipToReturn: clip),
            provider: FakeProvider(result: .success(TranscriptionResult(text: "嗯明天三点不对改四点开会", modelID: "small", latencySeconds: 0.2, backend: .local))),
            injector: injector,
            apiKey: "key-123",
            engineMode: .localOnly,
            refiner: refiner
        )
        var updated = controller.settings
        updated.polishLocalWithGemini = true
        controller.updateSettings(updated)

        controller.handleHotkeyEvent(.hotkeyDown(at: 1.0))
        controller.handleHotkeyEvent(.hotkeyUp(at: 2.0))
        await controller.waitForPendingWork()

        #expect(refiner.callCount == 1)
        #expect(injector.injectedTexts == ["明天四点开会"])

        refiner.result = .failure(TranscriptionError.networkError("Offline"))
        controller.handleHotkeyEvent(.hotkeyDown(at: 3.0))
        controller.handleHotkeyEvent(.hotkeyUp(at: 4.0))
        await controller.waitForPendingWork()

        #expect(injector.injectedTexts.last == "嗯明天三点不对改四点开会")
    }

    @Test func nonEditableFocusDisablesAutoPasteAndRepasteInjectsLastEntry() async {
        let clip = AudioClip(wavData: Data(repeating: 1, count: 100), durationSeconds: 1.0)
        let context = ActiveAppContext(bundleIdentifier: "com.apple.finder", appName: "Finder", selectedText: nil, isEditableFocus: false)
        let injector = FakeInjector(outcome: .pasted)
        let controller = makeController(
            recorder: FakeRecorder(clipToReturn: clip),
            provider: FakeProvider(result: .success(TranscriptionResult(text: "Keep me", modelID: "m", latencySeconds: 0.2))),
            injector: injector,
            apiKey: "key-123",
            contextProvider: FakeContextProvider(context: context)
        )

        controller.handleHotkeyEvent(.hotkeyDown(at: 1.0))
        controller.handleHotkeyEvent(.hotkeyUp(at: 2.0))
        await controller.waitForPendingWork()

        #expect(injector.allowAutoPasteFlags == [false])

        controller.repasteLastDictation()
        await controller.waitForPendingWork()
        #expect(injector.injectedTexts == ["Keep me", "Keep me"])
        #expect(injector.allowAutoPasteFlags == [false, true])
    }

    private func makeController(
        recorder: AudioRecorderProtocol,
        provider: TranscriptionProvider,
        injector: TextInjectorProtocol,
        apiKey: String?,
        engineMode: TranscriptionEngineMode = .geminiOnly,
        mediaController: MediaPlaybackControllerProtocol? = nil,
        soundPlayer: SoundCuePlayerProtocol? = nil,
        contextProvider: ActiveAppContextProvider? = nil,
        refiner: TextRefinementProvider? = nil,
        pauseMediaDuringDictation: Bool = true
    ) -> DictationSessionController {
        let settingsStore = InMemorySettingsStore()
        settingsStore.settings.engineMode = engineMode
        settingsStore.settings.pauseMediaDuringDictation = pauseMediaDuringDictation
        return DictationSessionController(
            recorder: recorder,
            provider: provider,
            injector: injector,
            apiKeyReader: FakeAPIKeyReader(key: apiKey),
            settingsStore: settingsStore,
            historyStore: InMemoryHistoryStore(),
            mediaController: mediaController,
            soundPlayer: soundPlayer,
            contextProvider: contextProvider,
            refiner: refiner,
            resetCompletedDelay: .seconds(60),
            resetFailedDelay: .seconds(60)
        )
    }
}

private final class FakeRecorder: AudioRecorderProtocol, @unchecked Sendable {
    let clipToReturn: AudioClip
    var startCount = 0
    var cancelCount = 0

    init(clipToReturn: AudioClip) {
        self.clipToReturn = clipToReturn
    }

    func startRecording(onLevel: @escaping @Sendable (Float) -> Void) throws {
        startCount += 1
        onLevel(0.4)
    }

    func stopRecording() throws -> AudioClip {
        clipToReturn
    }

    func cancelRecording() {
        cancelCount += 1
    }
}

private final class FakeProvider: TranscriptionProvider, @unchecked Sendable {
    var result: Result<TranscriptionResult, TranscriptionError>
    var callCount = 0
    var lastRequestedModelID: String?

    init(result: Result<TranscriptionResult, TranscriptionError>) {
        self.result = result
    }

    func transcribe(_ request: TranscriptionRequest, apiKey: String) async throws -> TranscriptionResult {
        callCount += 1
        lastRequestedModelID = request.modelID
        return try result.get()
    }

    func validateConnection(modelID: String, apiKey: String) async throws {}
}

private final class FakeInjector: TextInjectorProtocol, @unchecked Sendable {
    let outcome: InjectionOutcome
    var injectedTexts: [String] = []
    var restoreFlags: [Bool] = []
    var allowAutoPasteFlags: [Bool] = []

    init(outcome: InjectionOutcome) {
        self.outcome = outcome
    }

    func inject(text: String, restoreClipboard: Bool, allowAutoPaste: Bool) async -> InjectionOutcome {
        injectedTexts.append(text)
        restoreFlags.append(restoreClipboard)
        allowAutoPasteFlags.append(allowAutoPaste)
        return outcome
    }
}

private struct FakeContextProvider: ActiveAppContextProvider {
    let context: ActiveAppContext
    func captureCurrentContext() async -> ActiveAppContext { context }
}

private final class FakeTextRefiner: TextRefinementProvider, @unchecked Sendable {
    var result: Result<String, Error>
    var callCount = 0
    var lastSelectedText: String?

    init(result: Result<String, Error>) {
        self.result = result
    }

    func refine(
        transcript: String,
        selectedText: String?,
        appStyle: AppContextStyle,
        vocabulary: [String],
        apiKey: String
    ) async throws -> String {
        callCount += 1
        lastSelectedText = selectedText
        return try result.get()
    }
}

private struct FakeAPIKeyReader: APIKeyReader {
    let key: String?
    func readAPIKey() -> String? { key }
}

private final class FakeMediaController: MediaPlaybackControllerProtocol, @unchecked Sendable {
    let wasPlaying: Bool
    let pauseDelay: Duration?
    var pauseCallCount = 0
    var resumeCallCount = 0

    init(wasPlaying: Bool, pauseDelay: Duration? = nil) {
        self.wasPlaying = wasPlaying
        self.pauseDelay = pauseDelay
    }

    func pauseIfPlaying() async -> Bool {
        pauseCallCount += 1
        if let pauseDelay {
            try? await Task.sleep(for: pauseDelay)
        }
        return wasPlaying
    }

    func resume() async {
        resumeCallCount += 1
    }
}

private final class FakeSoundCuePlayer: SoundCuePlayerProtocol, @unchecked Sendable {
    var played: [SoundCue] = []
    func play(_ cue: SoundCue) {
        played.append(cue)
    }
}

private final class InMemorySettingsStore: SettingsStorage, @unchecked Sendable {
    var settings = AppSettings()
    func load() -> AppSettings { settings }
    func save(_ settings: AppSettings) throws { self.settings = settings }
}

private final class InMemoryHistoryStore: HistoryStorage, @unchecked Sendable {
    var entries: [HistoryEntry] = []
    func load() -> [HistoryEntry] { entries }
    func append(_ entry: HistoryEntry, maxEntries: Int) throws -> [HistoryEntry] {
        entries.insert(entry, at: 0)
        entries = Array(entries.prefix(maxEntries))
        return entries
    }
    func delete(id: UUID) throws -> [HistoryEntry] {
        entries.removeAll { $0.id == id }
        return entries
    }
    func clear() throws { entries = [] }
}

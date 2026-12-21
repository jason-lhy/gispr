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

    private func makeController(
        recorder: AudioRecorderProtocol,
        provider: TranscriptionProvider,
        injector: TextInjectorProtocol,
        apiKey: String?,
        engineMode: TranscriptionEngineMode = .geminiOnly
    ) -> DictationSessionController {
        let settingsStore = InMemorySettingsStore()
        settingsStore.settings.engineMode = engineMode
        return DictationSessionController(
            recorder: recorder,
            provider: provider,
            injector: injector,
            apiKeyReader: FakeAPIKeyReader(key: apiKey),
            settingsStore: settingsStore,
            historyStore: InMemoryHistoryStore(),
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

    init(outcome: InjectionOutcome) {
        self.outcome = outcome
    }

    func inject(text: String, restoreClipboard: Bool) async -> InjectionOutcome {
        injectedTexts.append(text)
        restoreFlags.append(restoreClipboard)
        return outcome
    }
}

private struct FakeAPIKeyReader: APIKeyReader {
    let key: String?
    func readAPIKey() -> String? { key }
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
    func clear() throws { entries = [] }
}

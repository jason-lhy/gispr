# Gispr Glossary

Canonical domain and architecture vocabulary for Gispr.

- **Dictation**: A single short voice capture triggered by push-to-talk, double-tap hands-free, or the UI pill, ending with text injected into the active app (or copied to the clipboard).
- **DictationPipeline**: The deep `GisprCore` module that turns a captured `AudioClip`, `AppSettings`, and optional `ActiveAppContext` into final formatted text ready for injection and history persistence.
- **GeminiClient**: The internal `GisprCore` module encapsulating Gemini REST endpoint construction, API key headers, `generateContent` decoding, `CancellationError` propagation, and HTTP error mapping behind `HTTPTransport`.
- **EngineFallbackRouter**: The internal `GisprCore` module encoding the single `geminiOnly` / `localOnly` / `geminiWithLocalFallback` routing policy shared by dictation clips and meeting audio chunks.
- **Command Mode**: Voice editing triggered when text is selected in the active app during dictation; Gemini interprets the spoken input as an edit instruction or replacement for the selection.
- **Snippet**: A user-defined trigger-to-replacement rule applied after transcription for recurring misrecognitions or spoken shorthand expansion.
- **AppContextStyle**: The tone and punctuation class inferred from the frontmost app bundle identifier (`chat`, `code`, `document`, `neutral`).
- **MeetingChunk**: A 10-minute on-disk 16kHz mono WAV segment recorded during a meeting session and processed independently through transcription before summarization.
- **SessionController**: The `@MainActor` orchestrator (`DictationSessionController` or `MeetingSessionController`) managing state transitions, persistence, and OS-boundary adapters without absorbing pure pipeline or wire logic.
- **AppContainer**: The `GisprApp` coordinator owning live adapters, reactive settings side effects (hotkeys, preferred microphone), and shared setup-readiness checks for SwiftUI views.

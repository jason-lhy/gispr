# Gispr

Native macOS menu bar dictation app powered by the Gemini API. v1 focuses on push-to-talk and hands-free dictation. v2 adds meeting notes with `ScreenCaptureKit` system audio capture.

## Features in v1

- Hold the trigger key (`Right Option` by default) to record, release to transcribe and paste into the active app. Supports custom modifier keys, modifier + key combos, `F1`–`F20`, Middle Click, side mouse buttons (4/5+), and modifier + Right Click. Uses `CGEventTap` when Accessibility is granted to swallow matched combos and mouse side buttons.
- Double-tap the trigger key for hands-free recording. Press the key again to stop, or press `Esc` to cancel.
- Supports `gemini-transcribe-1` (`SMART` mode for disfluency cleanup and custom vocabulary) plus `gemini-3.5-flash-lite`, `gemini-3.5-flash`, `gemini-2.5-flash`, or a custom model ID.
- Optional local Apple Silicon transcription via `WhisperKit` (`Large v3 Turbo 632 MB`, `954 MB`, `Small 216 MB`, `Base`) with one-click switching between `Gemini`, `Auto` (Gemini with local fallback), and `Local` in the menu bar. Local models are stored under `~/Library/Application Support/Gispr/Models/`.
- Mixed Chinese and English transcription without translation.
- Non-activating floating HUD pill with live microphone level bars and elapsed time.
- Preserves and restores the original clipboard after auto-paste, or copies to clipboard when Accessibility permission is not yet granted.
- Automatically pauses active system media playback when dictation starts and resumes when recording stops or cancels (configurable in **Settings**, enabled by default).
- Supports **Snippets** (phrase expansion and recurring typo fixes), automatic Chinese-English spacing, optional trailing-period removal on short dictations, subtle start/stop/cancel sound cues, and preferred microphone selection.
- Adapts punctuation/tone to the active app (Chat, Code, Document), supports optional Gemini Flash-Lite polishing of local transcripts, voice-editing highlighted text (**Command Mode**), focus-safe copy fallback when no text field is active, and one-click **Re-paste last dictation**.
- Local JSON history for recent dictations in `~/Library/Application Support/Gispr/` with single-entry delete and silence filtering.
- Retains the last failed recording in memory so transient errors can be retried in one click from the HUD, menu bar, or Dictation feed.
- Studio Sidebar workspace UI with transparent full-size titlebar and warm stone/charcoal light & dark palettes: **Dictation** feed with search, engine filters, tactile shortcut keycaps, and floating Record pill; **Meetings**; **Vocabulary**; **Snippets**; and **Settings**.
- Optional Launch at Login toggle powered by `SMAppService.mainApp`.
- Opens the main window on launch and reopen, and stays running in the background with hotkeys active when the window is closed.

## Meeting Notes (v2)

- Captures microphone (`AVAudioEngine`, honoring the preferred microphone from **Settings**) and system audio (`ScreenCaptureKit`) simultaneously, writing 16kHz mono WAV chunks to disk every 10 minutes under `~/Library/Application Support/Gispr/Meetings/`.
- Uploads chunks larger than 4 MB via the Gemini Files API resumable upload endpoint and deletes temporary remote files after transcription.
- Transcribes with `gemini-transcribe-1` (`VERBATIM` + speaker diarization) and generates structured Markdown notes using selectable templates (`General`, `1-on-1`, `Interview`, `Retro`) rendered natively with interactive Action Item checkboxes.
- Independent **Meetings** engine (`Gemini`, `Auto`, `Local`), transcription model, and summary model (`gemini-3.8-flash`, `gemini-4-hydrogen`, `gemini-helium`, `gemini-4-neon`, `gemini-3.5-flash`, `gemini-3.5-flash-lite`, `gemini-2.5-flash`, or custom model ID) settings so Dictation can stay on Local WhisperKit while Meetings runs on Gemini, plus a 1-click Summary model picker directly in the Meetings toolbar.
- Includes live meeting search, inline title renaming, Finder audio reveal, speaker-badged transcripts, and a multi-turn **Ask** Q&A panel grounded in the meeting transcript.
- Retains saved chunks on failure for one-click retry, supports regenerating summaries with any template, and exports `.md` files (including Q&A).
- Requires **Screen & System Audio Recording** permission in **Permissions** to capture remote participants.

## Build and run

Requirements are macOS 14 or newer and Swift 6 (no external SwiftPM dependencies).

```bash
./scripts/build-app.sh release
open dist/Gispr.app
```

`build-app.sh` automatically signs with your first valid `Apple Development` or `Developer ID Application` certificate (override via `GISPR_CODESIGN_IDENTITY`) so macOS permissions remain stable across rebuilds. It falls back to ad-hoc signing when no certificate is installed.

To run unit tests, build, verify signing, and run a 2-second launch smoke test:

```bash
./scripts/verify-app.sh debug
```

## Setup

1. Open Gispr from the menu bar and select **Open Gispr...**.
2. In **Settings**, save your Gemini API key to the macOS Keychain (or export `GEMINI_API_KEY` in the environment).
3. Click **Test connection** to verify your key and selected model ID.
4. In **Permissions** inside **Settings**, grant **Microphone** access for recording and **Accessibility** access for auto-paste and reliable global key monitoring.

## Architecture

- `Sources/GisprCore` holds pure domain types, `HotkeyStateMachine`, `WAVEncoder`, `GeminiTranscriptionProvider`, `JSONFileStore`, and `DictationSessionController`.
- `Sources/GisprApp` holds thin macOS adapters for `AVAudioEngine`, `NSEvent` / `CGEventTap` hotkey monitoring, `CGEvent` + `NSPasteboard` pasting, `CoreAudio` + media key playback pause/resume, Keychain storage, permissions, floating HUD panel, menu bar UI, and the Studio Sidebar SwiftUI workspace.
- `Tests/GisprCoreTests` covers WAV encoding, hotkey transitions, Gemini request/error mapping, session lifecycle, and atomic JSON storage.

## Roadmap

- v2: System audio capture via `ScreenCaptureKit` for meetings, speaker diarization via `gemini-transcribe-1` `VERBATIM` mode, and structured meeting notes saved locally.

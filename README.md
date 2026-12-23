# Gispr

Gispr is a native macOS app for voice dictation and meeting notes that uses local WhisperKit models or the Gemini API.

![Gispr dictation history with local WhisperKit and Gemini transcription badges](docs/screenshots/dictation.png)

## Features

### Dictation

- Hold a trigger key (**Right Option** by default) to record, and release it to transcribe and paste into the active app.
- Double-tap the trigger key for hands-free recording. Press the trigger key again to stop, or press `Esc` to cancel.
- Bind multiple shortcuts at once, including modifier keys, modifier combos, `F1` to `F20`, middle click, and side mouse buttons.
- Run offline on Apple Silicon with WhisperKit (`large-v3-turbo`, `small`, or `base`), or use the Gemini API.
- Transcribe mixed Chinese and English speech in the original languages without translating.
- Pause active system audio when dictation starts and resume playback when recording ends.
- Apply **Vocabulary** terms and **Snippets** expansion rules after transcription.
- Adapt punctuation and tone to chat, code, or document apps, and edit selected text by voice in Command Mode.
- Optionally polish local transcripts with Gemini Flash-Lite when an API key is available.
- Switch the app interface between **English** and **简体中文** in **Settings**.
- Retry the last failed recording in one click, or copy and re-paste any previous dictation.

### Meetings

![Gispr Meetings summary view with template and model selectors and interactive action item checkboxes](docs/screenshots/meetings-summary.png)

- Capture microphone audio with `AVAudioEngine` and system audio with `ScreenCaptureKit` at the same time.
- Save 16 kHz mono WAV chunks every 10 minutes under `~/Library/Application Support/Gispr/Meetings/`.
- Upload chunks larger than 4 MB through the Gemini Files API, then delete the remote file after transcription.
- Choose independent **Gemini**, **Auto**, or **Local** engines for Dictation and Meetings from each view header.
- Generate Markdown summaries with the **General**, **1-on-1**, **Interview**, or **Retro** template and interactive task checkboxes.
- Switch summary models directly in the Meetings toolbar and regenerate notes to compare outputs.
- Ask multi-turn questions about a meeting transcript with streaming replies, fenced code blocks, copy buttons, and automatic scrolling.
- Search meetings, rename titles inline, reveal saved audio folders in Finder, and export notes as `.md` files.
- Sync calendars through macOS EventKit (including Google Calendar accounts added in **System Settings**) to list upcoming events, send non-activating meeting reminders, open video links with **Join & Record**, and pass attendee names and agendas into Gemini summaries.

![Gispr Meetings Ask chat showing Markdown formatting and a copyable Slack update code block](docs/screenshots/meetings-ask.png)

## Requirements

- macOS 14 or newer.
- Swift 6 toolchain (bundled with Xcode 16 or newer).
- Apple Silicon Mac for local WhisperKit transcription.
- A Gemini API key for cloud transcription, meeting summaries, Command Mode, and Ask chat.

Swift Package Manager fetches `argmax-oss-swift` (`WhisperKit`) from `Package.swift` automatically during the first build.

## Build and run

Run the build script to compile the release app bundle and launch Gispr.

```bash
./scripts/build-app.sh release
open dist/Gispr.app
```

`scripts/build-app.sh` signs `dist/Gispr.app` with your first valid `Apple Development` or `Developer ID Application` certificate. Set `GISPR_CODESIGN_IDENTITY` to pick a specific signing identity. When no certificate exists, the script uses ad-hoc signing so macOS permission prompts reset after each rebuild.

## Set up Gispr

1. Open Gispr from the menu bar and select **Open Gispr...**.
2. Open **Settings**.
3. Save your Gemini API key to the macOS Keychain, or export `GEMINI_API_KEY` in your environment.
4. Click **Test connection** to verify your key and dictation model ID.
5. Download a WhisperKit model under **Local Model (WhisperKit)** if you want offline dictation or fallback routing.
6. Grant **Microphone** access for recording.
7. Grant **Accessibility** access for auto-paste and `CGEventTap` shortcut handling.
8. Grant **Screen & System Audio Recording** access to capture remote participants in Meetings.
9. Grant **Calendars** access if you want upcoming meetings, reminders, and attendee context.

## Configure engines and models

Dictation and Meetings store separate engine and model settings. You can keep Dictation on **Local** while Meetings uses **Gemini**.

| Area | Setting | Options |
| --- | --- | --- |
| Dictation | Engine | `Gemini`, `Auto` (Gemini with local fallback), `Local` |
| Dictation | Gemini model | `gemini-transcribe-1`, `gemini-3.8-flash`, `gemini-3.5-flash-lite`, `gemini-3.5-flash`, `gemini-2.5-flash`, custom ID |
| Dictation | Local model | `Large v3 Turbo (632 MB)`, `Large v3 Turbo (954 MB)`, `Small (216 MB)`, `Base` |
| Meetings | Engine | `Gemini`, `Auto` (Gemini with local fallback), `Local` |
| Meetings | Transcription model | `gemini-transcribe-1`, `gemini-3.8-flash`, `gemini-3.5-flash-lite`, `gemini-3.5-flash`, `gemini-2.5-flash`, custom ID |
| Meetings | Summary model | `gemini-3.8-flash` (default), `gemini-4-hydrogen`, `gemini-helium`, `gemini-4-neon`, `gemini-3.5-flash`, `gemini-3.5-flash-lite`, `gemini-2.5-flash`, custom ID |

## Data storage

Gispr stores all local data on your Mac under `~/Library/Application Support/Gispr/`.

- `settings.json` stores your preferences, shortcuts, vocabulary, and snippets.
- `history.json` stores your recent dictation entries.
- `Meetings/meetings.json` stores meeting transcripts, summaries, and Ask Q&A history.
- `Meetings/<UUID>/` stores 10-minute WAV audio chunks for each meeting.
- `Models/` stores downloaded WhisperKit Core ML weights.

Gispr stores your Gemini API key in the macOS Keychain, not in JSON files. Set `GISPR_DATA_DIR` before launch to use a different data directory.

You can pass `--tab` with `dictation`, `meetings`, `meetings-ask`, `vocabulary`, `snippets`, or `settings` to open a specific view on launch.

## Architecture

- `Sources/GisprCore` contains pure Swift domain models, audio encoding, hotkey state machines, Gemini HTTP and SSE clients, routing, and session controllers.
- `Sources/GisprApp` contains macOS adapters for `AVAudioEngine`, `ScreenCaptureKit`, `CGEventTap`, `CoreAudio`, Keychain, WhisperKit, and the SwiftUI views.
- `Tests/GisprCoreTests` contains unit tests for encoding, hotkeys, Gemini parsing, storage, and session controllers.

See [GLOSSARY.md](GLOSSARY.md) for domain and module definitions.

## Verify changes

Run unit tests, build the release bundle, check code signing, and run a 2-second visible-window smoke test.

```bash
./scripts/verify-app.sh release
```

Run only the unit test suite with Swift Package Manager.

```bash
swift test
```

At this commit, `swift test` passes 92 tests in 15 suites.

## License

Gispr is released under the [MIT License](LICENSE).

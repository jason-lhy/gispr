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

- Capture microphone audio with `AVAudioEngine` and system audio with `ScreenCaptureKit` as synchronized dual tracks (`Me` vs remote participants).
- Compact long silent gaps before upload with timestamp remapping, then transcribe microphone and system tracks in parallel via Gemini in a single compressed AAC pass (up to 45 minutes per window).
- Deduplicate acoustic speaker bleed on open laptop speakers using windowed RMS energy comparison and character-bigram similarity across English and Chinese text.
- Separate multiple remote participants in **Local** mode offline using `SpeakerKit` (~10 MB Core ML model bundled via `argmax-oss-swift`).
- Filter transcripts by speaker and click any speaker badge to rename anonymous labels (`Speaker 1`, `Speaker 2`) with one-click suggestions from Calendar attendees.
- Choose independent **Gemini**, **Auto**, or **Local** engines for Dictation and Meetings from each view header.
- Generate streaming Markdown summaries (initial and **Regenerate**) with the **General**, **1-on-1**, **Interview**, or **Retro** template and interactive task checkboxes.
- Play back recorded audio from the embedded mini player (`1x`, `1.25x`, `1.5x`, `2x` speed) and click `[MM:SS]` transcript timestamps to jump directly to that moment with active-turn highlighting.
- Automatically archive meeting audio to compressed `meeting.m4a` after transcription (~95% smaller than raw WAV chunks) with configurable retention cleanup (`7`, `30`, or `90` days, or keep forever) in **Settings**.
- Switch summary models directly in the Meetings toolbar and regenerate notes to compare outputs.
- Ask multi-turn questions about a meeting transcript with streaming replies, fenced code blocks, copy buttons, and automatic scrolling.
- Search meetings, rename titles inline, reveal saved audio folders in Finder, and export notes as `.md` files.
- Sync calendars through macOS EventKit (including Google Calendar accounts added in **System Settings**) to list upcoming events, send non-activating meeting reminders, open video links with **Join & Record**, and pass attendee names and agendas into Gemini summaries.
- Resize the window freely from `640x480` up to fullscreen with an auto-collapsing icon rail, collapsible meetings list, two-row compact recorder bar, and single-pane compact drill-down.

![Gispr Meetings transcript with dual-track speaker labels, filter bar, click-to-seek timestamps, and embedded audio player](docs/screenshots/meetings-transcript.png)

![Gispr Meetings Ask chat showing Markdown formatting and a copyable Slack update code block](docs/screenshots/meetings-ask.png)

## Requirements

- macOS 14 or newer.
- Swift 6 toolchain (bundled with Xcode 16 or newer).
- Apple Silicon Mac for local WhisperKit transcription and SpeakerKit diarization.
- A Gemini API key for cloud transcription, meeting summaries, Command Mode, and Ask chat.

Swift Package Manager fetches `argmax-oss-swift` (`WhisperKit` and `SpeakerKit`) from `Package.swift` automatically during the first build.

## Download

Download the latest Apple Silicon (`arm64`) `.dmg` from [GitHub Releases](https://github.com/jason-lhy/gispr/releases/latest), open it, and drag **Gispr.app** into **Applications**.

The prebuilt release is ad-hoc signed rather than notarized with a Developer ID certificate. If macOS Gatekeeper blocks the first launch, clear the quarantine flag and open the app:

```bash
xattr -cr /Applications/Gispr.app
open /Applications/Gispr.app
```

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
5. Download a WhisperKit model under **Local Model (WhisperKit)** if you want offline dictation or fallback routing, and optionally download **Local speaker diarization (SpeakerKit)** (~10 MB) for offline multi-speaker separation.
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
| Meetings | Local diarizer | `SpeakerKit` (~10 MB Core ML, optional offline multi-speaker separation) |
| Meetings | Summary model | `gemini-3.8-flash` (default), `gemini-4-hydrogen`, `gemini-helium`, `gemini-4-neon`, `gemini-3.5-flash`, `gemini-3.5-flash-lite`, `gemini-2.5-flash`, custom ID |

When dual-track speaker separation runs in Gemini mode, selecting `gemini-transcribe-1` automatically routes timestamped track alignment through `gemini-3.8-flash`.

## Data storage

Gispr stores all local data on your Mac under `~/Library/Application Support/Gispr/`.

- `settings.json` stores your preferences, shortcuts, vocabulary, and snippets.
- `history.json` stores your recent dictation entries.
- `Meetings/meetings.json` stores meeting transcripts, summaries, and Ask Q&A history.
- `Meetings/<UUID>/` stores compressed `meeting.m4a` playback audio by default (or raw 10-minute mixed, mic, and system WAV chunks when compression is disabled). Configure retention cleanup in **Settings**.
- `Models/` stores downloaded WhisperKit and SpeakerKit Core ML weights.

Gispr stores your Gemini API key in the macOS Keychain, not in JSON files. Set `GISPR_DATA_DIR` before launch to use a different data directory.

You can pass `--tab` with `dictation`, `meetings`, `meetings-transcript`, `meetings-ask`, `vocabulary`, `snippets`, or `settings` to open a specific view on launch.

## Architecture

- `Sources/GisprCore` contains pure Swift domain models, audio encoding, silence compaction, dual-track transcript merging, hotkey state machines, Gemini HTTP and SSE clients, routing, and session controllers.
- `Sources/GisprApp` contains macOS adapters for `AVAudioEngine`, `ScreenCaptureKit`, `CGEventTap`, `CoreAudio`, `EventKit`, Keychain, `WhisperKit`, `SpeakerKit`, and the SwiftUI views.
- `Tests/GisprCoreTests` contains unit tests for encoding, hotkeys, Gemini parsing, dual-track merging, silence compaction, audio archival, storage, and session controllers.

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

At this commit, `swift test` passes 115 tests in 18 suites.

## License

Gispr is released under the [MIT License](LICENSE).

import AppKit
import GisprCore
import SwiftUI

struct MenuBarView: View {
    let controller: DictationSessionController
    let meetingController: MeetingSessionController
    let permissions: PermissionsManager
    let localModels: LocalModelManager
    let keychain: KeychainStore
    let openSettingsWindow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection

            Picker("Engine", selection: engineModeBinding) {
                ForEach(TranscriptionEngineMode.allCases) { mode in
                    Text(mode.shortLabel).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if shouldShowWarnings {
                warningsSection
            }

            if let failed = controller.lastFailedDictation, !isBusyProcessing {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                    Text(String(format: "Last dictation failed (%.1fs)", failed.clip.durationSeconds))
                        .font(.system(size: 11))
                        .lineLimit(1)
                    Spacer()
                    Button("Retry") {
                        controller.retryLastFailedDictation()
                    }
                    .font(.system(size: 11, weight: .medium))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    Button {
                        controller.dismissFailedDictation()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Dismiss retained recording")
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
            }

            Button {
                controller.toggleHandsFreeRecording()
            } label: {
                HStack {
                    Image(systemName: isRecording ? "stop.circle.fill" : "mic.fill")
                    Text(isRecording ? "Stop and transcribe" : "Start hands-free dictation")
                    Spacer()
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(isRecording ? GisprTheme.accent : Color(hex: 0x171614))
            .disabled(isBusyProcessing)

            Button {
                Task {
                    if meetingController.isRecording {
                        await meetingController.stopAndProcessMeeting()
                    } else {
                        await meetingController.startMeeting()
                    }
                }
            } label: {
                HStack {
                    Image(systemName: meetingController.isRecording ? "stop.circle.fill" : "record.circle")
                    Text(meetingController.isRecording ? "Stop meeting & summarize" : (meetingController.isProcessing ? "Processing meeting..." : "Start meeting recording"))
                    Spacer()
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 10)
            }
            .buttonStyle(.bordered)
            .tint(meetingController.isRecording ? GisprTheme.accent : .secondary)
            .disabled(meetingController.isProcessing)

            if !controller.history.isEmpty {
                Button {
                    controller.repasteLastDictation()
                } label: {
                    HStack {
                        Image(systemName: "doc.on.clipboard")
                        Text("Re-paste last dictation")
                        Spacer()
                    }
                    .padding(.vertical, 3)
                    .padding(.horizontal, 10)
                }
                .buttonStyle(.bordered)
                .disabled(isRecording || isBusyProcessing)
            }

            Divider()

            recentHistorySection

            Divider()

            HStack {
                Button("Open Gispr...") {
                    openSettingsWindow()
                }
                Spacer()
                Button("Quit Gispr") {
                    NSApp.terminate(nil)
                }
            }
            .buttonStyle(.borderless)
            .font(.system(size: 12))
        }
        .padding(14)
        .frame(width: 300)
        .onAppear {
            permissions.refresh()
        }
    }

    private var headerSection: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 8, height: 8)
                    Text("Gispr")
                        .font(.system(size: 14, weight: .semibold))
                    Text(statusText)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Text("Hold \(controller.settings.hotkeysSummary) to dictate, double-tap for hands-free.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var warningsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if needsGeminiKeyWarning {
                warningRow(text: "Gemini API key not configured", actionTitle: "Add") {
                    openSettingsWindow()
                }
            }
            if needsLocalModelWarning {
                warningRow(text: "Local WhisperKit model not downloaded", actionTitle: "Download") {
                    openSettingsWindow()
                }
            }
            if !permissions.microphoneAuthorized {
                warningRow(text: "Microphone permission required", actionTitle: "Grant") {
                    Task {
                        _ = await permissions.requestMicrophonePermission()
                    }
                }
            }
            if !permissions.accessibilityTrusted {
                warningRow(text: "Accessibility needed for auto-paste", actionTitle: "Grant") {
                    permissions.promptAccessibilityPermission()
                }
            }
        }
    }

    private func warningRow(text: String, actionTitle: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.orange)
            Text(text)
                .font(.system(size: 11))
                .lineLimit(1)
            Spacer()
            Button(actionTitle, action: action)
                .font(.system(size: 11, weight: .medium))
                .buttonStyle(.bordered)
                .controlSize(.mini)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
    }

    private var recentHistorySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Recent")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            if controller.history.isEmpty {
                Text("No dictations yet.")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 4)
            } else {
                ForEach(controller.history.prefix(5)) { entry in
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(entry.text, forType: .string)
                    } label: {
                        HStack {
                            Text(entry.text)
                                .font(.system(size: 12))
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(String(format: "%.1fs", entry.latencySeconds))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 3)
                        .padding(.horizontal, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Click to copy")
                }
            }
        }
    }

    private var engineModeBinding: Binding<TranscriptionEngineMode> {
        Binding(
            get: { controller.settings.engineMode },
            set: { newMode in
                controller.setEngineMode(newMode)
            }
        )
    }

    private var needsGeminiKeyWarning: Bool {
        let mode = controller.settings.engineMode
        let hasLocal = localModels.isDownloaded(controller.settings.localModelPreset.variantID)
        switch mode {
        case .geminiOnly:
            return keychain.source == .none
        case .geminiWithLocalFallback:
            return keychain.source == .none && !hasLocal
        case .localOnly:
            return false
        }
    }

    private var needsLocalModelWarning: Bool {
        let mode = controller.settings.engineMode
        guard mode != .geminiOnly else { return false }
        return !localModels.isDownloaded(controller.settings.localModelPreset.variantID)
    }

    private var shouldShowWarnings: Bool {
        needsGeminiKeyWarning || needsLocalModelWarning || !permissions.microphoneAuthorized || !permissions.accessibilityTrusted
    }

    private var isRecording: Bool {
        if case .recording = controller.state { return true }
        return false
    }

    private var isBusyProcessing: Bool {
        switch controller.state {
        case .transcribing, .injecting: true
        default: false
        }
    }

    private var statusText: String {
        switch controller.state {
        case .idle: "Ready"
        case .recording: "Recording"
        case .transcribing: "Transcribing"
        case .injecting: "Pasting"
        case .completed: "Done"
        case .failed: "Error"
        }
    }

    private var statusColor: Color {
        switch controller.state {
        case .idle, .completed: .green
        case .recording: GisprTheme.accent
        case .transcribing, .injecting: .blue
        case .failed: .orange
        }
    }
}

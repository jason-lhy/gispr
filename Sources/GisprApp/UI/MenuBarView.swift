import AppKit
import GisprCore
import SwiftUI

struct MenuBarView: View {
    let container: AppContainer
    let openSettingsWindow: () -> Void

    private var controller: DictationSessionController { container.controller }
    private var meetingController: MeetingSessionController { container.meetingController }
    private var calendarController: CalendarSyncController { container.calendarController }
    private var permissions: PermissionsManager { container.permissions }
    private var s: AppStrings { AppStrings(language: controller.settings.appLanguage) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection

            Picker(s.t("Dictation Engine", "听写引擎"), selection: engineModeBinding) {
                ForEach(TranscriptionEngineMode.allCases) { mode in
                    Text(s.engineShortLabel(mode)).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if container.shouldShowMenuBarWarnings {
                warningsSection
            }

            if !meetingController.isRecording, let upcoming = calendarController.nextImminentEvent {
                upNextCard(for: upcoming)
            }

            if let failed = controller.lastFailedDictation, !isBusyProcessing {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                    Text(String(format: s.t("Last dictation failed (%.1fs)", "上次听写失败 (%.1fs)"), failed.clip.durationSeconds))
                        .font(.system(size: 11))
                        .lineLimit(1)
                    Spacer()
                    Button(s.t("Retry", "重试")) {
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
                    .help(s.t("Dismiss retained recording", "忽略暂存录音"))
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
                    Text(isRecording ? s.t("Stop and transcribe", "停止并转写") : s.t("Start hands-free dictation", "开始免提听写"))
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
                    Text(meetingController.isRecording ? s.t("Stop meeting & summarize", "停止会议并总结") : (meetingController.isProcessing ? s.t("Processing meeting...", "处理会议中...") : s.t("Start meeting recording", "开始录制会议")))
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
                        Text(s.t("Re-paste last dictation", "重新粘贴上一条"))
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
                Button(s.t("Open Gispr...", "打开 Gispr...")) {
                    openSettingsWindow()
                }
                Spacer()
                Button(s.t("Quit Gispr", "退出 Gispr")) {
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
                Text(s.t(
                    "Hold \(controller.settings.hotkeysSummary) to dictate, double-tap for hands-free.",
                    "按住 \(controller.settings.hotkeysSummary) 说话，双击免提。"
                ))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private func upNextCard(for event: CalendarEvent) -> some View {
        let minutes = Int(ceil(event.startDate.timeIntervalSinceNow / 60))
        let label = minutes <= 0 ? s.t("NOW", "进行中") : s.t("IN \(minutes)M", "\(minutes) 分钟后")
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(s.t("UP NEXT", "即将开始")) · \(label)")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.orange)
                Spacer()
                if let platform = event.videoPlatform {
                    Text(platform.shortLabel)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.blue)
                }
            }
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(event.title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Text(event.calendarName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button(event.meetingURL != nil ? s.t("Join & Rec", "加入并录") : s.t("Record", "录制")) {
                    Task {
                        await container.startMeetingFromCalendar(event, openURL: event.meetingURL != nil)
                    }
                }
                .font(.system(size: 11, weight: .semibold))
                .buttonStyle(.borderedProminent)
                .tint(GisprTheme.accent)
                .controlSize(.mini)
            }
        }
        .padding(9)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }

    private var warningsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if container.needsGeminiKeyWarning {
                warningRow(text: s.t("Gemini API key not configured", "尚未配置 Gemini API Key"), actionTitle: s.t("Add", "添加")) {
                    openSettingsWindow()
                }
            }
            if container.needsLocalModelWarning {
                warningRow(text: s.t("Local WhisperKit model not downloaded", "尚未下载本地 WhisperKit 模型"), actionTitle: s.t("Download", "下载")) {
                    openSettingsWindow()
                }
            }
            if !permissions.microphoneAuthorized {
                warningRow(text: s.t("Microphone permission required", "需要麦克风权限"), actionTitle: s.t("Grant", "授权")) {
                    Task {
                        _ = await permissions.requestMicrophonePermission()
                    }
                }
            }
            if !permissions.accessibilityTrusted {
                warningRow(text: s.t("Accessibility needed for auto-paste", "自动粘贴需要辅助功能权限"), actionTitle: s.t("Grant", "授权")) {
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
            Text(s.t("Recent", "最近记录"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            if controller.history.isEmpty {
                Text(s.t("No dictations yet.", "暂无听写记录。"))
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
                    .help(s.t("Click to copy", "点击复制"))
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
        case .idle: s.t("Ready", "就绪")
        case .recording: s.t("Recording", "录音中")
        case .transcribing: s.t("Transcribing", "转写中")
        case .injecting: s.t("Pasting", "粘贴中")
        case .completed: s.t("Done", "已完成")
        case .failed: s.t("Error", "出错")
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

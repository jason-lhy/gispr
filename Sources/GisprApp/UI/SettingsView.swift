import AppKit
import EventKit
import GisprCore
import SwiftUI

struct SettingsView: View {
    let container: AppContainer

    private var controller: DictationSessionController { container.controller }
    private var permissions: PermissionsManager { container.permissions }
    private var launchAtLogin: LaunchAtLoginManager { container.launchAtLogin }
    private var localModels: LocalModelManager { container.localModels }
    private var localDiarizer: LocalDiarizerManager { container.localDiarizer }
    private var audioDevices: AudioInputDeviceManager { container.audioDevices }
    private var calendarController: CalendarSyncController { container.calendarController }
    private var keychain: KeychainStore { container.keychain }

    @Environment(\.colorScheme) private var colorScheme
    @State private var apiKeyDraft = ""
    @State private var keyStatusMessage: String?
    @State private var connectionMessage: String?
    @State private var connectionSucceeded: Bool?
    @State private var isTestingConnection = false
    @State private var customModelDraft = ""
    @State private var meetingCustomModelDraft = ""
    @State private var meetingSummaryCustomModelDraft = ""
    @State private var storageCleanupStatus: String?

    private var theme: GisprTheme { GisprTheme(colorScheme: colorScheme) }
    private var s: AppStrings { AppStrings(language: controller.settings.appLanguage) }

    var body: some View {
        GeometryReader { proxy in
            let hPad: CGFloat = proxy.size.width < 660 ? 16 : 28
            let topPad: CGFloat = proxy.size.width < 660 ? 20 : 28

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(s.destinationTitle(.settings))
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)

                    shortcutsAndBehaviorSection
                    geminiSection
                    meetingsSection
                    calendarSection
                    localModelSection
                    permissionsSection
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, hPad)
                .padding(.top, topPad)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .scrollContentBackground(.hidden)
            .background(theme.canvas)
        }
        .onAppear {
            if apiKeyDraft.isEmpty {
                apiKeyDraft = keychain.cachedKeychainKey ?? ""
            }
            customModelDraft = controller.settings.customModelID
            meetingCustomModelDraft = controller.settings.meetingCustomModelID
            meetingSummaryCustomModelDraft = controller.settings.meetingSummaryCustomModelID
            permissions.refresh()
            launchAtLogin.refresh()
            localModels.refreshDownloadedModels()
            localDiarizer.refreshDownloadedState()
            audioDevices.refresh()
            if permissions.calendarAuthorized && controller.settings.calendarSyncEnabled {
                Task { await calendarController.refresh() }
            }
        }
        .onChange(of: keychain.cachedKeychainKey) { _, newValue in
            if apiKeyDraft.isEmpty, let newValue {
                apiKeyDraft = newValue
            }
        }
    }

    private var shortcutsAndBehaviorSection: some View {
        settingsCard(title: s.t("Shortcuts & Dictation", "快捷键与听写")) {
            VStack(alignment: .leading, spacing: 14) {
                Picker(s.t("Language", "界面语言"), selection: appLanguageBinding) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                .font(.system(size: 13))

                sectionDivider

                HotkeyRecorderView(
                    bindings: hotkeysBinding,
                    accessibilityTrusted: permissions.accessibilityTrusted,
                    language: controller.settings.appLanguage,
                    onRecordingStateChanged: { container.setHotkeyRecordingSuspended($0) }
                )

                sectionDivider

                HStack(spacing: 8) {
                    Picker(s.t("Microphone", "麦克风"), selection: preferredMicrophoneBinding) {
                        Text(s.t("System Default", "系统默认")).tag(Optional<String>.none)
                        ForEach(audioDevices.devices) { device in
                            Text(device.name).tag(Optional(device.id))
                        }
                        if let savedUID = controller.settings.preferredMicrophoneUID,
                           !audioDevices.devices.contains(where: { $0.id == savedUID }) {
                            Text(s.t("Disconnected microphone", "已断开的麦克风")).tag(Optional(savedUID))
                        }
                    }
                    .font(.system(size: 13))

                    Button {
                        audioDevices.refresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textSecondary)
                            .padding(5)
                            .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .strokeBorder(theme.border, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(s.t("Refresh input devices", "刷新输入设备"))
                }

                sectionDivider

                Toggle(s.t("Pause system media during dictation", "听写时自动暂停系统媒体播放"), isOn: pauseMediaBinding)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)

                Toggle(s.t("Play subtle sound cues", "播放轻柔提示音"), isOn: playSoundCuesBinding)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)

                Toggle(s.t("Add space between Chinese and English", "自动在中英文之间添加空格"), isOn: autoSpaceBinding)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)

                Toggle(s.t("Remove trailing period on short dictations", "短句听写去掉末尾句号"), isOn: stripTrailingPeriodBinding)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)

                Toggle(s.t("Adapt tone & punctuation to active app", "根据当前应用调整语气和标点"), isOn: adaptStyleBinding)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)

                Toggle(s.t("Polish local transcripts with Gemini Flash-Lite", "用 Gemini Flash-Lite 润色本地转写"), isOn: polishLocalBinding)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)

                Toggle(s.t("Voice-edit selected text (Command Mode)", "语音编辑选中文字（指令模式）"), isOn: commandModeBinding)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)

                Toggle(s.t("Restore original clipboard after auto-paste", "自动粘贴后恢复原剪贴板"), isOn: restoreClipboardBinding)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)

                Toggle(s.t("Launch Gispr at login", "登录时自动启动 Gispr"), isOn: launchAtLoginBinding)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)

                if let message = launchAtLogin.statusMessage {
                    Text(message)
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.textSecondary)
                }
                if launchAtLogin.requiresApproval {
                    Button(s.t("Open Login Items", "打开登录项设置")) {
                        launchAtLogin.openLoginItemsSettings()
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private var geminiSection: some View {
        settingsCard(title: s.t("Gemini API & Dictation", "Gemini API 与听写")) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("API Key")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.textSecondary)

                    SecureField(s.t("Paste Gemini API key", "粘贴 Gemini API Key"), text: $apiKeyDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .strokeBorder(theme.border, lineWidth: 1)
                        )

                    HStack(spacing: 8) {
                        Button(s.t("Save to Keychain", "保存到钥匙串")) {
                            saveAPIKey()
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.pillText)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(theme.pillBackground, in: RoundedRectangle(cornerRadius: 6))
                        .buttonStyle(.plain)

                        Button(s.t("Clear", "清除")) {
                            clearAPIKey()
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(theme.border, lineWidth: 1)
                        )
                        .buttonStyle(.plain)

                        Spacer()

                        Text(apiKeySourceLabel)
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textTertiary)
                    }

                    if let keyStatusMessage {
                        Text(keyStatusMessage)
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textSecondary)
                    }
                }

                sectionDivider

                VStack(alignment: .leading, spacing: 6) {
                    Picker(s.t("Dictation model", "听写模型"), selection: modelPresetBinding) {
                        ForEach(GeminiModelPreset.allCases) { preset in
                            Text(s.geminiModelDisplayName(preset)).tag(preset)
                        }
                    }
                    .font(.system(size: 13))

                    Text(s.geminiModelSubtitle(controller.settings.modelPreset))
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.textSecondary)

                    if controller.settings.modelPreset == .custom {
                        TextField(s.t("Model ID (e.g. gemini-3.5-flash-lite)", "模型 ID（如 gemini-3.5-flash-lite）"), text: $customModelDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 7))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7)
                                    .strokeBorder(theme.border, lineWidth: 1)
                            )
                            .onChange(of: customModelDraft) { _, newValue in
                                var updated = controller.settings
                                updated.customModelID = newValue
                                controller.updateSettings(updated)
                            }
                    }

                    HStack(spacing: 8) {
                        Button(isTestingConnection ? s.t("Testing...", "测试中...") : s.t("Test connection", "测试连接")) {
                            Task { await runConnectionTest() }
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(theme.border, lineWidth: 1)
                        )
                        .buttonStyle(.plain)
                        .disabled(isTestingConnection)

                        if let connectionMessage {
                            Image(systemName: connectionSucceeded == true ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(connectionSucceeded == true ? theme.localBadgeText : theme.dangerText)
                                .font(.system(size: 12))
                            Text(connectionMessage)
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.textSecondary)
                                .lineLimit(2)
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
    }

    private var meetingsSection: some View {
        settingsCard(title: s.t("Meetings Engine & Models", "会议引擎与模型")) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Picker(s.t("Meetings engine", "会议引擎"), selection: meetingEngineModeBinding) {
                        ForEach(TranscriptionEngineMode.allCases) { mode in
                            Text(s.engineDisplayName(mode)).tag(mode)
                        }
                    }
                    .font(.system(size: 13))

                    Text(s.engineSubtitle(controller.settings.meetingEngineMode))
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.textSecondary)
                }

                if controller.settings.meetingEngineMode != .localOnly {
                    sectionDivider

                    VStack(alignment: .leading, spacing: 6) {
                        Picker(s.t("Transcription model", "转写模型"), selection: meetingModelPresetBinding) {
                            ForEach(GeminiModelPreset.allCases) { preset in
                                Text(s.geminiModelDisplayName(preset)).tag(preset)
                            }
                        }
                        .font(.system(size: 13))

                        Text(s.geminiModelSubtitle(controller.settings.meetingModelPreset))
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textSecondary)

                        if controller.settings.meetingModelPreset == .transcribeSmart {
                            Text(s.t(
                                "Dual-track speaker separation (Me vs Others) uses gemini-3.8-flash for timestamped speaker alignment.",
                                "双轨说话人分离（我 vs 其他人）会自动使用 gemini-3.8-flash 进行带时间戳的说话人对齐。"
                            ))
                                .font(.system(size: 11))
                                .foregroundStyle(theme.textTertiary)
                        }

                        if controller.settings.meetingModelPreset == .custom {
                            TextField(s.t("Model ID (e.g. gemini-3.5-flash)", "模型 ID（如 gemini-3.5-flash）"), text: $meetingCustomModelDraft)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5, design: .monospaced))
                                .foregroundStyle(theme.textPrimary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 7))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7)
                                        .strokeBorder(theme.border, lineWidth: 1)
                                )
                                .onChange(of: meetingCustomModelDraft) { _, newValue in
                                    controller.updateSettings { $0.meetingCustomModelID = newValue }
                                }
                        }
                    }

                    sectionDivider

                    VStack(alignment: .leading, spacing: 6) {
                        Picker(s.t("Summary model", "总结模型"), selection: meetingSummaryModelPresetBinding) {
                            ForEach(MeetingSummaryModelPreset.allCases) { preset in
                                Text(s.summaryModelDisplayName(preset)).tag(preset)
                            }
                        }
                        .font(.system(size: 13))

                        Text(s.summaryModelSubtitle(controller.settings.meetingSummaryModelPreset))
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textSecondary)

                        if controller.settings.meetingSummaryModelPreset == .custom {
                            TextField(s.t("Model ID (e.g. gemini-4-carbon)", "模型 ID（如 gemini-4-carbon）"), text: $meetingSummaryCustomModelDraft)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5, design: .monospaced))
                                .foregroundStyle(theme.textPrimary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 7))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7)
                                        .strokeBorder(theme.border, lineWidth: 1)
                                )
                                .onChange(of: meetingSummaryCustomModelDraft) { _, newValue in
                                    controller.updateSettings { $0.meetingSummaryCustomModelID = newValue }
                                }
                        }
                    }
                } else {
                    Text(s.t(
                        "Meetings transcribes offline using the selected Local WhisperKit model and skips automatic summaries. You can still click Regenerate with a Gemini API key.",
                        "会议将使用所选本地 WhisperKit 模型离线转写并跳过自动总结；配置 Gemini API Key 后仍可手动点击重新生成。"
                    ))
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.textSecondary)
                }

                sectionDivider

                VStack(alignment: .leading, spacing: 8) {
                    Text(s.t("Meeting storage", "会议音频存储"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)

                    Toggle(
                        s.t(
                            "Compress meeting audio to M4A after transcription (~95% smaller)",
                            "转写完成后自动压缩会议音频为 M4A（节省约 95% 空间）"
                        ),
                        isOn: compressMeetingAudioBinding
                    )
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)

                    Picker(s.t("Auto-delete old meeting audio", "自动清理旧会议音频"), selection: meetingAudioRetentionBinding) {
                        Text(s.t("Keep forever", "永久保留")).tag(0)
                        Text(s.t("After 7 days", "7 天后")).tag(7)
                        Text(s.t("After 30 days", "30 天后")).tag(30)
                        Text(s.t("After 90 days", "90 天后")).tag(90)
                    }
                    .font(.system(size: 13))

                    HStack(spacing: 8) {
                        Text(s.t(
                            "Disk usage: \(formattedBytes(container.meetingController.totalAudioStorageBytes()))",
                            "当前占用：\(formattedBytes(container.meetingController.totalAudioStorageBytes()))"
                        ))
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(theme.textSecondary)

                        if let storageCleanupStatus {
                            Text("· \(storageCleanupStatus)")
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.localBadgeText)
                        }

                        Spacer()

                        if controller.settings.meetingAudioRetentionDays > 0 {
                            Button(s.t("Clean up now", "立即清理")) {
                                let result = container.meetingController.cleanupExpiredAudio()
                                if result.cleanedMeetings > 0 {
                                    storageCleanupStatus = s.t(
                                        "Freed \(formattedBytes(result.freedBytes))",
                                        "已释放 \(formattedBytes(result.freedBytes))"
                                    )
                                } else {
                                    storageCleanupStatus = s.t("No expired audio", "无过期音频")
                                }
                            }
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(theme.textSecondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .fixedSize(horizontal: true, vertical: false)
                            .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .strokeBorder(theme.border, lineWidth: 1)
                            )
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private var calendarSection: some View {
        settingsCard(title: s.t("Calendar & Meeting Reminders", "日历与会议提醒")) {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(s.t("Sync calendars and show meeting reminders", "同步日历并显示会前提醒"), isOn: calendarSyncEnabledBinding)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)

                Text(s.t(
                    "Uses macOS EventKit. Add Google Calendar under System Settings > Internet Accounts for zero-OAuth sync.",
                    "基于 macOS EventKit。在「系统设置 > 互联网账户」中添加 Google 账号即可零配置同步 Google Calendar。"
                ))
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textSecondary)

                if !permissions.calendarAuthorized {
                    HStack(spacing: 8) {
                        Text(calendarPermissionStatusLabel)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.warningText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(theme.warningBg, in: Capsule())
                            .overlay(
                                Capsule()
                                    .strokeBorder(theme.warningBorder, lineWidth: 1)
                            )

                        Button(s.t("Grant Calendar Access", "授权访问日历")) {
                            Task {
                                let granted = await permissions.requestCalendarPermission()
                                if granted {
                                    await calendarController.refresh()
                                }
                            }
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.pillText)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(theme.pillBackground, in: RoundedRectangle(cornerRadius: 6))
                        .buttonStyle(.plain)

                        Button(s.t("Open Settings", "打开系统设置")) {
                            permissions.openCalendarSettings()
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(theme.border, lineWidth: 1)
                        )
                        .buttonStyle(.plain)

                        Spacer()
                    }
                } else {
                    HStack(spacing: 8) {
                        Text(s.t(
                            "Calendar access granted · \(calendarController.calendars.count) calendars",
                            "已授权访问日历 · \(calendarController.calendars.count) 个日历"
                        ))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.localBadgeText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(theme.localBadgeBg, in: Capsule())

                        Spacer()

                        Button {
                            Task {
                                permissions.refresh()
                                await calendarController.refresh()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 10.5))
                                Text(s.t("Refresh", "刷新"))
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .foregroundStyle(theme.textSecondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .strokeBorder(theme.border, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    if calendarController.calendars.isEmpty {
                        Text(s.t(
                            "No calendars found yet. Add Google Calendar under System Settings > Internet Accounts, enable Calendars, then click Refresh.",
                            "暂未发现日历。请在「系统设置 > 互联网账户」添加 Google 账号并勾选日历，然后点击刷新。"
                        ))
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.textSecondary)
                    } else {
                        sectionDivider

                        VStack(alignment: .leading, spacing: 6) {
                            Text(s.t("Calendars", "选择日历"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(theme.textSecondary)

                            ForEach(calendarController.calendars) { calendar in
                                Toggle(isOn: calendarToggleBinding(for: calendar.id)) {
                                    HStack(spacing: 8) {
                                        Circle()
                                            .fill(Color(hex: calendarHexValue(calendar.colorHex)))
                                            .frame(width: 8, height: 8)
                                        Text(calendar.displayLabel)
                                            .font(.system(size: 12.5))
                                            .foregroundStyle(theme.textPrimary)
                                    }
                                }
                                .toggleStyle(.checkbox)
                            }
                        }
                    }
                }

                sectionDivider

                Picker(s.t("Remind before meeting", "会前提醒时间"), selection: reminderLeadMinutesBinding) {
                    Text(s.t("1 minute", "1 分钟")).tag(1)
                    Text(s.t("2 minutes", "2 分钟")).tag(2)
                    Text(s.t("5 minutes", "5 分钟")).tag(5)
                }
                .font(.system(size: 13))

                Toggle(s.t("Only notify for meetings with attendees or video links", "仅提醒包含参会者或视频链接的日程"), isOn: reminderOnlyRealBinding)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)

                Toggle(s.t("Skip all-day and declined events", "跳过全天和已拒绝的日程"), isOn: skipAllDayAndDeclinedBinding)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)

                Toggle(s.t("Auto-select summary template from event", "根据日程自动选择总结模板"), isOn: autoSelectTemplateBinding)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)

                Toggle(s.t("Include attendees and agenda in AI notes", "将参会者和议程注入 AI 总结上下文"), isOn: injectCalendarContextBinding)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)
            }
        }
    }

    private var localModelSection: some View {
        settingsCard(title: s.t("Local Model (WhisperKit)", "本地模型 (WhisperKit)")) {
            VStack(alignment: .leading, spacing: 10) {
                Picker(s.t("Model", "模型"), selection: localModelPresetBinding) {
                    ForEach(LocalWhisperModelPreset.allCases) { preset in
                        Text(s.localModelDisplayName(preset)).tag(preset)
                    }
                }
                .font(.system(size: 13))

                Text(s.localModelSubtitle(controller.settings.localModelPreset))
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textSecondary)

                localModelStatusRow

                sectionDivider

                VStack(alignment: .leading, spacing: 6) {
                    Text(s.t("Local speaker diarization (SpeakerKit)", "本地说话人分离 (SpeakerKit)"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.textPrimary)

                    Text(s.t(
                        "Splits multiple remote participants (Speaker 1, Speaker 2) offline in Local mode (~10 MB Core ML model).",
                        "在离线本地模式下将多位远端参会者区分为 Speaker 1、Speaker 2 等（约 10 MB Core ML 模型）。"
                    ))
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.textSecondary)

                    localDiarizerStatusRow
                }
            }
        }
    }

    @ViewBuilder
    private var localDiarizerStatusRow: some View {
        let downloaded = localDiarizer.isDownloaded
        let loaded = localDiarizer.isLoaded

        switch localDiarizer.status {
        case .downloading(let progress):
            VStack(alignment: .leading, spacing: 5) {
                ProgressView(value: progress)
                HStack {
                    Text(String(format: s.t("Downloading %.0f%%...", "正在下载 %.0f%%..."), progress * 100))
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(theme.textSecondary)
                    Spacer()
                    Button(s.t("Cancel", "取消")) {
                        localDiarizer.cancelActiveOperation()
                    }
                    .controlSize(.small)
                }
            }
        case .loading(let startedAt):
            TimelineView(.periodic(from: startedAt, by: 1)) { context in
                let elapsed = max(0, Int(context.date.timeIntervalSince(startedAt)))
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(s.t("Loading diarizer (\(elapsed)s)...", "正在加载说话人分离模型 (\(elapsed)s)..."))
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(theme.textPrimary)
                    Spacer()
                    Button(s.t("Cancel", "取消")) {
                        localDiarizer.cancelActiveOperation()
                    }
                    .controlSize(.small)
                }
            }
        default:
            if case .failed(let message) = localDiarizer.status {
                Text(message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.dangerText)
            }

            HStack(spacing: 8) {
                if !downloaded {
                    Button(s.t("Download & Load", "下载并加载")) {
                        Task { await localDiarizer.downloadAndLoad() }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.pillText)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(theme.pillBackground, in: RoundedRectangle(cornerRadius: 6))
                    .buttonStyle(.plain)
                    .disabled(localDiarizer.isBusy)
                } else if !loaded {
                    Button(s.t("Load into RAM", "加载到内存")) {
                        Task { await localDiarizer.loadSelected() }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.pillText)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(theme.pillBackground, in: RoundedRectangle(cornerRadius: 6))
                    .buttonStyle(.plain)
                    .disabled(localDiarizer.isBusy)
                } else {
                    Button(s.t("Unload RAM", "释放内存")) {
                        Task { await localDiarizer.unloadModels() }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(theme.border, lineWidth: 1)
                    )
                    .buttonStyle(.plain)
                    .disabled(localDiarizer.isBusy)
                }

                if downloaded {
                    Button(s.t("Delete", "删除")) {
                        Task { await localDiarizer.deleteModels() }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(theme.dangerText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(theme.dangerBg, in: RoundedRectangle(cornerRadius: 6))
                    .buttonStyle(.plain)
                    .disabled(localDiarizer.isBusy)
                }

                Spacer()

                Text(localModelBadgeText(downloaded: downloaded, loaded: loaded))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(loaded ? theme.localBadgeText : theme.textTertiary)
            }
        }
    }

    @ViewBuilder
    private var localModelStatusRow: some View {
        let variant = controller.settings.localModelPreset.variantID
        let downloaded = localModels.isDownloaded(variant)
        let loaded = localModels.isLoaded(variant)

        switch localModels.status {
        case .downloading(let activeVariant, let progress) where activeVariant == variant:
            VStack(alignment: .leading, spacing: 5) {
                ProgressView(value: progress)
                HStack {
                    Text(String(format: s.t("Downloading %.0f%%...", "正在下载 %.0f%%..."), progress * 100))
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(theme.textSecondary)
                    Spacer()
                    Button(s.t("Cancel", "取消")) {
                        localModels.cancelActiveOperation()
                    }
                    .controlSize(.small)
                }
            }
        case .loading(let activeVariant, let startedAt) where activeVariant == variant:
            TimelineView(.periodic(from: startedAt, by: 1)) { context in
                let elapsed = max(0, Int(context.date.timeIntervalSince(startedAt)))
                HStack(alignment: .top, spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.t("Loading model (\(elapsed)s)...", "正在加载模型 (\(elapsed)s)..."))
                            .font(.system(size: 12))
                            .monospacedDigit()
                            .foregroundStyle(theme.textPrimary)
                        Text(s.t("First load optimizes for GPU (~20s); cached loads take ~1-2s.", "首次加载需优化 GPU（约 20 秒），之后缓存加载约 1 至 2 秒。"))
                            .font(.system(size: 11))
                            .foregroundStyle(theme.textSecondary)
                    }
                    Spacer()
                    Button(s.t("Cancel", "取消")) {
                        localModels.cancelActiveOperation()
                    }
                    .controlSize(.small)
                }
            }
        default:
            if case .failed(let message) = localModels.status {
                Text(message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.dangerText)
            }

            HStack(spacing: 8) {
                if !downloaded {
                    Button(s.t("Download & Load", "下载并加载")) {
                        Task { await localModels.downloadAndLoad(variant: variant) }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.pillText)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(theme.pillBackground, in: RoundedRectangle(cornerRadius: 6))
                    .buttonStyle(.plain)
                    .disabled(localModels.isBusy)
                } else if !loaded {
                    Button(s.t("Load into RAM", "加载到内存")) {
                        Task { await localModels.loadSelected(variant: variant) }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.pillText)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(theme.pillBackground, in: RoundedRectangle(cornerRadius: 6))
                    .buttonStyle(.plain)
                    .disabled(localModels.isBusy)
                } else {
                    Button(s.t("Unload RAM", "释放内存")) {
                        Task { await localModels.unloadModel() }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(theme.border, lineWidth: 1)
                    )
                    .buttonStyle(.plain)
                    .disabled(localModels.isBusy)
                }

                if downloaded {
                    Button(s.t("Delete", "删除")) {
                        Task { await localModels.deleteModel(variant: variant) }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(theme.dangerText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(theme.dangerBg, in: RoundedRectangle(cornerRadius: 6))
                    .buttonStyle(.plain)
                    .disabled(localModels.isBusy)
                }

                Spacer()

                Text(localModelBadgeText(downloaded: downloaded, loaded: loaded))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(loaded ? theme.localBadgeText : theme.textTertiary)
            }
        }
    }

    private var permissionsSection: some View {
        settingsCard(title: s.t("Permissions", "系统权限")) {
            VStack(alignment: .leading, spacing: 12) {
                permissionRow(
                    title: s.t("Microphone", "麦克风"),
                    description: s.t("Needed to record voice for dictation.", "听写录音需要麦克风权限。"),
                    granted: permissions.microphoneAuthorized,
                    grantTitle: s.t("Request Access", "请求权限"),
                    grantAction: {
                        Task { _ = await permissions.requestMicrophonePermission() }
                    },
                    settingsAction: {
                        permissions.openMicrophoneSettings()
                    }
                )

                sectionDivider

                permissionRow(
                    title: s.t("Accessibility", "辅助功能"),
                    description: s.t("Needed to auto-paste into the active app and monitor global keys reliably.", "自动粘贴和稳定监听全局快捷键需要辅助功能权限。"),
                    granted: permissions.accessibilityTrusted,
                    grantTitle: s.t("Grant Access", "授权"),
                    grantAction: {
                        permissions.promptAccessibilityPermission()
                    },
                    settingsAction: {
                        permissions.openAccessibilitySettings()
                    }
                )

                sectionDivider

                permissionRow(
                    title: s.t("Screen & System Audio Recording", "屏幕与系统音频录制"),
                    description: s.t("Needed in Meetings to capture remote participants via ScreenCaptureKit.", "会议录制远端参会者声音需要 ScreenCaptureKit 权限。"),
                    granted: permissions.screenRecordingAuthorized,
                    grantTitle: s.t("Grant Access", "授权"),
                    grantAction: {
                        permissions.requestScreenRecordingPermission()
                    },
                    settingsAction: {
                        permissions.openScreenRecordingSettings()
                    }
                )

                sectionDivider

                permissionRow(
                    title: s.t("Calendars", "日历"),
                    description: s.t("Needed to show upcoming Google Calendar events and send pre-meeting reminders.", "读取即将开始的 Google Calendar 日程并发送会前提醒。"),
                    granted: permissions.calendarAuthorized,
                    grantTitle: s.t("Grant Access", "授权"),
                    grantAction: {
                        Task {
                            let granted = await permissions.requestCalendarPermission()
                            if granted {
                                await calendarController.refresh()
                            }
                        }
                    },
                    settingsAction: {
                        permissions.openCalendarSettings()
                    }
                )

                HStack {
                    Spacer()
                    Button(s.t("Refresh status", "刷新状态")) {
                        container.refreshPermissionsAndHotkeys()
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(theme.border, lineWidth: 1)
                    )
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(theme.textPrimary)

            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }

    private var sectionDivider: some View {
        Rectangle()
            .fill(theme.borderSubtle)
            .frame(height: 1)
    }

    private func permissionRow(
        title: String,
        description: String,
        granted: Bool,
        grantTitle: String,
        grantAction: @escaping () -> Void,
        settingsAction: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(granted ? theme.localBadgeText : theme.warningText)
                .frame(width: 8, height: 8)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                Text(description)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textSecondary)
            }
            Spacer()
            if granted {
                Text(s.t("Granted", "已授权"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.localBadgeText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(theme.localBadgeBg, in: Capsule())
            } else {
                Button(grantTitle, action: grantAction)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(theme.pillText)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(theme.pillBackground, in: RoundedRectangle(cornerRadius: 6))
                    .buttonStyle(.plain)
            }
            Button(s.t("Open Settings", "打开系统设置"), action: settingsAction)
                .font(.system(size: 11.5))
                .foregroundStyle(theme.textSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(theme.border, lineWidth: 1)
                )
                .buttonStyle(.plain)
        }
    }

    private var calendarPermissionStatusLabel: String {
        switch permissions.calendarStatus {
        case .notDetermined: s.t("Not requested", "未请求")
        case .writeOnly: s.t("Full access required", "需要完全访问权限")
        case .denied, .restricted: s.t("Denied", "已拒绝")
        case .fullAccess: s.t("Granted", "已授权")
        @unknown default: s.t("Not granted", "未授权")
        }
    }

    private func localModelBadgeText(downloaded: Bool, loaded: Bool) -> String {
        if loaded { return s.t("Loaded", "已加载") }
        if downloaded { return s.t("Downloaded", "已下载") }
        return s.t("Not downloaded", "未下载")
    }

    private func settingBinding<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { controller.settings[keyPath: keyPath] },
            set: { newValue in
                controller.updateSettings { $0[keyPath: keyPath] = newValue }
            }
        )
    }

    private var appLanguageBinding: Binding<AppLanguage> { settingBinding(\.appLanguage) }
    private var localModelPresetBinding: Binding<LocalWhisperModelPreset> { settingBinding(\.localModelPreset) }
    private var modelPresetBinding: Binding<GeminiModelPreset> { settingBinding(\.modelPreset) }
    private var meetingEngineModeBinding: Binding<TranscriptionEngineMode> { settingBinding(\.meetingEngineMode) }
    private var meetingModelPresetBinding: Binding<GeminiModelPreset> { settingBinding(\.meetingModelPreset) }
    private var meetingSummaryModelPresetBinding: Binding<MeetingSummaryModelPreset> { settingBinding(\.meetingSummaryModelPreset) }
    private var preferredMicrophoneBinding: Binding<String?> { settingBinding(\.preferredMicrophoneUID) }
    private var playSoundCuesBinding: Binding<Bool> { settingBinding(\.playSoundCues) }
    private var autoSpaceBinding: Binding<Bool> { settingBinding(\.autoSpaceCJKAndLatin) }
    private var stripTrailingPeriodBinding: Binding<Bool> { settingBinding(\.stripTrailingPeriodForShortText) }
    private var adaptStyleBinding: Binding<Bool> { settingBinding(\.adaptStyleToFrontmostApp) }
    private var polishLocalBinding: Binding<Bool> { settingBinding(\.polishLocalWithGemini) }
    private var commandModeBinding: Binding<Bool> { settingBinding(\.enableSelectionCommandMode) }
    private var pauseMediaBinding: Binding<Bool> { settingBinding(\.pauseMediaDuringDictation) }
    private var restoreClipboardBinding: Binding<Bool> { settingBinding(\.restoreClipboardAfterPaste) }
    private var calendarSyncEnabledBinding: Binding<Bool> { settingBinding(\.calendarSyncEnabled) }
    private var reminderLeadMinutesBinding: Binding<Int> { settingBinding(\.meetingReminderLeadMinutes) }
    private var reminderOnlyRealBinding: Binding<Bool> { settingBinding(\.reminderOnlyForRealMeetings) }
    private var skipAllDayAndDeclinedBinding: Binding<Bool> { settingBinding(\.skipAllDayAndDeclinedEvents) }
    private var autoSelectTemplateBinding: Binding<Bool> { settingBinding(\.autoSelectTemplateFromEvent) }
    private var injectCalendarContextBinding: Binding<Bool> { settingBinding(\.injectCalendarContextIntoAI) }
    private var compressMeetingAudioBinding: Binding<Bool> { settingBinding(\.compressMeetingAudioAfterTranscription) }
    private var meetingAudioRetentionBinding: Binding<Int> { settingBinding(\.meetingAudioRetentionDays) }

    private func formattedBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }

    private func calendarToggleBinding(for calendarID: String) -> Binding<Bool> {
        Binding(
            get: {
                guard let enabled = controller.settings.enabledCalendarIDs else { return true }
                return enabled.contains(calendarID)
            },
            set: { isEnabled in
                controller.updateSettings { settings in
                    var current = Set(settings.enabledCalendarIDs ?? calendarController.calendars.map(\.id))
                    if isEnabled {
                        current.insert(calendarID)
                    } else {
                        current.remove(calendarID)
                    }
                    settings.enabledCalendarIDs = Array(current).sorted()
                }
            }
        )
    }

    private func calendarHexValue(_ hexString: String) -> UInt32 {
        let cleaned = hexString.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        return UInt32(cleaned, radix: 16) ?? 0x8AB4F8
    }

    private var hotkeysBinding: Binding<[HotkeyBinding]> {
        Binding(
            get: { controller.settings.hotkeys },
            set: { newValue in
                controller.updateSettings { $0.hotkeys = AppSettings.normalizeHotkeys(newValue) }
            }
        )
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { launchAtLogin.isEnabled },
            set: { newValue in
                launchAtLogin.setEnabled(newValue)
            }
        )
    }

    private var apiKeySourceLabel: String {
        switch keychain.source {
        case .loading: s.t("Checking Keychain...", "正在检查钥匙串...")
        case .keychain: s.t("Loaded from Keychain", "已从钥匙串读取")
        case .environment: s.t("Loaded from GEMINI_API_KEY env", "已从 GEMINI_API_KEY 读取")
        case .none: s.t("Not set", "未设置")
        }
    }

    private func saveAPIKey() {
        do {
            try keychain.save(apiKeyDraft)
            keyStatusMessage = s.t("Saved to Keychain.", "已保存到钥匙串。")
            connectionMessage = nil
        } catch {
            keyStatusMessage = error.localizedDescription
        }
    }

    private func clearAPIKey() {
        do {
            try keychain.delete()
            apiKeyDraft = ""
            keyStatusMessage = s.t("Cleared Keychain entry.", "已清除钥匙串中的 Key。")
            connectionMessage = nil
        } catch {
            keyStatusMessage = error.localizedDescription
        }
    }

    private func runConnectionTest() async {
        isTestingConnection = true
        defer { isTestingConnection = false }
        do {
            try await controller.testConnection()
            connectionSucceeded = true
            connectionMessage = s.t(
                "Connected to \(controller.settings.resolvedModelID).",
                "已连接到 \(controller.settings.resolvedModelID)。"
            )
        } catch {
            connectionSucceeded = false
            connectionMessage = error.localizedDescription
        }
    }
}

import AppKit
import GisprCore
import SwiftUI
import UniformTypeIdentifiers

struct MeetingsView: View {
    let container: AppContainer
    let initialDetailTab: DetailTab

    @Environment(\.colorScheme) private var colorScheme
    @State private var titleDraft = ""
    @State private var searchText = ""
    @State private var selectedMeetingID: UUID?
    @State private var selectedUpcomingEventID: String?
    @State private var isAgendaExpanded = true
    @State private var detailTab: DetailTab
    @State private var isEditingTitle = false
    @State private var titleEditDraft = ""
    @State private var askQuestionDraft = ""
    @State private var didCopy = false
    @State private var copiedQAID: UUID?
    @State private var isListCollapsed = false
    @State private var showCompactDetail = true

    enum DetailTab: String, CaseIterable {
        case summary = "Summary"
        case transcript = "Transcript"
        case ask = "Ask"
    }

    init(container: AppContainer, initialDetailTab: DetailTab = .summary) {
        self.container = container
        self.initialDetailTab = initialDetailTab
        self._detailTab = State(initialValue: initialDetailTab)
    }

    private var theme: GisprTheme { GisprTheme(colorScheme: colorScheme) }
    private var meetingController: MeetingSessionController { container.meetingController }
    private var audioPlayer: MeetingAudioPlayer { container.meetingAudioPlayer }
    private var calendarController: CalendarSyncController { container.calendarController }
    private var permissions: PermissionsManager { container.permissions }
    private var s: AppStrings { AppStrings(language: container.controller.settings.appLanguage) }

    var body: some View {
        GeometryReader { proxy in
            let availableWidth = proxy.size.width
            let isCompactLayout = availableWidth < 640
            let listWidth: CGFloat = availableWidth >= 900 ? 240 : 196
            let horizontalPadding: CGFloat = availableWidth < 680 ? 16 : (availableWidth < 940 ? 22 : 28)
            let topPadding: CGFloat = availableWidth < 680 ? 20 : 28
            let innerWidth = max(240, availableWidth - horizontalPadding * 2)
            let detailWidth = (isCompactLayout || isListCollapsed)
                ? innerWidth
                : max(240, innerWidth - listWidth - 1)

            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 12) {
                    Text(s.destinationTitle(.meetings))
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)

                    if availableWidth >= 540 {
                        let todayCount = calendarController.todayEvents.count
                        if todayCount > 0 || !meetingController.meetings.isEmpty {
                            let totalDuration = meetingController.meetings.reduce(0) { $0 + $1.durationSeconds }
                            let metaText = todayCount > 0
                                ? s.t(
                                    "\(todayCount) upcoming · \(meetingController.meetings.count) recorded · \(MeetingRecord.formatDuration(totalDuration))",
                                    "今日 \(todayCount) 场 · \(meetingController.meetings.count) 条录音 · \(MeetingRecord.formatDuration(totalDuration))"
                                )
                                : s.t(
                                    "\(meetingController.meetings.count) recordings · \(MeetingRecord.formatDuration(totalDuration))",
                                    "\(meetingController.meetings.count) 条录音 · \(MeetingRecord.formatDuration(totalDuration))"
                                )
                            Text(metaText)
                                .font(.system(size: 11.5))
                                .monospacedDigit()
                                .foregroundStyle(theme.textTertiary)
                                .lineLimit(1)
                        }
                    }

                    Spacer()

                    meetingEngineSwitcher
                }

                recorderBar(availableWidth: innerWidth)

                Group {
                    if isCompactLayout {
                        if showCompactDetail && (selectedMeeting != nil || selectedUpcomingEvent != nil) {
                            meetingDetailPane(detailWidth: innerWidth, isCompactLayout: true)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(theme.surface)
                        } else {
                            meetingsListPane
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(theme.surfaceSubtle)
                        }
                    } else {
                        HStack(spacing: 0) {
                            if !isListCollapsed {
                                meetingsListPane
                                    .frame(width: listWidth)
                                    .background(theme.surfaceSubtle)

                                Rectangle()
                                    .fill(theme.border)
                                    .frame(width: 1)
                            }

                            meetingDetailPane(detailWidth: detailWidth, isCompactLayout: false)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(theme.surface)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(theme.border, lineWidth: 1)
                )
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.top, topPadding)
            .padding(.bottom, 20)
        }
        .onAppear {
            permissions.refresh()
            container.audioDevices.refresh()
            if permissions.calendarAuthorized && container.controller.settings.calendarSyncEnabled {
                Task { await calendarController.refresh() }
            }
            if selectedMeetingID == nil && selectedUpcomingEventID == nil {
                selectedMeetingID = meetingController.meetings.first?.id
            }
        }
        .onChange(of: meetingController.meetings.count) { _, _ in
            if let selected = selectedMeetingID,
               meetingController.meetings.contains(where: { $0.id == selected }) {
                return
            }
            if selectedUpcomingEventID == nil {
                selectedMeetingID = meetingController.meetings.first?.id
            }
        }
    }

    private var meetingEngineSwitcher: some View {
        EngineModeSegmentedControl(
            selected: container.controller.settings.meetingEngineMode,
            theme: theme,
            language: container.controller.settings.appLanguage
        ) { mode in
            container.controller.updateSettings { $0.meetingEngineMode = mode }
        }
        .help(s.t("Meetings engine (independent from Dictation)", "会议引擎（独立于听写）"))
    }

    private var activeSummaryModelShortLabel: String {
        let settings = container.controller.settings
        if settings.meetingSummaryModelPreset == .custom {
            return MeetingSummaryModelPreset.displayShortLabel(for: settings.resolvedMeetingSummaryModelID)
        }
        return settings.meetingSummaryModelPreset.shortLabel
    }

    private var activeMicrophoneName: String {
        guard let uid = container.controller.settings.preferredMicrophoneUID,
              let device = container.audioDevices.devices.first(where: { $0.id == uid }) else {
            return s.t("System Default", "系统默认")
        }
        return device.name
    }

    private func recorderBar(availableWidth: CGFloat) -> some View {
        let useTwoRowRecorder = availableWidth < 740
        let useTwoRowEvent = availableWidth < 700
        let useTwoRowRecording = availableWidth < 620

        return VStack(alignment: .leading, spacing: 10) {
            switch meetingController.state {
            case .recording(_, let title, let startedAt, let includeSystem):
                TimelineView(.periodic(from: startedAt, by: 0.5)) { context in
                    let elapsed = context.date.timeIntervalSince(startedAt)
                    if useTwoRowRecording {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(GisprTheme.accent)
                                    .frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(title)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(theme.textPrimary)
                                        .lineLimit(1)
                                    Text("\(includeSystem ? s.t("Mic + System", "麦克风 + 系统") : s.t("Mic only", "仅麦克风")) · \(activeMicrophoneName)")
                                        .font(.system(size: 11))
                                        .foregroundStyle(theme.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Text(MeetingRecord.formatDuration(elapsed))
                                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(theme.textPrimary)
                            }
                            HStack(spacing: 8) {
                                Spacer()
                                recordingActionButtons
                            }
                        }
                    } else {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(GisprTheme.accent)
                                .frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(title)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(theme.textPrimary)
                                    .lineLimit(1)
                                Text("\(includeSystem ? s.t("Mic + System Audio", "麦克风 + 系统音频") : s.t("Mic only", "仅麦克风")) · \(activeMicrophoneName)")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(theme.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text(MeetingRecord.formatDuration(elapsed))
                                .font(.system(size: 13, weight: .medium, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(theme.textPrimary)
                            recordingActionButtons
                        }
                    }
                }

                HStack(spacing: 16) {
                    levelMeter(label: s.t("Mic", "麦克风"), level: meetingController.micLevel, color: theme.textPrimary)
                    if includeSystem {
                        levelMeter(label: s.t("System", "系统"), level: meetingController.systemAudioLevel, color: theme.localBadgeText)
                    }
                }

            case .processing(_, let stage):
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(processingLabel(stage))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                    Spacer()
                }

            case .idle, .failed:
                if let event = selectedUpcomingEvent {
                    if useTwoRowEvent {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                eventCountdownBadge(for: event)
                                Text(event.title)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(theme.textPrimary)
                                    .lineLimit(1)
                                Spacer()
                                unlinkEventButton
                            }
                            HStack(spacing: 8) {
                                eventTemplateBadge(for: event)
                                Spacer()
                                joinAndRecordButton(for: event)
                            }
                        }
                    } else {
                        HStack(spacing: 8) {
                            eventCountdownBadge(for: event)
                            Text(event.title)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(theme.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            eventTemplateBadge(for: event)
                            unlinkEventButton
                            joinAndRecordButton(for: event)
                        }
                    }
                } else if useTwoRowRecorder {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            meetingTitleField
                            recordMeetingButton
                        }
                        HStack(spacing: 8) {
                            templateMenuPicker
                            micBadgePill
                            Spacer()
                            systemAudioToggle
                        }
                    }
                } else {
                    HStack(spacing: 8) {
                        meetingTitleField
                        templateMenuPicker
                        micBadgePill
                        systemAudioToggle
                        recordMeetingButton
                    }
                }

                if case .failed(_, let message) = meetingController.state {
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(theme.dangerText)
                }

                if container.controller.settings.meetingEngineMode != .localOnly && container.keychain.source == .none {
                    HStack(spacing: 6) {
                        Image(systemName: "key.fill")
                            .foregroundStyle(theme.warningText)
                            .font(.system(size: 11))
                        Text(s.t(
                            "Add a Gemini API key in Settings to transcribe and summarize meetings with Gemini.",
                            "请在设置中添加 Gemini API Key，以便使用 Gemini 转写和总结会议。"
                        ))
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textSecondary)
                        Spacer()
                    }
                }

                if meetingController.captureSystemAudio && !permissions.screenRecordingAuthorized {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(theme.warningText)
                            .font(.system(size: 11))
                        Text(s.t(
                            "Screen & System Audio permission needed to record remote participants.",
                            "录制远端参会者需要屏幕与系统音频录制权限。"
                        ))
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textSecondary)
                        Spacer()
                        Button(s.t("Grant", "授权")) {
                            permissions.requestScreenRecordingPermission()
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.warningText)
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(12)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }

    @ViewBuilder
    private var recordingActionButtons: some View {
        Button(s.t("Cancel", "取消")) {
            Task { await meetingController.cancelMeeting() }
        }
        .font(.system(size: 12))
        .foregroundStyle(theme.textSecondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .fixedSize(horizontal: true, vertical: false)
        .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 7))
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(theme.border, lineWidth: 1)
        )
        .buttonStyle(.plain)

        Button(s.t("Stop & Summarize", "停止并总结")) {
            Task {
                await meetingController.stopAndProcessMeeting()
                selectedMeetingID = meetingController.meetings.first?.id
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .fixedSize(horizontal: true, vertical: false)
        .background(GisprTheme.accent, in: RoundedRectangle(cornerRadius: 7))
        .buttonStyle(.plain)
    }

    private func eventCountdownBadge(for event: CalendarEvent) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(Color(hex: Self.hexValue(from: event.calendarColorHex)))
                .frame(width: 6, height: 6)
            Text(eventCountdownLabel(for: event))
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(theme.geminiBadgeText)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .fixedSize(horizontal: true, vertical: false)
        .background(theme.geminiBadgeBg, in: RoundedRectangle(cornerRadius: 6))
    }

    private func eventTemplateBadge(for event: CalendarEvent) -> some View {
        Text(s.t(
            "Template: \(s.meetingTemplateName(event.recommendedTemplate))",
            "模板：\(s.meetingTemplateName(event.recommendedTemplate))"
        ))
        .font(.system(size: 11))
        .foregroundStyle(theme.textSecondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4.5)
        .fixedSize(horizontal: true, vertical: false)
        .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }

    private var unlinkEventButton: some View {
        Button {
            selectedUpcomingEventID = nil
            selectedMeetingID = meetingController.meetings.first?.id
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(theme.textTertiary)
        }
        .buttonStyle(.plain)
        .help(s.t("Unlink event", "取消关联日程"))
    }

    private func joinAndRecordButton(for event: CalendarEvent) -> some View {
        Button {
            Task {
                await container.startMeetingFromCalendar(event, openURL: event.meetingURL != nil)
                selectedUpcomingEventID = nil
                selectedMeetingID = meetingController.meetings.first?.id
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(GisprTheme.accent)
                    .frame(width: 7, height: 7)
                Text(event.meetingURL != nil ? s.t("Join & Record", "加入并录音") : s.t("Record Event", "录制此会议"))
                    .font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(theme.pillText)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .fixedSize(horizontal: true, vertical: false)
            .background(theme.pillBackground, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
    }

    private var meetingTitleField: some View {
        TextField(s.t("Meeting title (optional)", "会议标题（可选）"), text: $titleDraft)
            .textFieldStyle(.plain)
            .font(.system(size: 12.5))
            .foregroundStyle(theme.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 7))
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(theme.border, lineWidth: 1)
            )
    }

    private var templateMenuPicker: some View {
        Picker("", selection: Bindable(meetingController).selectedTemplate) {
            ForEach(MeetingSummaryTemplate.allCases) { template in
                Text(s.meetingTemplateName(template)).tag(template)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .fixedSize()
    }

    private var micBadgePill: some View {
        HStack(spacing: 5) {
            Image(systemName: "mic.fill")
                .font(.system(size: 10))
                .foregroundStyle(theme.localBadgeText)
            Text(activeMicrophoneName)
                .font(.system(size: 11.5))
                .foregroundStyle(theme.textSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5.5)
        .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 7))
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(theme.border, lineWidth: 1)
        )
        .help(s.t("Configured in Settings -> Microphone", "可在 设置 -> 麦克风 中修改"))
    }

    private var systemAudioToggle: some View {
        Toggle(s.t("System Audio", "系统音频"), isOn: Bindable(meetingController).captureSystemAudio)
            .toggleStyle(.checkbox)
            .font(.system(size: 12))
            .foregroundStyle(theme.textSecondary)
            .fixedSize()
    }

    private var recordMeetingButton: some View {
        Button {
            let submittedTitle = titleDraft
            titleDraft = ""
            let micLabel = activeMicrophoneName
            Task {
                await meetingController.startMeeting(
                    title: submittedTitle,
                    template: meetingController.selectedTemplate,
                    microphoneName: micLabel
                )
                selectedMeetingID = meetingController.meetings.first?.id
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(GisprTheme.accent)
                    .frame(width: 7, height: 7)
                Text(s.t("Record Meeting", "开始录制会议"))
                    .font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(theme.pillText)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .fixedSize(horizontal: true, vertical: false)
            .background(theme.pillBackground, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
    }

    private func levelMeter(label: String, level: Float, color: Color) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(theme.textSecondary)
                .frame(width: 44, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(theme.borderSubtle)
                    Capsule()
                        .fill(color)
                        .frame(width: max(4, geo.size.width * CGFloat(min(1, max(0, level)))))
                        .animation(.easeOut(duration: 0.1), value: level)
                }
            }
            .frame(height: 5)
        }
    }

    private var meetingsListPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textTertiary)
                TextField(s.t("Search meetings...", "搜索会议..."), text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textPrimary)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.textTertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 7))
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(theme.border, lineWidth: 1)
            )
            .padding(9)

            Rectangle()
                .fill(theme.borderSubtle)
                .frame(height: 1)

            if filteredUpcomingEvents.isEmpty && filteredMeetings.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "waveform.and.person.filled")
                        .font(.title3)
                        .foregroundStyle(theme.textTertiary)
                    Text(meetingController.meetings.isEmpty ? s.t("No meetings yet", "暂无会议记录") : s.t("No matching meetings", "没有匹配的会议"))
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        if !filteredUpcomingEvents.isEmpty {
                            Text(s.t("UPCOMING", "即将开始"))
                                .font(.system(size: 10, weight: .bold))
                                .tracking(0.6)
                                .foregroundStyle(theme.textTertiary)
                                .padding(.horizontal, 10)
                                .padding(.top, 6)
                                .padding(.bottom, 2)

                            ForEach(filteredUpcomingEvents) { event in
                                let isSelected = selectedUpcomingEventID == event.id
                                Button {
                                    selectedUpcomingEventID = event.id
                                    selectedMeetingID = nil
                                    isEditingTitle = false
                                    showCompactDetail = true
                                } label: {
                                    HStack(spacing: 8) {
                                        RoundedRectangle(cornerRadius: 2)
                                            .fill(Color(hex: Self.hexValue(from: event.calendarColorHex)))
                                            .frame(width: 3, height: 30)

                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(event.title)
                                                .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                                .foregroundStyle(theme.textPrimary)
                                                .lineLimit(1)
                                            HStack(spacing: 5) {
                                                Text(eventCountdownLabel(for: event))
                                                    .foregroundStyle(isImminent(event) ? theme.warningText : theme.textTertiary)
                                                    .monospacedDigit()
                                                if let platform = event.videoPlatform {
                                                    Text(platform.shortLabel)
                                                        .font(.system(size: 9.5, weight: .semibold))
                                                        .foregroundStyle(theme.geminiBadgeText)
                                                        .padding(.horizontal, 4)
                                                        .padding(.vertical, 1)
                                                        .background(theme.geminiBadgeBg, in: RoundedRectangle(cornerRadius: 4))
                                                }
                                                Spacer()
                                            }
                                            .font(.system(size: 10))
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 7)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7)
                                            .fill(isSelected ? theme.selection : .clear)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if !filteredMeetings.isEmpty {
                            if !filteredUpcomingEvents.isEmpty {
                                Text(s.t("RECORDED", "已录制"))
                                    .font(.system(size: 10, weight: .bold))
                                    .tracking(0.6)
                                    .foregroundStyle(theme.textTertiary)
                                    .padding(.horizontal, 10)
                                    .padding(.top, 10)
                                    .padding(.bottom, 2)
                            }

                            ForEach(filteredMeetings) { meeting in
                                let isSelected = selectedUpcomingEventID == nil && selectedMeeting?.id == meeting.id
                                Button {
                                    selectedUpcomingEventID = nil
                                    selectedMeetingID = meeting.id
                                    isEditingTitle = false
                                    meetingController.clearAskError()
                                    showCompactDetail = true
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(meeting.title)
                                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                            .foregroundStyle(theme.textPrimary)
                                            .lineLimit(1)
                                        HStack(spacing: 5) {
                                            Text(meeting.createdAt.formatted(.dateTime.month(.abbreviated).day()))
                                                .lineLimit(1)
                                            Text(MeetingRecord.formatDuration(meeting.durationSeconds))
                                                .monospacedDigit()
                                                .lineLimit(1)
                                            Text(s.meetingTemplateName(meeting.summaryTemplate))
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundStyle(theme.textSecondary)
                                                .lineLimit(1)
                                                .padding(.horizontal, 4)
                                                .padding(.vertical, 1)
                                                .background(theme.surface, in: RoundedRectangle(cornerRadius: 4))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 4)
                                                        .strokeBorder(theme.border, lineWidth: 1)
                                                )
                                            Spacer()
                                            Circle()
                                                .fill(statusColor(for: meeting.status))
                                                .frame(width: 6, height: 6)
                                        }
                                        .font(.system(size: 10))
                                        .foregroundStyle(theme.textTertiary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7)
                                            .fill(isSelected ? theme.selection : .clear)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(7)
                }
            }
        }
    }

    @ViewBuilder
    private func meetingDetailPane(detailWidth: CGFloat, isCompactLayout: Bool) -> some View {
        let isCompactHeader = detailWidth < 540
        let stackTabControls = detailWidth < 560

        if let event = selectedUpcomingEvent {
            upcomingEventDetailPane(for: event, detailWidth: detailWidth, isCompactLayout: isCompactLayout)
        } else if let meeting = selectedMeeting {
            VStack(alignment: .leading, spacing: 12) {
                if isCompactLayout {
                    Button {
                        showCompactDetail = false
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 11, weight: .semibold))
                            Text(s.t("Meetings", "会议列表"))
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }

                if isCompactHeader {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .center, spacing: 8) {
                            if !isCompactLayout {
                                listToggleButton
                            }
                            meetingTitleHeader(for: meeting)
                            Spacer(minLength: 6)
                            actionButton(label: didCopy ? s.t("Copied", "已复制") : s.t("Copy", "复制"), tint: didCopy ? theme.localBadgeText : theme.textSecondary) {
                                copyMeeting(meeting)
                            }
                            Menu {
                                Button(s.t("Export .md", "导出 .md")) { exportMarkdown(meeting) }
                                Button(s.t("Reveal Audio", "打开音频文件夹")) { revealAudioDirectory(for: meeting) }
                                Divider()
                                Button(s.t("Delete meeting", "删除会议"), role: .destructive) {
                                    meetingController.deleteMeeting(id: meeting.id)
                                    if isCompactLayout { showCompactDetail = false }
                                }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(theme.textSecondary)
                                    .frame(width: 26, height: 24)
                                    .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6)
                                            .strokeBorder(theme.border, lineWidth: 1)
                                    )
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }
                        meetingMetadataStrip(for: meeting)
                    }
                } else {
                    HStack(alignment: .top, spacing: 10) {
                        if !isCompactLayout {
                            listToggleButton
                                .padding(.top, 2)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            meetingTitleHeader(for: meeting)
                            meetingMetadataStrip(for: meeting)
                        }

                        Spacer(minLength: 8)

                        actionButton(label: didCopy ? s.t("Copied", "已复制") : s.t("Copy", "复制"), tint: didCopy ? theme.localBadgeText : theme.textSecondary) {
                            copyMeeting(meeting)
                        }

                        actionButton(label: s.t("Export .md", "导出 .md")) {
                            exportMarkdown(meeting)
                        }

                        actionButton(label: s.t("Audio", "音频")) {
                            revealAudioDirectory(for: meeting)
                        }

                        Button {
                            meetingController.deleteMeeting(id: meeting.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.textSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .strokeBorder(theme.border, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .help(s.t("Delete meeting and saved audio", "删除会议及已保存音频"))
                    }
                }

                if !meeting.attendees.isEmpty || !meeting.calendarNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    calendarContextStrip(attendees: meeting.attendees, notes: meeting.calendarNotes)
                }

                if case .failed(let errorMessage) = meeting.status {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(theme.warningText)
                        Text(errorMessage)
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textPrimary)
                            .lineLimit(2)
                        Spacer()
                        Button(s.t("Retry", "重试")) {
                            Task { await meetingController.retryProcessing(meetingID: meeting.id) }
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.pillText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(theme.pillBackground, in: RoundedRectangle(cornerRadius: 6))
                        .buttonStyle(.plain)
                        .disabled(meetingController.isRecording || meetingController.isProcessing)
                    }
                    .padding(9)
                    .background(theme.warningBg, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(theme.warningBorder, lineWidth: 1)
                    )
                }

                if stackTabControls {
                    VStack(alignment: .leading, spacing: 8) {
                        detailTabSegmentedBar
                        if detailTab == .summary, !meeting.transcript.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                summaryToolbarControls(for: meeting)
                            }
                        }
                    }
                } else {
                    HStack {
                        detailTabSegmentedBar
                        Spacer()
                        if detailTab == .summary, !meeting.transcript.isEmpty {
                            summaryToolbarControls(for: meeting)
                        }
                    }
                }

                Rectangle()
                    .fill(theme.borderSubtle)
                    .frame(height: 1)

                detailTabContent(for: meeting)

                let audioDir = meetingController.audioDirectoryURL(for: meeting.id)
                if meeting.status != .recording && audioPlayer.hasPlayableAudio(for: meeting, in: audioDir) {
                    Rectangle()
                        .fill(theme.borderSubtle)
                        .frame(height: 1)

                    meetingAudioPlayerBar(for: meeting, audioDirectory: audioDir)
                }
            }
            .padding(detailWidth < 500 ? 12 : 16)
            .onChange(of: meeting.id) { _, newID in
                if let loaded = audioPlayer.loadedMeetingID, loaded != newID {
                    audioPlayer.stop()
                }
            }
            .onDisappear {
                audioPlayer.stop()
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "doc.text")
                    .font(.title2)
                    .foregroundStyle(theme.textTertiary)
                Text(s.t("Select a meeting", "选择一条会议"))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                Text(s.t(
                    "Record a meeting above to capture system audio and microphone with speaker labels and structured notes.",
                    "在上方开始录制会议，自动采集麦克风和系统音频，生成说话人转写与结构化纪要。"
                ))
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
        }
    }

    private var listToggleButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                isListCollapsed.toggle()
            }
        } label: {
            Image(systemName: "sidebar.squares.left")
                .font(.system(size: 12))
                .foregroundStyle(theme.textTertiary)
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isListCollapsed ? s.t("Show meetings list", "显示会议列表") : s.t("Hide meetings list", "隐藏会议列表"))
    }

    @ViewBuilder
    private func meetingTitleHeader(for meeting: MeetingRecord) -> some View {
        if isEditingTitle {
            TextField("Meeting title", text: $titleEditDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 15.5, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 5))
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(theme.border, lineWidth: 1)
                )
                .onSubmit {
                    commitTitleRename(for: meeting)
                }
        } else {
            HStack(spacing: 6) {
                Text(meeting.title)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                    .onTapGesture {
                        beginTitleRename(for: meeting)
                    }

                Button {
                    beginTitleRename(for: meeting)
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textTertiary)
                }
                .buttonStyle(.plain)
                .help(s.t("Rename meeting", "重命名会议"))
            }
        }
    }

    private func meetingMetadataStrip(for meeting: MeetingRecord) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                Text(meeting.createdAt, style: .date)
                Text(meeting.createdAt, style: .time)
                    .monospacedDigit()
                Text(MeetingRecord.formatDuration(meeting.durationSeconds))
                    .monospacedDigit()
                Text(meeting.captureSystemAudio ? s.t("Mic + System", "麦克风 + 系统") : s.t("Mic only", "仅麦克风"))
                if !meeting.microphoneName.isEmpty {
                    Text(meeting.microphoneName)
                        .lineLimit(1)
                }
                if !meeting.summaryModelID.isEmpty {
                    Text(MeetingSummaryModelPreset.displayShortLabel(for: meeting.summaryModelID))
                        .lineLimit(1)
                }
                Text(s.meetingStatusLabel(meeting.status))
                    .foregroundStyle(statusColor(for: meeting.status))
            }
            .fixedSize(horizontal: true, vertical: false)
            .font(.system(size: 11))
            .foregroundStyle(theme.textTertiary)
        }
    }

    private var detailTabSegmentedBar: some View {
        HStack(spacing: 2) {
            ForEach(DetailTab.allCases, id: \.self) { tab in
                let isSelected = detailTab == tab
                Button {
                    detailTab = tab
                } label: {
                    Text(detailTabLabel(tab))
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? theme.textPrimary : theme.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .fixedSize(horizontal: true, vertical: false)
                        .background(
                            RoundedRectangle(cornerRadius: 5)
                                .fill(isSelected ? theme.surface : .clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 5)
                                .strokeBorder(isSelected ? theme.border : .clear, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 7))
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(theme.borderSubtle, lineWidth: 1)
        )
    }

    private func summaryToolbarControls(for meeting: MeetingRecord) -> some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(MeetingSummaryModelPreset.allCases.filter { $0 != .custom }) { preset in
                    Button {
                        container.controller.updateSettings { $0.meetingSummaryModelPreset = preset }
                        Task {
                            await meetingController.regenerateSummary(
                                meetingID: meeting.id,
                                template: meeting.summaryTemplate
                            )
                        }
                    } label: {
                        if container.controller.settings.meetingSummaryModelPreset == preset {
                            Label(preset.shortLabel, systemImage: "checkmark")
                        } else {
                            Text(preset.shortLabel)
                        }
                    }
                }

                let customID = container.controller.settings.meetingSummaryCustomModelID
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !customID.isEmpty {
                    Divider()
                    Button {
                        container.controller.updateSettings { $0.meetingSummaryModelPreset = .custom }
                        Task {
                            await meetingController.regenerateSummary(
                                meetingID: meeting.id,
                                template: meeting.summaryTemplate
                            )
                        }
                    } label: {
                        if container.controller.settings.meetingSummaryModelPreset == .custom {
                            Label(customID, systemImage: "checkmark")
                        } else {
                            Text(customID)
                        }
                    }
                }
            } label: {
                Text(s.t("Model: \(activeSummaryModelShortLabel)", "模型：\(activeSummaryModelShortLabel)"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(theme.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4.5)
                    .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(theme.border, lineWidth: 1)
                    )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(meetingController.isRecording || meetingController.isProcessing)

            Menu {
                ForEach(MeetingSummaryTemplate.allCases) { template in
                    Button(s.meetingTemplateName(template)) {
                        Task {
                            await meetingController.regenerateSummary(
                                meetingID: meeting.id,
                                template: template
                            )
                        }
                    }
                }
            } label: {
                Text(s.t(
                    "Template: \(s.meetingTemplateName(meeting.summaryTemplate))",
                    "模板：\(s.meetingTemplateName(meeting.summaryTemplate))"
                ))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(theme.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4.5)
                    .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(theme.border, lineWidth: 1)
                    )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(meetingController.isRecording || meetingController.isProcessing)

            actionButton(label: s.t("Regenerate", "重新生成")) {
                Task {
                    await meetingController.regenerateSummary(
                        meetingID: meeting.id,
                        template: meeting.summaryTemplate
                    )
                }
            }
            .disabled(meetingController.isRecording || meetingController.isProcessing)
        }
    }

    @ViewBuilder
    private func detailTabContent(for meeting: MeetingRecord) -> some View {
        switch detailTab {
        case .summary:
            ScrollView {
                if meetingController.streamingSummaryMeetingID == meeting.id {
                    if meetingController.streamingSummaryMarkdown.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text(s.t("Generating Markdown summary...", "正在生成 Markdown 总结..."))
                                .font(.system(size: 13))
                                .foregroundStyle(theme.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 6)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            MeetingMarkdownView(
                                markdown: meetingController.streamingSummaryMarkdown,
                                theme: theme,
                                language: container.controller.settings.appLanguage
                            )
                            Text(s.t("Streaming summary...", "正在流式生成总结..."))
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.textTertiary)
                        }
                        .padding(.vertical, 2)
                    }
                } else if meeting.summaryMarkdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(s.t("No summary generated yet.", "尚未生成总结。"))
                        .font(.system(size: 13))
                        .foregroundStyle(theme.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                } else {
                    MeetingMarkdownView(
                        markdown: meeting.summaryMarkdown,
                        theme: theme,
                        language: container.controller.settings.appLanguage,
                        onToggleTask: { taskIndex in
                            meetingController.toggleSummaryTask(meetingID: meeting.id, taskIndex: taskIndex)
                        }
                    )
                    .padding(.vertical, 2)
                }
            }

        case .transcript:
            let audioDir = meetingController.audioDirectoryURL(for: meeting.id)
            let canPlay = meeting.status != .recording && audioPlayer.hasPlayableAudio(for: meeting, in: audioDir)
            let activePlaybackTime: TimeInterval? = (audioPlayer.loadedMeetingID == meeting.id && (audioPlayer.isPlaying || audioPlayer.currentTime > 0))
                ? audioPlayer.currentTime
                : nil

            ScrollView {
                if meeting.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(s.t("No transcript yet.", "暂无转写内容。"))
                        .font(.system(size: 13))
                        .foregroundStyle(theme.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                } else {
                    MeetingTranscriptView(
                        transcript: meeting.transcript,
                        segments: meeting.transcriptSegments,
                        speakerNames: meeting.speakerNames,
                        attendees: meeting.attendees,
                        theme: theme,
                        language: container.controller.settings.appLanguage,
                        currentPlaybackTime: activePlaybackTime,
                        onSeekAudio: canPlay ? { targetSeconds in
                            audioPlayer.seek(
                                to: targetSeconds,
                                meeting: meeting,
                                audioDirectory: audioDir,
                                autoplay: true
                            )
                        } : nil,
                        onRenameSpeaker: { speakerKey, newName in
                            meetingController.renameSpeaker(
                                meetingID: meeting.id,
                                speakerKey: speakerKey,
                                newName: newName
                            )
                        }
                    )
                    .padding(.vertical, 2)
                }
            }

        case .ask:
            askPane(for: meeting)
        }
    }

    private func askPane(for meeting: MeetingRecord) -> some View {
        let bottomAnchorID = "ask-chat-bottom"
        let hasPendingTurn = meetingController.pendingAskMeetingID == meeting.id && meetingController.pendingAskQuestion != nil

        return VStack(alignment: .leading, spacing: 10) {
            ScrollViewReader { proxy in
                ScrollView {
                    if meeting.qaEntries.isEmpty && !hasPendingTurn {
                        VStack(spacing: 6) {
                            Text(s.t("Ask anything about \"\(meeting.title)\"", "围绕「\(meeting.title)」提问"))
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(theme.textPrimary)
                            Text(s.t("Answers are grounded strictly in this meeting's transcript.", "回答严格基于本场会议的转写内容。"))
                                .font(.system(size: 12))
                                .foregroundStyle(theme.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 48)
                    } else {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(meeting.qaEntries) { entry in
                                VStack(alignment: .leading, spacing: 7) {
                                    askUserBubble(entry.question)

                                    VStack(alignment: .leading, spacing: 8) {
                                        MeetingMarkdownView(
                                            markdown: entry.answer,
                                            theme: theme,
                                            language: container.controller.settings.appLanguage,
                                            maxWidth: nil
                                        )

                                        HStack(spacing: 8) {
                                            Text(entry.createdAt, style: .time)
                                                .font(.system(size: 10.5))
                                                .monospacedDigit()
                                                .foregroundStyle(theme.textTertiary)
                                            if !entry.modelID.isEmpty {
                                                Text(MeetingSummaryModelPreset.displayShortLabel(for: entry.modelID))
                                                    .font(.system(size: 10.5))
                                                    .foregroundStyle(theme.textTertiary)
                                            }
                                            Spacer()
                                            Button(copiedQAID == entry.id ? s.t("Copied", "已复制") : s.t("Copy", "复制")) {
                                                NSPasteboard.general.clearContents()
                                                NSPasteboard.general.setString(entry.answer, forType: .string)
                                                copiedQAID = entry.id
                                                Task { @MainActor in
                                                    try? await Task.sleep(for: .milliseconds(1400))
                                                    if copiedQAID == entry.id { copiedQAID = nil }
                                                }
                                            }
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(copiedQAID == entry.id ? theme.localBadgeText : theme.textSecondary)
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(12)
                                    .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 9))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 9)
                                            .strokeBorder(theme.border, lineWidth: 1)
                                    )
                                }
                            }

                            if hasPendingTurn, let pendingQuestion = meetingController.pendingAskQuestion {
                                VStack(alignment: .leading, spacing: 7) {
                                    askUserBubble(pendingQuestion)

                                    VStack(alignment: .leading, spacing: 8) {
                                        if meetingController.streamingAskAnswer.isEmpty {
                                            HStack(spacing: 8) {
                                                ProgressView()
                                                    .controlSize(.small)
                                                Text(s.t("Thinking...", "思考中..."))
                                                    .font(.system(size: 12.5))
                                                    .foregroundStyle(theme.textSecondary)
                                            }
                                        } else {
                                            MeetingMarkdownView(
                                                markdown: meetingController.streamingAskAnswer,
                                                theme: theme,
                                                language: container.controller.settings.appLanguage,
                                                maxWidth: nil
                                            )
                                            Text(s.t("Streaming...", "输出中..."))
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(theme.textTertiary)
                                        }
                                    }
                                    .padding(12)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 9))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 9)
                                            .strokeBorder(theme.border, lineWidth: 1)
                                    )
                                }
                            }

                            Color.clear
                                .frame(height: 1)
                                .id(bottomAnchorID)
                        }
                        .padding(.vertical, 4)
                    }
                }
                .onAppear {
                    scrollAskToBottom(proxy, id: bottomAnchorID, animated: false)
                }
                .onChange(of: meeting.id) { _, _ in
                    scrollAskToBottom(proxy, id: bottomAnchorID, animated: false)
                }
                .onChange(of: meeting.qaEntries.count) { _, _ in
                    scrollAskToBottom(proxy, id: bottomAnchorID, animated: true)
                }
                .onChange(of: meetingController.pendingAskQuestion) { _, _ in
                    scrollAskToBottom(proxy, id: bottomAnchorID, animated: true)
                }
                .onChange(of: meetingController.streamingAskAnswer.count) { _, _ in
                    scrollAskToBottom(proxy, id: bottomAnchorID, animated: false)
                }
            }

            if let error = meetingController.askErrorMessage {
                Text(error)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.dangerText)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(s.askQuickPrompts, id: \.self) { prompt in
                        Button(prompt) {
                            submitQuestion(prompt, for: meeting)
                        }
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(theme.surfaceSubtle, in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(theme.border, lineWidth: 1)
                        )
                        .buttonStyle(.plain)
                        .disabled(meetingController.isAskingQuestion)
                    }
                }
            }

            HStack(spacing: 8) {
                TextField(s.t("Ask about decisions, owners, deadlines...", "询问决策、负责人、截止时间..."), text: $askQuestionDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(theme.border, lineWidth: 1)
                    )
                    .onSubmit {
                        submitQuestion(askQuestionDraft, for: meeting)
                    }

                Button {
                    submitQuestion(askQuestionDraft, for: meeting)
                } label: {
                    if meetingController.isAskingQuestion {
                        ProgressView()
                            .controlSize(.small)
                            .tint(theme.pillText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                    } else {
                        Text(s.t("Ask", "提问"))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(theme.pillText)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7.5)
                    }
                }
                .background(theme.pillBackground, in: RoundedRectangle(cornerRadius: 8))
                .buttonStyle(.plain)
                .disabled(
                    meetingController.isAskingQuestion
                    || askQuestionDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
            }
        }
    }

    private func askUserBubble(_ text: String) -> some View {
        HStack {
            Spacer(minLength: 48)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(theme.textPrimary)
                .textSelection(.enabled)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(theme.selection, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func scrollAskToBottom(_ proxy: ScrollViewProxy, id: String, animated: Bool) {
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeOut(duration: 0.18)) {
                    proxy.scrollTo(id, anchor: .bottom)
                }
            } else {
                proxy.scrollTo(id, anchor: .bottom)
            }
        }
    }

    private func actionButton(label: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(label, action: action)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(tint ?? theme.textSecondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .fixedSize(horizontal: true, vertical: false)
            .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(theme.border, lineWidth: 1)
            )
            .buttonStyle(.plain)
    }

    private var selectedUpcomingEvent: CalendarEvent? {
        guard let selectedUpcomingEventID else { return nil }
        return calendarController.upcomingEvents.first { $0.id == selectedUpcomingEventID }
    }

    private var filteredUpcomingEvents: [CalendarEvent] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return calendarController.upcomingEvents }
        return calendarController.upcomingEvents.filter { event in
            event.title.lowercased().contains(query)
                || event.calendarName.lowercased().contains(query)
                || event.attendees.contains { $0.preferredName.lowercased().contains(query) }
        }
    }

    private func isImminent(_ event: CalendarEvent) -> Bool {
        let delta = event.startDate.timeIntervalSinceNow
        return delta <= 15 * 60 && event.endDate > Date()
    }

    private func eventCountdownLabel(for event: CalendarEvent) -> String {
        let now = Date()
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        let deltaMinutes = Int(ceil(event.startDate.timeIntervalSince(now) / 60))
        if event.startDate <= now && event.endDate > now {
            return s.t("Now", "进行中")
        }
        if deltaMinutes > 0 && deltaMinutes <= 30 {
            return s.t("In \(deltaMinutes)m", "\(deltaMinutes) 分钟后")
        }
        return "\(formatter.string(from: event.startDate))-\(formatter.string(from: event.endDate))"
    }

    private func upcomingEventDetailPane(
        for event: CalendarEvent,
        detailWidth: CGFloat,
        isCompactLayout: Bool
    ) -> some View {
        let isCompactHeader = detailWidth < 520

        return VStack(alignment: .leading, spacing: 14) {
            if isCompactLayout {
                Button {
                    showCompactDetail = false
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                        Text(s.t("Meetings", "会议列表"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(theme.textSecondary)
                }
                .buttonStyle(.plain)
            }

            if isCompactHeader {
                VStack(alignment: .leading, spacing: 10) {
                    upcomingEventTitleBlock(for: event, isCompactLayout: isCompactLayout)
                    HStack(spacing: 8) {
                        if let url = event.meetingURL {
                            actionButton(label: s.t("Open Link", "打开链接")) {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        Spacer()
                        upcomingEventRecordButton(for: event)
                    }
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    upcomingEventTitleBlock(for: event, isCompactLayout: isCompactLayout)
                    Spacer()
                    if let url = event.meetingURL {
                        actionButton(label: s.t("Open Link", "打开链接")) {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    upcomingEventRecordButton(for: event)
                }
            }

            if !event.attendees.isEmpty || !event.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                calendarContextStrip(attendees: event.attendees, notes: event.notes)
            }

            Spacer()

            VStack(spacing: 8) {
                Image(systemName: "calendar.badge.clock")
                    .font(.title2)
                    .foregroundStyle(theme.textTertiary)
                Text(s.t("Ready to record this scheduled meeting", "准备录制此日程会议"))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                Text(s.t(
                    "Gispr links the recording to this event, picks the recommended summary template, and shares attendee names with Gemini for accurate action item owners.",
                    "Gispr 会将录音关联到此日程，自动匹配总结模板，并把参会者姓名提供给 Gemini 以提高待办负责人识别准确率。"
                ))
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }
            .frame(maxWidth: .infinity)

            Spacer()
        }
        .padding(detailWidth < 500 ? 12 : 16)
    }

    private func upcomingEventTitleBlock(for event: CalendarEvent, isCompactLayout: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if !isCompactLayout {
                    listToggleButton
                }
                Text(event.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                Text(s.meetingTemplateName(event.recommendedTemplate))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(theme.geminiBadgeText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .fixedSize(horizontal: true, vertical: false)
                    .background(theme.geminiBadgeBg, in: Capsule())
            }
            HStack(spacing: 7) {
                Text(eventCountdownLabel(for: event))
                    .monospacedDigit()
                Text("·")
                Text(event.calendarName)
                if let platform = event.videoPlatform {
                    Text("·")
                    Text(platform.shortLabel)
                        .foregroundStyle(theme.geminiBadgeText)
                }
            }
            .font(.system(size: 11.5))
            .foregroundStyle(theme.textSecondary)
            .lineLimit(1)
        }
    }

    private func upcomingEventRecordButton(for event: CalendarEvent) -> some View {
        Button {
            Task {
                await container.startMeetingFromCalendar(event, openURL: event.meetingURL != nil)
                selectedUpcomingEventID = nil
                selectedMeetingID = meetingController.meetings.first?.id
            }
        } label: {
            Text(event.meetingURL != nil ? s.t("Join & Record", "加入并录音") : s.t("Record Event", "录制此会议"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.pillText)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .fixedSize(horizontal: true, vertical: false)
                .background(theme.pillBackground, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .disabled(meetingController.isRecording || meetingController.isProcessing)
    }

    private func calendarContextStrip(attendees: [CalendarAttendee], notes: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !attendees.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Text(s.t("ATTENDEES", "参会者"))
                            .font(.system(size: 10, weight: .bold))
                            .tracking(0.5)
                            .foregroundStyle(theme.textTertiary)

                        ForEach(attendees, id: \.self) { attendee in
                            Text(attendee.preferredName)
                                .font(.system(size: 11))
                                .foregroundStyle(theme.textSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(theme.surfaceSubtle, in: Capsule())
                                .overlay(
                                    Capsule()
                                        .strokeBorder(theme.border, lineWidth: 1)
                                )
                        }
                    }
                }
            }

            let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedNotes.isEmpty {
                DisclosureGroup(
                    s.t("Calendar agenda & notes", "日程议程与备注"),
                    isExpanded: $isAgendaExpanded
                ) {
                    Text(trimmedNotes)
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                        .textSelection(.enabled)
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(theme.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 7))
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .strokeBorder(theme.borderSubtle, lineWidth: 1)
                )
            }
        }
    }

    private static func hexValue(from hexString: String) -> UInt32 {
        let cleaned = hexString.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        return UInt32(cleaned, radix: 16) ?? 0x8AB4F8
    }

    private var filteredMeetings: [MeetingRecord] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return meetingController.meetings }
        return meetingController.meetings.filter { meeting in
            meeting.title.lowercased().contains(query)
                || meeting.summaryMarkdown.lowercased().contains(query)
                || meeting.transcript.lowercased().contains(query)
                || meeting.summaryTemplate.displayName.lowercased().contains(query)
        }
    }

    private var selectedMeeting: MeetingRecord? {
        guard let selectedMeetingID else { return filteredMeetings.first }
        return filteredMeetings.first { $0.id == selectedMeetingID } ?? filteredMeetings.first
    }

    private func beginTitleRename(for meeting: MeetingRecord) {
        titleEditDraft = meeting.title
        isEditingTitle = true
    }

    private func commitTitleRename(for meeting: MeetingRecord) {
        meetingController.renameMeeting(id: meeting.id, title: titleEditDraft)
        isEditingTitle = false
    }

    private func submitQuestion(_ raw: String, for meeting: MeetingRecord) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        askQuestionDraft = ""
        Task {
            await meetingController.askMeeting(meetingID: meeting.id, question: trimmed)
        }
    }

    private func detailTabLabel(_ tab: DetailTab) -> String {
        switch tab {
        case .summary: s.t("Summary", "总结")
        case .transcript: s.t("Transcript", "转写")
        case .ask: s.t("Ask", "问答")
        }
    }

    private func processingLabel(_ stage: MeetingProcessingStage) -> String {
        switch stage {
        case .preparingAudio:
            s.t("Preparing audio tracks...", "正在准备双轨音频...")
        case .transcribingTrack(let label):
            if label == "Both" {
                s.t("Transcribing your voice & remote participants in parallel...", "正在并行转写你和其他参会者的声音...")
            } else if label == "Diarizing" {
                s.t("Separating remote speakers locally...", "正在本地分离远端说话人...")
            } else if label == "Me" {
                s.t("Transcribing your voice (Me)...", "正在转写你的声音（我）...")
            } else {
                s.t("Transcribing & diarizing remote participants...", "正在转写并区分其他参会者...")
            }
        case .transcribing(let index, let total):
            s.t("Transcribing chunk \(index) of \(total)...", "正在转写第 \(index) / \(total) 段音频...")
        case .summarizing:
            s.t("Generating Markdown summary...", "正在生成 Markdown 总结...")
        }
    }

    private func statusColor(for status: MeetingRecordStatus) -> Color {
        switch status {
        case .completed: theme.localBadgeText
        case .recording: GisprTheme.accent
        case .processing: theme.geminiBadgeText
        case .failed: theme.warningText
        }
    }

    private func copyMeeting(_ meeting: MeetingRecord) {
        let text: String
        switch detailTab {
        case .summary:
            text = meeting.summaryMarkdown.isEmpty ? meeting.transcript : meeting.summaryMarkdown
        case .transcript:
            text = meeting.transcript
        case .ask:
            text = meeting.qaEntries.map { "Q: \($0.question)\n\($0.answer)" }.joined(separator: "\n\n")
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        didCopy = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1400))
            didCopy = false
        }
    }

    private func exportMarkdown(_ meeting: MeetingRecord) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        let safeTitle = meeting.title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = "\(safeTitle).md"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? meeting.exportMarkdown().write(to: url, atomically: true, encoding: .utf8)
    }

    private func meetingAudioPlayerBar(for meeting: MeetingRecord, audioDirectory: URL) -> some View {
        let isLoaded = audioPlayer.loadedMeetingID == meeting.id
        let isPlaying = isLoaded && audioPlayer.isPlaying
        let duration = max(1, audioPlayer.duration(for: meeting, in: audioDirectory))
        let current = isLoaded ? min(audioPlayer.currentTime, duration) : 0
        let sliderBinding = Binding<Double>(
            get: { current },
            set: { newValue in
                audioPlayer.seek(
                    to: newValue,
                    meeting: meeting,
                    audioDirectory: audioDirectory,
                    autoplay: false
                )
            }
        )

        return HStack(spacing: 10) {
            Button {
                audioPlayer.togglePlayPause(meeting: meeting, audioDirectory: audioDirectory)
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.pillText)
                    .frame(width: 26, height: 26)
                    .background(theme.pillBackground, in: Circle())
            }
            .buttonStyle(.plain)
            .help(isPlaying ? s.t("Pause", "暂停") : s.t("Play", "播放"))

            Text(MeetingRecord.formatDuration(current))
                .font(.system(size: 11, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(theme.textSecondary)

            Slider(value: sliderBinding, in: 0...duration)
                .controlSize(.small)

            Text(MeetingRecord.formatDuration(duration))
                .font(.system(size: 11, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(theme.textTertiary)

            Button {
                audioPlayer.cyclePlaybackRate()
            } label: {
                Text(audioPlayer.formattedRate)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(theme.textSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .fixedSize(horizontal: true, vertical: false)
                    .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 5))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(theme.border, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .help(s.t("Playback speed", "播放倍速"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(theme.borderSubtle, lineWidth: 1)
        )
    }

    private func revealAudioDirectory(for meeting: MeetingRecord) {
        let url = meetingController.audioDirectoryURL(for: meeting.id)
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}

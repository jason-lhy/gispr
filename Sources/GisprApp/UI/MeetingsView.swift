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
    @State private var detailTab: DetailTab
    @State private var isEditingTitle = false
    @State private var titleEditDraft = ""
    @State private var askQuestionDraft = ""
    @State private var didCopy = false
    @State private var copiedQAID: UUID?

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
    private var permissions: PermissionsManager { container.permissions }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                Text("Meetings")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)

                if !meetingController.meetings.isEmpty {
                    let totalDuration = meetingController.meetings.reduce(0) { $0 + $1.durationSeconds }
                    Text("\(meetingController.meetings.count) recordings · \(MeetingRecord.formatDuration(totalDuration))")
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(theme.textTertiary)
                }

                Spacer()

                meetingEngineSwitcher
            }

            recorderBar

            HStack(spacing: 0) {
                meetingsListPane
                    .frame(width: 224)
                    .background(theme.surfaceSubtle)

                Rectangle()
                    .fill(theme.border)
                    .frame(width: 1)

                meetingDetailPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.surface)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(theme.border, lineWidth: 1)
            )
        }
        .padding(.horizontal, 28)
        .padding(.top, 28)
        .padding(.bottom, 24)
        .onAppear {
            permissions.refresh()
            container.audioDevices.refresh()
            if selectedMeetingID == nil {
                selectedMeetingID = meetingController.meetings.first?.id
            }
        }
        .onChange(of: meetingController.meetings.count) { _, _ in
            if let selected = selectedMeetingID,
               meetingController.meetings.contains(where: { $0.id == selected }) {
                return
            }
            selectedMeetingID = meetingController.meetings.first?.id
        }
    }

    private var meetingEngineSwitcher: some View {
        EngineModeSegmentedControl(
            selected: container.controller.settings.meetingEngineMode,
            theme: theme
        ) { mode in
            container.controller.updateSettings { $0.meetingEngineMode = mode }
        }
        .help("Meetings engine (independent from Dictation)")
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
            return "System Default"
        }
        return device.name
    }

    private var recorderBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch meetingController.state {
            case .recording(_, let title, let startedAt, let includeSystem):
                TimelineView(.periodic(from: startedAt, by: 0.5)) { context in
                    let elapsed = context.date.timeIntervalSince(startedAt)
                    HStack(spacing: 10) {
                        Circle()
                            .fill(GisprTheme.accent)
                            .frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                            Text("\(includeSystem ? "Mic + System Audio" : "Mic only") · \(activeMicrophoneName)")
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.textSecondary)
                        }
                        Spacer()
                        Text(MeetingRecord.formatDuration(elapsed))
                            .font(.system(size: 13, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(theme.textPrimary)
                        Button("Cancel") {
                            Task { await meetingController.cancelMeeting() }
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .strokeBorder(theme.border, lineWidth: 1)
                        )
                        .buttonStyle(.plain)

                        Button("Stop & Summarize") {
                            Task {
                                await meetingController.stopAndProcessMeeting()
                                selectedMeetingID = meetingController.meetings.first?.id
                            }
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(GisprTheme.accent, in: RoundedRectangle(cornerRadius: 7))
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 16) {
                    levelMeter(label: "Mic", level: meetingController.micLevel, color: theme.textPrimary)
                    if includeSystem {
                        levelMeter(label: "System", level: meetingController.systemAudioLevel, color: theme.localBadgeText)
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
                HStack(spacing: 8) {
                    TextField("Meeting title (optional)", text: $titleDraft)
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

                    Picker("", selection: Bindable(meetingController).selectedTemplate) {
                        ForEach(MeetingSummaryTemplate.allCases) { template in
                            Text(template.displayName).tag(template)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()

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
                    .help("Configured in Settings → Microphone")

                    Toggle("System Audio", isOn: Bindable(meetingController).captureSystemAudio)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textSecondary)
                        .fixedSize()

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
                            Text("Record Meeting")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundStyle(theme.pillText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(theme.pillBackground, in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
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
                        Text("Add a Gemini API key in Settings to transcribe and summarize meetings with Gemini.")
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
                        Text("Screen & System Audio permission needed to record remote participants.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textSecondary)
                        Spacer()
                        Button("Grant") {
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
                TextField("Search meetings...", text: $searchText)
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

            if filteredMeetings.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "waveform.and.person.filled")
                        .font(.title3)
                        .foregroundStyle(theme.textTertiary)
                    Text(meetingController.meetings.isEmpty ? "No meetings yet" : "No matching meetings")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(filteredMeetings) { meeting in
                            let isSelected = selectedMeeting?.id == meeting.id
                            Button {
                                selectedMeetingID = meeting.id
                                isEditingTitle = false
                                meetingController.clearAskError()
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(meeting.title)
                                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                        .foregroundStyle(theme.textPrimary)
                                        .lineLimit(1)
                                    HStack(spacing: 5) {
                                        Text(meeting.createdAt, style: .date)
                                        Text(MeetingRecord.formatDuration(meeting.durationSeconds))
                                            .monospacedDigit()
                                        Text(meeting.summaryTemplate.displayName)
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(theme.textSecondary)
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
                    .padding(7)
                }
            }
        }
    }

    @ViewBuilder
    private var meetingDetailPane: some View {
        if let meeting = selectedMeeting {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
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
                                .help("Rename meeting")
                            }
                        }

                        HStack(spacing: 7) {
                            Text(meeting.createdAt, style: .date)
                            Text(meeting.createdAt, style: .time)
                                .monospacedDigit()
                            Text(MeetingRecord.formatDuration(meeting.durationSeconds))
                                .monospacedDigit()
                            Text(meeting.captureSystemAudio ? "Mic + System" : "Mic only")
                            if !meeting.microphoneName.isEmpty {
                                Text(meeting.microphoneName)
                                    .lineLimit(1)
                            }
                            if !meeting.summaryModelID.isEmpty {
                                Text(MeetingSummaryModelPreset.displayShortLabel(for: meeting.summaryModelID))
                                    .lineLimit(1)
                            }
                            Text(meeting.status.label)
                                .foregroundStyle(statusColor(for: meeting.status))
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textTertiary)
                    }

                    Spacer()

                    actionButton(label: didCopy ? "Copied" : "Copy", tint: didCopy ? theme.localBadgeText : theme.textSecondary) {
                        copyMeeting(meeting)
                    }

                    actionButton(label: "Export .md") {
                        exportMarkdown(meeting)
                    }

                    actionButton(label: "Audio") {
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
                    .help("Delete meeting and saved audio")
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
                        Button("Retry") {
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

                HStack {
                    HStack(spacing: 2) {
                        ForEach(DetailTab.allCases, id: \.self) { tab in
                            let isSelected = detailTab == tab
                            Button {
                                detailTab = tab
                            } label: {
                                Text(tab.rawValue)
                                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? theme.textPrimary : theme.textSecondary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 5)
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

                    Spacer()

                    if detailTab == .summary, !meeting.transcript.isEmpty {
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
                                Text("Model: \(activeSummaryModelShortLabel)")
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
                                    Button(template.displayName) {
                                        Task {
                                            await meetingController.regenerateSummary(
                                                meetingID: meeting.id,
                                                template: template
                                            )
                                        }
                                    }
                                }
                            } label: {
                                Text("Template: \(meeting.summaryTemplate.displayName)")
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

                            actionButton(label: "Regenerate") {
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
                }

                Rectangle()
                    .fill(theme.borderSubtle)
                    .frame(height: 1)

                detailTabContent(for: meeting)
            }
            .padding(16)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "doc.text")
                    .font(.title2)
                    .foregroundStyle(theme.textTertiary)
                Text("Select a meeting")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                Text("Record a meeting above to capture system audio and microphone with speaker labels and structured notes.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
        }
    }

    @ViewBuilder
    private func detailTabContent(for meeting: MeetingRecord) -> some View {
        switch detailTab {
        case .summary:
            ScrollView {
                if meeting.summaryMarkdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("No summary generated yet.")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                } else {
                    MeetingMarkdownView(
                        markdown: meeting.summaryMarkdown,
                        theme: theme,
                        onToggleTask: { taskIndex in
                            meetingController.toggleSummaryTask(meetingID: meeting.id, taskIndex: taskIndex)
                        }
                    )
                    .padding(.vertical, 2)
                }
            }

        case .transcript:
            ScrollView {
                if meeting.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("No transcript yet.")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                } else {
                    MeetingTranscriptView(transcript: meeting.transcript, theme: theme)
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
                            Text("Ask anything about \"\(meeting.title)\"")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(theme.textPrimary)
                            Text("Answers are grounded strictly in this meeting's transcript.")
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
                                            Button(copiedQAID == entry.id ? "Copied" : "Copy") {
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
                                                Text("Thinking...")
                                                    .font(.system(size: 12.5))
                                                    .foregroundStyle(theme.textSecondary)
                                            }
                                        } else {
                                            MeetingMarkdownView(
                                                markdown: meetingController.streamingAskAnswer,
                                                theme: theme,
                                                maxWidth: nil
                                            )
                                            Text("Streaming...")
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
                    ForEach([
                        "列出所有 Action Items",
                        "有哪些未决风险或待确认问题？",
                        "写一段发 Slack 的总结"
                    ], id: \.self) { prompt in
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
                TextField("Ask about decisions, owners, deadlines...", text: $askQuestionDraft)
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
                        Text("Ask")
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
            .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(theme.border, lineWidth: 1)
            )
            .buttonStyle(.plain)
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

    private func processingLabel(_ stage: MeetingProcessingStage) -> String {
        switch stage {
        case .transcribing(let index, let total):
            "Transcribing chunk \(index) of \(total)..."
        case .summarizing:
            "Generating Markdown summary..."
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

    private func revealAudioDirectory(for meeting: MeetingRecord) {
        let url = meetingController.audioDirectoryURL(for: meeting.id)
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}

import AppKit
import GisprCore
import SwiftUI
import UniformTypeIdentifiers

struct MeetingsView: View {
    @Bindable var meetingController: MeetingSessionController
    let permissions: PermissionsManager

    @Environment(\.colorScheme) private var colorScheme
    @State private var titleDraft = ""
    @State private var selectedMeetingID: UUID?
    @State private var detailTab: DetailTab = .summary
    @State private var didCopy = false

    private enum DetailTab: String, CaseIterable {
        case summary = "Summary"
        case transcript = "Transcript"
    }

    private var theme: GisprTheme { GisprTheme(colorScheme: colorScheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Meetings")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(theme.textPrimary)

            recorderBar

            HStack(spacing: 0) {
                meetingsList
                    .frame(width: 210)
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

    private var recorderBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch meetingController.state {
            case .recording(_, let title, let startedAt, let includeSystem):
                TimelineView(.periodic(from: startedAt, by: 0.5)) { context in
                    let elapsed = context.date.timeIntervalSince(startedAt)
                    HStack(spacing: 10) {
                        Circle()
                            .fill(GisprTheme.accent)
                            .frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                            Text(includeSystem ? "Recording Mic + System Audio" : "Recording Microphone only")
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
                HStack(spacing: 10) {
                    TextField("Meeting title (optional)", text: $titleDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .strokeBorder(theme.border, lineWidth: 1)
                        )

                    Toggle("System Audio", isOn: $meetingController.captureSystemAudio)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.textSecondary)
                        .fixedSize()

                    Button {
                        let submittedTitle = titleDraft
                        titleDraft = ""
                        Task {
                            await meetingController.startMeeting(title: submittedTitle)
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

    private var meetingsList: some View {
        Group {
            if meetingController.meetings.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "waveform.and.person.filled")
                        .font(.title3)
                        .foregroundStyle(theme.textTertiary)
                    Text("No meetings yet")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(meetingController.meetings) { meeting in
                            let isSelected = selectedMeeting?.id == meeting.id
                            Button {
                                selectedMeetingID = meeting.id
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(meeting.title)
                                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                        .foregroundStyle(theme.textPrimary)
                                        .lineLimit(1)
                                    HStack(spacing: 6) {
                                        Text(meeting.createdAt, style: .date)
                                        Text(MeetingRecord.formatDuration(meeting.durationSeconds))
                                            .monospacedDigit()
                                        Spacer()
                                        Circle()
                                            .fill(statusColor(for: meeting.status))
                                            .frame(width: 6, height: 6)
                                    }
                                    .font(.system(size: 10.5))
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
                    .padding(8)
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
                        Text(meeting.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                            .lineLimit(1)
                        HStack(spacing: 8) {
                            Text(meeting.createdAt, style: .date)
                            Text(meeting.createdAt, style: .time)
                                .monospacedDigit()
                            Text(MeetingRecord.formatDuration(meeting.durationSeconds))
                                .monospacedDigit()
                            Text(meeting.captureSystemAudio ? "Mic + System" : "Mic only")
                            Text(meeting.status.label)
                                .foregroundStyle(statusColor(for: meeting.status))
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textTertiary)
                    }
                    Spacer()

                    Button(didCopy ? "Copied" : "Copy") {
                        copyMeeting(meeting)
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(didCopy ? theme.localBadgeText : theme.textSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(theme.border, lineWidth: 1)
                    )
                    .buttonStyle(.plain)

                    Button("Export .md") {
                        exportMarkdown(meeting)
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(theme.textSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(theme.border, lineWidth: 1)
                    )
                    .buttonStyle(.plain)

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

                    if !meeting.transcript.isEmpty {
                        Button("Regenerate Summary") {
                            Task { await meetingController.regenerateSummary(meetingID: meeting.id) }
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.textSecondary)
                        .buttonStyle(.plain)
                        .disabled(meetingController.isRecording || meetingController.isProcessing)
                    }
                }

                Rectangle()
                    .fill(theme.borderSubtle)
                    .frame(height: 1)

                ScrollView {
                    let content = detailTab == .summary
                        ? (meeting.summaryMarkdown.isEmpty ? "No summary generated yet." : meeting.summaryMarkdown)
                        : (meeting.transcript.isEmpty ? "No transcript yet." : meeting.transcript)
                    Text(content)
                        .font(.system(size: 13))
                        .lineSpacing(4)
                        .foregroundStyle(
                            (detailTab == .summary ? meeting.summaryMarkdown.isEmpty : meeting.transcript.isEmpty)
                            ? theme.textTertiary
                            : theme.textPrimary
                        )
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                }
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
                Text("Record a meeting above to capture system audio and microphone with speaker labels and a Markdown summary.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
        }
    }

    private var selectedMeeting: MeetingRecord? {
        guard let selectedMeetingID else { return meetingController.meetings.first }
        return meetingController.meetings.first { $0.id == selectedMeetingID }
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
        let text = detailTab == .summary && !meeting.summaryMarkdown.isEmpty
            ? meeting.summaryMarkdown
            : meeting.transcript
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
}

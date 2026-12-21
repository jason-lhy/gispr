import AppKit
import GisprCore
import SwiftUI
import UniformTypeIdentifiers

struct MeetingsView: View {
    @Bindable var meetingController: MeetingSessionController
    let permissions: PermissionsManager

    @State private var titleDraft = ""
    @State private var selectedMeetingID: UUID?
    @State private var detailTab: DetailTab = .summary

    private enum DetailTab: String, CaseIterable {
        case summary = "Summary"
        case transcript = "Transcript"
    }

    var body: some View {
        VStack(spacing: 12) {
            recorderCard

            Divider()

            HStack(spacing: 0) {
                meetingsSidebar
                    .frame(width: 210)
                Divider()
                meetingDetailPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.18), lineWidth: 1))
        }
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

    private var recorderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch meetingController.state {
            case .recording(_, let title, let startedAt, let includeSystem):
                TimelineView(.periodic(from: startedAt, by: 0.5)) { context in
                    let elapsed = context.date.timeIntervalSince(startedAt)
                    HStack(spacing: 10) {
                        Circle()
                            .fill(.red)
                            .frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                                .font(.system(size: 13, weight: .semibold))
                            Text(includeSystem ? "Recording Mic + System Audio" : "Recording Microphone only")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(MeetingRecord.formatDuration(elapsed))
                            .font(.system(size: 13, weight: .medium, design: .monospaced))
                        Button("Cancel") {
                            Task { await meetingController.cancelMeeting() }
                        }
                        Button("Stop & Summarize") {
                            Task {
                                await meetingController.stopAndProcessMeeting()
                                selectedMeetingID = meetingController.meetings.first?.id
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                    }
                }

                HStack(spacing: 16) {
                    levelMeter(label: "Mic", level: meetingController.micLevel, color: .accentColor)
                    if includeSystem {
                        levelMeter(label: "System", level: meetingController.systemAudioLevel, color: .green)
                    }
                }

            case .processing(_, let stage):
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(processingLabel(stage))
                        .font(.system(size: 13, weight: .medium))
                    Spacer()
                }

            case .idle, .failed:
                HStack(spacing: 8) {
                    TextField("Meeting title (optional)", text: $titleDraft)
                        .textFieldStyle(.roundedBorder)
                    Toggle("System Audio", isOn: $meetingController.captureSystemAudio)
                        .toggleStyle(.checkbox)
                        .fixedSize()
                    Button {
                        let submittedTitle = titleDraft
                        titleDraft = ""
                        Task {
                            await meetingController.startMeeting(title: submittedTitle)
                            selectedMeetingID = meetingController.meetings.first?.id
                        }
                    } label: {
                        Label("Record Meeting", systemImage: "record.circle")
                    }
                    .buttonStyle(.borderedProminent)
                }

                if case .failed(_, let message) = meetingController.state {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                if meetingController.captureSystemAudio && !permissions.screenRecordingAuthorized {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.caption)
                        Text("Screen & System Audio permission needed to record remote participants.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Grant") {
                            permissions.requestScreenRecordingPermission()
                        }
                        .controlSize(.mini)
                    }
                }
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    private func levelMeter(label: String, level: Float, color: Color) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.secondary.opacity(0.2))
                    Capsule()
                        .fill(color)
                        .frame(width: max(4, geo.size.width * CGFloat(min(1, max(0, level)))))
                        .animation(.easeOut(duration: 0.1), value: level)
                }
            }
            .frame(height: 6)
        }
    }

    private var meetingsSidebar: some View {
        Group {
            if meetingController.meetings.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "waveform.and.person.filled")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                    Text("No meetings yet")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(meetingController.meetings, selection: $selectedMeetingID) { meeting in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(meeting.title)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Text(meeting.createdAt, style: .date)
                            Text(MeetingRecord.formatDuration(meeting.durationSeconds))
                            Spacer()
                            statusDot(for: meeting.status)
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                    .tag(meeting.id)
                }
                .listStyle(.sidebar)
            }
        }
    }

    @ViewBuilder
    private var meetingDetailPane: some View {
        if let meeting = selectedMeeting {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(meeting.title)
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                        HStack(spacing: 8) {
                            Text(meeting.createdAt, style: .date)
                            Text(meeting.createdAt, style: .time)
                            Text(MeetingRecord.formatDuration(meeting.durationSeconds))
                            Text(meeting.captureSystemAudio ? "Mic + System" : "Mic only")
                            Text(meeting.status.label)
                                .foregroundStyle(statusColor(for: meeting.status))
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()

                    Button("Copy") {
                        copyMeeting(meeting)
                    }
                    .controlSize(.small)

                    Button("Export .md") {
                        exportMarkdown(meeting)
                    }
                    .controlSize(.small)

                    Button(role: .destructive) {
                        meetingController.deleteMeeting(id: meeting.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .controlSize(.small)
                    .help("Delete meeting and saved audio")
                }

                if case .failed(let errorMessage) = meeting.status {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(errorMessage)
                            .font(.caption)
                            .lineLimit(2)
                        Spacer()
                        Button("Retry") {
                            Task { await meetingController.retryProcessing(meetingID: meeting.id) }
                        }
                        .controlSize(.small)
                        .disabled(meetingController.isRecording || meetingController.isProcessing)
                    }
                    .padding(8)
                    .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                }

                HStack {
                    Picker("View", selection: $detailTab) {
                        ForEach(DetailTab.allCases, id: \.self) { tab in
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 190)

                    Spacer()

                    if !meeting.transcript.isEmpty {
                        Button("Regenerate Summary") {
                            Task { await meetingController.regenerateSummary(meetingID: meeting.id) }
                        }
                        .controlSize(.small)
                        .disabled(meetingController.isRecording || meetingController.isProcessing)
                    }
                }

                ScrollView {
                    let content = detailTab == .summary
                        ? (meeting.summaryMarkdown.isEmpty ? "No summary generated yet." : meeting.summaryMarkdown)
                        : (meeting.transcript.isEmpty ? "No transcript yet." : meeting.transcript)
                    Text(content)
                        .font(.system(size: 13))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
            }
            .padding(12)
        } else {
            ContentUnavailableView(
                "Select a meeting",
                systemImage: "doc.text",
                description: Text("Record a meeting above to capture system audio and microphone with speaker labels and a Markdown summary.")
            )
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

    private func statusDot(for status: MeetingRecordStatus) -> some View {
        Circle()
            .fill(statusColor(for: status))
            .frame(width: 6, height: 6)
    }

    private func statusColor(for status: MeetingRecordStatus) -> Color {
        switch status {
        case .completed: .green
        case .recording: .red
        case .processing: .blue
        case .failed: .orange
        }
    }

    private func copyMeeting(_ meeting: MeetingRecord) {
        let text = detailTab == .summary && !meeting.summaryMarkdown.isEmpty
            ? meeting.summaryMarkdown
            : meeting.transcript
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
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

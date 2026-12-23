import AppKit
import GisprCore
import Observation
import SwiftUI

private final class MeetingReminderPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class MeetingReminderWindowController {
    private let calendarController: CalendarSyncController
    private let dictationController: DictationSessionController
    private let onStartMeeting: @MainActor (CalendarEvent, Bool) -> Void
    private var panel: MeetingReminderPanel?
    private var hostingView: NSHostingView<MeetingReminderToastView>?

    init(
        calendarController: CalendarSyncController,
        dictationController: DictationSessionController,
        onStartMeeting: @escaping @MainActor (CalendarEvent, Bool) -> Void
    ) {
        self.calendarController = calendarController
        self.dictationController = dictationController
        self.onStartMeeting = onStartMeeting
        observeState()
    }

    private func observeState() {
        withObservationTracking {
            _ = calendarController.activeReminderEvent
            _ = dictationController.settings.appLanguage
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.syncVisibility()
                self.observeState()
            }
        }
        syncVisibility()
    }

    private func syncVisibility() {
        guard let event = calendarController.activeReminderEvent else {
            panel?.orderOut(nil)
            return
        }

        let view = MeetingReminderToastView(
            event: event,
            language: dictationController.settings.appLanguage,
            onJoinAndRecord: { [weak self] in
                self?.onStartMeeting(event, true)
            },
            onRecordOnly: { [weak self] in
                self?.onStartMeeting(event, false)
            },
            onSnooze: { [weak self] in
                self?.calendarController.snoozeReminder(for: event.id, minutes: 5)
            },
            onDismiss: { [weak self] in
                self?.calendarController.dismissReminder(for: event.id)
            }
        )

        let panel = ensurePanel(rootView: view)
        guard let hostingView else { return }
        hostingView.rootView = view
        let fitting = hostingView.fittingSize
        let size = NSSize(width: max(320, fitting.width), height: max(120, fitting.height))

        let screen = screenContainingPointer() ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            let originX = frame.maxX - size.width - 18
            let originY = frame.maxY - size.height - 18
            panel.setFrame(NSRect(x: originX, y: originY, width: size.width, height: size.height), display: true)
        } else {
            panel.setContentSize(size)
        }
        panel.orderFrontRegardless()
    }

    private func ensurePanel(rootView: MeetingReminderToastView) -> MeetingReminderPanel {
        if let panel {
            return panel
        }

        let panel = MeetingReminderPanel(
            contentRect: NSRect(x: 0, y: 0, width: 356, height: 150),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false

        let hostingView = NSHostingView(rootView: rootView)
        hostingView.sizingOptions = .intrinsicContentSize
        panel.contentView = hostingView

        self.panel = panel
        self.hostingView = hostingView
        return panel
    }

    private func screenContainingPointer() -> NSScreen? {
        let location = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(location) }
    }
}

private struct MeetingReminderToastView: View {
    let event: CalendarEvent
    let language: AppLanguage
    let onJoinAndRecord: () -> Void
    let onRecordOnly: () -> Void
    let onSnooze: () -> Void
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    private var theme: GisprTheme { GisprTheme(colorScheme: colorScheme) }
    private var s: AppStrings { AppStrings(language: language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(theme.warningText)
                        .frame(width: 6, height: 6)
                    Text("\(countdownLabel) · \(event.calendarName)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.warningText)
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(theme.warningBg, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(theme.warningBorder, lineWidth: 1)
                )

                Spacer()

                Button(s.t("Close", "关闭"), action: onDismiss)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(theme.border, lineWidth: 1)
                    )
                    .buttonStyle(.plain)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(event.title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    Text(timeRangeLabel)
                        .monospacedDigit()
                    if !event.otherAttendees.isEmpty {
                        Text("·")
                        Text(attendeeSummary)
                            .lineLimit(1)
                    }
                    if let platform = event.videoPlatform {
                        Text("·")
                        Text(platform.shortLabel)
                            .fontWeight(.semibold)
                            .foregroundStyle(theme.geminiBadgeText)
                    }
                }
                .font(.system(size: 11.5))
                .foregroundStyle(theme.textSecondary)
            }

            HStack(spacing: 7) {
                if event.meetingURL != nil {
                    Button(s.t("Join & Record", "加入并录音"), action: onJoinAndRecord)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(GisprTheme.accent, in: RoundedRectangle(cornerRadius: 7))
                        .buttonStyle(.plain)

                    Button(s.t("Record only", "仅录音"), action: onRecordOnly)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.pillText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(theme.pillBackground, in: RoundedRectangle(cornerRadius: 7))
                        .buttonStyle(.plain)
                } else {
                    Button(s.t("Record", "开始录音"), action: onRecordOnly)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(GisprTheme.accent, in: RoundedRectangle(cornerRadius: 7))
                        .buttonStyle(.plain)
                }

                Button(s.t("Snooze 5m", "5 分钟后提醒"), action: onSnooze)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(theme.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(theme.border, lineWidth: 1)
                    )
                    .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(width: 356, alignment: .leading)
        .background(theme.surface.opacity(0.97), in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(theme.border, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.32), radius: 18, y: 8)
        .padding(8)
    }

    private var countdownLabel: String {
        let minutes = Int(ceil(event.startDate.timeIntervalSinceNow / 60))
        if minutes <= 0 {
            return s.t("Starting now", "即将开始")
        }
        return s.t("In \(minutes) min", "\(minutes) 分钟后")
    }

    private var timeRangeLabel: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return "\(formatter.string(from: event.startDate))-\(formatter.string(from: event.endDate))"
    }

    private var attendeeSummary: String {
        let names = event.otherAttendees.map(\.preferredName).filter { !$0.isEmpty }
        guard let first = names.first else { return "" }
        if names.count == 1 { return first }
        if names.count == 2 { return "\(first), \(names[1])" }
        return "\(first), \(names[1]) (+\(names.count - 2))"
    }
}

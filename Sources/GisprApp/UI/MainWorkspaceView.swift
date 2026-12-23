import GisprCore
import SwiftUI

enum WorkspaceDestination: String, CaseIterable, Identifiable {
    case dictation
    case meetings
    case vocabulary
    case snippets
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dictation: "Dictation"
        case .meetings: "Meetings"
        case .vocabulary: "Vocabulary"
        case .snippets: "Snippets"
        case .settings: "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .dictation: "waveform"
        case .meetings: "person.2.wave.2"
        case .vocabulary: "text.book.closed"
        case .snippets: "arrow.left.arrow.right"
        case .settings: "slider.horizontal.3"
        }
    }
}

struct MainWorkspaceView: View {
    let container: AppContainer
    let initialMeetingDetailTab: MeetingsView.DetailTab

    @Environment(\.colorScheme) private var colorScheme
    @State private var selection: WorkspaceDestination
    @State private var hoveredDestination: WorkspaceDestination?

    init(
        container: AppContainer,
        initialDestination: WorkspaceDestination = .dictation,
        initialMeetingDetailTab: MeetingsView.DetailTab = .summary
    ) {
        self.container = container
        self.initialMeetingDetailTab = initialMeetingDetailTab
        self._selection = State(initialValue: initialDestination)
    }

    private var theme: GisprTheme { GisprTheme(colorScheme: colorScheme) }
    private var controller: DictationSessionController { container.controller }
    private var meetingController: MeetingSessionController { container.meetingController }
    private var localModels: LocalModelManager { container.localModels }
    private var s: AppStrings { AppStrings(language: controller.settings.appLanguage) }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 204)
                .background(theme.sidebar)

            Rectangle()
                .fill(theme.border)
                .frame(width: 1)

            detailCanvas
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.canvas)
        }
        .frame(minWidth: 760, idealWidth: 880, minHeight: 520, idealHeight: 580)
        .background(theme.canvas)
        .ignoresSafeArea(.container, edges: .top)
        .onAppear {
            container.permissions.refresh()
            container.launchAtLogin.refresh()
            container.localModels.refreshDownloadedModels()
            container.localDiarizer.refreshDownloadedState()
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                StudioPillLogoMark(compact: true)
                Text("Gispr")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 38)
            .padding(.bottom, 18)

            VStack(spacing: 3) {
                ForEach(WorkspaceDestination.allCases) { item in
                    sidebarRow(for: item)
                }
            }
            .padding(.horizontal, 10)

            Spacer()

            Rectangle()
                .fill(theme.borderSubtle)
                .frame(height: 1)
                .padding(.horizontal, 14)

            engineFooter
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
    }

    private func sidebarRow(for item: WorkspaceDestination) -> some View {
        let isSelected = selection == item
        let isHovered = hoveredDestination == item

        return Button {
            selection = item
        } label: {
            HStack(spacing: 9) {
                Image(systemName: item.systemImage)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? theme.textPrimary : theme.textSecondary)
                    .frame(width: 18)

                Text(s.destinationTitle(item))
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? theme.textPrimary : theme.textSecondary)

                Spacer()

                if item == .dictation, isDictationRecording {
                    Circle()
                        .fill(GisprTheme.accent)
                        .frame(width: 6, height: 6)
                } else if item == .meetings, meetingController.isRecording {
                    Circle()
                        .fill(GisprTheme.accent)
                        .frame(width: 6, height: 6)
                } else if item == .meetings, !container.calendarController.todayEvents.isEmpty {
                    Text("\(container.calendarController.todayEvents.count)")
                        .font(.system(size: 10, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(theme.geminiBadgeText)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(theme.geminiBadgeBg, in: Capsule())
                } else if item == .settings, container.needsSetupAttention {
                    Circle()
                        .fill(theme.warningText)
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(isSelected ? theme.selection : (isHovered ? theme.hover : .clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredDestination = hovering ? item : (hoveredDestination == item ? nil : hoveredDestination)
        }
    }

    private var engineFooter: some View {
        localModelStatusLine
    }

    @ViewBuilder
    private var localModelStatusLine: some View {
        let variant = controller.settings.localModelPreset.variantID
        let downloaded = localModels.isDownloaded(variant)
        let loaded = localModels.isLoaded(variant)

        if loaded {
            HStack(spacing: 5) {
                Circle()
                    .fill(theme.localBadgeText)
                    .frame(width: 5, height: 5)
                Text(s.t("Local GPU ready", "本地 GPU 已就绪"))
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textSecondary)
            }
        } else if downloaded {
            HStack(spacing: 5) {
                Circle()
                    .fill(theme.textTertiary)
                    .frame(width: 5, height: 5)
                Text(s.t("Local model on disk", "本地模型已下载"))
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textSecondary)
            }
        } else {
            Button {
                selection = .settings
            } label: {
                Text(s.t("Download local model", "下载本地模型"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.warningText)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var detailCanvas: some View {
        switch selection {
        case .dictation:
            DictationHomeView(controller: controller)
        case .meetings:
            MeetingsView(container: container, initialDetailTab: initialMeetingDetailTab)
        case .vocabulary:
            VocabularyView(controller: controller)
        case .snippets:
            SnippetsView(controller: controller)
        case .settings:
            SettingsView(container: container)
        }
    }

    private var isDictationRecording: Bool {
        if case .recording = controller.state { return true }
        return false
    }
}

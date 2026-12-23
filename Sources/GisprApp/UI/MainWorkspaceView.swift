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
    @State private var sidebarCollapsedOverride: Bool?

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
        GeometryReader { proxy in
            let autoCollapsed = proxy.size.width < 780
            let isCollapsed = sidebarCollapsedOverride ?? autoCollapsed
            let sidebarWidth: CGFloat = isCollapsed ? 58 : (proxy.size.width < 1040 ? 184 : 204)

            HStack(spacing: 0) {
                sidebar(isCollapsed: isCollapsed)
                    .frame(width: sidebarWidth)
                    .background(theme.sidebar)

                Rectangle()
                    .fill(theme.border)
                    .frame(width: 1)

                detailCanvas
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.canvas)
            }
            .animation(.easeInOut(duration: 0.16), value: isCollapsed)
        }
        .frame(minWidth: 640, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
        .background(theme.canvas)
        .ignoresSafeArea(.container, edges: .top)
        .onAppear {
            container.permissions.refresh()
            container.launchAtLogin.refresh()
            container.localModels.refreshDownloadedModels()
            container.localDiarizer.refreshDownloadedState()
        }
    }

    private func sidebar(isCollapsed: Bool) -> some View {
        VStack(alignment: isCollapsed ? .center : .leading, spacing: 0) {
            if isCollapsed {
                VStack(spacing: 8) {
                    StudioPillLogoMark(compact: true)
                    Button {
                        sidebarCollapsedOverride = false
                    } label: {
                        Image(systemName: "sidebar.left")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textTertiary)
                            .frame(width: 28, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(s.t("Expand sidebar", "展开侧边栏"))
                }
                .padding(.top, 38)
                .padding(.bottom, 12)
            } else {
                HStack(spacing: 9) {
                    StudioPillLogoMark(compact: true)
                    Text("Gispr")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        sidebarCollapsedOverride = true
                    } label: {
                        Image(systemName: "sidebar.left")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textTertiary)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(s.t("Collapse sidebar", "收起侧边栏"))
                }
                .padding(.horizontal, 16)
                .padding(.top, 38)
                .padding(.bottom, 18)
            }

            VStack(spacing: 3) {
                ForEach(WorkspaceDestination.allCases) { item in
                    sidebarRow(for: item, isCollapsed: isCollapsed)
                }
            }
            .padding(.horizontal, isCollapsed ? 8 : 10)

            Spacer()

            Rectangle()
                .fill(theme.borderSubtle)
                .frame(height: 1)
                .padding(.horizontal, isCollapsed ? 10 : 14)

            engineFooter(isCollapsed: isCollapsed)
                .padding(.horizontal, isCollapsed ? 8 : 16)
                .padding(.vertical, 12)
        }
    }

    private func sidebarRow(for item: WorkspaceDestination, isCollapsed: Bool) -> some View {
        let isSelected = selection == item
        let isHovered = hoveredDestination == item
        let hasBadge = (item == .dictation && isDictationRecording)
            || (item == .meetings && meetingController.isRecording)
            || (item == .settings && container.needsSetupAttention)

        return Button {
            selection = item
        } label: {
            if isCollapsed {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: item.systemImage)
                        .font(.system(size: 13.5, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? theme.textPrimary : theme.textSecondary)
                        .frame(width: 36, height: 32)
                    if hasBadge {
                        Circle()
                            .fill(item == .settings ? theme.warningText : GisprTheme.accent)
                            .frame(width: 6, height: 6)
                            .offset(x: -6, y: 6)
                    } else if item == .meetings, !container.calendarController.todayEvents.isEmpty {
                        Circle()
                            .fill(theme.geminiBadgeText)
                            .frame(width: 6, height: 6)
                            .offset(x: -6, y: 6)
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(isSelected ? theme.selection : (isHovered ? theme.hover : .clear))
                )
                .contentShape(Rectangle())
            } else {
                HStack(spacing: 9) {
                    Image(systemName: item.systemImage)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? theme.textPrimary : theme.textSecondary)
                        .frame(width: 18)

                    Text(s.destinationTitle(item))
                        .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? theme.textPrimary : theme.textSecondary)
                        .lineLimit(1)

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
        }
        .buttonStyle(.plain)
        .help(s.destinationTitle(item))
        .onHover { hovering in
            hoveredDestination = hovering ? item : (hoveredDestination == item ? nil : hoveredDestination)
        }
    }

    private func engineFooter(isCollapsed: Bool) -> some View {
        localModelStatusLine(isCollapsed: isCollapsed)
    }

    @ViewBuilder
    private func localModelStatusLine(isCollapsed: Bool) -> some View {
        let variant = controller.settings.localModelPreset.variantID
        let downloaded = localModels.isDownloaded(variant)
        let loaded = localModels.isLoaded(variant)

        if isCollapsed {
            Button {
                if !downloaded { selection = .settings }
            } label: {
                Circle()
                    .fill(loaded ? theme.localBadgeText : (downloaded ? theme.textTertiary : theme.warningText))
                    .frame(width: 8, height: 8)
                    .frame(width: 28, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(
                loaded
                    ? s.t("Local GPU ready", "本地 GPU 已就绪")
                    : (downloaded ? s.t("Local model on disk", "本地模型已下载") : s.t("Download local model", "下载本地模型"))
            )
        } else if loaded {
            HStack(spacing: 5) {
                Circle()
                    .fill(theme.localBadgeText)
                    .frame(width: 5, height: 5)
                Text(s.t("Local GPU ready", "本地 GPU 已就绪"))
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
            }
        } else if downloaded {
            HStack(spacing: 5) {
                Circle()
                    .fill(theme.textTertiary)
                    .frame(width: 5, height: 5)
                Text(s.t("Local model on disk", "本地模型已下载"))
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
            }
        } else {
            Button {
                selection = .settings
            } label: {
                Text(s.t("Download local model", "下载本地模型"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.warningText)
                    .lineLimit(1)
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

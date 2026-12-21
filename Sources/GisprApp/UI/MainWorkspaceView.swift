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
    let controller: DictationSessionController
    let meetingController: MeetingSessionController
    let permissions: PermissionsManager
    let launchAtLogin: LaunchAtLoginManager
    let localModels: LocalModelManager
    let audioDevices: AudioInputDeviceManager
    let keychain: KeychainStore
    let onHotkeysChanged: ([HotkeyBinding]) -> Void
    let onHotkeyRecordingChanged: (Bool) -> Void
    let onPreferredMicrophoneChanged: (String?) -> Void
    let onPermissionsRefreshed: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var selection: WorkspaceDestination = .dictation
    @State private var hoveredDestination: WorkspaceDestination?

    private var theme: GisprTheme { GisprTheme(colorScheme: colorScheme) }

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
            permissions.refresh()
            launchAtLogin.refresh()
            localModels.refreshDownloadedModels()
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
                .padding(14)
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

                Text(item.title)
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
                } else if item == .settings, needsSetupAttention {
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
        VStack(alignment: .leading, spacing: 8) {
            Text("Engine")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.textTertiary)

            HStack(spacing: 2) {
                ForEach(TranscriptionEngineMode.allCases) { mode in
                    let isSelected = controller.settings.engineMode == mode
                    Button {
                        controller.setEngineMode(mode)
                    } label: {
                        Text(mode.shortLabel)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? theme.textPrimary : theme.textSecondary)
                            .frame(maxWidth: .infinity)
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

            localModelStatusLine
        }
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
                Text("Local GPU ready")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textSecondary)
            }
        } else if downloaded {
            HStack(spacing: 5) {
                Circle()
                    .fill(theme.textTertiary)
                    .frame(width: 5, height: 5)
                Text("Local model on disk")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textSecondary)
            }
        } else {
            Button {
                selection = .settings
            } label: {
                Text("Download local model")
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
            MeetingsView(meetingController: meetingController, permissions: permissions)
        case .vocabulary:
            VocabularyView(controller: controller)
        case .snippets:
            SnippetsView(controller: controller)
        case .settings:
            SettingsView(
                controller: controller,
                permissions: permissions,
                launchAtLogin: launchAtLogin,
                localModels: localModels,
                audioDevices: audioDevices,
                keychain: keychain,
                onHotkeysChanged: onHotkeysChanged,
                onHotkeyRecordingChanged: onHotkeyRecordingChanged,
                onPreferredMicrophoneChanged: onPreferredMicrophoneChanged,
                onPermissionsRefreshed: onPermissionsRefreshed
            )
        }
    }

    private var isDictationRecording: Bool {
        if case .recording = controller.state { return true }
        return false
    }

    private var needsSetupAttention: Bool {
        let mode = controller.settings.engineMode
        let hasLocal = localModels.isDownloaded(controller.settings.localModelPreset.variantID)
        let missingKey: Bool = switch mode {
        case .geminiOnly: keychain.source == .none
        case .geminiWithLocalFallback: keychain.source == .none && !hasLocal
        case .localOnly: false
        }
        return missingKey || !permissions.microphoneAuthorized || !permissions.accessibilityTrusted
    }
}

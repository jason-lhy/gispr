import AppKit
import GisprCore
import SwiftUI

struct SettingsView: View {
    let controller: DictationSessionController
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
    @State private var apiKeyDraft = ""
    @State private var keyStatusMessage: String?
    @State private var connectionMessage: String?
    @State private var connectionSucceeded: Bool?
    @State private var isTestingConnection = false
    @State private var customModelDraft = ""

    private var theme: GisprTheme { GisprTheme(colorScheme: colorScheme) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Settings")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)

                shortcutsAndBehaviorSection
                geminiSection
                localModelSection
                permissionsSection
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.top, 28)
            .padding(.bottom, 24)
        }
        .onAppear {
            if apiKeyDraft.isEmpty {
                apiKeyDraft = keychain.cachedKeychainKey ?? ""
            }
            customModelDraft = controller.settings.customModelID
            permissions.refresh()
            launchAtLogin.refresh()
            localModels.refreshDownloadedModels()
            audioDevices.refresh()
        }
        .onChange(of: keychain.cachedKeychainKey) { _, newValue in
            if apiKeyDraft.isEmpty, let newValue {
                apiKeyDraft = newValue
            }
        }
    }

    private var shortcutsAndBehaviorSection: some View {
        settingsCard(title: "Shortcuts & Dictation") {
            VStack(alignment: .leading, spacing: 14) {
                HotkeyRecorderView(
                    bindings: hotkeysBinding,
                    accessibilityTrusted: permissions.accessibilityTrusted,
                    onRecordingStateChanged: onHotkeyRecordingChanged
                )

                sectionDivider

                HStack(spacing: 8) {
                    Picker("Microphone", selection: preferredMicrophoneBinding) {
                        Text("System Default").tag(Optional<String>.none)
                        ForEach(audioDevices.devices) { device in
                            Text(device.name).tag(Optional(device.id))
                        }
                        if let savedUID = controller.settings.preferredMicrophoneUID,
                           !audioDevices.devices.contains(where: { $0.id == savedUID }) {
                            Text("Disconnected microphone").tag(Optional(savedUID))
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
                    .help("Refresh input devices")
                }

                sectionDivider

                Toggle("Pause system media during dictation", isOn: pauseMediaBinding)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)

                Toggle("Play subtle sound cues", isOn: playSoundCuesBinding)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)

                Toggle("Add space between Chinese and English", isOn: autoSpaceBinding)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)

                Toggle("Remove trailing period on short dictations", isOn: stripTrailingPeriodBinding)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)

                Toggle("Adapt tone & punctuation to active app", isOn: adaptStyleBinding)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)

                Toggle("Polish local transcripts with Gemini Flash-Lite", isOn: polishLocalBinding)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)

                Toggle("Voice-edit selected text (Command Mode)", isOn: commandModeBinding)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)

                Toggle("Restore original clipboard after auto-paste", isOn: restoreClipboardBinding)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)

                Toggle("Launch Gispr at login", isOn: launchAtLoginBinding)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)

                if let message = launchAtLogin.statusMessage {
                    Text(message)
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.textSecondary)
                }
                if launchAtLogin.requiresApproval {
                    Button("Open Login Items") {
                        launchAtLogin.openLoginItemsSettings()
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private var geminiSection: some View {
        settingsCard(title: "Gemini API & Model") {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("API Key")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.textSecondary)

                    SecureField("Paste Gemini API key", text: $apiKeyDraft)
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
                        Button("Save to Keychain") {
                            saveAPIKey()
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.pillText)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(theme.pillBackground, in: RoundedRectangle(cornerRadius: 6))
                        .buttonStyle(.plain)

                        Button("Clear") {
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
                    Picker("Model", selection: modelPresetBinding) {
                        ForEach(GeminiModelPreset.allCases) { preset in
                            Text(preset.displayName).tag(preset)
                        }
                    }
                    .font(.system(size: 13))

                    Text(controller.settings.modelPreset.subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.textSecondary)

                    if controller.settings.modelPreset == .custom {
                        TextField("Model ID (e.g. gemini-3.5-flash-lite)", text: $customModelDraft)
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
                        Button(isTestingConnection ? "Testing..." : "Test connection") {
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

    private var localModelSection: some View {
        settingsCard(title: "Local Model (WhisperKit)") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Model", selection: localModelPresetBinding) {
                    ForEach(LocalWhisperModelPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                .font(.system(size: 13))

                Text(controller.settings.localModelPreset.subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textSecondary)

                localModelStatusRow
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
                    Text(String(format: "Downloading %.0f%%...", progress * 100))
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(theme.textSecondary)
                    Spacer()
                    Button("Cancel") {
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
                        Text("Loading model (\(elapsed)s)...")
                            .font(.system(size: 12))
                            .monospacedDigit()
                            .foregroundStyle(theme.textPrimary)
                        Text("First load optimizes for GPU (~20s); cached loads take ~1–2s.")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.textSecondary)
                    }
                    Spacer()
                    Button("Cancel") {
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
                    Button("Download & Load") {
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
                    Button("Load into RAM") {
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
                    Button("Unload RAM") {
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
                    Button("Delete") {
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
        settingsCard(title: "Permissions") {
            VStack(alignment: .leading, spacing: 12) {
                permissionRow(
                    title: "Microphone",
                    description: "Needed to record voice for dictation.",
                    granted: permissions.microphoneAuthorized,
                    grantTitle: "Request Access",
                    grantAction: {
                        Task { _ = await permissions.requestMicrophonePermission() }
                    },
                    settingsAction: {
                        permissions.openMicrophoneSettings()
                    }
                )

                sectionDivider

                permissionRow(
                    title: "Accessibility",
                    description: "Needed to auto-paste into the active app and monitor global keys reliably.",
                    granted: permissions.accessibilityTrusted,
                    grantTitle: "Grant Access",
                    grantAction: {
                        permissions.promptAccessibilityPermission()
                    },
                    settingsAction: {
                        permissions.openAccessibilitySettings()
                    }
                )

                sectionDivider

                permissionRow(
                    title: "Screen & System Audio Recording",
                    description: "Needed in Meetings to capture remote participants via ScreenCaptureKit.",
                    granted: permissions.screenRecordingAuthorized,
                    grantTitle: "Grant Access",
                    grantAction: {
                        permissions.requestScreenRecordingPermission()
                    },
                    settingsAction: {
                        permissions.openScreenRecordingSettings()
                    }
                )

                HStack {
                    Spacer()
                    Button("Refresh status") {
                        permissions.refresh()
                        onPermissionsRefreshed()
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
            if !granted {
                Button(grantTitle, action: grantAction)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(theme.pillText)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(theme.pillBackground, in: RoundedRectangle(cornerRadius: 6))
                    .buttonStyle(.plain)
            }
            Button("Open Settings", action: settingsAction)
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

    private func localModelBadgeText(downloaded: Bool, loaded: Bool) -> String {
        if loaded { return "Loaded" }
        if downloaded { return "Downloaded" }
        return "Not downloaded"
    }

    private var localModelPresetBinding: Binding<LocalWhisperModelPreset> {
        Binding(
            get: { controller.settings.localModelPreset },
            set: { newValue in
                var updated = controller.settings
                updated.localModelPreset = newValue
                controller.updateSettings(updated)
            }
        )
    }

    private var modelPresetBinding: Binding<GeminiModelPreset> {
        Binding(
            get: { controller.settings.modelPreset },
            set: { newValue in
                var updated = controller.settings
                updated.modelPreset = newValue
                controller.updateSettings(updated)
            }
        )
    }

    private var hotkeysBinding: Binding<[HotkeyBinding]> {
        Binding(
            get: { controller.settings.hotkeys },
            set: { newValue in
                let normalized = AppSettings.normalizeHotkeys(newValue)
                var updated = controller.settings
                updated.hotkeys = normalized
                controller.updateSettings(updated)
                onHotkeysChanged(normalized)
            }
        )
    }

    private var preferredMicrophoneBinding: Binding<String?> {
        Binding(
            get: { controller.settings.preferredMicrophoneUID },
            set: { newValue in
                var updated = controller.settings
                updated.preferredMicrophoneUID = newValue
                controller.updateSettings(updated)
                onPreferredMicrophoneChanged(newValue)
            }
        )
    }

    private var playSoundCuesBinding: Binding<Bool> {
        Binding(
            get: { controller.settings.playSoundCues },
            set: { newValue in
                var updated = controller.settings
                updated.playSoundCues = newValue
                controller.updateSettings(updated)
            }
        )
    }

    private var autoSpaceBinding: Binding<Bool> {
        Binding(
            get: { controller.settings.autoSpaceCJKAndLatin },
            set: { newValue in
                var updated = controller.settings
                updated.autoSpaceCJKAndLatin = newValue
                controller.updateSettings(updated)
            }
        )
    }

    private var stripTrailingPeriodBinding: Binding<Bool> {
        Binding(
            get: { controller.settings.stripTrailingPeriodForShortText },
            set: { newValue in
                var updated = controller.settings
                updated.stripTrailingPeriodForShortText = newValue
                controller.updateSettings(updated)
            }
        )
    }

    private var adaptStyleBinding: Binding<Bool> {
        Binding(
            get: { controller.settings.adaptStyleToFrontmostApp },
            set: { newValue in
                var updated = controller.settings
                updated.adaptStyleToFrontmostApp = newValue
                controller.updateSettings(updated)
            }
        )
    }

    private var polishLocalBinding: Binding<Bool> {
        Binding(
            get: { controller.settings.polishLocalWithGemini },
            set: { newValue in
                var updated = controller.settings
                updated.polishLocalWithGemini = newValue
                controller.updateSettings(updated)
            }
        )
    }

    private var commandModeBinding: Binding<Bool> {
        Binding(
            get: { controller.settings.enableSelectionCommandMode },
            set: { newValue in
                var updated = controller.settings
                updated.enableSelectionCommandMode = newValue
                controller.updateSettings(updated)
            }
        )
    }

    private var pauseMediaBinding: Binding<Bool> {
        Binding(
            get: { controller.settings.pauseMediaDuringDictation },
            set: { newValue in
                var updated = controller.settings
                updated.pauseMediaDuringDictation = newValue
                controller.updateSettings(updated)
            }
        )
    }

    private var restoreClipboardBinding: Binding<Bool> {
        Binding(
            get: { controller.settings.restoreClipboardAfterPaste },
            set: { newValue in
                var updated = controller.settings
                updated.restoreClipboardAfterPaste = newValue
                controller.updateSettings(updated)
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
        case .loading: "Checking Keychain..."
        case .keychain: "Loaded from Keychain"
        case .environment: "Loaded from GEMINI_API_KEY env"
        case .none: "Not set"
        }
    }

    private func saveAPIKey() {
        do {
            try keychain.save(apiKeyDraft)
            keyStatusMessage = "Saved to Keychain."
            connectionMessage = nil
        } catch {
            keyStatusMessage = error.localizedDescription
        }
    }

    private func clearAPIKey() {
        do {
            try keychain.delete()
            apiKeyDraft = ""
            keyStatusMessage = "Cleared Keychain entry."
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
            connectionMessage = "Connected to \(controller.settings.resolvedModelID)."
        } catch {
            connectionSucceeded = false
            connectionMessage = error.localizedDescription
        }
    }
}

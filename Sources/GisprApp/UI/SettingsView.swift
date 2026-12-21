import AppKit
import GisprCore
import SwiftUI

struct SettingsView: View {
    let controller: DictationSessionController
    let meetingController: MeetingSessionController
    let permissions: PermissionsManager
    let launchAtLogin: LaunchAtLoginManager
    let localModels: LocalModelManager
    let keychain: KeychainStore
    let onHotkeysChanged: ([HotkeyBinding]) -> Void
    let onHotkeyRecordingChanged: (Bool) -> Void
    let onPermissionsRefreshed: () -> Void

    @State private var apiKeyDraft = ""
    @State private var keyStatusMessage: String?
    @State private var connectionMessage: String?
    @State private var connectionSucceeded: Bool?
    @State private var isTestingConnection = false
    @State private var vocabularyText = ""
    @State private var customModelDraft = ""

    var body: some View {
        TabView {
            apiAndModelTab
                .tabItem { Label("API & Model", systemImage: "key.fill") }

            dictationTab
                .tabItem { Label("Dictation", systemImage: "waveform") }

            MeetingsView(meetingController: meetingController, permissions: permissions)
                .tabItem { Label("Meetings", systemImage: "person.2.wave.2") }

            permissionsTab
                .tabItem { Label("Permissions", systemImage: "lock.shield") }

            historyTab
                .tabItem { Label("History", systemImage: "clock") }
        }
        .padding(16)
        .frame(width: 680, height: 580)
        .onAppear {
            if apiKeyDraft.isEmpty {
                apiKeyDraft = keychain.cachedKeychainKey ?? ""
            }
            vocabularyText = controller.settings.customVocabulary.joined(separator: "\n")
            customModelDraft = controller.settings.customModelID
            permissions.refresh()
            launchAtLogin.refresh()
            localModels.refreshDownloadedModels()
        }
        .onChange(of: keychain.cachedKeychainKey) { _, newValue in
            if apiKeyDraft.isEmpty, let newValue {
                apiKeyDraft = newValue
            }
        }
    }

    private var apiAndModelTab: some View {
        Form {
            Section("Engine") {
                Picker("Mode", selection: engineModeBinding) {
                    ForEach(TranscriptionEngineMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                Text(controller.settings.engineMode.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Gemini API key") {
                SecureField("Paste Gemini API key", text: $apiKeyDraft)
                HStack {
                    Button("Save to Keychain") {
                        saveAPIKey()
                    }
                    Button("Clear") {
                        clearAPIKey()
                    }
                    Spacer()
                    Text(apiKeySourceLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let keyStatusMessage {
                    Text(keyStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Transcription model") {
                Picker("Model", selection: modelPresetBinding) {
                    ForEach(GeminiModelPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                Text(controller.settings.modelPreset.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if controller.settings.modelPreset == .custom {
                    TextField("Model ID (e.g. gemini-3.5-flash-lite)", text: $customModelDraft)
                        .onChange(of: customModelDraft) { _, newValue in
                            var updated = controller.settings
                            updated.customModelID = newValue
                            controller.updateSettings(updated)
                        }
                }

                HStack {
                    Button(isTestingConnection ? "Testing..." : "Test connection") {
                        Task { await runConnectionTest() }
                    }
                    .disabled(isTestingConnection)

                    if let connectionMessage {
                        Image(systemName: connectionSucceeded == true ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(connectionSucceeded == true ? .green : .red)
                        Text(connectionMessage)
                            .font(.caption)
                            .lineLimit(2)
                    }
                }
            }

            Section("Local model (WhisperKit)") {
                Picker("Model", selection: localModelPresetBinding) {
                    ForEach(LocalWhisperModelPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                Text(controller.settings.localModelPreset.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                localModelStatusRow
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var localModelStatusRow: some View {
        let variant = controller.settings.localModelPreset.variantID
        let downloaded = localModels.isDownloaded(variant)
        let loaded = localModels.isLoaded(variant)

        switch localModels.status {
        case .downloading(let activeVariant, let progress) where activeVariant == variant:
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: progress)
                HStack {
                    Text(String(format: "Downloading %.0f%%...", progress * 100))
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
                            .font(.caption)
                            .foregroundStyle(.primary)
                        Text("First load optimizes for GPU (~20s); cached loads take ~1–2s.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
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
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                if !downloaded {
                    Button("Download & Load") {
                        Task { await localModels.downloadAndLoad(variant: variant) }
                    }
                    .disabled(localModels.isBusy)
                } else if !loaded {
                    Button("Load into RAM") {
                        Task { await localModels.loadSelected(variant: variant) }
                    }
                    .disabled(localModels.isBusy)
                } else {
                    Button("Unload RAM") {
                        Task { await localModels.unloadModel() }
                    }
                    .disabled(localModels.isBusy)
                }

                if downloaded {
                    Button("Delete", role: .destructive) {
                        Task { await localModels.deleteModel(variant: variant) }
                    }
                    .disabled(localModels.isBusy)
                }

                Spacer()
                Text(localModelBadgeText(downloaded: downloaded, loaded: loaded))
                    .font(.caption)
                    .foregroundStyle(loaded ? .green : .secondary)
            }
        }
    }

    private func localModelBadgeText(downloaded: Bool, loaded: Bool) -> String {
        if loaded { return "Loaded" }
        if downloaded { return "Downloaded" }
        return "Not downloaded"
    }

    private var dictationTab: some View {
        Form {
            Section("Hotkeys") {
                HotkeyRecorderView(
                    bindings: hotkeysBinding,
                    accessibilityTrusted: permissions.accessibilityTrusted,
                    onRecordingStateChanged: onHotkeyRecordingChanged
                )
            }

            Section("Clipboard") {
                Toggle("Restore original clipboard after auto-paste", isOn: restoreClipboardBinding)
            }

            Section("Startup") {
                Toggle("Launch Gispr at login", isOn: launchAtLoginBinding)
                if let message = launchAtLogin.statusMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if launchAtLogin.requiresApproval {
                    Button("Open Login Items") {
                        launchAtLogin.openLoginItemsSettings()
                    }
                }
            }

            Section("Custom vocabulary (one term per line)") {
                TextEditor(text: $vocabularyText)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(minHeight: 140)
                    .onChange(of: vocabularyText) { _, newValue in
                        let terms = newValue.components(separatedBy: .newlines)
                        var updated = controller.settings
                        updated.customVocabulary = AppSettings.normalizeVocabulary(terms)
                        controller.updateSettings(updated)
                    }
                Text("\(controller.settings.normalizedVocabulary.count) / 1000 terms")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var permissionsTab: some View {
        Form {
            Section("macOS Permissions") {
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
                }
            }
        }
        .formStyle(.grouped)
    }

    private var historyTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(controller.history.count) recent dictations")
                    .font(.headline)
                Spacer()
                Button("Clear all") {
                    controller.clearHistory()
                }
                .disabled(controller.history.isEmpty)
            }

            if let failed = controller.lastFailedDictation {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(format: "Unsent recording (%.1fs)", failed.clip.durationSeconds))
                            .font(.system(size: 12, weight: .semibold))
                        Text(failed.errorMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer()
                    Button("Retry") {
                        controller.retryLastFailedDictation()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    Button("Dismiss") {
                        controller.dismissFailedDictation()
                    }
                    .controlSize(.small)
                }
                .padding(10)
                .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }

            if controller.history.isEmpty {
                ContentUnavailableView("No history yet", systemImage: "waveform", description: Text("Hold your trigger key to dictate your first note."))
            } else {
                List(controller.history) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.text)
                            .font(.system(size: 13))
                            .textSelection(.enabled)
                        HStack(spacing: 10) {
                            Text(entry.createdAt, style: .time)
                            Text(entry.backend == .local ? "Local" : "Gemini")
                                .fontWeight(.medium)
                            Text(entry.modelID)
                            Text(String(format: "%.1fs audio", entry.audioDurationSeconds))
                            Text(String(format: "%.2fs latency", entry.latencySeconds))
                            Spacer()
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(entry.text, forType: .string)
                            }
                            .buttonStyle(.borderless)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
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
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(granted ? .green : .orange)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !granted {
                Button(grantTitle, action: grantAction)
            }
            Button("Open Settings", action: settingsAction)
        }
        .padding(.vertical, 4)
    }

    private var engineModeBinding: Binding<TranscriptionEngineMode> {
        Binding(
            get: { controller.settings.engineMode },
            set: { newValue in
                controller.setEngineMode(newValue)
            }
        )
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

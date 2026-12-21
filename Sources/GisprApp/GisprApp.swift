import AppKit
import GisprCore
import SwiftUI

@MainActor
final class AppContainer {
    let keychain = KeychainStore()
    let permissions = PermissionsManager()
    let launchAtLogin = LaunchAtLoginManager()
    let localModels = LocalModelManager()
    let audioDevices = AudioInputDeviceManager()
    let recorder = MicrophoneAudioRecorder()
    let controller: DictationSessionController
    let meetingController: MeetingSessionController
    let hotkeyMonitor: GlobalHotkeyMonitor
    let hudController: FloatingHUDController

    init() {
        let localProvider = WhisperKitTranscriptionProvider(localModels: localModels)
        let controller = DictationSessionController(
            recorder: recorder,
            provider: RoutingTranscriptionProvider(
                gemini: GeminiTranscriptionProvider(),
                local: localProvider
            ),
            injector: PasteInjector(),
            apiKeyReader: keychain,
            settingsStore: SettingsStore(),
            historyStore: HistoryStore(),
            mediaController: SystemMediaController(),
            soundPlayer: SoundCuePlayer(),
            contextProvider: ActiveAppContextMonitor(),
            refiner: GeminiTextRefinementService()
        )
        self.controller = controller
        self.meetingController = MeetingSessionController(
            capture: MeetingAudioCapture(),
            aiService: GeminiMeetingService(),
            localFallbackProvider: localProvider,
            apiKeyReader: keychain,
            settingsProvider: { controller.settings },
            store: MeetingStore()
        )
        self.hotkeyMonitor = GlobalHotkeyMonitor(bindings: controller.settings.hotkeys) { [weak controller] event in
            controller?.handleHotkeyEvent(event)
        }
        self.hudController = FloatingHUDController(controller: controller)
        self.hotkeyMonitor.start()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let container = AppContainer()
    private var mainWindowController: NSWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        showMainWindow()
        container.keychain.preloadInBackground()
        container.recorder.setPreferredDeviceUID(container.controller.settings.preferredMicrophoneUID)
        container.recorder.prewarmIfAuthorized()

        let settings = container.controller.settings
        if settings.engineMode != .geminiOnly {
            let variant = settings.localModelPreset.variantID
            if container.localModels.isDownloaded(variant) && !container.localModels.isLoaded(variant) {
                Task { @MainActor [weak self] in
                    await self?.container.localModels.loadSelected(variant: variant)
                }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func showMainWindow() {
        let windowController = ensureMainWindowController()
        windowController.showWindow(nil)
        if let window = windowController.window {
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func ensureMainWindowController() -> NSWindowController {
        if let mainWindowController {
            return mainWindowController
        }

        let workspaceView = MainWorkspaceView(
            controller: container.controller,
            meetingController: container.meetingController,
            permissions: container.permissions,
            launchAtLogin: container.launchAtLogin,
            localModels: container.localModels,
            audioDevices: container.audioDevices,
            keychain: container.keychain,
            onHotkeysChanged: { [weak self] newBindings in
                self?.container.hotkeyMonitor.updateBindings(newBindings)
            },
            onHotkeyRecordingChanged: { [weak self] isRecording in
                self?.container.hotkeyMonitor.setSuspended(isRecording)
            },
            onPreferredMicrophoneChanged: { [weak self] uid in
                self?.container.recorder.setPreferredDeviceUID(uid)
            },
            onPermissionsRefreshed: { [weak self] in
                self?.container.hotkeyMonitor.restartIfNeeded()
            }
        )
        let hostingController = NSHostingController(rootView: workspaceView)
        hostingController.sizingOptions = []
        let window = NSWindow(contentViewController: hostingController)
        window.title = "Gispr"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 760, height: 520)
        window.setContentSize(NSSize(width: 880, height: 580))
        window.center()

        let controller = NSWindowController(window: window)
        mainWindowController = controller
        return controller
    }
}

@main
struct GisprApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(
                controller: appDelegate.container.controller,
                meetingController: appDelegate.container.meetingController,
                permissions: appDelegate.container.permissions,
                localModels: appDelegate.container.localModels,
                keychain: appDelegate.container.keychain,
                openSettingsWindow: {
                    appDelegate.showMainWindow()
                }
            )
        } label: {
            if let symbolName = activeMenuBarSymbolName {
                Image(systemName: symbolName)
            } else {
                Image(nsImage: MenuBarIcon.idleTemplate)
            }
        }
        .menuBarExtraStyle(.window)
    }

    private var activeMenuBarSymbolName: String? {
        if appDelegate.container.meetingController.isRecording {
            return "record.circle.fill"
        }
        return switch appDelegate.container.controller.state {
        case .recording: "mic.circle.fill"
        case .transcribing, .injecting: "waveform.circle.fill"
        case .failed: "exclamationmark.circle.fill"
        case .idle, .completed: nil
        }
    }
}

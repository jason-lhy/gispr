import AppKit
import GisprCore
import SwiftUI

@MainActor
final class AppContainer {
    let keychain = KeychainStore()
    let permissions = PermissionsManager()
    let launchAtLogin = LaunchAtLoginManager()
    let localModels = LocalModelManager()
    let controller: DictationSessionController
    let hotkeyMonitor: GlobalHotkeyMonitor
    let hudController: FloatingHUDController

    init() {
        let controller = DictationSessionController(
            recorder: MicrophoneAudioRecorder(),
            provider: RoutingTranscriptionProvider(
                gemini: GeminiTranscriptionProvider(),
                local: WhisperKitTranscriptionProvider(localModels: localModels)
            ),
            injector: PasteInjector(),
            apiKeyReader: keychain,
            settingsStore: SettingsStore(),
            historyStore: HistoryStore()
        )
        self.controller = controller
        self.hotkeyMonitor = GlobalHotkeyMonitor(binding: controller.settings.hotkey) { [weak controller] event in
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
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func ensureMainWindowController() -> NSWindowController {
        if let mainWindowController {
            return mainWindowController
        }

        let settingsView = SettingsView(
            controller: container.controller,
            permissions: container.permissions,
            launchAtLogin: container.launchAtLogin,
            localModels: container.localModels,
            keychain: container.keychain,
            onHotkeyChanged: { [weak self] newBinding in
                self?.container.hotkeyMonitor.updateBinding(newBinding)
            },
            onHotkeyRecordingChanged: { [weak self] isRecording in
                self?.container.hotkeyMonitor.setSuspended(isRecording)
            },
            onPermissionsRefreshed: { [weak self] in
                self?.container.hotkeyMonitor.restartIfNeeded()
            }
        )
        let hostingController = NSHostingController(rootView: settingsView)
        let window = NSWindow(contentViewController: hostingController)
        window.title = "Gispr"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 560, height: 560))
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
        MenuBarExtra("Gispr", systemImage: menuBarSymbolName) {
            MenuBarView(
                controller: appDelegate.container.controller,
                permissions: appDelegate.container.permissions,
                localModels: appDelegate.container.localModels,
                keychain: appDelegate.container.keychain,
                openSettingsWindow: {
                    appDelegate.showMainWindow()
                }
            )
        }
        .menuBarExtraStyle(.window)
    }

    private var menuBarSymbolName: String {
        switch appDelegate.container.controller.state {
        case .recording: "mic.circle.fill"
        case .transcribing, .injecting: "waveform.circle.fill"
        case .failed: "exclamationmark.circle.fill"
        case .idle, .completed: "waveform"
        }
    }
}

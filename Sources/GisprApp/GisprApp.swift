import AppKit
import GisprCore
import SwiftUI

@MainActor
final class AppContainer {
    let keychain = KeychainStore()
    let permissions = PermissionsManager()
    let controller: DictationSessionController
    let hotkeyMonitor: GlobalHotkeyMonitor
    let hudController: FloatingHUDController

    init() {
        let controller = DictationSessionController(
            recorder: MicrophoneAudioRecorder(),
            provider: GeminiTranscriptionProvider(),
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

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

@main
struct GisprApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @State private var container = AppContainer()

    var body: some Scene {
        MenuBarExtra("Gispr", systemImage: menuBarSymbolName) {
            MenuBarView(
                controller: container.controller,
                permissions: container.permissions,
                keychain: container.keychain,
                openSettingsWindow: {
                    openWindow(id: "settings")
                    NSApp.activate(ignoringOtherApps: true)
                }
            )
        }
        .menuBarExtraStyle(.window)

        Window("Gispr Settings", id: "settings") {
            SettingsView(
                controller: container.controller,
                permissions: container.permissions,
                keychain: container.keychain,
                onHotkeyChanged: { newBinding in
                    container.hotkeyMonitor.updateBinding(newBinding)
                }
            )
        }
        .windowResizability(.contentSize)
    }

    private var menuBarSymbolName: String {
        switch container.controller.state {
        case .recording: "mic.circle.fill"
        case .transcribing, .injecting: "waveform.circle.fill"
        case .failed: "exclamationmark.circle.fill"
        case .idle, .completed: "waveform"
        }
    }
}

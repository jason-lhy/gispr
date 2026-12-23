import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import EventKit
import Observation

@MainActor
@Observable
final class PermissionsManager {
    private(set) var microphoneAuthorized = false
    private(set) var accessibilityTrusted = false
    private(set) var screenRecordingAuthorized = false
    private(set) var calendarAuthorized = false
    private(set) var calendarStatus: EKAuthorizationStatus = .notDetermined

    init() {
        refresh()
    }

    func refresh() {
        microphoneAuthorized = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        accessibilityTrusted = AXIsProcessTrusted()
        screenRecordingAuthorized = CGPreflightScreenCaptureAccess()
        calendarStatus = EKEventStore.authorizationStatus(for: .event)
        calendarAuthorized = (calendarStatus == .fullAccess)
    }

    func requestMicrophonePermission() async -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .authorized:
            microphoneAuthorized = true
            return true
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            microphoneAuthorized = granted
            return granted
        case .denied, .restricted:
            openMicrophoneSettings()
            return false
        @unknown default:
            return false
        }
    }

    func promptAccessibilityPermission() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        accessibilityTrusted = AXIsProcessTrustedWithOptions(options)
    }

    func requestScreenRecordingPermission() {
        screenRecordingAuthorized = CGRequestScreenCaptureAccess()
    }

    func requestCalendarPermission() async -> Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        calendarStatus = status
        switch status {
        case .fullAccess:
            calendarAuthorized = true
            return true
        case .notDetermined:
            let store = EKEventStore()
            do {
                let granted = try await store.requestFullAccessToEvents()
                calendarStatus = EKEventStore.authorizationStatus(for: .event)
                calendarAuthorized = granted || calendarStatus == .fullAccess
                return calendarAuthorized
            } catch {
                calendarStatus = EKEventStore.authorizationStatus(for: .event)
                calendarAuthorized = false
                return false
            }
        case .writeOnly, .denied, .restricted:
            openCalendarSettings()
            return false
        @unknown default:
            return false
        }
    }

    func openMicrophoneSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    func openScreenRecordingSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    func openCalendarSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}

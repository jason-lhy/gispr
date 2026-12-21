import AppKit
import GisprCore
import SwiftUI

struct HotkeyRecorderView: View {
    @Binding var binding: HotkeyBinding
    let accessibilityTrusted: Bool
    let onRecordingStateChanged: (Bool) -> Void

    @State private var isRecording = false
    @State private var hintMessage: String?
    @State private var pendingModifier: (keyCode: UInt16, kind: ModifierKind)?
    @State private var localMonitor: Any?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(isRecording ? "Press key or mouse button..." : binding.displayName)
                    .font(.system(size: 13, weight: .medium, design: isRecording ? .default : .monospaced))
                    .foregroundStyle(isRecording ? Color.accentColor : Color.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .frame(minWidth: 180, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(isRecording ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.12))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(isRecording ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: 1)
                    )

                Button(isRecording ? "Cancel" : "Record") {
                    if isRecording {
                        stopRecording()
                    } else {
                        startRecording()
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(isRecording ? .secondary : .accentColor)

                Menu("Presets") {
                    ForEach(HotkeyBinding.presets, id: \.self) { preset in
                        Button(preset.displayName) {
                            stopRecording()
                            hintMessage = nil
                            binding = preset
                        }
                    }
                }
                .fixedSize()
            }

            if let hintMessage {
                Text(hintMessage)
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if binding.benefitsFromEventTap && !accessibilityTrusted {
                Text("Grant Accessibility permission so Gispr can capture and swallow this shortcut cleanly in all apps.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else {
                Text("Supports single modifier keys, modifier + key combos, F1–F20, Middle Click, side mouse buttons (4/5+), and modifier + Right Click. Hold to talk, double-tap for hands-free, Esc to cancel.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        stopRecording()
        hintMessage = nil
        pendingModifier = nil
        isRecording = true
        onRecordingStateChanged(true)

        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .otherMouseDown, .rightMouseDown, .leftMouseDown]
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { event in
            handleRecorderEvent(event)
        }
    }

    private func stopRecording() {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        pendingModifier = nil
        if isRecording {
            isRecording = false
            onRecordingStateChanged(false)
        }
    }

    private func handleRecorderEvent(_ event: NSEvent) -> NSEvent? {
        let modifiers = HotkeyModifiers.from(nsFlags: event.modifierFlags)
        let primaryMods = modifiers.primaryModifiers

        switch event.type {
        case .leftMouseDown:
            return event

        case .flagsChanged:
            guard let kind = ModifierKind.from(keyCode: event.keyCode) else {
                return nil
            }
            let pressedNow = modifiers.contains(kind.modifierFlag)
            if pressedNow {
                pendingModifier = (event.keyCode, kind)
                return nil
            }
            if let pending = pendingModifier, pending.keyCode == event.keyCode {
                binding = .modifier(keyCode: pending.keyCode, kind: pending.kind)
                hintMessage = nil
                stopRecording()
            }
            return nil

        case .keyDown:
            pendingModifier = nil
            if event.keyCode == 53 && primaryMods.isEmpty {
                hintMessage = nil
                stopRecording()
                return nil
            }
            if HotkeyBinding.isBareFunctionKey(event.keyCode) && primaryMods.isEmpty {
                binding = .keyCombo(keyCode: event.keyCode, modifiers: [])
                hintMessage = nil
                stopRecording()
                return nil
            }
            if !primaryMods.isEmpty {
                binding = .keyCombo(keyCode: event.keyCode, modifiers: primaryMods)
                hintMessage = nil
                stopRecording()
                return nil
            }
            hintMessage = "Add a modifier (⌥, ⌃, ⇧, ⌘), or press a modifier key, F-key, or mouse button."
            return nil

        case .otherMouseDown:
            pendingModifier = nil
            if event.buttonNumber >= 2 {
                binding = .mouseButton(buttonNumber: event.buttonNumber, modifiers: primaryMods)
                hintMessage = nil
                stopRecording()
                return nil
            }
            return event

        case .rightMouseDown:
            pendingModifier = nil
            if !primaryMods.isEmpty {
                binding = .mouseButton(buttonNumber: 1, modifiers: primaryMods)
                hintMessage = nil
                stopRecording()
                return nil
            }
            hintMessage = "Right Click requires a modifier (e.g. ⌥ + Right Click). Middle Click and side buttons work alone."
            return nil

        default:
            return event
        }
    }
}

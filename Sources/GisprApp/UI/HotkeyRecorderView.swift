import AppKit
import GisprCore
import SwiftUI

struct HotkeyRecorderView: View {
    @Binding var bindings: [HotkeyBinding]
    let accessibilityTrusted: Bool
    var language: AppLanguage = .english
    let onRecordingStateChanged: (Bool) -> Void

    private enum RecordingTarget: Equatable {
        case addingNew
        case replacing(index: Int)
    }

    @Environment(\.colorScheme) private var colorScheme
    @State private var recordingTarget: RecordingTarget?
    @State private var hintMessage: String?
    @State private var pendingModifier: (keyCode: UInt16, kind: ModifierKind)?
    @State private var localMonitor: Any?

    private var theme: GisprTheme { GisprTheme(colorScheme: colorScheme) }
    private var s: AppStrings { AppStrings(language: language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(bindings.enumerated()), id: \.offset) { index, item in
                let isReplacingThis = recordingTarget == .replacing(index: index)
                HStack(spacing: 8) {
                    Text(isReplacingThis ? s.t("Press key or mouse button...", "请按下按键或鼠标键...") : item.displayName)
                        .font(.system(size: 12.5, weight: .medium, design: isReplacingThis ? .default : .monospaced))
                        .foregroundStyle(isReplacingThis ? GisprTheme.accent : theme.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .frame(minWidth: 200, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(isReplacingThis ? GisprTheme.accent.opacity(0.1) : theme.surfaceSubtle)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(isReplacingThis ? GisprTheme.accent : theme.border, lineWidth: 1)
                        )

                    Button(isReplacingThis ? s.t("Cancel", "取消") : s.t("Change", "修改")) {
                        if isReplacingThis {
                            stopRecording()
                        } else {
                            startRecording(target: .replacing(index: index))
                        }
                    }
                    .controlSize(.small)

                    Button(role: .destructive) {
                        removeBinding(at: index)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .disabled(bindings.count <= 1)
                    .help(s.t("Remove shortcut", "移除快捷键"))
                }
            }

            HStack(spacing: 8) {
                if recordingTarget == .addingNew {
                    Text(s.t("Press key or mouse button...", "请按下按键或鼠标键..."))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                    Button(s.t("Cancel", "取消")) {
                        stopRecording()
                    }
                    .controlSize(.small)
                } else {
                    Button {
                        startRecording(target: .addingNew)
                    } label: {
                        Label(s.t("Add Shortcut", "添加快捷键"), systemImage: "plus")
                    }
                    .controlSize(.small)
                }

                Menu(s.t("Add Preset", "添加预设")) {
                    ForEach(availablePresets, id: \.self) { preset in
                        Button(preset.displayName) {
                            stopRecording()
                            hintMessage = nil
                            bindings = AppSettings.normalizeHotkeys(bindings + [preset])
                        }
                    }
                }
                .fixedSize()
                .controlSize(.small)
                .disabled(availablePresets.isEmpty)
            }

            if let hintMessage {
                Text(hintMessage)
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if bindings.contains(where: \.benefitsFromEventTap) && !accessibilityTrusted {
                Text(s.t(
                    "Grant Accessibility permission so Gispr can capture and swallow combo and mouse shortcuts cleanly in all apps.",
                    "请授予辅助功能权限，以便 Gispr 在所有应用中稳定捕获并拦截组合键和鼠标侧键。"
                ))
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else {
                Text(s.t(
                    "Bind as many shortcuts as you want. Supports single modifiers, key combos, F1-F20, Middle Click, side mouse buttons (4/5+), and modifier + Right Click.",
                    "可同时绑定多个快捷键，支持修饰键、组合键、F1 至 F20、鼠标中键、侧键 (4/5+) 以及修饰键 + 右键。"
                ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onDisappear {
            stopRecording()
        }
    }

    private var availablePresets: [HotkeyBinding] {
        HotkeyBinding.presets.filter { !bindings.contains($0) }
    }

    private func removeBinding(at index: Int) {
        stopRecording()
        guard bindings.count > 1, index < bindings.count else { return }
        var updated = bindings
        updated.remove(at: index)
        bindings = AppSettings.normalizeHotkeys(updated)
    }

    private func applyCapturedBinding(_ captured: HotkeyBinding) {
        switch recordingTarget {
        case .addingNew:
            if bindings.contains(captured) {
                hintMessage = s.t("\(captured.displayName) is already configured.", "\(captured.displayName) 已经添加过了。")
                stopRecording()
                return
            }
            bindings = AppSettings.normalizeHotkeys(bindings + [captured])
        case .replacing(let index):
            var updated = bindings
            if index < updated.count {
                updated[index] = captured
            } else {
                updated.append(captured)
            }
            bindings = AppSettings.normalizeHotkeys(updated)
        case nil:
            break
        }
        hintMessage = nil
        stopRecording()
    }

    private func startRecording(target: RecordingTarget) {
        stopRecording()
        hintMessage = nil
        pendingModifier = nil
        recordingTarget = target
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
        if recordingTarget != nil {
            recordingTarget = nil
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
                applyCapturedBinding(.modifier(keyCode: pending.keyCode, kind: pending.kind))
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
                applyCapturedBinding(.keyCombo(keyCode: event.keyCode, modifiers: []))
                return nil
            }
            if !primaryMods.isEmpty {
                applyCapturedBinding(.keyCombo(keyCode: event.keyCode, modifiers: primaryMods))
                return nil
            }
            hintMessage = s.t(
                "Add a modifier (⌥, ⌃, ⇧, ⌘), or press a modifier key, F-key, or mouse button.",
                "请搭配修饰键 (⌥、⌃、⇧、⌘)，或直接按修饰键、功能键或鼠标按键。"
            )
            return nil

        case .otherMouseDown:
            pendingModifier = nil
            if event.buttonNumber >= 2 {
                applyCapturedBinding(.mouseButton(buttonNumber: event.buttonNumber, modifiers: primaryMods))
                return nil
            }
            return event

        case .rightMouseDown:
            pendingModifier = nil
            if !primaryMods.isEmpty {
                applyCapturedBinding(.mouseButton(buttonNumber: 1, modifiers: primaryMods))
                return nil
            }
            hintMessage = s.t(
                "Right Click requires a modifier (e.g. ⌥ + Right Click). Middle Click and side buttons work alone.",
                "右键需要搭配修饰键（如 ⌥ + 右键），中键和侧键可单独使用。"
            )
            return nil

        default:
            return event
        }
    }
}

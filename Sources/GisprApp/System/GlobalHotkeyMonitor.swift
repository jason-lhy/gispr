import AppKit
import Foundation
import GisprCore

@MainActor
final class GlobalHotkeyMonitor {
    private var globalFlagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var globalKeyMonitor: Any?
    private var localKeyMonitor: Any?

    private var binding: HotkeyBinding
    private var isHotkeyPressed = false
    private let onEvent: @MainActor (HotkeyEvent) -> Void

    init(binding: HotkeyBinding, onEvent: @escaping @MainActor (HotkeyEvent) -> Void) {
        self.binding = binding
        self.onEvent = onEvent
    }

    func updateBinding(_ newBinding: HotkeyBinding) {
        guard binding != newBinding else { return }
        binding = newBinding
        isHotkeyPressed = false
    }

    func start() {
        stop()

        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let keyCode = event.keyCode
            let flags = event.modifierFlags
            let timestamp = ProcessInfo.processInfo.systemUptime
            Task { @MainActor [weak self] in
                self?.handleFlagsChanged(keyCode: keyCode, modifierFlags: flags, at: timestamp)
            }
        }

        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleFlagsChanged(
                keyCode: event.keyCode,
                modifierFlags: event.modifierFlags,
                at: ProcessInfo.processInfo.systemUptime
            )
            return event
        }

        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let keyCode = event.keyCode
            Task { @MainActor [weak self] in
                self?.handleKeyDown(keyCode: keyCode)
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKeyDown(keyCode: event.keyCode)
            return event
        }
    }

    func stop() {
        if let globalFlagsMonitor { NSEvent.removeMonitor(globalFlagsMonitor) }
        if let localFlagsMonitor { NSEvent.removeMonitor(localFlagsMonitor) }
        if let globalKeyMonitor { NSEvent.removeMonitor(globalKeyMonitor) }
        if let localKeyMonitor { NSEvent.removeMonitor(localKeyMonitor) }
        globalFlagsMonitor = nil
        localFlagsMonitor = nil
        globalKeyMonitor = nil
        localKeyMonitor = nil
        isHotkeyPressed = false
    }

    private func handleFlagsChanged(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags, at timestamp: TimeInterval) {
        guard keyCode == binding.keyCode else { return }

        let targetFlag: NSEvent.ModifierFlags
        switch binding {
        case .rightOption, .leftOption:
            targetFlag = .option
        case .rightCommand:
            targetFlag = .command
        case .fnKey:
            targetFlag = .function
        }

        let pressedNow = modifierFlags.contains(targetFlag)
        if pressedNow && !isHotkeyPressed {
            isHotkeyPressed = true
            onEvent(.hotkeyDown(at: timestamp))
        } else if !pressedNow && isHotkeyPressed {
            isHotkeyPressed = false
            onEvent(.hotkeyUp(at: timestamp))
        }
    }

    private func handleKeyDown(keyCode: UInt16) {
        if keyCode == 53 {
            onEvent(.escapePressed)
            return
        }
        if isHotkeyPressed {
            onEvent(.otherKeyPressed)
        }
    }
}

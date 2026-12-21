import AppKit
import ApplicationServices
import Foundation
import GisprCore
import os

@MainActor
final class GlobalHotkeyMonitor {
    private struct UncheckedMachPort: @unchecked Sendable {
        let port: CFMachPort
    }

    private final class TapState: Sendable {
        struct Storage: Sendable {
            var matcher: HotkeyMatcher
            var isSuspended: Bool = false
        }

        let lock: OSAllocatedUnfairLock<Storage>
        let onEvent: @Sendable (HotkeyEvent) -> Void
        private let tapRef = OSAllocatedUnfairLock<UncheckedMachPort?>(initialState: nil)

        init(bindings: [HotkeyBinding], onEvent: @escaping @Sendable (HotkeyEvent) -> Void) {
            self.lock = OSAllocatedUnfairLock(initialState: Storage(matcher: HotkeyMatcher(bindings: bindings)))
            self.onEvent = onEvent
        }

        var eventTap: CFMachPort? {
            get { tapRef.withLock { $0 }?.port }
            set {
                let wrapped = newValue.map { UncheckedMachPort(port: $0) }
                tapRef.withLock { $0 = wrapped }
            }
        }

        func handleCGEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = eventTap {
                    CGEvent.tapEnable(tap: tap, enable: true)
                }
                return Unmanaged.passUnretained(event)
            }

            let isSuspended = lock.withLock { $0.isSuspended }
            if isSuspended {
                return Unmanaged.passUnretained(event)
            }

            let timestamp = ProcessInfo.processInfo.systemUptime
            let modifiers = HotkeyModifiers.from(cgFlags: event.flags)
            let rawInput: RawInputEvent?

            switch type {
            case .flagsChanged:
                let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
                rawInput = .flagsChanged(keyCode: keyCode, modifiers: modifiers, at: timestamp)
            case .keyDown:
                let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
                let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
                rawInput = .keyDown(keyCode: keyCode, modifiers: modifiers, isRepeat: isRepeat, at: timestamp)
            case .keyUp:
                let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
                rawInput = .keyUp(keyCode: keyCode, modifiers: modifiers, at: timestamp)
            case .otherMouseDown, .rightMouseDown, .leftMouseDown:
                let buttonNumber = Int(event.getIntegerValueField(.mouseEventButtonNumber))
                rawInput = .mouseDown(buttonNumber: buttonNumber, modifiers: modifiers, at: timestamp)
            case .otherMouseUp, .rightMouseUp, .leftMouseUp:
                let buttonNumber = Int(event.getIntegerValueField(.mouseEventButtonNumber))
                rawInput = .mouseUp(buttonNumber: buttonNumber, modifiers: modifiers, at: timestamp)
            default:
                rawInput = nil
            }

            guard let rawInput else {
                return Unmanaged.passUnretained(event)
            }

            let result = lock.withLock { state in
                state.matcher.process(rawInput)
            }

            if let hotkeyEvent = result.event {
                onEvent(hotkeyEvent)
            }

            return result.shouldConsume ? nil : Unmanaged.passUnretained(event)
        }
    }

    private let tapState: TapState
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var retainedContext: Unmanaged<TapState>?
    private var fallbackMonitors: [Any] = []
    private(set) var isUsingEventTap = false

    init(bindings: [HotkeyBinding], onEvent: @escaping @MainActor (HotkeyEvent) -> Void) {
        self.tapState = TapState(bindings: bindings) { event in
            Task { @MainActor in
                onEvent(event)
            }
        }
    }

    func updateBindings(_ newBindings: [HotkeyBinding]) {
        tapState.lock.withLock { state in
            state.matcher.bindings = newBindings
            state.matcher.reset()
        }
    }

    func setSuspended(_ suspended: Bool) {
        tapState.lock.withLock { state in
            state.isSuspended = suspended
            state.matcher.reset()
        }
    }

    func start() {
        stop()
        if installEventTap() {
            isUsingEventTap = true
            return
        }
        isUsingEventTap = false
        installFallbackMonitors()
    }

    func restartIfNeeded() {
        if !isUsingEventTap && AXIsProcessTrusted() {
            start()
        }
    }

    func stop() {
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
            self.runLoopSource = nil
        }
        if let eventTap {
            CFMachPortInvalidate(eventTap)
            self.eventTap = nil
            tapState.eventTap = nil
        }
        if let retainedContext {
            retainedContext.release()
            self.retainedContext = nil
        }
        for monitor in fallbackMonitors {
            NSEvent.removeMonitor(monitor)
        }
        fallbackMonitors.removeAll()
        isUsingEventTap = false
        tapState.lock.withLock { $0.matcher.reset() }
    }

    private func installEventTap() -> Bool {
        let mask: CGEventMask = [
            CGEventType.flagsChanged,
            CGEventType.keyDown,
            CGEventType.keyUp,
            CGEventType.otherMouseDown,
            CGEventType.otherMouseUp,
            CGEventType.rightMouseDown,
            CGEventType.rightMouseUp,
            CGEventType.leftMouseDown,
            CGEventType.leftMouseUp,
        ].reduce(0) { partial, type in
            partial | (CGEventMask(1) << type.rawValue)
        }

        let context = Unmanaged.passRetained(tapState)
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else {
                return Unmanaged.passUnretained(event)
            }
            let state = Unmanaged<TapState>.fromOpaque(userInfo).takeUnretainedValue()
            return state.handleCGEvent(type: type, event: event)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: context.toOpaque()
        ) else {
            context.release()
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.retainedContext = context
        self.eventTap = tap
        self.runLoopSource = source
        tapState.eventTap = tap
        return true
    }

    private func installFallbackMonitors() {
        let mask: NSEvent.EventTypeMask = [
            .flagsChanged,
            .keyDown,
            .keyUp,
            .otherMouseDown,
            .otherMouseUp,
            .rightMouseDown,
            .rightMouseUp,
        ]

        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.processNSEvent(event)
        }) {
            fallbackMonitors.append(global)
        }

        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            let result = self?.processNSEvent(event)
            return result?.shouldConsume == true ? nil : event
        }) {
            fallbackMonitors.append(local)
        }
    }

    @discardableResult
    private func processNSEvent(_ event: NSEvent) -> HotkeyMatchResult {
        let isSuspended = tapState.lock.withLock { $0.isSuspended }
        guard !isSuspended else { return .ignore }

        let timestamp = ProcessInfo.processInfo.systemUptime
        let modifiers = HotkeyModifiers.from(nsFlags: event.modifierFlags)
        let rawInput: RawInputEvent?

        switch event.type {
        case .flagsChanged:
            rawInput = .flagsChanged(keyCode: event.keyCode, modifiers: modifiers, at: timestamp)
        case .keyDown:
            rawInput = .keyDown(keyCode: event.keyCode, modifiers: modifiers, isRepeat: event.isARepeat, at: timestamp)
        case .keyUp:
            rawInput = .keyUp(keyCode: event.keyCode, modifiers: modifiers, at: timestamp)
        case .otherMouseDown, .rightMouseDown:
            rawInput = .mouseDown(buttonNumber: event.buttonNumber, modifiers: modifiers, at: timestamp)
        case .otherMouseUp, .rightMouseUp:
            rawInput = .mouseUp(buttonNumber: event.buttonNumber, modifiers: modifiers, at: timestamp)
        default:
            rawInput = nil
        }

        guard let rawInput else { return .ignore }
        let result = tapState.lock.withLock { state in
            state.matcher.process(rawInput)
        }
        if let hotkeyEvent = result.event {
            tapState.onEvent(hotkeyEvent)
        }
        return result
    }
}

extension HotkeyModifiers {
    static func from(cgFlags: CGEventFlags) -> HotkeyModifiers {
        var result: HotkeyModifiers = []
        if cgFlags.contains(.maskControl) { result.insert(.control) }
        if cgFlags.contains(.maskAlternate) { result.insert(.option) }
        if cgFlags.contains(.maskShift) { result.insert(.shift) }
        if cgFlags.contains(.maskCommand) { result.insert(.command) }
        if cgFlags.contains(.maskSecondaryFn) { result.insert(.function) }
        return result
    }

    static func from(nsFlags: NSEvent.ModifierFlags) -> HotkeyModifiers {
        var result: HotkeyModifiers = []
        if nsFlags.contains(.control) { result.insert(.control) }
        if nsFlags.contains(.option) { result.insert(.option) }
        if nsFlags.contains(.shift) { result.insert(.shift) }
        if nsFlags.contains(.command) { result.insert(.command) }
        if nsFlags.contains(.function) { result.insert(.function) }
        return result
    }
}

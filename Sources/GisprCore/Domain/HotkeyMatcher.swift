import Foundation

public enum RawInputEvent: Equatable, Sendable {
    case flagsChanged(keyCode: UInt16, modifiers: HotkeyModifiers, at: TimeInterval)
    case keyDown(keyCode: UInt16, modifiers: HotkeyModifiers, isRepeat: Bool, at: TimeInterval)
    case keyUp(keyCode: UInt16, modifiers: HotkeyModifiers, at: TimeInterval)
    case mouseDown(buttonNumber: Int, modifiers: HotkeyModifiers, at: TimeInterval)
    case mouseUp(buttonNumber: Int, modifiers: HotkeyModifiers, at: TimeInterval)
}

public struct HotkeyMatchResult: Equatable, Sendable {
    public let event: HotkeyEvent?
    public let shouldConsume: Bool

    public static let ignore = HotkeyMatchResult(event: nil, shouldConsume: false)

    public init(event: HotkeyEvent?, shouldConsume: Bool) {
        self.event = event
        self.shouldConsume = shouldConsume
    }
}

public struct HotkeyMatcher: Sendable {
    public var binding: HotkeyBinding
    private var isPressed = false

    public init(binding: HotkeyBinding) {
        self.binding = binding
    }

    public mutating func reset() {
        isPressed = false
    }

    public mutating func process(_ input: RawInputEvent) -> HotkeyMatchResult {
        if case .keyDown(let keyCode, let modifiers, _, _) = input,
           keyCode == 53,
           modifiers.primaryModifiers.isEmpty {
            return HotkeyMatchResult(event: .escapePressed, shouldConsume: false)
        }

        switch binding {
        case .modifier(let targetKeyCode, let kind):
            return processModifier(input, targetKeyCode: targetKeyCode, kind: kind)
        case .keyCombo(let targetKeyCode, let targetModifiers):
            return processKeyCombo(input, targetKeyCode: targetKeyCode, targetModifiers: targetModifiers)
        case .mouseButton(let targetButton, let targetModifiers):
            return processMouseButton(input, targetButton: targetButton, targetModifiers: targetModifiers)
        }
    }

    private mutating func processModifier(
        _ input: RawInputEvent,
        targetKeyCode: UInt16,
        kind: ModifierKind
    ) -> HotkeyMatchResult {
        switch input {
        case .flagsChanged(let keyCode, let modifiers, let timestamp):
            guard keyCode == targetKeyCode else { return .ignore }
            let pressedNow = modifiers.contains(kind.modifierFlag)
            if pressedNow && !isPressed {
                isPressed = true
                return HotkeyMatchResult(event: .hotkeyDown(at: timestamp), shouldConsume: false)
            } else if !pressedNow && isPressed {
                isPressed = false
                return HotkeyMatchResult(event: .hotkeyUp(at: timestamp), shouldConsume: false)
            }
            return .ignore

        case .keyDown:
            guard isPressed else { return .ignore }
            return HotkeyMatchResult(event: .otherKeyPressed, shouldConsume: false)

        default:
            return .ignore
        }
    }

    private mutating func processKeyCombo(
        _ input: RawInputEvent,
        targetKeyCode: UInt16,
        targetModifiers: HotkeyModifiers
    ) -> HotkeyMatchResult {
        switch input {
        case .keyDown(let keyCode, let modifiers, let isRepeat, let timestamp):
            guard keyCode == targetKeyCode else { return .ignore }
            if isRepeat && isPressed {
                return HotkeyMatchResult(event: nil, shouldConsume: true)
            }
            guard !isPressed, modifiers.matches(required: targetModifiers) else {
                return .ignore
            }
            isPressed = true
            return HotkeyMatchResult(event: .hotkeyDown(at: timestamp), shouldConsume: true)

        case .keyUp(let keyCode, _, let timestamp):
            guard keyCode == targetKeyCode, isPressed else { return .ignore }
            isPressed = false
            return HotkeyMatchResult(event: .hotkeyUp(at: timestamp), shouldConsume: true)

        case .flagsChanged(_, let modifiers, let timestamp):
            guard isPressed, !targetModifiers.isEmpty, !modifiers.isSuperset(of: targetModifiers) else {
                return .ignore
            }
            isPressed = false
            return HotkeyMatchResult(event: .hotkeyUp(at: timestamp), shouldConsume: false)

        default:
            return .ignore
        }
    }

    private mutating func processMouseButton(
        _ input: RawInputEvent,
        targetButton: Int,
        targetModifiers: HotkeyModifiers
    ) -> HotkeyMatchResult {
        switch input {
        case .mouseDown(let buttonNumber, let modifiers, let timestamp):
            guard buttonNumber == targetButton else { return .ignore }
            guard !isPressed, modifiers.matches(required: targetModifiers) else { return .ignore }
            isPressed = true
            return HotkeyMatchResult(event: .hotkeyDown(at: timestamp), shouldConsume: true)

        case .mouseUp(let buttonNumber, _, let timestamp):
            guard buttonNumber == targetButton, isPressed else { return .ignore }
            isPressed = false
            return HotkeyMatchResult(event: .hotkeyUp(at: timestamp), shouldConsume: true)

        default:
            return .ignore
        }
    }
}

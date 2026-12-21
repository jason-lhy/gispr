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
    public var bindings: [HotkeyBinding] {
        didSet {
            if bindings.isEmpty {
                bindings = [.rightOption]
            }
            activeBindingIndex = nil
        }
    }

    private var activeBindingIndex: Int?

    public init(bindings: [HotkeyBinding]) {
        self.bindings = bindings.isEmpty ? [.rightOption] : bindings
    }

    public init(binding: HotkeyBinding) {
        self.bindings = [binding]
    }

    public mutating func reset() {
        activeBindingIndex = nil
    }

    public mutating func process(_ input: RawInputEvent) -> HotkeyMatchResult {
        if case .keyDown(let keyCode, let modifiers, _, _) = input,
           keyCode == 53,
           modifiers.primaryModifiers.isEmpty {
            return HotkeyMatchResult(event: .escapePressed, shouldConsume: false)
        }

        if let activeIndex = activeBindingIndex, activeIndex < bindings.count {
            let result = processActive(input, binding: bindings[activeIndex])
            if case .hotkeyUp = result.event {
                activeBindingIndex = nil
            }
            return result
        }

        for (index, binding) in bindings.enumerated() {
            if let result = matchDown(input, binding: binding) {
                activeBindingIndex = index
                return result
            }
        }

        return .ignore
    }

    private func matchDown(_ input: RawInputEvent, binding: HotkeyBinding) -> HotkeyMatchResult? {
        switch (binding, input) {
        case (.modifier(let targetKeyCode, let kind), .flagsChanged(let keyCode, let modifiers, let timestamp)):
            guard keyCode == targetKeyCode, modifiers.contains(kind.modifierFlag) else { return nil }
            return HotkeyMatchResult(event: .hotkeyDown(at: timestamp), shouldConsume: false)

        case (.keyCombo(let targetKeyCode, let targetModifiers), .keyDown(let keyCode, let modifiers, let isRepeat, let timestamp)):
            guard keyCode == targetKeyCode, !isRepeat, modifiers.matches(required: targetModifiers) else { return nil }
            return HotkeyMatchResult(event: .hotkeyDown(at: timestamp), shouldConsume: true)

        case (.mouseButton(let targetButton, let targetModifiers), .mouseDown(let buttonNumber, let modifiers, let timestamp)):
            guard buttonNumber == targetButton, modifiers.matches(required: targetModifiers) else { return nil }
            return HotkeyMatchResult(event: .hotkeyDown(at: timestamp), shouldConsume: true)

        default:
            return nil
        }
    }

    private func processActive(_ input: RawInputEvent, binding: HotkeyBinding) -> HotkeyMatchResult {
        switch binding {
        case .modifier(let targetKeyCode, let kind):
            switch input {
            case .flagsChanged(let keyCode, let modifiers, let timestamp):
                guard keyCode == targetKeyCode, !modifiers.contains(kind.modifierFlag) else { return .ignore }
                return HotkeyMatchResult(event: .hotkeyUp(at: timestamp), shouldConsume: false)
            case .keyDown:
                return HotkeyMatchResult(event: .otherKeyPressed, shouldConsume: false)
            default:
                return .ignore
            }

        case .keyCombo(let targetKeyCode, let targetModifiers):
            switch input {
            case .keyDown(let keyCode, _, let isRepeat, _):
                guard keyCode == targetKeyCode, isRepeat else { return .ignore }
                return HotkeyMatchResult(event: nil, shouldConsume: true)
            case .keyUp(let keyCode, _, let timestamp):
                guard keyCode == targetKeyCode else { return .ignore }
                return HotkeyMatchResult(event: .hotkeyUp(at: timestamp), shouldConsume: true)
            case .flagsChanged(_, let modifiers, let timestamp):
                guard !targetModifiers.isEmpty, !modifiers.isSuperset(of: targetModifiers) else { return .ignore }
                return HotkeyMatchResult(event: .hotkeyUp(at: timestamp), shouldConsume: false)
            default:
                return .ignore
            }

        case .mouseButton(let targetButton, _):
            switch input {
            case .mouseUp(let buttonNumber, _, let timestamp):
                guard buttonNumber == targetButton else { return .ignore }
                return HotkeyMatchResult(event: .hotkeyUp(at: timestamp), shouldConsume: true)
            default:
                return .ignore
            }
        }
    }
}

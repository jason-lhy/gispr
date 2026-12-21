import Foundation

public enum ModifierKind: String, Codable, Equatable, Hashable, Sendable {
    case option
    case command
    case shift
    case control
    case function

    public var modifierFlag: HotkeyModifiers {
        switch self {
        case .option: .option
        case .command: .command
        case .shift: .shift
        case .control: .control
        case .function: .function
        }
    }

    public static func from(keyCode: UInt16) -> ModifierKind? {
        switch keyCode {
        case 54, 55: .command
        case 56, 60: .shift
        case 58, 61: .option
        case 59, 62: .control
        case 63: .function
        default: nil
        }
    }
}

public struct HotkeyModifiers: OptionSet, Codable, Equatable, Hashable, Sendable {
    public let rawValue: UInt

    public init(rawValue: UInt) {
        self.rawValue = rawValue
    }

    public static let control = HotkeyModifiers(rawValue: 1 << 0)
    public static let option = HotkeyModifiers(rawValue: 1 << 1)
    public static let shift = HotkeyModifiers(rawValue: 1 << 2)
    public static let command = HotkeyModifiers(rawValue: 1 << 3)
    public static let function = HotkeyModifiers(rawValue: 1 << 4)

    public var primaryModifiers: HotkeyModifiers {
        intersection([.control, .option, .shift, .command])
    }

    public func matches(required: HotkeyModifiers) -> Bool {
        if required.contains(.function) {
            return intersection([.control, .option, .shift, .command, .function]) == required
        }
        return primaryModifiers == required
    }

    public var symbolPrefix: String {
        var result = ""
        if contains(.function) { result += "Fn " }
        if contains(.control) { result += "⌃" }
        if contains(.option) { result += "⌥" }
        if contains(.shift) { result += "⇧" }
        if contains(.command) { result += "⌘" }
        return result
    }
}

public enum HotkeyBinding: Codable, Equatable, Hashable, Sendable {
    case modifier(keyCode: UInt16, kind: ModifierKind)
    case keyCombo(keyCode: UInt16, modifiers: HotkeyModifiers)
    case mouseButton(buttonNumber: Int, modifiers: HotkeyModifiers)

    public static let rightOption = HotkeyBinding.modifier(keyCode: 61, kind: .option)
    public static let leftOption = HotkeyBinding.modifier(keyCode: 58, kind: .option)
    public static let rightCommand = HotkeyBinding.modifier(keyCode: 54, kind: .command)
    public static let fnKey = HotkeyBinding.modifier(keyCode: 63, kind: .function)
    public static let middleMouse = HotkeyBinding.mouseButton(buttonNumber: 2, modifiers: [])
    public static let mouseButton4 = HotkeyBinding.mouseButton(buttonNumber: 3, modifiers: [])
    public static let mouseButton5 = HotkeyBinding.mouseButton(buttonNumber: 4, modifiers: [])
    public static let optionSpace = HotkeyBinding.keyCombo(keyCode: 49, modifiers: [.option])
    public static let controlSpace = HotkeyBinding.keyCombo(keyCode: 49, modifiers: [.control])

    public static let presets: [HotkeyBinding] = [
        .rightOption,
        .leftOption,
        .rightCommand,
        .fnKey,
        .optionSpace,
        .controlSpace,
        .middleMouse,
        .mouseButton4,
        .mouseButton5,
    ]

    public var displayName: String {
        switch self {
        case .modifier(let keyCode, _):
            return KeyCodeNames.modifierDisplayName(for: keyCode)
        case .keyCombo(let keyCode, let modifiers):
            let keyName = KeyCodeNames.name(for: keyCode)
            return modifiers.isEmpty ? keyName : "\(modifiers.symbolPrefix)\(keyName)"
        case .mouseButton(let buttonNumber, let modifiers):
            let buttonName = KeyCodeNames.mouseButtonLabel(for: buttonNumber)
            return modifiers.isEmpty ? buttonName : "\(modifiers.symbolPrefix)\(buttonName)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .modifier(let keyCode, _):
            return KeyCodeNames.modifierShortLabel(for: keyCode)
        case .keyCombo, .mouseButton:
            return displayName
        }
    }

    public var benefitsFromEventTap: Bool {
        switch self {
        case .modifier: false
        case .keyCombo, .mouseButton: true
        }
    }

    public static func isBareFunctionKey(_ keyCode: UInt16) -> Bool {
        functionKeyCodes.contains(keyCode)
    }

    private static let functionKeyCodes: Set<UInt16> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109,
        103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
    ]

    private enum CodingKeys: String, CodingKey {
        case type
        case keyCode
        case kind
        case buttonNumber
        case modifiers
    }

    private enum BindingType: String, Codable {
        case modifier
        case keyCombo
        case mouseButton
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let legacy = try? single.decode(String.self) {
            switch legacy {
            case "rightOption": self = .rightOption
            case "leftOption": self = .leftOption
            case "rightCommand": self = .rightCommand
            case "fnKey": self = .fnKey
            default: self = .rightOption
            }
            return
        }

        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(BindingType.self, forKey: .type)
        switch type {
        case .modifier:
            let keyCode = try container.decode(UInt16.self, forKey: .keyCode)
            let kind = try container.decode(ModifierKind.self, forKey: .kind)
            self = .modifier(keyCode: keyCode, kind: kind)
        case .keyCombo:
            let keyCode = try container.decode(UInt16.self, forKey: .keyCode)
            let modifiers = try container.decode(HotkeyModifiers.self, forKey: .modifiers)
            self = .keyCombo(keyCode: keyCode, modifiers: modifiers)
        case .mouseButton:
            let buttonNumber = try container.decode(Int.self, forKey: .buttonNumber)
            let modifiers = try container.decode(HotkeyModifiers.self, forKey: .modifiers)
            self = .mouseButton(buttonNumber: buttonNumber, modifiers: modifiers)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .modifier(let keyCode, let kind):
            try container.encode(BindingType.modifier, forKey: .type)
            try container.encode(keyCode, forKey: .keyCode)
            try container.encode(kind, forKey: .kind)
        case .keyCombo(let keyCode, let modifiers):
            try container.encode(BindingType.keyCombo, forKey: .type)
            try container.encode(keyCode, forKey: .keyCode)
            try container.encode(modifiers, forKey: .modifiers)
        case .mouseButton(let buttonNumber, let modifiers):
            try container.encode(BindingType.mouseButton, forKey: .type)
            try container.encode(buttonNumber, forKey: .buttonNumber)
            try container.encode(modifiers, forKey: .modifiers)
        }
    }
}

public enum KeyCodeNames {
    public static func modifierDisplayName(for keyCode: UInt16) -> String {
        switch keyCode {
        case 61: "Right Option (⌥)"
        case 58: "Left Option (⌥)"
        case 54: "Right Command (⌘)"
        case 55: "Left Command (⌘)"
        case 60: "Right Shift (⇧)"
        case 56: "Left Shift (⇧)"
        case 62: "Right Control (⌃)"
        case 59: "Left Control (⌃)"
        case 63: "Fn / Globe"
        default: "Modifier (\(keyCode))"
        }
    }

    public static func modifierShortLabel(for keyCode: UInt16) -> String {
        switch keyCode {
        case 61: "⌥ Right Option"
        case 58: "⌥ Left Option"
        case 54: "⌘ Right Command"
        case 55: "⌘ Left Command"
        case 60: "⇧ Right Shift"
        case 56: "⇧ Left Shift"
        case 62: "⌃ Right Control"
        case 59: "⌃ Left Control"
        case 63: "Fn / Globe"
        default: "Mod(\(keyCode))"
        }
    }

    public static func mouseButtonLabel(for buttonNumber: Int) -> String {
        switch buttonNumber {
        case 0: "Left Click"
        case 1: "Right Click"
        case 2: "Middle Click"
        case 3: "Mouse Button 4 (Back)"
        case 4: "Mouse Button 5 (Forward)"
        default: "Mouse Button \(buttonNumber + 1)"
        }
    }

    public static func name(for keyCode: UInt16) -> String {
        table[keyCode] ?? "Key(\(keyCode))"
    }

    private static let table: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9",
        26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[",
        34: "I", 35: "P", 36: "Return", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";",
        42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 48: "Tab", 49: "Space",
        50: "`", 51: "Delete", 53: "Escape",
        54: "Right ⌘", 55: "Left ⌘", 56: "Left ⇧", 58: "Left ⌥",
        59: "Left ⌃", 60: "Right ⇧", 61: "Right ⌥", 62: "Right ⌃", 63: "Fn",
        64: "F17", 79: "F18", 80: "F19", 90: "F20",
        65: "Numpad .", 67: "Numpad *", 69: "Numpad +", 71: "Clear",
        75: "Numpad /", 76: "Numpad Enter", 78: "Numpad -", 81: "Numpad =",
        82: "Numpad 0", 83: "Numpad 1", 84: "Numpad 2", 85: "Numpad 3",
        86: "Numpad 4", 87: "Numpad 5", 88: "Numpad 6", 89: "Numpad 7",
        91: "Numpad 8", 92: "Numpad 9",
        96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9",
        103: "F11", 105: "F13", 106: "F16", 107: "F14", 109: "F10",
        111: "F12", 113: "F15", 114: "Insert", 115: "Home", 116: "Page Up",
        117: "Forward Delete", 118: "F4", 119: "End",
        120: "F2", 121: "Page Down", 122: "F1",
        123: "←", 124: "→", 125: "↓", 126: "↑",
    ]
}

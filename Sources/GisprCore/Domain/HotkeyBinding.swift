import Foundation

public enum HotkeyBinding: String, CaseIterable, Codable, Sendable, Identifiable {
    case rightOption
    case leftOption
    case rightCommand
    case fnKey

    public var id: String { rawValue }

    public var keyCode: UInt16 {
        switch self {
        case .rightOption: 61
        case .leftOption: 58
        case .rightCommand: 54
        case .fnKey: 63
        }
    }

    public var displayName: String {
        switch self {
        case .rightOption: "Right Option (⌥)"
        case .leftOption: "Left Option (⌥)"
        case .rightCommand: "Right Command (⌘)"
        case .fnKey: "Fn / Globe"
        }
    }

    public var shortLabel: String {
        switch self {
        case .rightOption: "⌥ Right Option"
        case .leftOption: "⌥ Left Option"
        case .rightCommand: "⌘ Right Command"
        case .fnKey: "Fn / Globe"
        }
    }
}

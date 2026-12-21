import Foundation

public enum HotkeyEvent: Equatable, Sendable {
    case hotkeyDown(at: TimeInterval)
    case hotkeyUp(at: TimeInterval)
    case otherKeyPressed
    case escapePressed
}

public enum HotkeyAction: Equatable, Sendable {
    case none
    case startRecording(RecordingMode)
    case stopAndTranscribe
    case cancelRecording
}

public struct HotkeyStateMachine: Sendable {
    public let minimumHoldDuration: TimeInterval
    public let doubleTapWindow: TimeInterval

    private enum Phase: Equatable, Sendable {
        case idle
        case pushToTalk(startedAt: TimeInterval)
        case handsFree
        case ignoringUntilRelease
    }

    private var phase: Phase = .idle
    private var lastShortTapUpAt: TimeInterval?

    public init(
        minimumHoldDuration: TimeInterval = 0.25,
        doubleTapWindow: TimeInterval = 0.35
    ) {
        self.minimumHoldDuration = minimumHoldDuration
        self.doubleTapWindow = doubleTapWindow
    }

    public mutating func handle(_ event: HotkeyEvent) -> HotkeyAction {
        switch (phase, event) {
        case (.idle, .hotkeyDown(let now)):
            if let lastUp = lastShortTapUpAt, now - lastUp <= doubleTapWindow {
                lastShortTapUpAt = nil
                phase = .handsFree
                return .startRecording(.handsFree)
            }
            phase = .pushToTalk(startedAt: now)
            return .startRecording(.pushToTalk)

        case (.pushToTalk, .otherKeyPressed):
            lastShortTapUpAt = nil
            phase = .ignoringUntilRelease
            return .cancelRecording

        case (.pushToTalk(let startedAt), .hotkeyUp(let now)):
            phase = .idle
            if now - startedAt < minimumHoldDuration {
                lastShortTapUpAt = now
                return .cancelRecording
            }
            lastShortTapUpAt = nil
            return .stopAndTranscribe

        case (.pushToTalk, .escapePressed):
            lastShortTapUpAt = nil
            phase = .ignoringUntilRelease
            return .cancelRecording

        case (.handsFree, .hotkeyDown):
            lastShortTapUpAt = nil
            phase = .ignoringUntilRelease
            return .stopAndTranscribe

        case (.handsFree, .escapePressed):
            lastShortTapUpAt = nil
            phase = .idle
            return .cancelRecording

        case (.ignoringUntilRelease, .hotkeyUp):
            phase = .idle
            return .none

        default:
            return .none
        }
    }

    public mutating func enterHandsFreeFromUI() {
        lastShortTapUpAt = nil
        phase = .handsFree
    }

    public mutating func reset() {
        lastShortTapUpAt = nil
        phase = .idle
    }
}

import Testing
@testable import GisprCore

struct HotkeyStateMachineTests {
    @Test func holdAndReleaseTriggersPushToTalk() {
        var machine = HotkeyStateMachine(minimumHoldDuration: 0.25, doubleTapWindow: 0.35)

        #expect(machine.handle(.hotkeyDown(at: 1.0)) == .startRecording(.pushToTalk))
        #expect(machine.handle(.hotkeyUp(at: 1.6)) == .stopAndTranscribe)
    }

    @Test func singleShortTapCancelsRecording() {
        var machine = HotkeyStateMachine(minimumHoldDuration: 0.25, doubleTapWindow: 0.35)

        #expect(machine.handle(.hotkeyDown(at: 1.0)) == .startRecording(.pushToTalk))
        #expect(machine.handle(.hotkeyUp(at: 1.1)) == .cancelRecording)
    }

    @Test func doubleTapEntersAndStopsHandsFreeMode() {
        var machine = HotkeyStateMachine(minimumHoldDuration: 0.25, doubleTapWindow: 0.35)

        #expect(machine.handle(.hotkeyDown(at: 1.0)) == .startRecording(.pushToTalk))
        #expect(machine.handle(.hotkeyUp(at: 1.1)) == .cancelRecording)
        #expect(machine.handle(.hotkeyDown(at: 1.3)) == .startRecording(.handsFree))
        #expect(machine.handle(.hotkeyUp(at: 1.4)) == .none)
        #expect(machine.handle(.hotkeyDown(at: 4.0)) == .stopAndTranscribe)
        #expect(machine.handle(.hotkeyUp(at: 4.1)) == .none)
        #expect(machine.handle(.hotkeyDown(at: 5.0)) == .startRecording(.pushToTalk))
    }

    @Test func modifierChordCancelsAndIgnoresUntilRelease() {
        var machine = HotkeyStateMachine()

        #expect(machine.handle(.hotkeyDown(at: 1.0)) == .startRecording(.pushToTalk))
        #expect(machine.handle(.otherKeyPressed) == .cancelRecording)
        #expect(machine.handle(.otherKeyPressed) == .none)
        #expect(machine.handle(.hotkeyUp(at: 2.0)) == .none)
        #expect(machine.handle(.hotkeyDown(at: 3.0)) == .startRecording(.pushToTalk))
    }

    @Test func escapeCancelsPushToTalkAndHandsFree() {
        var machine = HotkeyStateMachine()

        #expect(machine.handle(.hotkeyDown(at: 1.0)) == .startRecording(.pushToTalk))
        #expect(machine.handle(.escapePressed) == .cancelRecording)
        #expect(machine.handle(.hotkeyUp(at: 1.5)) == .none)

        machine.enterHandsFreeFromUI()
        #expect(machine.handle(.escapePressed) == .cancelRecording)
        #expect(machine.handle(.hotkeyDown(at: 2.0)) == .startRecording(.pushToTalk))
    }
}

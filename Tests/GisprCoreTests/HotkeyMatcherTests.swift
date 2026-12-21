import Testing
@testable import GisprCore

struct HotkeyMatcherTests {
    @Test func modifierBindingTriggersAndCancelsOnChord() {
        var matcher = HotkeyMatcher(binding: .rightOption)

        #expect(matcher.process(.flagsChanged(keyCode: 58, modifiers: [.option], at: 0.5)) == .ignore)
        #expect(matcher.process(.flagsChanged(keyCode: 61, modifiers: [.option], at: 1.0)) == HotkeyMatchResult(event: .hotkeyDown(at: 1.0), shouldConsume: false))
        #expect(matcher.process(.keyDown(keyCode: 123, modifiers: [.option], isRepeat: false, at: 1.1)) == HotkeyMatchResult(event: .otherKeyPressed, shouldConsume: false))
        #expect(matcher.process(.flagsChanged(keyCode: 61, modifiers: [], at: 1.2)) == HotkeyMatchResult(event: .hotkeyUp(at: 1.2), shouldConsume: false))
    }

    @Test func keyComboTriggersConsumesIgnoresRepeatAndStopsOnKeyUpOrModifierRelease() {
        var matcher = HotkeyMatcher(binding: .optionSpace)

        #expect(matcher.process(.keyDown(keyCode: 49, modifiers: [], isRepeat: false, at: 0.5)) == .ignore)
        #expect(matcher.process(.keyDown(keyCode: 49, modifiers: [.option], isRepeat: false, at: 1.0)) == HotkeyMatchResult(event: .hotkeyDown(at: 1.0), shouldConsume: true))
        #expect(matcher.process(.keyDown(keyCode: 49, modifiers: [.option], isRepeat: true, at: 1.2)) == HotkeyMatchResult(event: nil, shouldConsume: true))
        #expect(matcher.process(.keyUp(keyCode: 49, modifiers: [.option], at: 1.8)) == HotkeyMatchResult(event: .hotkeyUp(at: 1.8), shouldConsume: true))

        #expect(matcher.process(.keyDown(keyCode: 49, modifiers: [.option], isRepeat: false, at: 2.0)) == HotkeyMatchResult(event: .hotkeyDown(at: 2.0), shouldConsume: true))
        #expect(matcher.process(.flagsChanged(keyCode: 61, modifiers: [], at: 2.5)) == HotkeyMatchResult(event: .hotkeyUp(at: 2.5), shouldConsume: false))
    }

    @Test func bareFunctionKeyMatchesEvenWhenSystemSetsFunctionFlag() {
        var matcher = HotkeyMatcher(binding: .keyCombo(keyCode: 96, modifiers: []))

        #expect(matcher.process(.keyDown(keyCode: 96, modifiers: [.function], isRepeat: false, at: 1.0)) == HotkeyMatchResult(event: .hotkeyDown(at: 1.0), shouldConsume: true))
        #expect(matcher.process(.keyUp(keyCode: 96, modifiers: [.function], at: 1.6)) == HotkeyMatchResult(event: .hotkeyUp(at: 1.6), shouldConsume: true))
        #expect(HotkeyBinding.isBareFunctionKey(96))
        #expect(!HotkeyBinding.isBareFunctionKey(49))
    }

    @Test func mouseSideButtonTriggersConsumesAndReleases() {
        var matcher = HotkeyMatcher(binding: .mouseButton4)

        #expect(matcher.process(.mouseDown(buttonNumber: 4, modifiers: [], at: 0.5)) == .ignore)
        #expect(matcher.process(.mouseDown(buttonNumber: 3, modifiers: [], at: 1.0)) == HotkeyMatchResult(event: .hotkeyDown(at: 1.0), shouldConsume: true))
        #expect(matcher.process(.mouseUp(buttonNumber: 3, modifiers: [], at: 1.7)) == HotkeyMatchResult(event: .hotkeyUp(at: 1.7), shouldConsume: true))
        #expect(matcher.bindings.first?.displayName == "Mouse Button 4 (Back)")
    }

    @Test func modifierMouseButtonRequiresExactModifiers() {
        let binding = HotkeyBinding.mouseButton(buttonNumber: 1, modifiers: [.option])
        var matcher = HotkeyMatcher(binding: binding)

        #expect(matcher.process(.mouseDown(buttonNumber: 1, modifiers: [], at: 0.5)) == .ignore)
        #expect(matcher.process(.mouseDown(buttonNumber: 1, modifiers: [.option, .shift], at: 0.6)) == .ignore)
        #expect(matcher.process(.mouseDown(buttonNumber: 1, modifiers: [.option], at: 1.0)) == HotkeyMatchResult(event: .hotkeyDown(at: 1.0), shouldConsume: true))
        #expect(matcher.process(.mouseUp(buttonNumber: 1, modifiers: [.option], at: 1.4)) == HotkeyMatchResult(event: .hotkeyUp(at: 1.4), shouldConsume: true))
        #expect(binding.displayName == "⌥Right Click")
    }

    @Test func escapeEmitsEscapePressedWithoutConsuming() {
        var matcher = HotkeyMatcher(binding: .mouseButton5)
        #expect(matcher.process(.keyDown(keyCode: 53, modifiers: [], isRepeat: false, at: 1.0)) == HotkeyMatchResult(event: .escapePressed, shouldConsume: false))
    }

    @Test func multipleBindingsTriggerIndependentlyAndTrackActiveBinding() {
        var matcher = HotkeyMatcher(bindings: [.rightOption, .mouseButton4])

        #expect(matcher.process(.flagsChanged(keyCode: 61, modifiers: [.option], at: 1.0)) == HotkeyMatchResult(event: .hotkeyDown(at: 1.0), shouldConsume: false))
        #expect(matcher.process(.mouseDown(buttonNumber: 3, modifiers: [.option], at: 1.2)) == .ignore)
        #expect(matcher.process(.flagsChanged(keyCode: 61, modifiers: [], at: 1.5)) == HotkeyMatchResult(event: .hotkeyUp(at: 1.5), shouldConsume: false))

        #expect(matcher.process(.mouseDown(buttonNumber: 3, modifiers: [], at: 2.0)) == HotkeyMatchResult(event: .hotkeyDown(at: 2.0), shouldConsume: true))
        #expect(matcher.process(.flagsChanged(keyCode: 61, modifiers: [.option], at: 2.2)) == .ignore)
        #expect(matcher.process(.mouseUp(buttonNumber: 3, modifiers: [], at: 2.6)) == HotkeyMatchResult(event: .hotkeyUp(at: 2.6), shouldConsume: true))
    }
}

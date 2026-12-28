import Testing
@testable import DictationCore

@Suite struct HotkeyChoiceTests {
    @Test func keyCodesAreDistinct() {
        let codes = HotkeyChoice.allCases.map(\.keyCode)
        #expect(Set(codes).count == codes.count)
    }

    @Test func rightOptionKeepsTheOriginalKeyCode() {
        #expect(HotkeyChoice.rightOption.keyCode == 61)
    }

    @Test func rawValuesRoundTrip() {
        for choice in HotkeyChoice.allCases { #expect(HotkeyChoice(rawValue: choice.rawValue) == choice) }
        for mode in HotkeyMode.allCases { #expect(HotkeyMode(rawValue: mode.rawValue) == mode) }
    }
}

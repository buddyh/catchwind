import Testing
@testable import DictationCore

@Suite struct InsertionPolicyTests {
    let field = FocusSnapshot(processID: 10, elementID: 5, isSecureField: false)

    @Test func sameFieldPastes() {
        #expect(InsertionPolicy.decide(atKeyDown: field, now: field, secureInputActive: false) == .paste)
    }

    @Test func passwordFieldRefuses() {
        let secure = FocusSnapshot(processID: 10, elementID: 5, isSecureField: true)
        if case .refuse = InsertionPolicy.decide(atKeyDown: secure, now: secure, secureInputActive: false) {} else {
            Issue.record("expected refuse")
        }
        if case .refuse = InsertionPolicy.decide(atKeyDown: field, now: field, secureInputActive: true) {} else {
            Issue.record("expected refuse when secure input is on")
        }
    }

    @Test func appSwitchFallsBackToClipboard() {
        let other = FocusSnapshot(processID: 11, elementID: 5, isSecureField: false)
        if case .clipboardOnly = InsertionPolicy.decide(atKeyDown: field, now: other, secureInputActive: false) {} else {
            Issue.record("expected clipboardOnly")
        }
    }

    @Test func focusMoveFallsBackToClipboard() {
        let moved = FocusSnapshot(processID: 10, elementID: 6, isSecureField: false)
        if case .clipboardOnly = InsertionPolicy.decide(atKeyDown: field, now: moved, secureInputActive: false) {} else {
            Issue.record("expected clipboardOnly")
        }
    }

    @Test func unknownElementInSameAppPastes() {
        // Some apps (Electron, terminals) expose no focused element. Same app is enough.
        let a = FocusSnapshot(processID: 10, elementID: nil, isSecureField: false)
        #expect(InsertionPolicy.decide(atKeyDown: a, now: a, secureInputActive: false) == .paste)
    }

    @Test func aKnownTargetThatDisappearsIsNotTheSameAsAnUnknownOne() {
        let terminal = FocusSnapshot(processID: 10, elementID: nil, isSecureField: false, windowID: 5)
        var other = terminal
        other.windowID = 6
        var lost = field
        lost.elementID = nil
        for (source, target) in [(terminal, other), (field, lost), (lost, field), (terminal, lost)] {
            let decision = InsertionPolicy.decide(atKeyDown: source, now: target, secureInputActive: false)
            if case .clipboardOnly = decision {} else { Issue.record("expected a manual paste") }
        }
        #expect(InsertionPolicy.decide(atKeyDown: terminal, now: terminal, secureInputActive: false) == .paste)
    }

    @Test func interruptedDictationIsNeverPasted() {
        // The lock screen turns secure input on. The text still isn't lost.
        for secure in [false, true] {
            if case .clipboardOnly = InsertionPolicy.decide(atKeyDown: field, now: field, secureInputActive: secure, interrupted: true) {} else {
                Issue.record("expected clipboardOnly")
            }
        }
        let password = FocusSnapshot(processID: 10, elementID: 5, isSecureField: true)
        if case .refuse = InsertionPolicy.decide(atKeyDown: password, now: field, secureInputActive: false, interrupted: true) {} else {
            Issue.record("expected refuse")
        }
    }

    @Test func clipboardRestoreOnlyWhenUnchanged() {
        #expect(ClipboardRestorePolicy.shouldRestore(changeCountAfterOurWrite: 7, currentChangeCount: 7))
        #expect(!ClipboardRestorePolicy.shouldRestore(changeCountAfterOurWrite: 7, currentChangeCount: 8))
    }
}

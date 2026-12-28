import Testing
@testable import DictationCore

@Suite struct DictationStateMachineTests {
    @Test func happyPath() {
        var m = DictationStateMachine()
        #expect(m.handle(.hotkeyDown) == .startRecording(session: 1))
        #expect(m.handle(.hotkeyUp(heldFor: 1.0)) == .stopRecordingAndTranscribe(session: 1))
        #expect(m.handle(.transcriptReady(session: 1, text: " hello ")) == .insert(session: 1, text: "hello"))
        #expect(m.handle(.insertionFinished(session: 1)) == .none)
        #expect(m.state == .idle)
    }

    @Test func shortTapIsDiscarded() {
        var m = DictationStateMachine()
        m.handle(.hotkeyDown)
        #expect(m.handle(.hotkeyUp(heldFor: 0.1)) == .discardRecording(session: 1))
        #expect(m.state == .idle)
    }

    @Test func cancelWhileRecording() {
        var m = DictationStateMachine()
        m.handle(.hotkeyDown)
        #expect(m.handle(.cancel) == .discardRecording(session: 1))
        #expect(m.state == .idle)
    }

    @Test func staleResultAfterCancelIsIgnored() {
        var m = DictationStateMachine()
        m.handle(.hotkeyDown)
        m.handle(.hotkeyUp(heldFor: 1))
        m.handle(.cancel)
        m.handle(.hotkeyDown) // session 2
        #expect(m.handle(.transcriptReady(session: 1, text: "old")) == .none)
        #expect(m.state == .recording(session: 2))
    }

    @Test func keyDownWhileBusyIsIgnored() {
        var m = DictationStateMachine()
        m.handle(.hotkeyDown)
        m.handle(.hotkeyUp(heldFor: 1))
        #expect(m.handle(.hotkeyDown) == .none)
        #expect(m.state == .transcribing(session: 1))
    }

    @Test func emptyTranscriptReturnsToIdle() {
        var m = DictationStateMachine()
        m.handle(.hotkeyDown)
        m.handle(.hotkeyUp(heldFor: 1))
        #expect(m.handle(.transcriptReady(session: 1, text: "  \n")) == .none)
        #expect(m.state == .idle)
    }

    @Test func failureShowsError() {
        var m = DictationStateMachine()
        m.handle(.hotkeyDown)
        m.handle(.hotkeyUp(heldFor: 1))
        #expect(m.handle(.transcriptionFailed(session: 1)) == .showError("Transcription failed"))
        #expect(m.state == .idle)
    }
}

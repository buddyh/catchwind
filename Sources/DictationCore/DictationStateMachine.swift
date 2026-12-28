import Foundation

/// The single serialized dictation flow: idle -> recording -> transcribing -> inserting -> idle.
///
/// Every recording gets a new session ID. Results that arrive for an older
/// session (after a cancel, or after a new recording started) are discarded,
/// so a slow transcription can never paste into a later dictation.
public struct DictationStateMachine: Sendable {
    public enum State: Equatable, Sendable {
        case idle
        case recording(session: UInt64)
        case transcribing(session: UInt64)
        case inserting(session: UInt64)
    }

    public enum Event: Equatable, Sendable {
        case hotkeyDown
        case hotkeyUp(heldFor: TimeInterval)
        case cancel
        case transcriptReady(session: UInt64, text: String)
        case transcriptionFailed(session: UInt64)
        case insertionFinished(session: UInt64)
    }

    public enum Effect: Equatable, Sendable {
        case startRecording(session: UInt64)
        case stopRecordingAndTranscribe(session: UInt64)
        case discardRecording(session: UInt64)
        case insert(session: UInt64, text: String)
        case showError(String)
        case none
    }

    /// Holds shorter than this are treated as accidental taps.
    public static let minimumHold: TimeInterval = 0.25

    public private(set) var state: State = .idle
    private var nextSession: UInt64 = 1

    public init() {}

    @discardableResult
    public mutating func handle(_ event: Event) -> Effect {
        switch (state, event) {
        case (.idle, .hotkeyDown):
            let session = nextSession
            nextSession += 1
            state = .recording(session: session)
            return .startRecording(session: session)

        case let (.recording(session), .hotkeyUp(heldFor)):
            if heldFor < Self.minimumHold {
                state = .idle
                return .discardRecording(session: session)
            }
            state = .transcribing(session: session)
            return .stopRecordingAndTranscribe(session: session)

        case let (.recording(session), .cancel):
            state = .idle
            return .discardRecording(session: session)

        case (.transcribing, .cancel):
            // The engine keeps running, but its result will not match any state.
            state = .idle
            return .none

        case let (.transcribing(current), .transcriptReady(session, text)) where current == session:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                state = .idle
                return .none
            }
            state = .inserting(session: session)
            return .insert(session: session, text: trimmed)

        case let (.transcribing(current), .transcriptionFailed(session)) where current == session:
            state = .idle
            return .showError("Transcription failed")

        case let (.inserting(current), .insertionFinished(session)) where current == session:
            state = .idle
            return .none

        default:
            // Stale results, repeated key events and other out-of-order input are ignored.
            return .none
        }
    }
}

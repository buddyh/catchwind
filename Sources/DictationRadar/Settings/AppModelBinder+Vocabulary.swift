import AppKit
import DictationCore

extension AppModelBinder {
    func bindVocabulary() {
        let file = ModelLocator.vocabularyFile
        model.addWord = { [weak self] word, heard in
            defer { self?.updateVocabulary() }
            do {
                try file.add(word, heard: heard)
                return nil
            } catch {
                return error.localizedDescription
            }
        }
        model.removeWord = { [weak self] word in self?.changeVocabulary { try file.remove(word) } }
        model.copyAgentInstructions = {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(Self.agentInstructions(executable: Bundle.main.executablePath ?? "DictationRadar"), forType: .string)
        }
        model.openVocabularyFile = { [weak self] in
            self?.changeVocabulary {
                try file.createIfMissing()
                NSWorkspace.shared.open(file.url)
            }
        }
    }

    /// Enough for any agent that can run commands, with the path of this copy of the app.
    static func agentInstructions(executable: String) -> String {
        let command = "'" + executable.replacingOccurrences(of: "'", with: "'\\''") + "' vocab"
        return """
        You can edit the vocabulary of Catchwind, my dictation app. Use it when I say dictation gets a word wrong, \
        or ask you to add, change or remove a dictation word. Remember this for later sessions if you can.

        \(command) list
        \(command) add LiveTab "live tab" lifetab    (the correct word first, then what dictation writes instead)
        \(command) remove LiveTab
        \(command) test "open live tab"    (shows how a dictation would be corrected)

        Always include "vocab". Without it, a second copy of the app starts.
        Every match in my dictation is replaced, so don't add an everyday word as a wrong form. \
        Changes apply to the next dictation. Tell me what you changed.
        """
    }

    func updateVocabulary() {
        let vocabulary = controller.vocabulary.current()
        if model.vocabulary != vocabulary { model.vocabulary = vocabulary }
        if model.vocabularyFailure != controller.vocabulary.failure { model.vocabularyFailure = controller.vocabulary.failure }
    }

    private func changeVocabulary(_ change: () throws -> Void) {
        do {
            try change()
            updateVocabulary()
        } catch {
            model.vocabularyFailure = error.localizedDescription
        }
    }
}

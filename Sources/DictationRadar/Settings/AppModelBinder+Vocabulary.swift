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
        model.openVocabularyFile = { [weak self] in
            self?.changeVocabulary {
                try file.createIfMissing()
                NSWorkspace.shared.open(file.url)
            }
        }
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

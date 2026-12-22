import DictationCore
import SwiftUI

/// The user's own words and what the model writes instead of them.
struct VocabularyPane: View {
    let model: AppModel

    @State private var sample: String

    /// `sample` fills the try-out field, for snapshot renders.
    init(model: AppModel, sample: String = "") {
        self.model = model
        _sample = State(initialValue: sample)
    }

    var body: some View {
        Form {
            if let failure = model.vocabularyFailure {
                Section { warning(failure) }
            }
            if !model.vocabulary.problems.isEmpty {
                Section {
                    ForEach(model.vocabulary.problems) { warning($0.description) }
                } header: {
                    Text("Lines the app can't use")
                }
            }

            Section {
                AddWordFields(model: model)
            } header: {
                Text("Add a word")
            } footer: {
                FormFooter("The app replaces whole words after each dictation, in any case.")
            }

            Section {
                if model.vocabulary.entries.isEmpty {
                    Text("Names, products and terms you add show here.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.vocabulary.wordsWithForms) { entry in
                    WordRow(entry: entry) { model.removeWord(entry.word) }
                }
            } header: {
                Text("Your words")
            }

            Section {
                TextField("Text", text: $sample, prompt: Text("Type what the app wrote"))
                if !sample.isEmpty {
                    LabeledContent("Result") {
                        Text(model.vocabulary.corrected(sample)).textSelection(.enabled)
                    }
                }
            } header: {
                Text("Try it")
            }

            Section {
                LabeledContent {
                    Button("Open File") { model.openVocabularyFile() }
                } label: {
                    Text("Vocabulary file")
                    Text("Plain text on this Mac, so you or a coding agent can edit it. Changes apply to the next dictation.")
                }
            }
        }
        .settingsForm()
    }

    private func warning(_ text: String) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }
}

/// The correct spelling and, optionally, the misheard forms.
private struct AddWordFields: View {
    let model: AppModel
    var done: () -> Void = {}

    @State private var word = ""
    @State private var heard = ""
    @State private var problem: String?

    var body: some View {
        TextField("Correct spelling", text: $word, prompt: Text("LiveTab"))
        TextField("The app writes", text: $heard, prompt: Text("live tab, lifetab"))
            .onSubmit(add)
        HStack {
            if let problem {
                Text(problem)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Add", action: add)
                .disabled(word.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func add() {
        problem = model.addWord(word, heard.components(separatedBy: ","))
        guard problem == nil else { return }
        word = ""
        heard = ""
        done()
    }
}

private struct WordRow: View {
    let entry: Vocabulary.Entry
    let remove: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(entry.word)
                .fontWeight(.medium)
                .frame(width: 150, alignment: .leading)
            Text(entry.heard.isEmpty ? "Capitals only" : entry.heard.joined(separator: ", "))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: remove) { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Remove \(entry.word)")
                .accessibilityLabel("Remove \(entry.word)")
        }
    }
}

/// Opened from a transcript in History, which stays visible to copy from.
struct FixWordSheet: View {
    let model: AppModel
    let transcript: String

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    ScrollView {
                        Text(transcript)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 120)
                } header: {
                    Text("Transcript")
                }
                Section {
                    AddWordFields(model: model) { dismiss() }
                } header: {
                    Text("Fix a word")
                } footer: {
                    FormFooter("This applies to new dictations. The saved transcript stays as it is.")
                }
            }
            .settingsForm()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)
        }
        .frame(width: 460, height: 420)
    }
}

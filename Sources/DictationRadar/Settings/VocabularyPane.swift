import DictationCore
import SwiftUI

/// The user's own words and what the model writes instead of them.
struct VocabularyPane: View {
    let model: AppModel

    @State private var copied = false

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
                VStack(alignment: .leading, spacing: 4) {
                    Text("Teach Catchwind a word")
                    Text("When it gets a name or term wrong, add it here. It is corrected in everything you dictate after that.")
                        .font(.callout)
                        .fontWeight(.regular)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section {
                if model.vocabulary.entries.isEmpty {
                    Text("No words yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.vocabulary.wordsWithForms) { entry in
                    WordRow(entry: entry) { model.removeWord(entry.word) }
                }
            } header: {
                Text("Your words")
            }

            Section {
                LabeledContent {
                    Button(copied ? "Copied" : "Copy Instructions", action: copyInstructions)
                } label: {
                    Text("Paste the instructions to your agent once")
                    Text("Then say things like “Add QuickTime to my dictation words” or “Dictation keeps writing Priya wrong”.")
                }
                LabeledContent {
                    Button("Open File") { model.openVocabularyFile() }
                } label: {
                    Text("Edit the list as text")
                }
            } header: {
                Text("Let a coding agent do it")
            }
        }
        .settingsForm()
    }

    private func copyInstructions() {
        model.copyAgentInstructions()
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            copied = false
        }
    }

    private func warning(_ text: String) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }
}

/// What the app writes, and what it should write.
private struct AddWordFields: View {
    let model: AppModel
    var done: () -> Void = {}

    @State private var word = ""
    @State private var heard = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 10) {
                field("When it writes", text: $heard, example: "quick time")
                Image(systemName: "arrow.right")
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 5)
                    .accessibilityHidden(true)
                field("Change it to", text: $word, example: "QuickTime")
                Button("Add", action: add)
                    .disabled(isBlank(word) || isBlank(heard))
            }
            if let problem {
                Text(problem)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }

    private func field(_ title: String, text: Binding<String>, example: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(title, text: text, prompt: Text(example))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                .onSubmit { if !isBlank(word), !isBlank(heard) { add() } }
        }
    }

    private func isBlank(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }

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
            // A word with no forms only has its capitals corrected.
            Text(entry.heard.isEmpty ? entry.word.lowercased() : entry.heard.joined(separator: ", "))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "arrow.right")
                .foregroundStyle(.tertiary)
                .accessibilityLabel("becomes")
            Text(entry.word)
                .fontWeight(.medium)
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
        .frame(width: 480, height: 400)
    }
}

import AppKit
import DictationCore
import SwiftUI
import UniformTypeIdentifiers

extension AppModel {
    /// Shared by Today and the menu bar. The app reads only the selected recording.
    func chooseRecording() {
        guard fileTranscript == nil, fixing == nil, comparison == nil else { return }
        guard models.contains(where: { $0.status == .active }) else {
            fileProblem = "Choose a model in Models first. You can transcribe a file without microphone or Accessibility access."
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = MediaTranscriber.types
        panel.prompt = "Transcribe"
        panel.message = "Choose audio or video. The transcript stays on this Mac and out of History."
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { transcribeFile(url) }
    }
}

/// Files stay separate from the active text field and clipboard until the user chooses Copy.
struct FileTranscriptSheet: View {
    @Bindable var job: FileTranscript
    let close: () -> Void
    @State private var message: String?
    @State private var confirmDiscard = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(job.url.lastPathComponent)
                        .font(.words(24)).lineLimit(1).truncationMode(.middle)
                        .accessibilityAddTraits(.isHeader)
                    Text("\(job.modelName) · \(job.detectsLanguage ? "Auto-detect" : DictationLanguage.name(job.language))")
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if job.running {
                    if let duration = job.duration {
                        ProgressView(value: min(1, job.elapsed / duration))
                            .frame(width: 100).accessibilityLabel("File transcription")
                    } else {
                        ProgressView().controlSize(.small).accessibilityLabel("Reading audio")
                    }
                }
                Text(FileTranscript.time(job.elapsed)).monospacedDigit()
                    .accessibilityLabel("Transcribed through \(FileTranscript.time(job.elapsed))")
            }
            if !job.paragraphs.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(job.paragraphs.indices, id: \.self) { index in
                            let item = job.paragraphs[index]
                            VStack(alignment: .leading, spacing: 4) {
                                if job.showTimes {
                                    Text(FileTranscript.time(item.start))
                                        .font(.callout.monospacedDigit()).foregroundStyle(Color.wind)
                                }
                                if job.running {
                                    Text(item.text).textSelection(.enabled)
                                } else {
                                    TextField("Transcript", text: Binding(
                                        get: { job.paragraphs[index].text },
                                        set: { job.correct($0, at: index); message = nil }
                                    ), axis: .vertical)
                                    .textFieldStyle(.plain)
                                    .accessibilityLabel("Transcript at \(FileTranscript.time(item.start))")
                                }
                            }
                        }
                    }
                    .font(.words(17)).lineSpacing(4)
                    .padding(16)
                }
                .background(Color.wind.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            } else {
                VStack(spacing: 12) {
                    WindlineView(mode: job.running ? .settling : .still, levels: nil)
                        .frame(height: 62)
                    if job.running { Text("Transcribing on this Mac…") }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Text(message ?? status)
                .foregroundStyle(.secondary).font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if job.paragraphs.count > 1 || (job.paragraphs.first?.start ?? 0) >= 1 {
                    Toggle("Time marks", isOn: $job.showTimes)
                        .help("Approximate start of each audio section.")
                        .onChange(of: job.showTimes) { message = nil }
                }
                Spacer()
                if job.running {
                    Button(job.state == .stopping ? "Stopping…" : "Stop") { job.stop() }
                        .disabled(job.state == .stopping).keyboardShortcut(.cancelAction)
                } else {
                    if !job.paragraphs.isEmpty {
                        Group {
                            Button("Save Text…", action: save)
                                .keyboardShortcut("s", modifiers: .command)
                            Button("Copy", action: copy)
                        }
                        .disabled(job.text.isEmpty)
                    }
                    Button("Done") {
                        if job.hasUnsavedEdits { confirmDiscard = true } else { close() }
                    }
                    .keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(24)
        .frame(width: 570, height: 394)
        .background(Color.paper)
        .tint(.wind)
        .interactiveDismissDisabled(job.running || job.hasUnsavedEdits)
        .confirmationDialog("Close without saving your edits?", isPresented: $confirmDiscard) {
            Button("Discard Edits", role: .destructive, action: close)
            Button("Keep Editing", role: .cancel) {}
        }
        .onDisappear { job.stop() }
    }

    private var status: String {
        switch job.state {
        case .running: "You can still dictate. File transcripts stay out of History."
        case .stopping: "Stopping after the current section…"
        case .stopped: job.paragraphs.isEmpty ? "Stopped." : "Stopped early. Copy or save the partial transcript before closing."
        case .complete: "Click the text to edit. Copy or save before closing. This stays out of History."
        case .failed(let reason): job.paragraphs.isEmpty ? reason : "\(reason) Only part of the file was transcribed."
        }
    }

    private func copy() {
        let board = NSPasteboard.general
        board.clearContents()
        if board.setString(job.text, forType: .string) {
            job.markDelivered()
            message = "Copied the transcript."
        } else {
            message = "Couldn't copy. Try Save Text."
        }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = job.url.deletingPathExtension().lastPathComponent + ".txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try job.save(to: url)
            message = "Saved \(url.lastPathComponent)."
        } catch {
            message = "Couldn't save. Choose a writable folder and a .txt filename."
        }
    }
}

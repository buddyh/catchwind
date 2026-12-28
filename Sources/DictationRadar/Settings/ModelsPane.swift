import SwiftUI

struct ModelsPane: View {
    let model: AppModel
    @State private var pendingDelete: AppModel.ModelRow?

    /// Keep the active model and new imports next to Compare, even in a short window.
    private var rows: [AppModel.ModelRow] {
        let current = model.models.filter { $0.status == .active || $0.status == .activeNotLoaded }
        let others = model.models.filter { $0.status != .active && $0.status != .activeNotLoaded }
        let local = others.reversed().filter(\.isLocal)
        let catalog = others.filter { !$0.isLocal }
        return current + local + catalog.filter { $0.status == .installed } + catalog.filter { $0.status != .installed }
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Text(model.activeModelName == nil
                         ? "Choose a model to start dictating. Once downloaded, it works offline."
                         : "Compare benchmark scores and switch to a model that runs on this Mac.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("Open Leaderboard") { model.pane = .radar }
                }
                if let message = model.modelAvailabilityMessage {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(message).fixedSize(horizontal: false, vertical: true)
                        if let active = rows.first(where: { $0.status == .active }) {
                            Button("Keep \(active.displayName)") { model.selectModel(active.id, false) }
                                .disabled(!model.canSwitchFromLeaderboard)
                        }
                    }
                }
                ModelSwitchProblem(model: model)
                if model.importInProgress || !model.canChangeModel {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(model.importInProgress ? "Checking the file and transcribing a test clip on this Mac…" :
                             model.comparing ? "Testing both models on this Mac…" : model.preparationMessage ?? "Preparing your model…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                } else if let note = model.importNote {
                    Label(note, systemImage: model.importFailed ? "exclamationmark.triangle" : "checkmark.circle")
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(model.importFailed ? .orange : Color.wind)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                ForEach(rows) { row in
                    ModelRowView(row: row, enabled: model.canSwitchFromLeaderboard,
                                 hasActive: model.activeModelName != nil,
                                 compare: model.models.contains(where: { $0.status == .active }) ? { model.compareModel(row.id) } : nil,
                                 use: { model.selectModel(row.id, row.status == .notInstalled) },
                                 download: { model.downloadModel(row.id) },
                                 locate: model.chooseModelFile,
                                 delete: { pendingDelete = row })
                }
            } header: {
                Text("Speech models")
            } footer: {
                FormFooter("WER is the word error rate on Open ASR’s English tests. Lower is better.")
            }

            Section {
                HStack(spacing: 14) {
                    Text("Import a trusted GGUF speech model for transcribe.cpp. Catchwind tests a copy before you switch.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("Import GGUF…", action: model.chooseModelFile)
                        .disabled(!model.canSwitchFromLeaderboard)
                }
                if let timing = model.lastTiming {
                    LabeledContent("Last dictation", value: timing)
                }
                HStack {
                    Button("Show in Finder") { model.showModelFolder() }
                    Spacer()
                    if let previous = model.previousModelName {
                        Button("Switch Back to \(previous)") {
                            model.modelSwitchError = nil
                            model.revertModel()
                        }
                        .disabled(!model.canSwitchFromLeaderboard)
                    }
                }
            }
        }
        .settingsForm()
        .confirmationDialog(
            pendingDelete.map { "Delete \($0.displayName)?" } ?? "",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            presenting: pendingDelete
        ) { row in
            Button("Delete", role: .destructive) { model.deleteModel(row.id) }
            Button("Cancel", role: .cancel) {}
        } message: { row in
            Text(row.isLocal
                 ? "This removes the \(row.sizeText) copy in Catchwind. Your original file stays where it is."
                 : "This removes the \(row.sizeText) file from this Mac. You can download it again later.")
        }
    }
}

private struct ModelRowView: View {
    let row: AppModel.ModelRow
    let enabled: Bool
    let hasActive: Bool
    let compare: (() -> Void)?
    let use: () -> Void
    let download: () -> Void
    let locate: () -> Void
    let delete: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(row.displayName)
                        .font(.body.weight(isActive ? .semibold : .regular))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .help(row.displayName)
                    if row.isDefault {
                        Text("Default")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .overlay(Capsule().strokeBorder(.tertiary, lineWidth: 0.75))
                    }
                }
                Text(row.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if case let .downloading(fraction) = row.status {
                    HStack(spacing: 8) {
                        ProgressView(value: fraction)
                            .progressViewStyle(.linear)
                            .controlSize(.small)
                            .frame(maxWidth: 220)
                        Text(fraction, format: .percent.precision(.fractionLength(0)))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 12)
            figures
            actions
                .frame(width: 178, alignment: .trailing)
        }
        .padding(.vertical, 3)
    }

    private var isActive: Bool {
        row.status == .active || row.status == .activeNotLoaded
    }

    private var figures: some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(row.sizeText)
                .font(.callout.monospacedDigit())
            if let wer = row.averageWER {
                Text(String(format: "%.2f%% WER", wer))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .fixedSize()
    }

    @ViewBuilder private var actions: some View {
        switch row.status {
        case .active:
            StatusBadge(text: "In use", symbol: "checkmark", color: .wind)
        case .activeNotLoaded:
            VStack(alignment: .trailing, spacing: 4) {
                StatusBadge(text: "Didn't load", symbol: "exclamationmark.triangle.fill", color: .orange)
                Button("Try Again", action: use)
                    .controlSize(.small)
                    .disabled(!enabled)
            }
        case .installed:
            HStack(spacing: 4) {
                if let compare {
                    Button("Compare", action: compare)
                        .disabled(!enabled)
                        .help("Compare both models on this Mac, including any voice samples you saved.")
                }
                Button("Use", action: use)
                    .disabled(!enabled)
                    .accessibilityLabel("Use \(row.displayName)")
                more {
                    Button("Delete\u{2026}", role: .destructive, action: delete)
                }
            }
        case .downloading:
            Text("Downloading")
                .font(.callout)
                .foregroundStyle(.secondary)
        case .notInstalled:
            HStack(spacing: 4) {
                if row.isLocal {
                    Button("Reimport…", action: locate).disabled(!enabled)
                    more { Button("Delete…", role: .destructive, action: delete) }
                } else {
                    Button(hasActive ? "Download" : "Download and Use", action: hasActive ? download : use)
                        .disabled(!enabled)
                        .accessibilityLabel("\(hasActive ? "Download" : "Download and Use") \(row.displayName), \(row.sizeText)")
                    more {
                        Button(hasActive ? "Download and Use" : "Download Only", action: hasActive ? use : download)
                    }
                }
            }
        }
    }

    private func more(@ViewBuilder _ items: () -> some View) -> some View {
        Menu(content: items) {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(!enabled)
        .help("More")
        .accessibilityLabel("More actions for \(row.displayName)")
    }
}

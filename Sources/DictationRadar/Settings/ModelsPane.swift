import SwiftUI

struct ModelsPane: View {
    let model: AppModel
    @State private var pendingDelete: AppModel.ModelRow?

    var body: some View {
        Form {
            Section {
                if !model.canChangeModel {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("A model change is running. The buttons come back when it's done.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(model.models) { row in
                    ModelRowView(row: row, enabled: model.canChangeModel,
                                 use: { model.selectModel(row.id) },
                                 download: { model.downloadModel(row.id) },
                                 delete: { pendingDelete = row })
                }
            } header: {
                Text("Speech models")
            } footer: {
                FormFooter("WER is the share of words a model gets wrong on the Open ASR Leaderboard. Lower is better.")
            }

            Section {
                if let timing = model.lastTiming {
                    LabeledContent("Last dictation", value: timing)
                }
                HStack {
                    Button("Show in Finder") { model.showModelFolder() }
                    Spacer()
                    if let previous = model.previousModelName {
                        Button("Revert to \(previous)") { model.revertModel() }
                            .disabled(!model.canChangeModel)
                    }
                }
            }

            LeaderboardSection(model: model)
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
            Text("This removes the \(row.sizeText) file from this Mac. You can download it again later.")
        }
    }
}

private struct ModelRowView: View {
    let row: AppModel.ModelRow
    let enabled: Bool
    let use: () -> Void
    let download: () -> Void
    let delete: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(row.displayName)
                        .font(.body.weight(isActive ? .semibold : .regular))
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
                .frame(width: 118, alignment: .trailing)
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
            StatusBadge(text: "In use", symbol: "checkmark", color: .green)
        case .activeNotLoaded:
            VStack(alignment: .trailing, spacing: 4) {
                StatusBadge(text: "Didn't load", symbol: "exclamationmark.triangle.fill", color: .orange)
                Button("Try again", action: use)
                    .controlSize(.small)
                    .disabled(!enabled)
            }
        case .installed:
            HStack(spacing: 4) {
                Button("Use", action: use)
                    .disabled(!enabled)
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
                Button("Download", action: download)
                    .disabled(!enabled)
                more {
                    Button("Download and use", action: use)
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

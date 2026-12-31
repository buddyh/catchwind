import DictationCore
import SwiftUI

extension AppModel {
    /// Covers the time between requesting an operation and the manager taking
    /// its busy lock, plus activities that belong to the window itself.
    var canSwitchFromLeaderboard: Bool {
        canChangeModel && switchingModelID == nil && !importInProgress && !comparing
            && radarTesting == nil && comparison == nil && canPresentComparison && dictation == .ready
    }
}

extension AppModel.ModelRow {
    /// Capture the download decision while rendering the button. A missing
    /// installed file must not turn a click on Use into a network request.
    var switchTitle: String? {
        switch status {
        case .active, .downloading: nil
        case .installed: "Use"
        case .notInstalled: isLocal ? nil : "Download and Use"
        case .activeNotLoaded: "Try Again"
        }
    }
}

/// Only models the current build can run in the selected language belong here.
/// The full benchmark, including cloud services, is an explicitly external link.
struct LeaderboardSection: View {
    let model: AppModel
    @State private var order = LeaderboardOrder.accuracy
    private let source = URL(string: "https://huggingface.co/spaces/hf-audio/open_asr_leaderboard")!

    var body: some View {
        let language = DictationLanguage.name(model.settings.language)
        let highlights = LeaderboardHighlights(model.leaderboard)
        Section {
            if let message = model.preparationMessage {
                Text(message)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if model.leaderboard.isEmpty {
                Text(emptyMessage(language))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("Browse Models") { model.pane = .models }
            }
            if !model.leaderboard.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Sort by")
                        Picker("Sort by", selection: $order) {
                            ForEach(LeaderboardOrder.allCases, id: \.self) { Text($0.rawValue) }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .fixedSize()
                        Spacer()
                        Text("Word error rate · Lower is better")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Text("Open ASR tests batches on a server GPU. Mac timings use an 11-second clip. File size tells you how much storage you need.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            ForEach(order.sorted(model.leaderboard)) { score in
                if let row = model.models.first(where: { $0.id == score.id }) {
                    LeaderboardModelRow(row: row, score: score, highlight: highlights.label(for: score),
                                        busy: model.switchingModelID == row.id,
                                        enabled: model.canSwitchFromLeaderboard) {
                        model.chooseLeaderboardModel(row.id, row.status == .notInstalled)
                    }
                }
            }
            if model.modelSwitchError != nil {
                ModelSwitchProblem(model: model)
            }
            if let previous = model.previousModelName {
                Button("Switch Back to \(previous)") {
                    model.modelSwitchError = nil
                    model.revertModel()
                }
                .disabled(!model.canSwitchFromLeaderboard)
            }
        } header: {
            Text("\(language) dictation on this Mac")
        } footer: {
            HStack(spacing: 12) {
                Text("Open ASR scores are for the original models in English.")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Link(destination: source) {
                    Label("Full Open ASR Leaderboard", systemImage: "arrow.up.right")
                }
                .accessibilityHint("Opens the full benchmark in your browser, including cloud services")
            }
            .font(.callout)
        }
    }

    private func emptyMessage(_ language: String) -> String {
        if model.radarChecking { return "Looking for models you can use…" }
        if model.leaderboardVersion == nil { return "No scores are available yet. Check again when you’re online." }
        return "No ranked models support \(language) in this version of Catchwind."
    }
}

/// Keep the remedy in view even after the menu bar message disappears.
struct ModelSwitchProblem: View {
    let model: AppModel

    var body: some View {
        if let problem = model.modelSwitchError {
            HStack {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Spacer()
                Button("Dismiss") { model.modelSwitchError = nil }
                    .controlSize(.small)
            }
        }
    }
}

private struct LeaderboardModelRow: View {
    let row: AppModel.ModelRow
    let score: AppModel.LeaderboardRow
    let highlight: String?
    let busy: Bool
    let enabled: Bool
    let select: () -> Void

    private var metrics: String {
        let speed = score.rtfx.map { $0.formatted(.number.precision(.fractionLength(0...1))) + "× real time on Open ASR" }
        let memory = score.minimumMemoryGiB.map { "\($0) GiB RAM required" }
        return [speed ?? "ASR speed unavailable", score.macSample, memory]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private var detail: String {
        switch row.status {
        case .installed, .active: "\(row.sizeText) on disk"
        case .activeNotLoaded: "\(row.sizeText) · Couldn’t load"
        case .downloading: "Downloading \(row.sizeText)"
        case .notInstalled: "\(row.sizeText) download"
        }
    }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(row.displayName)
                    .font(.body.weight(row.status == .active ? .semibold : .medium))
                    .lineLimit(2)
                    .help(row.detail)
                if let highlight {
                    Text(highlight).font(.caption.weight(.semibold)).foregroundStyle(Color.wind)
                }
                Text(metrics)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Text(detail)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
            Text(score.averageWER / 100, format: .percent.precision(.fractionLength(2)))
                .font(.body.monospacedDigit().weight(.medium))
                .frame(width: 68, alignment: .trailing)
                .accessibilityLabel("English word error rate")
                .accessibilityValue(Text(score.averageWER / 100, format: .percent.precision(.fractionLength(2))))
            action.frame(width: 144, alignment: .trailing)
        }
        .frame(minHeight: 23)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var action: some View {
        if case .downloading(let fraction) = row.status {
            HStack(spacing: 8) {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .controlSize(.small)
                    .accessibilityLabel("Downloading \(row.displayName)")
                Text(fraction, format: .percent.precision(.fractionLength(0)))
                    .font(.caption.monospacedDigit())
                    .accessibilityHidden(true)
            }
        } else if busy {
            HStack {
                ProgressView().controlSize(.small)
                Text("Loading…").font(.callout)
            }
        } else if row.status == .active {
            StatusBadge(text: "In use", symbol: "checkmark", color: .wind)
        } else if let title = row.switchTitle {
            Button(title, action: select)
                .disabled(!enabled)
                .accessibilityLabel("\(title) \(row.displayName)")
                .accessibilityHint(detail)
        }
    }
}

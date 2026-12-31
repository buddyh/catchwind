import DictationCore
import SwiftUI

/// A single completed test, held only while the results are open.
struct ModelComparison: Identifiable {
    let id = UUID()
    let active: CatalogModel
    let candidate: CatalogModel
    let result: ABTester.Result
    /// Only Radar has a specific leaderboard claim to check on this Mac.
    var recommendation: RadarCandidate?

    func spokenScore(_ errors: WordErrors) -> String {
        let count = errors.errors == 1 ? "1 word error" : "\(errors.errors) word errors"
        guard recommendation != nil else { return count }
        return count + String(format: ", %.1f percent word error rate", errors.percent)
    }

    var reference: String? {
        guard let recommendation else { return nil }
        let source = switch recommendation.reason {
        case .moreAccurate: "Leaderboard reference"
        case .faster: "Speed from catalog, WER from leaderboard"
        case .smaller: "Size from catalog, WER from leaderboard"
        }
        return "\(source) · \(recommendation.comparison(with: active.displayName))"
    }

    var caution: String? {
        guard let recommendation else { return nil }
        let verdict = result.verdict
        if verdict.confirms(recommendation.reason) { return nil }
        if verdict.passes { return "The suggested model wasn’t faster on this Mac." }
        if verdict.voiceOK == false {
            return verdict.speedOK ? "The suggested model made more word errors."
                : "The suggested model made more word errors and missed the speed target."
        }
        return "The suggested model missed the speed target on this Mac."
    }

    /// The menu can change the active model while the window is in the background.
    func stillCurrent(in rows: [AppModel.ModelRow]) -> Bool {
        rows.contains { $0.id == active.id && $0.status == .active }
            && rows.contains { $0.id == candidate.id && $0.status == .installed }
    }

    /// Keep the result available through an unrelated download or a new dictation.
    @MainActor func switchBlocked(in model: AppModel) -> String? {
        if !model.canChangeModel { return "Wait for the current operation to finish." }
        if model.dictation != .ready { return "Finish dictating to switch." }
        if !stillCurrent(in: model.models) { return "Models changed. Compare again." }
        return nil
    }

    /// Show one concrete difference rather than expecting the user to interpret percentages.
    var example: Int? {
        guard let a = result.activeVoice, let b = result.candidateVoice else { return nil }
        return result.voiceSamples.indices.first { a.perSample[$0].errors != b.perSample[$0].errors }
    }
}

struct ModelComparisonView: View {
    let comparison: ModelComparison
    let keep: () -> Void
    let use: () -> Void
    var recordingsLabel = "Your recordings"
    var switchBlocked: String?

    private var result: ABTester.Result { comparison.result }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            VStack(alignment: .leading, spacing: 5) {
                Text("On this Mac").font(.words(28)).accessibilityAddTraits(.isHeader)
                Text("Median transcription time over \(ABTester.runs) runs. Loading time excluded.")
                    .foregroundStyle(.secondary)
            }
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 11) {
                GridRow {
                    Text("Speech model")
                    Text("3 s clip").gridColumnAlignment(.trailing)
                    Text("11 s clip").gridColumnAlignment(.trailing)
                    if result.activeVoice != nil {
                        Text(comparison.recommendation == nil ? "Errors" : "Errors · WER")
                            .gridColumnAlignment(.trailing)
                    }
                }
                .foregroundStyle(.secondary)
                .font(.callout)
                row(comparison.active, result.active, result.activeVoice)
                row(comparison.candidate, result.candidate, result.candidateVoice)
            }
            .monospacedDigit()
            Divider()
            if let voice = result.activeVoice {
                let count = result.voiceSamples.count
                Text("\(recordingsLabel) · \(count) \(count == 1 ? "clip" : "clips") · \(voice.errors.words) words")
                    .fontWeight(.medium)
                    .accessibilityAddTraits(.isHeader)
                if let i = comparison.example, let second = result.candidateVoice {
                    VStack(alignment: .leading, spacing: 12) {
                        transcript(comparison.active, voice.transcripts[i], other: second.transcripts[i])
                        transcript(comparison.candidate, second.transcripts[i], other: voice.transcripts[i])
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.wind.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                } else {
                    Text("Both models made the same number of word errors on each recording.")
                }
            } else {
                Text("These times measure speed. Open Leaderboard to compare recognition on your own recordings.")
                    .foregroundStyle(.secondary)
            }
            if let reference = comparison.reference {
                VStack(alignment: .leading, spacing: 5) {
                    if let caution = comparison.caution {
                        Label(caution, systemImage: "exclamationmark.triangle").fontWeight(.medium)
                    } else if switchBlocked == nil {
                        Label("Ready to switch", systemImage: "checkmark.circle").foregroundStyle(Color.wind)
                    }
                    Text(reference)
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 14) {
                Text(switchBlocked ?? "You can revert in Models.")
                    .foregroundStyle(.secondary).font(.callout)
                Spacer()
                Button(action: keep) {
                    Text("Keep current").padding(.horizontal, 8).padding(.vertical, 6).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
                Button(action: use) {
                    Text(comparison.caution == nil ? "Switch" : "Switch Anyway")
                        .fontWeight(.medium).foregroundStyle(.white)
                        .padding(.horizontal, 15).padding(.vertical, 6)
                        .background(Color.windFill, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(switchBlocked != nil)
                .accessibilityLabel(comparison.caution == nil ? "Switch to \(comparison.candidate.displayName)"
                    : "Switch to \(comparison.candidate.displayName) anyway")
            }
        }
        .onExitCommand(perform: keep)
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .frame(width: 506)
        .background(Color.paper)
        .background { InitialWindowFocus().frame(width: 0, height: 0) }
        .tint(.wind)
    }

    private func row(_ model: CatalogModel, _ timings: ClipTimings, _ voice: ABTester.VoiceRun?) -> some View {
        GridRow {
            Text(model.displayName).fontWeight(.medium).frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(2).truncationMode(.middle).help(model.displayName)
            Text("\(Int(timings.shortMedian.rounded())) ms")
            Text("\(Int(timings.longMedian.rounded())) ms")
            if let voice {
                let rate = String(format: "%.1f%%", voice.errors.percent)
                Text(comparison.recommendation == nil ? "\(voice.errors.errors)" : "\(voice.errors.errors) · \(rate)")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(model.displayName), 3 second clip \(Int(timings.shortMedian.rounded())) milliseconds, 11 second clip \(Int(timings.longMedian.rounded())) milliseconds" + (voice.map { ", \(comparison.spokenScore($0.errors))" } ?? ""))
    }

    private func transcript(_ model: CatalogModel, _ text: String, other: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(model.displayName).font(.callout.weight(.medium)).foregroundStyle(Color.wind).lineLimit(1)
            Text(highlight(text, against: other)).font(.words(16)).lineLimit(3).help(text)
        }
    }

    /// Emphasize where the two transcripts differ. This isn't the score, which uses the reference.
    private func highlight(_ text: String, against other: String) -> AttributedString {
        let words = text.split(whereSeparator: \.isWhitespace)
        let baseline = other.split(whereSeparator: \.isWhitespace)
        if words.isEmpty { return AttributedString("No words recognized") }
        guard words.count < 256, baseline.count < 256 else { return AttributedString(text) }
        let changes = words.map { WordErrorRate.normalize(String($0)) }
            .difference(from: baseline.map { WordErrorRate.normalize(String($0)) })
        let inserted = Set(changes.insertions.map { change -> Int in
            switch change {
            case .insert(let offset, _, _), .remove(let offset, _, _): offset
            }
        })
        var line = AttributedString()
        for (index, word) in words.enumerated() {
            if index > 0 { line.append(AttributedString(" ")) }
            var token = AttributedString(String(word))
            if inserted.contains(index) {
                token.font = Font.words(16).bold()
                token.backgroundColor = Color.wind.opacity(0.18)
            }
            line.append(token)
        }
        return line
    }
}

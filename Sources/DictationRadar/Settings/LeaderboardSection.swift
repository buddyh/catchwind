import DictationCore
import SwiftUI

/// Which leaderboard rows the Models pane shows.
enum LeaderboardFilter: String, CaseIterable, Identifiable {
    case runsHere, open, all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .runsHere: "Runs here"
        case .open: "Open models"
        case .all: "All"
        }
    }

    func includes(_ row: AppModel.LeaderboardRow) -> Bool {
        switch (self, row.availability) {
        case (.all, _): true
        case (.runsHere, .inUse), (.runsHere, .runsHere): true
        case (.runsHere, _): false
        case (.open, .cloudOnly): false
        case (.open, _): true
        }
    }
}

/// How the leaderboard starts out. Snapshot renders set it to show each filter.
struct LeaderboardPreset: Equatable {
    var filter: LeaderboardFilter = .open
    var showAll = false
}

private struct LeaderboardPresetKey: EnvironmentKey {
    static let defaultValue = LeaderboardPreset()
}

extension EnvironmentValues {
    var leaderboardPreset: LeaderboardPreset {
        get { self[LeaderboardPresetKey.self] }
        set { self[LeaderboardPresetKey.self] = newValue }
    }
}

/// The wider leaderboard: every model the Open ASR Leaderboard ranks, with
/// what each one means for this Mac.
struct LeaderboardSection: View {
    let model: AppModel
    @Environment(\.leaderboardPreset) private var preset
    @State private var filterChoice: LeaderboardFilter?
    @State private var showAllChoice: Bool?

    static let limit = 15

    private var filter: LeaderboardFilter { filterChoice ?? preset.filter }
    private var showAll: Bool { showAllChoice ?? preset.showAll }

    private var filtered: [AppModel.LeaderboardRow] {
        model.leaderboard.filter(filter.includes)
    }

    var body: some View {
        let rows = filtered
        let visible = showAll ? rows : Array(rows.prefix(Self.limit))
        // Keep the active model in sight even when it ranks below the cut.
        let pinned = showAll ? nil : rows.dropFirst(Self.limit).first { $0.availability == .inUse }
        let scale = Self.scale(for: model.leaderboard)

        Section {
            if model.leaderboard.isEmpty {
                emptyText("No leaderboard data yet. The radar loads it the next time it checks.")
            } else {
                controls
            }
            if !model.leaderboard.isEmpty, rows.isEmpty {
                emptyText("Nothing here yet. Models this app can run will show here.")
            }
            ForEach(visible) { row in
                LeaderboardRowView(row: row, scale: scale, open: { model.openLeaderboardLink(row.id) })
            }
            if let pinned {
                Image(systemName: "ellipsis")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
                LeaderboardRowView(row: pinned, scale: scale, open: { model.openLeaderboardLink(pinned.id) })
            }
            if rows.count > Self.limit {
                Button(showAll ? "Show fewer" : "Show all \(rows.count)") {
                    withAnimation(.snappy) { showAllChoice = !showAll }
                }
                .buttonStyle(.link)
                .frame(maxWidth: .infinity)
            }
        } header: {
            Text("Leaderboard")
        } footer: {
            FormFooter(footer)
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Picker("Show", selection: Binding(get: { filter }, set: { filterChoice = $0 })) {
                ForEach(LeaderboardFilter.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer()
            Text("Words wrong")
                .font(.caption)
                .foregroundStyle(.secondary)
                .help("Average word error rate. Lower is better.")
        }
        .padding(.vertical, 2)
    }

    private func emptyText(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
    }

    private var footer: String {
        let updated = model.leaderboardUpdated.map { ", updated \($0)" } ?? ""
        let source = "Scores are from the Open ASR Leaderboard (English)\(updated). They are not measured on this Mac."
        if model.leaderboard.isEmpty { return source }
        return source + " The time for 1 hour of audio is from the leaderboard's datacenter GPU, so expect this Mac to be much slower. "
            + "Download is the exact file this app gets. Original is the size its maker published. Click a model to open its page."
    }

    /// The WER that fills a whole bar: the worst score, rounded up, so bars
    /// keep their length when the filter changes.
    private static func scale(for rows: [AppModel.LeaderboardRow]) -> Double {
        max(10, (rows.map(\.averageWER).max() ?? 10).rounded(.up))
    }
}

/// One ranked model: rank, name and maker, the facts that matter, what it
/// means for this Mac, and its score.
private struct LeaderboardRowView: View {
    let row: AppModel.LeaderboardRow
    let scale: Double
    let open: () -> Void
    @State private var hovering = false

    private var isActive: Bool { row.availability == .inUse }
    private var runsLocally: Bool {
        if case .runsHere = row.availability { return true }
        return isActive
    }

    var body: some View {
        Button(action: open) {
            HStack(alignment: .center, spacing: 10) {
                Text(row.rank.map(String.init) ?? "")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(isActive ? Color.primary : Color.secondary)
                    .frame(width: 22, alignment: .trailing)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(row.name)
                            .font(.body.weight(isActive ? .semibold : .regular))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if LeaderboardFormat.isNew(row.released) {
                            NewBadge()
                        }
                        if hovering, row.link != nil {
                            Image(systemName: "arrow.up.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 6)
                        AvailabilityBadge(availability: row.availability)
                    }
                    if let origin = LeaderboardFormat.origin(of: row) {
                        Text(origin)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let figures = LeaderboardFormat.figures(for: row) {
                        Text(figures)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                WERFigure(wer: row.averageWER, scale: scale, highlighted: runsLocally)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
            .background {
                // Grouped forms on macOS ignore listRowBackground, so the
                // active row draws its own tint.
                if isActive {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.wind.opacity(0.1))
                        .padding(.horizontal, -6)
                        .padding(.vertical, -5)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(row.link == nil)
        .onHover { hovering = $0 }
        .help(row.link == nil ? "" : LeaderboardFormat.linkHelp(for: row))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(LeaderboardFormat.accessibilityLabel(for: row))
        .accessibilityHint(row.link == nil ? "" : "Opens the model page")
    }
}

/// The score as a number over a short bar. A shorter bar means fewer mistakes.
private struct WERFigure: View {
    let wer: Double
    let scale: Double
    let highlighted: Bool

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Text(String(format: "%.2f%%", wer))
                .font(.callout.weight(.medium).monospacedDigit())
            Capsule()
                .fill(.quaternary)
                .frame(width: 56, height: 4)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(highlighted ? Color.wind : Color.secondary.opacity(0.55))
                        .frame(width: max(4, 56 * min(1, wer / scale)), height: 4)
                }
        }
        .frame(width: 60, alignment: .trailing)
        .help(LeaderboardFormat.werHint(wer))
    }
}

private struct NewBadge: View {
    var body: some View {
        Text("New")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Color.wind)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Color.wind.opacity(0.14), in: Capsule())
            .fixedSize()
    }
}

/// What a leaderboard model means for this Mac.
struct AvailabilityBadge: View {
    let availability: AppModel.LeaderboardRow.Availability

    var body: some View {
        switch availability {
        case .inUse:
            StatusBadge(text: "In use", symbol: "checkmark", color: .green)
        case .runsHere:
            StatusBadge(text: "Runs here", symbol: "desktopcomputer", color: .wind)
                .help("This app can download and run this model offline.")
        case .needsAppUpdate:
            StatusBadge(text: "Needs app update", symbol: "arrow.down.circle", color: .blue)
                .help("A version for this app exists. A future app update can run it.")
        case .openWeights:
            StatusBadge(text: "Open weights", symbol: "lock.open", color: .secondary)
                .help("The model is public, but this app can't run it yet.")
        case .cloudOnly:
            StatusBadge(text: "Cloud only", symbol: "cloud", color: .secondary)
                .help("A hosted service. Your audio would go over the internet, so it can't run here.")
        }
    }
}

/// Plain-language text for leaderboard figures.
enum LeaderboardFormat {
    /// Released in the last 60 days.
    static func isNew(_ released: Date?, now: Date = Date()) -> Bool {
        guard let released else { return false }
        let age = now.timeIntervalSince(released)
        return age >= 0 && age < 60 * 24 * 3600
    }

    static func released(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).year())
    }

    /// Who made it: "nvidia · Aug 2025 · CC BY 4.0"
    static func origin(of row: AppModel.LeaderboardRow) -> String? {
        var parts: [String] = []
        if let maker = row.maker { parts.append(maker) }
        if let date = row.released { parts.append(released(date)) }
        if let license = row.license { parts.append(self.license(license)) }
        if parts.isEmpty {
            if row.availability == .cloudOnly { return "Hosted service" }
            return figures(for: row) == nil ? "No details yet" : nil
        }
        return parts.joined(separator: " · ")
    }

    /// What it costs to run: "740 MB download · 627M params · 1 hour of audio in 0.6 s"
    static func figures(for row: AppModel.LeaderboardRow) -> String? {
        var parts: [String] = []
        if let bytes = row.downloadBytes {
            parts.append("\(size(bytes)) download")
        } else if let bytes = row.publishedBytes {
            parts.append("\(size(bytes)) original")
        }
        if let parameters = row.parameters, parameters > 0 { parts.append("\(self.parameters(parameters)) params") }
        if let rtfx = row.rtfx, let time = AudioHourText.time(rtfx: rtfx) { parts.append("1 hour of audio in \(time)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// 627_057_286 gives "627M"; 2_147_302_279 gives "2.1B".
    static func parameters(_ count: Int64) -> String {
        let value = Double(count)
        if value >= 1e9 {
            return value >= 1e10 ? "\(Int((value / 1e9).rounded()))B" : String(format: "%.1fB", value / 1e9)
        }
        if value >= 1e6 { return "\(Int((value / 1e6).rounded()))M" }
        return "\(Int((value / 1e3).rounded()))K"
    }

    /// SPDX-style ids as people say them. Non-commercial licenses say so.
    static func license(_ id: String) -> String {
        let lower = id.lowercased()
        if lower.contains("-nc") { return "Non-commercial" }
        let known: [String: String] = [
            "apache-2.0": "Apache 2.0", "mit": "MIT", "cc-by-4.0": "CC BY 4.0", "cc-by-sa-4.0": "CC BY-SA 4.0",
            "agpl-3.0": "AGPL 3.0", "gpl-3.0": "GPL 3.0", "bsd-3-clause": "BSD", "openrail": "OpenRAIL",
            "other": "Custom license",
        ]
        return known[lower] ?? id
    }

    /// "About 6 words wrong in 100"
    static func werHint(_ wer: Double) -> String {
        let words = max(1, Int(min(max(wer, 0), 100).rounded())) // never trap on a bad score
        return "About \(words) \(words == 1 ? "word" : "words") wrong in 100"
    }

    static func linkHelp(for row: AppModel.LeaderboardRow) -> String {
        row.link?.host() == "huggingface.co" ? "Open the model card on Hugging Face" : "Open the website"
    }

    static func accessibilityLabel(for row: AppModel.LeaderboardRow) -> String {
        var parts = [row.rank.map { "Rank \($0)" }, row.name, werHint(row.averageWER)].compactMap { $0 }
        if let origin = origin(of: row) { parts.append(origin) }
        if let figures = figures(for: row) { parts.append(figures) }
        return parts.joined(separator: ", ")
    }
}

import SwiftUI

/// Recent transcripts, so text that went to the wrong place can be copied again.
struct HistoryPane: View {
    @Bindable var model: AppModel

    @State private var query = ""
    @State private var confirmClear = false
    @State private var confirmTurnOff = false
    @State private var copiedID: UUID?
    @State private var expanded: Set<UUID> = []
    @State private var fixing: AppModel.HistoryItem?

    /// `query` starts the pane with a search, for snapshot renders.
    init(model: AppModel, query: String = "") {
        self.model = model
        _query = State(initialValue: query)
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: keepHistory) {
                    Text("Keep history")
                    Text("Saved only on this Mac. The newest 100 are kept.")
                }
                if model.settings.keepHistory, !model.history.isEmpty {
                    HStack {
                        Text(countText)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Clear History…") { confirmClear = true }
                    }
                }
            }

            if model.historyDeleteFailed {
                Section {
                    HStack(alignment: .firstTextBaseline) {
                        Label {
                            Text("Some saved transcripts couldn't be deleted. They may still be on this Mac.")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                        Spacer()
                        Button("Try Again") { model.clearHistory() }
                    }
                }
            }

            if !model.settings.keepHistory {
                Section {
                    EmptyHistory(symbol: "clock.badge.xmark", title: "History is off",
                                 message: "Nothing you dictate is saved. Turn on Keep history to copy recent text again.")
                }
            } else if model.history.isEmpty {
                Section {
                    EmptyHistory(symbol: "text.bubble", title: "No transcripts yet",
                                 message: "What you dictate shows here, so you can copy it again if a paste goes to the wrong place.")
                }
            } else {
                Section {
                    SearchField(text: $query)
                }
                if groups.isEmpty {
                    Section {
                        EmptyHistory(symbol: "magnifyingglass", title: "No matches",
                                     message: "No transcript contains “\(trimmedQuery)”.")
                    }
                }
                ForEach(groups, id: \.day) { group in
                    Section {
                        ForEach(group.items) { item in
                            HistoryRow(item: item, query: trimmedQuery,
                                       copied: copiedID == item.id,
                                       // Search results show in full, so every match is visible.
                                       expanded: !trimmedQuery.isEmpty || expanded.contains(item.id),
                                       canCollapse: trimmedQuery.isEmpty,
                                       copy: { copy(item) },
                                       fix: { fixing = item },
                                       delete: { model.deleteHistoryItem(item.id) },
                                       toggleExpanded: { toggleExpanded(item.id) })
                        }
                    } header: {
                        Text(Self.dayTitle(group.day))
                    }
                }
            }
        }
        .settingsForm()
        .sheet(item: $fixing) { FixWordSheet(model: model, transcript: $0.text) }
        .confirmationDialog("Clear all history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { model.clearHistory() }
        } message: {
            Text("This deletes \(countText.lowercased()) from this Mac.")
        }
        .confirmationDialog("Turn off history?", isPresented: $confirmTurnOff) {
            Button("Turn Off and Clear", role: .destructive) { model.settings.keepHistory = false }
        } message: {
            Text("This deletes \(countText.lowercased()) from this Mac. New transcripts won't be saved.")
        }
    }

    // MARK: Data

    /// Turning history off deletes it, so ask first when there is something to lose.
    private var keepHistory: Binding<Bool> {
        Binding(
            get: { model.settings.keepHistory },
            set: { on in
                if !on, !model.history.isEmpty {
                    confirmTurnOff = true
                } else {
                    model.settings.keepHistory = on
                }
            })
    }

    private var countText: String {
        model.history.count == 1 ? "1 transcript" : "\(model.history.count) transcripts"
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private struct DayGroup {
        let day: Date
        var items: [AppModel.HistoryItem]
    }

    /// Matching items, newest first, grouped by calendar day.
    private var groups: [DayGroup] {
        let q = trimmedQuery
        let calendar = Calendar.current
        var result: [DayGroup] = []
        for item in model.history where q.isEmpty || item.text.localizedStandardContains(q) {
            let day = calendar.startOfDay(for: item.date)
            if result.last?.day == day {
                result[result.count - 1].items.append(item)
            } else {
                result.append(DayGroup(day: day, items: [item]))
            }
        }
        return result
    }

    static func dayTitle(_ day: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(day, inSameDayAs: yesterday) { return "Yesterday" }
        let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: now)
        let style = Date.FormatStyle.dateTime.weekday(.wide).day().month(.wide)
        return sameYear ? day.formatted(style) : day.formatted(style.year())
    }

    // MARK: Actions

    private func copy(_ item: AppModel.HistoryItem) {
        model.copyHistoryItem(item.id)
        copiedID = item.id
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if copiedID == item.id { copiedID = nil }
        }
    }

    private func toggleExpanded(_ id: UUID) {
        if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
    }
}

/// One transcript: the time in a narrow column, the text, and a quiet meta line.
private struct HistoryRow: View {
    let item: AppModel.HistoryItem
    let query: String
    let copied: Bool
    let expanded: Bool
    let canCollapse: Bool
    let copy: () -> Void
    let fix: () -> Void
    let delete: () -> Void
    let toggleExpanded: () -> Void

    @State private var hovering = false
    @State private var shownHeight: CGFloat = 0
    @State private var fullHeight: CGFloat = 0

    private static let collapsedLines = 3

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(item.date.formatted(date: .omitted, time: .shortened))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .leading)

            VStack(alignment: .leading, spacing: 5) {
                Text(highlighted)
                    .lineLimit(expanded ? nil : Self.collapsedLines)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // Measure the text as shown and in full at the same width,
                    // so "Show more" appears exactly when lines are cut off.
                    .background(GeometryReader { shown in
                        Color.clear
                            .onAppear { shownHeight = shown.size.height }
                            .onChange(of: shown.size.height) { _, h in shownHeight = h }
                    })
                    .background(alignment: .topLeading) {
                        Text(highlighted)
                            .fixedSize(horizontal: false, vertical: true)
                            .hidden()
                            .background(GeometryReader { full in
                                Color.clear
                                    .onAppear { fullHeight = full.size.height }
                                    .onChange(of: full.size.height) { _, h in fullHeight = h }
                            })
                            .accessibilityHidden(true)
                    }
                HStack(spacing: 10) {
                    Text(meta)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if isLong, canCollapse {
                        Button(expanded ? "Show less" : "Show more", action: toggleExpanded)
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                }
            }

            HStack(spacing: 2) {
                Button(action: delete) {
                    Image(systemName: "trash")
                        .frame(width: 22, height: 22)
                }
                .help("Delete")
                .accessibilityLabel("Delete")
                .opacity(hovering ? 1 : 0)
                .disabled(!hovering)

                Button(action: fix) {
                    Image(systemName: "character.book.closed")
                        .frame(width: 22, height: 22)
                }
                .help("Fix a word")
                .accessibilityLabel("Fix a word")
                .opacity(hovering ? 1 : 0)
                .disabled(!hovering)

                Button(action: copy) {
                    if copied {
                        Label("Copied", systemImage: "checkmark")
                            .foregroundStyle(Color.radar)
                            .frame(height: 22)
                    } else {
                        Image(systemName: "doc.on.doc")
                            .frame(width: 22, height: 22)
                    }
                }
                .help("Copy")
                .accessibilityLabel(copied ? "Copied" : "Copy")
            }
            .buttonStyle(.borderless)
            .font(.callout)
            .foregroundStyle(.secondary)
            .animation(.easeOut(duration: 0.15), value: copied)
            .animation(.easeOut(duration: 0.12), value: hovering)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Copy", action: copy)
            Button("Fix a Word…", action: fix)
            Divider()
            Button("Delete", role: .destructive, action: delete)
        }
        .accessibilityElement(children: .contain)
    }

    /// True when the collapsed text is cut off. While expanded, the full and
    /// shown heights match, so remember that it needed expanding.
    private var isLong: Bool {
        expanded || fullHeight > shownHeight + 1
    }

    private var meta: String {
        let audio = Self.duration(item.audioSeconds)
        if let name = item.modelName { return "\(name) · \(audio)" }
        return audio
    }

    static func duration(_ seconds: Double) -> String {
        if seconds < 60 { return String(format: "%.1f s", seconds) }
        let total = Int(seconds.rounded())
        return "\(total / 60) min \(total % 60) s"
    }

    /// The text with search matches tinted.
    private var highlighted: AttributedString {
        var text = AttributedString(item.text)
        guard !query.isEmpty else { return text }
        var searchStart = item.text.startIndex
        while let range = item.text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive],
                                          range: searchStart..<item.text.endIndex, locale: .current) {
            if let lower = AttributedString.Index(range.lowerBound, within: text),
               let upper = AttributedString.Index(range.upperBound, within: text) {
                text[lower..<upper].backgroundColor = Color.orange.opacity(0.28)
            }
            searchStart = range.upperBound
        }
        return text
    }
}

/// A search field that fits in a form row.
private struct SearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search", text: $text, prompt: Text("Search transcripts"))
                .textFieldStyle(.plain)
                .labelsHidden()
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.vertical, 2)
    }
}

/// A calm placeholder for an empty list.
private struct EmptyHistory: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.tertiary)
                .padding(.bottom, 2)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 340)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }
}

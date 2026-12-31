import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case today, history, vocabulary, models, radar, general, permissions, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: "Today"
        case .general: "General"
        case .vocabulary: "Vocabulary"
        case .models: "Models"
        case .history: "History"
        case .radar: "Leaderboard"
        case .permissions: "Permissions"
        case .about: "About"
        }
    }

    /// Keep the window and the numbered View menu shortcuts in the same order.
    static let tabs: [SettingsPane] = [.today, .radar, .models, .history, .vocabulary]
    /// The Settings tab holds these.
    static let settings: [SettingsPane] = [.general, .permissions, .about]
}

/// The app's window: a row of tabs over one page.
struct SettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.controlActiveState) private var activeState
    @State private var presentedID: UUID?
    @FocusState private var focusedTab: SettingsPane?

    var body: some View {
        let prompt = model.settings.starPrompt
        let canWait = prompt.canWait(in: model, focused: activeState == .key)
        VStack(spacing: 0) {
            tabs
                .padding(.bottom, 10)
            if SettingsPane.settings.contains(model.pane) {
                Picker("Settings page", selection: $model.pane) {
                    ForEach(SettingsPane.settings) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 320)
                .padding(.vertical, 6)
            }
            page
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if prompt.showing && model.pane != .about && model.dictation == .ready {
                Divider()
                HStack(spacing: 12) {
                    GitHubStarLink(prompt: prompt)
                    Button("Dismiss", action: prompt.dismiss)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
                .font(.callout)
                .padding(.vertical, 10)
            }
        }
        .task(id: canWait) {
            if canWait { await prompt.waitForIdle(in: model) }
        }
        // The tabs stay in the safe area, below the title bar, which would take their clicks.
        .background { Color.paper.ignoresSafeArea() }
        .background { InitialWindowFocus().frame(width: 0, height: 0) }
        .tint(.wind)
        .frame(minWidth: 680, minHeight: 480)
        .sheet(item: $model.fixing) { FixWordSheet(model: model, transcript: $0.text) }
        // A test can finish after the user leaves Settings. Present only on return.
        // The sheet itself makes its parent non-key, so latch the presented result.
        .onChange(of: model.pendingComparisonID(windowIsKey: activeState == .key), initial: true) { _, id in
            if let id { presentedID = id }
        }
        .onChange(of: model.canPresentComparison) { _, available in
            if !available { presentedID = nil }
        }
        .sheet(item: Binding(
            get: { model.presentedComparison(presentedID) },
            set: { if $0 == nil { model.dismissComparison(presentedID) } }
        )) { comparison in
            ModelComparisonView(comparison: comparison, keep: { model.dismissComparison(comparison.id) }, use: {
                model.acceptComparison(comparison)
            }, switchBlocked: comparison.switchBlocked(in: model))
        }
        .sheet(item: $model.fileTranscript) { job in
            FileTranscriptSheet(job: job) { model.fileTranscript = nil }
        }
        .alert("Can't transcribe this file", isPresented: Binding(
            get: { model.fileProblem != nil }, set: { if !$0 { model.fileProblem = nil } }
        )) {
            Button("Models") { model.pane = .models }
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.fileProblem ?? "")
        }
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            ForEach(SettingsPane.tabs) { pane in
                TabButton(title: pane.title, selected: model.pane == pane) { model.pane = pane }
                    .focused($focusedTab, equals: pane)
            }
            TabButton(title: "Settings", selected: SettingsPane.settings.contains(model.pane)) {
                if !SettingsPane.settings.contains(model.pane) { model.pane = .general }
            }
            .focused($focusedTab, equals: .general)
        }
        .frame(maxWidth: .infinity)
        .onChange(of: model.pane) {
            // A mouse click or a View menu shortcut can leave the old tab focused.
            let selected = SettingsPane.settings.contains(model.pane) ? SettingsPane.general : model.pane
            // A keyboard-activated link (e.g. Today → Language) removes the
            // focused control. Keep focus on its destination instead of tab one.
            if NSApp.currentEvent?.type == .keyDown, NSApp.currentEvent?.keyCode == 49 {
                focusedTab = selected
            } else if focusedTab != selected {
                focusedTab = nil
            }
        }
    }

    @ViewBuilder private var page: some View {
        switch model.pane {
        case .today: TodayPane(model: model)
        case .general: GeneralPane(model: model)
        case .vocabulary: VocabularyPane(model: model)
        case .models: ModelsPane(model: model)
        case .history: HistoryPane(model: model)
        case .radar: RadarPane(model: model)
        case .permissions: PermissionsPane(model: model)
        case .about: AboutPane(model: model)
        }
    }
}

private struct TabButton: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // The hidden bold title keeps the row still when the selection moves.
            Text(title).fontWeight(.semibold).hidden()
                .overlay {
                    Text(title)
                        .fontWeight(selected ? .semibold : .regular)
                        .foregroundStyle(selected ? .primary : .secondary)
                        .fixedSize()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

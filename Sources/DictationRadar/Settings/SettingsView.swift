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
        case .radar: "Radar"
        case .permissions: "Permissions"
        case .about: "About"
        }
    }

    /// The Settings tab holds these.
    static let settings: [SettingsPane] = [.general, .permissions, .about]
}

/// The app's window: a row of tabs over one page.
struct SettingsView: View {
    @Bindable var model: AppModel

    /// Room for the window buttons. Nothing to click sits this high, because
    /// the title bar would take the click.
    private static let titleBarHeight: CGFloat = 28

    var body: some View {
        VStack(spacing: 0) {
            tabs
                .padding(.top, Self.titleBarHeight)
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
        }
        .background(Color.paper)
        .tint(.windFill)
        .ignoresSafeArea()
        .frame(minWidth: 680, minHeight: 480)
        .sheet(item: $model.fixing) { FixWordSheet(model: model, transcript: $0.text) }
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            ForEach([SettingsPane.today, .history, .vocabulary, .models, .radar]) { pane in
                TabButton(title: pane.title, selected: model.pane == pane) { model.pane = pane }
            }
            TabButton(title: "Settings", selected: SettingsPane.settings.contains(model.pane)) {
                if !SettingsPane.settings.contains(model.pane) { model.pane = .general }
            }
        }
        .frame(maxWidth: .infinity)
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
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

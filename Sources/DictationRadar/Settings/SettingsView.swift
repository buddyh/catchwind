import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, vocabulary, models, history, radar, permissions, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .vocabulary: "Vocabulary"
        case .models: "Models"
        case .history: "History"
        case .radar: "Radar"
        case .permissions: "Permissions"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .vocabulary: "character.book.closed.fill"
        case .models: "waveform"
        case .history: "clock.arrow.circlepath"
        case .radar: "dot.radiowaves.left.and.right"
        case .permissions: "hand.raised.fill"
        case .about: "info"
        }
    }

    var tint: Color {
        switch self {
        case .general: .gray
        case .vocabulary: .pink
        case .models: .indigo
        case .history: .orange
        case .radar: .radar
        case .permissions: .blue
        case .about: .gray
        }
    }
}

/// The Settings window: a vibrant sidebar of panes and a grouped form beside it.
struct SettingsView: View {
    let model: AppModel
    @State private var pane: SettingsPane

    @Environment(\.isSnapshot) private var isSnapshot

    /// Height of the unified title bar band. The traffic lights sit in it,
    /// over the sidebar, and the pane title sits in it over the detail.
    static let titleBarHeight: CGFloat = 52
    static let sidebarWidth: CGFloat = 196

    init(model: AppModel, pane: SettingsPane = .general) {
        self.model = model
        _pane = State(initialValue: pane)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            detail
        }
        .ignoresSafeArea()
        .frame(minWidth: 680, minHeight: 480)
    }

    private var sidebar: some View {
        List(selection: Binding(get: { pane }, set: { if let new = $0 { pane = new } })) {
            ForEach(SettingsPane.allCases) { item in
                Label {
                    Text(item.title)
                } icon: {
                    SymbolTile(symbol: item.symbol, color: item.tint)
                }
                .padding(.vertical, 2)
                .tag(item)
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .scrollDisabled(true)
        .padding(.top, Self.titleBarHeight - 8)
        .frame(width: Self.sidebarWidth)
        .background {
            if isSnapshot {
                Color(nsColor: .snapshotSidebar)
            } else {
                VisualEffectBackground(material: .sidebar)
            }
        }
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(pane.title)
                .font(.system(size: 15, weight: .semibold))
                .frame(height: Self.titleBarHeight)
                .padding(.leading, 24)
                .accessibilityAddTraits(.isHeader)
            Divider().opacity(0.6)
            Group {
                switch pane {
                case .general: GeneralPane(model: model)
                case .vocabulary: VocabularyPane(model: model)
                case .models: ModelsPane(model: model)
                case .history: HistoryPane(model: model)
                case .radar: RadarPane(model: model)
                case .permissions: PermissionsPane(model: model)
                case .about: AboutPane(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

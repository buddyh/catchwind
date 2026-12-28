import SwiftUI

struct PermissionsPane: View {
    let model: AppModel

    var body: some View {
        Form {
            Section {
                PermissionRow(
                    title: "Microphone",
                    explanation: "Hears you only while you dictate. Audio stays on this Mac.",
                    symbol: "mic.fill", tint: .orange,
                    status: model.microphone,
                    ask: model.requestMicrophone,
                    openSettings: model.openMicrophoneSettings)
                PermissionRow(
                    title: "Accessibility",
                    explanation: model.settings.copyOnly ? "Watches for the dictation key." :
                        "Watches for the dictation key and pastes the text into the app you're using.",
                    symbol: "accessibility", tint: .blue,
                    status: model.accessibility,
                    ask: nil,
                    openSettings: model.openAccessibilitySettings)
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    FormFooter("You can transcribe an audio or video file without granting either permission.")
                    if model.cameFromLegacyApp, model.microphone != .granted || model.accessibility != .granted {
                        FormFooter("This version has a new app ID, so macOS needs both permissions again. Turn Launch at Login back on if you used it. You can remove the old Catchwind or Dictation Radar entries in System Settings.")
                    }
                    FormFooter("After you change a permission in System Settings, come back here. This page updates when you return.")
                }
            }
        }
        .settingsForm()
    }
}

private struct PermissionRow: View {
    let title: String
    let explanation: String
    let symbol: String
    let tint: Color
    let status: AppModel.Permission
    /// Shows the system prompt. Nil when the system has no prompt to show.
    let ask: (() -> Void)?
    let openSettings: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            SymbolTile(symbol: symbol, color: tint, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(explanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 6) {
                badge
                button
            }
            .frame(minWidth: 120, alignment: .trailing)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var badge: some View {
        switch status {
        case .granted: StatusBadge(text: "Allowed", symbol: "checkmark", color: .green)
        case .denied: StatusBadge(text: "Not allowed", symbol: "xmark", color: .red)
        case .notAsked: StatusBadge(text: "Not set up", symbol: "minus", color: .secondary)
        }
    }

    @ViewBuilder private var button: some View {
        switch status {
        case .granted:
            EmptyView()
        case .notAsked:
            if let ask {
                Button("Allow\u{2026}", action: ask)
            } else {
                Button("Open Settings", action: openSettings)
            }
        case .denied:
            Button("Open Settings", action: openSettings)
        }
    }
}

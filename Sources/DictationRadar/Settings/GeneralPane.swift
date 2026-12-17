import SwiftUI
import DictationCore

struct GeneralPane: View {
    let model: AppModel

    var body: some View {
        @Bindable var settings = model.settings

        Form {
            Section {
                HotkeyPicker(selection: $settings.hotkey)
                Picker("Mode", selection: $settings.hotkeyMode) {
                    ForEach(HotkeyMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Dictation key")
            }

            Section {
                DictationSteps(key: settings.hotkey, mode: settings.hotkeyMode)
            } header: {
                Text("How to dictate")
            }

            Section {
                Toggle(isOn: $settings.restoreClipboard) {
                    Text("Restore clipboard after pasting")
                    Text("The app pastes with Command-V, then puts back what you had copied.")
                }
            }

            Section {
                Toggle(isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) })) {
                    Text("Launch at login")
                }
                if model.launchAtLoginNeedsApproval {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.orange)
                        Text("Waiting for your approval in System Settings.")
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 12)
                        Button("Open Login Items") { model.openLoginItemsSettings() }
                    }
                }
            }
        }
        .settingsForm()
    }
}

/// Four keycap tiles, one per preset key.
private struct HotkeyPicker: View {
    @Binding var selection: HotkeyChoice

    var body: some View {
        HStack(spacing: 10) {
            ForEach(HotkeyChoice.allCases, id: \.self) { choice in
                tile(choice)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Dictation key")
    }

    private func tile(_ choice: HotkeyChoice) -> some View {
        let selected = choice == selection
        return Button {
            selection = choice
        } label: {
            VStack(spacing: 8) {
                Keycap(label: choice.symbol, fontSize: 17)
                Text(choice.displayName)
                    .font(.callout)
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.035))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.08),
                                  lineWidth: selected ? 1.5 : 0.5)
            }
            .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(choice.displayName)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Three steps that follow the chosen key and mode.
private struct DictationSteps: View {
    let key: HotkeyChoice
    let mode: HotkeyMode

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 0) {
                step(number: 1) {
                    Keycap(label: key.symbol, fontSize: 13)
                } text: {
                    mode == .hold ? "Hold \(key.displayName)" : "Press \(key.displayName)"
                }
                connector
                step(number: 2) {
                    Image(systemName: "waveform")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(height: 25)
                } text: {
                    "Speak"
                }
                connector
                step(number: 3) {
                    if mode == .hold {
                        Image(systemName: "text.cursor")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                            .frame(height: 25)
                    } else {
                        Keycap(label: key.symbol, fontSize: 13)
                    }
                } text: {
                    mode == .hold ? "Let go to paste" : "Press again to paste"
                }
            }
            HStack(spacing: 6) {
                Text("Press")
                Keycap(label: "esc", fontSize: 10)
                Text("while dictating to cancel.")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 6)
    }

    private var connector: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.tertiary)
            .frame(height: 25)
            .accessibilityHidden(true)
    }

    private func step(number: Int, @ViewBuilder icon: () -> some View, text: () -> String) -> some View {
        let label = text()
        return VStack(spacing: 7) {
            icon()
            Text(label)
                .font(.callout)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(number): \(label)")
    }
}
